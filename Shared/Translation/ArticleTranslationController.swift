//
//  ArticleTranslationController.swift
//  Rillink
//
//  Per-reader-session translation state machine:
//  - Always opens articles in `.original` mode by default
//  - Instant 0ms switching between Original / Translated / Bilingual without re-requesting
//  - Viewport-priority progressive scheduler (P0 visible -> P1 lookahead -> P2 background)
//  - L1 Memory -> L2 Incremental Disk -> L3 Permanent Archive -> L4 CloudKit cache lookup & sync
//  - Safe generation guard cancelling stale work on article switch or reload
//

import Foundation
@preconcurrency import WebKit
import os
import Articles
import RSCore
import RSWeb

@MainActor final class ArticleTranslationController {

	static let visibleBlocksMessageName = "translationVisibleBlocks"

	private static let logger = Logger(subsystem: Logger.nnwSubsystem, category: "ArticleTranslationController")

	private(set) var currentMode: ArticleTranslationMode = .original
	private(set) var progressState: TranslationProgressState = .idle
	private(set) var detectedSourceLanguage: LanguageDetectionResult?

	let appleBridge = AppleTranslationBridge()

	var onStateDidChange: ((ArticleTranslationMode, TranslationProgressState) -> Void)?
	var onToastMessage: ((String, Bool) -> Void)? // (message, isError)

	private weak var webView: WKWebView?
	private var currentArticle: Article?
	private var isCurrentArticleArchived = false

	private var generationID: UInt64 = 0
	private var activeTask: Task<Void, Never>?
	private var flushCacheTask: Task<Void, Never>?

	// Extracted document state for current page
	private var extractedSegments = [TranslatableSegment]()
	private var segmentsByID = [String: TranslatableSegment]()
	private var contentHash: String?
	private var currentLocalKey: String?
	private var currentSyncKey: String?
	private var currentRecord: ArticleTranslationRecord?
	private var activeProviderFingerprint: String?
	private var activeTargetLanguageCode: String?
	private var activeUsesMarkup = false

	// Dynamic viewport priority sets updated continuously by JS IntersectionObserver
	private var p0VisibleIDs = [String]()
	private var p1LookaheadIDs = [String]()
	private var inFlightIDs = Set<String>()
	private var failedIDs = Set<String>()
	private var schedulerWakeContinuation: AsyncStream<Void>.Continuation?

	init() {
		NotificationCenter.default.addObserver(
			self,
			selector: #selector(handleSettingsDidChange),
			name: .translationSettingsDidChange,
			object: nil
		)
	}

	// MARK: - Lifecycle Binding

	/// Binds a newly displayed article. Always resets display mode to `.original` (confirmed spec).
	func bind(webView: WKWebView?, article: Article?) {
		flushCacheImmediatelyIfNeeded()
		cancelActiveWork(resetAppleSession: false)

		generationID &+= 1
		self.webView = webView
		self.currentArticle = article
		self.isCurrentArticleArchived = article?.status.starred ?? false

		resetDocumentState()
		currentMode = .original
		progressState = .idle
		notifyStateChanged()
	}

	func updateWebView(_ webView: WKWebView?) {
		self.webView = webView
	}

	func updateArchivedFlag(_ isArchived: Bool) {
		self.isCurrentArticleArchived = isArchived
		if isArchived, let record = currentRecord, let article = currentArticle {
			TranslationCacheStore.shared.saveRecord(
				record,
				accountID: article.accountID,
				isArchived: true,
				persistToDisk: true
			)
		}
	}

	/// Called from `webView(_:didFinish:)`. Restores translation instantaneously from cache if
	/// the WebView reloaded (e.g., theme switch) while a translated mode was active.
	func handlePageDidFinishLoading() {
		let savedMode = currentMode
		resetDocumentState()

		if savedMode == .original {
			applyModeToDOM(.original)
			return
		}

		// Theme/content reload while translated: seamlessly re-apply from L1/L2 cache.
		setMode(savedMode, forceRetranslate: false)
	}

	func handleVisibleBlocksMessage(_ body: Any) {
		guard let dict = body as? [String: Any] else {
			return
		}
		if let visible = dict["visible"] as? [String] {
			p0VisibleIDs = visible
		}
		if let lookahead = dict["lookahead"] as? [String] {
			p1LookaheadIDs = lookahead
		}
		schedulerWakeContinuation?.yield(())
	}

