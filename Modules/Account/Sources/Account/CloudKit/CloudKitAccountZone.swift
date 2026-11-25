//
//  CloudKitAccountZone.swift
//  Account
//
//  Created by Maurice Parker on 3/21/20.
//  Copyright © 2020 Ranchero Software, LLC. All rights reserved.
//

import Foundation
import os
import RSCore
import RSWeb
import RSParser
import CloudKit
import CloudKitSync

enum CloudKitAccountZoneError: LocalizedError {
	case unknown
	var errorDescription: String? {
		return NSLocalizedString("An unexpected CloudKit error occurred.", comment: "An unexpected CloudKit error occurred.")
	}
}

@MainActor final class CloudKitAccountZone: CloudKitZone {
	var zoneID: CKRecordZone.ID

    weak var container: CKContainer?
    weak var database: CKDatabase?
	var delegate: CloudKitZoneDelegate?
	var fetchChangesPageHandler: CloudKitZoneFetchPageHandler?

	static let defaultAccountRecordName = "Account"

	struct AccountDiscoveryResult: Sendable {
		let externalID: String
		let allAccountExternalIDs: Set<String>
		let didCreateNewAccount: Bool
	}

	struct CloudKitFeed {
		static let recordType = "AccountWebFeed"
		struct Fields {
			static let url = "url"
			static let name = "name"
			static let editedName = "editedName"
			static let homePageURL = "homePageURL"
			static let containerExternalIDs = "containerExternalIDs"
		}
	}

	struct CloudKitContainer {
		static let recordType = "AccountContainer"
		struct Fields {
			static let isAccount = "isAccount"
			static let name = "name"
		}
	}

	init(container: CKContainer) {
		self.container = container
		self.database = container.privateCloudDatabase
		self.zoneID = CKRecordZone.ID(zoneName: "Account", ownerName: CKCurrentUserDefaultName)
	}

	func importOPML(rootExternalID: String, items: [OPMLItem]) async throws {
		var records = [CKRecord]()
		var feedRecords = [String: CKRecord]()

		func processFeed(feedSpecifier: OPMLFeedSpecifier, containerExternalID: String) {
			if let feedRecord = feedRecords[feedSpecifier.feedURL], var containerExternalIDs = feedRecord[CloudKitFeed.Fields.containerExternalIDs] as? [String] {
				containerExternalIDs.append(containerExternalID)
				feedRecord[CloudKitFeed.Fields.containerExternalIDs] = containerExternalIDs
			} else {
				let feedRecord = newFeedCKRecord(feedSpecifier: feedSpecifier, containerExternalID: containerExternalID)
				records.append(feedRecord)
				feedRecords[feedSpecifier.feedURL] = feedRecord
			}
		}

		for item in items {
			if let feedSpecifier = item.feedSpecifier {
				processFeed(feedSpecifier: feedSpecifier, containerExternalID: rootExternalID)
			} else {
				if let title = item.titleFromAttributes {
					let containerRecord = newContainerCKRecord(name: title)
					records.append(containerRecord)
					if let itemChildren = item.children {
						for itemChild in itemChildren {
							if let feedSpecifier = itemChild.feedSpecifier {
								processFeed(feedSpecifier: feedSpecifier, containerExternalID: containerRecord.externalID)
							}
						}
					}
				}
			}
		}

		try await save(records)
	}

	///  Persist a feed record to iCloud and return the external key
	func createFeed(url: String, name: String?, editedName: String?, homePageURL: String?, container: Container) async throws -> String {
		let recordID = CKRecord.ID(recordName: url.md5String, zoneID: zoneID)
		let record = CKRecord(recordType: CloudKitFeed.recordType, recordID: recordID)
		record[CloudKitFeed.Fields.url] = url
		record[CloudKitFeed.Fields.name] = name
		if let editedName = editedName {
			record[CloudKitFeed.Fields.editedName] = editedName
		}
		if let homePageURL = homePageURL {
			record[CloudKitFeed.Fields.homePageURL] = homePageURL
		}

		guard let containerExternalID = container.externalID else {
			throw CloudKitZoneError.corruptAccount
		}
		record[CloudKitFeed.Fields.containerExternalIDs] = [containerExternalID]

		try await save(record)
		return record.externalID
	}

	/// Rename the given feed
	func renameFeed(_ feed: Feed, editedName: String?) async throws {
		guard let externalID = feed.externalID else {
			throw CloudKitZoneError.corruptAccount
		}

		let recordID = CKRecord.ID(recordName: externalID, zoneID: zoneID)
		let record = CKRecord(recordType: CloudKitFeed.recordType, recordID: recordID)
		record[CloudKitFeed.Fields.editedName] = editedName

		try await save(record)
	}

