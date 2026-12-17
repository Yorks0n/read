//
//  RillinkHomeViewController.swift
//  Rillink-iOS
//
//  Chromeless Home screen: 6 System Collections + flat text-only FOLDERS + SUBSCRIPTIONS feeds
//  (Spec Section 4 + user refinement for direct Subscriptions access).
//

import UIKit
import Account
import Articles
import Images
import RSCore

@MainActor final class RillinkHomeViewController: UIViewController, RillinkGestureParticipating {

	weak var coordinator: RillinkAppCoordinator?

	private enum Section: Int, Hashable {
		case systemCollections
		case folders
		case subscriptions
		case onboarding
	}

	private enum HomeItem: Hashable {
		case system(SystemCollectionKind)
		case folder(accountID: String, folderID: Int)
		case feed(accountID: String, feedID: String)
		case gestureHint
	}

	private var collectionView: UICollectionView!
	private var dataSource: UICollectionViewDiffableDataSource<Section, HomeItem>!
	private let refreshControl = UIRefreshControl()
	private var foldersByKey: [String: Folder] = [:]
	private var feedsByKey: [String: Feed] = [:]
	private let reloadQueue = CoalescingQueue(name: "RillinkHomeReload", interval: 0.18, maxInterval: 0.4)

	override func viewDidLoad() {
		super.viewDidLoad()
		view.backgroundColor = DesignTokens.Colors.surfaceCanvas
		configureCollectionView()
		configureDataSource()
		registerNotifications()
		reloadData(animated: false)
	}

	override func viewWillAppear(_ animated: Bool) {
		super.viewWillAppear(animated)
		navigationController?.setNavigationBarHidden(true, animated: animated)
		navigationController?.setToolbarHidden(true, animated: animated)
		reloadData(animated: false)
	}

	// MARK: - RillinkGestureParticipating

	func menuScreenForGlobalSwipe() -> ActionMenuScreen? {
		coordinator?.buildMenuScreen(for: .home)
	}

	// MARK: - Setup

	private func configureCollectionView() {
		let layout = UICollectionViewCompositionalLayout { [weak self] sectionIndex, env in
			guard let self else {
				return nil
			}
			let sections = self.dataSource?.snapshot().sectionIdentifiers ?? []
			guard sectionIndex < sections.count else {
				return nil
			}
			let section = sections[sectionIndex]
			let isLastSection = (sectionIndex == sections.count - 1)
			let contentWidth = env.container.effectiveContentSize.width
			let horizontalInset = max(DesignTokens.Layout.homeHorizontalInset, (contentWidth - DesignTokens.Layout.readableMaxWidth) * 0.5)

			let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(DesignTokens.Layout.homeRowHeight))
			let item = NSCollectionLayoutItem(layoutSize: itemSize)
			let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(DesignTokens.Layout.homeRowHeight))
			let group = NSCollectionLayoutGroup.vertical(layoutSize: groupSize, subitems: [item])
			let layoutSection = NSCollectionLayoutSection(group: group)
			layoutSection.interGroupSpacing = 2

			let bottomInset: CGFloat = isLastSection ? 48 : 0

