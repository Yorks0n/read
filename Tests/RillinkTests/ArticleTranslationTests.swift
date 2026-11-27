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
}
