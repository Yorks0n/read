//
//  TranslationSettingsView.swift
//  Rillink
//
//  Cross-platform (macOS + iOS) SwiftUI Settings screen for Reader Page Translation:
//  - Target language, default mode (used by macOS single-click), bilingual visual style
//  - Apple Native Translation (on-device availability) & OpenAI-compatible API
//  - Presets, Keychain API key, Fetch Models, Test Connection, Advanced options
//  - Cache statistics, Clear Cache (preserving Archived offline translations), and iCloud Sync
//

import SwiftUI
import Translation

struct TranslationSettingsView: View {

	@State private var config: TranslationSettingsConfig
	@State private var apiKey: String
	@State private var hasStoredAPIKey: Bool

	@State private var appleStatus: LanguageAvailability.Status?
	@State private var isCheckingAppleStatus = false

	@State private var isTestingConnection = false
	@State private var testStatusMessage: String?
	@State private var testErrorMessage: String?

	@State private var isFetchingModels = false
	@State private var fetchedModels = [String]()
	@State private var showAdvanced = false

	@State private var cacheStats: TranslationCacheStats = .zero
	@State private var isClearingCache = false
	@State private var cacheFeedbackMessage: String?

	init() {
		let store = TranslationSettingsStore.shared
		let current = store.config
		let storedKey = store.retrieveAPIKey() ?? ""
		_config = State(initialValue: current)
		_apiKey = State(initialValue: storedKey)
		_hasStoredAPIKey = State(initialValue: !storedKey.isEmpty)
	}

	var body: some View {
		Form {
			generalSection
			providerSection
			if config.providerKind == .appleNative {
				appleNativeDetailsSection
			} else {
				openAICompatibleDetailsSection
			}
			cacheAndSyncSection
		}
		#if os(macOS)
		.formStyle(.grouped)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		#else
		.navigationTitle(NSLocalizedString("Translation", comment: "Translation settings title"))
		.navigationBarTitleDisplayMode(.inline)
		#endif
		.task {
			TranslationSettingsStore.shared.syncConfigurationWithiCloud()
			reloadFromStore()
			await refreshAppleAvailability()
			await refreshCacheStats()
		}
		.onReceive(NotificationCenter.default.publisher(for: .translationSettingsDidChange)) { _ in
			let latest = TranslationSettingsStore.shared.config
			if latest != config {
				config = latest
			}
		}
		.onReceive(NotificationCenter.default.publisher(for: .translationCacheDidChange)) { _ in
			Task {
				await refreshCacheStats()
			}
		}
		.onDisappear {
			TranslationSettingsStore.shared.markServiceConfiguredIfReady()
		}
	}

	// MARK: - 1. General Section

	private var generalSection: some View {
		Section {
			#if os(macOS)
			RillinkSettingsDropdown(
				label: NSLocalizedString("Target Language", comment: "Target language picker"),
				selection: $config.targetLanguage,
				options: TranslationTargetLanguage.allCases.map { .init(value: $0, title: $0.displayName) }
			)
			.onChange(of: config.targetLanguage) { _, _ in
				persistConfig()
				Task { await refreshAppleAvailability() }
			}

			RillinkSettingsDropdown(
				label: NSLocalizedString("Default Translation Mode", comment: "Default translation mode picker"),
				selection: $config.defaultMode,
				options: DefaultTranslationMode.allCases.map { .init(value: $0, title: $0.displayName) }
			)
			.onChange(of: config.defaultMode) { _, _ in
				persistConfig()
			}

			RillinkSettingsDropdown(
				label: NSLocalizedString("Bilingual Style", comment: "Bilingual style picker"),
				selection: $config.bilingualStyle,
				options: BilingualDisplayStyle.allCases.map { .init(value: $0, title: $0.displayName) }
			)
			.onChange(of: config.bilingualStyle) { _, _ in
				persistConfig()
			}
			#else
			Picker(NSLocalizedString("Target Language", comment: "Target language picker"), selection: $config.targetLanguage) {
				ForEach(TranslationTargetLanguage.allCases) { lang in
					Text(lang.displayName).tag(lang)
				}
			}
			.onChange(of: config.targetLanguage) { _, _ in
				persistConfig()
				Task { await refreshAppleAvailability() }
			}

			Picker(NSLocalizedString("Default Translation Mode", comment: "Default translation mode picker"), selection: $config.defaultMode) {
				ForEach(DefaultTranslationMode.allCases) { mode in
					Text(mode.displayName).tag(mode)
				}
			}
			.onChange(of: config.defaultMode) { _, _ in
				persistConfig()
			}

			Picker(NSLocalizedString("Bilingual Style", comment: "Bilingual style picker"), selection: $config.bilingualStyle) {
				ForEach(BilingualDisplayStyle.allCases) { style in
					Text(style.displayName).tag(style)
				}
			}
			.onChange(of: config.bilingualStyle) { _, _ in
				persistConfig()
			}
			#endif

			Toggle(
				NSLocalizedString("Skip Articles Already in Target Language", comment: "Skip same language toggle"),
				isOn: $config.skipSameLanguage
			)
			.onChange(of: config.skipSameLanguage) { _, _ in
				persistConfig()
			}
		} header: {
			Text(NSLocalizedString("General", comment: "Translation general section"))
		} footer: {
			Text(NSLocalizedString("Articles always open in Original mode by default. Tap or click Translate for your Default Mode, or long-press (right-click on macOS) for all modes.", comment: "Translation general footer"))
		}
	}

