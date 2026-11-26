//
//  TimelineTableCellView.swift
//  NetNewsWire
//
//  Rillink V1.0 article list cell: zero dots/stars, luminance-only read state,
//  and hover-revealed on-demand quick actions (Sections 3.1, 3.2 & 5.1).
//

import AppKit
import RSCore

enum TimelineRowQuickAction {
	case toggleRead
	case toggleArchive
	case moveToTrash
	case restoreFromTrash
	case deletePermanently
}

final class TimelineTableCellView: NSTableCellView {

	private let titleView = TimelineTableCellView.multiLineTextField()
	private let summaryView = TimelineTableCellView.multiLineTextField()
	private let textView = TimelineTableCellView.multiLineTextField()
	private let feedNameView = TimelineTableCellView.singleLineTextField()
	private let thumbnailView = ThumbnailView()

	var cellAppearance: TimelineCellAppearance! {
		didSet {
			if cellAppearance != oldValue {
				updateTextFieldFonts()
				thumbnailView.cornerRadius = cellAppearance.thumbnailCornerRadius
				needsLayout = true
			}
		}
	}

	var cellData: TimelineCellData! {
		didSet {
			let wasSameArticle = oldValue != nil && !oldValue.articleID.isEmpty && oldValue.articleID == cellData.articleID
			let readStateChanged = wasSameArticle && oldValue.read != cellData.read
			updateSubviews(animateReadTransition: readStateChanged)
		}
	}

	var thumbnail: NSImage? {
		get {
			thumbnailView.image
		}
		set {
			setThumbnailImage(newValue, animated: true)
		}
	}

	var isEmphasized: Bool = false
	var isSelected: Bool = false

	nonisolated override var isFlipped: Bool {
		true
	}

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		commonInit()
	}

	required init?(coder: NSCoder) {
		super.init(coder: coder)
		commonInit()
	}

	convenience init() {
		self.init(frame: NSRect.zero)
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		applyTextColors(animated: false)
	}

	override func setFrameSize(_ newSize: NSSize) {
		if newSize == self.frame.size {
			return
		}
		super.setFrameSize(newSize)
		needsLayout = true
		superview?.needsLayout = true
	}

	override func viewDidMoveToSuperview() {
		if cellData != nil {
			updateSubviews(animateReadTransition: false)
		}
	}

	override func layout() {
		resizeSubviews(withOldSize: NSSize.zero)
	}

	override func resizeSubviews(withOldSize oldSize: NSSize) {
		guard cellData != nil, cellAppearance != nil else {
			return
		}
		let layoutRects = updatedLayoutRects()

		setFrame(for: titleView, rect: layoutRects.titleRect)
		setFrame(for: summaryView, rect: layoutRects.summaryRect)
		setFrame(for: textView, rect: layoutRects.textRect)
		setFrame(for: feedNameView, rect: layoutRects.feedNameRect)

		if layoutRects.thumbnailRect.width > 0 && layoutRects.thumbnailRect.height > 0 {
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			thumbnailView.setFrameIfNotEqual(layoutRects.thumbnailRect)
			CATransaction.commit()
		}
	}

	override func resetCursorRects() {
		addCursorRect(bounds, cursor: .pointingHand)
	}
}

// MARK: - Private

private extension TimelineTableCellView {

	static func singleLineTextField() -> NSTextField {
		let textField = NonInteractiveLabelTextField(labelWithString: "")
		textField.usesSingleLineMode = true
		textField.maximumNumberOfLines = 1
		textField.isEditable = false
		textField.isSelectable = false
		textField.lineBreakMode = .byTruncatingTail
		textField.allowsDefaultTighteningForTruncation = false
		return textField
	}

	static func multiLineTextField() -> NSTextField {
		let textField = NonInteractiveLabelTextField(wrappingLabelWithString: "")
		textField.usesSingleLineMode = false
		textField.maximumNumberOfLines = 0
		textField.isEditable = false
		textField.isSelectable = false
		textField.cell?.truncatesLastVisibleLine = true
		textField.allowsDefaultTighteningForTruncation = false
		return textField
	}

	func commonInit() {
		addSubviewAtInit(titleView, hidden: false)
		addSubviewAtInit(summaryView, hidden: true)
		addSubviewAtInit(textView, hidden: true)
		addSubviewAtInit(feedNameView, hidden: false)
		addSubviewAtInit(thumbnailView, hidden: true)

		applyTextColors(animated: false)
	}

