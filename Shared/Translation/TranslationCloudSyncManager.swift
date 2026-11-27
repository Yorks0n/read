//
//  TranslationCloudSyncManager.swift
//  Rillink
//
//  L4 cross-device translation payload sync using CloudKit Private Database
//  (dedicated `RillinkTranslations` custom zone, zlib-compressed payloads,
//  deterministic device-independent keys, on-demand fetch before remote API calls).
//

import Foundation
import CloudKit
import os
import RSCore

@MainActor final class TranslationCloudSyncManager {

	static let shared = TranslationCloudSyncManager()

	private static let logger = Logger(subsystem: Logger.nnwSubsystem, category: "TranslationCloudSyncManager")
	private static let zoneName = "RillinkTranslations"
	private static let recordType = "ArticleTranslation"

	private enum FieldKey {
		static let articleID = "articleID"
		static let contentHash = "contentHash"
		static let targetLanguageCode = "targetLanguageCode"
		static let providerFingerprint = "providerFingerprint"
		static let totalSegmentCount = "totalSegmentCount"
		static let updatedAt = "updatedAt"
		static let isArchived = "isArchived"
		static let compressedPayload = "compressedPayload"
	}

	private let zoneID = CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName)
	private var hasEnsuredZone = false
	private var isCloudKitUnavailable = false

	private init() {}

	private static func containerIdentifier() -> String {
		let orgID = Bundle.main.object(forInfoDictionaryKey: "OrganizationIdentifier") as? String ?? "com.yorks0n"
		return "iCloud.\(orgID).Rillink"
	}

	private func makeContainer() -> CKContainer {
		CKContainer(identifier: Self.containerIdentifier())
	}

	private func isEligibleForCloudSync() -> Bool {
		guard !Platform.isRunningUnitTests, !isCloudKitUnavailable else {
			return false
		}
		return TranslationSettingsStore.shared.config.enableCloudSync
	}

	// MARK: - On-Demand Pull (Device B hits Device A's translation before calling API)

	func fetchRecord(
		syncKey: String,
		localKey: String,
		expectedContentHash: String,
		timeoutSeconds: TimeInterval = 2.0
	) async -> ArticleTranslationRecord? {
		guard isEligibleForCloudSync() else {
			return nil
		}

		let container = makeContainer()
		let database = container.privateCloudDatabase
		let recordID = CKRecord.ID(recordName: syncKey, zoneID: zoneID)

		do {
			let status = try await container.accountStatus()
			guard status == .available else {
				return nil
			}
		} catch {
			return nil
		}

		let fetchedRecord: CKRecord? = await withTaskGroup(of: CKRecord?.self) { group in
			group.addTask {
				do {
					return try await database.record(for: recordID)
				} catch let ckError as CKError where ckError.code == .unknownItem || ckError.code == .zoneNotFound {
					return nil
				} catch {
					return nil
				}
			}
			group.addTask {
				try? await Task.sleep(for: .seconds(timeoutSeconds))
				return nil
			}
			let first = await group.next() ?? nil
			group.cancelAll()
			return first
		}

		guard let ckRecord = fetchedRecord else {
			return nil
		}

		return decodeRecord(ckRecord, localKey: localKey, expectedContentHash: expectedContentHash)
	}

	// MARK: - Async Push (Debounced after batch completion / archive)

	func uploadRecord(
		_ record: ArticleTranslationRecord,
		providerKind: TranslationProviderKind,
		isArchived: Bool
	) {
		guard isEligibleForCloudSync(), !record.segments.isEmpty else {
			return
		}
		let config = TranslationSettingsStore.shared.config
		// Default policy: sync OpenAI-compatible and Archived translations to avoid unnecessary iCloud churn;
		// Apple Native non-archived translations sync only if user opts in.
		if providerKind == .appleNative && !isArchived && !config.syncAppleNativeToCloud {
			return
		}

		Task { @MainActor [weak self] in
			await self?.performUpload(record, isArchived: isArchived)
		}
	}

	private func performUpload(_ record: ArticleTranslationRecord, isArchived: Bool) async {
		let container = makeContainer()
		do {
			let status = try await container.accountStatus()
			guard status == .available else {
				return
			}
		} catch {
			return
		}

		let database = container.privateCloudDatabase
		do {
			try await ensureZoneExists(in: database)
		} catch {
			Self.logger.error("TranslationCloudSyncManager: failed to ensure CloudKit zone: \(error.localizedDescription, privacy: .public)")
			return
		}

		let recordID = CKRecord.ID(recordName: record.syncKey, zoneID: zoneID)
		var recordToUpload = record

		// Merge with existing remote segments if present so partial progress from multiple devices never clobbers.
		if let existingCK = try? await database.record(for: recordID),
		   let existingDecoded = decodeRecord(existingCK, localKey: record.localKey, expectedContentHash: record.contentHash) {
			recordToUpload = existingDecoded.merging(with: record)
			populateCKRecord(existingCK, from: recordToUpload, isArchived: isArchived)
			do {
				_ = try await database.save(existingCK)
			} catch {
				Self.logger.error("TranslationCloudSyncManager: failed updating CloudKit translation record: \(error.localizedDescription, privacy: .public)")
			}
			return
		}

		let ckRecord = CKRecord(recordType: Self.recordType, recordID: recordID)
		populateCKRecord(ckRecord, from: recordToUpload, isArchived: isArchived)
		do {
			_ = try await database.save(ckRecord)
		} catch {
			Self.logger.error("TranslationCloudSyncManager: failed saving CloudKit translation record: \(error.localizedDescription, privacy: .public)")
		}
	}

	private func ensureZoneExists(in database: CKDatabase) async throws {
		guard !hasEnsuredZone else {
			return
		}
		let zone = CKRecordZone(zoneID: zoneID)
		_ = try await database.save(zone)
		hasEnsuredZone = true
	}

	private func populateCKRecord(_ ckRecord: CKRecord, from record: ArticleTranslationRecord, isArchived: Bool) {
		ckRecord[FieldKey.articleID] = record.articleID as CKRecordValue
		ckRecord[FieldKey.contentHash] = record.contentHash as CKRecordValue
		ckRecord[FieldKey.targetLanguageCode] = record.targetLanguageCode as CKRecordValue
		ckRecord[FieldKey.providerFingerprint] = record.providerFingerprint as CKRecordValue
		ckRecord[FieldKey.totalSegmentCount] = record.totalSegmentCount as CKRecordValue
		ckRecord[FieldKey.updatedAt] = record.updatedAt as CKRecordValue
		ckRecord[FieldKey.isArchived] = (isArchived ? 1 : 0) as CKRecordValue

		if let jsonData = try? JSONEncoder().encode(record.segments),
		   let compressed = try? (jsonData as NSData).compressed(using: .zlib) as Data {
			ckRecord[FieldKey.compressedPayload] = compressed as CKRecordValue
		}
	}

	private func decodeRecord(
		_ ckRecord: CKRecord,
		localKey: String,
		expectedContentHash: String
	) -> ArticleTranslationRecord? {
		guard let contentHash = ckRecord[FieldKey.contentHash] as? String,
			  contentHash == expectedContentHash,
			  let compressed = ckRecord[FieldKey.compressedPayload] as? Data,
			  let decompressed = try? (compressed as NSData).decompressed(using: .zlib) as Data,
			  let segments = try? JSONDecoder().decode([String: String].self, from: decompressed),
			  !segments.isEmpty else {
			return nil
		}

		let articleID = ckRecord[FieldKey.articleID] as? String ?? ""
		let targetLanguageCode = ckRecord[FieldKey.targetLanguageCode] as? String ?? ""
		let providerFingerprint = ckRecord[FieldKey.providerFingerprint] as? String ?? "cloud"
		let totalSegmentCount = ckRecord[FieldKey.totalSegmentCount] as? Int ?? segments.count
		let updatedAt = ckRecord[FieldKey.updatedAt] as? Date ?? Date()

		return ArticleTranslationRecord(
			localKey: localKey,
			syncKey: ckRecord.recordID.recordName,
			articleID: articleID,
			contentHash: contentHash,
			targetLanguageCode: targetLanguageCode,
			providerFingerprint: providerFingerprint,
			segments: segments,
			totalSegmentCount: totalSegmentCount,
			createdAt: updatedAt,
			updatedAt: updatedAt,
			lastAccessedAt: Date()
		)
	}
}
