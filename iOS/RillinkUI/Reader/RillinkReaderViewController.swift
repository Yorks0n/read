//
//  RillinkReaderViewController.swift
//  Rillink-iOS
//
//  Chromeless immersive WKWebView Reader (Spec Sections 6, 7.2, 12):
//  - Zero permanent chrome (no nav bar, no bottom toolbar, no floating Aa/Share buttons)
//  - Reuses macOS HTML/CSS rendering & live Display typography variables
//  - Uses ArchiveStorage offline HTML when available
//  - Fixed ReadingSession queue with Up Next footer preview
//  - Automatic reading scroll position persistence & restoration
//  - Cooperative WKWebView gesture arbitration for horizontal code/table scrolls & text selection
//

import UIKit
import SwiftUI
@preconcurrency import WebKit
import SafariServices
import Articles
import Account
import RSCore
import RSWeb
import Images

@MainActor final class RillinkReaderViewController: UIViewController, RillinkGestureParticipating {

	weak var coordinator: RillinkAppCoordinator?
	let session: ReadingSession
	let translationController = ArticleTranslationController()

	private struct MessageName {
		static let openNextArticle = "openNextArticle"
		static let imageWasClicked = "imageWasClicked"
		static let imageWasShown = "imageWasShown"
		static let mediaSourceURLs = "mediaSourceURLs"
	}

	private var webView: WKWebView!
	private var articleExtractor: ArticleExtractor?
	private var extractedArticle: ExtractedArticle?
	private var isShowingExtractedArticle = false
	private var mediaSourceURLs = Set<String>()
	private var cachedTouchBlocksGlobalSwipe = false
	private var currentScrollY: Int = 0
	private let scrollSaveQueue = CoalescingQueue(name: "RillinkReaderScrollSave", interval: 0.4, maxInterval: 0.8)
	private let extractionProgressBar = UIProgressView(progressViewStyle: .bar)
	private let translationToastContainer = UIView()
	private let translationToastLabel = UILabel()
	private var translationToastWorkItem: DispatchWorkItem?
	private var translationHostController: UIHostingController<AppleTranslationHostView>?
	private var lastBoundRenderIdentity: String?

	var currentArticle: Article? {
		session.currentArticle
	}

	var activeExtractedHTML: String? {
		isShowingExtractedArticle ? extractedArticle?.content : nil
	}

