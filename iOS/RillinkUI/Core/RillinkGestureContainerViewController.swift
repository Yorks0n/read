//
//  RillinkGestureContainerViewController.swift
//  Rillink-iOS
//
//  Root chromeless container managing:
//  - Single-column hierarchical UINavigationController (no permanent nav bar / toolbar)
//  - Global left-swipe gesture -> page translation + 3-dot indicator + release-to-trigger CAO
//  - Full-width right-swipe back navigation (interactive & cancellable)
//  - Long-press Contextual Action Overlay presentation
//

import UIKit

@MainActor final class RillinkGestureContainerViewController: UIViewController {

	let navigationHost: UINavigationController
	private let indicatorView = MenuGestureIndicatorView()
	private var activeOverlay: ContextualActionOverlayView?

	private(set) var gestureState: MenuGestureState = .idle
	private var didFireArmedHaptic = false
	private var activeGestureMode: HorizontalGestureMode = .none
	private var interactivePopTransition: UIPercentDrivenInteractiveTransition?

	private enum HorizontalGestureMode {
		case none
		case leftMenu
		case rightBack
	}

	private lazy var globalPanGesture: UIPanGestureRecognizer = {
		let pan = UIPanGestureRecognizer(target: self, action: #selector(handleGlobalPan(_:)))
		pan.delegate = self
		pan.maximumNumberOfTouches = 1
		return pan
	}()

	init(rootViewController: UIViewController) {
		self.navigationHost = UINavigationController(rootViewController: rootViewController)
		super.init(nibName: nil, bundle: nil)
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	override func viewDidLoad() {
		super.viewDidLoad()
		view.backgroundColor = DesignTokens.Colors.surfaceCanvas

		navigationHost.setNavigationBarHidden(true, animated: false)
		navigationHost.setToolbarHidden(true, animated: false)
		navigationHost.delegate = self
		navigationHost.interactivePopGestureRecognizer?.isEnabled = false

		// Indicator sits behind the shifting page on the right side, vertically centered.
		indicatorView.translatesAutoresizingMaskIntoConstraints = false
		view.addSubview(indicatorView)

		addChild(navigationHost)
		navigationHost.view.translatesAutoresizingMaskIntoConstraints = false
		view.addSubview(navigationHost.view)
		navigationHost.didMove(toParent: self)

		NSLayoutConstraint.activate([
			navigationHost.view.topAnchor.constraint(equalTo: view.topAnchor),
			navigationHost.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
			navigationHost.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
			navigationHost.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),

			indicatorView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
			indicatorView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
			indicatorView.widthAnchor.constraint(equalToConstant: DesignTokens.Layout.indicatorZoneWidth),
			indicatorView.heightAnchor.constraint(equalToConstant: 80)
		])

		view.addGestureRecognizer(globalPanGesture)

		registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
			self.view.backgroundColor = DesignTokens.Colors.surfaceCanvas
		}
	}

	// MARK: - Overlay Presentation

	var isOverlayPresented: Bool {
		activeOverlay != nil
	}

	/// Presents the unified right-aligned Contextual Action Overlay (used for both swipe release and long-press).
	func presentOverlay(
		screen: ActionMenuScreen,
		onDisplayChange: (() -> Void)? = nil,
		longPressScrubAnchor: CGPoint? = nil
	) {
		dismissOverlay(animated: false)

		let overlay = ContextualActionOverlayView(frame: view.bounds)
		overlay.translatesAutoresizingMaskIntoConstraints = false
		overlay.onDismissRequested = { [weak self] in
			self?.dismissOverlay(animated: true)
		}
		overlay.onDismissWithCompletion = { [weak self] completion in
			self?.dismissOverlay(animated: true, completion: completion)
		}
		overlay.onDisplayTypographyDidChange = onDisplayChange
		view.addSubview(overlay)

		NSLayoutConstraint.activate([
			overlay.topAnchor.constraint(equalTo: view.topAnchor),
			overlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
			overlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
			overlay.bottomAnchor.constraint(equalTo: view.bottomAnchor)
		])

		activeOverlay = overlay
		gestureState = .presented
		overlay.present(screen: screen, animated: true)

		if let anchorInContainer = longPressScrubAnchor {
			let anchorInOverlay = overlay.convert(anchorInContainer, from: view)
			overlay.beginLongPressScrub(at: anchorInOverlay)
		}
	}

