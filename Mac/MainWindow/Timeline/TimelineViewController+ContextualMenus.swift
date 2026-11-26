//
//  TimelineViewController+ContextualMenus.swift
//  NetNewsWire
//
//  Created by Brent Simmons on 2/9/18.
//  Copyright © 2018 Ranchero Software. All rights reserved.
//

import AppKit
import RSCore
import Articles
import Account

extension TimelineViewController {

	func contextualMenuForClickedRows() -> NSMenu? {

		let row = tableView.clickedRow
		guard row != -1, let article = article(atTableRow: row) else {
			return nil
		}

		if selectedArticles.contains(article) {
			// If the clickedRow is part of the selected rows, then do a contextual menu for all the selected rows.
			return menu(for: selectedArticles)
		}
		return menu(for: [article])
	}
}

// MARK: Contextual Menu Actions

extension TimelineViewController {

	@objc func markArticlesReadFromContextualMenu(_ sender: Any?) {
		guard let articles = articles(from: sender) else { return }
		markArticles(articles, read: true)
	}

	@objc func markArticlesUnreadFromContextualMenu(_ sender: Any?) {
		guard let articles = articles(from: sender) else { return }
		markArticles(articles, read: false)
	}

	@objc func markAboveArticlesReadFromContextualMenu(_ sender: Any?) {
		guard let articles = articles(from: sender) else { return }
		markAboveArticlesRead(articles)
	}

	@objc func markBelowArticlesReadFromContextualMenu(_ sender: Any?) {
		guard let articles = articles(from: sender) else { return }
		markBelowArticlesRead(articles)
	}

	@objc func markArticlesStarredFromContextualMenu(_ sender: Any?) {
		guard let articles = articles(from: sender) else { return }
		markArticles(articles, starred: true)
	}

	@objc func markArticlesUnstarredFromContextualMenu(_ sender: Any?) {
		guard let articles = articles(from: sender) else {
			return
		}
		markArticles(articles, starred: false)
	}

	@objc func moveArticlesToInboxFromContextualMenu(_ sender: Any?) {
		guard let articles = articles(from: sender) else {
			return
		}
		let urls = articles.compactMap { inboxSaveURL(for: $0) }
		guard !urls.isEmpty else {
			return
		}
		Task { @MainActor in
			for url in urls {
				do {
					try await ReadLaterManager.shared.saveLink(url: url)
				} catch {
					NSApplication.shared.presentError(error)
				}
			}
		}
	}

	@objc func markAllInFeedAsRead(_ sender: Any?) {
		guard let menuItem = sender as? NSMenuItem,
			  let feed = menuItem.representedObject as? Feed else {
			return
		}

		let unreadArticles = feed.fetchUnreadArticles()
		guard !unreadArticles.isEmpty else {
			return
		}
		guard let undoManager, let markReadCommand = MarkStatusCommand(
			initialArticles: Array(unreadArticles),
			markingRead: true,
			undoManager: undoManager
		) else {
			return
		}

		runCommand(markReadCommand)
	}

	@objc func openInBrowserFromContextualMenu(_ sender: Any?) {

		guard let menuItem = sender as? NSMenuItem, let urlString = menuItem.representedObject as? String else {
			return
		}
		Browser.open(urlString, inBackground: false)
	}

	@objc func copyURLFromContextualMenu(_ sender: Any?) {
		guard let menuItem = sender as? NSMenuItem, let urlString = menuItem.representedObject as? String else {
			return
		}
		URLPasteboardWriter.write(urlString: urlString, to: .general)
	}

	@objc func performShareServiceFromContextualMenu(_ sender: Any?) {
		guard let menuItem = sender as? NSMenuItem, let sharingCommandInfo = menuItem.representedObject as? SharingCommandInfo else {
			return
		}
		sharingCommandInfo.perform()
	}

	@objc func moveArticlesToTrashFromContextualMenu(_ sender: Any?) {
		guard let articles = articles(from: sender) else {
			return
		}
		Task { @MainActor in
			do {
				try await TrashRetentionManager.shared.moveToTrash(articles)
			} catch {
				NSApplication.shared.presentError(error)
			}
		}
	}

	@objc func restoreTrashedArticlesFromContextualMenu(_ sender: Any?) {
		guard let articles = articles(from: sender) else {
			return
		}
		Task { @MainActor in
			do {
				try await TrashRetentionManager.shared.restoreFromTrash(articles)
			} catch {
				NSApplication.shared.presentError(error)
			}
		}
	}

