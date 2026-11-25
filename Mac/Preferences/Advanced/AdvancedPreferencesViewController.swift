//
//  AdvancedPreferencesViewController.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 1/11/19.
//  Copyright © 2019 Ranchero Software. All rights reserved.
//

import AppKit
import RSCore

final class AdvancedPreferencesViewController: NSViewController {

	convenience init() {
		self.init(nibName: "AdvancedPreferencesView", bundle: nil)
	}

	override func viewDidLoad() {
		super.viewDidLoad()
		view.sizeToFittingSize()
	}

	@IBAction func openCrashLogsFolder(_ sender: Any?) {
		CrashReporter.openCrashLogsFolder()
	}
}
