//
//  OpenAICompatibleTranslationProvider.swift
//  Rillink
//
//  OpenAI-compatible Chat Completions translation provider supporting:
//  - Structured batched JSON translation with inline markup placeholders
//  - Graceful fallback when provider does not support `response_format`
//  - Resilient JSON parsing (strips markdown fences & reasoning `<think>` tags)
//  - Bounded concurrency, HTTP 429/5xx exponential backoff retries, connection test & model list fetch
//

import Foundation
import os
import Synchronization
import RSCore

// MARK: - JSON Parsing Utility (Testable)

enum TranslationJSONParser {

	/// Strips reasoning blocks (`<think>...</think>`) and Markdown code fences,
	/// then extracts a `[segmentID: translatedText]` dictionary from flexible LLM JSON shapes.
	nonisolated static func parseTranslations(from rawContent: String) -> [String: String] {
		let cleaned = stripNoise(from: rawContent)
		guard let jsonSlice = extractJSONSlice(from: cleaned),
			  let data = jsonSlice.data(using: .utf8),
			  let object = try? JSONSerialization.jsonObject(with: data) else {
			return [:]
		}

		var result = [String: String]()

		if let dict = object as? [String: Any] {
			if let arr = dict["translations"] as? [[String: Any]] {
				for item in arr {
					if let id = item["id"] as? String, let text = item["text"] as? String {
						result[id] = text
					}
				}
			} else if let map = dict["translations"] as? [String: String] {
				result = map
			} else {
				// Direct id -> text map fallback
				for (k, v) in dict {
					if let text = v as? String {
						result[k] = text
					}
				}
			}
		} else if let arr = object as? [[String: Any]] {
			for item in arr {
				if let id = item["id"] as? String, let text = item["text"] as? String {
					result[id] = text
				}
			}
		}

		return result
	}

	nonisolated static func stripNoise(from raw: String) -> String {
		var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)

		// Remove <think>...</think> blocks emitted by reasoning models (e.g. DeepSeek-R1, QwQ).
		if let regex = try? NSRegularExpression(pattern: #"<think>[\s\S]*?</think>"#, options: [.caseInsensitive]) {
			let range = NSRange(text.startIndex..<text.endIndex, in: text)
			text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
		}

		text = text.trimmingCharacters(in: .whitespacesAndNewlines)

		// Strip ```json ... ``` or ``` ... ``` fences.
		if text.hasPrefix("```") {
			if let firstNewline = text.firstIndex(of: "\n") {
				text = String(text[text.index(after: firstNewline)...])
			}
			if let endRange = text.range(of: "```", options: .backwards) {
				text = String(text[..<endRange.lowerBound])
			}
		}

		return text.trimmingCharacters(in: .whitespacesAndNewlines)
	}

	private nonisolated static func extractJSONSlice(from text: String) -> String? {
		guard !text.isEmpty else {
			return nil
		}
		if let firstObj = text.firstIndex(of: "{"), let lastObj = text.lastIndex(of: "}"), firstObj < lastObj {
			if let firstArr = text.firstIndex(of: "["), firstArr < firstObj,
			   let lastArr = text.lastIndex(of: "]"), lastArr > lastObj {
				return String(text[firstArr...lastArr])
			}
			return String(text[firstObj...lastObj])
		}
		if let firstArr = text.firstIndex(of: "["), let lastArr = text.lastIndex(of: "]"), firstArr < lastArr {
			return String(text[firstArr...lastArr])
		}
		return nil
	}
}

// MARK: - Thinking Strategy & Capability Fallback (Testable)

enum TranslationThinkingStrategy: Equatable, Sendable {
	case reasoningEffortNone
	case reasoningEffortLow
	case enableThinkingFalse
	case omit

	nonisolated func apply(to bodyDict: inout [String: Any]) {
		switch self {
		case .reasoningEffortNone:
			bodyDict["reasoning_effort"] = "none"
		case .reasoningEffortLow:
			bodyDict["reasoning_effort"] = "low"
		case .enableThinkingFalse:
			bodyDict["enable_thinking"] = false
		case .omit:
			break
		}
	}

