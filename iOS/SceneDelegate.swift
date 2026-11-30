//
//  SceneDelegate.swift
//  Rillink-iOS
//
//  Scene lifecycle wiring the chromeless Rillink iOS UI coordinator, theme palette,
//  deep links, quick actions, and notifications.
//

import UIKit
import UserNotifications
import Account

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {

	var window: UIWindow?
	var coordinator: RillinkAppCoordinator!

	func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
		guard let windowScene = scene as? UIWindowScene else {
			return
		}

		let mainWindow = window ?? UIWindow(windowScene: windowScene)
		self.window = mainWindow
		mainWindow.tintColor = DesignTokens.Colors.accentAction
		mainWindow.backgroundColor = DesignTokens.Colors.surfaceCanvas

		coordinator = RillinkAppCoordinator()
		mainWindow.rootViewController = coordinator.rootViewController
		mainWindow.makeKeyAndVisible()

		let hasPendingExternalAction = connectionOptions.notificationResponse != nil ||
			connectionOptions.urlContexts.first?.url != nil ||
			connectionOptions.shortcutItem != nil ||
			!connectionOptions.userActivities.isEmpty

		coordinator.restoreInitialRouteIfNeeded(skipRestore: hasPendingExternalAction)

		updateUserInterfaceStyle()

		NotificationCenter.default.addObserver(self, selector: #selector(handleUserInterfaceColorPaletteDidUpdate(_:)), name: .userInterfaceColorPaletteDidUpdate, object: nil)
		NotificationCenter.default.addObserver(self, selector: #selector(handleAccentColorDidChange(_:)), name: .accentColorDidChange, object: nil)

		if connectionOptions.urlContexts.first?.url != nil {
			self.scene(scene, openURLContexts: connectionOptions.urlContexts)
			return
		}

		if let shortcutItem = connectionOptions.shortcutItem {
			handleShortcutItem(shortcutItem)
			return
		}

		if let notificationResponse = connectionOptions.notificationResponse {
			coordinator.handle(notificationResponse)
			return
		}

		if let userActivity = connectionOptions.userActivities.first {
			coordinator.handle(userActivity)
		}
	}

	func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
		appDelegate.resumeIfNecessary()
		handleShortcutItem(shortcutItem)
		completionHandler(true)
	}

	func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
		appDelegate.resumeIfNecessary()
		coordinator.handle(userActivity)
	}

	func sceneDidEnterBackground(_ scene: UIScene) {
		coordinator.didEnterBackground()
		appDelegate.prepareAccountsForBackground()
	}

	func sceneWillEnterForeground(_ scene: UIScene) {
		appDelegate.resumeIfNecessary()
		appDelegate.prepareAccountsForForeground()
	}

	func sceneDidBecomeActive(_ scene: UIScene) {
		appDelegate.resumeIfNecessary()
		ArticleStatusSyncTimer.shared.fireOldTimer()
		ArticleStatusSyncTimer.shared.syncOnForegroundIfNeeded()
	}

	func sceneWillResignActive(_ scene: UIScene) {
		ArticleStatusSyncTimer.shared.flushPendingStatusesNow()
	}

	// MARK: - API

	func handle(_ response: UNNotificationResponse) {
		appDelegate.resumeIfNecessary()
		coordinator.handle(response)
	}

	func suspend() {
		coordinator.suspend()
	}

	func cleanUp(conditional: Bool) {
		coordinator.cleanUp(conditional: conditional)
	}

	// MARK: - URL Handling

	func scene(_ scene: UIScene, openURLContexts urlContexts: Set<UIOpenURLContext>) {
		guard let context = urlContexts.first else {
			return
		}

		DispatchQueue.main.async {
			let filename = context.url.standardizedFileURL.path
			if filename.hasSuffix(ArticleTheme.nnwThemeSuffix) {
				self.coordinator.importTheme(filename: filename)
				return
			}

			if let urlComponents = URLComponents(url: context.url, resolvingAgainstBaseURL: false),
			   urlComponents.scheme?.lowercased() == "netnewswire",
			   urlComponents.host == "theme" {
				if let providedThemeURL = urlComponents.queryItems?.first(where: { $0.name == "url" })?.value,
				   let themeURL = URL(string: providedThemeURL) {
					ArticleThemeDownloader.shared.downloadTheme(from: themeURL)
				}
				return
			}

			let urlString = context.url.absoluteString

			if urlString.starts(with: "feed:") || urlString.starts(with: "feeds:") {
				let normalizedURLString = urlString.normalizedURL
				if normalizedURLString.mayBeURL {
					self.coordinator.showAddFeed(initialFeed: normalizedURLString, initialFeedName: nil)
				}
				return
			}

			if urlString.contains(WidgetDeepLink.unread.url.absoluteString) {
				let id = URLComponents(string: urlString)?.queryItems?.first(where: { $0.name == "id" })?.value
				if AccountManager.shared.isSuspended {
					AccountManager.shared.resumeAll()
				}
				self.coordinator.openSystemCollection(.unread, articleID: id)
				return
			}

			if urlString.contains(WidgetDeepLink.today.url.absoluteString) {
				let id = URLComponents(string: urlString)?.queryItems?.first(where: { $0.name == "id" })?.value
				if AccountManager.shared.isSuspended {
					AccountManager.shared.resumeAll()
				}
				self.coordinator.openSystemCollection(.unread, articleID: id)
				return
			}

			if urlString.contains(WidgetDeepLink.starred.url.absoluteString) {
				let id = URLComponents(string: urlString)?.queryItems?.first(where: { $0.name == "id" })?.value
				if AccountManager.shared.isSuspended {
					AccountManager.shared.resumeAll()
				}
				self.coordinator.openSystemCollection(.archive, articleID: id)
				return
			}
		}
	}
}

private extension SceneDelegate {

	func handleShortcutItem(_ shortcutItem: UIApplicationShortcutItem) {
		switch shortcutItem.type {
		case "com.ranchero.NetNewsWire.FirstUnread":
			coordinator.openFirstUnread()
		case "com.ranchero.NetNewsWire.ShowSearch":
			coordinator.showGlobalSearch()
		case "com.ranchero.NetNewsWire.ShowAdd":
			coordinator.showAddFeed()
		default:
			break
		}
	}

	@objc func handleUserInterfaceColorPaletteDidUpdate(_ notification: Notification) {
		Task { @MainActor in
			updateUserInterfaceStyle()
		}
	}

	@objc func handleAccentColorDidChange(_ notification: Notification) {
		Task { @MainActor in
			window?.tintColor = DesignTokens.Colors.accentAction
		}
	}

	@MainActor func updateUserInterfaceStyle() {
		switch AppDefaults.userInterfaceColorPalette {
		case .automatic:
			window?.overrideUserInterfaceStyle = .unspecified
		case .light:
			window?.overrideUserInterfaceStyle = .light
		case .dark:
			window?.overrideUserInterfaceStyle = .dark
		}
	}
}
