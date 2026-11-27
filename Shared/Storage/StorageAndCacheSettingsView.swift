//
//  StorageAndCacheSettingsView.swift
//  NetNewsWire
//

import SwiftUI
import Account
import ArticlesDatabase

/// Cross-platform (macOS + iOS) SwiftUI settings screen for RSS article retention,
/// local image/database cache limits, and iCloud data auto-cleanup cadence.
struct StorageAndCacheSettingsView: View {

	@State private var unreadRetention: ArticleRetentionPeriod
	@State private var readRetention: ArticleRetentionPeriod
	@State private var imageCacheMaxMB: Int
	@State private var imageCacheMaxAgeDays: Int
	@State private var cloudKitCleanUpInterval: CloudKitAutoCleanUpInterval
	@State private var cloudKitDeleteStaleStatuses: Bool
	@State private var lastCloudKitCleanUpDate: Date?

	@State private var storageUsage: LocalStorageUsage = .zero
	@State private var isLoadingUsage = false
	@State private var isCompacting = false
	@State private var isClearingCache = false
	@State private var isCleaningCloudKit = false
	@State private var statusMessage: String?
	@State private var errorMessage: String?

	private var hasiCloudAccount: Bool {
		AccountManager.shared.hasiCloudAccount
	}

	init() {
		let manager = StorageRetentionManager.shared
		_unreadRetention = State(initialValue: manager.unreadRetention)
		_readRetention = State(initialValue: manager.readRetention)
		_imageCacheMaxMB = State(initialValue: manager.imageCacheMaxMegabytes)
		_imageCacheMaxAgeDays = State(initialValue: manager.imageCacheMaxAgeDays)
		_cloudKitCleanUpInterval = State(initialValue: manager.cloudKitAutoCleanUpInterval)
		_cloudKitDeleteStaleStatuses = State(initialValue: manager.cloudKitAutoDeleteStaleStatuses)
		_lastCloudKitCleanUpDate = State(initialValue: manager.lastCloudKitCleanUpDate)
	}