	@objc func deleteArticlesPermanentlyFromContextualMenu(_ sender: Any?) {
		guard let articles = articles(from: sender), !articles.isEmpty else {
			return
		}
		let alert = NSAlert()
		alert.alertStyle = .warning
		alert.messageText = NSLocalizedString("Delete Permanently?", comment: "Confirm permanent delete title")
		alert.informativeText = NSLocalizedString("The selected articles will be permanently deleted from this device and iCloud. Emails on your mail server will not be affected. This cannot be undone.", comment: "Confirm permanent delete message")
		alert.addButton(withTitle: NSLocalizedString("Delete Permanently", comment: "Delete Permanently button"))
		alert.addButton(withTitle: NSLocalizedString("Cancel", comment: "Cancel button"))

		let runDeletion: () -> Void = {
			Task { @MainActor in
				do {
					try await TrashRetentionManager.shared.deletePermanently(articles)
				} catch {
					NSApplication.shared.presentError(error)
				}
			}
		}

		if let window = view.window {
			alert.beginSheetModal(for: window) { response in
				if response == .alertFirstButtonReturn {
					runDeletion()
				}
			}
		} else if alert.runModal() == .alertFirstButtonReturn {
			runDeletion()
		}
	}
}

private extension TimelineViewController {

	func markArticles(_ articles: [Article], read: Bool) {
		markArticles(articles, statusKey: .read, flag: read)
	}

	func markArticles(_ articles: [Article], starred: Bool) {
		markArticles(articles, statusKey: .starred, flag: starred)
	}

	func markArticles(_ articles: [Article], statusKey: ArticleStatus.Key, flag: Bool) {
		guard let undoManager = undoManager, let markStatusCommand = MarkStatusCommand(initialArticles: articles, statusKey: statusKey, flag: flag, undoManager: undoManager) else {
			return
		}

		runCommand(markStatusCommand)
	}

	func unreadArticles(from articles: [Article]) -> [Article]? {
		let filteredArticles = articles.filter { !$0.status.read }
		return filteredArticles.isEmpty ? nil : filteredArticles
	}

	func readArticles(from articles: [Article]) -> [Article]? {
		let filteredArticles = articles.filter { $0.status.read }
		return filteredArticles.isEmpty ? nil : filteredArticles
	}

	func articles(from sender: Any?) -> [Article]? {
		return (sender as? NSMenuItem)?.representedObject as? [Article]
	}

