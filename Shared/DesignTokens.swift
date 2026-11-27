//
//  DesignTokens.swift
//  NetNewsWire
//
//  Rillink macOS V1.0 Design System tokens: colors, typography, spacing, radii, and elevation.
//

import Foundation

extension Notification.Name {
	static let timelineDensityDidChange = Notification.Name("TimelineDensityDidChangeNotification")
	static let readerTypographyDidChange = Notification.Name("ReaderTypographyDidChangeNotification")
}

#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// Article list display density modes (Section 5.1).
enum TimelineDensity: Int, CaseIterable, Identifiable, CustomStringConvertible, Sendable {
	case minimal = 0
	case comfortable = 1
	case editorial = 2

	var id: Int { rawValue }

	var description: String {
		switch self {
		case .minimal:
			NSLocalizedString("Minimal", comment: "Minimal timeline density")
		case .comfortable:
			NSLocalizedString("Comfortable", comment: "Comfortable timeline density")
		case .editorial:
			NSLocalizedString("Editorial", comment: "Editorial timeline density")
		}
	}
}

/// Reader typography font family selection (`Aa` Popover, Section 5.3).
enum ReaderFontFamily: String, CaseIterable, Identifiable, Sendable {
	case sans
	case serif

	var id: String { rawValue }

	var displayName: String {
		switch self {
		case .sans:
			NSLocalizedString("SF Pro", comment: "Sans-serif reader font")
		case .serif:
			NSLocalizedString("New York", comment: "Serif reader font")
		}
	}

	var cssFontStack: String {
		switch self {
		case .sans:
			return "-apple-system, BlinkMacSystemFont, \"SF Pro Text\", \"PingFang SC\", \"Hiragino Sans GB\", sans-serif"
		case .serif:
			return "\"New York\", \"Iowan Old Style\", \"Songti SC\", \"STSong\", Georgia, serif"
		}
	}
}

/// Reader line height presets (`Aa` Popover, Section 5.3).
enum ReaderLineHeight: Int, CaseIterable, Identifiable, Sendable {
	case compact = 0
	case standard = 1
	case relaxed = 2

	var id: Int { rawValue }

	var displayName: String {
		switch self {
		case .compact:
			NSLocalizedString("Compact", comment: "Compact line height")
		case .standard:
			NSLocalizedString("Standard", comment: "Standard line height")
		case .relaxed:
			NSLocalizedString("Relaxed", comment: "Relaxed line height")
		}
	}

	var cssValue: Double {
		switch self {
		case .compact: 1.55
		case .standard: 1.65
		case .relaxed: 1.75
		}
	}
}

/// Reader measure (max line width) presets (`Aa` Popover, Section 5.3).
enum ReaderMeasure: Int, CaseIterable, Identifiable, Sendable {
	case narrow = 0
	case standard = 1
	case wide = 2

	var id: Int { rawValue }

	var displayName: String {
		switch self {
		case .narrow:
			NSLocalizedString("Narrow", comment: "Narrow reading measure")
		case .standard:
			NSLocalizedString("Standard", comment: "Standard reading measure")
		case .wide:
			NSLocalizedString("Wide", comment: "Wide reading measure")
		}
	}

	var emValue: Int {
		switch self {
		case .narrow: 36
		case .standard: 42
		case .wide: 48
		}
	}
}

/// Source filter for aggregated collections (`Unread`, `All Articles`, `Archive`).
enum TimelineSourceFilter: Int, CaseIterable, Identifiable, Sendable {
	case all = 0
	case rss = 1
	case inbox = 2
	case newsletter = 3

	var id: Int { rawValue }

	var title: String {
		switch self {
		case .all:
			NSLocalizedString("All", comment: "All sources filter")
		case .rss:
			NSLocalizedString("RSS", comment: "RSS source filter")
		case .inbox:
			NSLocalizedString("Inbox", comment: "Inbox source filter")
		case .newsletter:
			NSLocalizedString("Newsletter", comment: "Newsletter source filter")
		}
	}
}

/// iOS article list density layout (Section 5.2: Standard default, Compact optional).
enum ArticleListStyle: Int, CaseIterable, Identifiable, Sendable {
	case standard = 0
	case compact = 1

	var id: Int { rawValue }

	var displayName: String {
		switch self {
		case .standard:
			NSLocalizedString("Standard", comment: "Standard article list layout")
		case .compact:
			NSLocalizedString("Compact", comment: "Compact article list layout")
		}
	}
}

