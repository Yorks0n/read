//
//  Motion.swift
//  NetNewsWire
//
//  Unified motion design tokens and interruptible animation helpers for macOS and iOS.
//

import Foundation
import QuartzCore

#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

@MainActor enum Motion {

	// MARK: - Duration Tokens

	/// Crisp feedback for small controls, hover overlays, indicator fades (140ms).
	static let micro: TimeInterval = 0.14

	/// Content crossfades, image reveal, cell state transitions (180ms).
	static let fast: TimeInterval = 0.18

	/// Primary transitions: article swap, Reader View swap, list updates, bar reveals (240ms).
	static let standard: TimeInterval = 0.24

	/// Spatial / modal choreography: hero image zoom, full-pane reveals (340ms).
	static let spatial: TimeInterval = 0.34

	/// Hover intent debounce to prevent flicker when scanning across links (55ms).
	static let hoverDebounce: TimeInterval = 0.055

	// MARK: - Timing Curves

	/// Editorial exponential ease-out: decisive start, quiet settle.
	static let easeOut = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)

	/// Balanced ease-in-out for symmetric layout changes.
	static let easeInOut = CAMediaTimingFunction(controlPoints: 0.4, 0.0, 0.2, 1.0)

	// MARK: - Accessibility

	static var reduceMotion: Bool {
		#if os(macOS)
		return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
		#elseif os(iOS)
		return UIAccessibility.isReduceMotionEnabled
		#else
		return false
		#endif
	}

	static func duration(_ base: TimeInterval, reducedFallback: TimeInterval = 0.0) -> TimeInterval {
		reduceMotion ? reducedFallback : base
	}

	// MARK: - Platform Helpers

	#if os(macOS)

	/// Runs an interruptible AppKit animation group honoring system Reduce Motion.
	static func animate(
		duration: TimeInterval = standard,
		timingFunction: CAMediaTimingFunction = easeOut,
		allowsImplicitAnimation: Bool = false,
		animations: () -> Void,
		completion: (@Sendable @MainActor () -> Void)? = nil
	) {
		let effectiveDuration = Self.duration(duration)
		if effectiveDuration <= 0 {
			animations()
			completion?()
			return
		}

		NSAnimationContext.runAnimationGroup({ context in
			context.duration = effectiveDuration
			context.timingFunction = timingFunction
			context.allowsImplicitAnimation = allowsImplicitAnimation
			animations()
		}, completionHandler: {
			guard let completion else {
				return
			}
			Task { @MainActor in
				completion()
			}
		})
	}

	/// Applies a subtle GPU-composited crossfade transition to a layer-backed view.
	static func crossfade(_ view: NSView, duration: TimeInterval = fast) {
		let effectiveDuration = Self.duration(duration, reducedFallback: 0.0)
		guard effectiveDuration > 0 else {
			return
		}
		view.wantsLayer = true
		let transition = CATransition()
		transition.type = .fade
		transition.duration = effectiveDuration
		transition.timingFunction = easeOut
		view.layer?.add(transition, forKey: "nnw.motion.crossfade")
	}

	#elseif os(iOS)

	/// Runs an interruptible UIKit ease-out animation honoring system Reduce Motion.
	static func animate(
		duration: TimeInterval = standard,
		options: UIView.AnimationOptions = [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState],
		animations: @escaping () -> Void,
		completion: ((Bool) -> Void)? = nil
	) {
		let effectiveDuration = Self.duration(duration)
		if effectiveDuration <= 0 {
			animations()
			completion?(true)
			return
		}

		UIView.animate(withDuration: effectiveDuration, delay: 0, options: options, animations: animations, completion: completion)
	}

	/// Runs a critically-damped or subtly bouncy spring animation honoring system Reduce Motion.
	static func spring(
		duration: TimeInterval = standard,
		bounce: CGFloat = 0.0,
		options: UIView.AnimationOptions = [.allowUserInteraction, .beginFromCurrentState],
		animations: @escaping () -> Void,
		completion: ((Bool) -> Void)? = nil
	) {
		if reduceMotion {
			animations()
			completion?(true)
			return
		}

		UIView.animate(springDuration: duration, bounce: bounce, initialSpringVelocity: 0.0, delay: 0.0, options: options, animations: animations, completion: completion)
	}

	/// Runs a smooth cross-dissolve transition on a view (honoring Reduce Motion).
	static func crossDissolve(
		_ view: UIView,
		duration: TimeInterval = fast,
		animations: @escaping () -> Void,
		completion: ((Bool) -> Void)? = nil
	) {
		let effectiveDuration = Self.duration(duration, reducedFallback: 0.0)
		if effectiveDuration <= 0 {
			animations()
			completion?(true)
			return
		}

		UIView.transition(
			with: view,
			duration: effectiveDuration,
			options: [.transitionCrossDissolve, .allowUserInteraction, .beginFromCurrentState],
			animations: animations,
			completion: completion
		)
	}

	#endif
}