	// MARK: - User Actions

	/// macOS single-click action: toggles between `.original` and user's configured default mode.
	func toggleDefaultMode() {
		if currentMode == .original {
			let defaultMode = TranslationSettingsStore.shared.config.defaultMode.articleMode
			setMode(defaultMode, forceRetranslate: false)
		} else {
			setMode(.original, forceRetranslate: false)
		}
	}

	func setMode(_ mode: ArticleTranslationMode, forceRetranslate: Bool = false) {
		guard currentArticle != nil, webView != nil else {
			return
		}

		if mode == .original {
			flushCacheImmediatelyIfNeeded()
			cancelActiveWork(resetAppleSession: false)
			currentMode = .original
			if progressState.isInProgress {
				progressState = .idle
			}
			applyModeToDOM(.original)
			clearPendingBlocksInDOM()
			notifyStateChanged()
			return
		}

		let config = TranslationSettingsStore.shared.config
		let settingsChangedSinceLastRun = activeTargetLanguageCode != config.resolvedTargetLanguageCode
			|| activeProviderFingerprint != config.providerFingerprint

		currentMode = mode
		applyModeToDOM(mode)

		// Fast path: already translated (complete or in-progress) for current settings and not forcing retranslate.
		if !forceRetranslate && !settingsChangedSinceLastRun && !extractedSegments.isEmpty {
			if let record = currentRecord, record.isComplete {
				progressState = .completed
				notifyStateChanged()
				return
			}
			if activeTask != nil {
				// Already translating in background — just switched Translated <-> Bilingual instantly!
				notifyStateChanged()
				return
			}
		}

		if forceRetranslate, let localKey = currentLocalKey, let article = currentArticle {
			TranslationCacheStore.shared.removeRecord(
				localKey: localKey,
				accountID: article.accountID,
				articleID: article.articleID,
				targetLanguageCode: config.resolvedTargetLanguageCode
			)
		}

		startTranslationPipeline(targetMode: mode, forceRetranslate: forceRetranslate)
	}

	func retranslate() {
		let targetMode: ArticleTranslationMode = currentMode == .original
			? TranslationSettingsStore.shared.config.defaultMode.articleMode
			: currentMode
		setMode(targetMode, forceRetranslate: true)
	}

	func cancelTranslation() {
		flushCacheImmediatelyIfNeeded()
		cancelActiveWork(resetAppleSession: true)
		clearPendingBlocksInDOM()
		if currentRecord?.segments.isEmpty ?? true {
			currentMode = .original
			applyModeToDOM(.original)
		}
		progressState = .idle
		notifyStateChanged()
	}

	// MARK: - Translation Pipeline

	private func startTranslationPipeline(targetMode: ArticleTranslationMode, forceRetranslate: Bool) {
		cancelActiveWork(resetAppleSession: false)
		generationID &+= 1
		let myGeneration = generationID
		let config = TranslationSettingsStore.shared.config
		guard let article = currentArticle else {
			return
		}

		progressState = .preparing
		notifyStateChanged()

		activeTask = Task { @MainActor [weak self] in
			guard let self else {
				return
			}
			await self.runPipeline(
				generation: myGeneration,
				article: article,
				config: config,
				targetMode: targetMode,
				forceRetranslate: forceRetranslate
			)
		}
	}

