//
//  TimelineCellLayout.swift
//  NetNewsWire
//
//  Clean zero-dot, left-aligned article list cell layout for Minimal, Comfortable, and Editorial densities.
//

import AppKit
import RSCore

@MainActor struct TimelineCellLayout {

	let width: CGFloat
	let height: CGFloat
	let contentOriginX: CGFloat
	let contentMaxX: CGFloat
	let feedNameRect: NSRect // Holds unified metadata line
	let dateRect: NSRect
	let titleRect: NSRect
	let numberOfLinesForTitle: Int
	let summaryRect: NSRect
	let textRect: NSRect
	let unreadIndicatorRect: NSRect
	let starRect: NSRect
	let iconImageRect: NSRect
	let thumbnailRect: NSRect
	let separatorRect: NSRect
	let paddingBottom: CGFloat

	init(width: CGFloat, height: CGFloat, cellData: TimelineCellData, appearance: TimelineCellAppearance) {
		self.width = width
		let insetX = appearance.horizontalContentInset(for: width)
		let contentWidth = max(40.0, floor(width - insetX * 2.0))
		self.contentOriginX = insetX
		self.contentMaxX = insetX + contentWidth

		var cursorY = appearance.cellPadding.top
		var calculatedThumbnailRect = NSRect.zero

		// Editorial density: 16:9 cover image above title.
		if appearance.density == .editorial && cellData.showThumbnail {
			let coverHeight = min(appearance.largeThumbnailMaxHeight, floor(contentWidth / DesignTokens.Layout.editorialThumbnailAspectRatio))
			if coverHeight > 20 {
				calculatedThumbnailRect = NSRect(x: insetX, y: cursorY, width: contentWidth, height: coverHeight)
				cursorY = calculatedThumbnailRect.maxY + appearance.largeThumbnailMarginBottom
			}
		}

		// Comfortable density: optional 72x54 right-side thumbnail aligned with title top.
		let hasSideThumbnail = (appearance.density == .comfortable) && cellData.showThumbnail
		let sideThumbnailWidth = hasSideThumbnail ? appearance.thumbnailSize.width : 0.0
		let sideThumbnailSpace = hasSideThumbnail ? (sideThumbnailWidth + appearance.thumbnailMarginLeft) : 0.0
		let textWidth = max(40.0, floor(contentWidth - sideThumbnailSpace))
		let textBoxOriginY = cursorY

		// 1. Title (or fallback text if no title)
		var rTitle = NSRect(x: insetX, y: cursorY, width: textWidth, height: 0)
		var titleLinesUsed = 0
		var rText = NSRect.zero

		if !cellData.title.isEmpty {
			let attributedTitle = cellData.attributedTitle.applyingBaseFont(appearance.titleFont)
			let sizeInfo = MultilineTextFieldSizer.size(for: attributedTitle, numberOfLines: appearance.numberOfLines, width: Int(textWidth))
			rTitle.size.height = sizeInfo.numberOfLinesUsed > 0 ? sizeInfo.size.height : 0
			titleLinesUsed = sizeInfo.numberOfLinesUsed
			if rTitle.size.height > 0 {
				cursorY = rTitle.maxY + appearance.titleBottomMargin
			}
		} else if !cellData.text.isEmpty {
			let sizeInfo = MultilineTextFieldSizer.size(for: cellData.text, font: appearance.textOnlyFont, numberOfLines: appearance.textOnlyNumberOfLines, width: Int(textWidth))
			rText = NSRect(x: insetX, y: cursorY, width: textWidth, height: sizeInfo.numberOfLinesUsed > 0 ? sizeInfo.size.height : 0)
			if rText.size.height > 0 {
				cursorY = rText.maxY + appearance.titleBottomMargin
			}
		}

		// 2. Metadata line (`Source · Relative Time · Est. reading time`)
		let metaText = cellData.metadataLine.isEmpty ? cellData.dateString : cellData.metadataLine
		let metaSize = SingleLineTextFieldSizer.size(for: metaText, font: appearance.feedNameFont)
		let rMeta = NSRect(x: insetX, y: cursorY, width: textWidth, height: metaSize.height)
		cursorY = rMeta.maxY

		// 3. Optional Summary (2 lines max in Comfortable / Editorial)
		var rSummary = NSRect.zero
		if appearance.showsSummary && titleLinesUsed > 0 && !cellData.text.isEmpty {
			cursorY += 5.0
			let sizeInfo = MultilineTextFieldSizer.size(for: cellData.text, font: appearance.textFont, numberOfLines: 2, width: Int(textWidth))
			if sizeInfo.numberOfLinesUsed > 0 {
				rSummary = NSRect(x: insetX, y: cursorY, width: textWidth, height: sizeInfo.size.height)
				cursorY = rSummary.maxY
			}
		}

		if hasSideThumbnail {
			let thumbX = floor(insetX + contentWidth - appearance.thumbnailSize.width)
			calculatedThumbnailRect = NSRect(
				x: thumbX,
				y: textBoxOriginY + 2.0,
				width: appearance.thumbnailSize.width,
				height: appearance.thumbnailSize.height
			)
		}

		self.feedNameRect = rMeta
		self.dateRect = NSRect.zero
		self.titleRect = rTitle
		self.numberOfLinesForTitle = titleLinesUsed
		self.summaryRect = rSummary
		self.textRect = rText
		self.unreadIndicatorRect = NSRect.zero
		self.starRect = NSRect.zero
		self.iconImageRect = NSRect.zero
		self.thumbnailRect = calculatedThumbnailRect
		self.separatorRect = NSRect.zero
		self.paddingBottom = appearance.cellPadding.bottom

		if height > 0.1 {
			self.height = height
		} else {
			let contentMaxY = max(cursorY, calculatedThumbnailRect.maxY)
			self.height = ceil(contentMaxY + appearance.cellPadding.bottom)
		}
	}

	static func height(for width: CGFloat, cellData: TimelineCellData, appearance: TimelineCellAppearance) -> CGFloat {
		let layout = TimelineCellLayout(width: width, height: 0.0, cellData: cellData, appearance: appearance)
		return layout.height
	}
}
