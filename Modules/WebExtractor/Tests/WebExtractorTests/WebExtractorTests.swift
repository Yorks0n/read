//
//  WebExtractorTests.swift
//  WebExtractorTests
//

import Foundation
import XCTest
import Articles
@testable import WebExtractor

final class WebExtractorTests: XCTestCase {

	func testURLNormalizationStripsTrackingAndFragment() throws {
		let raw = try XCTUnwrap(URL(string: "HTTPS://Example.COM:443/posts/hello/?utm_source=twitter&id=42&fbclid=abc#section-2"))
		let normalized = URLNormalizer.normalize(raw)
		XCTAssertEqual(normalized.absoluteString, "https://example.com/posts/hello?id=42")
	}

	func testHTMLExtractionParsesMetadataLazyImagesAndRelativeURLs() throws {
		let html = """
		<!doctype html>
		<html lang="zh-CN">
		<head>
			<title>Fallback Title</title>
			<meta property="og:title" content="Deep Dive into Swift Concurrency" />
			<meta property="og:description" content="A practical guide to actors and Sendable." />
			<meta property="og:image" content="/images/cover.png" />
			<meta name="author" content="Sample Author" />
			<meta property="article:published_time" content="2026-10-15T08:30:00Z" />
			<link rel="canonical" href="https://example.com/blog/swift-concurrency?utm_campaign=rss" />
		</head>
		<body>
			<nav><a href="/home">Home</a><a href="/about">About</a></nav>
			<article>
				<h1>Deep Dive into Swift Concurrency</h1>
				<p>Swift 6 brings strict concurrency checking to eliminate data races at compile time.</p>
				<p>Read more in <a href="/docs/actors">our actor guide</a>.</p>
				<img src="data:image/gif;base64,R0lGODlhAQABAAAAACw=" data-src="/assets/diagram.png" alt="Diagram" />
				<script>alert('xss')</script>
			</article>
			<footer>Copyright 2026</footer>
		</body>
		</html>
		"""

		let sourceURL = try XCTUnwrap(URL(string: "https://example.com/blog/swift-concurrency?utm_source=wechat"))
		let extractor = HTMLContentExtractor()
		let article = try extractor.extract(from: html, url: sourceURL)

		XCTAssertEqual(article.title, "Deep Dive into Swift Concurrency")
		XCTAssertEqual(article.author, "Sample Author")
		XCTAssertEqual(article.language, "zh-CN")
		XCTAssertEqual(article.canonicalURL.absoluteString, "https://example.com/blog/swift-concurrency")
		XCTAssertEqual(article.leadImageURL, "https://example.com/images/cover.png")
		XCTAssertNotNil(article.datePublished)
		XCTAssertTrue(article.contentHTML.contains("https://example.com/assets/diagram.png"))
		XCTAssertTrue(article.contentHTML.contains("https://example.com/docs/actors"))
		XCTAssertFalse(article.contentHTML.contains("alert('xss')"))
		XCTAssertFalse(article.contentHTML.contains("Copyright 2026"))

		let parsedItem = article.toParsedItem()
		XCTAssertEqual(parsedItem.feedURL, SyntheticFeedIdentifier.defaultReadLaterFeedURL)
		XCTAssertEqual(parsedItem.uniqueID, "https://example.com/blog/swift-concurrency")
		XCTAssertEqual(parsedItem.authors?.first?.name, "Sample Author")
	}

	func testJSONLDExtractionFallback() throws {
		let html = """
		<html>
		<head>
			<script type="application/ld+json">
			{
				"@context": "https://schema.org",
				"@type": "Article",
				"headline": "Structured Data Headline",
				"author": { "@type": "Person", "name": "Jane Doe" },
				"datePublished": "2026-11-01T12:00:00Z"
			}
			</script>
		</head>
		<body>
			<main>
				<p>First paragraph of a long technical essay explaining distributed systems and CRDTs.</p>
				<p>Second paragraph providing concrete implementation advice and benchmarks.</p>
			</main>
		</body>
		</html>
		"""
		let url = try XCTUnwrap(URL(string: "https://example.org/essay"))
		let article = try HTMLContentExtractor().extract(from: html, url: url)
		XCTAssertEqual(article.title, "Structured Data Headline")
		XCTAssertEqual(article.author, "Jane Doe")
		XCTAssertNotNil(article.datePublished)
	}

