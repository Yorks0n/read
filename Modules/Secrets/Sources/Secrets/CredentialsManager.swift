//
//  CredentialsManager.swift
//  NetNewsWire
//
//  Created by Maurice Parker on 5/5/19.
//  Copyright © 2019 Ranchero Software. All rights reserved.
//

import Foundation
import os
import Security
import RSCore
import ErrorLog

public struct CredentialsManager {

	static let CredentialsManagerErrorSourceID = 100

	private static let logger = Logger(subsystem: Logger.nnwSubsystem, category: "CredentialsManager")

	private static let keychainGroup: String? = {
		guard let appGroup = Bundle.main.object(forInfoDictionaryKey: "AppGroup") as? String,
			  let appIdentifierPrefix = Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String,
			  !appIdentifierPrefix.isEmpty else {
			return nil
		}
		if appGroup.hasPrefix("group.") {
			return "\(appIdentifierPrefix)\(appGroup.dropFirst(6))"
		}
		if appGroup.hasPrefix(appIdentifierPrefix) {
			return appGroup
		}
		return "\(appIdentifierPrefix)\(appGroup)"
	}()

	/// Shared cross-platform (macOS/iOS) and cross-configuration (Debug/Release) keychain access group
	/// used for iCloud Keychain synchronized credentials.
	private static let synchronizableKeychainGroup: String? = {
		guard let group = keychainGroup else {
			return nil
		}
		if group.hasSuffix("-DEBUG") {
			return String(group.dropLast("-DEBUG".count))
		}
		return group
	}()

	/// Delays used between retry attempts. Total wait across all
	/// retries is 750ms, enough for most transient keychain errors.
	private static let retryDelays: [TimeInterval] = [0.05, 0.1, 0.2, 0.4]

	/// Returns true if the given keychain status is a transient error
	/// worth retrying (as opposed to a permanent failure or a valid
	/// "item not found" result).
	private static func isTransientKeychainError(_ status: OSStatus) -> Bool {
		switch status {
		case errSecSuccess, errSecItemNotFound, errSecDuplicateItem, errSecMissingEntitlement:
			return false
		default:
			return true
		}
	}

	public static func storeCredentials(_ credentials: Credentials, server: String, synchronizable: Bool = false) throws {
		if synchronizable {
			let storedInCloud = try storeSynchronizableCredentials(credentials, server: server)
			if storedInCloud {
				// Clean up any legacy local-only copy so iCloud Keychain remains the single source of truth.
				try? removeLocalCredentials(type: credentials.type, server: server, username: credentials.username)
				return
			}
		}

		try storeLocalCredentials(credentials, server: server)
	}

	public static func retrieveCredentials(type: CredentialsType, server: String, username: String, synchronizable: Bool = false) throws -> Credentials? {
		if synchronizable {
			var syncError: Error?
			do {
				if let syncedCredentials = try retrieveSynchronizableCredentials(type: type, server: server, username: username) {
					return syncedCredentials
				}
			} catch {
				syncError = error
			}
			// Fallback to legacy local-only credentials and migrate them to iCloud Keychain automatically.
			if let localCredentials = try retrieveLocalCredentials(type: type, server: server, username: username) {
				if let migrated = try? storeSynchronizableCredentials(localCredentials, server: server), migrated {
					try? removeLocalCredentials(type: type, server: server, username: username)
				}
				return localCredentials
			}
			if let syncError {
				throw syncError
			}
			return nil
		}

		return try retrieveLocalCredentials(type: type, server: server, username: username)
	}

	public static func removeCredentials(type: CredentialsType, server: String, username: String, synchronizable: Bool = false) throws {
		if synchronizable {
			try removeSynchronizableCredentials(type: type, server: server, username: username)
		}
		try removeLocalCredentials(type: type, server: server, username: username)
	}
}

private extension CredentialsManager {

	static func synchronizableBaseQuery(type: CredentialsType, server: String, username: String) -> [String: Any] {
		var query: [String: Any] = [
			kSecClass as String: kSecClassInternetPassword,
			kSecAttrAccount as String: username,
			kSecAttrServer as String: server,
			kSecAttrSynchronizable as String: true,
			kSecUseDataProtectionKeychain as String: true
		]

		if type != .basic {
			query[kSecAttrSecurityDomain as String] = type.rawValue
		}

		if let securityGroup = synchronizableKeychainGroup {
			query[kSecAttrAccessGroup as String] = securityGroup
		}

		return query
	}

