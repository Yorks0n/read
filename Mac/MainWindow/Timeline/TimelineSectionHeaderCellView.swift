//
//  TimelineSectionHeaderCellView.swift
//  NetNewsWire
//
//  Time-section group header row (`Today`, `Yesterday`, `This Week`, Month)
//  optically aligned to the article title baseline (Sections 3.1, 3.3 & 4.1).
//

import AppKit

final class TimelineSectionHeaderCellView: NSTableCellView {

	static let identifier = NSUserInterfaceItemIdentifier("timelineSectionHeader")
	static let rowHeight: CGFloat = 32.0

	var isManagementMode = false {
		didSet {
			if isManagementMode != oldValue {
				needsLayout = true
			}
		}
	}

	var title: String {
		get { label.stringValue }
		set {
			if label.stringValue != newValue {
				label.stringValue = newValue
				needsLayout = true
			}
		}
	}

	private let label: NSTextField = {
		let tf = NSTextField(labelWithString: "")
		tf.font = DesignTokens.Typography.sectionHeader
		tf.textColor = DesignTokens.Colors.textMetadata
		tf.lineBreakMode = .byTruncatingTail
		tf.usesSingleLineMode = true
		return tf
	}()

	nonisolated override var isFlipped: Bool {
		true
	}

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		addSubview(label)
	}

	required init?(coder: NSCoder) {
		super.init(coder: coder)
		addSubview(label)
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		label.textColor = DesignTokens.Colors.textMetadata
	}

	override func layout() {
		super.layout()
		let basePadding: CGFloat = isManagementMode ? 28.0 : 18.0
		let insetX: CGFloat
		if bounds.width > DesignTokens.Layout.listManagementMaxContentWidth + basePadding * 2.0 {
			insetX = floor((bounds.width - DesignTokens.Layout.listManagementMaxContentWidth) / 2.0)
		} else {
			insetX = basePadding
		}
		let width = max(40.0, bounds.width - insetX * 2.0)
		let size = label.intrinsicContentSize
		label.frame = NSRect(
			x: insetX,
			y: max(6.0, bounds.height - size.height - 6.0),
			width: width,
			height: size.height
		)
	}
}