	// MARK: - 2. Provider Selector

	private var providerSection: some View {
		Section {
			#if os(macOS)
			RillinkSettingsDropdown(
				label: NSLocalizedString("Translation Service", comment: "Translation service picker"),
				selection: $config.providerKind,
				options: TranslationProviderKind.allCases.map { .init(value: $0, title: $0.displayName) }
			)
			.onChange(of: config.providerKind) { _, _ in
				testStatusMessage = nil
				testErrorMessage = nil
				persistConfig()
			}
			#else
			Picker(NSLocalizedString("Translation Service", comment: "Translation service picker"), selection: $config.providerKind) {
				ForEach(TranslationProviderKind.allCases) { kind in
					Text(kind.displayName).tag(kind)
				}
			}
			.onChange(of: config.providerKind) { _, _ in
				testStatusMessage = nil
				testErrorMessage = nil
				persistConfig()
			}
			#endif
		} header: {
			Text(NSLocalizedString("Service", comment: "Translation service section"))
		}
	}

	// MARK: - 2a. Apple Native Translation

	private var appleNativeDetailsSection: some View {
		Section {
			HStack {
				Text(NSLocalizedString("On-Device Status", comment: "Apple translation on-device status"))
				Spacer()
				if isCheckingAppleStatus {
					ProgressView()
						.controlSize(.small)
				} else {
					Text(appleStatusLabel)
						.foregroundStyle(appleStatusColor)
				}
			}
		} header: {
			Text(NSLocalizedString("Apple Translation (On-Device)", comment: "Apple translation details section"))
		} footer: {
			Text(NSLocalizedString("Runs completely on-device, works offline, and requires no API key. If a language pack is not yet downloaded, macOS / iOS will prompt to download it the first time you translate.", comment: "Apple translation details footer"))
		}
	}

	private var appleStatusLabel: String {
		#if targetEnvironment(simulator)
		return NSLocalizedString("Simulator Unsupported", comment: "Apple translation simulator status")
		#else
		switch appleStatus {
		case .installed:
			return NSLocalizedString("Installed (Offline Ready)", comment: "Language pack installed")
		case .supported:
			return NSLocalizedString("Available to Download", comment: "Language pack downloadable")
		case .unsupported:
			return NSLocalizedString("Unsupported", comment: "Language pack unsupported")
		case nil:
			return NSLocalizedString("Checking…", comment: "Checking availability")
		@unknown default:
			return NSLocalizedString("Available", comment: "Language pack available")
		}
		#endif
	}

	private var appleStatusColor: Color {
		switch appleStatus {
		case .installed:
			return .green
		case .supported:
			return .secondary
		case .unsupported:
			return .orange
		case nil:
			return .secondary
		@unknown default:
			return .secondary
		}
	}

	// MARK: - 2b. OpenAI-Compatible API

