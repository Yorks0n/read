//
//  ArticleStatusSyncTimer.swift
//  NetNewsWire
//
//  Created by Maurice Parker on 5/15/19.
//  Copyright © 2019 Ranchero Software. All rights reserved.
//

import Foundation
import Account

@MainActor final class ArticleStatusSyncTimer {
	static let shared = ArticleStatusSyncTimer()

	private static let normalIntervalSeconds: TimeInterval = 120        // 2 minutes
	private static let idleBackoffIntervalSeconds: TimeInterval = 1800  // 30 minutes
	private static let debouncedUploadIntervalSeconds: TimeInterval = 5 // 5s after last mark
	private static let debouncedUploadMaxDelaySeconds: TimeInterval = 15 // flush at least every 15s during continuous reading
	private static let foregroundSyncCooldownSeconds: TimeInterval = 60 // lightweight remote status check on foreground return

	var shuttingDown = false

	private var internalTimer: Timer?
	private var debouncedUploadTimer: Timer?
	private var firstPendingStatusDate: Date?
	private var hasPendingDebouncedUpload = false
	private var lastTimedRefresh: Date?
	private let launchTime = Date()
	/// True when the most recent timed run was a no-op; the next fire is pushed out.
	private var lastRunWasIdle = false

	init() {
		NotificationCenter.default.addObserver(self, selector: #selector(handleAccountDidQueueArticleStatuses(_:)), name: .AccountDidQueueArticleStatuses, object: nil)
	}

	func fireOldTimer() {
		if let timer = internalTimer {
			if timer.fireDate < Date() {
				timedRefresh(nil)
			}
		}
	}

	func start() {
		shuttingDown = false
	}

	func stop() {
		shuttingDown = true
		hasPendingDebouncedUpload = false
		invalidate()
	}

	func invalidate() {
		if let timer = internalTimer {
			if timer.isValid {
				timer.invalidate()
			}
			internalTimer = nil
		}
		invalidateDebouncedUploadTimer()
	}

	func update() {

		guard !shuttingDown else {
			return
		}

		let interval = lastRunWasIdle ? Self.idleBackoffIntervalSeconds : Self.normalIntervalSeconds
		let lastRefreshDate = lastTimedRefresh ?? launchTime
		var nextRefreshTime = lastRefreshDate.addingTimeInterval(interval)
		if nextRefreshTime < Date() {
			nextRefreshTime = Date().addingTimeInterval(interval)
		}
		if let currentNextFireDate = internalTimer?.fireDate, currentNextFireDate == nextRefreshTime {
			return
		}

		if let timer = internalTimer {
			if timer.isValid {
				timer.invalidate()
			}
			internalTimer = nil
		}
		let timer = Timer(fireAt: nextRefreshTime, interval: 0, target: self, selector: #selector(timedRefresh(_:)), userInfo: nil, repeats: false)
		RunLoop.main.add(timer, forMode: .common)
		internalTimer = timer

	}

	/// Immediately uploads any queued read/star statuses (for resign active, background, or sleep).
	func flushPendingStatusesNow() {
		invalidateDebouncedUploadTimer()
		guard hasPendingDebouncedUpload else {
			return
		}
		hasPendingDebouncedUpload = false
		Task {
			await AccountManager.shared.sendArticleStatusAll()
		}
	}

	/// Records that a refresh or status sync was just triggered externally (e.g. foreground resume)
	/// so `syncOnForegroundIfNeeded()` does not immediately fire a duplicate sync.
	func noteSyncTriggered() {
		lastTimedRefresh = Date()
		lastRunWasIdle = false
		update()
	}

	/// Performs a lightweight status sync when returning to the foreground if the cooldown has elapsed.
	func syncOnForegroundIfNeeded() {
		guard !shuttingDown else {
			return
		}
		let now = Date()
		if let lastTimedRefresh, now.timeIntervalSince(lastTimedRefresh) < Self.foregroundSyncCooldownSeconds {
			return
		}
		if lastTimedRefresh == nil && now.timeIntervalSince(launchTime) < Self.foregroundSyncCooldownSeconds {
			return
		}

		lastTimedRefresh = now
		lastRunWasIdle = false
		update()

		Task {
			let didWork = await AccountManager.shared.syncArticleStatusAll(ignoreBackoff: true)
			self.lastRunWasIdle = !didWork
			self.update()
		}
	}

	@objc func timedRefresh(_ sender: Timer?) {

		guard !shuttingDown else {
			return
		}

		invalidateDebouncedUploadTimer()
		hasPendingDebouncedUpload = false
		lastTimedRefresh = Date()
		update()

		Task {
			let didWork = await AccountManager.shared.syncArticleStatusAll()
			self.lastRunWasIdle = !didWork
			// Re-schedule now that we know whether to back off.
			self.update()
		}
	}

	/// User-initiated status changes were queued — exit idle backoff and schedule a fast debounced upload.
	@objc func handleAccountDidQueueArticleStatuses(_ notification: Notification) {
		guard !shuttingDown else {
			return
		}
		if lastRunWasIdle {
			lastRunWasIdle = false
			update()
		}
		scheduleDebouncedUpload()
	}

	private func scheduleDebouncedUpload() {
		hasPendingDebouncedUpload = true
		let now = Date()
		if firstPendingStatusDate == nil {
			firstPendingStatusDate = now
		}

		if let firstPendingStatusDate, now.timeIntervalSince(firstPendingStatusDate) >= Self.debouncedUploadMaxDelaySeconds {
			flushPendingStatusesNow()
			return
		}

		if let timer = debouncedUploadTimer, timer.isValid {
			timer.invalidate()
		}
		let timer = Timer(timeInterval: Self.debouncedUploadIntervalSeconds, target: self, selector: #selector(debouncedUploadDidFire(_:)), userInfo: nil, repeats: false)
		RunLoop.main.add(timer, forMode: .common)
		debouncedUploadTimer = timer
	}

	private func invalidateDebouncedUploadTimer() {
		if let timer = debouncedUploadTimer {
			if timer.isValid {
				timer.invalidate()
			}
			debouncedUploadTimer = nil
		}
		firstPendingStatusDate = nil
	}

	@objc private func debouncedUploadDidFire(_ sender: Timer?) {
		guard !shuttingDown else {
			invalidateDebouncedUploadTimer()
			return
		}
		flushPendingStatusesNow()
	}
}