	private func runPipeline(
		generation: UInt64,
		article: Article,
		config: TranslationSettingsConfig,
		targetMode: ArticleTranslationMode,
		forceRetranslate: Bool
	) async {
		defer {
			if generation == self.generationID {
				self.clearPendingBlocksInDOM()
				self.schedulerWakeContinuation?.finish()
				self.schedulerWakeContinuation = nil
				self.activeTask = nil
			}
		}

		// 1. Extract translatable blocks from WebView (.defaultClient world).
		guard let extracted = await extractBlocksFromDOM() else {
			guard generation == generationID else {
				return
			}
			failPipeline(with: ArticleTranslationError.noTranslatableContent)
			return
		}
		guard generation == generationID else {
			return
		}
		guard !extracted.segments.isEmpty else {
			failPipeline(with: ArticleTranslationError.noTranslatableContent)
			return
		}

		// Reset DOM translation artifacts if switching target language / provider or force-retranslating.
		let targetLangCode = config.resolvedTargetLanguageCode
		let providerFingerprint = config.providerFingerprint
		if forceRetranslate
			|| (activeTargetLanguageCode != nil && activeTargetLanguageCode != targetLangCode)
			|| (activeProviderFingerprint != nil && activeProviderFingerprint != providerFingerprint) {
			currentRecord = nil
			failedIDs.removeAll()
		}

		extractedSegments = extracted.segments
		segmentsByID = Dictionary(uniqueKeysWithValues: extracted.segments.map { ($0.id, $0) })
		contentHash = extracted.contentHash
		p0VisibleIDs = extracted.initialVisibleIDs
		activeTargetLanguageCode = targetLangCode
		activeProviderFingerprint = providerFingerprint

		// 2. Detect dominant article language.
		let detection = LanguageDetector.detectLanguage(from: extracted.segments)
		detectedSourceLanguage = detection
		if config.skipSameLanguage, !forceRetranslate, let detection,
		   LanguageDetector.isSameLanguage(detectedCode: detection.languageCode, targetCode: targetLangCode) {
			currentMode = .original
			applyModeToDOM(.original)
			progressState = .skippedSameLanguage
			notifyStateChanged()
			let langLabel = TranslationTargetLanguage.label(forCode: targetLangCode)
			let msg = String(
				format: NSLocalizedString("Article is already in %@.", comment: "Translation skipped same language"),
				langLabel
			)
			onToastMessage?(msg, false)
			return
		}

		// 3. Build cache keys and check L1 -> L2 -> L3 -> L4 cache hierarchy.
		let canonicalID = TranslationCrypto.canonicalArticleID(articleID: article.articleID, preferredLink: article.preferredLink)
		let localKey = TranslationCrypto.localCacheKey(
			canonicalArticleID: canonicalID,
			contentHash: extracted.contentHash,
			targetLanguageCode: targetLangCode,
			providerFingerprint: providerFingerprint
		)
		let syncKey = TranslationCrypto.syncCacheKey(
			canonicalArticleID: canonicalID,
			contentHash: extracted.contentHash,
			targetLanguageCode: targetLangCode
		)
		currentLocalKey = localKey
		currentSyncKey = syncKey

		let provider = makeProvider(for: config)
		activeUsesMarkup = provider.supportsInlineMarkup

		var workingRecord = ArticleTranslationRecord(
			localKey: localKey,
			syncKey: syncKey,
			articleID: article.articleID,
			contentHash: extracted.contentHash,
			targetLanguageCode: targetLangCode,
			providerFingerprint: providerFingerprint,
			segments: [:],
			totalSegmentCount: extracted.segments.count,
			createdAt: Date(),
			updatedAt: Date(),
			lastAccessedAt: Date()
		)

		if !forceRetranslate && config.enableLocalCache {
			if let cached = await TranslationCacheStore.shared.loadRecord(
				localKey: localKey,
				accountID: article.accountID,
				articleID: article.articleID,
				targetLanguageCode: targetLangCode,
				contentHash: extracted.contentHash
			) {
				guard generation == generationID else {
					return
				}
				workingRecord = workingRecord.merging(with: cached)
				currentRecord = workingRecord
				if !workingRecord.segments.isEmpty {
					applyTranslationsToDOM(
						workingRecord.segments,
						targetLang: targetLangCode,
						useMarkup: workingRecord.providerFingerprint.hasPrefix("openai:")
					)
				}
			}

			// L4 CloudKit on-demand lookup before invoking remote provider if incomplete and online.
			if !workingRecord.isComplete && NetworkMonitor.shared.isConnected {
				if let cloudRecord = await TranslationCloudSyncManager.shared.fetchRecord(
					syncKey: syncKey,
					localKey: localKey,
					expectedContentHash: extracted.contentHash
				) {
					guard generation == generationID else {
						return
					}
					workingRecord = workingRecord.merging(with: cloudRecord)
					currentRecord = workingRecord
					if !workingRecord.segments.isEmpty {
						applyTranslationsToDOM(
							workingRecord.segments,
							targetLang: targetLangCode,
							useMarkup: workingRecord.providerFingerprint.hasPrefix("openai:")
						)
						TranslationCacheStore.shared.saveRecord(
							workingRecord,
							accountID: article.accountID,
							isArchived: isCurrentArticleArchived,
							persistToDisk: true
						)
					}
				}
			}
		}

		if workingRecord.isComplete {
			currentRecord = workingRecord
			progressState = .completed
			applyModeToDOM(targetMode)
			notifyStateChanged()
			return
		}

		// 4. Offline check for OpenAI-compatible provider when cache did not cover the whole article.
		if config.providerKind == .openAICompatible && !NetworkMonitor.shared.isConnected {
			if workingRecord.segments.isEmpty {
				failPipeline(with: ArticleTranslationError.offlineNoCache(canFallbackToApple: true))
			} else {
				// Partial cache is already shown; notify cleanly that remaining paragraphs require network.
				progressState = .completed
				notifyStateChanged()
				onToastMessage?(
					NSLocalizedString("Offline: showing cached paragraphs only.", comment: "Offline partial cache notice"),
					false
				)
			}
			return
		}

		// 5. Run Viewport-Priority Progressive Scheduler.
		currentRecord = workingRecord
		progressState = .translating(completed: workingRecord.segments.count, total: extracted.segments.count)
		notifyStateChanged()

		do {
			try await runPriorityScheduler(
				generation: generation,
				article: article,
				config: config,
				provider: provider,
				sourceLanguage: detection?.localeLanguage
			)
		} catch is CancellationError {
			return
		} catch ArticleTranslationError.cancelled {
			return
		} catch {
			guard generation == generationID else {
				return
			}
			failPipeline(with: error)
			return
		}

		guard generation == generationID else {
			return
		}

		flushCacheImmediatelyIfNeeded()
		if let finalRecord = currentRecord, !finalRecord.segments.isEmpty {
			TranslationCloudSyncManager.shared.uploadRecord(
				finalRecord,
				providerKind: config.providerKind,
				isArchived: isCurrentArticleArchived
			)
		}

		progressState = .completed
		notifyStateChanged()
	}