	nonisolated static func initialStrategy(
		baseURL: String,
		model: String,
		mode: TranslationThinkingMode
	) -> TranslationThinkingStrategy {
		switch mode {
		case .providerDefault:
			return .omit
		case .low:
			return .reasoningEffortLow
		case .minimize:
			let lowerHost = URL(string: baseURL)?.host?.lowercased() ?? baseURL.lowercased()
			if lowerHost.contains("dashscope.aliyuncs.com")
				|| lowerHost.contains("siliconflow")
				|| lowerHost.contains("volces.com")
				|| lowerHost.contains("bigmodel.cn") {
				return .enableThinkingFalse
			}

			let lowerModel = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
			// Models that require thinking to stay enabled (reject `"none"` with HTTP 400): start directly at `"low"`.
			if lowerModel.contains("gemini-2.5-pro")
				|| lowerModel.contains("gemini-3-pro")
				|| lowerModel == "o1" || lowerModel.hasPrefix("o1-") || lowerModel.contains("/o1")
				|| lowerModel == "o3" || lowerModel.hasPrefix("o3-") || lowerModel.contains("/o3")
				|| lowerModel.hasPrefix("o4-") || lowerModel.contains("/o4-") {
				return .reasoningEffortLow
			}

			// Legacy / non-reasoning models that reject `reasoning_effort`: skip sending it altogether.
			if lowerModel.contains("gpt-4o")
				|| lowerModel.contains("gpt-4.1")
				|| lowerModel.contains("gpt-4-")
				|| lowerModel.contains("gpt-3.5")
				|| lowerModel.contains("deepseek-chat")
				|| lowerModel.contains("claude-3-")
				|| lowerModel.contains("llama-3") {
				return .omit
			}

			return .reasoningEffortNone
		}
	}

	/// Determines the next safer fallback strategy when an endpoint returns HTTP 400.
	/// Returns `nil` if the error does not look related to thinking parameters or no fallback remains.
	nonisolated static func nextFallback(
		from current: TranslationThinkingStrategy,
		http400Message: String
	) -> TranslationThinkingStrategy? {
		guard current != .omit else {
			return nil
		}

		let msg = http400Message.lowercased()
		let looksParameterError = msg.contains("reasoning")
			|| msg.contains("thinking")
			|| msg.contains("effort")
			|| msg.contains("budget")
			|| msg.contains("unrecognized")
			|| msg.contains("unknown")
			|| msg.contains("unexpected")
			|| msg.contains("extra_forbidden")
			|| msg.contains("additional properties")
			|| msg.contains("unsupported")
			|| msg.contains("not allowed")
			|| msg.contains("invalid")

		guard looksParameterError else {
			return nil
		}

		switch current {
		case .reasoningEffortNone:
			let fieldUnsupported = msg.contains("unrecognized")
				|| msg.contains("unknown")
				|| msg.contains("unexpected")
				|| msg.contains("extra_forbidden")
				|| msg.contains("additional properties")
				|| (msg.contains("unsupported parameter") && msg.contains("reasoning_effort"))
			return fieldUnsupported ? .omit : .reasoningEffortLow
		case .reasoningEffortLow, .enableThinkingFalse:
			return .omit
		case .omit:
			return nil
		}
	}
}

// MARK: - Provider Implementation

final class OpenAICompatibleTranslationProvider: TranslationProvider {

	private static let logger = Logger(subsystem: Logger.nnwSubsystem, category: "OpenAITranslationProvider")

	private struct EndpointCapability: Sendable {
		var thinkingStrategy: TranslationThinkingStrategy
		var omitTemperature: Bool
		var omitJSONResponseFormat: Bool
	}

	private static let capabilityCache = Mutex<[String: EndpointCapability]>([:])

	let kind: TranslationProviderKind = .openAICompatible
	let supportsInlineMarkup = true
	var preferredConcurrency: Int {
		min(max(config.maxConcurrency, 1), 5)
	}

	private let config: OpenAICompatibleConfig
	private let apiKey: String?
	private let urlSession: URLSession