	init(session: ReadingSession) {
		self.session = session
		super.init(nibName: nil, bundle: nil)
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	override func viewDidLoad() {
		super.viewDidLoad()
		view.backgroundColor = DesignTokens.Colors.surfaceCanvas
		setupWebView()
		setupExtractionProgressBar()
		setupTranslationInfrastructure()
		registerNotifications()
		renderCurrentArticle(animated: false)
	}

	override func viewWillAppear(_ animated: Bool) {
		super.viewWillAppear(animated)
		navigationController?.setNavigationBarHidden(true, animated: animated)
		navigationController?.setToolbarHidden(true, animated: animated)
	}

	override func viewWillDisappear(_ animated: Bool) {
		super.viewWillDisappear(animated)
		persistScrollProgress()
		webView?.findInteraction?.dismissFindNavigator()
		webView?.evaluateJavaScript("if (typeof stopMediaPlayback === 'function') { stopMediaPlayback(); }")
	}

	// MARK: - RillinkGestureParticipating (Spec Section 7.2)

	func menuScreenForGlobalSwipe() -> ActionMenuScreen? {
		guard let article = currentArticle else {
			return nil
		}
		return coordinator?.buildMenuScreen(for: .reader(article, isInTrash: session.isTrash))
	}

	func shouldAllowGlobalSwipeGesture(at point: CGPoint, in containerView: UIView, isLeftSwipe: Bool) -> Bool {
		// Allow right-swipe back freely from the left edge (within 40pt) even over wide elements.
		if !isLeftSwipe && point.x <= 40 {
			return true
		}
		if cachedTouchBlocksGlobalSwipe {
			return false
		}
		// Defer to active WKWebView text selection handles.
		if webView.findInteraction?.isFindNavigatorVisible == true {
			return false
		}
		return true
	}

	// MARK: - Setup

	private func setupWebView() {
		let config = WebViewConfiguration.configuration(with: RillinkReaderIconSchemeHandler())
		let ucc = config.userContentController
		ucc.add(WrapperScriptMessageHandler(self), name: MessageName.openNextArticle)
		ucc.add(WrapperScriptMessageHandler(self), name: MessageName.imageWasClicked)
		ucc.add(WrapperScriptMessageHandler(self), name: MessageName.imageWasShown)
		ucc.add(WrapperScriptMessageHandler(self), name: MessageName.mediaSourceURLs)
		ucc.add(WrapperScriptMessageHandler(self), contentWorld: .defaultClient, name: ArticleTranslationController.visibleBlocksMessageName)

		let web = WKWebView(frame: .zero, configuration: config)
		web.translatesAutoresizingMaskIntoConstraints = false
		web.isOpaque = false
		web.backgroundColor = DesignTokens.Colors.surfaceCanvas
		web.scrollView.backgroundColor = DesignTokens.Colors.surfaceCanvas
		web.scrollView.contentInsetAdjustmentBehavior = UIScrollView.ContentInsetAdjustmentBehavior.automatic
		web.scrollView.showsHorizontalScrollIndicator = false
		web.scrollView.delegate = self
		web.navigationDelegate = self
		web.uiDelegate = self
		web.isFindInteractionEnabled = true
		web.allowsBackForwardNavigationGestures = false

		// Lightweight touch-down probe so we know synchronously whether the finger started inside
		// a horizontally scrollable <pre>/<table> or active text selection.
		let probeGesture = RillinkTouchProbeGestureRecognizer { [weak self] point in
			self?.probeHorizontalScrollableContent(at: point)
		}
		probeGesture.cancelsTouchesInView = false
		probeGesture.delaysTouchesBegan = false
		probeGesture.delaysTouchesEnded = false
		web.addGestureRecognizer(probeGesture)

		view.addSubview(web)
		NSLayoutConstraint.activate([
			web.topAnchor.constraint(equalTo: view.topAnchor),
			web.leadingAnchor.constraint(equalTo: view.leadingAnchor),
			web.trailingAnchor.constraint(equalTo: view.trailingAnchor),
			web.bottomAnchor.constraint(equalTo: view.bottomAnchor)
		])
		self.webView = web

		registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
			self.view.backgroundColor = DesignTokens.Colors.surfaceCanvas
			self.webView.backgroundColor = DesignTokens.Colors.surfaceCanvas
			self.webView.scrollView.backgroundColor = DesignTokens.Colors.surfaceCanvas
			self.applyLiveTypography(animated: false)
		}
	}

	private func setupExtractionProgressBar() {
		extractionProgressBar.translatesAutoresizingMaskIntoConstraints = false
		extractionProgressBar.progressTintColor = DesignTokens.Colors.accentAction
		extractionProgressBar.trackTintColor = .clear
		extractionProgressBar.alpha = 0
		view.addSubview(extractionProgressBar)
		NSLayoutConstraint.activate([
			extractionProgressBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
			extractionProgressBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
			extractionProgressBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
			extractionProgressBar.heightAnchor.constraint(equalToConstant: 2)
		])
	}

