//
//  WebViewContentExtractor.swift
//  WebExtractor
//

#if canImport(WebKit)
import Foundation
import WebKit

/// Offscreen `WKWebView`-based L2 extractor for JavaScript-rendered / SPA web pages.
/// Works identically on macOS 15+ and iOS 18+.
@MainActor public final class WebViewContentExtractor: NSObject {

	private var webView: WKWebView?
	private var continuation: CheckedContinuation<ExtractedWebArticle, Error>?
	private var timeoutTask: Task<Void, Never>?
	private var requestedURL: URL?
	private let customScript: String?

	public init(customExtractorScript: String? = nil) {
		self.customScript = customExtractorScript
		super.init()
	}

	public func extract(url: URL, timeoutSeconds: TimeInterval = 15, settleDelayMilliseconds: UInt64 = 600) async throws -> ExtractedWebArticle {
		return try await withCheckedThrowingContinuation { continuation in
			self.continuation = continuation
			self.requestedURL = url

			let config = WKWebViewConfiguration()
			config.websiteDataStore = .nonPersistent()
			config.suppressesIncrementalRendering = false
			#if os(iOS)
			config.allowsInlineMediaPlayback = false
			config.mediaTypesRequiringUserActionForPlayback = .all
			#else
			config.mediaTypesRequiringUserActionForPlayback = .all
			#endif

			let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1024, height: 768), configuration: config)
			view.navigationDelegate = self
			view.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
			self.webView = view

			timeoutTask = Task { [weak self] in
				try? await Task.sleep(for: .seconds(timeoutSeconds))
				guard let self, self.continuation != nil else {
					return
				}
				self.finish(with: .failure(WebExtractionError.timeout))
			}

			var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeoutSeconds)
			request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
			view.load(request)

			// Store settle delay via associated flow on didFinish
			self.settleDelayMs = settleDelayMilliseconds
		}
	}

	private var settleDelayMs: UInt64 = 600

	private func finish(with result: Result<ExtractedWebArticle, Error>) {
		timeoutTask?.cancel()
		timeoutTask = nil
		webView?.stopLoading()
		webView?.navigationDelegate = nil
		webView = nil

		guard let continuation else {
			return
		}
		self.continuation = nil
		continuation.resume(with: result)
	}

	private func runDOMExtraction() async {
		guard let webView, let sourceURL = requestedURL else {
			finish(with: .failure(WebExtractionError.extractionFailed("WebView deallocated.")))
			return
		}

		try? await Task.sleep(for: .milliseconds(settleDelayMs))
		guard continuation != nil else {
			return
		}

		let script = customScript ?? Self.builtInDOMExtractorScript
		do {
			let rawResult = try await webView.evaluateJavaScript(script)
			guard let jsonString = rawResult as? String,
				  let data = jsonString.data(using: .utf8),
				  let payload = try? JSONDecoder().decode(DOMExtractionPayload.self, from: data) else {
				finish(with: .failure(WebExtractionError.extractionFailed("Invalid DOM extraction payload.")))
				return
			}

			let finalURL = webView.url ?? sourceURL
			let canonical = payload.canonicalURL.flatMap(URL.init(string:)).map(URLNormalizer.normalize)
				?? URLNormalizer.normalize(finalURL)
			let plainText = payload.plainText ?? HTMLContentExtractor.stripHTMLToPlainText(payload.contentHTML)
			let summary = payload.description?.isEmpty == false ? payload.description : String(plainText.prefix(240))

			let article = ExtractedWebArticle(
				canonicalURL: canonical,
				sourceURL: sourceURL,
				title: payload.title.isEmpty ? (canonical.host ?? canonical.absoluteString) : payload.title,
				author: payload.author,
				siteName: payload.siteName ?? canonical.host,
				datePublished: payload.published.flatMap(HTMLContentExtractor.parseISO8601Date),
				dateModified: payload.modified.flatMap(HTMLContentExtractor.parseISO8601Date),
				summary: summary,
				leadImageURL: payload.imageURL,
				contentHTML: payload.contentHTML,
				plainText: plainText,
				language: payload.language
			)
			finish(with: .success(article))
		} catch {
			finish(with: .failure(error))
		}
	}
}

extension WebViewContentExtractor: WKNavigationDelegate {

	public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
		Task { @MainActor in
			await self.runDOMExtraction()
		}
	}

	public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
		finish(with: .failure(error))
	}

	public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
		finish(with: .failure(error))
	}
}

private struct DOMExtractionPayload: Decodable {
	let title: String
	let author: String?
	let siteName: String?
	let description: String?
	let imageURL: String?
	let canonicalURL: String?
	let published: String?
	let modified: String?
	let language: String?
	let contentHTML: String
	let plainText: String?
}

private extension WebViewContentExtractor {