			switch section {
			case .systemCollections:
				layoutSection.contentInsets = NSDirectionalEdgeInsets(top: 18, leading: horizontalInset, bottom: bottomInset, trailing: horizontalInset)
			case .folders, .subscriptions:
				layoutSection.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: horizontalInset, bottom: bottomInset, trailing: horizontalInset)
				let headerSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(46))
				let header = NSCollectionLayoutBoundarySupplementaryItem(
					layoutSize: headerSize,
					elementKind: UICollectionView.elementKindSectionHeader,
					alignment: .top
				)
				layoutSection.boundarySupplementaryItems = [header]
			case .onboarding:
				layoutSection.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: horizontalInset, bottom: 48, trailing: horizontalInset)
			}
			return layoutSection
		}

		collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
		collectionView.translatesAutoresizingMaskIntoConstraints = false
		collectionView.backgroundColor = DesignTokens.Colors.surfaceCanvas
		collectionView.alwaysBounceVertical = true
		collectionView.showsVerticalScrollIndicator = false
		collectionView.delegate = self

		refreshControl.tintColor = DesignTokens.Colors.textMetadata
		refreshControl.addTarget(self, action: #selector(handlePullToRefresh), for: .valueChanged)
		collectionView.refreshControl = refreshControl

		collectionView.register(RillinkHomeRowCell.self, forCellWithReuseIdentifier: RillinkHomeRowCell.reuseIdentifier)
		collectionView.register(RillinkGestureHintCell.self, forCellWithReuseIdentifier: RillinkGestureHintCell.reuseIdentifier)
		collectionView.register(
			RillinkHomeSectionHeaderView.self,
			forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
			withReuseIdentifier: RillinkHomeSectionHeaderView.reuseIdentifier
		)

		view.addSubview(collectionView)
		NSLayoutConstraint.activate([
			collectionView.topAnchor.constraint(equalTo: view.topAnchor),
			collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
			collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
			collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
		])

		let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
		longPress.minimumPressDuration = 0.40
		longPress.allowableMovement = 14
		collectionView.addGestureRecognizer(longPress)

		registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
			self.view.backgroundColor = DesignTokens.Colors.surfaceCanvas
			self.collectionView.backgroundColor = DesignTokens.Colors.surfaceCanvas
			self.reloadData(animated: false)
		}
	}

	private func configureDataSource() {
		dataSource = UICollectionViewDiffableDataSource<Section, HomeItem>(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
			guard let self else {
				return nil
			}
			switch item {
			case .system(let kind):
				let cell = collectionView.dequeueReusableCell(withReuseIdentifier: RillinkHomeRowCell.reuseIdentifier, for: indexPath) as! RillinkHomeRowCell
				let count = self.unreadCount(for: kind)
				cell.configureSystemCollection(kind: kind, unreadCount: count)
				return cell

			case .folder(let accountID, let folderID):
				let cell = collectionView.dequeueReusableCell(withReuseIdentifier: RillinkHomeRowCell.reuseIdentifier, for: indexPath) as! RillinkHomeRowCell
				let key = self.folderKey(accountID: accountID, folderID: folderID)
				if let folder = self.foldersByKey[key] {
					cell.configureFolder(title: folder.nameForDisplay, unreadCount: self.displayedCount(folder.unreadCount))
				}
				return cell

			case .feed(let accountID, let feedID):
				let cell = collectionView.dequeueReusableCell(withReuseIdentifier: RillinkHomeRowCell.reuseIdentifier, for: indexPath) as! RillinkHomeRowCell
				let key = self.feedKey(accountID: accountID, feedID: feedID)
				if let feed = self.feedsByKey[key] {
					let icon = IconImageCache.shared.imageForFeed(feed)
					cell.configureFeed(feed: feed, iconImage: icon, unreadCount: self.displayedCount(feed.unreadCount))
				}
				return cell

			case .gestureHint:
				let cell = collectionView.dequeueReusableCell(withReuseIdentifier: RillinkGestureHintCell.reuseIdentifier, for: indexPath) as! RillinkGestureHintCell
				cell.onDismiss = { [weak self] in
					AppDefaults.hasShownGestureOnboarding = true
					self?.reloadData(animated: true)
				}
				return cell
			}
		}

		dataSource.supplementaryViewProvider = { [weak self] collectionView, kind, indexPath in
			guard let self, kind == UICollectionView.elementKindSectionHeader else {
				return UICollectionReusableView()
			}
			let header = collectionView.dequeueReusableSupplementaryView(
				ofKind: kind,
				withReuseIdentifier: RillinkHomeSectionHeaderView.reuseIdentifier,
				for: indexPath
			) as! RillinkHomeSectionHeaderView
			let sections = self.dataSource.snapshot().sectionIdentifiers
			if indexPath.section < sections.count {
				switch sections[indexPath.section] {
				case .folders:
					header.configure(title: NSLocalizedString("Folders", comment: "Home folders section title"))
				case .subscriptions:
					header.configure(title: NSLocalizedString("Subscriptions", comment: "Home subscriptions section title"))
				default:
					header.configure(title: "")
				}
			}
			return header
		}
	}

	// MARK: - Notifications & Reload

	private func registerNotifications() {
		let center = NotificationCenter.default
		let names: [Notification.Name] = [
			.UnreadCountDidChange,
			.StatusesDidChange,
			.AccountDidDownloadArticles,
			.AccountDidDeleteArticles,
			.ChildrenDidChange,
			.DisplayNameDidChange,
			.AccountStateDidChange,
			.UserDidAddAccount,
			.UserDidDeleteAccount,
			.AccountRefreshDidFinish,
			.appDidBecomeActive,
			.feedIconImageDidChange,
			.sidebarSmartFeedsVisibilityDidChange,
			.unreadCountDisplaySettingDidChange,
			.folderOrderDidChange,
			.accentColorDidChange,
			.hideReadItemsDidChange
		]
		for name in names {
			center.addObserver(self, selector: #selector(scheduleReload), name: name, object: nil)
		}
	}

	@objc private func scheduleReload() {
		reloadQueue.add(self, #selector(performScheduledReload))
	}

	@objc private func performScheduledReload() {
		reloadData(animated: true)
	}

	func reloadData(animated: Bool = true) {
		var snapshot = NSDiffableDataSourceSnapshot<Section, HomeItem>()

		// 1. System Collections (Spec Section 3.1 & 4.1)
		snapshot.appendSections([.systemCollections])
		var systemItems: [HomeItem] = [.system(.inbox)]
		if SmartFeedsController.shared.shouldShowNewsletterFeed {
			systemItems.append(.system(.newsletter))
		}
		systemItems.append(.system(.unread))
		if AppDefaults.showAllArticlesFeed {
			systemItems.append(.system(.allArticles))
		}
		systemItems.append(.system(.archive))
		systemItems.append(.system(.trash))
		snapshot.appendItems(systemItems, toSection: .systemCollections)

		// 2. Flat FOLDERS (real RSS folders only — no synthetic placeholder row)
		let hideRead = AppDefaults.hideReadFeeds
		let customOrder = AppDefaults.customFolderOrder
		var allFolders: [Folder] = []
		var allFeeds: [Feed] = []
		var seenFeedKeys = Set<String>()
		var hasSubscriptions = false
		foldersByKey.removeAll()
		feedsByKey.removeAll()

		for account in AccountManager.shared.sortedActiveAccounts {
			if let folders = account.folders {
				for folder in folders {
					if hideRead && folder.unreadCount == 0 {
						continue
					}
					allFolders.append(folder)
				}
			}

			// Collect every non-synthetic RSS subscription across this account
			for feed in account.flattenedFeeds() where !feed.isSynthetic {
				hasSubscriptions = true
				if hideRead && feed.unreadCount == 0 {
					continue
				}
				let key = feedKey(accountID: account.accountID, feedID: feed.feedID)
				if seenFeedKeys.insert(key).inserted {
					allFeeds.append(feed)
				}
			}
		}

		// Sort folders by custom order first, then case-insensitive display name.
		allFolders.sort { lhs, rhs in
			let lhsKey = folderKey(accountID: lhs.account?.accountID ?? "", folderID: lhs.folderID)
			let rhsKey = folderKey(accountID: rhs.account?.accountID ?? "", folderID: rhs.folderID)
			let lhsIdx = customOrder.firstIndex(of: lhsKey)
			let rhsIdx = customOrder.firstIndex(of: rhsKey)
			switch (lhsIdx, rhsIdx) {
			case let (l?, r?):
				return l < r
			case (_?, nil):
				return true
			case (nil, _?):
				return false
			case (nil, nil):
				return lhs.nameForDisplay.localizedStandardCompare(rhs.nameForDisplay) == .orderedAscending
			}
		}

		var folderItems: [HomeItem] = []
		for folder in allFolders {
			let accountID = folder.account?.accountID ?? ""
			let key = folderKey(accountID: accountID, folderID: folder.folderID)
			foldersByKey[key] = folder
			folderItems.append(.folder(accountID: accountID, folderID: folder.folderID))
		}

		if !folderItems.isEmpty {
			snapshot.appendSections([.folders])
			snapshot.appendItems(folderItems, toSection: .folders)
		}

		// 3. SUBSCRIPTIONS (individual RSS feeds below FOLDERS)
		allFeeds.sort { $0.nameForDisplay.localizedStandardCompare($1.nameForDisplay) == .orderedAscending }
		IconImageCache.shared.prefetchImagesForFeeds(allFeeds)

		var feedItems: [HomeItem] = []
		for feed in allFeeds {
			let accountID = feed.account?.accountID ?? ""
			let key = feedKey(accountID: accountID, feedID: feed.feedID)
			feedsByKey[key] = feed
			feedItems.append(.feed(accountID: accountID, feedID: feed.feedID))
		}

		if !feedItems.isEmpty {
			snapshot.appendSections([.subscriptions])
			snapshot.appendItems(feedItems, toSection: .subscriptions)
		}

		// 4. First-run subtle gesture hint (hidden once the user has subscriptions)
		if !AppDefaults.hasShownGestureOnboarding && !hasSubscriptions {
			snapshot.appendSections([.onboarding])
			snapshot.appendItems([.gestureHint], toSection: .onboarding)
		}

		// Reconfigure existing items in-place within the same snapshot (never call dataSource.apply re-entrantly).
		let previousSnapshot = dataSource.snapshot()
		let existingItems = snapshot.itemIdentifiers.filter { previousSnapshot.indexOfItem($0) != nil }
		if !existingItems.isEmpty {
			snapshot.reconfigureItems(existingItems)
		}

		dataSource.apply(snapshot, animatingDifferences: animated && !Motion.reduceMotion)
	}

	private func unreadCount(for kind: SystemCollectionKind) -> Int {
		guard kind.showsUnreadBadge else {
			return 0
		}
		return displayedCount(kind.smartFeed.unreadCount)
	}

	private func displayedCount(_ raw: Int) -> Int {
		AppDefaults.unreadCountDisplay == .hidden ? 0 : raw
	}

	private func folderKey(accountID: String, folderID: Int) -> String {
		"\(accountID)::\(folderID)"
	}

	private func feedKey(accountID: String, feedID: String) -> String {
		"\(accountID)::\(feedID)"
	}

	// MARK: - Actions & Gestures

	@objc private func handlePullToRefresh() {
		Haptics.impact(.light)
		coordinator?.refreshAllSources { [weak self] in
			self?.refreshControl.endRefreshing()
		}
	}

	@objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
		coordinator?.handleContextMenuLongPress(gesture) { [weak self] in
			guard let self else {
				return nil
			}
			let point = gesture.location(in: self.collectionView)
			guard let indexPath = self.collectionView.indexPathForItem(at: point),
				  let item = self.dataSource.itemIdentifier(for: indexPath) else {
				return nil
			}

			let context: MenuContext?
			switch item {
			case .system(let kind):
				context = .systemCollection(kind)
			case .folder(let accountID, let folderID):
				if let folder = self.foldersByKey[self.folderKey(accountID: accountID, folderID: folderID)] {
					context = .folder(folder)
				} else {
					context = nil
				}
			case .feed(let accountID, let feedID):
				if let feed = self.feedsByKey[self.feedKey(accountID: accountID, feedID: feedID)] {
					context = .feed(feed)
				} else {
					context = nil
				}
			case .gestureHint:
				context = nil
			}

			if context != nil, let cell = self.collectionView.cellForItem(at: indexPath) as? RillinkHomeRowCell {
				cell.flashLongPressHighlight()
			}
			return context
		}
	}
}

