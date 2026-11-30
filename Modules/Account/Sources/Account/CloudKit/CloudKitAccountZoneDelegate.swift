//
//  CloudKitAccountZoneDelegate.swift
//  Account
//
//  Created by Maurice Parker on 3/29/20.
//  Copyright © 2020 Ranchero Software, LLC. All rights reserved.
//

import Foundation
import os
import RSWeb
import CloudKit
import RSCore
import Articles
import CloudKitSync

final class CloudKitAcountZoneDelegate: CloudKitZoneDelegate {

	private typealias UnclaimedFeed = (url: URL, name: String?, editedName: String?, homePageURL: String?, feedExternalID: String)
	private var newUnclaimedFeeds = [String: [UnclaimedFeed]]()
	private var existingUnclaimedFeeds = [String: [Feed]]()
	private var knownAccountExternalIDs = Set<String>()

	weak var account: Account?
	weak var articlesZone: CloudKitArticlesZone?

	/// Number of records changed in the most recent sync.
	private(set) var lastChangedCount = 0
	/// Number of records deleted in the most recent sync.
	private(set) var lastDeletedCount = 0

	@MainActor init(account: Account, articlesZone: CloudKitArticlesZone) {
		self.account = account
		self.articlesZone = articlesZone
		if let externalID = account.externalID {
			self.knownAccountExternalIDs.insert(externalID)
		}
	}

	@MainActor func registerAccountExternalIDs(_ externalIDs: Set<String>) {
		knownAccountExternalIDs.formUnion(externalIDs)
		guard let account else {
			return
		}
		for externalID in externalIDs {
			claimUnclaimedFeeds(for: externalID, into: account)
		}
	}

	@MainActor func cloudKitDidModify(changed: [CKRecord], deleted: [CloudKitRecordKey]) async throws {
		lastChangedCount = changed.count
		lastDeletedCount = deleted.count
		for deletedRecordKey in deleted {
			switch deletedRecordKey.recordType {
			case CloudKitAccountZone.CloudKitFeed.recordType:
				removeFeed(deletedRecordKey.recordID.externalID)
			case CloudKitAccountZone.CloudKitContainer.recordType:
				removeContainer(deletedRecordKey.recordID.externalID)
			default:
				assertionFailure("Unknown record type: \(deletedRecordKey.recordType)")
			}
		}

		// Process containers before feeds so root account IDs and folders are registered first.
		let changedContainers = changed.filter { $0.recordType == CloudKitAccountZone.CloudKitContainer.recordType }
		let otherChanged = changed.filter { $0.recordType != CloudKitAccountZone.CloudKitContainer.recordType }

		for changedRecord in changedContainers {
			addOrUpdateContainer(changedRecord)
		}

		for changedRecord in otherChanged {
			switch changedRecord.recordType {
			case CloudKitAccountZone.CloudKitFeed.recordType:
				addOrUpdateFeed(changedRecord)
			default:
				assertionFailure("Unknown record type: \(changedRecord.recordType)")
			}
		}
	}

	@MainActor func addOrUpdateFeed(_ record: CKRecord) {
		guard let account = account,
			let urlString = record[CloudKitAccountZone.CloudKitFeed.Fields.url] as? String,
			let containerExternalIDs = record[CloudKitAccountZone.CloudKitFeed.Fields.containerExternalIDs] as? [String],
			let url = URL(string: urlString) else {
				return
		}

		let name = record[CloudKitAccountZone.CloudKitFeed.Fields.name] as? String
		let editedName = record[CloudKitAccountZone.CloudKitFeed.Fields.editedName] as? String
		let homePageURL = record[CloudKitAccountZone.CloudKitFeed.Fields.homePageURL] as? String

		if let feed = account.existingFeed(withExternalID: record.externalID) {
			updateFeed(feed, name: name, editedName: editedName, homePageURL: homePageURL, containerExternalIDs: containerExternalIDs)
		} else {
			for containerExternalID in containerExternalIDs {
				if let container = resolveContainer(withExternalID: containerExternalID, in: account) {
					createFeedIfNecessary(url: url, name: name, editedName: editedName, homePageURL: homePageURL, feedExternalID: record.externalID, container: container)
				} else {
					addNewUnclaimedFeed(url: url, name: name, editedName: editedName, homePageURL: homePageURL, feedExternalID: record.externalID, containerExternalID: containerExternalID)
				}
			}
		}
	}

	@MainActor func removeFeed(_ externalID: String) {
		if let feed = account?.existingFeed(withExternalID: externalID), let containers = account?.existingContainers(withFeed: feed) {
			for container in containers {
				feed.dropConditionalGetInfo()
				container.removeFeedFromTreeAtTopLevel(feed)
			}
		}
	}

	@MainActor func addOrUpdateContainer(_ record: CKRecord) {
		guard let account = account,
			let name = record[CloudKitAccountZone.CloudKitContainer.Fields.name] as? String,
			let isAccount = record[CloudKitAccountZone.CloudKitContainer.Fields.isAccount] as? String else {
				return
		}

		if isAccount == "1" {
			knownAccountExternalIDs.insert(record.externalID)
			if account.externalID == nil {
				account.externalID = record.externalID
			}
			claimUnclaimedFeeds(for: record.externalID, into: account)
			return
		}

		var folder = account.existingFolder(withExternalID: record.externalID)
		folder?.name = name

		if folder == nil {
			folder = account.ensureFolder(with: name)
			folder?.externalID = record.externalID
		}

		guard let container = folder, let containerExternalID = container.externalID else { return }
		claimUnclaimedFeeds(for: containerExternalID, into: container)
	}

