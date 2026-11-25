//
//  CrashReporter.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 12/17/18.
//  Copyright © 2018 Ranchero Software. All rights reserved.
//

import AppKit
import Foundation
import UniformTypeIdentifiers
import RSCore
import CrashReporter

// Captures crash logs locally for Rillink and displays a viewer window so the user
// can inspect, copy, or export the crash log without sending it to any remote server.

@MainActor struct CrashReporter {

	struct DefaultsKey {
		static let saveCrashLogsAutomaticallyKey = "SaveCrashLogsLocallyAutomatically"
	}

	private static var crashReportWindowController: CrashReportWindowController?

	static var crashLogsFolder: URL {
		AppConfig.dataSubfolder(named: "CrashLogs")
	}

	/// Check for a pending PLCrashReporter crash log and either archive it locally
	/// or show the local crash log viewer window.
	static func check(crashReporter: PLCrashReporter) {
		guard !Platform.isRunningUnitTests else {
			return
		}
		guard crashReporter.hasPendingCrashReport(),
			  let crashData = crashReporter.loadPendingCrashReportData(),
			  let crashReport = try? PLCrashReport(data: crashData),
			  let crashLogText = PLCrashReportTextFormatter.stringValue(for: crashReport, with: PLCrashReportTextFormatiOS) else { return }

		if shouldSaveCrashLogsAutomatically() {
			saveCrashLogLocally(crashLogText)
		} else {
			runCrashReporterWindow(crashLogText)
		}

		crashReporter.purgePendingCrashReport()
	}

	@discardableResult
	static func saveCrashLogLocally(_ crashLogText: String) -> URL? {
		let folder = crashLogsFolder
		let baseName = defaultCrashLogBaseName()
		var destinationURL = folder.appendingPathComponent("\(baseName).log")
		var suffix = 2
		while FileManager.default.fileExists(atPath: destinationURL.path) {
			destinationURL = folder.appendingPathComponent("\(baseName)-\(suffix).log")
			suffix += 1
		}

		do {
			try crashLogText.write(to: destinationURL, atomically: true, encoding: .utf8)
			return destinationURL
		} catch {
			return nil
		}
	}

	static func exportCrashLog(_ crashLogText: String, from window: NSWindow?, completion: (@MainActor (Bool) -> Void)? = nil) {
		let savePanel = NSSavePanel()
		savePanel.allowedContentTypes = [.plainText]
		savePanel.canCreateDirectories = true
		savePanel.nameFieldStringValue = "\(defaultCrashLogBaseName()).log"
		savePanel.title = NSLocalizedString("Export Rillink Crash Log", comment: "Export Crash Log panel title")

		let handleResponse: @MainActor (NSApplication.ModalResponse) -> Void = { response in
			guard response == .OK, let url = savePanel.url else {
				completion?(false)
				return
			}
			do {
				try crashLogText.write(to: url, atomically: true, encoding: .utf8)
				completion?(true)
			} catch {
				if let window {
					NSAlert(error: error).beginSheetModal(for: window)
				} else {
					NSAlert(error: error).runModal()
				}
				completion?(false)
			}
		}

		if let window {
			savePanel.beginSheetModal(for: window) { response in
				Task { @MainActor in
					handleResponse(response)
				}
			}
		} else {
			savePanel.begin { response in
				Task { @MainActor in
					handleResponse(response)
				}
			}
		}
	}

	static func openCrashLogsFolder() {
		NSWorkspace.shared.open(crashLogsFolder)
	}

	static func runCrashReporterWindow(_ crashLogText: String) {
		crashReportWindowController = CrashReportWindowController(crashLogText: crashLogText)
		crashReportWindowController!.showWindow(self)
	}
}

private extension CrashReporter {

	static func shouldSaveCrashLogsAutomatically() -> Bool {
		return UserDefaults.standard.bool(forKey: DefaultsKey.saveCrashLogsAutomaticallyKey)
	}

	static func defaultCrashLogBaseName() -> String {
		let formatter = DateFormatter()
		formatter.locale = Locale(identifier: "en_US_POSIX")
		formatter.dateFormat = "yyyy-MM-dd-HHmmss"
		return "Rillink-Crash-\(formatter.string(from: Date()))"
	}
}