// MARK: - UICollectionViewDelegate

extension RillinkHomeViewController: UICollectionViewDelegate {

	func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
		collectionView.deselectItem(at: indexPath, animated: true)
		guard let item = dataSource.itemIdentifier(for: indexPath) else {
			return
		}

		switch item {
		case .system(let kind):
			coordinator?.openCollection(.system(kind))
		case .folder(let accountID, let folderID):
			if let folder = foldersByKey[folderKey(accountID: accountID, folderID: folderID)] {
				coordinator?.openCollection(.folder(folder))
			}
		case .feed(let accountID, let feedID):
			if let feed = feedsByKey[feedKey(accountID: accountID, feedID: feedID)] {
				coordinator?.openCollection(.feed(feed))
			}
		case .gestureHint:
			AppDefaults.hasShownGestureOnboarding = true
			reloadData(animated: true)
		}
	}
}

// MARK: - RillinkHomeRowCell

@MainActor private final class RillinkHomeRowCell: UICollectionViewCell {

	static let reuseIdentifier = "RillinkHomeRowCell"

	private let highlightView = UIView()
	private let iconContainer = UIView()
	private let iconImageView = UIImageView()
	private let monogramLabel = UILabel()
	private let titleLabel = UILabel()
	private let countLabel = UILabel()
	private var titleLeadingToIcon: NSLayoutConstraint!
	private var titleLeadingToEdge: NSLayoutConstraint!