	@MainActor func removeContainer(_ externalID: String) {
		if let folder = account?.existingFolder(withExternalID: externalID) {
			account?.removeFolderFromTree(folder)
		}
	}

}

private extension CloudKitAcountZoneDelegate {

	@MainActor func resolveContainer(withExternalID externalID: String, in account: Account) -> Container? {
		if let container = account.existingContainer(withExternalID: externalID) {
			return container
		}
		if knownAccountExternalIDs.contains(externalID) {
			return account
		}
		return nil
	}

	@MainActor func claimUnclaimedFeeds(for containerExternalID: String, into container: Container) {
		guard let account else {
			return
		}
		if let unclaimed = newUnclaimedFeeds[containerExternalID] {
			for newUnclaimedFeed in unclaimed {
				createFeedIfNecessary(url: newUnclaimedFeed.url,
									  name: newUnclaimedFeed.name,
									  editedName: newUnclaimedFeed.editedName,
									  homePageURL: newUnclaimedFeed.homePageURL,
									  feedExternalID: newUnclaimedFeed.feedExternalID,
									  container: container)
			}
			self.newUnclaimedFeeds.removeValue(forKey: containerExternalID)
		}

		if let unclaimed = existingUnclaimedFeeds[containerExternalID] {
			for existingUnclaimedFeed in unclaimed {
				// Clear the top-level safety-net fallback (no-op if not there) so we don't leave a duplicate.
				if container !== account {
					account.removeFeedFromTreeAtTopLevel(existingUnclaimedFeed)
				}
				container.addFeedToTreeAtTopLevel(existingUnclaimedFeed)
			}
			self.existingUnclaimedFeeds.removeValue(forKey: containerExternalID)
		}
	}

	@MainActor func updateFeed(_ feed: Feed, name: String?, editedName: String?, homePageURL: String?, containerExternalIDs: [String]) {
		guard let account = account else { return }

		feed.name = name
		feed.editedName = editedName
		feed.homePageURL = homePageURL

		let existingContainers = account.existingContainers(withFeed: feed)
		let existingContainerExternalIds = existingContainers.compactMap { $0.externalID }

		let normalizedContainerExternalIDs: [String] = containerExternalIDs.map { externalID in
			if knownAccountExternalIDs.contains(externalID), let canonicalAccountID = account.externalID {
				return canonicalAccountID
			}
			return externalID
		}

		let diff = normalizedContainerExternalIDs.difference(from: existingContainerExternalIds)

		for change in diff {
			switch change {
			case .remove(_, let externalID, _):
				if let container = existingContainers.first(where: { $0.externalID == externalID }) {
					container.removeFeedFromTreeAtTopLevel(feed)
				}
			case .insert(_, let externalID, _):
				if let container = resolveContainer(withExternalID: externalID, in: account) {
					container.addFeedToTreeAtTopLevel(feed)
				} else {
					addExistingUnclaimedFeed(feed, containerExternalID: externalID)
				}
			}
		}

		// Never leave a moved feed invisible: if its destination container(s) aren't known locally yet,
		// keep it visible at the top level. addOrUpdateContainer relocates it when the folder record arrives.
		// <https://github.com/Ranchero-Software/NetNewsWire/issues/5124>
		if account.existingContainers(withFeed: feed).isEmpty {
			account.addFeedToTreeAtTopLevel(feed)
		}
	}

	@MainActor func createFeedIfNecessary(url: URL, name: String?, editedName: String?, homePageURL: String?, feedExternalID: String, container: Container) {
		guard let account = account else { return }

		if account.existingFeed(withExternalID: feedExternalID) != nil {
			return
		}

		if let existing = account.existingFeed(withURL: url.absoluteString) {
			existing.externalID = feedExternalID
			if let name {
				existing.name = name
			}
			if let editedName {
				existing.editedName = editedName
			}
			if let homePageURL {
				existing.homePageURL = homePageURL
			}
			account.structureDidChange()
			if !container.has(existing) {
				container.addFeedToTreeAtTopLevel(existing)
			}
			return
		}

		let feed = account.createFeed(with: name, url: url.absoluteString, feedID: url.absoluteString, homePageURL: homePageURL)
		feed.editedName = editedName
		feed.externalID = feedExternalID
		container.addFeedToTreeAtTopLevel(feed)
	}

	func addNewUnclaimedFeed(url: URL, name: String?, editedName: String?, homePageURL: String?, feedExternalID: String, containerExternalID: String) {
		if var unclaimedFeeds = self.newUnclaimedFeeds[containerExternalID] {
			unclaimedFeeds.append(UnclaimedFeed(url: url, name: name, editedName: editedName, homePageURL: homePageURL, feedExternalID: feedExternalID))
			self.newUnclaimedFeeds[containerExternalID] = unclaimedFeeds
		} else {
			var unclaimedFeeds = [UnclaimedFeed]()
			unclaimedFeeds.append(UnclaimedFeed(url: url, name: name, editedName: editedName, homePageURL: homePageURL, feedExternalID: feedExternalID))
			self.newUnclaimedFeeds[containerExternalID] = unclaimedFeeds
		}
	}

	func addExistingUnclaimedFeed(_ feed: Feed, containerExternalID: String) {
		if var unclaimedFeeds = self.existingUnclaimedFeeds[containerExternalID] {
			unclaimedFeeds.append(feed)
			self.existingUnclaimedFeeds[containerExternalID] = unclaimedFeeds
		} else {
			var unclaimedFeeds = [Feed]()
			unclaimedFeeds.append(feed)
			self.existingUnclaimedFeeds[containerExternalID] = unclaimedFeeds
		}
	}

}
