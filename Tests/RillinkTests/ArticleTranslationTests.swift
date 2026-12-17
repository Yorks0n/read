//
//  ArticleTranslationTests.swift
//  RillinkTests
//
//  Unit tests for Reader Page Translation models, JSON parsing resilience,
//  language detection, cache key determinism, and partial record merging.
//

import XCTest
@testable import Rillink

final class ArticleTranslationTests: XCTestCase {

	func testJSONParserStandardObjectFormat() {
		let raw = """
		{"translations": [{"id": "tx-title", "text": "你好世界"}, {"id": "tx-0", "text": "第一段译文"}]}
		"""
		let parsed = TranslationJSONParser.parseTranslations(from: raw)
		XCTAssertEqual(parsed["tx-title"], "你好世界")
		XCTAssertEqual(parsed["tx-0"], "第一段译文")
	}

	func testJSONParserStripsReasoningAndMarkdownFences() {
		let raw = """
		<think>
		Let me carefully translate these paragraphs into Chinese.
		</think>
		```json
		{
			"translations": [
				{"id": "tx-0", "text": "保留 <a0>链接</a0> 与 <c0/> 代码。"}
			]
		}
		```
		"""
		let parsed = TranslationJSONParser.parseTranslations(from: raw)
		XCTAssertEqual(parsed["tx-0"], "保留 <a0>链接</a0> 与 <c0/> 代码。")
	}

	func testJSONParserSupportsDirectMapAndArrayFallbacks() {
		let directMap = #"{"tx-0": "译文A", "tx-1": "译文B"}"#
		let parsedMap = TranslationJSONParser.parseTranslations(from: directMap)
		XCTAssertEqual(parsedMap["tx-0"], "译文A")
		XCTAssertEqual(parsedMap["tx-1"], "译文B")

		let topArray = #"[{"id": "tx-2", "text": "译文C"}]"#
		let parsedArr = TranslationJSONParser.parseTranslations(from: topArray)
		XCTAssertEqual(parsedArr["tx-2"], "译文C")
	}

	func testLanguageDetectorDistinguishesScriptsAndVariants() {
		XCTAssertTrue(LanguageDetector.isSameLanguage(detectedCode: "en-US", targetCode: "en"))
		XCTAssertTrue(LanguageDetector.isSameLanguage(detectedCode: "zh-CN", targetCode: "zh-Hans"))
		XCTAssertFalse(LanguageDetector.isSameLanguage(detectedCode: "zh-Hans", targetCode: "zh-Hant"))
		XCTAssertFalse(LanguageDetector.isSameLanguage(detectedCode: "en", targetCode: "zh-Hans"))

		let englishSegments = [
			TranslatableSegment(id: "tx-0", plainText: "Swift concurrency provides structured task groups and actor isolation for safe asynchronous programming across Apple platforms.")
		]
		let detectedEn = LanguageDetector.detectLanguage(from: englishSegments)
		XCTAssertNotNil(detectedEn)
		XCTAssertTrue(LanguageDetector.isSameLanguage(detectedCode: detectedEn?.languageCode ?? "", targetCode: "en"))

		let chineseSegments = [
			TranslatableSegment(id: "tx-0", plainText: "现代文章阅读器应当支持渐进式视口优先翻译，让用户在长文加载瞬间就能开始双语对照阅读。")
		]
		let detectedZh = LanguageDetector.detectLanguage(from: chineseSegments)
		XCTAssertNotNil(detectedZh)
		XCTAssertTrue(LanguageDetector.isSameLanguage(detectedCode: detectedZh?.languageCode ?? "", targetCode: "zh-Hans"))
	}

	func testOpenAIConfigNormalizesBaseURL() {
		var cfg = OpenAICompatibleConfig()
		cfg.baseURL = "  https://api.example.com/v1/chat/completions/  "
		XCTAssertEqual(cfg.normalizedBaseURL, "https://api.example.com/v1")
		XCTAssertEqual(cfg.chatCompletionsURL?.absoluteString, "https://api.example.com/v1/chat/completions")
		XCTAssertEqual(cfg.modelsURL?.absoluteString, "https://api.example.com/v1/models")
	}