	private var openAICompatibleDetailsSection: some View {
		Section {
			#if os(macOS)
			RillinkSettingsDropdown(
				label: NSLocalizedString("Provider Preset", comment: "OpenAI preset picker"),
				selection: $config.openAI.preset,
				options: OpenAICompatiblePreset.allCases.map { .init(value: $0, title: $0.displayName) }
			)
			.onChange(of: config.openAI.preset) { _, newPreset in
				applyPreset(newPreset)
			}
			#else
			Picker(NSLocalizedString("Provider Preset", comment: "OpenAI preset picker"), selection: $config.openAI.preset) {
				ForEach(OpenAICompatiblePreset.allCases) { preset in
					Text(preset.displayName).tag(preset)
				}
			}
			.onChange(of: config.openAI.preset) { _, newPreset in
				applyPreset(newPreset)
			}
			#endif

			LabeledContent(NSLocalizedString("Base URL", comment: "API Base URL")) {
				TextField("", text: $config.openAI.baseURL, prompt: Text(verbatim: "https://api.openai.com/v1"))
					.labelsHidden()
					.multilineTextAlignment(.trailing)
					.autocorrectionDisabled()
					#if os(iOS)
					.textInputAutocapitalization(.never)
					.keyboardType(.URL)
					#endif
					.onSubmit { persistConfig() }
					.onChange(of: config.openAI.baseURL) { _, _ in persistConfig() }
			}

			LabeledContent(NSLocalizedString("API Key", comment: "API Key field")) {
				SecureField(
					"",
					text: $apiKey,
					prompt: Text(
						config.openAI.preset.requiresAPIKey
							? NSLocalizedString("sk-… (iCloud Keychain)", comment: "API key placeholder")
							: NSLocalizedString("Optional", comment: "Optional API key placeholder")
					)
				)
				.labelsHidden()
				.multilineTextAlignment(.trailing)
				.autocorrectionDisabled()
				#if os(iOS)
				.textInputAutocapitalization(.never)
				#endif
				.onChange(of: apiKey) { _, newValue in
					saveAPIKeySilently(newValue)
				}
			}

			LabeledContent(NSLocalizedString("Model", comment: "Model field")) {
				HStack(spacing: 8) {
					TextField("", text: $config.openAI.model, prompt: Text(verbatim: "gpt-4o-mini"))
						.labelsHidden()
						.multilineTextAlignment(.trailing)
						.autocorrectionDisabled()
						#if os(iOS)
						.textInputAutocapitalization(.never)
						#endif
						.onChange(of: config.openAI.model) { _, _ in persistConfig() }

					if !fetchedModels.isEmpty {
						Menu {
							ForEach(fetchedModels, id: \.self) { modelID in
								Button(modelID) {
									config.openAI.model = modelID
									persistConfig()
								}
							}
						} label: {
							Image(systemName: "chevron.up.chevron.down")
								.font(.system(size: 10, weight: .semibold))
								.foregroundStyle(.secondary)
								.frame(width: 22, height: 22)
								.contentShape(Rectangle())
						}
						.menuStyle(.borderlessButton)
						.menuIndicator(.hidden)
						.fixedSize()
					}
				}
			}

			HStack(spacing: 12) {
				Button {
					runConnectionTest()
				} label: {
					HStack(spacing: 6) {
						Text(NSLocalizedString("Test Connection", comment: "Test translation API button"))
						if isTestingConnection {
							ProgressView()
								.controlSize(.small)
						}
					}
				}
				.disabled(isTestingConnection || isFetchingModels)

				Spacer()

				Button {
					fetchModelsList()
				} label: {
					HStack(spacing: 6) {
						Text(NSLocalizedString("Fetch Models", comment: "Fetch models button"))
						if isFetchingModels {
							ProgressView()
								.controlSize(.small)
						}
					}
				}
				.disabled(isFetchingModels || isTestingConnection)
			}

			if let testStatusMessage {
				Text(testStatusMessage)
					.font(.footnote)
					.foregroundStyle(.green)
			}

			if let testErrorMessage {
				Text(testErrorMessage)
					.font(.footnote)
					.foregroundStyle(.red)
			}

			DisclosureGroup(NSLocalizedString("Advanced Options", comment: "Advanced translation options"), isExpanded: $showAdvanced) {
				#if os(macOS)
				RillinkSettingsDropdown(
					label: NSLocalizedString("Model Thinking", comment: "Thinking mode picker"),
					selection: $config.openAI.thinkingMode,
					options: TranslationThinkingMode.allCases.map { .init(value: $0, title: $0.displayName) }
				)
				.onChange(of: config.openAI.thinkingMode) { _, _ in persistConfig() }
				#else
				Picker(NSLocalizedString("Model Thinking", comment: "Thinking mode picker"), selection: $config.openAI.thinkingMode) {
					ForEach(TranslationThinkingMode.allCases) { mode in
						Text(mode.displayName).tag(mode)
					}
				}
				.onChange(of: config.openAI.thinkingMode) { _, _ in persistConfig() }
				#endif

				Toggle(
					NSLocalizedString("Translate Only Visible Paragraphs (Save Tokens)", comment: "Lazy viewport translation toggle"),
					isOn: $config.openAI.lazyViewportOnly
				)
				.onChange(of: config.openAI.lazyViewportOnly) { _, _ in persistConfig() }

				Stepper(value: $config.openAI.maxConcurrency, in: 1...5) {
					LabeledContent(
						NSLocalizedString("Concurrent Requests", comment: "Max concurrent requests"),
						value: "\(config.openAI.maxConcurrency)"
					)
				}
				.onChange(of: config.openAI.maxConcurrency) { _, _ in persistConfig() }

				Stepper(value: $config.openAI.temperature, in: 0.0...1.0, step: 0.1) {
					LabeledContent(
						NSLocalizedString("Temperature", comment: "LLM temperature"),
						value: String(format: "%.1f", config.openAI.temperature)
					)
				}
				.onChange(of: config.openAI.temperature) { _, _ in persistConfig() }

				Stepper(value: $config.openAI.requestTimeoutSeconds, in: 15...120, step: 15) {
					LabeledContent(
						NSLocalizedString("Request Timeout", comment: "API request timeout"),
						value: "\(config.openAI.requestTimeoutSeconds)s"
					)
				}
				.onChange(of: config.openAI.requestTimeoutSeconds) { _, _ in persistConfig() }

				VStack(alignment: .leading, spacing: 6) {
					HStack {
						Text(NSLocalizedString("Custom System Prompt", comment: "Custom system prompt label"))
							.font(.subheadline)
						Spacer()
						if !config.openAI.customSystemPrompt.isEmpty {
							Button(NSLocalizedString("Reset Default", comment: "Reset prompt button")) {
								config.openAI.customSystemPrompt = ""
								persistConfig()
							}
							.font(.caption)
						}
					}

					TextEditor(text: $config.openAI.customSystemPrompt)
						.font(.system(size: 12, design: .monospaced))
						.frame(minHeight: 88)
						.overlay(
							RoundedRectangle(cornerRadius: 6)
								.stroke(Color.secondary.opacity(0.25), lineWidth: 1)
						)
						.onChange(of: config.openAI.customSystemPrompt) { _, _ in persistConfig() }

					Text(NSLocalizedString("Leave empty to use the built-in prompt. Use {{target_language}} as a placeholder.", comment: "Custom prompt hint"))
						.font(.caption)
						.foregroundStyle(.secondary)
				}
				.padding(.vertical, 4)
			}
		} header: {
			Text(NSLocalizedString("OpenAI-Compatible API", comment: "OpenAI compatible section"))
		} footer: {
			Text(NSLocalizedString("API keys are stored securely in iCloud Keychain and synced between your Mac and iOS devices. Preserves inline links, emphasis, and code snippets.", comment: "OpenAI footer"))
		}
	}