/// iOS start page preference (Section 16).
enum StartPageOption: Int, CaseIterable, Identifiable, Sendable {
	case lastOpened = 0
	case home = 1
	case unread = 2
	case inbox = 3

	var id: Int { rawValue }

	var displayName: String {
		switch self {
		case .lastOpened:
			NSLocalizedString("Last Opened", comment: "Start page: last opened")
		case .home:
			NSLocalizedString("Home", comment: "Start page: Home")
		case .unread:
			NSLocalizedString("Unread", comment: "Start page: Unread")
		case .inbox:
			NSLocalizedString("Inbox", comment: "Start page: Inbox")
		}
	}
}

/// Timeline ordering modes (Section 11.2).
enum TimelineOrderingMode: Int, CaseIterable, Identifiable, Sendable {
	case newestFirst = 0
	case oldestFirst = 1
	case recentlyArchived = 2

	var id: Int { rawValue }

	var displayName: String {
		switch self {
		case .newestFirst:
			NSLocalizedString("Newest First", comment: "Sort newest first")
		case .oldestFirst:
			NSLocalizedString("Oldest First", comment: "Sort oldest first")
		case .recentlyArchived:
			NSLocalizedString("Recently Archived", comment: "Sort recently archived")
		}
	}
}

/// Timeline grouping modes (Section 11.2).
enum TimelineGroupingMode: Int, CaseIterable, Identifiable, Sendable {
	case byDate = 0
	case bySource = 1
	case none = 2

	var id: Int { rawValue }

	var displayName: String {
		switch self {
		case .byDate:
			NSLocalizedString("By Date", comment: "Group by date")
		case .bySource:
			NSLocalizedString("By Source", comment: "Group by source")
		case .none:
			NSLocalizedString("No Grouping", comment: "No grouping")
		}
	}
}

/// iOS customizable accent color options (Section 16).
enum AccentColorOption: Int, CaseIterable, Identifiable, Sendable {
	case blue = 0
	case indigo = 1
	case sage = 2
	case amber = 3
	case graphite = 4

	var id: Int { rawValue }

	var displayName: String {
		switch self {
		case .blue:
			NSLocalizedString("Blue", comment: "Blue accent color")
		case .indigo:
			NSLocalizedString("Indigo", comment: "Indigo accent color")
		case .sage:
			NSLocalizedString("Sage", comment: "Sage accent color")
		case .amber:
			NSLocalizedString("Amber", comment: "Amber accent color")
		case .graphite:
			NSLocalizedString("Graphite", comment: "Graphite accent color")
		}
	}

	var lightHex: UInt32 {
		switch self {
		case .blue: 0x3984E9
		case .indigo: 0x5B6EE1
		case .sage: 0x5C9476
		case .amber: 0xCC8B2C
		case .graphite: 0x5A6370
		}
	}

	var darkHex: UInt32 {
		switch self {
		case .blue: 0x6098E9
		case .indigo: 0x8090F0
		case .sage: 0x7EB898
		case .amber: 0xE1A53E
		case .graphite: 0x929AA6
		}
	}
}

#if os(iOS)

extension Notification.Name {
	static let accentColorDidChange = Notification.Name("RillinkAccentColorDidChangeNotification")
	static let articleListStyleDidChange = Notification.Name("RillinkArticleListStyleDidChangeNotification")
	static let timelineGroupingDidChange = Notification.Name("RillinkTimelineGroupingDidChangeNotification")
	static let folderOrderDidChange = Notification.Name("RillinkFolderOrderDidChangeNotification")
	static let hideReadItemsDidChange = Notification.Name("RillinkHideReadItemsDidChangeNotification")
}

@MainActor enum DesignTokens {

	// MARK: - Colors (iOS Spec Section 17.1 & 17.2 + macOS Alignment)

	@MainActor enum Colors {

		private nonisolated static func dynamic(light: UIColor, dark: UIColor) -> UIColor {
			UIColor { traits in
				traits.userInterfaceStyle == .dark ? dark : light
			}
		}

		static func hex(_ value: UInt32, alpha: CGFloat = 1.0) -> UIColor {
			let r = CGFloat((value >> 16) & 0xFF) / 255.0
			let g = CGFloat((value >> 8) & 0xFF) / 255.0
			let b = CGFloat(value & 0xFF) / 255.0
			return UIColor(red: r, green: g, blue: b, alpha: alpha)
		}