	// MARK: - Dynamic Viewport-Priority Scheduler (P0 -> P1 -> P2)

	private func runPriorityScheduler(
		generation: UInt64,
		article: Article,
		config: TranslationSettingsConfig,
		provider: any TranslationProvider,
		sourceLanguage: Locale.Language?
	) async throws {
		let lazyViewportOnly = config.providerKind == .openAICompatible && config.openAI.lazyViewportOnly
		let maxConcurrency = provider.preferredConcurrency
		let articleTitle = extractedSegments.first(where: { $0.isTitle })?.plainText

		let (wakeStream, wakeContinuation) = AsyncStream<Void>.makeStream()
		schedulerWakeContinuation = wakeContinuation

		var fatalError: Error?

		try await withThrowingTaskGroup(of: (ids: [String], output: TranslationBatchOutput?, error: Error?).self) { group in
			var activeWorkers = 0

			@MainActor func dispatchAvailableBatches() {
				while activeWorkers < maxConcurrency, fatalError == nil {
					guard let batch = nextPrioritizedBatch(allowBackgroundP2: !lazyViewportOnly, isOpenAI: config.providerKind == .openAICompatible) else {
						break
					}
					let batchIDs = batch.map(\.id)
					for id in batchIDs {
						inFlightIDs.insert(id)
					}
					updatePendingBlocksInDOM()
					activeWorkers += 1

					let req = TranslationBatchRequest(
						segments: batch,
						articleTitle: articleTitle,
						sourceLanguage: sourceLanguage,
						targetLanguage: config.targetLanguage
					)

					group.addTask {
						do {
							let output = try await provider.translateBatch(req)
							return (batchIDs, output, nil)
						} catch {
							return (batchIDs, nil, error)
						}
					}
				}
			}

			dispatchAvailableBatches()

			while true {
				try Task.checkCancellation()
				guard generation == generationID else {
					group.cancelAll()
					throw CancellationError()
				}

				if activeWorkers == 0 {
					if let fatalError {
						throw fatalError
					}
					let remainingCount = extractedSegments.count - (currentRecord?.segments.count ?? 0) - failedIDs.count
					if remainingCount <= 0 {
						break
					}
					if !lazyViewportOnly {
						break
					}
					// In lazy viewport-only mode, pause cleanly until user scrolls to reveal new blocks.
					progressState = .completed
					notifyStateChanged()
					var iterator = wakeStream.makeAsyncIterator()
					guard await iterator.next() != nil else {
						break
					}
					dispatchAvailableBatches()
					if activeWorkers > 0 {
						progressState = .translating(
							completed: currentRecord?.segments.count ?? 0,
							total: extractedSegments.count
						)
						notifyStateChanged()
					}
					continue
				}

				guard let completed = try await group.next() else {
					break
				}
				activeWorkers -= 1
				for id in completed.ids {
					inFlightIDs.remove(id)
				}

				if let error = completed.error {
					if error is CancellationError || (error as? ArticleTranslationError) == .cancelled {
						group.cancelAll()
						throw CancellationError()
					}
					// Stop immediately on fatal config/auth/unsupported errors.
					if isFatalTranslationError(error) || (currentRecord?.segments.isEmpty ?? true) {
						fatalError = error
						group.cancelAll()
						throw error
					}
					// Non-fatal single-batch failure after partial progress: mark those IDs skipped so rest can finish.
					for id in completed.ids {
						failedIDs.insert(id)
					}
					Self.logger.error("ArticleTranslationController: non-fatal batch error: \(error.localizedDescription, privacy: .public)")
				} else if let output = completed.output, !output.translations.isEmpty {
					if var rec = currentRecord {
						rec = rec.merging(segments: output.translations)
						currentRecord = rec
					}
					applyTranslationsToDOM(
						output.translations,
						targetLang: config.resolvedTargetLanguageCode,
						useMarkup: output.usesInlineMarkup
					)
					scheduleDebouncedCacheFlush(persistToDisk: config.enableLocalCache)
					progressState = .translating(
						completed: currentRecord?.segments.count ?? 0,
						total: extractedSegments.count
					)
					notifyStateChanged()
				}

				updatePendingBlocksInDOM()
				dispatchAvailableBatches()
			}
		}
	}