	private func registerNotifications() {
		let center = NotificationCenter.default
		center.addObserver(self, selector: #selector(handleTypographyDidChange), name: .readerTypographyDidChange, object: nil)
		center.addObserver(self, selector: #selector(handleThemeDidChange), name: .CurrentArticleThemeDidChangeNotification, object: nil)
		center.addObserver(self, selector: #selector(handleAccentColorDidChange), name: .accentColorDidChange, object: nil)
		center.addObserver(self, selector: #selector(handleStatusesDidChange(_:)), name: .StatusesDidChange, object: nil)
	}

	private func setupTranslationInfrastructure() {
		let hostVC = UIHostingController(rootView: AppleTranslationHostView(bridge: translationController.appleBridge))
		addChild(hostVC)
		hostVC.view.backgroundColor = .clear
		hostVC.view.isUserInteractionEnabled = false
		hostVC.view.alpha = 0.01
		hostVC.view.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
		view.addSubview(hostVC.view)
		hostVC.didMove(toParent: self)
		translationHostController = hostVC

		// Lightweight floating toast pill for translation errors / same-language notices
		translationToastContainer.translatesAutoresizingMaskIntoConstraints = false
		translationToastContainer.backgroundColor = DesignTokens.Colors.surfaceMenuRow
		translationToastContainer.layer.cornerRadius = 12
		translationToastContainer.layer.borderWidth = 0.5
		translationToastContainer.layer.borderColor = DesignTokens.Colors.borderHairline.resolvedColor(with: traitCollection).cgColor
		translationToastContainer.layer.shadowColor = UIColor.black.cgColor
		translationToastContainer.layer.shadowOpacity = 0.14
		translationToastContainer.layer.shadowRadius = 10
		translationToastContainer.layer.shadowOffset = CGSize(width: 0, height: 4)
		translationToastContainer.alpha = 0
		translationToastContainer.isHidden = true

		translationToastLabel.translatesAutoresizingMaskIntoConstraints = false
		translationToastLabel.font = UIFont.systemFont(ofSize: 13, weight: .medium)
		translationToastLabel.textColor = DesignTokens.Colors.textPrimary
		translationToastLabel.numberOfLines = 2
		translationToastLabel.textAlignment = .center
		translationToastContainer.addSubview(translationToastLabel)

		let dismissTap = UITapGestureRecognizer(target: self, action: #selector(dismissTranslationToast))
		translationToastContainer.addGestureRecognizer(dismissTap)

		view.addSubview(translationToastContainer)
		NSLayoutConstraint.activate([
			translationToastContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
			translationToastContainer.centerXAnchor.constraint(equalTo: view.centerXAnchor),
			translationToastContainer.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 20),
			translationToastContainer.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -20),

			translationToastLabel.topAnchor.constraint(equalTo: translationToastContainer.topAnchor, constant: 9),
			translationToastLabel.bottomAnchor.constraint(equalTo: translationToastContainer.bottomAnchor, constant: -9),
			translationToastLabel.leadingAnchor.constraint(equalTo: translationToastContainer.leadingAnchor, constant: 14),
			translationToastLabel.trailingAnchor.constraint(equalTo: translationToastContainer.trailingAnchor, constant: -14)
		])

		translationController.onStateDidChange = { [weak self] _, progress in
			self?.updateTranslationProgressBar(for: progress)
		}
		translationController.onToastMessage = { [weak self] message, isError in
			self?.showTranslationToast(message: message, isError: isError)
		}
	}

	@objc private func handleStatusesDidChange(_ notification: Notification) {
		guard let article = currentArticle,
			  let changedIDs = notification.userInfo?[Account.UserInfoKey.articleIDs] as? Set<String>,
			  changedIDs.contains(article.articleID) else {
			return
		}
		translationController.updateArchivedFlag(article.status.starred)
	}

	private func updateTranslationProgressBar(for progress: TranslationProgressState) {
		guard articleExtractor == nil else {
			return
		}
		switch progress {
		case .preparing, .translating:
			extractionProgressBar.setProgress(Float(progress.fractionCompleted), animated: true)
			if extractionProgressBar.alpha < 1 {
				UIView.animate(withDuration: 0.16) {
					self.extractionProgressBar.alpha = 1
				}
			}
		case .completed:
			extractionProgressBar.setProgress(1.0, animated: true)
			UIView.animate(withDuration: 0.25, delay: 0.12) {
				self.extractionProgressBar.alpha = 0
			}
		case .idle, .skippedSameLanguage, .failed:
			UIView.animate(withDuration: 0.18) {
				self.extractionProgressBar.alpha = 0
			}
		}
	}

	private func showTranslationToast(message: String, isError: Bool) {
		translationToastWorkItem?.cancel()
		translationToastLabel.text = message
		translationToastLabel.textColor = isError ? DesignTokens.Colors.destructive : DesignTokens.Colors.textPrimary
		translationToastContainer.layer.borderColor = DesignTokens.Colors.borderHairline.resolvedColor(with: traitCollection).cgColor
		translationToastContainer.isHidden = false
		view.bringSubviewToFront(translationToastContainer)

		if isError {
			Haptics.notify(.warning)
		}

		UIView.animate(withDuration: 0.18) {
			self.translationToastContainer.alpha = 1
		}

		let workItem = DispatchWorkItem { [weak self] in
			self?.dismissTranslationToast()
		}
		translationToastWorkItem = workItem
		DispatchQueue.main.asyncAfter(deadline: .now() + 3.6, execute: workItem)
	}

	@objc private func dismissTranslationToast() {
		translationToastWorkItem?.cancel()
		translationToastWorkItem = nil
		guard !translationToastContainer.isHidden else {
			return
		}
		UIView.animate(withDuration: 0.18, animations: {
			self.translationToastContainer.alpha = 0
		}, completion: { [weak self] _ in
			self?.translationToastContainer.isHidden = true
		})
	}

	@objc private func handleTypographyDidChange() {
		applyLiveTypography(animated: true)
	}

	@objc private func handleThemeDidChange() {
		renderCurrentArticle(animated: true)
	}

	@objc private func handleAccentColorDidChange() {
		extractionProgressBar.progressTintColor = DesignTokens.Colors.accentAction
		applyLiveTypography(animated: false)
	}

	private func probeHorizontalScrollableContent(at pointInWebView: CGPoint) {
		cachedTouchBlocksGlobalSwipe = false
		let js = "typeof rillinkPointIsHorizontallyScrollable === 'function' ? rillinkPointIsHorizontallyScrollable(\(pointInWebView.x), \(pointInWebView.y)) : false"
		webView.evaluateJavaScript(js) { [weak self] result, _ in
			if let blocked = result as? Bool {
				self?.cachedTouchBlocksGlobalSwipe = blocked
			}
		}
	}

	// MARK: - Rendering & Live Typography

	func renderCurrentArticle(animated: Bool) {
		guard let article = currentArticle else {
			return
		}

		let renderIdentity = "\(article.accountID)|\(article.articleID)|\(isShowingExtractedArticle)"
		if lastBoundRenderIdentity != renderIdentity {
			lastBoundRenderIdentity = renderIdentity
			translationController.bind(webView: webView, article: article)
		}

		// Mark as read on opening if enabled in Settings (Spec Section 16).
		if AppDefaults.markAsReadOnOpening && !article.status.read && !session.isTrash {
			markArticles(Set([article]), statusKey: .read, flag: true)
		}

		let articleKey = Self.progressKey(for: article)
		let savedY = AppDefaults.savedReadingScrollY(for: articleKey)
		currentScrollY = savedY

		let theme = ArticleThemesManager.shared.currentTheme
		var rendering: ArticleRenderer.Rendering

		if isShowingExtractedArticle, let extracted = extractedArticle {
			rendering = ArticleRenderer.articleHTML(article: article, extractedArticle: extracted, theme: theme, routesThumbnailImages: false)
		} else {
			rendering = ArticleRenderer.articleHTML(article: article, theme: theme, routesThumbnailImages: false)
			// Prefer offline persisted archive HTML when available (Spec Section 15.1)
			if article.status.starred,
			   let archivedBody = ArchiveStorage.shared.archivedHTML(for: article),
			   !archivedBody.isEmpty {
				let replaced = replaceArticleBody(in: rendering.html, with: archivedBody)
				rendering = (rendering.style, replaced, rendering.title, rendering.baseURL)
			}
		}

		// Inject live baked typography + accent color CSS so first paint has zero flicker
		let bakedCSS = rendering.style + Self.bakedTypographyCSS(for: traitCollection)

		// Append editorial "NEXT" preview card at end of article when a next article exists (Spec Section 6.3)
		var finalBodyHTML = rendering.html
		if let next = session.nextArticle {
			finalBodyHTML += Self.upNextHTML(for: next)
		}

		let finalRendering: ArticleRenderer.Rendering = (bakedCSS, finalBodyHTML, rendering.title, rendering.baseURL)
		let pageHTML = ArticleRenderer.pageHTML(finalRendering, windowScrollY: savedY)

		if animated && !Motion.reduceMotion {
			let transition = CATransition()
			transition.type = .fade
			transition.duration = Motion.fast
			transition.timingFunction = Motion.easeOut
			webView.layer.add(transition, forKey: "rillink.reader.fade")
		}

		WebViewConfiguration.addContentBlockingRules(to: webView)
		webView.loadHTMLString(pageHTML, baseURL: URL(string: rendering.baseURL))
	}

	func applyLiveTypography(animated: Bool = true) {
		guard let webView else {
			return
		}
		let fontStack = AppDefaults.readerFontFamily.cssFontStack
			.replacingOccurrences(of: "\\", with: "\\\\")
			.replacingOccurrences(of: "'", with: "\\'")
		let size = AppDefaults.readerFontSize
		let lineHeight = AppDefaults.readerLineHeightValue
		let padding = AppDefaults.readerHorizontalMargin
		let accentHex = Self.currentAccentHex(for: traitCollection)
		let js = """
		if (typeof applyRillinkTypography === 'function') {
			applyRillinkTypography('\(fontStack)', \(size), \(lineHeight), \(padding), \(animated ? "true" : "false"));
		} else if (document.documentElement) {
			document.documentElement.style.setProperty('--rillink-font', '\(fontStack)');
			document.documentElement.style.setProperty('--rillink-size', '\(size)px');
			document.documentElement.style.setProperty('--rillink-lh', '\(lineHeight)');
			document.documentElement.style.setProperty('--rillink-padding', '\(padding)px');
		}
		if (document.documentElement) {
			document.documentElement.style.setProperty('--accent-color', '\(accentHex)');
			document.documentElement.style.setProperty('--primary-accent-color', '\(accentHex)');
			document.documentElement.style.setProperty('--secondary-accent-color', '\(accentHex)');
		}
		"""
		webView.evaluateJavaScript(js)
	}

	// MARK: - Reader Menu Commands

	func navigateToNextArticle() {
		persistScrollProgress()
		stopExtraction()
		guard session.moveToNext() != nil else {
			return
		}
		Haptics.selection()
		renderCurrentArticle(animated: true)
	}

	func navigateToPreviousArticle() {
		persistScrollProgress()
		stopExtraction()
		guard session.moveToPrevious() != nil else {
			return
		}
		Haptics.selection()
		renderCurrentArticle(animated: true)
	}

	/// Reloads or extracts full article text without overwriting an existing saved offline Archive copy (Spec Section 12).
	func reloadOrExtractArticle() {
		guard let article = currentArticle else {
			return
		}
		if isShowingExtractedArticle {
			isShowingExtractedArticle = false
			extractedArticle = nil
			renderCurrentArticle(animated: true)
			return
		}
		guard let link = article.preferredLink, let extractor = ArticleExtractor(link, delegate: self) else {
			renderCurrentArticle(animated: true)
			return
		}
		stopExtraction()
		articleExtractor = extractor
		extractionProgressBar.progress = 0.25
		UIView.animate(withDuration: 0.18) {
			self.extractionProgressBar.alpha = 1
		}
		extractor.process()
	}

	func presentFindInArticle() {
		webView.findInteraction?.presentFindNavigator(showingReplace: false)
	}

	func handleArticleRemovedFromSession() {
		stopExtraction()
		if session.removeCurrentAndAdvance() != nil {
			renderCurrentArticle(animated: true)
		} else {
			navigationController?.popViewController(animated: true)
		}
	}

	// MARK: - Helpers

	private func stopExtraction() {
		articleExtractor?.cancel()
		articleExtractor = nil
		extractedArticle = nil
		isShowingExtractedArticle = false
		extractionProgressBar.alpha = 0
	}

	private func persistScrollProgress() {
		guard let article = currentArticle else {
			return
		}
		AppDefaults.saveReadingScrollY(currentScrollY, for: Self.progressKey(for: article))
	}

	private static func progressKey(for article: Article) -> String {
		"\(article.accountID)|\(article.articleID)"
	}

	private static func currentAccentHex(for traits: UITraitCollection) -> String {
		let option = AppDefaults.accentColorOption
		let value = traits.userInterfaceStyle == .dark ? option.darkHex : option.lightHex
		return String(format: "#%06X", value)
	}

	private static func bakedTypographyCSS(for traits: UITraitCollection) -> String {
		let fontStack = AppDefaults.readerFontFamily.cssFontStack
			.replacingOccurrences(of: "<", with: "")
			.replacingOccurrences(of: ";", with: "")
			.replacingOccurrences(of: "}", with: "")
		let size = AppDefaults.readerFontSize
		let lh = AppDefaults.readerLineHeightValue
		let padding = AppDefaults.readerHorizontalMargin
		let accent = currentAccentHex(for: traits)
		return """
		\n:root {
			--rillink-font: \(fontStack);
			--rillink-size: \(size)px;
			--rillink-lh: \(lh);
			--rillink-padding: \(padding)px;
			--accent-color: \(accent);
			--primary-accent-color: \(accent);
			--secondary-accent-color: \(accent);
		}
		body {
			box-sizing: border-box !important;
			width: 100% !important;
			max-width: calc(860px - (var(--rillink-padding, 22px) - 16px) * 15) !important;
			margin-left: auto !important;
			margin-right: auto !important;
			padding-left: var(--rillink-padding, 22px) !important;
			padding-right: var(--rillink-padding, 22px) !important;
			font-family: var(--rillink-font) !important;
			font-size: var(--rillink-size) !important;
			line-height: var(--rillink-lh) !important;
			-webkit-text-size-adjust: none !important;
		}
		.articleBody,
		.article-body {
			font-family: var(--rillink-font) !important;
			font-size: var(--rillink-size) !important;
			line-height: var(--rillink-lh) !important;
		}
		html.rillink-typography-live body {
			transition: padding-left 180ms ease, padding-right 180ms ease, max-width 180ms ease;
		}
		html.rillink-typography-live .articleBody,
		html.rillink-typography-live .article-body {
			transition: font-size 140ms ease, line-height 140ms ease;
		}\n
		"""
	}

	private static func upNextHTML(for nextArticle: Article) -> String {
		let title = ArticleStringFormatter.shared.truncatedTitle(nextArticle).escapingHTML
		let meta = RillinkArticleMetadataFormatter.metadataLine(for: nextArticle, includeSource: true).escapingHTML
		let eyebrow = NSLocalizedString("NEXT", comment: "Next article card eyebrow").escapingHTML
		return """
		<div id="rillinkUpNextCard" class="rillinkUpNext" role="button" tabindex="0">
			<div class="rillinkUpNextEyebrow">\(eyebrow)</div>
			<div class="rillinkUpNextTitle">\(title)</div>
			<div class="rillinkUpNextMeta">\(meta)</div>
		</div>
		"""
	}

	private func replaceArticleBody(in templateHTML: String, with offlineBody: String) -> String {
		guard let startRange = templateHTML.range(of: "<div class=\"articleBody\">") else {
			return templateHTML
		}
		if let endRange = templateHTML.range(of: "</div>", options: .backwards, range: startRange.upperBound..<templateHTML.endIndex) {
			var result = templateHTML
			result.replaceSubrange(startRange.upperBound..<endRange.lowerBound, with: offlineBody)
			return result
		}
		return templateHTML
	}

	private func openExternalURL(_ url: URL) {
		if AppDefaults.useSystemBrowser {
			UIApplication.shared.open(url, options: [:])
		} else {
			UIApplication.shared.open(url, options: [.universalLinksOnly: true]) { [weak self] opened in
				guard !opened, let self, let safari = SFSafariViewController.safeSafariViewController(url) else {
					return
				}
				safari.overrideUserInterfaceStyle = self.traitCollection.userInterfaceStyle
				self.present(safari, animated: true)
			}
		}
	}
}

// MARK: - UIScrollViewDelegate

extension RillinkReaderViewController: UIScrollViewDelegate {

	func scrollViewDidScroll(_ scrollView: UIScrollView) {
		currentScrollY = max(0, Int(scrollView.contentOffset.y.rounded()))
		scrollSaveQueue.add(self, #selector(commitScrollProgress))
	}

	@objc private func commitScrollProgress() {
		persistScrollProgress()
	}
}

// MARK: - WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler

extension RillinkReaderViewController: WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {

	func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
		applyLiveTypography(animated: false)
		translationController.handlePageDidFinishLoading()
	}

	func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, preferences: WKWebpagePreferences, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
		preferences.allowsContentJavaScript = WebViewConfiguration.allowsContentJavaScript(for: currentArticle)
		preferences.preferredContentMode = .mobile

		guard navigationAction.navigationType == .linkActivated,
			  let url = navigationAction.request.url else {
			decisionHandler(.allow, preferences)
			return
		}

		if mediaSourceURLs.contains(url.absoluteString) {
			decisionHandler(.cancel, preferences)
			return
		}

		let scheme = url.scheme?.lowercased()
		if scheme == "http" || scheme == "https" {
			decisionHandler(.cancel, preferences)
			openExternalURL(url)
		} else if scheme == "mailto" || scheme == "tel" {
			decisionHandler(.cancel, preferences)
			UIApplication.shared.open(url, options: [:])
		} else {
			decisionHandler(.allow, preferences)
		}
	}

	func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
		if let url = navigationAction.request.url {
			openExternalURL(url)
		}
		return nil
	}

	func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
		switch message.name {
		case MessageName.openNextArticle:
			navigateToNextArticle()
		case MessageName.mediaSourceURLs:
			mediaSourceURLs = Set((message.body as? [String]) ?? [])
		case ArticleTranslationController.visibleBlocksMessageName:
			translationController.handleVisibleBlocksMessage(message.body)
		default:
			break
		}
	}
}