	override init(frame: CGRect) {
		super.init(frame: frame)
		setup()
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	private func setup() {
		contentView.backgroundColor = .clear

		highlightView.translatesAutoresizingMaskIntoConstraints = false
		highlightView.layer.cornerRadius = 10
		highlightView.backgroundColor = .clear
		contentView.addSubview(highlightView)

		iconContainer.translatesAutoresizingMaskIntoConstraints = false
		iconContainer.clipsToBounds = true
		contentView.addSubview(iconContainer)

		iconImageView.translatesAutoresizingMaskIntoConstraints = false
		iconImageView.contentMode = .scaleAspectFit
		iconContainer.addSubview(iconImageView)

		monogramLabel.translatesAutoresizingMaskIntoConstraints = false
		monogramLabel.font = UIFont.systemFont(ofSize: 11.5, weight: .semibold)
		monogramLabel.textColor = DesignTokens.Colors.textSecondary
		monogramLabel.textAlignment = .center
		monogramLabel.isHidden = true
		iconContainer.addSubview(monogramLabel)

		titleLabel.translatesAutoresizingMaskIntoConstraints = false
		titleLabel.font = DesignTokens.Typography.homeItem
		titleLabel.textColor = DesignTokens.Colors.textPrimary
		titleLabel.lineBreakMode = .byTruncatingTail
		titleLabel.adjustsFontForContentSizeCategory = true
		contentView.addSubview(titleLabel)

		countLabel.translatesAutoresizingMaskIntoConstraints = false
		countLabel.font = DesignTokens.Typography.homeCount
		countLabel.textColor = DesignTokens.Colors.textMetadata
		countLabel.textAlignment = .right
		countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
		countLabel.setContentHuggingPriority(.required, for: .horizontal)
		countLabel.adjustsFontForContentSizeCategory = true
		contentView.addSubview(countLabel)

		titleLeadingToIcon = titleLabel.leadingAnchor.constraint(equalTo: iconContainer.trailingAnchor, constant: DesignTokens.Layout.homeIconToTextSpacing)
		titleLeadingToEdge = titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor)

		NSLayoutConstraint.activate([
			contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: DesignTokens.Layout.homeRowHeight),

			highlightView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 1),
			highlightView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -1),
			highlightView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: -10),
			highlightView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: 10),

			iconContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
			iconContainer.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
			iconContainer.widthAnchor.constraint(equalToConstant: DesignTokens.Layout.homeIconSize),
			iconContainer.heightAnchor.constraint(equalToConstant: DesignTokens.Layout.homeIconSize),

			iconImageView.topAnchor.constraint(equalTo: iconContainer.topAnchor),
			iconImageView.bottomAnchor.constraint(equalTo: iconContainer.bottomAnchor),
			iconImageView.leadingAnchor.constraint(equalTo: iconContainer.leadingAnchor),
			iconImageView.trailingAnchor.constraint(equalTo: iconContainer.trailingAnchor),

			monogramLabel.centerXAnchor.constraint(equalTo: iconContainer.centerXAnchor),
			monogramLabel.centerYAnchor.constraint(equalTo: iconContainer.centerYAnchor),

			titleLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
			titleLabel.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 10),
			titleLabel.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -10),
			titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: countLabel.leadingAnchor, constant: -12),

			countLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
			countLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)
		])
	}

	func configureSystemCollection(kind: SystemCollectionKind, unreadCount: Int) {
		iconContainer.isHidden = false
		iconContainer.backgroundColor = .clear
		iconContainer.layer.cornerRadius = 0
		iconImageView.isHidden = false
		iconImageView.contentMode = .scaleAspectFit
		monogramLabel.isHidden = true

		titleLeadingToEdge.isActive = false
		titleLeadingToIcon.isActive = true

		let config = UIImage.SymbolConfiguration(pointSize: 17.5, weight: .regular)
		iconImageView.image = UIImage(systemName: kind.symbolName, withConfiguration: config)
		iconImageView.tintColor = kind.semanticColor

		titleLabel.font = DesignTokens.Typography.homeItem
		titleLabel.textColor = DesignTokens.Colors.textPrimary
		titleLabel.text = kind.title
		updateCountLabel(unreadCount)

		isAccessibilityElement = true
		accessibilityLabel = unreadCount > 0 ? "\(kind.title), \(unreadCount) unread" : kind.title
		accessibilityTraits = .button
	}

	/// Pure text folder row: NO icon, NO disclosure arrow, NO chevron (Spec Section 4.1).
	func configureFolder(title: String, unreadCount: Int) {
		iconContainer.isHidden = true
		iconImageView.image = nil
		monogramLabel.isHidden = true
		titleLeadingToIcon.isActive = false
		titleLeadingToEdge.isActive = true

		titleLabel.font = DesignTokens.Typography.homeItem
		titleLabel.textColor = DesignTokens.Colors.textPrimary
		titleLabel.text = title
		updateCountLabel(unreadCount)

		isAccessibilityElement = true
		accessibilityLabel = unreadCount > 0 ? "\(title), \(unreadCount) unread" : title
		accessibilityTraits = .button
	}

	/// Individual RSS subscription row under SUBSCRIPTIONS.
	func configureFeed(feed: Feed, iconImage: IconImage?, unreadCount: Int) {
		iconContainer.isHidden = false
		iconContainer.layer.cornerRadius = 5
		titleLeadingToEdge.isActive = false
		titleLeadingToIcon.isActive = true

		if let iconImage, !iconImage.isSymbol {
			iconContainer.backgroundColor = .clear
			iconImageView.isHidden = false
			iconImageView.contentMode = .scaleAspectFill
			iconImageView.image = iconImage.image
			monogramLabel.isHidden = true
		} else {
			iconContainer.backgroundColor = DesignTokens.Colors.surfaceSecondary
			iconImageView.isHidden = true
			iconImageView.image = nil
			monogramLabel.isHidden = false
			monogramLabel.text = String(feed.nameForDisplay.prefix(1)).uppercased()
		}

		titleLabel.font = DesignTokens.Typography.homeItem
		titleLabel.textColor = DesignTokens.Colors.textPrimary
		titleLabel.text = feed.nameForDisplay
		updateCountLabel(unreadCount)

		isAccessibilityElement = true
		accessibilityLabel = unreadCount > 0 ? "\(feed.nameForDisplay), \(unreadCount) unread" : feed.nameForDisplay
		accessibilityTraits = .button
	}

	private func updateCountLabel(_ count: Int) {
		if count > 0 {
			countLabel.isHidden = false
			countLabel.font = DesignTokens.Typography.homeCount
			countLabel.textColor = DesignTokens.Colors.textMetadata
			countLabel.text = "\(count)"
		} else {
			countLabel.isHidden = true
			countLabel.text = nil
		}
	}

	override var isHighlighted: Bool {
		didSet {
			let target: UIColor = isHighlighted ? DesignTokens.Colors.surfaceHighlight : .clear
			UIView.animate(withDuration: 0.12) {
				self.highlightView.backgroundColor = target
			}
		}
	}

	func flashLongPressHighlight() {
		UIView.animate(withDuration: 0.10, animations: {
			self.highlightView.backgroundColor = DesignTokens.Colors.surfaceSelection
		}, completion: { _ in
			UIView.animate(withDuration: 0.22) {
				self.highlightView.backgroundColor = .clear
			}
		})
	}
}