	private func nextPrioritizedBatch(allowBackgroundP2: Bool, isOpenAI: Bool) -> [TranslatableSegment]? {
		let translated = currentRecord?.segments ?? [:]
		func isEligible(_ id: String) -> Bool {
			translated[id] == nil && !inFlightIDs.contains(id) && !failedIDs.contains(id) && segmentsByID[id] != nil
		}

		func appendUnique(_ source: [String], to destination: inout [String], seen: inout Set<String>) {
			for id in source where isEligible(id) {
				if seen.insert(id).inserted {
					destination.append(id)
				}
			}
		}

		// P0: Article Title + currently visible viewport blocks.
		// For LLM providers, top up short single-sentence paragraphs with lookahead blocks
		// up to the character budget so we avoid paying full RTT + thinking latency for tiny batches.
		var p0Candidates = [String]()
		var p0Seen = Set<String>()
		if isEligible("tx-title") {
			p0Candidates.append("tx-title")
			p0Seen.insert("tx-title")
		}
		appendUnique(p0VisibleIDs, to: &p0Candidates, seen: &p0Seen)
		if !p0Candidates.isEmpty {
			if isOpenAI {
				appendUnique(p1LookaheadIDs, to: &p0Candidates, seen: &p0Seen)
				if allowBackgroundP2 {
					appendUnique(extractedSegments.map(\.id), to: &p0Candidates, seen: &p0Seen)
				}
			}
			return packBatch(from: p0Candidates, maxCount: isOpenAI ? 18 : 6, maxChars: isOpenAI ? 1600 : 1200)
		}

		// P1: Lookahead blocks (~1-2 viewports ahead of scroll)
		var p1Candidates = [String]()
		var p1Seen = Set<String>()
		appendUnique(p1LookaheadIDs, to: &p1Candidates, seen: &p1Seen)
		if !p1Candidates.isEmpty {
			if isOpenAI && allowBackgroundP2 {
				appendUnique(extractedSegments.map(\.id), to: &p1Candidates, seen: &p1Seen)
			}
			return packBatch(from: p1Candidates, maxCount: isOpenAI ? 28 : 10, maxChars: isOpenAI ? 3200 : 1800)
		}

		// P2: Background remainder of article
		guard allowBackgroundP2 else {
			return nil
		}
		let p2Candidates = extractedSegments.map(\.id).filter { isEligible($0) }
		if !p2Candidates.isEmpty {
			return packBatch(from: p2Candidates, maxCount: isOpenAI ? 36 : 14, maxChars: isOpenAI ? 4500 : 2400)
		}

		return nil
	}