	func updateLongPressScrub(at pointInContainer: CGPoint) {
		guard let overlay = activeOverlay else {
			return
		}
		let pointInOverlay = overlay.convert(pointInContainer, from: view)
		overlay.updateLongPressScrub(at: pointInOverlay)
	}

	func endLongPressScrub(at pointInContainer: CGPoint, cancelled: Bool) {
		guard let overlay = activeOverlay else {
			return
		}
		let pointInOverlay = overlay.convert(pointInContainer, from: view)
		overlay.endLongPressScrub(at: pointInOverlay, cancelled: cancelled)
	}

	func dismissOverlay(animated: Bool, completion: (() -> Void)? = nil) {
		guard let overlay = activeOverlay else {
			gestureState = .idle
			completion?()
			return
		}
		gestureState = .dismissing
		activeOverlay = nil
		overlay.dismiss(animated: animated) { [weak self] in
			overlay.removeFromSuperview()
			self?.gestureState = .idle
			completion?()
		}
	}

	// MARK: - Global Pan Gesture Handling

	@objc private func handleGlobalPan(_ gesture: UIPanGestureRecognizer) {
		guard activeOverlay == nil else {
			return
		}

		let translation = gesture.translation(in: view)
		let velocity = gesture.velocity(in: view)

		switch gesture.state {
		case .began:
			didFireArmedHaptic = false
			if translation.x < 0 || (translation.x == 0 && velocity.x < 0) {
				activeGestureMode = .leftMenu
				gestureState = .tracking(progress: 0)
			} else if navigationHost.viewControllers.count > 1 {
				activeGestureMode = .rightBack
				interactivePopTransition = UIPercentDrivenInteractiveTransition()
				interactivePopTransition?.completionCurve = .easeOut
				navigationHost.popViewController(animated: true)
			} else {
				activeGestureMode = .none
			}

		case .changed:
			switch activeGestureMode {
			case .leftMenu:
				handleLeftSwipeChanged(rawDeltaX: -translation.x)
			case .rightBack:
				let width = max(view.bounds.width, 1)
				let percent = min(max(translation.x / width, 0), 1)
				interactivePopTransition?.update(percent)
			case .none:
				break
			}

		case .ended, .cancelled, .failed:
			let endedNormally = (gesture.state == .ended)
			switch activeGestureMode {
			case .leftMenu:
				handleLeftSwipeEnded(completed: endedNormally)
			case .rightBack:
				let width = max(view.bounds.width, 1)
				let percent = translation.x / width
				let shouldFinish = endedNormally && (percent > 0.30 || velocity.x > 460)
				if shouldFinish {
					interactivePopTransition?.finish()
				} else {
					interactivePopTransition?.cancel()
				}
				interactivePopTransition = nil
			case .none:
				break
			}
			activeGestureMode = .none

		default:
			break
		}
	}

	private func handleLeftSwipeChanged(rawDeltaX: CGFloat) {
		let triggerDistance = DesignTokens.Layout.gestureTriggerDistance
		let maxNormalShift = DesignTokens.Layout.maxPageDisplacement

		let clampedDrag = max(0, rawDeltaX)
		let progress = min(clampedDrag / triggerDistance, 1.0)

		// Normal displacement up to 68pt, then logarithmic rubber-band damping (Spec Section 8.3).
		let pageShift: CGFloat
		if clampedDrag <= triggerDistance {
			pageShift = (clampedDrag / triggerDistance) * maxNormalShift
		} else {
			let excess = clampedDrag - triggerDistance
			let damped = 24.0 * (1.0 - exp(-excess / 90.0))
			pageShift = maxNormalShift + damped
		}

		if Motion.reduceMotion {
			navigationHost.view.transform = CGAffineTransform(translationX: -min(pageShift * 0.35, 24), y: 0)
		} else {
			navigationHost.view.transform = CGAffineTransform(translationX: -pageShift, y: 0)
		}

		let isNowArmed = clampedDrag >= triggerDistance
		if isNowArmed {
			gestureState = .armed
			if !didFireArmedHaptic {
				didFireArmedHaptic = true
				Haptics.impact(.light)
			}
		} else {
			gestureState = .tracking(progress: progress)
			// Pulling back below armed threshold cleanly disarms (Spec Section 8.1)
			if didFireArmedHaptic && clampedDrag < triggerDistance * 0.85 {
				didFireArmedHaptic = false
			}
		}

		indicatorView.update(progress: progress, armed: isNowArmed)
	}