	/// Self-contained DOM extractor executed inside the rendered WKWebView.
	/// Removes hidden/boilerplate nodes, promotes lazy images, resolves relative URLs,
	/// and selects the highest-scoring readable container.
	static let builtInDOMExtractorScript = #"""
	(function() {
		function meta(names) {
			for (const n of names) {
				const el = document.querySelector(`meta[property="${n}"], meta[name="${n}"]`);
				if (el && el.content && el.content.trim()) return el.content.trim();
			}
			return null;
		}
		function absURL(raw) {
			if (!raw) return null;
			try { return new URL(raw, document.baseURI).href; } catch { return null; }
		}

		const canonicalEl = document.querySelector('link[rel="canonical"]');
		const canonicalURL = canonicalEl ? absURL(canonicalEl.getAttribute('href')) : document.location.href;
		const title = (document.querySelector('#activity-name')?.innerText?.trim()) || meta(['og:title', 'twitter:title']) || (document.querySelector('h1')?.innerText?.trim()) || document.title || '';
		const author = (document.querySelector('#js_name')?.innerText?.trim()) || meta(['author', 'article:author', 'twitter:creator']);
		const siteName = meta(['og:site_name', 'application-name']);
		const description = meta(['og:description', 'twitter:description', 'description']);
		const imageURL = absURL(meta(['og:image', 'twitter:image', 'twitter:image:src']));
		const published = meta(['article:published_time', 'pubdate', 'date']);
		const modified = meta(['article:modified_time', 'og:updated_time']);
		const language = document.documentElement.lang || null;

		let bestNode = document.querySelector('#js_content');
		if (!bestNode) {
			const selectors = [
				'article',
				'main',
				'.rich_media_content',
				'.entry-content',
				'.post-content',
				'.article-content',
				'.article-body',
				'.markdown-body',
				'.prose',
				'[role="main"]'
			];

			let bestScore = -1;
			const candidates = [];
			for (const sel of selectors) {
				document.querySelectorAll(sel).forEach(el => candidates.push(el));
			}
			if (candidates.length === 0 && document.body) {
				candidates.push(document.body);
			}

			for (const el of candidates) {
				const textLen = (el.innerText || '').trim().length;
				const pCount = el.querySelectorAll('p').length;
				const linkCount = el.querySelectorAll('a').length;
				let score = Math.min(textLen / 8, 500) + pCount * 20;
				if (textLen > 0 && linkCount > 8) {
					const density = linkCount / (textLen / 100);
					if (density > 2.5) score -= density * 30;
				}
				if (score > bestScore) {
					bestScore = score;
					bestNode = el;
				}
			}
		}

		const clone = (bestNode || document.body).cloneNode(true);
		const junkSelectors = 'script, style, noscript, template, nav, footer, aside, form, button, dialog, [aria-hidden="true"], .share, .comments, #comments, .related-posts';
		clone.querySelectorAll(junkSelectors).forEach(n => n.remove());

		clone.removeAttribute('style');
		clone.querySelectorAll('[style]').forEach(el => {
			if (el.style.visibility === 'hidden') el.style.removeProperty('visibility');
			if (el.style.opacity === '0') el.style.removeProperty('opacity');
		});

		function normalizeImageURL(raw) {
			if (!raw) return raw;
			let u = raw.trim();
			if (/^http:\/\/mmbiz\.(?:qpic|qlogo)\.cn\//i.test(u)) {
				u = 'https://' + u.slice(7);
			}
			if (/tp=wxpic/i.test(u)) {
				u = u.replace(/tp=wxpic/ig, 'tp=webp');
			}
			return u;
		}
		function shouldReplaceSrc(src, lazy) {
			if (!lazy) return false;
			if (!src) return true;
			const lowerSrc = src.trim().toLowerCase();
			if (!lowerSrc || lowerSrc.startsWith('data:') || lowerSrc.startsWith('about:') || lowerSrc.startsWith('javascript:')
				|| lowerSrc.includes('placeholder') || lowerSrc.includes('spacer') || lowerSrc.includes('blank.gif')
				|| lowerSrc.includes('grey.gif') || lowerSrc.includes('res.wx.qq.com')) {
				return true;
			}
			const lowerLazy = lazy.toLowerCase();
			if ((lowerLazy.includes('mmbiz.qpic.cn') || lowerLazy.includes('mmbiz.qlogo.cn')) && src !== lazy) {
				return true;
			}
			return false;
		}

		clone.querySelectorAll('img').forEach(img => {
			const lazy = img.getAttribute('data-src') || img.getAttribute('data-original') || img.getAttribute('data-lazy-src') || img.getAttribute('data-actualsrc') || img.getAttribute('data-original-src');
			const src = img.getAttribute('src');
			if (shouldReplaceSrc(src, lazy)) {
				img.setAttribute('src', lazy);
			}
			const resolved = normalizeImageURL(absURL(img.getAttribute('src')));
			if (resolved) img.setAttribute('src', resolved);
			if (img.style) {
				if (img.style.visibility === 'hidden') img.style.removeProperty('visibility');
				if (img.style.opacity === '0') img.style.removeProperty('opacity');
				if (img.style.height === '0px' || img.style.height === '0') img.style.removeProperty('height');
			}
			img.setAttribute('referrerpolicy', 'no-referrer');
			img.removeAttribute('srcset');
		});

		clone.querySelectorAll('a[href]').forEach(a => {
			const resolved = absURL(a.getAttribute('href'));
			if (resolved) a.setAttribute('href', resolved);
		});

		return JSON.stringify({
			title: title,
			author: author,
			siteName: siteName,
			description: description,
			imageURL: imageURL,
			canonicalURL: canonicalURL,
			published: published,
			modified: modified,
			language: language,
			contentHTML: clone.innerHTML,
			plainText: (clone.innerText || clone.textContent || '').trim()
		});
	})();
	"""#
}
#endif
