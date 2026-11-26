//
//  SidebarCellAppearance.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 11/24/17.
//  Copyright © 2017 Ranchero Software. All rights reserved.
//

import AppKit

struct SidebarCellAppearance: Equatable {

	let imageSize: CGSize
	let imageMarginRight: CGFloat = 10.0
	let unreadCountMarginLeft: CGFloat = 10.0
	let textFieldFontSize: CGFloat
	let textFieldFont: NSFont

	private static let smallFontSize: CGFloat = 12.5
	private static let mediumFontSize: CGFloat = 14.0
	private static let largeFontSize: CGFloat = 15.5
	private static let extraLargeFontSize: CGFloat = 17.5
	private static let extraExtraLargeFontSize: CGFloat = 20.0

	private static let smallImageSize = CGSize(width: 15, height: 15)
	private static let mediumImageSize = CGSize(width: 17, height: 17)
	private static let largeImageSize = CGSize(width: 19, height: 19)
	private static let extraLargeImageSize = CGSize(width: 22, height: 22)
	private static let extraExtraLargeImageSize = CGSize(width: 25, height: 25)

	/// `systemRowSizeStyle` is used only when `textSize` is `.system`.
	init(textSize: SidebarTextSize, systemRowSizeStyle: NSTableView.RowSizeStyle) {
		switch textSize {
		case .system:
			switch systemRowSizeStyle {
			case .small:
				imageSize = Self.smallImageSize
				textFieldFontSize = Self.smallFontSize
			case .large:
				imageSize = Self.largeImageSize
				textFieldFontSize = Self.largeFontSize
			default:
				imageSize = Self.mediumImageSize
				textFieldFontSize = Self.mediumFontSize
			}
		case .small:
			imageSize = Self.smallImageSize
			textFieldFontSize = Self.smallFontSize
		case .medium:
			imageSize = Self.mediumImageSize
			textFieldFontSize = Self.mediumFontSize
		case .large:
			imageSize = Self.largeImageSize
			textFieldFontSize = Self.largeFontSize
		case .extraLarge:
			imageSize = Self.extraLargeImageSize
			textFieldFontSize = Self.extraLargeFontSize
		case .extraExtraLarge:
			imageSize = Self.extraExtraLargeImageSize
			textFieldFontSize = Self.extraExtraLargeFontSize
		}

		self.textFieldFont = NSFont.systemFont(ofSize: textFieldFontSize)
	}
}
