//
//  Haptics.swift
//  NetNewsWire-iOS
//
//  Lightweight tactile feedback helpers for reader micro-interactions.
//

import UIKit

@MainActor enum Haptics {

	private static let selectionGenerator = UISelectionFeedbackGenerator()
	private static let lightImpactGenerator = UIImpactFeedbackGenerator(style: .light)
	private static let softImpactGenerator = UIImpactFeedbackGenerator(style: .soft)
	private static let notificationGenerator = UINotificationFeedbackGenerator()

	/// Pre-warms the Taptic Engine so continuous scrub selection ticks fire with zero latency.
	static func prepareSelection() {
		selectionGenerator.prepare()
	}

	/// Subtle tick for state toggles (read/unread, filter toggle, disclosure).
	static func selection() {
		selectionGenerator.selectionChanged()
		selectionGenerator.prepare()
	}

	/// Crisp tactile tap for intentional editorial actions (star, Reader View, swipe/long-press menu trigger).
	static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
		switch style {
		case .light:
			lightImpactGenerator.prepare()
			lightImpactGenerator.impactOccurred()
		case .soft:
			softImpactGenerator.prepare()
			softImpactGenerator.impactOccurred()
		default:
			let generator = UIImpactFeedbackGenerator(style: style)
			generator.prepare()
			generator.impactOccurred()
		}
	}

	/// Semantic completion feedback (extraction error, destructive confirmation).
	static func notify(_ type: UINotificationFeedbackGenerator.FeedbackType) {
		notificationGenerator.notificationOccurred(type)
	}
}
