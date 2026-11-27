//
//  TranslationProvider.swift
//  Rillink
//
//  Extensible translation engine abstraction (Apple Native, OpenAI-compatible, future DeepL/Anthropic).
//

import Foundation

struct TranslationBatchRequest: Sendable {
	let segments: [TranslatableSegment]
	let articleTitle: String?
	let sourceLanguage: Locale.Language?
	let targetLanguage: TranslationTargetLanguage
}

struct TranslationBatchOutput: Sendable {
	let translations: [String: String]
	let usesInlineMarkup: Bool
}

protocol TranslationProvider: Sendable {
	var kind: TranslationProviderKind { get }
	var supportsInlineMarkup: Bool { get }
	var preferredConcurrency: Int { get }
	func translateBatch(_ request: TranslationBatchRequest) async throws -> TranslationBatchOutput
}
