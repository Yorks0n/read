//
//  AppleTranslationProvider.swift
//  Rillink
//
//  On-device Apple Translation provider (macOS 15.0+ / iOS 18.0+).
//  Uses an invisible SwiftUI `.translationTask` bridge hosted in the active reader window
//  so macOS 15 / iOS 18 obtain a live `TranslationSession` and can trigger system
//  offline language pack download prompts automatically.
//

import Foundation
import SwiftUI
import Translation
import os
import RSCore

// MARK: - SwiftUI Bridge

@MainActor @Observable final class AppleTranslationBridge {

	nonisolated private static let logger = Logger(subsystem: Logger.nnwSubsystem, category: "AppleTranslationBridge")

	struct Job: Sendable {
		struct Item: Sendable {
			let id: String
			let text: String
		}
		let items: [Item]
		let continuation: CheckedContinuation<[String: String], Error>
	}

	var configuration: TranslationSession.Configuration?

	private var activeSourceIdentifier: String?
	private var activeTargetIdentifier: String?
	private var jobContinuation: AsyncStream<Job>.Continuation?
	private var pendingJobs = [Job]()
	private var isSessionActive = false

	func translateBatch(
		segments: [TranslatableSegment],
		sourceLanguage: Locale.Language?,
		targetLanguage: Locale.Language
	) async throws -> [String: String] {
		#if targetEnvironment(simulator)
		throw ArticleTranslationError.simulatorNotSupported
		#else
		guard !segments.isEmpty else {
			return [:]
		}

		if let sourceLanguage {
			let availability = LanguageAvailability()
			let status = await availability.status(from: sourceLanguage, to: targetLanguage)
			if status == .unsupported {
				let srcLabel = sourceLanguage.minimalIdentifier
				let dstLabel = targetLanguage.minimalIdentifier
				throw ArticleTranslationError.languagePairUnsupported(source: srcLabel, target: dstLabel)
			}
		}

		let items = segments.map { Job.Item(id: $0.id, text: $0.plainText) }
		let sourceID = sourceLanguage?.minimalIdentifier
		let targetID = targetLanguage.minimalIdentifier

		if configuration == nil || activeSourceIdentifier != sourceID || activeTargetIdentifier != targetID {
			resetSession(failingWith: nil)
			activeSourceIdentifier = sourceID
			activeTargetIdentifier = targetID
			configuration = TranslationSession.Configuration(source: sourceLanguage, target: targetLanguage)
		}

		return try await withCheckedThrowingContinuation { continuation in
			let job = Job(items: items, continuation: continuation)
			if let jobContinuation, isSessionActive {
				jobContinuation.yield(job)
			} else {
				pendingJobs.append(job)
			}
		}
		#endif
	}

	private func openJobStream() -> AsyncStream<Job> {
		isSessionActive = true
		let (stream, continuation) = AsyncStream<Job>.makeStream()
		jobContinuation = continuation

		let queued = pendingJobs
		pendingJobs.removeAll()
		for job in queued {
			continuation.yield(job)
		}
		return stream
	}

	private func markSessionEnded() {
		isSessionActive = false
		jobContinuation = nil
	}

	/// Runs nonisolated matching `TranslationSession`'s async methods so non-Sendable `TranslationSession`
	/// never crosses actor boundaries under Swift 6 strict concurrency.
	nonisolated func runSessionLoop(_ session: TranslationSession) async {
		let stream = await openJobStream()
		var didPrepare = false

		for await job in stream {
			if Task.isCancelled {
				job.continuation.resume(throwing: CancellationError())
				continue
			}

			do {
				if !didPrepare {
					try await session.prepareTranslation()
					didPrepare = true
				}

				let requests = job.items.map {
					TranslationSession.Request(sourceText: $0.text, clientIdentifier: $0.id)
				}

				var result = [String: String]()
				for try await response in session.translate(batch: requests) {
					if let id = response.clientIdentifier {
						result[id] = response.targetText
					}
				}
				job.continuation.resume(returning: result)
			} catch is CancellationError {
				job.continuation.resume(throwing: CancellationError())
			} catch {
				Self.logger.error("AppleTranslationBridge: translation failed: \(error.localizedDescription, privacy: .public)")
				let mapped = Self.mapError(error)
				job.continuation.resume(throwing: mapped)
				if !didPrepare {
					break
				}
			}
		}

		await markSessionEnded()
	}

	func resetSession(failingWith error: Error? = CancellationError()) {
		isSessionActive = false
		jobContinuation?.finish()
		jobContinuation = nil
		let remaining = pendingJobs
		pendingJobs.removeAll()
		if let error {
			for job in remaining {
				job.continuation.resume(throwing: error)
			}
		}
		configuration = nil
		activeSourceIdentifier = nil
		activeTargetIdentifier = nil
	}

	private nonisolated static func mapError(_ error: Error) -> Error {
		if let txError = error as? TranslationError {
			switch txError {
			case TranslationError.unsupportedLanguagePairing,
				 TranslationError.unsupportedSourceLanguage,
				 TranslationError.unsupportedTargetLanguage:
				return ArticleTranslationError.languagePackUnavailable
			case TranslationError.unableToIdentifyLanguage:
				return ArticleTranslationError.underlying(
					NSLocalizedString("Could not identify the article language for Apple Translation.", comment: "Apple translation unable to identify language")
				)
			default:
				return ArticleTranslationError.underlying(txError.localizedDescription)
			}
		}
		return ArticleTranslationError.underlying(error.localizedDescription)
	}
}

/// Invisible 1×1 SwiftUI view mounted in the reader view hierarchy to host `.translationTask`.
struct AppleTranslationHostView: View {
	let bridge: AppleTranslationBridge

	var body: some View {
		Color.clear
			.frame(width: 1, height: 1)
			.allowsHitTesting(false)
			.accessibilityHidden(true)
			.translationTask(bridge.configuration, action: bridge.runSessionLoop)
	}
}

// MARK: - Provider Wrapper

final class AppleTranslationProvider: TranslationProvider {

	let kind: TranslationProviderKind = .appleNative
	let supportsInlineMarkup = false
	let preferredConcurrency = 1

	private let bridge: AppleTranslationBridge

	init(bridge: AppleTranslationBridge) {
		self.bridge = bridge
	}

	func translateBatch(_ request: TranslationBatchRequest) async throws -> TranslationBatchOutput {
		let translated = try await bridge.translateBatch(
			segments: request.segments,
			sourceLanguage: request.sourceLanguage,
			targetLanguage: request.targetLanguage.localeLanguage
		)
		return TranslationBatchOutput(translations: translated, usesInlineMarkup: false)
	}

	static func targetLanguageAvailability(for target: TranslationTargetLanguage) async -> LanguageAvailability.Status {
		#if targetEnvironment(simulator)
		return .unsupported
		#else
		let availability = LanguageAvailability()
		let targetLang = target.localeLanguage
		let sampleSource: Locale.Language = target.resolvedLanguageCode.hasPrefix("en")
			? Locale.Language(identifier: "zh-Hans")
			: Locale.Language(identifier: "en")
		return await availability.status(from: sampleSource, to: targetLang)
		#endif
	}
}