	var body: some View {
		Form {
			Section {
				#if os(macOS)
				RillinkSettingsDropdown(
					label: NSLocalizedString("Keep Unread Articles", comment: "Unread article retention picker"),
					selection: $unreadRetention,
					options: ArticleRetentionPeriod.unreadCases.map { .init(value: $0, title: $0.displayName) }
				)
				.onChange(of: unreadRetention) { _, newValue in
					StorageRetentionManager.shared.unreadRetention = newValue
					statusMessage = NSLocalizedString("Unread article retention updated.", comment: "Unread retention updated")
				}

				RillinkSettingsDropdown(
					label: NSLocalizedString("Keep Read Articles", comment: "Read article retention picker"),
					selection: $readRetention,
					options: ArticleRetentionPeriod.readCases.map { .init(value: $0, title: $0.displayName) }
				)
				.onChange(of: readRetention) { _, newValue in
					StorageRetentionManager.shared.readRetention = newValue
					statusMessage = NSLocalizedString("Read article retention updated.", comment: "Read retention updated")
				}
				#else
				Picker(NSLocalizedString("Keep Unread Articles", comment: "Unread article retention picker"), selection: $unreadRetention) {
					ForEach(ArticleRetentionPeriod.unreadCases) { period in
						Text(period.displayName).tag(period)
					}
				}
				.onChange(of: unreadRetention) { _, newValue in
					StorageRetentionManager.shared.unreadRetention = newValue
					statusMessage = NSLocalizedString("Unread article retention updated.", comment: "Unread retention updated")
				}

				Picker(NSLocalizedString("Keep Read Articles", comment: "Read article retention picker"), selection: $readRetention) {
					ForEach(ArticleRetentionPeriod.readCases) { period in
						Text(period.displayName).tag(period)
					}
				}
				.onChange(of: readRetention) { _, newValue in
					StorageRetentionManager.shared.readRetention = newValue
					statusMessage = NSLocalizedString("Read article retention updated.", comment: "Read retention updated")
				}
				#endif
			} header: {
				Text(NSLocalizedString("Article Retention (RSS)", comment: "RSS article retention section"))
			} footer: {
				Text(NSLocalizedString("Defaults keep unread articles forever and read articles for 30 days. Starred articles, Read Later, and Newsletters are never removed by RSS retention rules.", comment: "Article retention footer"))
			}

			Section {
				HStack {
					Text(NSLocalizedString("Article & Account Databases", comment: "Databases storage row"))
					Spacer()
					if isLoadingUsage {
						ProgressView()
							.controlSize(.small)
					} else {
						Text(Self.formatBytes(storageUsage.databasesBytes))
							.foregroundStyle(.secondary)
							.monospacedDigit()
					}
				}

				HStack {
					Text(NSLocalizedString("Image & Thumbnail Cache", comment: "Image cache storage row"))
					Spacer()
					if !isLoadingUsage {
						Text(Self.formatBytes(storageUsage.imageCacheBytes + storageUsage.tempCacheBytes))
							.foregroundStyle(.secondary)
							.monospacedDigit()
					}
				}

				HStack {
					Text(NSLocalizedString("Translation Cache", comment: "Translation cache storage row"))
					Spacer()
					if !isLoadingUsage {
						Text(Self.formatBytes(storageUsage.translationCacheBytes))
							.foregroundStyle(.secondary)
							.monospacedDigit()
					}
				}

				HStack {
					Text(NSLocalizedString("Offline Archive Storage", comment: "Archive offline storage row"))
					Spacer()
					Text(String(format: NSLocalizedString("%d saved articles", comment: "Archive saved articles count"), ArchiveStorage.shared.archivedFolderCount))
						.foregroundStyle(.secondary)
						.monospacedDigit()
				}

				HStack {
					Text(NSLocalizedString("Total Local Storage", comment: "Total storage row"))
						.fontWeight(.medium)
					Spacer()
					if !isLoadingUsage {
						Text(Self.formatBytes(storageUsage.totalBytes))
							.fontWeight(.medium)
							.monospacedDigit()
					}
				}

				#if os(macOS)
				RillinkSettingsDropdown(
					label: NSLocalizedString("Image Cache Size Limit", comment: "Image cache size limit picker"),
					selection: $imageCacheMaxMB,
					options: StorageRetentionManager.imageCacheSizeOptionsMB.map { .init(value: $0, title: "\($0) MB") }
				)
				.onChange(of: imageCacheMaxMB) { _, newValue in
					StorageRetentionManager.shared.imageCacheMaxMegabytes = newValue
					pruneImagesQuietly()
				}

				RillinkSettingsDropdown(
					label: NSLocalizedString("Expire Unused Images After", comment: "Image cache age limit picker"),
					selection: $imageCacheMaxAgeDays,
					options: StorageRetentionManager.imageCacheAgeOptionsDays.map {
						.init(value: $0, title: String(format: NSLocalizedString("%d Days", comment: "Days count format"), $0))
					}
				)
				.onChange(of: imageCacheMaxAgeDays) { _, newValue in
					StorageRetentionManager.shared.imageCacheMaxAgeDays = newValue
					pruneImagesQuietly()
				}
				#else
				Picker(NSLocalizedString("Image Cache Size Limit", comment: "Image cache size limit picker"), selection: $imageCacheMaxMB) {
					ForEach(StorageRetentionManager.imageCacheSizeOptionsMB, id: \.self) { mb in
						Text("\(mb) MB").tag(mb)
					}
				}
				.onChange(of: imageCacheMaxMB) { _, newValue in
					StorageRetentionManager.shared.imageCacheMaxMegabytes = newValue
					pruneImagesQuietly()
				}

				Picker(NSLocalizedString("Expire Unused Images After", comment: "Image cache age limit picker"), selection: $imageCacheMaxAgeDays) {
					ForEach(StorageRetentionManager.imageCacheAgeOptionsDays, id: \.self) { days in
						Text(String(format: NSLocalizedString("%d Days", comment: "Days count format"), days)).tag(days)
					}
				}
				.onChange(of: imageCacheMaxAgeDays) { _, newValue in
					StorageRetentionManager.shared.imageCacheMaxAgeDays = newValue
					pruneImagesQuietly()
				}
				#endif

				Button {
					applyRetentionAndCompact()
				} label: {
					HStack {
						Label(NSLocalizedString("Apply Retention & Compact Database Now", comment: "Apply retention button"), systemImage: "arrow.triangle.2.circlepath")
						if isCompacting {
							Spacer()
							ProgressView()
								.controlSize(.small)
						}
					}
				}
				.disabled(isCompacting || isClearingCache)

				Button(role: .destructive) {
					clearLocalCache()
				} label: {
					HStack {
						Label(NSLocalizedString("Clear Image & Web Cache Now", comment: "Clear cache button"), systemImage: "trash")
						if isClearingCache {
							Spacer()
							ProgressView()
								.controlSize(.small)
						}
					}
				}
				.disabled(isClearingCache || isCompacting)
			} header: {
				Text(NSLocalizedString("Local Cache & Storage", comment: "Local cache section"))
			} footer: {
				Text(NSLocalizedString("Automatically trims old article images and compacts local databases periodically to prevent unbounded growth. Feed icons are preserved when clearing article images.", comment: "Local cache footer"))
			}

			Section {
				#if os(macOS)
				RillinkSettingsDropdown(
					label: NSLocalizedString("Auto-Cleanup Cycle", comment: "iCloud auto cleanup cycle picker"),
					selection: $cloudKitCleanUpInterval,
					options: CloudKitAutoCleanUpInterval.allCases.map { .init(value: $0, title: $0.displayName) }
				)
				.onChange(of: cloudKitCleanUpInterval) { _, newValue in
					StorageRetentionManager.shared.cloudKitAutoCleanUpInterval = newValue
					statusMessage = NSLocalizedString("iCloud auto-cleanup schedule updated.", comment: "iCloud schedule updated")
				}
				#else
				Picker(NSLocalizedString("Auto-Cleanup Cycle", comment: "iCloud auto cleanup cycle picker"), selection: $cloudKitCleanUpInterval) {
					ForEach(CloudKitAutoCleanUpInterval.allCases) { interval in
						Text(interval.displayName).tag(interval)
					}
				}
				.onChange(of: cloudKitCleanUpInterval) { _, newValue in
					StorageRetentionManager.shared.cloudKitAutoCleanUpInterval = newValue
					statusMessage = NSLocalizedString("iCloud auto-cleanup schedule updated.", comment: "iCloud schedule updated")
				}
				#endif

				Toggle(NSLocalizedString("Also Clean Up Old Read Status Records", comment: "Clean stale statuses toggle"), isOn: $cloudKitDeleteStaleStatuses)
					.onChange(of: cloudKitDeleteStaleStatuses) { _, newValue in
						StorageRetentionManager.shared.cloudKitAutoDeleteStaleStatuses = newValue
					}

				HStack {
					Text(NSLocalizedString("Last iCloud Cleanup", comment: "Last iCloud cleanup label"))
					Spacer()
					if let lastCloudKitCleanUpDate {
						Text(lastCloudKitCleanUpDate, format: .dateTime.year().month().day().hour().minute())
							.foregroundStyle(.secondary)
					} else {
						Text(NSLocalizedString("Never", comment: "Never cleaned up"))
							.foregroundStyle(.secondary)
					}
				}

				Button {
					cleanUpCloudKitNow()
				} label: {
					HStack {
						Label(NSLocalizedString("Clean Up iCloud Data Now", comment: "Clean up iCloud now button"), systemImage: "icloud.and.arrow.up")
						if isCleaningCloudKit {
							Spacer()
							ProgressView()
								.controlSize(.small)
						}
					}
				}
				.disabled(!hasiCloudAccount || isCleaningCloudKit)
			} header: {
				Text(NSLocalizedString("iCloud Data Auto-Cleanup", comment: "iCloud cleanup section"))
			} footer: {
				if hasiCloudAccount {
					Text(NSLocalizedString("Periodically removes obsolete read and orphaned content records from iCloud while keeping starred articles, Read Later, Newsletters, and unread article statuses intact.", comment: "iCloud cleanup footer"))
				} else {
					Text(NSLocalizedString("Add an iCloud account to enable automatic iCloud storage cleanup.", comment: "No iCloud account footer"))
				}
			}

			if let statusMessage {
				Section {
					Text(statusMessage)
						.font(.footnote)
						.foregroundStyle(.secondary)
				}
			}

			if let errorMessage {
				Section {
					Text(errorMessage)
						.font(.footnote)
						.foregroundStyle(.red)
				}
			}
		}
		#if os(macOS)
		.formStyle(.grouped)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		#else
		.navigationTitle(NSLocalizedString("Storage & Cache", comment: "Storage & Cache settings title"))
		.navigationBarTitleDisplayMode(.inline)
		#endif
		.task {
			await refreshUsage()
		}
	}
}