	func testCacheKeysAndPartialRecordMerge() {
		let canonical = TranslationCrypto.canonicalArticleID(articleID: "123", preferredLink: "HTTPS://Example.COM/Post ")
		XCTAssertEqual(canonical, "https://example.com/post")

		let keyApple = TranslationCrypto.localCacheKey(
			canonicalArticleID: canonical,
			contentHash: "hash1",
			targetLanguageCode: "zh-Hans",
			providerFingerprint: "apple"
		)
		let keyOpenAI = TranslationCrypto.localCacheKey(
			canonicalArticleID: canonical,
			contentHash: "hash1",
			targetLanguageCode: "zh-Hans",
			providerFingerprint: "openai:api.openai.com:gpt-4o-mini"
		)
		XCTAssertNotEqual(keyApple, keyOpenAI)

		// Sync key intentionally excludes device-local accountID and provider fingerprint
		let syncKeyA = TranslationCrypto.syncCacheKey(canonicalArticleID: canonical, contentHash: "hash1", targetLanguageCode: "zh-Hans")
		let syncKeyB = TranslationCrypto.syncCacheKey(canonicalArticleID: canonical, contentHash: "hash1", targetLanguageCode: "zh-Hans")
		XCTAssertEqual(syncKeyA, syncKeyB)

		let now = Date()
		let partial1 = ArticleTranslationRecord(
			localKey: keyOpenAI,
			syncKey: syncKeyA,
			articleID: "123",
			contentHash: "hash1",
			targetLanguageCode: "zh-Hans",
			providerFingerprint: "openai:api.openai.com:gpt-4o-mini",
			segments: ["tx-title": "标题", "tx-0": "段落0"],
			totalSegmentCount: 3,
			createdAt: now,
			updatedAt: now,
			lastAccessedAt: now
		)
		XCTAssertFalse(partial1.isComplete)

		let merged = partial1.merging(segments: ["tx-1": "段落1"], at: now.addingTimeInterval(5))
		XCTAssertTrue(merged.isComplete)
		XCTAssertEqual(merged.segments.count, 3)
		XCTAssertEqual(merged.segments["tx-1"], "段落1")
	}

	func testThinkingStrategySelectionAndFallback() {
		// Default minimize picks `reasoning_effort: "none"` for Gemini Flash and GPT-5.
		XCTAssertEqual(
			TranslationThinkingStrategy.initialStrategy(
				baseURL: "https://generativelanguage.googleapis.com/v1beta/openai",
				model: "gemini-2.5-flash",
				mode: .minimize
			),
			.reasoningEffortNone
		)

		// Mandatory-thinking models start directly at `"low"`.
		XCTAssertEqual(
			TranslationThinkingStrategy.initialStrategy(
				baseURL: "https://generativelanguage.googleapis.com/v1beta/openai",
				model: "gemini-2.5-pro",
				mode: .minimize
			),
			.reasoningEffortLow
		)
		XCTAssertEqual(
			TranslationThinkingStrategy.initialStrategy(
				baseURL: "https://api.openai.com/v1",
				model: "o4-mini",
				mode: .minimize
			),
			.reasoningEffortLow
		)

		// Non-reasoning models omit reasoning parameters.
		XCTAssertEqual(
			TranslationThinkingStrategy.initialStrategy(
				baseURL: "https://api.openai.com/v1",
				model: "gpt-4o-mini",
				mode: .minimize
			),
			.omit
		)

		// DashScope / Qwen endpoints use `enable_thinking: false`.
		XCTAssertEqual(
			TranslationThinkingStrategy.initialStrategy(
				baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1",
				model: "qwen3-32b",
				mode: .minimize
			),
			.enableThinkingFalse
		)

		// Fallback ladder: mandatory thinking rejects `"none"` -> steps down to `"low"` -> `"omit"`.
		XCTAssertEqual(
			TranslationThinkingStrategy.nextFallback(
				from: .reasoningEffortNone,
				http400Message: "Invalid value for reasoning_effort: 'none' is not supported for this model"
			),
			.reasoningEffortLow
		)
		XCTAssertEqual(
			TranslationThinkingStrategy.nextFallback(
				from: .reasoningEffortLow,
				http400Message: "Unsupported parameter: reasoning_effort"
			),
			.omit
		)
		// Unrecognized field name skips `"low"` and jumps straight to `.omit`.
		XCTAssertEqual(
			TranslationThinkingStrategy.nextFallback(
				from: .reasoningEffortNone,
				http400Message: "Unrecognized request argument supplied: reasoning_effort"
			),
			.omit
		)
		// Unrelated 400 error returns nil (no spurious retry).
		XCTAssertNil(
			TranslationThinkingStrategy.nextFallback(
				from: .reasoningEffortNone,
				http400Message: "context length exceeded"
			)
		)
	}

	func testOpenAIConfigDecodesLegacyPayloadWithoutThinkingMode() throws {
		let legacyJSON = """
		{
			"preset": "gemini",
			"baseURL": "https://generativelanguage.googleapis.com/v1beta/openai",
			"model": "gemini-2.5-flash",
			"customSystemPrompt": "",
			"temperature": 0.2,
			"maxConcurrency": 3,
			"requestTimeoutSeconds": 45,
			"lazyViewportOnly": false
		}
		"""
		let decoded = try JSONDecoder().decode(OpenAICompatibleConfig.self, from: Data(legacyJSON.utf8))
		XCTAssertEqual(decoded.preset, .gemini)
		XCTAssertEqual(decoded.thinkingMode, .minimize)
	}
}