	/// Removes a feed from a container and optionally deletes it, returning true if deleted
	func removeFeed(_ feed: Feed, from: Container) async throws -> Bool {
		guard let fromContainerExternalID = from.externalID else {
			throw CloudKitZoneError.corruptAccount
		}

		do {
			let record = try await fetch(externalID: feed.externalID)

			if let containerExternalIDs = record[CloudKitFeed.Fields.containerExternalIDs] as? [String] {
				var containerExternalIDSet = Set(containerExternalIDs)
				containerExternalIDSet.remove(fromContainerExternalID)

				if containerExternalIDSet.isEmpty {
					try await delete(externalID: feed.externalID)
					return true
				} else {
					record[CloudKitFeed.Fields.containerExternalIDs] = Array(containerExternalIDSet)
					try await save(record)
					return false
				}
			}
			return false
		} catch {
			if let ckError = ((error as? CloudKitError)?.error as? CKError), ckError.code == .unknownItem {
				return true
			} else {
				throw error
			}
		}
	}

	func moveFeed(_ feed: Feed, from: Container, to: Container) async throws {
		guard let fromContainerExternalID = from.externalID, let toContainerExternalID = to.externalID else {
			throw CloudKitZoneError.corruptAccount
		}

		let record = try await fetch(externalID: feed.externalID)
		if let containerExternalIDs = record[CloudKitFeed.Fields.containerExternalIDs] as? [String] {
			var containerExternalIDSet = Set(containerExternalIDs)
			containerExternalIDSet.remove(fromContainerExternalID)
			containerExternalIDSet.insert(toContainerExternalID)
			record[CloudKitFeed.Fields.containerExternalIDs] = Array(containerExternalIDSet)
			try await save(record)
		}
	}

	func addFeed(_ feed: Feed, to: Container) async throws {
		guard let toContainerExternalID = to.externalID else {
			throw CloudKitZoneError.corruptAccount
		}

		let record = try await fetch(externalID: feed.externalID)
		if let containerExternalIDs = record[CloudKitFeed.Fields.containerExternalIDs] as? [String] {
			var containerExternalIDSet = Set(containerExternalIDs)
			containerExternalIDSet.insert(toContainerExternalID)
			record[CloudKitFeed.Fields.containerExternalIDs] = Array(containerExternalIDSet)
			try await save(record)
		}
	}

	func findFeedExternalIDs(for folder: Folder) async throws -> [String] {
		guard let folderExternalID = folder.externalID else {
			throw CloudKitAccountZoneError.unknown
		}

		let predicate = NSPredicate(format: "containerExternalIDs CONTAINS %@", folderExternalID)
		let ckQuery = CKQuery(recordType: CloudKitFeed.recordType, predicate: predicate)

		do {
			let records = try await query(ckQuery)
			return records.map { $0.externalID }
		} catch {
			if let ckError = ((error as? CloudKitError)?.error as? CKError) ?? (error as? CKError),
			   ckError.code == .invalidArguments {
				let allRecords = try await fetchAllRecordsInZone()
				return allRecords.compactMap { record in
					guard record.recordType == CloudKitFeed.recordType,
						  let containerExternalIDs = record[CloudKitFeed.Fields.containerExternalIDs] as? [String],
						  containerExternalIDs.contains(folderExternalID) else {
						return nil
					}
					return record.externalID
				}
			}
			throw error
		}
	}

	func createFolder(name: String) async throws -> String {
		try await createContainer(name: name, isAccount: false)
	}

	func renameFolder(_ folder: Folder, to name: String) async throws {
		guard let externalID = folder.externalID else {
			throw CloudKitZoneError.corruptAccount
		}

		let recordID = CKRecord.ID(recordName: externalID, zoneID: zoneID)
		let record = CKRecord(recordType: CloudKitContainer.recordType, recordID: recordID)
		record[CloudKitContainer.Fields.name] = name

		try await save(record)
	}

	func removeFolder(_ folder: Folder) async throws {
		try await delete(externalID: folder.externalID)
	}

	// MARK: - Account Discovery & Initialization

	/// Checks the private CloudKit `Account` zone for an existing root account container
	/// without requiring any CloudKit queryable indexes. If none exists, creates the zone
	/// (if needed) and initializes a deterministic root `AccountContainer` record.
	func findOrCreateAccount() async throws -> AccountDiscoveryResult {
		do {
			let records = try await fetchAllRecordsInZone()
			let accountRecords = records.filter { record in
				record.recordType == CloudKitContainer.recordType
					&& (record[CloudKitContainer.Fields.isAccount] as? String) == "1"
			}

			if !accountRecords.isEmpty {
				let allIDs = Set(accountRecords.map { $0.externalID })
				let canonicalRecord = selectCanonicalAccountRecord(from: accountRecords)
				return AccountDiscoveryResult(
					externalID: canonicalRecord.externalID,
					allAccountExternalIDs: allIDs,
					didCreateNewAccount: false
				)
			}

			let externalID = try await createRootAccountContainer()
			return AccountDiscoveryResult(
				externalID: externalID,
				allAccountExternalIDs: [externalID],
				didCreateNewAccount: true
			)
		} catch {
			switch CloudKitZoneResult.resolve(error) {
			case .zoneNotFound, .userDeletedZone:
				try await createZoneRecord()
				let externalID = try await createRootAccountContainer()
				return AccountDiscoveryResult(
					externalID: externalID,
					allAccountExternalIDs: [externalID],
					didCreateNewAccount: true
				)
			case .retry(let timeToWait):
				await delaySeconds(timeToWait)
				return try await findOrCreateAccount()
			default:
				throw CloudKitError(error)
			}
		}
	}
}