private extension StorageAndCacheSettingsView {

	static func formatBytes(_ bytes: Int64) -> String {
		ByteCountFormatter.string(fromByteCount: max(bytes, 0), countStyle: .file)
	}

	func refreshUsage() async {
		isLoadingUsage = true
		let usage = await StorageRetentionManager.shared.calculateLocalStorageUsage()
		storageUsage = usage
		lastCloudKitCleanUpDate = StorageRetentionManager.shared.lastCloudKitCleanUpDate
		isLoadingUsage = false
	}

	func pruneImagesQuietly() {
		Task {
			_ = await StorageRetentionManager.shared.applyRetentionPolicyAndCompactNow()
			await refreshUsage()
		}
	}

	func applyRetentionAndCompact() {
		errorMessage = nil
		statusMessage = nil
		isCompacting = true
		Task {
			defer { isCompacting = false }
			let purged = await StorageRetentionManager.shared.applyRetentionPolicyAndCompactNow()
			await refreshUsage()
			if purged == 0 {
				statusMessage = NSLocalizedString("Cache pruned and databases compacted. No expired articles found.", comment: "Compact finished none purged")
			} else {
				statusMessage = String(format: NSLocalizedString("Removed %d expired articles, pruned cache, and compacted databases.", comment: "Compact finished with purged count"), purged)
			}
		}
	}

	func clearLocalCache() {
		errorMessage = nil
		statusMessage = nil
		isClearingCache = true
		Task {
			defer { isClearingCache = false }
			let removed = await StorageRetentionManager.shared.clearLocalImageAndWebCacheNow()
			await refreshUsage()
			statusMessage = String(format: NSLocalizedString("Cleared %d cached article images and temporary web cache.", comment: "Clear cache finished"), removed)
		}
	}

	func cleanUpCloudKitNow() {
		errorMessage = nil
		statusMessage = nil
		isCleaningCloudKit = true
		Task {
			defer { isCleaningCloudKit = false }
			do {
				let deleted = try await StorageRetentionManager.shared.runCloudKitCleanUpNow()
				lastCloudKitCleanUpDate = StorageRetentionManager.shared.lastCloudKitCleanUpDate
				if deleted == 0 {
					statusMessage = NSLocalizedString("iCloud storage is already clean.", comment: "iCloud cleanup none deleted")
				} else {
					statusMessage = String(format: NSLocalizedString("Cleaned up %d obsolete records from iCloud.", comment: "iCloud cleanup finished"), deleted)
				}
			} catch {
				errorMessage = error.localizedDescription
			}
		}
	}
}
