//
//  MenuGestureState.swift
//  Rillink-iOS
//
//  Unified gesture state machine and Contextual Action Overlay (CAO) menu models.
//

import UIKit
import Account
import Articles

/// State machine for the global left-swipe three-dot gesture (Spec Section 19.2).
/// `armed` indicates threshold reached; the overlay only opens if released while still `armed`.
enum MenuGestureState: Equatable {
	case idle
	case tracking(progress: CGFloat)
	case armed
	case releasing
	case presented
	case dismissing
}

/// The six orthogonal Rillink system collections (Spec Section 3.1).
enum SystemCollectionKind: String, CaseIterable, Hashable, Sendable {
	case inbox
	case newsletter
	case unread
	case allArticles
	case archive
	case trash

	@MainActor var title: String {
		switch self {
		case .inbox:
			NSLocalizedString("Inbox", comment: "Inbox system collection")
		case .newsletter:
			NSLocalizedString("Newsletter", comment: "Newsletter system collection")
		case .unread:
			NSLocalizedString("Unread", comment: "Unread system collection")
		case .allArticles:
			NSLocalizedString("All Articles", comment: "All Articles system collection")
		case .archive:
			NSLocalizedString("Archive", comment: "Archive system collection")
		case .trash:
			NSLocalizedString("Trash", comment: "Trash system collection")
		}
	}

	@MainActor var symbolName: String {
		switch self {
		case .inbox: "tray"
		case .newsletter: "envelope"
		case .unread: "smallcircle.filled.circle"
		case .allArticles: "text.alignleft"
		case .archive: "archivebox"
		case .trash: "trash"
		}
	}

	@MainActor var semanticColor: UIColor {
		switch self {
		case .inbox: DesignTokens.Colors.semanticInbox
		case .newsletter: DesignTokens.Colors.semanticNewsletter
		case .unread: DesignTokens.Colors.semanticUnread
		case .allArticles: DesignTokens.Colors.semanticAll
		case .archive: DesignTokens.Colors.semanticArchive
		case .trash: DesignTokens.Colors.semanticTrash
		}
	}

	@MainActor var smartFeed: SidebarItem {
		switch self {
		case .inbox: SmartFeedsController.shared.inboxFeed
		case .newsletter: SmartFeedsController.shared.newsletterFeed
		case .unread: SmartFeedsController.shared.unreadFeed
		case .allArticles: SmartFeedsController.shared.allArticlesFeed
		case .archive: SmartFeedsController.shared.archiveFeed
		case .trash: SmartFeedsController.shared.trashFeed
		}
	}

	@MainActor var showsUnreadBadge: Bool {
		switch self {
		case .inbox, .newsletter, .unread:
			true
		case .allArticles, .archive, .trash:
			false
		}
	}

	var supportsSourceFilter: Bool {
		switch self {
		case .unread, .allArticles, .archive:
			true
		case .inbox, .newsletter, .trash:
			false
		}
	}
}

/// Identifies what collection a Timeline screen is presenting.
@MainActor enum RillinkCollection {
	case system(SystemCollectionKind)
	case folder(Folder)
	case unfiledFeeds(Account)
	case feed(Feed)

	var persistenceKey: String {
		switch self {
		case .system(let kind):
			return "system:\(kind.rawValue)"
		case .folder(let folder):
			return "folder:\(folder.account?.accountID ?? ""):\(folder.folderID)"
		case .unfiledFeeds(let account):
			return "unfiled:\(account.accountID)"
		case .feed(let feed):
			return "feed:\(feed.account?.accountID ?? ""):\(feed.feedID)"
		}
	}

	var displayTitle: String {
		switch self {
		case .system(let kind):
			kind.title
		case .folder(let folder):
			folder.nameForDisplay
		case .unfiledFeeds:
			NSLocalizedString("Feeds", comment: "Unfiled RSS feeds collection")
		case .feed(let feed):
			feed.nameForDisplay
		}
	}

	var isTrash: Bool {
		if case .system(.trash) = self {
			return true
		}
		return false
	}

	var isUnreadCollection: Bool {
		if case .system(.unread) = self {
			return true
		}
		return false
	}