private extension CloudKitAccountZone {

	final class ZoneScanState: @unchecked Sendable {
		private let lock = NSLock()
		private var records = [CKRecord]()
		private var zoneError: Error?

		func append(_ record: CKRecord) {
			lock.lock()
			records.append(record)
			lock.unlock()
		}

		func setZoneError(_ error: Error) {
			lock.lock()
			if zoneError == nil {
				zoneError = error
			}
			lock.unlock()
		}

		func finish() -> ([CKRecord], Error?) {
			lock.lock()
			defer { lock.unlock() }
			return (records, zoneError)
		}
	}

	func fetchAllRecordsInZone() async throws -> [CKRecord] {
		guard let database else {
			throw CloudKitZoneError.unknown
		}

		let zoneID = self.zoneID
		let state = ZoneScanState()

		return try await withCheckedThrowingContinuation { continuation in
			let zoneConfig = CKFetchRecordZoneChangesOperation.ZoneConfiguration()
			zoneConfig.previousServerChangeToken = nil
			let op = CKFetchRecordZoneChangesOperation(recordZoneIDs: [zoneID], configurationsByRecordZoneID: [zoneID: zoneConfig])
			op.fetchAllChanges = true
			op.qualityOfService = Self.qualityOfService

			op.recordWasChangedBlock = { _, result in
				if case .success(let record) = result {
					state.append(record)
				}
			}

			op.recordZoneFetchResultBlock = { _, result in
				if case .failure(let error) = result {
					state.setZoneError(error)
				}
			}

			op.fetchRecordZoneChangesResultBlock = { result in
				let (records, zoneError) = state.finish()
				switch result {
				case .success:
					if let zoneError {
						continuation.resume(throwing: zoneError)
					} else {
						continuation.resume(returning: records)
					}
				case .failure(let error):
					continuation.resume(throwing: zoneError ?? error)
				}
			}

			database.add(op)
		}
	}

	func selectCanonicalAccountRecord(from records: [CKRecord]) -> CKRecord {
		if let deterministic = records.first(where: { $0.externalID == Self.defaultAccountRecordName }) {
			return deterministic
		}
		return records.sorted { lhs, rhs in
			let lhsDate = lhs.creationDate ?? .distantFuture
			let rhsDate = rhs.creationDate ?? .distantFuture
			if lhsDate != rhsDate {
				return lhsDate < rhsDate
			}
			return lhs.externalID < rhs.externalID
		}.first!
	}

	func createRootAccountContainer() async throws -> String {
		let recordID = CKRecord.ID(recordName: Self.defaultAccountRecordName, zoneID: zoneID)
		let record = CKRecord(recordType: CloudKitContainer.recordType, recordID: recordID)
		record[CloudKitContainer.Fields.name] = "Account"
		record[CloudKitContainer.Fields.isAccount] = "1"

		try await save(record)
		return record.externalID
	}

	func newFeedCKRecord(feedSpecifier: OPMLFeedSpecifier, containerExternalID: String) -> CKRecord {
		let record = CKRecord(recordType: CloudKitFeed.recordType, recordID: generateRecordID())
		record[CloudKitFeed.Fields.url] = feedSpecifier.feedURL
		if let editedName = feedSpecifier.title {
			record[CloudKitFeed.Fields.editedName] = editedName
		}
		if let homePageURL = feedSpecifier.homePageURL {
			record[CloudKitFeed.Fields.homePageURL] = homePageURL
		}
		record[CloudKitFeed.Fields.containerExternalIDs] = [containerExternalID]
		return record
	}

	func newContainerCKRecord(name: String) -> CKRecord {
		let record = CKRecord(recordType: CloudKitContainer.recordType, recordID: generateRecordID())
		record[CloudKitContainer.Fields.name] = name
		record[CloudKitContainer.Fields.isAccount] = "0"
		return record
	}

	func createContainer(name: String, isAccount: Bool) async throws -> String {
		let record = CKRecord(recordType: CloudKitContainer.recordType, recordID: generateRecordID())
		record[CloudKitContainer.Fields.name] = name
		record[CloudKitContainer.Fields.isAccount] = isAccount ? "1" : "0"

		try await save(record)
		return record.externalID
	}
}