	// MARK: - 3. Cache & iCloud Sync Section

	private var cacheAndSyncSection: some View {
		Section {
			Toggle(
				NSLocalizedString("Cache Translations Locally", comment: "Enable local cache toggle"),
				isOn: $config.enableLocalCache
			)
			.onChange(of: config.enableLocalCache) { _, _ in persistConfig() }

			Toggle(
				NSLocalizedString("Sync Translations via iCloud", comment: "Enable cloud sync toggle"),
				isOn: $config.enableCloudSync
			)
			.onChange(of: config.enableCloudSync) { _, _ in persistConfig() }

			if config.enableCloudSync {
				Toggle(
					NSLocalizedString("Also Sync Apple Translation Results", comment: "Sync apple native toggle"),
					isOn: $config.syncAppleNativeToCloud
				)
				.onChange(of: config.syncAppleNativeToCloud) { _, _ in persistConfig() }
			}

			HStack {
				Text(NSLocalizedString("Local Translation Cache", comment: "Translation cache usage row"))
				Spacer()
				Text(formattedCacheStats)
					.foregroundStyle(.secondary)
					.monospacedDigit()
			}

			Button(role: .destructive) {
				clearCache()
			} label: {
				HStack {
					Label(NSLocalizedString("Clear Translation Cache", comment: "Clear translation cache button"), systemImage: "trash")
					if isClearingCache {
						Spacer()
						ProgressView()
							.controlSize(.small)
					}
				}
			}
			.disabled(isClearingCache || cacheStats.entryCount == 0)

			if let cacheFeedbackMessage {
				Text(cacheFeedbackMessage)
					.font(.footnote)
					.foregroundStyle(.secondary)
			}
		} header: {
			Text(NSLocalizedString("Cache, Offline & Sync", comment: "Cache and sync section"))
		} footer: {
			Text(NSLocalizedString("Archived articles automatically keep a permanent offline copy of their translations even if you clear the local cache. iCloud Sync shares OpenAI-compatible and Archived translations across devices to avoid duplicate API requests.", comment: "Cache and sync footer"))
		}
	}

