//
//  WebArticleExtractor.swift
//  WebExtractor
//

import Foundation

/// High-level facade coordinating L1 (HTTP + Swift) and L2 (offscreen WKWebView) web article extraction.
public struct WebArticleExtractor: Sendable {

	private let urlSession: URLSession
	private let htmlExtractor: HTMLContentExtractor
	private let minimumAcceptablePlainTextLength: Int

	public init(
		urlSession: URLSession = .shared,
		htmlExtractor: HTMLContentExtractor = HTMLContentExtractor(),
		minimumAcceptablePlainTextLength: Int = 220
	) {
		self.urlSession = urlSession
		self.htmlExtractor = htmlExtractor
		self.minimumAcceptablePlainTextLength = minimumAcceptablePlainTextLength
	}

	/// Extracts an article from already-fetched HTML (for example from a Safari Share Extension snapshot).
	public func extractFromHTML(_ html: String, url: URL) throws -> ExtractedWebArticle {
		try htmlExtractor.extract(from: html, url: url)
	}

	/// Downloads and extracts a web page into a clean, offline-ready `ExtractedWebArticle`.
	public func extract(url: URL, policy: WebExtractionPolicy = .automatic) async throws -> ExtractedWebArticle {
		guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
			throw WebExtractionError.invalidURL
		}

		switch policy {
		case .fastHTMLOnly:
			return try await extractViaHTTP(url: url)
		case .webViewOnly:
			#if canImport(WebKit)
			return try await extractViaWebView(url: url)
			#else
			return try await extractViaHTTP(url: url)
			#endif
		case .automatic:
			do {
				let fastArticle = try await extractViaHTTP(url: url)
				if fastArticle.plainText.count >= minimumAcceptablePlainTextLength {
					return fastArticle
				}
				#if canImport(WebKit)
				if let rendered = try? await extractViaWebView(url: url),
				   rendered.plainText.count > fastArticle.plainText.count {
					return rendered
				}
				#endif
				return fastArticle
			} catch {
				#if canImport(WebKit)
				return try await extractViaWebView(url: url)
				#else
				throw error
				#endif
			}
		}
	}

	private func extractViaHTTP(url: URL) async throws -> ExtractedWebArticle {
		var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
		request.setValue(
			"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
			forHTTPHeaderField: "User-Agent"
		)
		request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
		request.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")

		let (data, response) = try await urlSession.data(for: request)
		if let httpResponse = response as? HTTPURLResponse, !(200...299).contains(httpResponse.statusCode) {
			throw WebExtractionError.httpError(statusCode: httpResponse.statusCode)
		}

		let finalURL = response.url ?? url
		guard let html = decodeHTMLData(data, response: response) else {
			throw WebExtractionError.emptyResponse
		}

		return try htmlExtractor.extract(from: html, url: finalURL)
	}

	#if canImport(WebKit)
	@MainActor
	private func extractViaWebView(url: URL) async throws -> ExtractedWebArticle {
		let extractor = WebViewContentExtractor()
		return try await extractor.extract(url: url)
	}
	#endif

	private func decodeHTMLData(_ data: Data, response: URLResponse) -> String? {
		guard !data.isEmpty else {
			return nil
		}
		if let encodingName = response.textEncodingName {
			let cfEncoding = CFStringConvertIANACharSetNameToEncoding(encodingName as CFString)
			if cfEncoding != kCFStringEncodingInvalidId {
				let nsEncoding = CFStringConvertEncodingToNSStringEncoding(cfEncoding)
				if let decoded = String(data: data, encoding: String.Encoding(rawValue: nsEncoding)) {
					return decoded
				}
			}
		}
		if let utf8 = String(data: data, encoding: .utf8) {
			return utf8
		}
		let gb18030 = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
		if let decoded = String(data: data, encoding: String.Encoding(rawValue: gb18030)) {
			return decoded
		}
		return String(data: data, encoding: .isoLatin1)
	}
}