	static func storeSynchronizableCredentials(_ credentials: Credentials, server: String) throws -> Bool {
		let searchQuery = synchronizableBaseQuery(type: credentials.type, server: server, username: credentials.username)
		let secretData = Data(credentials.secret.utf8)

		var addQuery = searchQuery
		addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
		addQuery[kSecValueData as String] = secretData

		var status = SecItemAdd(addQuery as CFDictionary, nil)
		if isTransientKeychainError(status) {
			for delay in retryDelays {
				Thread.sleep(forTimeInterval: delay)
				status = SecItemAdd(addQuery as CFDictionary, nil)
				if !isTransientKeychainError(status) {
					break
				}
			}
		}

		switch status {
		case errSecSuccess:
			return true
		case errSecMissingEntitlement:
			logger.info("CredentialsManager: iCloud Keychain unavailable (missing entitlement); falling back to local keychain")
			return false
		case errSecDuplicateItem:
			break
		default:
			logger.error("CredentialsManager: storeSynchronizableCredentials failed — \(CredentialsError.keychainStatusMessage(status), privacy: .public)")
			let error = CredentialsError.keychainStoreFailure(status: status)
			postAppDidEncounterError(operation: "Storing iCloud Keychain credentials", error: error)
			throw error
		}

		// Prefer in-place update for iCloud Keychain items to avoid delete+recreate sync races.
		let attributesToUpdate: [String: Any] = [
			kSecValueData as String: secretData,
			kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
		]
		let updateStatus = SecItemUpdate(searchQuery as CFDictionary, attributesToUpdate as CFDictionary)
		if updateStatus == errSecSuccess {
			return true
		}
		if updateStatus == errSecMissingEntitlement {
			logger.info("CredentialsManager: iCloud Keychain update unavailable (missing entitlement); falling back to local keychain")
			return false
		}

		// Fallback: delete and re-add if update failed unexpectedly.
		SecItemDelete(searchQuery as CFDictionary)
		let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
		if addStatus == errSecSuccess {
			return true
		}
		if addStatus == errSecMissingEntitlement {
			return false
		}

		logger.error("CredentialsManager: storeSynchronizableCredentials (after update/delete) failed — \(CredentialsError.keychainStatusMessage(addStatus), privacy: .public)")
		let error = CredentialsError.keychainStoreFailure(status: addStatus)
		postAppDidEncounterError(operation: "Storing iCloud Keychain credentials after update", error: error)
		throw error
	}

	static func retrieveSynchronizableCredentials(type: CredentialsType, server: String, username: String) throws -> Credentials? {
		var query = synchronizableBaseQuery(type: type, server: server, username: username)
		query[kSecMatchLimit as String] = kSecMatchLimitOne
		query[kSecReturnAttributes as String] = true
		query[kSecReturnData as String] = true

		var item: CFTypeRef?
		var status = SecItemCopyMatching(query as CFDictionary, &item)

		if isTransientKeychainError(status) {
			for delay in retryDelays {
				Thread.sleep(forTimeInterval: delay)
				item = nil
				status = SecItemCopyMatching(query as CFDictionary, &item)
				if !isTransientKeychainError(status) {
					break
				}
			}
		}

		guard status != errSecItemNotFound && status != errSecMissingEntitlement else {
			return nil
		}

		guard status == errSecSuccess else {
			logger.error("CredentialsManager: retrieveSynchronizableCredentials failed — \(CredentialsError.keychainStatusMessage(status), privacy: .public) for type \(type.rawValue, privacy: .public)")
			let error = CredentialsError.keychainRetrieveFailure(status: status)
			postAppDidEncounterError(operation: "Retrieving iCloud Keychain credentials", error: error)
			throw error
		}

		guard let existingItem = item as? [String: Any],
			  let secretData = existingItem[kSecValueData as String] as? Data,
			  let secret = String(data: secretData, encoding: .utf8) else {
			return nil
		}

		return Credentials(type: type, username: username, secret: secret)
	}

	static func removeSynchronizableCredentials(type: CredentialsType, server: String, username: String) throws {
		let query = synchronizableBaseQuery(type: type, server: server, username: username)

		var status = SecItemDelete(query as CFDictionary)
		if isTransientKeychainError(status) {
			for delay in retryDelays {
				Thread.sleep(forTimeInterval: delay)
				status = SecItemDelete(query as CFDictionary)
				if !isTransientKeychainError(status) {
					break
				}
			}
		}

		guard status == errSecSuccess || status == errSecItemNotFound || status == errSecMissingEntitlement else {
			logger.error("CredentialsManager: removeSynchronizableCredentials failed — \(CredentialsError.keychainStatusMessage(status), privacy: .public)")
			let error = CredentialsError.keychainRemoveFailure(status: status)
			postAppDidEncounterError(operation: "Removing iCloud Keychain credentials", error: error)
			throw error
		}
	}