	func menu(for articles: [Article]) -> NSMenu? {
		let menu = NSMenu(title: "")

		if articles.anyArticleIsUnread() {
			menu.addItem(markReadMenuItem(articles))
		}
		if articles.anyArticleIsReadAndCanMarkUnread() {
			menu.addItem(markUnreadMenuItem(articles))
		}
		let rssArticlesForInbox = articles.filter { !$0.isSyntheticContent && inboxSaveURL(for: $0) != nil }
		if !rssArticlesForInbox.isEmpty {
			menu.addItem(moveToInboxMenuItem(rssArticlesForInbox))
		}
		if articles.anyArticleIsUnstarred() {
			menu.addItem(markStarredMenuItem(articles))
		}
		if articles.anyArticleIsStarred() {
			menu.addItem(markUnstarredMenuItem(articles))
		}
		if let first = articles.first, self.articles.articlesAbove(article: first).canMarkAllAsRead() {
			menu.addItem(markAboveReadMenuItem(articles))
		}
		if let last = articles.last, self.articles.articlesBelow(article: last).canMarkAllAsRead() {
			menu.addItem(markBelowReadMenuItem(articles))
		}

		if articles.count == 1, let feed = articles.first!.feed, let markAllMenuItem = markAllAsReadMenuItem(feed) {
			menu.addSeparatorIfNeeded()
			menu.addItem(markAllMenuItem)
		}

		if articles.count == 1, let link = articles.first!.preferredLink {
			menu.addSeparatorIfNeeded()
			menu.addItem(openInBrowserMenuItem(link))
			menu.addSeparatorIfNeeded()
			menu.addItem(copyArticleURLMenuItem(link))
		}

		menu.addSeparatorIfNeeded()
		let shareButtonMenuItem = NSMenuItem(title: NSLocalizedString("Share…", comment: "Share…"), action: #selector(showShareSheet(_:)), keyEquivalent: "")
		shareButtonMenuItem.target = self
		shareButtonMenuItem.representedObject = articles
		menu.addItem(shareButtonMenuItem)
		shareButtonMenuItem.isEnabled = !articles.isEmpty

		let trashableArticles = articles.filter(\.canMoveToTrash)
		if !trashableArticles.isEmpty {
			menu.addSeparatorIfNeeded()
			let moveToTrashItem = menuItem(NSLocalizedString("Move to Trash", comment: "Command"), #selector(moveArticlesToTrashFromContextualMenu(_:)), trashableArticles)
			moveToTrashItem.keyEquivalent = "\u{8}"
			moveToTrashItem.keyEquivalentModifierMask = []
			menu.addItem(moveToTrashItem)
		}

		let trashedArticles = articles.filter(\.isTrashedArticle)
		if !trashedArticles.isEmpty {
			menu.addSeparatorIfNeeded()
			let restoreItem = menuItem(NSLocalizedString("Restore from Trash", comment: "Command"), #selector(restoreTrashedArticlesFromContextualMenu(_:)), trashedArticles)
			menu.addItem(restoreItem)
			let deletePermanentlyItem = menuItem(NSLocalizedString("Delete Permanently…", comment: "Command"), #selector(deleteArticlesPermanentlyFromContextualMenu(_:)), trashedArticles)
			menu.addItem(deletePermanentlyItem)
		}

		return menu
	}

	@objc func showShareSheet(_ sender: Any?) {
		let articlesToShare: [Article]
		if let menuItem = sender as? NSMenuItem, let representedArticles = menuItem.representedObject as? [Article] {
			articlesToShare = representedArticles
		} else {
			articlesToShare = selectedArticles
		}
		let sortedArticles = articlesToShare.sortedByDate(.orderedAscending)
		let items = sortedArticles.map { ArticlePasteboardWriter(article: $0) }
		let sharingServicePicker = NSSharingServicePicker(items: items)
		sharingServicePicker.delegate = self.sharingServicePickerDelegate

		// Anchor the picker to the first article being shared
		let rowToAnchorTo: Int
		if let firstArticle = articlesToShare.first,
		   let row = articles.firstIndex(where: { $0.articleID == firstArticle.articleID }) {
			rowToAnchorTo = row
		} else {
			rowToAnchorTo = tableView.selectedRow
		}
		let rect = tableView.rect(ofRow: rowToAnchorTo)
		sharingServicePicker.show(relativeTo: rect, of: tableView, preferredEdge: .maxX)
	}

	func markReadMenuItem(_ articles: [Article]) -> NSMenuItem {
		menuItem(NSLocalizedString("Mark as Read", comment: "Command"), #selector(markArticlesReadFromContextualMenu(_:)), articles)
	}

	func markUnreadMenuItem(_ articles: [Article]) -> NSMenuItem {
		menuItem(NSLocalizedString("Mark as Unread", comment: "Command"), #selector(markArticlesUnreadFromContextualMenu(_:)), articles)
	}

	func moveToInboxMenuItem(_ articles: [Article]) -> NSMenuItem {
		menuItem(NSLocalizedString("Move into Inbox", comment: "Command"), #selector(moveArticlesToInboxFromContextualMenu(_:)), articles)
	}

	func markStarredMenuItem(_ articles: [Article]) -> NSMenuItem {
		menuItem(NSLocalizedString("Move into Archive", comment: "Command"), #selector(markArticlesStarredFromContextualMenu(_:)), articles)
	}

	func markUnstarredMenuItem(_ articles: [Article]) -> NSMenuItem {
		menuItem(NSLocalizedString("Remove from Archive", comment: "Command"), #selector(markArticlesUnstarredFromContextualMenu(_:)), articles)
	}

	func markAboveReadMenuItem(_ articles: [Article]) -> NSMenuItem {
		menuItem(NSLocalizedString("Mark Above as Read", comment: "Command"), #selector(markAboveArticlesReadFromContextualMenu(_:)), articles)
	}

	func markBelowReadMenuItem(_ articles: [Article]) -> NSMenuItem {
		menuItem(NSLocalizedString("Mark Below as Read", comment: "Command"), #selector(markBelowArticlesReadFromContextualMenu(_:)), articles)
	}

	func markAllAsReadMenuItem(_ feed: Feed) -> NSMenuItem? {
		guard feed.unreadCount > 0 else {
			return nil
		}

		let localizedMenuText = NSLocalizedString("Mark All as Read in “%@”", comment: "Command")
		let menuText = NSString.localizedStringWithFormat(localizedMenuText as NSString, feed.nameForDisplay) as String

		return menuItem(menuText, #selector(markAllInFeedAsRead(_:)), feed)
	}

	func openInBrowserMenuItem(_ urlString: String) -> NSMenuItem {
		return menuItem(NSLocalizedString("Open in Browser", comment: "Command"), #selector(openInBrowserFromContextualMenu(_:)), urlString)
	}

	func copyArticleURLMenuItem(_ urlString: String) -> NSMenuItem {
		return menuItem(NSLocalizedString("Copy Article URL", comment: "Command"), #selector(copyURLFromContextualMenu(_:)), urlString)
	}

	func inboxSaveURL(for article: Article) -> URL? {
		guard let rawLink = article.preferredLink?.trimmingCharacters(in: .whitespacesAndNewlines),
			  !rawLink.isEmpty,
			  let url = URL(string: rawLink),
			  let scheme = url.scheme?.lowercased(),
			  scheme == "http" || scheme == "https" else {
			return nil
		}
		return url
	}

	func menuItem(_ title: String, _ action: Selector, _ representedObject: Any) -> NSMenuItem {
		let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
		item.representedObject = representedObject
		item.target = self
		return item
	}
}

private final class SharingCommandInfo {
	let service: NSSharingService
	let items: [Any]

	init(service: NSSharingService, items: [Any]) {
		self.service = service
		self.items = items
	}

	func perform() {
		service.perform(withItems: items)
	}
}
