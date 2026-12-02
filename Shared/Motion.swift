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

	// MARK: - Duration Tokens (Rillink V1.0 Section 6)

	/// Hover background & on-demand button visibility (120ms).
	static let hover: TimeInterval = 0.12

	/// Crisp feedback for small controls, hover overlays, indicator fades (140ms).
	static let micro: TimeInterval = 0.14

	/// Content crossfades, image reveal, cell state transitions (180ms).
	static let fast: TimeInterval = 0.18

	/// Subscription folder expand / collapse & primary transitions (240ms).
	static let standard: TimeInterval = 0.24

	/// Article row removal & list reflow in Unread / Trash (260ms).
	static let rowRemoval: TimeInterval = 0.26

	/// Read / Unread title color fade & Magic Plus spring (300ms).
	static let readTransition: TimeInterval = 0.30

	/// Magic Plus button rotation & popover morph (300ms).
	static let magicPlus: TimeInterval = 0.30

	/// Focus mode enter / exit transition (340ms).
	static let spatial: TimeInterval = 0.34

	/// Management (2-pane) <-> Reading (3-pane) continuous layout transition (360ms).
	static let layoutTransition: TimeInterval = 0.36

	/// Hover intent debounce to prevent flicker when scanning across rows/links (55ms).
	static let hoverDebounce: TimeInterval = 0.055

	// MARK: - Timing Curves

	/// Editorial exponential ease-out: decisive start, quiet settle.
	static let easeOut = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)

	/// Balanced ease-in-out for symmetric layout changes.
	static let easeInOut = CAMediaTimingFunction(controlPoints: 0.4, 0.0, 0.2, 1.0)

	/// Smooth continuous pane morph curve (Section 6: 0.32, 0.72, 0, 1).
	static let easeLayout = CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0.0, 1.0)

	// MARK: - Accessibility

	static var reduceMotion: Bool {
		#if os(macOS)
		return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || AppDefaults.reduceMotionEnabled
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

	/// Interruptibly animates hover background, border, and shadow properties using the unified
	/// web-prototype curve (`120ms`, `cubic-bezier(0.22, 1, 0.36, 1)`), starting from live presentation state.
	static func animateHoverLayer(
		_ layer: CALayer?,
		backgroundColor: CGColor? = nil,
		borderColor: CGColor? = nil,
		shadowOpacity: Float? = nil,
		shadowRadius: CGFloat? = nil,
		shadowOffset: CGSize? = nil,
		animated: Bool = true,
		duration: TimeInterval = hover,
		timingFunction: CAMediaTimingFunction = easeOut
	) {
		guard let layer else {
			return
		}
		let dur = animated ? Self.duration(duration, reducedFallback: 0.0) : 0.0
		CATransaction.begin()
		CATransaction.setDisableActions(true)

		if let backgroundColor {
			if dur > 0 {
				let anim = CABasicAnimation(keyPath: "backgroundColor")
				anim.fromValue = layer.presentation()?.backgroundColor ?? layer.backgroundColor ?? NSColor.clear.cgColor
				anim.toValue = backgroundColor
				anim.duration = dur
				anim.timingFunction = timingFunction
				layer.add(anim, forKey: "rillink.hover.bg")
			} else if layer.backgroundColor != backgroundColor {
				layer.removeAnimation(forKey: "rillink.hover.bg")
			}
			layer.backgroundColor = backgroundColor
		}

		if let borderColor {
			if dur > 0 {
				let anim = CABasicAnimation(keyPath: "borderColor")
				anim.fromValue = layer.presentation()?.borderColor ?? layer.borderColor ?? NSColor.clear.cgColor
				anim.toValue = borderColor
				anim.duration = dur
				anim.timingFunction = timingFunction
				layer.add(anim, forKey: "rillink.hover.border")
			} else if layer.borderColor != borderColor {
				layer.removeAnimation(forKey: "rillink.hover.border")
			}
			layer.borderColor = borderColor
		}

		if let shadowOpacity {
			if dur > 0 {
				let anim = CABasicAnimation(keyPath: "shadowOpacity")
				anim.fromValue = layer.presentation()?.shadowOpacity ?? layer.shadowOpacity
				anim.toValue = shadowOpacity
				anim.duration = dur
				anim.timingFunction = timingFunction
				layer.add(anim, forKey: "rillink.hover.shadowOpacity")
			} else if layer.shadowOpacity != shadowOpacity {
				layer.removeAnimation(forKey: "rillink.hover.shadowOpacity")
			}
			layer.shadowOpacity = shadowOpacity
		}

		if let shadowRadius {
			if dur > 0 {
				let anim = CABasicAnimation(keyPath: "shadowRadius")
				anim.fromValue = layer.presentation()?.shadowRadius ?? layer.shadowRadius
				anim.toValue = shadowRadius
				anim.duration = dur
				anim.timingFunction = timingFunction
				layer.add(anim, forKey: "rillink.hover.shadowRadius")
			} else if layer.shadowRadius != shadowRadius {
				layer.removeAnimation(forKey: "rillink.hover.shadowRadius")
			}
			layer.shadowRadius = shadowRadius
		}

		if let shadowOffset {
			if dur > 0 {
				let anim = CABasicAnimation(keyPath: "shadowOffset")
				anim.fromValue = NSValue(size: layer.presentation()?.shadowOffset ?? layer.shadowOffset)
				anim.toValue = NSValue(size: shadowOffset)
				anim.duration = dur
				anim.timingFunction = timingFunction
				layer.add(anim, forKey: "rillink.hover.shadowOffset")
			} else if layer.shadowOffset != shadowOffset {
				layer.removeAnimation(forKey: "rillink.hover.shadowOffset")
			}
			layer.shadowOffset = shadowOffset
		}

		CATransaction.commit()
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
