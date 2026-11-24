//
//  DetailViewController.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 7/26/15.
//  Copyright © 2015 Ranchero Software, LLC. All rights reserved.
//

import Foundation
import WebKit
import RSCore
import Articles
import RSWeb

enum DetailState: Equatable {
	case noSelection
	case multipleSelection
	case loading
	case article(Article, CGFloat?)
	case extracted(Article, ExtractedArticle, CGFloat?)
}

@MainActor protocol DetailViewControllerDelegate: AnyObject {
	func detailViewController(_ detailViewController: DetailViewController, mouseoverLinkDidChange link: String?)
}

final class DetailViewController: NSViewController, WKUIDelegate {

	@IBOutlet var containerView: DetailContainerView!
	@IBOutlet var linkOverlayView: DetailLinkOverlayView!

	weak var delegate: DetailViewControllerDelegate?

	/// Whether the hovered link shows in the floating overlay. The delegate gets the hovered link either way.
	var showsMouseoverLinkOverlay = true {
		didSet {
			if showsMouseoverLinkOverlay != oldValue {
				updateMouseoverLinkOverlay()
			}
		}
	}

	private lazy var regularWebViewController = createWebViewController()
	private var searchWebViewController: DetailWebViewController?
	private lazy var extractionProgressView = DetailExtractionProgressView()

	var windowState: DetailWindowState {
		currentWebViewController.windowState
	}

	private var currentWebViewController: DetailWebViewController! {
		didSet {
			let webview = currentWebViewController.view
			if containerView.contentView === webview {
				return
			}
			mouseoverLink = nil
			if oldValue != nil {
				Motion.crossfade(containerView, duration: Motion.micro)
			}
			containerView.contentView = webview
		}
	}

	private var mouseoverLink: String? {
		didSet {
			guard mouseoverLink != oldValue else {
				return
			}
			updateMouseoverLinkOverlay()
			delegate?.detailViewController(self, mouseoverLinkDidChange: mouseoverLink)
		}
	}

	private var currentSourceMode: TimelineSourceMode = .regular {
		didSet {
			currentWebViewController = webViewController(for: currentSourceMode)
		}
	}

	private var detailStateForRegular: DetailState = .noSelection {
		didSet {
			webViewController(for: .regular).state = detailStateForRegular
		}
	}

	private var detailStateForSearch: DetailState = .noSelection {
		didSet {
			webViewController(for: .search).state = detailStateForSearch
		}
	}

	convenience init() {
		self.init(nibName: "DetailView", bundle: nil)
	}

	override func viewDidLoad() {
		currentWebViewController = regularWebViewController
		installExtractionProgressView()
		updateMouseoverLinkOverlay()
	}

	// MARK: - API

	func setExtracting(_ isExtracting: Bool) {
		guard isViewLoaded else {
			return
		}
		extractionProgressView.setAnimating(isExtracting)
	}

	func setState(_ state: DetailState, mode: TimelineSourceMode) {
		switch mode {
		case .regular:
			detailStateForRegular = state
		case .search:
			detailStateForSearch = state
		}
	}

	func showDetail(for mode: TimelineSourceMode) {
		currentSourceMode = mode
	}

	func stopMediaPlayback() {
		currentWebViewController.stopMediaPlayback()
	}

	func fetchSelectedHTML(_ completion: @escaping (String?) -> Void) {
		currentWebViewController.fetchSelectedHTML(completion)
	}

	func canScrollDown() async -> Bool {
		await currentWebViewController.canScrollDown()
	}

	func canScrollUp() async -> Bool {
		await currentWebViewController.canScrollUp()
	}

	override func scrollPageDown(_ sender: Any?) {
		currentWebViewController.scrollPageDown(sender)
	}

	override func scrollPageUp(_ sender: Any?) {
		currentWebViewController.scrollPageUp(sender)
	}

	// MARK: - Navigation

	func focus() {
		guard let window = currentWebViewController.webView.window else {
			return
		}
		window.makeFirstResponderUnlessDescendantIsFirstResponder(currentWebViewController.webView)
	}
}

// MARK: - DetailWebViewControllerDelegate

extension DetailViewController: DetailWebViewControllerDelegate {