		// Base Surfaces (Section 17.1)
		static let surfaceCanvas = dynamic(light: hex(0xFFFFFF), dark: hex(0x24262B))
		static let surfaceSecondary = dynamic(light: hex(0xF5F5F7), dark: hex(0x2C3037))
		static let surfaceOverlay = dynamic(light: hex(0xE8EAED, alpha: 0.88), dark: hex(0x30343B, alpha: 0.88))
		static let surfaceMenuRow = dynamic(light: hex(0xFAFAFB), dark: hex(0x383C44))
		static let surfaceHighlight = dynamic(light: hex(0x292E35, alpha: 0.055), dark: hex(0xE9EBEF, alpha: 0.07))
		static let surfaceSelection = dynamic(light: hex(0xE9EDF3), dark: hex(0x414751))
		static let borderHairline = dynamic(light: hex(0xE7E9ED), dark: UIColor.white.withAlphaComponent(0.08))

		// Typography (Section 17.1 — Read vs Unread color-only distinction)
		static let textPrimary = dynamic(light: hex(0x292E35), dark: hex(0xE9EBEF))
		static let textSecondary = dynamic(light: hex(0x68707C), dark: hex(0xB5BBC4))
		static let textRead = dynamic(light: hex(0x858D99), dark: hex(0x858A94))
		static let textMetadata = dynamic(light: hex(0x87919F), dark: hex(0x929AA6))

		// Action Accent (respects Settings -> Appearance -> Accent Color)
		static var accentAction: UIColor {
			let option = AppDefaults.accentColorOption
			return dynamic(light: hex(option.lightHex), dark: hex(option.darkHex))
		}

		static var accentActionSoft: UIColor {
			let option = AppDefaults.accentColorOption
			return dynamic(light: hex(option.lightHex, alpha: 0.12), dark: hex(option.darkHex, alpha: 0.18))
		}

		static let destructive = dynamic(light: hex(0xD25555), dark: hex(0xE27676))

		// 5% System Collection Semantic Colors (Section 17.2)
		static let semanticInbox = hex(0x5199DB)
		static let semanticNewsletter = hex(0xA497CC)
		static let semanticUnread = hex(0xE1A53E)
		static let semanticAll = hex(0x8BAABB)
		static let semanticArchive = hex(0x8AB39E)
		static let semanticTrash = hex(0xA4ACB6)
	}

	// MARK: - Typography (Section 17.3 & 17.4 — Dynamic Type Aware)

	@MainActor enum Typography {

		private static func scaledFont(size: CGFloat, weight: UIFont.Weight, textStyle: UIFont.TextStyle) -> UIFont {
			let base = UIFont.systemFont(ofSize: size, weight: weight)
			return UIFontMetrics(forTextStyle: textStyle).scaledFont(for: base)
		}

		private static func scaledMonospacedDigits(size: CGFloat, weight: UIFont.Weight, textStyle: UIFont.TextStyle) -> UIFont {
			let base = UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
			return UIFontMetrics(forTextStyle: textStyle).scaledFont(for: base)
		}

		static var homeItem: UIFont { scaledFont(size: 17, weight: .regular, textStyle: .body) }
		static var homeSectionHeader: UIFont { scaledFont(size: 12, weight: .semibold, textStyle: .caption1) }
		static var homeCount: UIFont { scaledMonospacedDigits(size: 13.5, weight: .regular, textStyle: .footnote) }

		static var timelinePageTitle: UIFont { scaledFont(size: 34, weight: .bold, textStyle: .largeTitle) }
		static var timelineSubtitle: UIFont { scaledFont(size: 13.5, weight: .regular, textStyle: .footnote) }
		static var timelineSectionHeader: UIFont { scaledFont(size: 12, weight: .semibold, textStyle: .caption1) }
		static var timelineTitleStandard: UIFont { scaledFont(size: 17, weight: .medium, textStyle: .body) }
		static var timelineTitleCompact: UIFont { scaledFont(size: 16.5, weight: .medium, textStyle: .body) }
		static var timelineMeta: UIFont { scaledFont(size: 12.5, weight: .regular, textStyle: .caption1) }
		static var timelineSummary: UIFont { scaledFont(size: 13.5, weight: .regular, textStyle: .subheadline) }