	private var formattedCacheStats: String {
		let size = ByteCountFormatter.string(fromByteCount: max(cacheStats.totalBytes, 0), countStyle: .file)
		return String(
			format: NSLocalizedString("%d articles · %@", comment: "Cache stats format"),
			cacheStats.entryCount,
			size
		)
	}

	// MARK: - Actions

	private func reloadFromStore() {
		let store = TranslationSettingsStore.shared
		config = store.config
		if let stored = store.retrieveAPIKey(), !stored.isEmpty {
			apiKey = stored
			hasStoredAPIKey = true
		}
	}

	private func persistConfig() {
		var updated = config
		updated.hasConfiguredService = true
		config = updated
		TranslationSettingsStore.shared.config = updated
	}

	private func saveAPIKeySilently(_ value: String) {
		do {
			try TranslationSettingsStore.shared.saveAPIKey(value)
			hasStoredAPIKey = !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
		} catch {
			testErrorMessage = error.localizedDescription
		}
	}

	private func applyPreset(_ preset: OpenAICompatiblePreset) {
		if preset != .custom {
			config.openAI.baseURL = preset.defaultBaseURL
			config.openAI.model = preset.defaultModel
		}
		fetchedModels = []
		testStatusMessage = nil
		testErrorMessage = nil
		persistConfig()
	}

	private func refreshAppleAvailability() async {
		isCheckingAppleStatus = true
		appleStatus = await AppleTranslationProvider.targetLanguageAvailability(for: config.targetLanguage)
		isCheckingAppleStatus = false
	}

	private func refreshCacheStats() async {
		cacheStats = await TranslationCacheStore.shared.calculateDiskStats()
	}

	private func runConnectionTest() {
		testStatusMessage = nil
		testErrorMessage = nil
		isTestingConnection = true
		let cfg = config.openAI
		let key = apiKey
		Task {
			defer { isTestingConnection = false }
			do {
				let result = try await OpenAICompatibleTranslationProvider.testConnection(config: cfg, apiKey: key)
				testStatusMessage = String(
					format: NSLocalizedString("Connected (%d ms) — “%@”", comment: "Translation test success"),
					result.latencyMilliseconds,
					result.sampleTranslation
				)
			} catch {
				testErrorMessage = error.localizedDescription
			}
		}
	}

	private func fetchModelsList() {
		testErrorMessage = nil
		isFetchingModels = true
		let cfg = config.openAI
		let key = apiKey
		Task {
			defer { isFetchingModels = false }
			do {
				let models = try await OpenAICompatibleTranslationProvider.fetchAvailableModels(config: cfg, apiKey: key)
				fetchedModels = models
				if models.isEmpty {
					testErrorMessage = NSLocalizedString("No models returned by this endpoint.", comment: "Empty models list")
				} else {
					testStatusMessage = String(
						format: NSLocalizedString("Loaded %d models. Choose one from the model dropdown.", comment: "Models fetched count"),
						models.count
					)
				}
			} catch {
				testErrorMessage = error.localizedDescription
			}
		}
	}

	private func clearCache() {
		isClearingCache = true
		cacheFeedbackMessage = nil
		Task {
			defer { isClearingCache = false }
			let removed = await TranslationCacheStore.shared.clearPurgeableCache()
			await refreshCacheStats()
			cacheFeedbackMessage = String(
				format: NSLocalizedString("Cleared %d cached article translations.", comment: "Cleared translation cache"),
				removed
			)
		}
	}
}