	func testWeChatArticleExtractsNestedSectionsUnhidesAndPromotesLazyImages() throws {
		let wechatHTML = """
		<!doctype html>
		<html>
		<head><title></title></head>
		<body>
			<h1 class="rich_media_title" id="activity-name">植物免疫与氮肥调控最新进展</h1>
			<a id="js_name">前沿文献速递</a>
			<script>var ct = "1763950000";</script>
			<div class="rich_media_content" id="js_content" style="visibility: hidden; opacity: 0;">
				<section style="padding: 12px; background-color: #ffffff; border-radius: 8px;">
					<div><p>第一段：内层嵌套 div 之前的正文内容。</p></div>
					<section><p style="color: #047857;">推荐理由：完整保留嵌套 section 与绿色强调文字。</p></section>
					<p><img data-src="https://mmbiz.qpic.cn/mmbiz_png/abc123/640?wx_fmt=png" /></p>
				</section>
			</div>
		</body>
		</html>
		"""
		let url = try XCTUnwrap(URL(string: "https://mp.weixin.qq.com/s/testArticleID"))
		let article = try HTMLContentExtractor().extract(from: wechatHTML, url: url)

		XCTAssertEqual(article.title, "植物免疫与氮肥调控最新进展")
		XCTAssertEqual(article.author, "前沿文献速递")
		XCTAssertNotNil(article.datePublished)
		XCTAssertTrue(article.contentHTML.contains("第一段：内层嵌套 div 之前的正文内容。"))
		XCTAssertTrue(article.contentHTML.contains("推荐理由：完整保留嵌套 section 与绿色强调文字。"))
		XCTAssertTrue(article.contentHTML.contains("color: #047857"))
		// Must have an actual standalone `src="..."` attribute, not merely `data-src="..."`.
		XCTAssertNotNil(
			article.contentHTML.range(
				of: #"(?<![A-Za-z0-9_:\-])src="https://mmbiz\.qpic\.cn/mmbiz_png/abc123/640\?wx_fmt=png""#,
				options: .regularExpression
			),
			"Expected standalone src attribute in extracted HTML, got: \(article.contentHTML)"
		)
		XCTAssertTrue(article.contentHTML.contains("referrerpolicy=\"no-referrer\""))
		XCTAssertFalse(article.contentHTML.contains("visibility: hidden"))
	}

	func testWeChatImagesHandleDataSrcBeforePlaceholderSrcAndNormalizeURLs() throws {
		let wechatHTML = """
		<!doctype html>
		<html>
		<head>
			<meta property="og:title" content="微信公众号图片测试" />
			<script>var msg_cdn_url = "http://mmbiz.qpic.cn/mmbiz_jpg/cover001/0?wx_fmt=jpeg";</script>
		</head>
		<body>
			<div class="rich_media_content" id="js_content" style="visibility: hidden !important; opacity: 0 !important;">
				<p><img class="rich_pages wxw-img" data-src="http://mmbiz.qpic.cn/sz_mmbiz_png/img$1/640?wx_fmt=png&amp;from=appmsg&amp;tp=wxpic" src="data:image/svg+xml,%3Csvg%3E%3C/svg%3E" srcset="placeholder.png 1x" /></p>
				<p><img class="rich_pages wxw-img" src="https://res.wx.qq.com/t/wx_fed/we-emoji/res/v1.3.10/assets/loading.gif" data-src="https://mmbiz.qpic.cn/mmbiz_jpg/img2/640?wx_fmt=jpeg&amp;from=appmsg" /></p>
			</div>
		</body>
		</html>
		"""
		let url = try XCTUnwrap(URL(string: "https://mp.weixin.qq.com/s/testWeChatImg"))
		let article = try HTMLContentExtractor().extract(from: wechatHTML, url: url)

		XCTAssertEqual(article.leadImageURL, "https://mmbiz.qpic.cn/mmbiz_jpg/cover001/0?wx_fmt=jpeg")
		XCTAssertTrue(article.contentHTML.contains(#"src="https://mmbiz.qpic.cn/sz_mmbiz_png/img$1/640?wx_fmt=png&amp;from=appmsg&amp;tp=webp""#))
		XCTAssertTrue(article.contentHTML.contains(#"src="https://mmbiz.qpic.cn/mmbiz_jpg/img2/640?wx_fmt=jpeg&amp;from=appmsg""#))
		XCTAssertFalse(article.contentHTML.contains("data:image/svg+xml"))
		XCTAssertFalse(article.contentHTML.contains("res.wx.qq.com"))
		XCTAssertFalse(article.contentHTML.contains("srcset="))
		XCTAssertFalse(article.contentHTML.contains("visibility: hidden"))
		XCTAssertFalse(article.contentHTML.contains("opacity: 0"))
	}
}