	init(config: OpenAICompatibleConfig, apiKey: String?) {
		self.config = config
		self.apiKey = apiKey
		let sessionConfig = URLSessionConfiguration.ephemeral
		let timeout = TimeInterval(min(max(config.requestTimeoutSeconds, 15), 120))
		sessionConfig.timeoutIntervalForRequest = timeout
		sessionConfig.timeoutIntervalForResource = timeout + 15
		self.urlSession = URLSession(configuration: sessionConfig)
	}

	private var capabilityCacheKey: String {
		let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
		return "\(config.normalizedBaseURL)|\(model)|\(config.thinkingMode.rawValue)"
	}

	private func resolvedInitialCapability() -> EndpointCapability {
		let key = capabilityCacheKey
		if let cached = Self.capabilityCache.withLock({ $0[key] }) {
			return cached
		}
		return EndpointCapability(
			thinkingStrategy: TranslationThinkingStrategy.initialStrategy(
				baseURL: config.normalizedBaseURL,
				model: config.model,
				mode: config.thinkingMode
			),
			omitTemperature: false,
			omitJSONResponseFormat: false
		)
	}

	private func recordWorkingCapability(_ capability: EndpointCapability) {
		let key = capabilityCacheKey
		Self.capabilityCache.withLock { $0[key] = capability }
	}

	func translateBatch(_ request: TranslationBatchRequest) async throws -> TranslationBatchOutput {
		try validateConfiguration()

		guard !request.segments.isEmpty else {
			return TranslationBatchOutput(translations: [:], usesInlineMarkup: true)
		}

		let cap = resolvedInitialCapability()
		var translated = try await performChatTranslation(
			segments: request.segments,
			articleTitle: request.articleTitle,
			targetLanguage: request.targetLanguage,
			useJSONResponseFormat: !cap.omitJSONResponseFormat,
			thinkingStrategy: cap.thinkingStrategy,
			includeTemperature: !cap.omitTemperature
		)

		// Recover any omitted segment IDs with a single lightweight retry pass for missing items.
		let missing = request.segments.filter { translated[$0.id]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true }
		if !missing.isEmpty && missing.count < request.segments.count {
			let updatedCap = resolvedInitialCapability()
			if let recovered = try? await performChatTranslation(
				segments: missing,
				articleTitle: request.articleTitle,
				targetLanguage: request.targetLanguage,
				useJSONResponseFormat: false,
				thinkingStrategy: updatedCap.thinkingStrategy,
				includeTemperature: !updatedCap.omitTemperature
			) {
				for (k, v) in recovered where !v.isEmpty {
					translated[k] = v
				}
			}
		}

		guard !translated.isEmpty else {
			throw ArticleTranslationError.invalidResponseFormat
		}

		return TranslationBatchOutput(translations: translated, usesInlineMarkup: true)
	}

	// MARK: - Connection Test & Model Discovery

	struct ConnectionTestResult: Sendable {
		let sampleTranslation: String
		let latencyMilliseconds: Int
	}

	static func testConnection(config: OpenAICompatibleConfig, apiKey: String?) async throws -> ConnectionTestResult {
		let provider = OpenAICompatibleTranslationProvider(config: config, apiKey: apiKey)
		let start = CFAbsoluteTimeGetCurrent()
		let sample = TranslatableSegment(id: "tx-test", plainText: "Hello, world!", markedText: "Hello, world!")
		let output = try await provider.translateBatch(
			TranslationBatchRequest(
				segments: [sample],
				articleTitle: nil,
				sourceLanguage: Locale.Language(identifier: "en"),
				targetLanguage: TranslationSettingsStore.shared.config.targetLanguage
			)
		)
		let elapsedMs = Int(((CFAbsoluteTimeGetCurrent() - start) * 1000).rounded())
		let resultText = output.translations["tx-test"] ?? output.translations.values.first ?? ""
		guard !resultText.isEmpty else {
			throw ArticleTranslationError.invalidResponseFormat
		}
		return ConnectionTestResult(sampleTranslation: resultText, latencyMilliseconds: elapsedMs)
	}