// MARK: - RillinkHomeSectionHeaderView

@MainActor private final class RillinkHomeSectionHeaderView: UICollectionReusableView {

	static let reuseIdentifier = "RillinkHomeSectionHeaderView"
	private let titleLabel = UILabel()

	override init(frame: CGRect) {
		super.init(frame: frame)
		titleLabel.translatesAutoresizingMaskIntoConstraints = false
		titleLabel.adjustsFontForContentSizeCategory = true
		addSubview(titleLabel)
		NSLayoutConstraint.activate([
			titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
			titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
			titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: DesignTokens.Layout.homeSectionGap),
			titleLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4)
		])
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	func configure(title: String) {
		titleLabel.attributedText = NSAttributedString(
			string: title.uppercased(),
			attributes: [
				.kern: DesignTokens.Layout.sectionHeaderTracking,
				.font: DesignTokens.Typography.homeSectionHeader,
				.foregroundColor: DesignTokens.Colors.textMetadata
			]
		)
	}
}

// MARK: - First-Launch Subtle Gesture Hint Cell

@MainActor private final class RillinkGestureHintCell: UICollectionViewCell {

	static let reuseIdentifier = "RillinkGestureHintCell"
	var onDismiss: (() -> Void)?

	private let containerView = UIView()
	private let hintLabel = UILabel()

	override init(frame: CGRect) {
		super.init(frame: frame)
		containerView.translatesAutoresizingMaskIntoConstraints = false
		containerView.backgroundColor = DesignTokens.Colors.surfaceSecondary
		containerView.layer.cornerRadius = 10
		contentView.addSubview(containerView)

		hintLabel.translatesAutoresizingMaskIntoConstraints = false
		hintLabel.numberOfLines = 0
		hintLabel.font = DesignTokens.Typography.timelineMeta
		hintLabel.textColor = DesignTokens.Colors.textSecondary
		hintLabel.text = NSLocalizedString("Swipe left anywhere for menu · Hold any item for actions", comment: "First-run gesture hint")
		containerView.addSubview(hintLabel)

		NSLayoutConstraint.activate([
			containerView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 24),
			containerView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
			containerView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
			containerView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

			hintLabel.topAnchor.constraint(equalTo: containerView.topAnchor, constant: 12),
			hintLabel.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 14),
			hintLabel.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -14),
			hintLabel.bottomAnchor.constraint(equalTo: containerView.bottomAnchor, constant: -12)
		])
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}
}