	static func storeLocalCredentials(_ credentials: Credentials, server: String) throws {
		var query: [String: Any] = [kSecClass as String: kSecClassInternetPassword,
									kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
									kSecAttrAccount as String: credentials.username,
									kSecAttrServer as String: server]

		if credentials.type != .basic {
			query[kSecAttrSecurityDomain as String] = credentials.type.rawValue
		}

		if let securityGroup = keychainGroup {
			query[kSecAttrAccessGroup as String] = securityGroup
		}

		let secretData = Data(credentials.secret.utf8)
		query[kSecValueData as String] = secretData

		var status = SecItemAdd(query as CFDictionary, nil)

		if isTransientKeychainError(status) {
			for delay in retryDelays {
				Thread.sleep(forTimeInterval: delay)
				status = SecItemAdd(query as CFDictionary, nil)
				if !isTransientKeychainError(status) {
					break
				}
			}
		}

		switch status {
		case errSecSuccess:
			return
		case errSecDuplicateItem:
			break
		default:
			logger.error("CredentialsManager: storeCredentials failed — \(CredentialsError.keychainStatusMessage(status), privacy: .public)")
			let error = CredentialsError.keychainStoreFailure(status: status)
			postAppDidEncounterError(operation: "Storing credentials", error: error)
			throw error
		}

		// Remove kSecValueData so the delete matches by identity
		// (server, username, type) regardless of the stored secret.
		// Without this, the delete fails when the token has changed
		// (as during an OAuth refresh), and the re-add fails
		// with errSecDuplicateItem.
		var deleteQuery = query
		deleteQuery.removeValue(forKey: kSecAttrAccessible as String)
		deleteQuery.removeValue(forKey: kSecValueData as String)
		SecItemDelete(deleteQuery as CFDictionary)

		let addStatus = SecItemAdd(query as CFDictionary, nil)
		if addStatus != errSecSuccess {
			logger.error("CredentialsManager: storeCredentials (after delete) failed — \(CredentialsError.keychainStatusMessage(addStatus), privacy: .public)")
			let error = CredentialsError.keychainStoreFailure(status: addStatus)
			postAppDidEncounterError(operation: "Storing credentials after delete", error: error)
			throw error
		}
	}

	static func retrieveLocalCredentials(type: CredentialsType, server: String, username: String) throws -> Credentials? {
		var query: [String: Any] = [kSecClass as String: kSecClassInternetPassword,
									kSecAttrAccount as String: username,
									kSecAttrServer as String: server,
									kSecMatchLimit as String: kSecMatchLimitOne,
									kSecReturnAttributes as String: true,
									kSecReturnData as String: true]

		if type != .basic {
			query[kSecAttrSecurityDomain as String] = type.rawValue
		}

		if let securityGroup = keychainGroup {
			query[kSecAttrAccessGroup as String] = securityGroup
		}

		var item: CFTypeRef?
		var status = SecItemCopyMatching(query as CFDictionary, &item)

		if isTransientKeychainError(status) {
			for delay in retryDelays {
				Thread.sleep(forTimeInterval: delay)
				item = nil
				status = SecItemCopyMatching(query as CFDictionary, &item)
				if !isTransientKeychainError(status) {
					break
				}
			}
		}

		guard status != errSecItemNotFound else {
			return nil
		}

		guard status == errSecSuccess else {
			logger.error("CredentialsManager: retrieveCredentials failed — \(CredentialsError.keychainStatusMessage(status), privacy: .public) for type \(type.rawValue, privacy: .public)")
			let error = CredentialsError.keychainRetrieveFailure(status: status)
			postAppDidEncounterError(operation: "Retrieving credentials", error: error)
			throw error
		}

		guard let existingItem = item as? [String: Any],
			let secretData = existingItem[kSecValueData as String] as? Data,
			let secret = String(data: secretData, encoding: String.Encoding.utf8) else {
				return nil
		}

		return Credentials(type: type, username: username, secret: secret)
	}

	static func removeLocalCredentials(type: CredentialsType, server: String, username: String) throws {
		var query: [String: Any] = [kSecClass as String: kSecClassInternetPassword,
									kSecAttrAccount as String: username,
									kSecAttrServer as String: server]

		if type != .basic {
			query[kSecAttrSecurityDomain as String] = type.rawValue
		}

		if let securityGroup = keychainGroup {
			query[kSecAttrAccessGroup as String] = securityGroup
		}

		var status = SecItemDelete(query as CFDictionary)

		if isTransientKeychainError(status) {
			for delay in retryDelays {
				Thread.sleep(forTimeInterval: delay)
				status = SecItemDelete(query as CFDictionary)
				if !isTransientKeychainError(status) {
					break
				}
			}
		}

		guard status == errSecSuccess || status == errSecItemNotFound else {
			logger.error("CredentialsManager: removeCredentials failed — \(CredentialsError.keychainStatusMessage(status), privacy: .public)")
			let error = CredentialsError.keychainRemoveFailure(status: status)
			postAppDidEncounterError(operation: "Removing credentials", error: error)
			throw error
		}
	}

	static func postAppDidEncounterError(operation: String, error: CredentialsError) {
		let errorLogUserInfo = ErrorLogUserInfoKey.userInfo(sourceName: "CredentialsManager", sourceID: Self.CredentialsManagerErrorSourceID, operation: operation, errorMessage: error.localizedDescription)
		NotificationCenter.default.postOnMainThread(name: .appDidEncounterError, object: self, userInfo: errorLogUserInfo)
	}
}