	static func fetchAvailableModels(config: OpenAICompatibleConfig, apiKey: String?) async throws -> [String] {
		guard let modelsURL = config.modelsURL else {
			throw ArticleTranslationError.invalidEndpointURL
		}
		var urlRequest = URLRequest(url: modelsURL)
		urlRequest.httpMethod = "GET"
		urlRequest.timeoutInterval = 15
		if let apiKey, !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
			urlRequest.setValue("Bearer \(apiKey.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
		}

		let (data, response) = try await URLSession.shared.data(for: urlRequest)
		guard let http = response as? HTTPURLResponse else {
			throw ArticleTranslationError.invalidResponseFormat
		}
		if http.statusCode == 401 {
			throw ArticleTranslationError.unauthorized
		}
		guard (200..<300).contains(http.statusCode) else {
			throw ArticleTranslationError.httpError(statusCode: http.statusCode, message: extractErrorMessage(from: data))
		}

		guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
			  let dataArray = json["data"] as? [[String: Any]] else {
			throw ArticleTranslationError.invalidResponseFormat
		}

		let ids = dataArray.compactMap { $0["id"] as? String }.sorted()
		return ids
	}

	// MARK: - Internal HTTP Pipeline

	private func validateConfiguration() throws {
		guard config.chatCompletionsURL != nil else {
			throw ArticleTranslationError.invalidEndpointURL
		}
		let trimmedModel = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !trimmedModel.isEmpty else {
			throw ArticleTranslationError.missingModelName
		}
		if config.preset.requiresAPIKey {
			let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
			guard !key.isEmpty else {
				throw ArticleTranslationError.missingAPIKey
			}
		}
	}