	var isInboxCollection: Bool {
		if case .system(.inbox) = self {
			return true
		}
		return false
	}

	var isArchiveCollection: Bool {
		if case .system(.archive) = self {
			return true
		}
		return false
	}

	var supportsSourceFilter: Bool {
		if case .system(let kind) = self {
			return kind.supportsSourceFilter
		}
		return false
	}

	var sidebarItem: SidebarItem? {
		switch self {
		case .system(let kind):
			kind.smartFeed
		case .folder(let folder):
			folder
		case .unfiledFeeds:
			nil
		case .feed(let feed):
			feed
		}
	}
}

/// Unified menu context enum (Spec Section 19.3).
@MainActor enum MenuContext {
	case home
	case timeline(RillinkCollection)
	case viewFeeds(Folder)
	case reader(Article, isInTrash: Bool)

	case folder(Folder)
	case feed(Feed)
	case article(Article, isInTrash: Bool)
	case systemCollection(SystemCollectionKind)
}

/// Optional header displayed at the top of long-press context menus (Spec Section 13).
struct ActionMenuHeader {
	let title: String
	let subtitle: String?
}

/// Secondary submenu destinations inside the Contextual Action Overlay.
@MainActor enum ActionMenuSubmenu {
	case screen(() -> ActionMenuScreen)
	case displaySettings
}

/// A single actionable item in the Contextual Action Overlay.
@MainActor struct ActionMenuItem {
	let id: String
	let title: String
	let systemImage: String
	let iconTint: UIColor?
	let isDestructive: Bool
	let isSelected: Bool
	let showsCheckmarkWhenSelected: Bool
	let isEnabled: Bool
	let keepsOverlayOpen: Bool
	let submenu: ActionMenuSubmenu?
	let longPressSubmenu: ActionMenuSubmenu?
	let handler: (() -> Void)?

	init(
		id: String = UUID().uuidString,
		title: String,
		systemImage: String,
		iconTint: UIColor? = nil,
		isDestructive: Bool = false,
		isSelected: Bool = false,
		showsCheckmarkWhenSelected: Bool = true,
		isEnabled: Bool = true,
		keepsOverlayOpen: Bool = false,
		submenu: ActionMenuSubmenu? = nil,
		longPressSubmenu: ActionMenuSubmenu? = nil,
		handler: (() -> Void)? = nil
	) {
		self.id = id
		self.title = title
		self.systemImage = systemImage
		self.iconTint = iconTint
		self.isDestructive = isDestructive
		self.isSelected = isSelected
		self.showsCheckmarkWhenSelected = showsCheckmarkWhenSelected
		self.isEnabled = isEnabled
		self.keepsOverlayOpen = keepsOverlayOpen
		self.submenu = submenu
		self.longPressSubmenu = longPressSubmenu
		self.handler = handler
	}
}

/// A visual group of related actions separated by vertical whitespace.
@MainActor struct ActionMenuGroup {
	let id: String
	let title: String?
	let items: [ActionMenuItem]

	init(id: String = UUID().uuidString, title: String? = nil, items: [ActionMenuItem]) {
		self.id = id
		self.title = title
		self.items = items
	}
}

/// A full screen of action groups presented inside the Contextual Action Overlay.
@MainActor struct ActionMenuScreen {
	let header: ActionMenuHeader?
	let groups: [ActionMenuGroup]

	init(header: ActionMenuHeader? = nil, groups: [ActionMenuGroup]) {
		self.header = header
		self.groups = groups.filter { !$0.items.isEmpty }
	}
}

/// Conforming view controllers participate in the global left-swipe menu gesture.
@MainActor protocol RillinkGestureParticipating: AnyObject {
	func menuScreenForGlobalSwipe() -> ActionMenuScreen?
	func shouldAllowGlobalSwipeGesture(at point: CGPoint, in containerView: UIView, isLeftSwipe: Bool) -> Bool
}

extension RillinkGestureParticipating {
	func shouldAllowGlobalSwipeGesture(at point: CGPoint, in containerView: UIView, isLeftSwipe: Bool) -> Bool {
		true
	}
}
