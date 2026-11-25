//
//  CrashReportWindowController.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 12/28/18.
//  Copyright © 2018 Ranchero Software. All rights reserved.
//

import AppKit

final class CrashReportWindowController: NSWindowController {

	@IBOutlet var textView: NSTextView! {
		didSet {
			textView.font = NSFont.userFixedPitchFont(ofSize: 0.0)
			textView.textContainerInset = NSSize(width: 5.0, height: 5.0)
			textView.string = crashLogText
		}
	}

	@IBOutlet var exportCrashLogButton: NSButton!
	@IBOutlet var copyCrashLogButton: NSButton!
	@IBOutlet var closeButton: NSButton!

	private var crashLogText: String!

	private var isExportingCrashLog = false {
		didSet {
			exportCrashLogButton.isEnabled = !isExportingCrashLog
			closeButton.isEnabled = !isExportingCrashLog
		}
	}

	convenience init(crashLogText: String) {
		self.init(windowNibName: "CrashReporterWindow")
		self.crashLogText = crashLogText
	}

	override func windowDidLoad() {
		super.windowDidLoad()
		window!.center()
	}

	// MARK: - Actions

	@IBAction func exportCrashLog(_ sender: Any?) {
		guard !isExportingCrashLog else {
			return
		}
		isExportingCrashLog = true
		CrashReporter.exportCrashLog(crashLogText, from: window) { [weak self] didExport in
			guard let self else {
				return
			}
			self.isExportingCrashLog = false
			if didExport {
				self.close()
			}
		}
	}

	@IBAction func copyCrashLog(_ sender: Any?) {
		let pasteboard = NSPasteboard.general
		pasteboard.clearContents()
		pasteboard.setString(crashLogText, forType: .string)
	}

	@IBAction func closeWindow(_ sender: Any?) {
		close()
	}
}
