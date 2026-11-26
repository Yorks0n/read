//
//  ReaderTypographyPopoverViewController.swift
//  NetNewsWire
//
//  Live `Aa` typography & appearance popover for the Reader pane (Section 5.3).
//

import AppKit

final class ReaderTypographyPopoverViewController: NSViewController {

	private let fontSegmented = NSSegmentedControl()
	private let sizeLabel = NSTextField(labelWithString: "")
	private let decreaseSizeButton = NSButton()
	private let increaseSizeButton = NSButton()
	private let lineHeightSegmented = NSSegmentedControl()
	private let measureSegmented = NSSegmentedControl()
	private let appearanceSegmented = NSSegmentedControl()

	override func loadView() {
		let container = NSView(frame: NSRect(x: 0, y: 0, width: 272, height: 266))
		view = container

		let stack = NSStackView()
		stack.translatesAutoresizingMaskIntoConstraints = false
		stack.orientation = .vertical
		stack.alignment = .leading
		stack.spacing = 14
		container.addSubview(stack)

		NSLayoutConstraint.activate([
			stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
			stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
			stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
			stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16)
		])

		// 1. Font Family
		fontSegmented.segmentCount = 2
		fontSegmented.setLabel(ReaderFontFamily.sans.displayName, forSegment: 0)
		fontSegmented.setLabel(ReaderFontFamily.serif.displayName, forSegment: 1)
		fontSegmented.segmentStyle = .rounded
		fontSegmented.target = self
		fontSegmented.action = #selector(fontChanged(_:))
		stack.addArrangedSubview(makeRow(title: NSLocalizedString("Typeface", comment: "Aa typeface"), control: fontSegmented))

		// 2. Font Size (16pt - 22pt)
		decreaseSizeButton.title = "A−"
		decreaseSizeButton.bezelStyle = .rounded
		decreaseSizeButton.target = self
		decreaseSizeButton.action = #selector(decreaseFontSize(_:))

		sizeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
		sizeLabel.alignment = .center
		sizeLabel.textColor = DesignTokens.Colors.textSecondary

		increaseSizeButton.title = "A+"
		increaseSizeButton.bezelStyle = .rounded
		increaseSizeButton.target = self
		increaseSizeButton.action = #selector(increaseFontSize(_:))

		let sizeStack = NSStackView(views: [decreaseSizeButton, sizeLabel, increaseSizeButton])
		sizeStack.orientation = .horizontal
		sizeStack.distribution = .fillEqually
		sizeStack.spacing = 6
		stack.addArrangedSubview(makeRow(title: NSLocalizedString("Size", comment: "Aa font size"), control: sizeStack))

		// 3. Line Height
		lineHeightSegmented.segmentCount = 3
		lineHeightSegmented.setLabel(ReaderLineHeight.compact.displayName, forSegment: 0)
		lineHeightSegmented.setLabel(ReaderLineHeight.standard.displayName, forSegment: 1)
		lineHeightSegmented.setLabel(ReaderLineHeight.relaxed.displayName, forSegment: 2)
		lineHeightSegmented.segmentStyle = .rounded
		lineHeightSegmented.target = self
		lineHeightSegmented.action = #selector(lineHeightChanged(_:))
		stack.addArrangedSubview(makeRow(title: NSLocalizedString("Line Height", comment: "Aa line height"), control: lineHeightSegmented))

		// 4. Reading Measure
		measureSegmented.segmentCount = 3
		measureSegmented.setLabel(ReaderMeasure.narrow.displayName, forSegment: 0)
		measureSegmented.setLabel(ReaderMeasure.standard.displayName, forSegment: 1)
		measureSegmented.setLabel(ReaderMeasure.wide.displayName, forSegment: 2)
		measureSegmented.segmentStyle = .rounded
		measureSegmented.target = self
		measureSegmented.action = #selector(measureChanged(_:))
		stack.addArrangedSubview(makeRow(title: NSLocalizedString("Width", comment: "Aa reading width"), control: measureSegmented))

		// 5. Appearance
		appearanceSegmented.segmentCount = 3
		appearanceSegmented.setLabel(NSLocalizedString("System", comment: "Appearance system"), forSegment: 0)
		appearanceSegmented.setLabel(NSLocalizedString("Light", comment: "Appearance light"), forSegment: 1)
		appearanceSegmented.setLabel(NSLocalizedString("Dark", comment: "Appearance dark"), forSegment: 2)
		appearanceSegmented.segmentStyle = .rounded
		appearanceSegmented.target = self
		appearanceSegmented.action = #selector(appearanceChanged(_:))
		stack.addArrangedSubview(makeRow(title: NSLocalizedString("Appearance", comment: "Aa appearance"), control: appearanceSegmented))

		syncControlsFromDefaults()
	}

	override func viewWillAppear() {
		super.viewWillAppear()
		syncControlsFromDefaults()
	}

	private func makeRow(title: String, control: NSView) -> NSView {
		let row = NSStackView()
		row.orientation = .vertical
		row.alignment = .leading
		row.spacing = 5
		row.translatesAutoresizingMaskIntoConstraints = false

		let label = NSTextField(labelWithString: title)
		label.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
		label.textColor = DesignTokens.Colors.textMetadata

		control.translatesAutoresizingMaskIntoConstraints = false
		row.addArrangedSubview(label)
		row.addArrangedSubview(control)
		control.widthAnchor.constraint(equalToConstant: 240).isActive = true
		return row
	}

	private func syncControlsFromDefaults() {
		fontSegmented.selectedSegment = (AppDefaults.readerFontFamily == .serif) ? 1 : 0
		let size = AppDefaults.readerFontSize
		sizeLabel.stringValue = "\(size) pt"
		decreaseSizeButton.isEnabled = size > 16
		increaseSizeButton.isEnabled = size < 22

		lineHeightSegmented.selectedSegment = AppDefaults.readerLineHeight.rawValue
		measureSegmented.selectedSegment = AppDefaults.readerMeasure.rawValue

		switch AppDefaults.userInterfaceColorPalette {
		case .automatic:
			appearanceSegmented.selectedSegment = 0
		case .light:
			appearanceSegmented.selectedSegment = 1
		case .dark:
			appearanceSegmented.selectedSegment = 2
		}
	}

	@objc private func fontChanged(_ sender: NSSegmentedControl) {
		AppDefaults.readerFontFamily = (sender.selectedSegment == 1) ? .serif : .sans
	}

	@objc private func decreaseFontSize(_ sender: Any?) {
		AppDefaults.readerFontSize = max(16, AppDefaults.readerFontSize - 1)
		syncControlsFromDefaults()
	}

	@objc private func increaseFontSize(_ sender: Any?) {
		AppDefaults.readerFontSize = min(22, AppDefaults.readerFontSize + 1)
		syncControlsFromDefaults()
	}

	@objc private func lineHeightChanged(_ sender: NSSegmentedControl) {
		if let lh = ReaderLineHeight(rawValue: sender.selectedSegment) {
			AppDefaults.readerLineHeight = lh
		}
	}

	@objc private func measureChanged(_ sender: NSSegmentedControl) {
		if let m = ReaderMeasure(rawValue: sender.selectedSegment) {
			AppDefaults.readerMeasure = m
		}
	}

	@objc private func appearanceChanged(_ sender: NSSegmentedControl) {
		switch sender.selectedSegment {
		case 1:
			AppDefaults.userInterfaceColorPalette = .light
		case 2:
			AppDefaults.userInterfaceColorPalette = .dark
		default:
			AppDefaults.userInterfaceColorPalette = .automatic
		}
	}
}