	private func performChatTranslation(
		segments: [TranslatableSegment],
		articleTitle: String?,
		targetLanguage: TranslationTargetLanguage,
		useJSONResponseFormat: Bool,
		thinkingStrategy: TranslationThinkingStrategy,
		includeTemperature: Bool
	) async throws -> [String: String] {
		guard let endpointURL = config.chatCompletionsURL else {
			throw ArticleTranslationError.invalidEndpointURL
		}

		let systemPrompt = config.effectiveSystemPrompt
			.replacingOccurrences(of: "{{target_language}}", with: targetLanguage.promptLanguageName)

		var payloadDict: [String: Any] = [
			"target_language": targetLanguage.promptLanguageName,
			"segments": segments.map { ["id": $0.id, "text": $0.markedText] }
		]
		if let articleTitle, !articleTitle.isEmpty {
			payloadDict["article_title_context"] = articleTitle
		}

		let userJSONData = try JSONSerialization.data(withJSONObject: payloadDict, options: [])
		let userContent = String(data: userJSONData, encoding: .utf8) ?? "{}"

		var bodyDict: [String: Any] = [
			"model": config.model.trimmingCharacters(in: .whitespacesAndNewlines),
			"messages": [
				["role": "system", "content": systemPrompt],
				["role": "user", "content": userContent]
			]
		]
		if includeTemperature {
			bodyDict["temperature"] = min(max(config.temperature, 0.0), 1.0)
		}
		if useJSONResponseFormat {
			bodyDict["response_format"] = ["type": "json_object"]
		}
		thinkingStrategy.apply(to: &bodyDict)

		let bodyData = try JSONSerialization.data(withJSONObject: bodyDict, options: [])

		var request = URLRequest(url: endpointURL)
		request.httpMethod = "POST"
		request.setValue("application/json", forHTTPHeaderField: "Content-Type")
		if let apiKey {
			let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
			if !trimmedKey.isEmpty {
				request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
			}
		}
		request.httpBody = bodyData

		let maxAttempts = 3
		for attempt in 0..<maxAttempts {
			try Task.checkCancellation()

			let (data, response): (Data, URLResponse)
			do {
				(data, response) = try await urlSession.data(for: request)
			} catch is CancellationError {
				throw ArticleTranslationError.cancelled
			} catch let urlError as URLError where urlError.code == .cancelled {
				throw ArticleTranslationError.cancelled
			} catch {
				if attempt < maxAttempts - 1 {
					try await Task.sleep(for: .milliseconds(500 * (attempt + 1)))
					continue
				}
				throw ArticleTranslationError.underlying(error.localizedDescription)
			}

			guard let http = response as? HTTPURLResponse else {
				throw ArticleTranslationError.invalidResponseFormat
			}

			if (200..<300).contains(http.statusCode) {
				guard let content = Self.extractAssistantContent(from: data) else {
					throw ArticleTranslationError.invalidResponseFormat
				}
				recordWorkingCapability(
					EndpointCapability(
						thinkingStrategy: thinkingStrategy,
						omitTemperature: !includeTemperature,
						omitJSONResponseFormat: !useJSONResponseFormat
					)
				)
				return TranslationJSONParser.parseTranslations(from: content)
			}

			if http.statusCode == 401 || http.statusCode == 403 {
				throw ArticleTranslationError.unauthorized
			}

			// Graceful HTTP 400 parameter fallbacks (response_format, thinking/reasoning, temperature).
			if http.statusCode == 400 {
				let rawErrMsg = Self.extractErrorMessage(from: data)
				let errMsg = rawErrMsg.lowercased()

				if useJSONResponseFormat && (errMsg.contains("response_format") || errMsg.contains("json_object")) {
					return try await performChatTranslation(
						segments: segments,
						articleTitle: articleTitle,
						targetLanguage: targetLanguage,
						useJSONResponseFormat: false,
						thinkingStrategy: thinkingStrategy,
						includeTemperature: includeTemperature
					)
				}

				if includeTemperature && errMsg.contains("temperature") {
					return try await performChatTranslation(
						segments: segments,
						articleTitle: articleTitle,
						targetLanguage: targetLanguage,
						useJSONResponseFormat: useJSONResponseFormat,
						thinkingStrategy: thinkingStrategy,
						includeTemperature: false
					)
				}

				if let fallbackStrategy = TranslationThinkingStrategy.nextFallback(from: thinkingStrategy, http400Message: rawErrMsg) {
					return try await performChatTranslation(
						segments: segments,
						articleTitle: articleTitle,
						targetLanguage: targetLanguage,
						useJSONResponseFormat: useJSONResponseFormat,
						thinkingStrategy: fallbackStrategy,
						includeTemperature: includeTemperature
					)
				}

				if useJSONResponseFormat && errMsg.contains("unsupported") {
					return try await performChatTranslation(
						segments: segments,
						articleTitle: articleTitle,
						targetLanguage: targetLanguage,
						useJSONResponseFormat: false,
						thinkingStrategy: thinkingStrategy,
						includeTemperature: includeTemperature
					)
				}
			}

			if http.statusCode == 429 || (500...599).contains(http.statusCode) {
				let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
				if attempt < maxAttempts - 1 {
					let delaySeconds = min(retryAfter ?? (1 << attempt), 8)
					try await Task.sleep(for: .seconds(delaySeconds))
					continue
				}
				if http.statusCode == 429 {
					throw ArticleTranslationError.rateLimited(retryAfterSeconds: retryAfter)
				}
			}

			let message = Self.extractErrorMessage(from: data)
			Self.logger.error("OpenAICompatibleTranslationProvider: HTTP \(http.statusCode, privacy: .public)")
			throw ArticleTranslationError.httpError(statusCode: http.statusCode, message: message)
		}

		throw ArticleTranslationError.invalidResponseFormat
	}

	private static func extractAssistantContent(from data: Data) -> String? {
		guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
			  let choices = json["choices"] as? [[String: Any]],
			  let firstChoice = choices.first,
			  let message = firstChoice["message"] as? [String: Any] else {
			return nil
		}
		if let content = message["content"] as? String {
			return content
		}
		// Some OpenAI-compatible endpoints return structured content parts arrays.
		if let parts = message["content"] as? [[String: Any]] {
			let joined = parts.compactMap { $0["text"] as? String }.joined()
			return joined.isEmpty ? nil : joined
		}
		return nil
	}

	private static func extractErrorMessage(from data: Data) -> String {
		if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
			if let errorObj = json["error"] as? [String: Any], let msg = errorObj["message"] as? String {
				return msg
			}
			if let msg = json["message"] as? String {
				return msg
			}
		}
		return String(data: data.prefix(240), encoding: .utf8) ?? ""
	}
}