	private func handleLeftSwipeEnded(completed: Bool) {
		let shouldTrigger = completed && gestureState == .armed
		gestureState = .releasing

		// Spring page smoothly back to origin (250-300ms damped spring, Spec Section 8.4)
		let springBack = {
			self.navigationHost.view.transform = .identity
		}

		if Motion.reduceMotion {
			springBack()
			indicatorView.reset(animated: false)
		} else {
			UIView.animate(
				withDuration: 0.28,
				delay: 0,
				usingSpringWithDamping: 0.86,
				initialSpringVelocity: 0.3,
				options: [.allowUserInteraction],
				animations: springBack
			)
			indicatorView.reset(animated: true)
		}

		guard shouldTrigger,
			  let participant = navigationHost.topViewController as? RillinkGestureParticipating,
			  let menuScreen = participant.menuScreenForGlobalSwipe() else {
			gestureState = .idle
			return
		}

		// Slight overlap (40ms) with page spring-back so motion feels continuous (Spec Section 8.4).
		let delay = Motion.reduceMotion ? 0.0 : 0.04
		DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
			self?.presentOverlay(screen: menuScreen)
		}
	}
}

// MARK: - UIGestureRecognizerDelegate

extension RillinkGestureContainerViewController: UIGestureRecognizerDelegate {

	func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
		guard gestureRecognizer === globalPanGesture else {
			return true
		}
		guard activeOverlay == nil else {
			return false
		}
		guard presentedViewController == nil else {
			return false
		}

		let velocity = globalPanGesture.velocity(in: view)
		// Vertical scrolling takes strict priority (Spec Section 7.2).
		guard abs(velocity.x) > abs(velocity.y) * 1.25, abs(velocity.x) > 12 else {
			return false
		}

		let isLeftSwipe = velocity.x < 0
		if !isLeftSwipe && navigationHost.viewControllers.count <= 1 {
			return false
		}

		let location = globalPanGesture.location(in: view)
		if let participant = navigationHost.topViewController as? RillinkGestureParticipating {
			return participant.shouldAllowGlobalSwipeGesture(at: location, in: view, isLeftSwipe: isLeftSwipe)
		}
		return true
	}

	func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
		false
	}
}

// MARK: - UINavigationControllerDelegate (Interactive Right-Swipe Pop)

extension RillinkGestureContainerViewController: UINavigationControllerDelegate {

	func navigationController(
		_ navigationController: UINavigationController,
		animationControllerFor operation: UINavigationController.Operation,
		from fromVC: UIViewController,
		to toVC: UIViewController
	) -> UIViewControllerAnimatedTransitioning? {
		if operation == .pop && interactivePopTransition != nil {
			return RillinkInteractivePopAnimator()
		}
		return nil
	}

	func navigationController(
		_ navigationController: UINavigationController,
		interactionControllerFor animationController: UIViewControllerAnimatedTransitioning
	) -> UIViewControllerInteractiveTransitioning? {
		interactivePopTransition
	}
}

@MainActor private final class RillinkInteractivePopAnimator: NSObject, UIViewControllerAnimatedTransitioning {

	func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
		Motion.duration(0.32, reducedFallback: 0.14)
	}

	func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
		guard let fromVC = transitionContext.viewController(forKey: .from),
			  let toVC = transitionContext.viewController(forKey: .to) else {
			transitionContext.completeTransition(false)
			return
		}

		let container = transitionContext.containerView
		let finalFrame = transitionContext.finalFrame(for: toVC)
		toVC.view.frame = finalFrame
		toVC.view.transform = CGAffineTransform(translationX: -finalFrame.width * 0.28, y: 0)
		container.insertSubview(toVC.view, belowSubview: fromVC.view)

		let shadowView = UIView(frame: finalFrame)
		shadowView.backgroundColor = UIColor.black.withAlphaComponent(0.14)
		container.insertSubview(shadowView, belowSubview: fromVC.view)

		UIView.animate(
			withDuration: transitionDuration(using: transitionContext),
			delay: 0,
			options: [.curveLinear],
			animations: {
				fromVC.view.transform = CGAffineTransform(translationX: finalFrame.width, y: 0)
				toVC.view.transform = .identity
				shadowView.alpha = 0
			},
			completion: { _ in
				shadowView.removeFromSuperview()
				fromVC.view.transform = .identity
				toVC.view.transform = .identity
				transitionContext.completeTransition(!transitionContext.transitionWasCancelled)
			}
		)
	}
}
