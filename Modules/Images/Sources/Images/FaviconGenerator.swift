//
//  FaviconGenerator.swift
//  Images
//
//  Created by Maurice Parker on 4/29/19.
//  Copyright © 2019 Ranchero Software. All rights reserved.
//

import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import RSCore
import Account

@MainActor public final class FaviconGenerator {
	public static let shared = FaviconGenerator()

	/// The template image used to synthesize colored placeholders. The app must
	/// set this at launch (see Mac/iOS AppDelegate) before any feed is shown.
	public static var templateImage: RSImage?

	/// Muted Nordic palette harmonizing with Rillink's semantic colors in both Light and Dark appearances.
	private static let paletteHexValues: [UInt32] = [
		0x5B8EC9, // Slate Blue
		0x7B86C4, // Soft Indigo
		0x9A8BC4, // Muted Lavender
		0x5E9EA8, // Dusty Teal
		0x72A38C, // Sage Green
		0xC99D52, // Warm Ochre
		0xC47E73, // Muted Terracotta
		0x7D93A8  // Cool Slate
	]

	private var cache = [String: IconImage]() // feedURL: IconImage

	private init() {
		NotificationCenter.default.addObserver(self, selector: #selector(handleLowMemory(_:)), name: .lowMemory, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(handleAppDidGoToBackground(_:)), name: .appDidGoToBackground, object: nil)
	}

	@objc func handleLowMemory(_ notification: Notification) {
		cache.removeAll()
	}

	@objc func handleAppDidGoToBackground(_ notification: Notification) {
		cache.removeAll()
	}

	public func favicon(_ feed: Feed) -> IconImage {
		guard let template = Self.templateImage else {
			preconditionFailure("FaviconGenerator.templateImage must be set at app launch")
		}

		if let favicon = cache[feed.url] {
			return favicon
		}

		let tintColor = Self.harmoniousColor(for: feed.url)
		if let favicon = Self.tintedRetinaImage(from: template, color: tintColor) {
			let iconImage = IconImage(favicon, isBackgroundSuppressed: true)
			cache[feed.url] = iconImage
			return iconImage
		} else {
			return IconImage(template, isBackgroundSuppressed: true)
		}
	}

	private static func harmoniousColor(for feedURL: String) -> CGColor {
		let hashValue = abs(Int(ColorHash(feedURL).bkdrHash.truncatingRemainder(dividingBy: 1_000_000)))
		let hex = paletteHexValues[hashValue % paletteHexValues.count]
		let r = CGFloat((hex >> 16) & 0xFF) / 255.0
		let g = CGFloat((hex >> 8) & 0xFF) / 255.0
		let b = CGFloat(hex & 0xFF) / 255.0
#if os(macOS)
		return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0).cgColor
#else
		return UIColor(red: r, green: g, blue: b, alpha: 1.0).cgColor
#endif
	}

	/// Tints `template` at its full backing pixel resolution so Retina vector strokes remain crisp.
	private static func tintedRetinaImage(from template: RSImage, color: CGColor) -> RSImage? {
#if os(macOS)
		var proposedRect = CGRect(origin: .zero, size: template.size)
		guard let maskCG = template.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) else {
			return template.maskWithColor(color: color)
		}
#else
		guard let maskCG = template.cgImage else {
			return template.maskWithColor(color: color)
		}
#endif
		let pixelWidth = maskCG.width
		let pixelHeight = maskCG.height
		guard pixelWidth > 0, pixelHeight > 0,
			  let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
			  let context = CGContext(
				data: nil,
				width: pixelWidth,
				height: pixelHeight,
				bitsPerComponent: 8,
				bytesPerRow: 0,
				space: colorSpace,
				bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
			  ) else {
			return template.maskWithColor(color: color)
		}

		let bounds = CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight)
		context.clip(to: bounds, mask: maskCG)
		context.setFillColor(color)
		context.fill(bounds)

		guard let tintedCG = context.makeImage() else {
			return nil
		}
#if os(macOS)
		return NSImage(cgImage: tintedCG, size: template.size)
#else
		return UIImage(cgImage: tintedCG, scale: template.scale, orientation: template.imageOrientation)
#endif
	}
}
