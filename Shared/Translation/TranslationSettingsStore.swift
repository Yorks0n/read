//
//  TranslationSettingsStore.swift
//  Rillink
//
//  Manages translation service configuration, iCloud KVS cross-device sync,
//  and iCloud Keychain storage for OpenAI-compatible API keys.
//

import Foundation
import os
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
import RSCore
import Secrets

@MainActor final class TranslationSettingsStore {

	static let shared = TranslationSettingsStore()

	private static let logger = Logger(subsystem: Logger.nnwSubsystem, category: "TranslationSettingsStore")
	private static let configDefaultsKey = "rillink.translationConfig"
	private static let configUpdatedAtKey = "rillink.translationConfigUpdatedAt"
	private static let keychainServer = "rillink.translation.openai"
	private static let keychainUsername = "apiKey"

	private var hasStarted = false

	private init() {}

	func start() {
		guard !hasStarted else {
			return
		}
		hasStarted = true

		NotificationCenter.default.addObserver(
			self,
			selector: #selector(ubiquitousStoreDidChange(_:)),
			name: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
			object: NSUbiquitousKeyValueStore.default
		)

		#if canImport(UIKit)
		NotificationCenter.default.addObserver(
			self,
			selector: #selector(applicationDidBecomeActive(_:)),
			name: UIApplication.willEnterForegroundNotification,
			object: nil
		)
		#elseif canImport(AppKit)
		NotificationCenter.default.addObserver(
			self,
			selector: #selector(applicationDidBecomeActive(_:)),
			name: NSApplication.didBecomeActiveNotification,
			object: nil
		)
		#endif

		syncConfigurationWithiCloud()
	}

	// MARK: - Configuration Access

	var config: TranslationSettingsConfig {
		get {
			if let data = UserDefaults.standard.data(forKey: Self.configDefaultsKey),
			   let decoded = try? JSONDecoder().decode(TranslationSettingsConfig.self, from: data) {
				return decoded
			}
			if let kvsData = NSUbiquitousKeyValueStore.default.data(forKey: Self.configDefaultsKey),
			   let decoded = try? JSONDecoder().decode(TranslationSettingsConfig.self, from: kvsData) {
				UserDefaults.standard.set(kvsData, forKey: Self.configDefaultsKey)
				let kvsUpdatedAt = NSUbiquitousKeyValueStore.default.double(forKey: Self.configUpdatedAtKey)
				if kvsUpdatedAt > 0 {
					UserDefaults.standard.set(kvsUpdatedAt, forKey: Self.configUpdatedAtKey)
				}
				return decoded
			}
			return TranslationSettingsConfig()
		}
		set {
			guard let data = try? JSONEncoder().encode(newValue) else {
				return
			}
			let updatedAt = Date().timeIntervalSince1970
			UserDefaults.standard.set(data, forKey: Self.configDefaultsKey)
			UserDefaults.standard.set(updatedAt, forKey: Self.configUpdatedAtKey)
			NSUbiquitousKeyValueStore.default.set(data, forKey: Self.configDefaultsKey)
			NSUbiquitousKeyValueStore.default.set(updatedAt, forKey: Self.configUpdatedAtKey)
			NSUbiquitousKeyValueStore.default.synchronize()
			NotificationCenter.default.post(name: .translationSettingsDidChange, object: self)
		}
	}

	// MARK: - API Key (iCloud Keychain)

	func retrieveAPIKey() -> String? {
		do {
			if let creds = try CredentialsManager.retrieveCredentials(
				type: .translationAPIKey,
				server: Self.keychainServer,
				username: Self.keychainUsername,
				synchronizable: true
			) {
				let trimmed = creds.secret.trimmingCharacters(in: .whitespacesAndNewlines)
				return trimmed.isEmpty ? nil : trimmed
			}
		} catch {
			Self.logger.error("TranslationSettingsStore: failed to retrieve API key from Keychain: \(error.localizedDescription, privacy: .public)")
		}
		return nil
	}