		static var menuItem: UIFont { scaledFont(size: 17.5, weight: .regular, textStyle: .body) }
		static var menuItemEmphasized: UIFont { scaledFont(size: 17.5, weight: .medium, textStyle: .body) }
		static var menuHeaderTitle: UIFont { scaledFont(size: 19, weight: .semibold, textStyle: .headline) }
		static var menuHeaderSubtitle: UIFont { scaledFont(size: 13, weight: .regular, textStyle: .footnote) }
		static var menuSectionHeader: UIFont { scaledFont(size: 12, weight: .semibold, textStyle: .caption1) }
	}

	// MARK: - Spacing, Radii & Gesture Metrics (Sections 8.3, 17.3, 17.4)

	nonisolated enum Layout {
		static let homeHorizontalInset: CGFloat = 24
		static let homeRowHeight: CGFloat = 45
		static let homeSectionGap: CGFloat = 30
		static let homeIconSize: CGFloat = 20
		static let homeIconToTextSpacing: CGFloat = 14
		static let sectionHeaderTracking: CGFloat = 0.9

		static let timelineHorizontalInset: CGFloat = 22
		static let timelineStandardSpacing: CGFloat = 22
		static let timelineCompactSpacing: CGFloat = 14
		static let thumbnailSize: CGFloat = 60
		static let thumbnailCornerRadius: CGFloat = 6

		static let readableMaxWidth: CGFloat = 720
		static let minTouchTarget: CGFloat = 44

		// Gesture indicator parameters (Section 8.3)
		static let indicatorDotDiameter: CGFloat = 3.0
		static let indicatorLineWidth: CGFloat = 2.8
		static let indicatorLineHeight: CGFloat = 46.0
		static let indicatorLineSpacing: CGFloat = 11.0
		static let indicatorZoneWidth: CGFloat = 68.0
		static let maxPageDisplacement: CGFloat = 68.0
		static let gestureTriggerDistance: CGFloat = 96.0

		// Contextual Action Overlay parameters (Section 17.4)
		static let menuRowHeight: CGFloat = 52.0
		static let menuIconSize: CGFloat = 21.0
		static let menuRightInset: CGFloat = 22.0
		static let menuTextIconSpacing: CGFloat = 16.0
		static let menuGroupSpacing: CGFloat = 26.0
	}
}

#endif

#if os(macOS)

@MainActor enum DesignTokens {

	// MARK: - Colors (Section 3.2)

	@MainActor enum Colors {

		private nonisolated static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
			NSColor(name: nil) { appearance in
				let match = appearance.bestMatch(from: [.darkAqua, .aqua])
				return match == .darkAqua ? dark : light
			}
		}

		private static func hex(_ value: UInt32, alpha: CGFloat = 1.0) -> NSColor {
			let r = CGFloat((value >> 16) & 0xFF) / 255.0
			let g = CGFloat((value >> 8) & 0xFF) / 255.0
			let b = CGFloat(value & 0xFF) / 255.0
			return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
		}

		// Surfaces
		static let surfaceCanvas = dynamic(light: hex(0xFFFFFF), dark: hex(0x24262B))
		static let surfaceListPane = dynamic(light: hex(0xFAFAFB), dark: hex(0x272A30))
		static let surfaceSidebar = dynamic(light: hex(0xF3F4F6), dark: hex(0x2C3037))
		static let surfaceSelection = dynamic(light: hex(0xE9EDF3), dark: hex(0x414751))
		static let surfaceHover = dynamic(light: hex(0x292E35, alpha: 0.045), dark: hex(0xE9EBEF, alpha: 0.055))
		static let surfacePopover = dynamic(light: hex(0xFFFFFF, alpha: 0.96), dark: hex(0x2C3037, alpha: 0.96))

		// Borders
		static let borderHairline = dynamic(light: hex(0xE7E9ED), dark: NSColor.white.withAlphaComponent(0.08))
		static let borderPopover = dynamic(light: hex(0x292E35, alpha: 0.09), dark: NSColor.white.withAlphaComponent(0.10))

		// Typography
		static let textPrimary = dynamic(light: hex(0x292E35), dark: hex(0xE9EBEF))
		static let textSecondary = dynamic(light: hex(0x68707C), dark: hex(0xB5BBC4))
		static let textRead = dynamic(light: hex(0x858B95), dark: hex(0x858A94))
		static let textMetadata = dynamic(light: hex(0x818996), dark: hex(0x929AA6))