	private func packBatch(from ids: [String], maxCount: Int, maxChars: Int) -> [TranslatableSegment] {
		var batch = [TranslatableSegment]()
		var charCount = 0
		for id in ids {
			guard let seg = segmentsByID[id] else {
				continue
			}
			let len = seg.markedText.count
			if !batch.isEmpty && (batch.count >= maxCount || charCount + len > maxChars) {
				break
			}
			batch.append(seg)
			charCount += len
		}
		return batch
	}

	private func isFatalTranslationError(_ error: Error) -> Bool {
		guard let txError = error as? ArticleTranslationError else {
			return false
		}
		switch txError {
		case .missingAPIKey, .invalidEndpointURL, .missingModelName,
			 .unauthorized, .simulatorNotSupported, .languagePairUnsupported,
			 .languagePackUnavailable, .offlineNoCache, .hostUnavailable:
			return true
		default:
			return false
		}
	}

	// MARK: - Cache Flushing

	private func scheduleDebouncedCacheFlush(persistToDisk: Bool) {
		flushCacheTask?.cancel()
		flushCacheTask = Task { @MainActor [weak self] in
			try? await Task.sleep(for: .milliseconds(1500))
			guard !Task.isCancelled else {
				return
			}
			self?.flushCacheImmediatelyIfNeeded(persistToDisk: persistToDisk)
		}
	}

	private func flushCacheImmediatelyIfNeeded(persistToDisk: Bool? = nil) {
		flushCacheTask?.cancel()
		flushCacheTask = nil
		guard let record = currentRecord, !record.segments.isEmpty, let article = currentArticle else {
			return
		}
		let shouldPersist = persistToDisk ?? TranslationSettingsStore.shared.config.enableLocalCache
		TranslationCacheStore.shared.saveRecord(
			record,
			accountID: article.accountID,
			isArchived: isCurrentArticleArchived,
			persistToDisk: shouldPersist
		)
	}

	// MARK: - WKWebView (.defaultClient) Bridges

	private func extractBlocksFromDOM() async -> ExtractedArticleBlocks? {
		guard let webView else {
			return nil
		}
		let js = "typeof window.RillinkTranslation !== 'undefined' ? window.RillinkTranslation.extractBlocks() : null"
		guard let jsonString = await evaluateDefaultClientJSString(js, on: webView),
			  let data = jsonString.data(using: .utf8) else {
			return nil
		}

		struct RawExtraction: Decodable {
			let segments: [TranslatableSegment]
			let visibleIDs: [String]
			let lookaheadIDs: [String]
		}

		guard let decoded = try? JSONDecoder().decode(RawExtraction.self, from: data) else {
			return nil
		}

		p1LookaheadIDs = decoded.lookaheadIDs
		let fingerprintInput = decoded.segments.map { "\($0.id):\($0.plainText)" }.joined(separator: "\n")
		let hash = TranslationCrypto.sha256Hex(fingerprintInput)

		return ExtractedArticleBlocks(
			contentHash: hash,
			segments: decoded.segments,
			initialVisibleIDs: decoded.visibleIDs
		)
	}

	private func applyModeToDOM(_ mode: ArticleTranslationMode) {
		guard let webView else {
			return
		}
		let config = TranslationSettingsStore.shared.config
		let modeJS = Self.jsStringLiteral(mode.rawValue)
		let styleJS = Self.jsStringLiteral(config.bilingualStyle.cssValue)
		let langJS = Self.jsStringLiteral(config.resolvedTargetLanguageCode)
		let js = "if (window.RillinkTranslation) { window.RillinkTranslation.setMode(\(modeJS), \(styleJS), \(langJS)); }"
		webView.evaluateJavaScript(js, in: nil, in: .defaultClient) { _ in }
	}

