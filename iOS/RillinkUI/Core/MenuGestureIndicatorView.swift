//
//  MenuGestureIndicatorView.swift
//  Rillink-iOS
//
//  Unread-inspired progressive three-dot to three-vertical-line gesture indicator (Spec Section 8).
//

import UIKit

@MainActor final class MenuGestureIndicatorView: UIView {

	private let barLayers: [CALayer] = [CALayer(), CALayer(), CALayer()]
	private var currentProgress: CGFloat = 0
	private var isArmedState = false

	override init(frame: CGRect) {
		super.init(frame: frame)
		commonInit()
	}

	required init?(coder: NSCoder) {
		super.init(coder: coder)
		commonInit()
	}

	private func commonInit() {
		isUserInteractionEnabled = false
		backgroundColor = .clear
		alpha = 0

		for bar in barLayers {
			bar.anchorPoint = CGPoint(x: 0.5, y: 0.5)
			layer.addSublayer(bar)
		}

		updateColors()
		registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
			self.updateColors()
		}
		NotificationCenter.default.addObserver(
			self,
			selector: #selector(handleAccentColorDidChange),
			name: .accentColorDidChange,
			object: nil
		)
	}

	@objc private func handleAccentColorDidChange() {
		updateColors()
	}

	func updateColors() {
		let tint = DesignTokens.Colors.accentAction.resolvedColor(with: traitCollection)
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		for bar in barLayers {
			bar.backgroundColor = tint.cgColor
		}
		CATransaction.commit()
	}

	override func layoutSubviews() {
		super.layoutSubviews()
		applyGeometry(progress: currentProgress, armed: isArmedState)
	}

	/// Updates the sequential 3-dot -> 3-vertical-line stretch based on drag progress in `0...1`.
	func update(progress: CGFloat, armed: Bool) {
		let clamped = min(max(progress, 0), 1)
		currentProgress = clamped
		isArmedState = armed
		alpha = clamped <= 0.01 ? 0 : min(1, clamped * 2.4)
		applyGeometry(progress: clamped, armed: armed)
	}

	func reset(animated: Bool) {
		currentProgress = 0
		isArmedState = false
		if animated && !Motion.reduceMotion {
			Motion.animate(duration: Motion.fast) {
				self.alpha = 0
				self.applyGeometry(progress: 0, armed: false)
			}
		} else {
			alpha = 0
			applyGeometry(progress: 0, armed: false)
		}
	}

	private func applyGeometry(progress: CGFloat, armed: Bool) {
		let dotSize = DesignTokens.Layout.indicatorDotDiameter
		let lineWidth = armed ? DesignTokens.Layout.indicatorLineWidth : 2.6
		let fullHeight = DesignTokens.Layout.indicatorLineHeight
		let spacing = DesignTokens.Layout.indicatorLineSpacing

		// Rightmost line stretches first (index 2 -> 1 -> 0 visually left-to-right;
		// index 0 is leftmost, index 2 is rightmost closest to screen edge).
		// As user swipes left, the dot entering first from the right edge stretches first,
		// followed sequentially by the middle and left dots.
		let centerX = bounds.midX
		let centerY = bounds.midY
		let xPositions: [CGFloat] = [
			centerX - spacing,
			centerX,
			centerX + spacing
		]

		// Activation windows for sequential stretch:
		// Rightmost (2): 0.05 -> 0.52
		// Middle    (1): 0.22 -> 0.76
		// Leftmost  (0): 0.42 -> 1.00
		let windows: [(start: CGFloat, end: CGFloat)] = [
			(0.42, 1.00),
			(0.22, 0.76),
			(0.05, 0.52)
		]

		CATransaction.begin()
		CATransaction.setDisableActions(true)

		for index in 0..<3 {
			let bar = barLayers[index]
			let window = windows[index]
			let appearProgress = min(max((progress - max(0, window.start - 0.14)) / 0.18, 0), 1)
			let stretchRaw = min(max((progress - window.start) / (window.end - window.start), 0), 1)
			// Smooth ease-out curve for crisp mechanical extension
			let stretch = 1.0 - pow(1.0 - stretchRaw, 2.2)

			let effectiveHeight: CGFloat
			if Motion.reduceMotion {
				effectiveHeight = dotSize + (fullHeight * 0.65 - dotSize) * stretch
			} else {
				effectiveHeight = dotSize + (fullHeight - dotSize) * stretch
			}

			let width = dotSize + (lineWidth - dotSize) * stretch
			bar.bounds = CGRect(x: 0, y: 0, width: width, height: effectiveHeight)
			bar.position = CGPoint(x: xPositions[index], y: centerY)
			bar.cornerRadius = width * 0.5
			bar.opacity = Float(appearProgress * (armed ? 1.0 : 0.88))
		}

		CATransaction.commit()
	}
}