		// Action / Focus Accent
		static let accentAction = dynamic(light: hex(0x3984E9), dark: hex(0x6098E9))
		static let accentActionSoft = dynamic(light: hex(0x3984E9, alpha: 0.11), dark: hex(0x6098E9, alpha: 0.18))

		// 5% Semantic Colors
		static let semanticInbox = hex(0x518FCE)
		static let semanticNewsletter = hex(0xA08BC6)
		static let semanticUnread = hex(0xDFA846)
		static let semanticAll = hex(0x7C9CB2)
		static let semanticArchive = hex(0x77A78B)
		static let semanticTrash = hex(0x9CA2AB)

		// Gesture Colors
		static let gestureReadToggle = hex(0x7D9FC5)
		static let gestureDelete = hex(0xD68787)
	}

	// MARK: - Typography (Section 3.3)

	@MainActor enum Typography {
		static let pageTitle = NSFont.systemFont(ofSize: 30, weight: .bold)
		static let compactTitle = NSFont.systemFont(ofSize: 18, weight: .bold)
		static let sectionHeader = NSFont.systemFont(ofSize: 12, weight: .semibold)
		static let sidebarGroupHeader = NSFont.systemFont(ofSize: 11, weight: .semibold)
		static let sidebarItem = NSFont.systemFont(ofSize: 13.5, weight: .regular)
		static let sidebarCount = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)

		static let listTitle = NSFont.systemFont(ofSize: 15, weight: .medium)
		static let listMeta = NSFont.systemFont(ofSize: 12, weight: .regular)
		static let listSummary = NSFont.systemFont(ofSize: 13, weight: .regular)
		static let controlLabel = NSFont.systemFont(ofSize: 12, weight: .medium)
	}

	// MARK: - Layout, Spacing & Radii (Section 3.4 & 4)

	nonisolated enum Layout {
		static let grid: CGFloat = 4
		static let sidebarManagementWidth: CGFloat = 240
		static let sidebarReadingWidth: CGFloat = 220
		static let sidebarMinWidth: CGFloat = 212
		static let sidebarMaxWidth: CGFloat = 280

		static let listReadingWidth: CGFloat = 310
		static let listMinWidth: CGFloat = 270
		static let listManagementMaxContentWidth: CGFloat = 820

		static let detailMinWidth: CGFloat = 440

		static let selectionCornerRadius: CGFloat = 8
		static let thumbnailCornerRadius: CGFloat = 8
		static let popoverCornerRadius: CGFloat = 12
		static let pillCornerRadius: CGFloat = 999

		static let comfortableThumbnailSize = NSSize(width: 72, height: 54)
		static let editorialThumbnailAspectRatio: CGFloat = 16.0 / 9.0
	}
}

/// Layer-backed background view that reliably re-resolves dynamic `NSColor` tokens
/// on every macOS Light/Dark appearance transition via `performAsCurrentDrawingAppearance`.
final class DynamicSurfaceView: NSView {

	var fillColor: NSColor {
		didSet {
			applyFillColor(animated: false)
		}
	}

	override var wantsUpdateLayer: Bool {
		true
	}

	init(color: NSColor) {
		self.fillColor = color
		super.init(frame: .zero)
		wantsLayer = true
		applyFillColor(animated: false)
	}

	required init?(coder: NSCoder) {
		self.fillColor = DesignTokens.Colors.surfaceCanvas
		super.init(coder: coder)
		wantsLayer = true
		applyFillColor(animated: false)
	}

	func setFillColor(_ color: NSColor, animated: Bool, duration: CFTimeInterval = Motion.layoutTransition, timingFunction: CAMediaTimingFunction = Motion.easeLayout) {
		self.fillColor = color
		applyFillColor(animated: animated, duration: duration, timingFunction: timingFunction)
	}

	override func updateLayer() {
		applyFillColor(animated: false)
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		applyFillColor(animated: false)
		needsDisplay = true
	}

	private func applyFillColor(animated: Bool, duration: CFTimeInterval = Motion.layoutTransition, timingFunction: CAMediaTimingFunction = Motion.easeLayout) {
		effectiveAppearance.performAsCurrentDrawingAppearance {
			Motion.animateHoverLayer(
				layer,
				backgroundColor: fillColor.cgColor,
				animated: animated,
				duration: duration,
				timingFunction: timingFunction
			)
		}
	}
}

#endif