	private func applyTranslationsToDOM(_ translations: [String: String], targetLang: String, useMarkup: Bool) {
		guard let webView, !translations.isEmpty else {
			return
		}
		let payload: [[String: Any]] = translations.map { key, value in
			[
				"id": key,
				"text": value,
				"useMarkup": useMarkup
			]
		}
		guard let data = try? JSONSerialization.data(withJSONObject: payload),
			  let json = String(data: data, encoding: .utf8) else {
			return
		}
		let langJS = Self.jsStringLiteral(targetLang)
		let js = "if (window.RillinkTranslation) { window.RillinkTranslation.applyTranslations(\(json), \(langJS)); }"
		webView.evaluateJavaScript(js, in: nil, in: .defaultClient) { _ in }
	}

	private func updatePendingBlocksInDOM() {
		guard let webView else {
			return
		}
		let visiblePending = p0VisibleIDs.filter { inFlightIDs.contains($0) }
		guard let data = try? JSONSerialization.data(withJSONObject: visiblePending),
			  let json = String(data: data, encoding: .utf8) else {
			return
		}
		let js = "if (window.RillinkTranslation) { window.RillinkTranslation.setPendingBlocks(\(json)); }"
		webView.evaluateJavaScript(js, in: nil, in: .defaultClient) { _ in }
	}

	private func clearPendingBlocksInDOM() {
		guard let webView else {
			return
		}
		let js = "if (window.RillinkTranslation) { window.RillinkTranslation.clearPendingBlocks(); }"
		webView.evaluateJavaScript(js, in: nil, in: .defaultClient) { _ in }
	}

	private func evaluateDefaultClientJSString(_ script: String, on webView: WKWebView) async -> String? {
		await withCheckedContinuation { continuation in
			webView.evaluateJavaScript(script, in: nil, in: .defaultClient) { result in
				switch result {
				case .success(let value):
					continuation.resume(returning: value as? String)
				case .failure(let error):
					Self.logger.error("ArticleTranslationController: JS eval failed: \(error.localizedDescription, privacy: .public)")
					continuation.resume(returning: nil)
				}
			}
		}
	}

	// MARK: - Helpers

	private func makeProvider(for config: TranslationSettingsConfig) -> any TranslationProvider {
		switch config.providerKind {
		case .appleNative:
			return AppleTranslationProvider(bridge: appleBridge)
		case .openAICompatible:
			let apiKey = TranslationSettingsStore.shared.retrieveAPIKey()
			return OpenAICompatibleTranslationProvider(config: config.openAI, apiKey: apiKey)
		}
	}

	private func failPipeline(with error: Error) {
		let message = error.localizedDescription
		if currentRecord?.segments.isEmpty ?? true {
			currentMode = .original
			applyModeToDOM(.original)
		}
		progressState = .failed(message)
		notifyStateChanged()
		onToastMessage?(message, true)
	}

	private func cancelActiveWork(resetAppleSession: Bool) {
		activeTask?.cancel()
		activeTask = nil
		schedulerWakeContinuation?.finish()
		schedulerWakeContinuation = nil
		inFlightIDs.removeAll()
		if resetAppleSession {
			appleBridge.resetSession(failingWith: CancellationError())
		}
	}

	private func resetDocumentState() {
		extractedSegments.removeAll()
		segmentsByID.removeAll()
		contentHash = nil
		currentLocalKey = nil
		currentSyncKey = nil
		currentRecord = nil
		detectedSourceLanguage = nil
		p0VisibleIDs.removeAll()
		p1LookaheadIDs.removeAll()
		inFlightIDs.removeAll()
		failedIDs.removeAll()
	}

	private func notifyStateChanged() {
		onStateDidChange?(currentMode, progressState)
	}

	@objc private func handleSettingsDidChange() {
		// Live-update bilingual visual style without re-translating.
		if currentMode != .original {
			applyModeToDOM(currentMode)
		}
	}

	private static func jsStringLiteral(_ value: String) -> String {
		guard let data = try? JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed),
			  let json = String(data: data, encoding: .utf8) else {
			return "\"\""
		}
		return json
	}
}