	func mouseDidEnter(_ detailWebViewController: DetailWebViewController, link: String) {
		guard !link.isEmpty, detailWebViewController === currentWebViewController else {
			return
		}
		mouseoverLink = link
	}

	func mouseDidExit(_ detailWebViewController: DetailWebViewController) {
		guard detailWebViewController === currentWebViewController else {
			return
		}
		mouseoverLink = nil
	}
}

// MARK: - Private

private extension DetailViewController {

	func updateMouseoverLinkOverlay() {
		guard isViewLoaded else {
			return
		}
		linkOverlayView.mouseoverLink = showsMouseoverLinkOverlay ? mouseoverLink : nil
	}

	func createWebViewController() -> DetailWebViewController {
		let controller = DetailWebViewController()
		controller.delegate = self
		controller.state = .noSelection
		return controller
	}

	func installExtractionProgressView() {
		extractionProgressView.translatesAutoresizingMaskIntoConstraints = false
		containerView.addSubview(extractionProgressView)
		NSLayoutConstraint.activate([
			extractionProgressView.topAnchor.constraint(equalTo: containerView.safeAreaLayoutGuide.topAnchor),
			extractionProgressView.leadingAnchor.constraint(equalTo: containerView.safeAreaLayoutGuide.leadingAnchor),
			extractionProgressView.trailingAnchor.constraint(equalTo: containerView.safeAreaLayoutGuide.trailingAnchor),
			extractionProgressView.heightAnchor.constraint(equalToConstant: 2.0)
		])
	}

	func webViewController(for mode: TimelineSourceMode) -> DetailWebViewController {
		switch mode {
		case .regular:
			return regularWebViewController
		case .search:
			if searchWebViewController == nil {
				searchWebViewController = createWebViewController()
			}
			return searchWebViewController!
		}
	}
}

// MARK: - DetailExtractionProgressView

private final class DetailExtractionProgressView: NSView {

	private let trackLayer = CALayer()
	private let barLayer = CALayer()
	private var isAnimating = false

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		commonInit()
	}

	required init?(coder: NSCoder) {
		super.init(coder: coder)
		commonInit()
	}

	private func commonInit() {
		wantsLayer = true
		alphaValue = 0.0
		isHidden = true
		layer?.masksToBounds = true

		trackLayer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
		barLayer.backgroundColor = NSColor.controlAccentColor.cgColor
		barLayer.cornerRadius = 1.0
		layer?.addSublayer(trackLayer)
		layer?.addSublayer(barLayer)
	}

	override func layout() {
		super.layout()
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		trackLayer.frame = bounds
		let barWidth = max(bounds.width * 0.28, 72.0)
		barLayer.frame = CGRect(x: -barWidth, y: 0, width: barWidth, height: bounds.height)
		CATransaction.commit()
		if isAnimating {
			restartSweepAnimation()
		}
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		trackLayer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
		barLayer.backgroundColor = NSColor.controlAccentColor.cgColor
	}

	func setAnimating(_ animating: Bool) {
		guard animating != isAnimating else {
			return
		}
		isAnimating = animating

		if animating {
			isHidden = false
			needsLayout = true
			restartSweepAnimation()
			Motion.animate(duration: Motion.micro) {
				self.animator().alphaValue = 1.0
			}
		} else {
			Motion.animate(duration: Motion.micro, animations: {
				self.animator().alphaValue = 0.0
			}, completion: { [weak self] in
				guard let self, !self.isAnimating else {
					return
				}
				self.barLayer.removeAllAnimations()
				self.isHidden = true
			})
		}
	}

	private func restartSweepAnimation() {
		barLayer.removeAllAnimations()
		guard !Motion.reduceMotion else {
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			barLayer.frame = bounds
			CATransaction.commit()
			return
		}
		let width = bounds.width
		guard width > 0 else {
			return
		}
		let barWidth = max(width * 0.28, 72.0)
		let animation = CABasicAnimation(keyPath: "position.x")
		animation.fromValue = -barWidth * 0.5
		animation.toValue = width + barWidth * 0.5
		animation.duration = 1.05
		animation.repeatCount = .infinity
		animation.timingFunction = Motion.easeInOut
		barLayer.add(animation, forKey: "nnw.extraction.sweep")
	}
}