// MARK: - ArticleExtractorDelegate

extension RillinkReaderViewController: ArticleExtractorDelegate {

	func articleExtractionDidFail(with error: Error) {
		articleExtractor = nil
		UIView.animate(withDuration: 0.2) {
			self.extractionProgressBar.alpha = 0
		}
		Haptics.notify(.warning)
	}

	func articleExtractionDidComplete(extractedArticle: ExtractedArticle) {
		self.articleExtractor = nil
		self.extractedArticle = extractedArticle
		self.isShowingExtractedArticle = true
		extractionProgressBar.setProgress(1.0, animated: true)
		UIView.animate(withDuration: 0.25, delay: 0.12) {
			self.extractionProgressBar.alpha = 0
		}
		renderCurrentArticle(animated: true)
	}
}

// MARK: - Lightweight Touch Probe & HTML Escaping

private final class RillinkReaderIconSchemeHandler: NSObject, WKURLSchemeHandler {
	func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
		urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
	}
	func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}
}

private final class RillinkTouchProbeGestureRecognizer: UIGestureRecognizer {

	private let onTouchDown: (CGPoint) -> Void

	init(onTouchDown: @escaping (CGPoint) -> Void) {
		self.onTouchDown = onTouchDown
		super.init(target: nil, action: nil)
	}

	override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
		if let touch = touches.first, let view {
			onTouchDown(touch.location(in: view))
		}
		state = .failed
	}
}

private extension String {
	var escapingHTML: String {
		self
			.replacingOccurrences(of: "&", with: "&amp;")
			.replacingOccurrences(of: "<", with: "&lt;")
			.replacingOccurrences(of: ">", with: "&gt;")
			.replacingOccurrences(of: "\"", with: "&quot;")
	}
}
