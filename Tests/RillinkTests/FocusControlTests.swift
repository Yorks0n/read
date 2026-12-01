//
//  FocusControlTests.swift
//  RillinkTests
//

import AppKit
import Testing

@testable import Rillink

@MainActor struct FocusControlTests {

	@Test func focusRingShapesMatchControlContours() {
		let capsuleBounds = NSRect(x: 0, y: 0, width: 36, height: 20)
		let capsulePath = RillinkFocusRingShape.capsule.bezierPath(in: capsuleBounds)
		#expect(capsulePath.bounds == capsuleBounds)
		// Corner pixel at (0.5, 0.5) must lie outside a capsule of radius 10pt (unlike a rectangle).
		#expect(!capsulePath.contains(NSPoint(x: 0.5, y: 0.5)))
		#expect(capsulePath.contains(NSPoint(x: 18, y: 10)))

		let circleBounds = NSRect(x: 0, y: 0, width: 44, height: 44)
		let circlePath = RillinkFocusRingShape.circle.bezierPath(in: circleBounds)
		#expect(abs(circlePath.bounds.minX - circleBounds.minX) < 1e-6)
		#expect(abs(circlePath.bounds.minY - circleBounds.minY) < 1e-6)
		#expect(abs(circlePath.bounds.width - circleBounds.width) < 1e-6)
		#expect(abs(circlePath.bounds.height - circleBounds.height) < 1e-6)
		#expect(!circlePath.contains(NSPoint(x: 2, y: 2)))
		#expect(circlePath.contains(NSPoint(x: 22, y: 22)))

		let rectBounds = NSRect(x: 0, y: 0, width: 120, height: 28)
		let roundedPath = RillinkFocusRingShape.roundedRect(7.0).bezierPath(in: rectBounds)
		#expect(roundedPath.bounds == rectBounds)
		#expect(!roundedPath.contains(NSPoint(x: 0.5, y: 0.5)))
		#expect(roundedPath.contains(NSPoint(x: 60, y: 14)))
	}

	@Test func toggleControlUsesCapsuleFocusRingAndSwitchAccessibility() {
		let toggle = RillinkToggleControl(frame: NSRect(x: 0, y: 0, width: 36, height: 20))
		var toggledValue: Bool?
		toggle.onToggle = { newValue in
			toggledValue = newValue
		}
		toggle.update(isOn: false, isEnabled: true, accessibilityLabel: "Refresh feeds on launch", animated: false)

		#expect(toggle.focusRingType == .default)
		#expect(toggle.focusRingShape == .capsule)
		#expect(toggle.focusRingMaskBounds == toggle.bounds)
		#expect(toggle.accessibilityRole() == .checkBox)
		#expect(toggle.accessibilitySubrole() == .switch)
		#expect(toggle.accessibilityLabel() == "Refresh feeds on launch")
		#expect((toggle.accessibilityValue() as? NSNumber)?.boolValue == false)

		#expect(toggle.accessibilityPerformPress() == true)
		#expect(toggle.isOn == true)
		#expect(toggledValue == true)
		#expect((toggle.accessibilityValue() as? NSNumber)?.boolValue == true)

		toggle.update(isOn: true, isEnabled: false, accessibilityLabel: "Refresh feeds on launch", animated: false)
		#expect(toggle.focusRingMaskBounds == .zero)
		#expect(toggle.accessibilityPerformPress() == false)
	}

	@Test func clearNonTextKeyboardFocusClearsButtonsWithoutDisruptingTextFields() {
		let window = NSWindow(
			contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
			styleMask: [.titled, .closable],
			backing: .buffered,
			defer: false
		)
		let toggle = RillinkToggleControl(frame: NSRect(x: 20, y: 20, width: 36, height: 20))
		let textField = RillinkSettingsNativeTextField(frame: NSRect(x: 20, y: 60, width: 200, height: 28))
		window.contentView?.addSubview(toggle)
		window.contentView?.addSubview(textField)

		#expect(RillinkFocusManager.isNonTextInteractiveControl(toggle) == true)
		#expect(RillinkFocusManager.isNonTextInteractiveControl(textField) == false)

		#expect(window.makeFirstResponder(toggle) == true)
		#expect(window.firstResponder === toggle)

		RillinkFocusManager.clearNonTextKeyboardFocusIfNeeded(in: window)
		#expect(window.firstResponder !== toggle)

		#expect(window.makeFirstResponder(textField) == true)
		let editorBefore = window.firstResponder
		#expect(editorBefore is NSText || editorBefore === textField)

		RillinkFocusManager.clearNonTextKeyboardFocusIfNeeded(in: window)
		#expect(window.firstResponder === editorBefore)
	}

	@Test func settingsNativeTextFieldsUseExteriorRoundedFocusRing() {
		let textField = RillinkSettingsNativeTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 28))
		#expect(textField.focusRingType == .exterior)
		#expect(textField.focusRingMaskBounds == textField.bounds)
		#expect(textField.intrinsicContentSize.height == 28)

		let secureField = RillinkSettingsNativeSecureTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 28))
		#expect(secureField.focusRingType == .exterior)
		#expect(secureField.focusRingMaskBounds == secureField.bounds)
		#expect(secureField.intrinsicContentSize.height == 28)
	}

	@Test func preferencesWindowEnablesKeyViewLoopAndAvoidsSpuriousInitialFocus() {
		let controller = PreferencesWindowController()
		let window = controller.window
		#expect(window != nil)
		#expect(window?.autorecalculatesKeyViewLoop == true)
		#expect(window?.initialFirstResponder == nil)
		#expect(RillinkFocusManager.isNonTextInteractiveControl(window?.firstResponder) == false)

		controller.selectTab(identifier: "Appearance")
		#expect(RillinkFocusManager.isNonTextInteractiveControl(window?.firstResponder) == false)

		controller.selectTab(identifier: "General")
		#expect(RillinkFocusManager.isNonTextInteractiveControl(window?.firstResponder) == false)
	}
}