	func saveAPIKey(_ rawKey: String) throws {
		let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
		if trimmed.isEmpty {
			try removeAPIKey()
			return
		}
		let creds = Credentials(type: .translationAPIKey, username: Self.keychainUsername, secret: trimmed)
		try CredentialsManager.storeCredentials(creds, server: Self.keychainServer, synchronizable: true)
		NotificationCenter.default.post(name: .translationSettingsDidChange, object: self)
	}

	func removeAPIKey() throws {
		try CredentialsManager.removeCredentials(
			type: .translationAPIKey,
			server: Self.keychainServer,
			username: Self.keychainUsername,
			synchronizable: true
		)
		NotificationCenter.default.post(name: .translationSettingsDidChange, object: self)
	}

	var hasConfiguredAPIKey: Bool {
		retrieveAPIKey() != nil
	}

	/// Returns true once the user has configured a usable translation service (locally or synced via iCloud).
	var isServiceConfigured: Bool {
		let hasPersisted = UserDefaults.standard.data(forKey: Self.configDefaultsKey) != nil
			|| NSUbiquitousKeyValueStore.default.data(forKey: Self.configDefaultsKey) != nil
		let current = config
		guard hasPersisted || current.hasConfiguredService else {
			return false
		}
		switch current.providerKind {
		case .appleNative:
			return true
		case .openAICompatible:
			guard current.openAI.chatCompletionsURL != nil,
				  !current.openAI.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
				return false
			}
			if current.openAI.preset.requiresAPIKey {
				return hasConfiguredAPIKey
			}
			return true
		}
	}

	func markServiceConfiguredIfReady() {
		var current = config
		let ready: Bool
		switch current.providerKind {
		case .appleNative:
			ready = true
		case .openAICompatible:
			let validEndpoint = current.openAI.chatCompletionsURL != nil
				&& !current.openAI.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
			ready = validEndpoint && (!current.openAI.preset.requiresAPIKey || hasConfiguredAPIKey)
		}
		guard ready, !current.hasConfiguredService else {
			return
		}
		current.hasConfiguredService = true
		config = current
	}

	// MARK: - iCloud KVS Sync

	func syncConfigurationWithiCloud() {
		NSUbiquitousKeyValueStore.default.synchronize()
		reconcileUbiquitousStore()
	}

	private func reconcileUbiquitousStore() {
		let defaults = UserDefaults.standard
		let kvs = NSUbiquitousKeyValueStore.default

		let localData = defaults.data(forKey: Self.configDefaultsKey)
		let localUpdatedAt = defaults.double(forKey: Self.configUpdatedAtKey)
		let kvsData = kvs.data(forKey: Self.configDefaultsKey)
		let kvsUpdatedAt = kvs.double(forKey: Self.configUpdatedAtKey)

		if let kvsData, (localData == nil || kvsUpdatedAt > localUpdatedAt) {
			if (try? JSONDecoder().decode(TranslationSettingsConfig.self, from: kvsData)) != nil {
				defaults.set(kvsData, forKey: Self.configDefaultsKey)
				defaults.set(kvsUpdatedAt, forKey: Self.configUpdatedAtKey)
				Self.logger.info("TranslationSettingsStore: pulled translation config from iCloud KVS")
				NotificationCenter.default.post(name: .translationSettingsDidChange, object: self)
			}
		} else if let localData, (kvsData == nil || localUpdatedAt > kvsUpdatedAt) {
			kvs.set(localData, forKey: Self.configDefaultsKey)
			kvs.set(localUpdatedAt > 0 ? localUpdatedAt : Date().timeIntervalSince1970, forKey: Self.configUpdatedAtKey)
			kvs.synchronize()
			Self.logger.info("TranslationSettingsStore: pushed local translation config to iCloud KVS")
		}
	}

	@objc private nonisolated func ubiquitousStoreDidChange(_ notification: Notification) {
		Task { @MainActor in
			self.reconcileUbiquitousStore()
		}
	}

	@objc private func applicationDidBecomeActive(_ notification: Notification) {
		syncConfigurationWithiCloud()
	}
}
