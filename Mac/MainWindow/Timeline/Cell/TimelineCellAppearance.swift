//
//  TimelineCellAppearance.swift
//  NetNewsWire
//
//  Rillink V1.0 article list typography, spacing, and density appearance tokens (Sections 3.3 & 5.1).
//

import AppKit
import Images

struct TimelineCellAppearance: Equatable {

	let density: TimelineDensity
	let isManagementMode: Bool
	let showIcon: Bool
	let showsLargeThumbnails: Bool

	let cellPadding: NSEdgeInsets
	let maxContentWidth: CGFloat

	let feedNameFont: NSFont
	let dateFont: NSFont
	let dateMarginLeft: CGFloat = 8.0

	let feedNameAndDateAboveTitle: Bool
	let feedNameAndDateBottomMargin: CGFloat = 4.0

	let titleFont: NSFont
	let titleBottomMargin: CGFloat = 4.0
	let numberOfLines: Int
	let showsSummary: Bool
	let textOnlyNumberOfLines: Int
	static let fullTitleMaximumNumberOfLines = 12
	static let fullTitleTextOnlyMaximumNumberOfLines = 4

	let textFont: NSFont
	let textOnlyFont: NSFont

	// Zero left indicator gutter: Color over Icons (Section 3.1).
	let unreadCircleDimension: CGFloat = 0.0
	let unreadCircleMarginRight: CGFloat = 0.0
	let starDimension: CGFloat = 0.0

	let drawsGrid = false

	let iconSize: NSSize
	let iconMarginLeft: CGFloat = 0.0
	let iconMarginRight: CGFloat = 8.0
	let iconAdjustmentTop: CGFloat = 2.0
	let iconCornerRadius: CGFloat = 4.0

	let thumbnailSize: NSSize = DesignTokens.Layout.comfortableThumbnailSize
	let thumbnailMaximumDimension: CGFloat = 72.0
	let thumbnailMarginLeft: CGFloat = 14.0
	let thumbnailCornerRadius: CGFloat = DesignTokens.Layout.thumbnailCornerRadius
	let largeThumbnailMarginBottom: CGFloat = 10.0
	let largeThumbnailMaxHeight: CGFloat = 220.0

	let boxLeftMargin: CGFloat

	init(
		density: TimelineDensity = AppDefaults.timelineDensity,
		isManagementMode: Bool = false,
		showIcon: Bool,
		textSize: TimelineTextSize,
		iconSize: IconSize,
		numberOfLines: Int,
		showsFullTitles: Bool,
		feedNameAndDateAboveTitle: Bool,
		showsLargeThumbnails: Bool
	) {
		self.density = density
		self.isManagementMode = isManagementMode

		let titlePointSize = textSize.pointSize
		let metaPointSize = max(11.0, min(13.0, titlePointSize - 3.0))
		let summaryPointSize = max(12.0, min(14.0, titlePointSize - 2.0))

		// Corrected hierarchy: Title Medium, Metadata & Summary Regular (Section 3.3).
		self.titleFont = NSFont.systemFont(ofSize: titlePointSize, weight: .medium)
		self.feedNameFont = NSFont.systemFont(ofSize: metaPointSize, weight: .regular)
		self.dateFont = NSFont.monospacedDigitSystemFont(ofSize: metaPointSize, weight: .regular)
		self.textFont = NSFont.systemFont(ofSize: summaryPointSize, weight: .regular)
		self.textOnlyFont = NSFont.systemFont(ofSize: titlePointSize, weight: .medium)

		self.showIcon = false // Clean left-aligned typography-first list without avatar clutter
		self.iconSize = iconSize.size
		self.feedNameAndDateAboveTitle = false // Title -> Metadata -> Optional Summary (Section 5.1)

		switch density {
		case .minimal:
			self.numberOfLines = 2
			self.showsSummary = false
			self.showsLargeThumbnails = false
			self.cellPadding = NSEdgeInsets(top: 9.0, left: isManagementMode ? 28.0 : 18.0, bottom: 9.0, right: isManagementMode ? 28.0 : 18.0)
		case .comfortable:
			self.numberOfLines = showsFullTitles ? Self.fullTitleMaximumNumberOfLines : 2
			self.showsSummary = !showsFullTitles
			self.showsLargeThumbnails = false
			self.cellPadding = NSEdgeInsets(top: 13.0, left: isManagementMode ? 28.0 : 18.0, bottom: 13.0, right: isManagementMode ? 28.0 : 18.0)
		case .editorial:
			self.numberOfLines = showsFullTitles ? Self.fullTitleMaximumNumberOfLines : 2
			self.showsSummary = !showsFullTitles
			self.showsLargeThumbnails = true
			self.cellPadding = NSEdgeInsets(top: 18.0, left: isManagementMode ? 28.0 : 18.0, bottom: 18.0, right: isManagementMode ? 28.0 : 18.0)
		}

		self.textOnlyNumberOfLines = 2
		self.maxContentWidth = DesignTokens.Layout.listManagementMaxContentWidth
		self.boxLeftMargin = self.cellPadding.left
	}

	func horizontalContentInset(for totalWidth: CGFloat) -> CGFloat {
		guard totalWidth > maxContentWidth + (cellPadding.left + cellPadding.right) else {
			return cellPadding.left
		}
		return floor((totalWidth - maxContentWidth) / 2.0)
	}
}

extension TimelineTextSize {

	private static let smallPointSize: CGFloat = 14
	private static let mediumPointSize: CGFloat = 15
	private static let largePointSize: CGFloat = 16
	private static let extraLargePointSize: CGFloat = 18
	private static let extraExtraLargePointSize: CGFloat = 20

	var pointSize: CGFloat {
		switch self {
		case .small:
			Self.smallPointSize
		case .medium:
			Self.mediumPointSize
		case .large:
			Self.largePointSize
		case .extraLarge:
			Self.extraLargePointSize
		case .extraExtraLarge:
			Self.extraExtraLargePointSize
		}
	}
}

extension NSEdgeInsets: @retroactive Equatable {

	public static func ==(lhs: NSEdgeInsets, rhs: NSEdgeInsets) -> Bool {
		return lhs.left == rhs.left && lhs.top == rhs.top && lhs.right == rhs.right && lhs.bottom == rhs.bottom
	}
}