	func addSubviewAtInit(_ view: NSView, hidden: Bool) {
		addSubview(view)
		view.isHidden = hidden
	}

	func setFrame(for textField: NSTextField, rect: NSRect) {
		if Int(floor(rect.height)) == 0 || Int(floor(rect.width)) == 0 {
			hideView(textField)
		} else {
			showView(textField)
			textField.setFrameIfNotEqual(rect)
		}
	}

	func applyTextColors(animated: Bool) {
		let isRead = cellData?.read ?? false
		let targetTitleColor = isRead ? DesignTokens.Colors.textRead : DesignTokens.Colors.textPrimary
		let targetSummaryColor = isRead ? DesignTokens.Colors.textRead : DesignTokens.Colors.textSecondary

		if animated && !Motion.reduceMotion {
			Motion.crossfade(titleView, duration: Motion.readTransition)
		}
		titleView.textColor = targetTitleColor
		textView.textColor = targetTitleColor
		summaryView.textColor = targetSummaryColor
		feedNameView.textColor = DesignTokens.Colors.textMetadata
	}

	func updateTextFieldFonts() {
		feedNameView.font = cellAppearance.feedNameFont
		titleView.font = cellAppearance.titleFont
		summaryView.font = cellAppearance.textFont
		textView.font = cellAppearance.textOnlyFont
	}

	func updatedLayoutRects() -> TimelineCellLayout {
		var effectiveWidth = bounds.width
		if let clipWidth = enclosingScrollView?.contentView.bounds.width, clipWidth > 0 {
			let visibleWidth = floor(clipWidth)
			effectiveWidth = effectiveWidth > 0 ? min(effectiveWidth, visibleWidth) : visibleWidth
		}
		return TimelineCellLayout(width: effectiveWidth, height: bounds.height, cellData: cellData, appearance: cellAppearance)
	}

	func updateTitleView() {
		updateTextFieldText(titleView, cellData?.title)
		updateTextFieldAttributedText(titleView, cellData?.attributedTitle)
	}

	func updateSummaryView() {
		updateTextFieldText(summaryView, cellData?.text)
	}

	func updateTextView() {
		updateTextFieldText(textView, cellData?.text)
	}

	func updateMetadataView() {
		let text = cellData.metadataLine.isEmpty ? cellData.dateString : cellData.metadataLine
		updateTextFieldText(feedNameView, text)
	}

	func updateTextFieldText(_ textField: NSTextField, _ text: String?) {
		let s = text ?? ""
		if textField.stringValue != s {
			textField.stringValue = s
			needsLayout = true
		}
	}

	func updateTextFieldAttributedText(_ textField: NSTextField, _ text: NSAttributedString?) {
		var s = text ?? NSAttributedString(string: "")
		if let fieldFont = textField.font {
			s = s.applyingBaseFont(fieldFont)
		}
		if textField.attributedStringValue != s {
			textField.attributedStringValue = s
			needsLayout = true
		}
	}

	func updateThumbnail() {
		guard cellData.showThumbnail else {
			makeThumbnailEmpty()
			return
		}
		if thumbnailView.isHidden {
			showView(thumbnailView)
			needsLayout = true
		}
		setThumbnailImage(cellData.thumbnail)
	}

	func makeThumbnailEmpty() {
		if !thumbnailView.isHidden {
			hideView(thumbnailView)
			needsLayout = true
		}
		setThumbnailImage(nil)
	}

	func setThumbnailImage(_ image: NSImage?, animated: Bool = false) {
		if thumbnailView.image !== image {
			thumbnailView.setImage(image, animated: animated)
			needsLayout = true
		}
	}

	func hideView(_ view: NSView) {
		if !view.isHidden {
			view.isHidden = true
		}
	}

	func showView(_ view: NSView) {
		if view.isHidden {
			view.isHidden = false
		}
	}

	func updateSubviews(animateReadTransition: Bool) {
		updateTitleView()
		updateSummaryView()
		updateTextView()
		updateMetadataView()
		updateThumbnail()
		applyTextColors(animated: animateReadTransition)
	}
}

/// Label text field that never steals mouse events or shows an I-beam text cursor in list rows.
private final class NonInteractiveLabelTextField: NSTextField {
	override func hitTest(_ point: NSPoint) -> NSView? {
		nil
	}

	override func resetCursorRects() {
		// Never install I-beam cursor rects on list text labels.
	}
}
