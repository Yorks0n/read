//
//  RillinkTimelineViewController.swift
//  Rillink-iOS
//
//  Chromeless Timeline article list supporting Standard & Compact styles, date/source grouping,
//  source filtering, ordering, Hide Read Items, pull-to-refresh, multi-select mode, and long-press CAO
//  (Spec Sections 5, 11, 13, 14).
//

import UIKit
import Account
import Articles
import Images
import RSCore

@MainActor final class RillinkTimelineViewController: UIViewController, RillinkGestureParticipating {

	weak var coordinator: RillinkAppCoordinator?
	let collection: RillinkCollection

	// Timeline view state (controlled via Timeline Menu)
	var sourceFilter: TimelineSourceFilter = .all {
		didSet {
			if sourceFilter != oldValue {
				sessionRetainedReadArticlesByID.removeAll()
				rebuildVisibleSections(animated: true)
			}
		}
	}

	var isHidingReadItems: Bool {
		get {
			AppDefaults.hideReadFeeds
		}
		set {
			guard AppDefaults.hideReadFeeds != newValue else {
				return
			}
			AppDefaults.hideReadFeeds = newValue
		}
	}

	var isMultiSelecting: Bool = false {
		didSet {
			if isMultiSelecting != oldValue {
				if !isMultiSelecting {
					selectedArticleIDs.removeAll()
				}
				updateMultiSelectBarVisibility(animated: true)
				reloadVisibleCells()
			}
		}
	}

	private var selectedArticleIDs = Set<String>()

	private enum SectionKind: Hashable {
		case pageHeader
		case group(id: String, title: String)
	}

	private enum RowKind: Hashable {
		case header
		case article(String)
		case emptyState
	}

	private var collectionView: UICollectionView!
	private var dataSource: UICollectionViewDiffableDataSource<SectionKind, RowKind>!
	private let refreshControl = UIRefreshControl()
	private let multiSelectBar = RillinkMultiSelectBarView()
	private var multiSelectBarBottomConstraint: NSLayoutConstraint!

	private var allFetchedArticles: [Article] = []
	private var displayedArticlesFlat: [Article] = []
	private var articlesByID: [String: Article] = [:]
	private var sessionRetainedReadArticlesByID: [String: Article] = [:]
	private let reloadQueue = CoalescingQueue(name: "RillinkTimelineReload", interval: 0.22, maxInterval: 0.5)

	private var hidesReadArticlesInCurrentTimeline: Bool {
		!collection.isTrash && (isHidingReadItems || collection.isUnreadCollection)
	}

	init(collection: RillinkCollection) {
		self.collection = collection
		super.init(nibName: nil, bundle: nil)
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	override func viewDidLoad() {
		super.viewDidLoad()
		view.backgroundColor = DesignTokens.Colors.surfaceCanvas
		configureCollectionView()
		configureMultiSelectBar()
		configureDataSource()
		registerNotifications()
		fetchAndDisplayArticles(animated: false)
	}

	override func viewWillAppear(_ animated: Bool) {
		super.viewWillAppear(animated)
		navigationController?.setNavigationBarHidden(true, animated: animated)
		navigationController?.setToolbarHidden(true, animated: animated)
		AppDefaults.lastOpenedCollectionKey = collection.persistenceKey
		// Preserve sessionRetainedReadArticlesByID when returning from Reader so newly read
		// articles stay in place until the user switches collections or explicitly reloads.
		fetchAndDisplayArticles(animated: false)
	}

	// MARK: - Public API for Menu Actions

	var currentArticles: [Article] {
		displayedArticlesFlat
	}

	func triggerRefresh() {
		handlePullToRefresh()
	}

	func markAllDisplayedAsRead() {
		let unread = displayedArticlesFlat.filter { !$0.status.read }
		guard !unread.isEmpty else {
			return
		}
		Haptics.notify(.success)
		for article in unread {
			sessionRetainedReadArticlesByID.removeValue(forKey: article.articleID)
		}
		markArticles(Set(unread), statusKey: .read, flag: true) { [weak self] in
			self?.fetchAndDisplayArticles(animated: true)
		}
	}

	func markDisplayedArticlesOlderThan(days: Int) {
		guard let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) else {
			return
		}
		let targets = displayedArticlesFlat.filter { !$0.status.read && $0.logicalDatePublished < cutoff }
		guard !targets.isEmpty else {
			return
		}
		Haptics.notify(.success)
		for article in targets {
			sessionRetainedReadArticlesByID.removeValue(forKey: article.articleID)
		}
		markArticles(Set(targets), statusKey: .read, flag: true) { [weak self] in
			self?.fetchAndDisplayArticles(animated: true)
		}
	}

	func reloadFromPreferences() {
		configureCollectionViewLayout()
		rebuildVisibleSections(animated: true)
	}

	// MARK: - RillinkGestureParticipating

	func menuScreenForGlobalSwipe() -> ActionMenuScreen? {
		coordinator?.buildMenuScreen(for: .timeline(collection))
	}

	// MARK: - Collection View Setup

	private func makeLayout() -> UICollectionViewCompositionalLayout {
		let style = AppDefaults.articleListStyle
		let spacing = style == .standard ? DesignTokens.Layout.timelineStandardSpacing : DesignTokens.Layout.timelineCompactSpacing

		return UICollectionViewCompositionalLayout { [weak self] sectionIndex, env in
			guard let self else {
				return nil
			}
			let contentWidth = env.container.effectiveContentSize.width
			let horizontalInset = max(DesignTokens.Layout.timelineHorizontalInset, (contentWidth - DesignTokens.Layout.readableMaxWidth) * 0.5)
			let sections = self.dataSource?.snapshot().sectionIdentifiers ?? []
			let sectionKind = sectionIndex < sections.count ? sections[sectionIndex] : .pageHeader

			let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(84))
			let item = NSCollectionLayoutItem(layoutSize: itemSize)
			let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(84))
			let group = NSCollectionLayoutGroup.vertical(layoutSize: groupSize, subitems: [item])
			let section = NSCollectionLayoutSection(group: group)

			switch sectionKind {
			case .pageHeader:
				section.contentInsets = NSDirectionalEdgeInsets(top: 16, leading: horizontalInset, bottom: 8, trailing: horizontalInset)
			case .group(_, let title):
				section.interGroupSpacing = spacing
				let bottomPad: CGFloat = sectionIndex == sections.count - 1 ? 72 : 24
				section.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: horizontalInset, bottom: bottomPad, trailing: horizontalInset)
				if !title.isEmpty {
					let headerSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(30))
					let header = NSCollectionLayoutBoundarySupplementaryItem(
						layoutSize: headerSize,
						elementKind: UICollectionView.elementKindSectionHeader,
						alignment: .top
					)
					section.boundarySupplementaryItems = [header]
				}
			}
			return section
		}
	}

	private func configureCollectionViewLayout() {
		collectionView.setCollectionViewLayout(makeLayout(), animated: false)
	}

	private func configureCollectionView() {
		collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
		collectionView.translatesAutoresizingMaskIntoConstraints = false
		collectionView.backgroundColor = DesignTokens.Colors.surfaceCanvas
		collectionView.alwaysBounceVertical = true
		collectionView.showsVerticalScrollIndicator = false
		collectionView.delegate = self

		refreshControl.tintColor = DesignTokens.Colors.textMetadata
		refreshControl.addTarget(self, action: #selector(handlePullToRefresh), for: .valueChanged)
		collectionView.refreshControl = refreshControl

		collectionView.register(RillinkTimelinePageHeaderCell.self, forCellWithReuseIdentifier: RillinkTimelinePageHeaderCell.reuseIdentifier)
		collectionView.register(RillinkTimelineCell.self, forCellWithReuseIdentifier: RillinkTimelineCell.reuseIdentifier)
		collectionView.register(RillinkTimelineEmptyCell.self, forCellWithReuseIdentifier: RillinkTimelineEmptyCell.reuseIdentifier)
		collectionView.register(
			RillinkTimelineGroupHeaderView.self,
			forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
			withReuseIdentifier: RillinkTimelineGroupHeaderView.reuseIdentifier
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
			self.reloadVisibleCells()
		}
	}

	private func configureMultiSelectBar() {
		multiSelectBar.translatesAutoresizingMaskIntoConstraints = false
		multiSelectBar.configure(isTrash: collection.isTrash)
		multiSelectBar.onMarkRead = { [weak self] in self?.batchMarkSelectedRead() }
		multiSelectBar.onArchive = { [weak self] in self?.batchArchiveSelected() }
		multiSelectBar.onDeleteOrRestore = { [weak self] in self?.batchDeleteOrRestoreSelected() }
		multiSelectBar.onCancel = { [weak self] in self?.isMultiSelecting = false }

		view.addSubview(multiSelectBar)
		multiSelectBarBottomConstraint = multiSelectBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: 120)
		NSLayoutConstraint.activate([
			multiSelectBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
			multiSelectBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18),
			multiSelectBarBottomConstraint
		])
	}

	private func updateMultiSelectBarVisibility(animated: Bool) {
		multiSelectBarBottomConstraint.constant = isMultiSelecting ? -14 : 120
		multiSelectBar.updateCount(selectedArticleIDs.count)
		let updates = {
			self.view.layoutIfNeeded()
			self.multiSelectBar.alpha = self.isMultiSelecting ? 1 : 0
		}
		if animated && !Motion.reduceMotion {
			UIView.animate(withDuration: 0.26, delay: 0, usingSpringWithDamping: 0.88, initialSpringVelocity: 0.3, animations: updates)
		} else {
			updates()
		}
	}

	private func configureDataSource() {
		dataSource = UICollectionViewDiffableDataSource<SectionKind, RowKind>(collectionView: collectionView) { [weak self] collectionView, indexPath, row in
			guard let self else {
				return nil
			}
			switch row {
			case .header:
				let cell = collectionView.dequeueReusableCell(withReuseIdentifier: RillinkTimelinePageHeaderCell.reuseIdentifier, for: indexPath) as! RillinkTimelinePageHeaderCell
				cell.configure(title: self.collection.displayTitle, subtitle: self.buildSubtitleText())
				return cell

			case .emptyState:
				let cell = collectionView.dequeueReusableCell(withReuseIdentifier: RillinkTimelineEmptyCell.reuseIdentifier, for: indexPath) as! RillinkTimelineEmptyCell
				cell.configure(message: self.emptyStateMessage())
				return cell

			case .article(let articleID):
				let cell = collectionView.dequeueReusableCell(withReuseIdentifier: RillinkTimelineCell.reuseIdentifier, for: indexPath) as! RillinkTimelineCell
				if let article = self.articlesByID[articleID] {
					let style = AppDefaults.articleListStyle
					let includeSource: Bool = {
						if case .feed = self.collection {
							return false
						}
						return true
					}()
					var thumbImage: UIImage?
					var hasThumb = false
					if style == .standard,
					   let thumbURL = ArticleThumbnailFinder.shared.thumbnailURL(for: article, mode: .small) {
						hasThumb = true
						thumbImage = ThumbnailDownloader.shared.thumbnail(
							url: thumbURL,
							mode: .small,
							feedName: article.feed?.nameForDisplay,
							articleTitle: article.title
						)
					}
					cell.configure(
						article: article,
						style: style,
						includeSourceInMeta: includeSource,
						thumbnail: thumbImage,
						hasThumbnailURL: hasThumb,
						isMultiSelecting: self.isMultiSelecting,
						isArticleSelected: self.selectedArticleIDs.contains(articleID)
					)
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
				withReuseIdentifier: RillinkTimelineGroupHeaderView.reuseIdentifier,
				for: indexPath
			) as! RillinkTimelineGroupHeaderView
			let sections = self.dataSource.snapshot().sectionIdentifiers
			if indexPath.section < sections.count, case .group(_, let title) = sections[indexPath.section] {
				header.configure(title: title)
			}
			return header
		}
	}

	// MARK: - Notifications

	private func registerNotifications() {
		let center = NotificationCenter.default
		let reloadNames: [Notification.Name] = [
			.AccountDidDownloadArticles,
			.AccountDidDeleteArticles,
			.AccountRefreshDidFinish,
			.ChildrenDidChange,
			.appDidBecomeActive,
			.archiveStorageDidChange,
			.timelineGroupingDidChange,
			.articleListStyleDidChange,
			.accentColorDidChange
		]
		for name in reloadNames {
			center.addObserver(self, selector: #selector(scheduleFullFetch), name: name, object: nil)
		}
		center.addObserver(self, selector: #selector(handleStatusesDidChange(_:)), name: .StatusesDidChange, object: nil)
		center.addObserver(self, selector: #selector(handleThumbnailDidDownload(_:)), name: .thumbnailDidBecomeAvailable, object: nil)
		center.addObserver(self, selector: #selector(handleHideReadItemsDidChange), name: .hideReadItemsDidChange, object: nil)
	}

	@objc private func handleHideReadItemsDidChange() {
		sessionRetainedReadArticlesByID.removeAll()
		rebuildVisibleSections(animated: true)
	}

	@objc private func scheduleFullFetch() {
		reloadQueue.add(self, #selector(performScheduledFetch))
	}

	@objc private func performScheduledFetch() {
		configureCollectionViewLayout()
		fetchAndDisplayArticles(animated: true)
	}

	@objc private func handleStatusesDidChange(_ note: Notification) {
		guard let articleIDs = note.userInfo?[Account.UserInfoKey.articleIDs] as? Set<String> else {
			scheduleFullFetch()
			return
		}

		let statusKey = note.userInfo?[Account.UserInfoKey.statusKey] as? ArticleStatus.Key
		let statusFlag = note.userInfo?[Account.UserInfoKey.statusFlag] as? Bool

		// Keep articles that were already in this timeline visible after being marked read
		// (e.g. while reading or swiping through articles in Reader) until switching folders or reloading.
		if hidesReadArticlesInCurrentTimeline {
			for id in articleIDs {
				guard let article = articlesByID[id] else {
					continue
				}
				if article.status.read || (statusKey == .read && statusFlag == true) {
					sessionRetainedReadArticlesByID[id] = article
				} else if !article.status.read {
					sessionRetainedReadArticlesByID.removeValue(forKey: id)
				}
			}
		}

		let relevant = articleIDs.filter { articlesByID[$0] != nil }

		if statusKey == .read {
			if statusFlag == true {
				if !relevant.isEmpty {
					reconfigureArticleRows(Array(relevant))
				}
				return
			}
			if !relevant.isEmpty && relevant.count == articleIDs.count {
				reconfigureArticleRows(Array(relevant))
				return
			}
			scheduleFullFetch()
			return
		}

		if collection.isUnreadCollection || collection.isArchiveCollection || collection.isInboxCollection || isHidingReadItems {
			scheduleFullFetch()
			return
		}

		if !relevant.isEmpty && relevant.count == articleIDs.count {
			reconfigureArticleRows(Array(relevant))
		} else {
			scheduleFullFetch()
		}
	}

	@objc private func handleThumbnailDidDownload(_ note: Notification) {
		guard AppDefaults.articleListStyle == .standard,
			  let url = note.userInfo?[ThumbnailDownloader.urlKey] as? String else {
			return
		}
		for indexPath in collectionView.indexPathsForVisibleItems {
			guard case .article(let articleID) = dataSource.itemIdentifier(for: indexPath),
				  let article = articlesByID[articleID],
				  ArticleThumbnailFinder.shared.thumbnailURL(for: article, mode: .small) == url,
				  let cell = collectionView.cellForItem(at: indexPath) as? RillinkTimelineCell,
				  let image = ThumbnailDownloader.shared.thumbnail(
					url: url,
					mode: .small,
					feedName: article.feed?.nameForDisplay,
					articleTitle: article.title
				  ) else {
				continue
			}
			cell.updateThumbnail(image)
		}
	}

	// MARK: - Fetching, Filtering & Grouping

	func fetchAndDisplayArticles(animated: Bool) {
		Task { @MainActor [weak self] in
			guard let self else {
				return
			}
			var fetched = await self.fetchRawArticles()
			if self.collection.isUnreadCollection && !self.sessionRetainedReadArticlesByID.isEmpty {
				let survivingRetained = await self.fetchSurvivingRetainedArticles()
				self.sessionRetainedReadArticlesByID = Dictionary(uniqueKeysWithValues: survivingRetained.map { ($0.articleID, $0) })
				fetched.formUnion(survivingRetained)
			} else if !self.sessionRetainedReadArticlesByID.isEmpty {
				let fetchedIDs = Set(fetched.map(\.articleID))
				self.sessionRetainedReadArticlesByID = self.sessionRetainedReadArticlesByID.filter { fetchedIDs.contains($0.key) }
			}
			self.allFetchedArticles = Array(fetched)
			self.rebuildVisibleSections(animated: animated)
		}
	}

	private func fetchSurvivingRetainedArticles() async -> [Article] {
		let retainedByAccount = Dictionary(grouping: sessionRetainedReadArticlesByID.values, by: \.accountID)
		var surviving: [Article] = []
		for (accountID, articles) in retainedByAccount {
			guard let account = AccountManager.shared.existingAccount(accountID: accountID) else {
				continue
			}
			let ids = Set(articles.map(\.articleID))
			let refreshed = await account.fetchArticlesAsync(.articleIDs(ids))
			surviving.append(contentsOf: refreshed.filter { !$0.isTrashedArticle })
		}
		return surviving
	}

	private func fetchRawArticles() async -> Set<Article> {
		switch collection {
		case .system(let kind):
			return await kind.smartFeed.fetchArticlesAsync()
		case .folder(let folder):
			return await folder.fetchArticlesAsync()
		case .unfiledFeeds(let account):
			let feedIDs = Set(account.topLevelFeeds.filter { !$0.isSynthetic }.map(\.feedID))
			if feedIDs.isEmpty {
				return []
			}
			return await account.fetchArticlesAsync(.feedIDs(feedIDs))
		case .feed(let feed):
			return await feed.fetchArticlesAsync()
		}
	}

	private func rebuildVisibleSections(animated: Bool) {
		var filtered = allFetchedArticles

		// Exclude trashed articles from non-Trash views (Spec Section 3.2)
		if !collection.isTrash {
			filtered = filtered.filter { !$0.isTrashedArticle }
		}

		// Apply source filter (All / RSS / Inbox / Newsletter) for supported collections
		if collection.supportsSourceFilter {
			switch sourceFilter {
			case .all:
				break
			case .rss:
				filtered = filtered.filter { !$0.isSyntheticContent }
			case .inbox:
				filtered = filtered.filter { $0.isReadLaterArticle }
			case .newsletter:
				filtered = filtered.filter { $0.isNewsletterArticle }
			}
		}

		// Hide Read Items filter (not applicable to Trash or Unread which is already unread)
		if isHidingReadItems && !collection.isTrash && !collection.isUnreadCollection {
			filtered = filtered.filter { !$0.status.read || sessionRetainedReadArticlesByID[$0.articleID] != nil }
		}

		// Ordering (Spec Section 11.2)
		let ordering = AppDefaults.timelineOrderingMode
		filtered.sort { lhs, rhs in
			let lhsDate: Date
			let rhsDate: Date
			if ordering == .recentlyArchived && collection.isArchiveCollection {
				lhsDate = ArchiveStorage.shared.archivedDate(for: lhs) ?? lhs.logicalDatePublished
				rhsDate = ArchiveStorage.shared.archivedDate(for: rhs) ?? rhs.logicalDatePublished
			} else {
				lhsDate = lhs.logicalDatePublished
				rhsDate = rhs.logicalDatePublished
			}
			if lhsDate == rhsDate {
				return lhs.articleID > rhs.articleID
			}
			return ordering == .oldestFirst ? (lhsDate < rhsDate) : (lhsDate > rhsDate)
		}

		displayedArticlesFlat = filtered
		articlesByID = Dictionary(uniqueKeysWithValues: filtered.map { ($0.articleID, $0) })

		var snapshot = NSDiffableDataSourceSnapshot<SectionKind, RowKind>()
		snapshot.appendSections([.pageHeader])
		snapshot.appendItems([.header], toSection: .pageHeader)

		if filtered.isEmpty {
			let emptySection = SectionKind.group(id: "empty", title: "")
			snapshot.appendSections([emptySection])
			snapshot.appendItems([.emptyState], toSection: emptySection)
		} else {
			let grouping = AppDefaults.timelineGroupingMode
			switch grouping {
			case .none:
				let section = SectionKind.group(id: "all", title: "")
				snapshot.appendSections([section])
				snapshot.appendItems(filtered.map { .article($0.articleID) }, toSection: section)

			case .bySource:
				var bucketOrder: [String] = []
				var buckets: [String: [Article]] = [:]
				for article in filtered {
					let key = RillinkArticleMetadataFormatter.sourceDisplayName(for: article)
					let title = key.isEmpty ? NSLocalizedString("Other", comment: "Other source group") : key
					if buckets[title] == nil {
						bucketOrder.append(title)
						buckets[title] = []
					}
					buckets[title]?.append(article)
				}
				for title in bucketOrder {
					let section = SectionKind.group(id: "src:\(title)", title: title)
					snapshot.appendSections([section])
					snapshot.appendItems((buckets[title] ?? []).map { .article($0.articleID) }, toSection: section)
				}

			case .byDate:
				var bucketOrder: [(id: String, title: String)] = []
				var buckets: [String: [Article]] = [:]
				let calendar = Calendar.current
				let now = Date()
				for article in filtered {
					let date = (ordering == .recentlyArchived && collection.isArchiveCollection)
						? (ArchiveStorage.shared.archivedDate(for: article) ?? article.logicalDatePublished)
						: article.logicalDatePublished
					let bucket = dateBucket(for: date, now: now, calendar: calendar)
					if buckets[bucket.id] == nil {
						bucketOrder.append(bucket)
						buckets[bucket.id] = []
					}
					buckets[bucket.id]?.append(article)
				}
				for bucket in bucketOrder {
					let section = SectionKind.group(id: bucket.id, title: bucket.title)
					snapshot.appendSections([section])
					snapshot.appendItems((buckets[bucket.id] ?? []).map { .article($0.articleID) }, toSection: section)
				}
			}
		}

		let previousSnapshot = dataSource.snapshot()
		var toReconfigure: [RowKind] = []
		if previousSnapshot.indexOfItem(.header) != nil {
			toReconfigure.append(.header)
		}
		if previousSnapshot.indexOfItem(.emptyState) != nil && snapshot.indexOfItem(.emptyState) != nil {
			toReconfigure.append(.emptyState)
		}
		for articleID in sessionRetainedReadArticlesByID.keys {
			let row = RowKind.article(articleID)
			if previousSnapshot.indexOfItem(row) != nil && snapshot.indexOfItem(row) != nil {
				toReconfigure.append(row)
			}
		}
		if !toReconfigure.isEmpty {
			snapshot.reconfigureItems(toReconfigure)
		}

		dataSource.apply(snapshot, animatingDifferences: animated && !Motion.reduceMotion)
	}

	private func dateBucket(for date: Date, now: Date, calendar: Calendar) -> (id: String, title: String) {
		if calendar.isDateInToday(date) {
			return ("today", NSLocalizedString("Today", comment: "Timeline Today group"))
		}
		if calendar.isDateInYesterday(date) {
			return ("yesterday", NSLocalizedString("Yesterday", comment: "Timeline Yesterday group"))
		}
		if let weekAgo = calendar.date(byAdding: .day, value: -7, to: now), date >= weekAgo {
			return ("this_week", NSLocalizedString("This Week", comment: "Timeline This Week group"))
		}
		let comps = calendar.dateComponents([.year, .month], from: date)
		let id = "month_\(comps.year ?? 0)_\(comps.month ?? 0)"
		let formatter = DateFormatter()
		formatter.dateFormat = (comps.year == calendar.component(.year, from: now)) ? "MMMM" : "MMMM yyyy"
		return (id, formatter.string(from: date))
	}

	private func buildSubtitleText() -> String {
		if collection.isArchiveCollection {
			let count = displayedArticlesFlat.count
			let fmt = count == 1
				? NSLocalizedString("%d saved article", comment: "Single archived article count")
				: NSLocalizedString("%d saved articles", comment: "Multiple archived articles count")
			return String(format: fmt, count)
		}
		if collection.isTrash {
			let count = displayedArticlesFlat.count
			let retention = TrashRetentionManager.shared.retentionPeriod.displayName
			if TrashRetentionManager.shared.retentionPeriod == .never {
				return String(format: NSLocalizedString("%d items in Trash", comment: "Trash count"), count)
			}
			return String(format: NSLocalizedString("%d items · Auto-clears after %@", comment: "Trash retention subtitle"), count, retention)
		}

		var parts: [String] = []
		if collection.supportsSourceFilter && sourceFilter != .all {
			parts.append(sourceFilter.title)
		}
		let unreadCount = displayedArticlesFlat.filter { !$0.status.read }.count
		if isHidingReadItems || collection.isUnreadCollection {
			let fmt = unreadCount == 1
				? NSLocalizedString("%d unread article", comment: "Single unread count")
				: NSLocalizedString("%d unread articles", comment: "Multiple unread count")
			parts.append(String(format: fmt, unreadCount))
		} else {
			let total = displayedArticlesFlat.count
			if unreadCount > 0 {
				parts.append(String(format: NSLocalizedString("%d articles · %d unread", comment: "Article and unread count"), total, unreadCount))
			} else {
				let fmt = total == 1
					? NSLocalizedString("%d article", comment: "Single article count")
					: NSLocalizedString("%d articles", comment: "Multiple article count")
				parts.append(String(format: fmt, total))
			}
		}
		return parts.joined(separator: " · ")
	}

	private func emptyStateMessage() -> String {
		if collection.isTrash {
			return NSLocalizedString("Trash is empty.", comment: "Empty trash")
		}
		if collection.isArchiveCollection {
			return NSLocalizedString("No archived articles yet.\nArchive any article to save it offline forever.", comment: "Empty archive")
		}
		if collection.isUnreadCollection || isHidingReadItems {
			return NSLocalizedString("All caught up.", comment: "All caught up empty state")
		}
		if case .system(.inbox) = collection {
			return NSLocalizedString("No saved links yet.\nSwipe left and choose Save a Link, or share from Safari.", comment: "Empty inbox")
		}
		return NSLocalizedString("No articles here yet.", comment: "Generic empty timeline")
	}

	private func reconfigureArticleRows(_ articleIDs: [String]) {
		var snapshot = dataSource.snapshot()
		let rows: [RowKind] = articleIDs.compactMap { id in
			let row = RowKind.article(id)
			return snapshot.indexOfItem(row) != nil ? row : nil
		}
		var toReconfigure = rows
		if snapshot.indexOfItem(.header) != nil {
			toReconfigure.append(.header)
		}
		guard !toReconfigure.isEmpty else {
			return
		}
		snapshot.reconfigureItems(toReconfigure)
		dataSource.apply(snapshot, animatingDifferences: false)
	}

	private func reloadVisibleCells() {
		let visible = collectionView.indexPathsForVisibleItems.compactMap { dataSource.itemIdentifier(for: $0) }
		guard !visible.isEmpty else {
			return
		}
		var snapshot = dataSource.snapshot()
		let valid = visible.filter { snapshot.indexOfItem($0) != nil }
		if !valid.isEmpty {
			snapshot.reconfigureItems(valid)
			dataSource.apply(snapshot, animatingDifferences: false)
		}
	}

	// MARK: - Actions & Gestures

	@objc private func handlePullToRefresh() {
		Haptics.impact(.light)
		sessionRetainedReadArticlesByID.removeAll()
		coordinator?.refreshAllSources { [weak self] in
			self?.refreshControl.endRefreshing()
			self?.fetchAndDisplayArticles(animated: true)
		}
	}

	@objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
		coordinator?.handleContextMenuLongPress(gesture) { [weak self] in
			guard let self, !self.isMultiSelecting else {
				return nil
			}
			let point = gesture.location(in: self.collectionView)
			guard let indexPath = self.collectionView.indexPathForItem(at: point),
				  case .article(let articleID) = self.dataSource.itemIdentifier(for: indexPath),
				  let article = self.articlesByID[articleID] else {
				return nil
			}
			if let cell = self.collectionView.cellForItem(at: indexPath) as? RillinkTimelineCell {
				cell.flashLongPressHighlight()
			}
			return .article(article, isInTrash: self.collection.isTrash)
		}
	}

	// MARK: - Multi-Select Batch Actions

	private func selectedArticles() -> [Article] {
		selectedArticleIDs.compactMap { articlesByID[$0] }
	}

	private func batchMarkSelectedRead() {
		let targets = selectedArticles()
		guard !targets.isEmpty else {
			return
		}
		let anyUnread = targets.contains { !$0.status.read }
		Haptics.notify(.success)
		if anyUnread {
			for article in targets {
				sessionRetainedReadArticlesByID.removeValue(forKey: article.articleID)
			}
		}
		markArticles(Set(targets), statusKey: .read, flag: anyUnread) { [weak self] in
			self?.isMultiSelecting = false
			self?.fetchAndDisplayArticles(animated: true)
		}
	}

	private func batchArchiveSelected() {
		let targets = selectedArticles()
		guard !targets.isEmpty else {
			return
		}
		let anyUnarchived = targets.contains { !$0.status.starred }
		Haptics.notify(.success)
		markArticles(Set(targets), statusKey: .starred, flag: anyUnarchived) { [weak self] in
			self?.isMultiSelecting = false
			self?.fetchAndDisplayArticles(animated: true)
		}
	}

	private func batchDeleteOrRestoreSelected() {
		let targets = selectedArticles()
		guard !targets.isEmpty else {
			return
		}
		Task { @MainActor [weak self] in
			guard let self else {
				return
			}
			if self.collection.isTrash {
				try? await TrashRetentionManager.shared.restoreFromTrash(targets)
			} else {
				try? await TrashRetentionManager.shared.moveToTrash(targets)
			}
			Haptics.notify(.success)
			self.isMultiSelecting = false
			self.fetchAndDisplayArticles(animated: true)
		}
	}
}

// MARK: - UICollectionViewDelegate

extension RillinkTimelineViewController: UICollectionViewDelegate {

	func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
		collectionView.deselectItem(at: indexPath, animated: true)
		guard case .article(let articleID) = dataSource.itemIdentifier(for: indexPath),
			  let article = articlesByID[articleID] else {
			return
		}

		if isMultiSelecting {
			Haptics.selection()
			if selectedArticleIDs.contains(articleID) {
				selectedArticleIDs.remove(articleID)
			} else {
				selectedArticleIDs.insert(articleID)
			}
			multiSelectBar.updateCount(selectedArticleIDs.count)
			reconfigureArticleRows([articleID])
			return
		}

		// Create a fixed ReadingSession snapshot before opening Reader (Spec Section 6.3).
		let session = ReadingSession(articles: displayedArticlesFlat, startingAt: article, isTrash: collection.isTrash)
		if hidesReadArticlesInCurrentTimeline {
			sessionRetainedReadArticlesByID[article.articleID] = article
		}
		coordinator?.openReader(session: session)
	}
}

// MARK: - Page Header, Group Header, Empty Cell, Multi-Select Bar

@MainActor private final class RillinkTimelinePageHeaderCell: UICollectionViewCell {

	static let reuseIdentifier = "RillinkTimelinePageHeaderCell"
	private let titleLabel = UILabel()
	private let subtitleLabel = UILabel()

	override init(frame: CGRect) {
		super.init(frame: frame)
		let stack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
		stack.axis = .vertical
		stack.spacing = 6
		stack.translatesAutoresizingMaskIntoConstraints = false
		contentView.addSubview(stack)

		titleLabel.font = DesignTokens.Typography.timelinePageTitle
		titleLabel.textColor = DesignTokens.Colors.textPrimary
		titleLabel.numberOfLines = 2
		titleLabel.adjustsFontForContentSizeCategory = true

		subtitleLabel.font = DesignTokens.Typography.timelineSubtitle
		subtitleLabel.textColor = DesignTokens.Colors.textMetadata
		subtitleLabel.numberOfLines = 1
		subtitleLabel.adjustsFontForContentSizeCategory = true

		NSLayoutConstraint.activate([
			stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
			stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
			stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
			stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8)
		])
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	func configure(title: String, subtitle: String) {
		titleLabel.text = title
		subtitleLabel.text = subtitle
		subtitleLabel.isHidden = subtitle.isEmpty
	}
}

@MainActor private final class RillinkTimelineGroupHeaderView: UICollectionReusableView {

	static let reuseIdentifier = "RillinkTimelineGroupHeaderView"
	private let label = UILabel()

	override init(frame: CGRect) {
		super.init(frame: frame)
		label.translatesAutoresizingMaskIntoConstraints = false
		label.adjustsFontForContentSizeCategory = true
		addSubview(label)
		NSLayoutConstraint.activate([
			label.topAnchor.constraint(equalTo: topAnchor, constant: 10),
			label.leadingAnchor.constraint(equalTo: leadingAnchor),
			label.trailingAnchor.constraint(equalTo: trailingAnchor),
			label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4)
		])
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	func configure(title: String) {
		label.attributedText = NSAttributedString(
			string: title.uppercased(),
			attributes: [
				.kern: DesignTokens.Layout.sectionHeaderTracking,
				.font: DesignTokens.Typography.timelineSectionHeader,
				.foregroundColor: DesignTokens.Colors.textMetadata
			]
		)
	}
}

@MainActor private final class RillinkTimelineEmptyCell: UICollectionViewCell {

	static let reuseIdentifier = "RillinkTimelineEmptyCell"
	private let label = UILabel()

	override init(frame: CGRect) {
		super.init(frame: frame)
		label.translatesAutoresizingMaskIntoConstraints = false
		label.font = DesignTokens.Typography.homeItem
		label.textColor = DesignTokens.Colors.textMetadata
		label.numberOfLines = 0
		label.textAlignment = .left
		contentView.addSubview(label)
		NSLayoutConstraint.activate([
			label.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 48),
			label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
			label.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
			label.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -48)
		])
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	func configure(message: String) {
		label.text = message
	}
}

@MainActor private final class RillinkMultiSelectBarView: UIView {

	var onMarkRead: (() -> Void)?
	var onArchive: (() -> Void)?
	var onDeleteOrRestore: (() -> Void)?
	var onCancel: (() -> Void)?

	private let countLabel = UILabel()
	private let readButton = UIButton(type: .system)
	private let archiveButton = UIButton(type: .system)
	private let trashButton = UIButton(type: .system)
	private let doneButton = UIButton(type: .system)

	override init(frame: CGRect) {
		super.init(frame: frame)
		setup()
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	private func setup() {
		alpha = 0
		backgroundColor = DesignTokens.Colors.surfaceMenuRow
		layer.cornerRadius = 14
		layer.borderWidth = 0.5
		layer.borderColor = DesignTokens.Colors.borderHairline.cgColor
		layer.shadowColor = UIColor.black.cgColor
		layer.shadowOpacity = 0.12
		layer.shadowRadius = 14
		layer.shadowOffset = CGSize(width: 0, height: 4)

		countLabel.font = DesignTokens.Typography.homeCount
		countLabel.textColor = DesignTokens.Colors.textSecondary

		let cfg = UIImage.SymbolConfiguration(pointSize: 17, weight: .regular)
		readButton.setImage(UIImage(systemName: "checkmark.circle", withConfiguration: cfg), for: .normal)
		readButton.tintColor = DesignTokens.Colors.textPrimary
		readButton.addTarget(self, action: #selector(didTapRead), for: .touchUpInside)

		archiveButton.setImage(UIImage(systemName: "archivebox", withConfiguration: cfg), for: .normal)
		archiveButton.tintColor = DesignTokens.Colors.semanticArchive
		archiveButton.addTarget(self, action: #selector(didTapArchive), for: .touchUpInside)

		trashButton.setImage(UIImage(systemName: "trash", withConfiguration: cfg), for: .normal)
		trashButton.tintColor = DesignTokens.Colors.destructive
		trashButton.addTarget(self, action: #selector(didTapTrash), for: .touchUpInside)

		doneButton.setTitle(NSLocalizedString("Done", comment: "Done multi-select"), for: .normal)
		doneButton.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
		doneButton.tintColor = DesignTokens.Colors.accentAction
		doneButton.addTarget(self, action: #selector(didTapDone), for: .touchUpInside)

		let spacer = UIView()
		let stack = UIStackView(arrangedSubviews: [countLabel, spacer, readButton, archiveButton, trashButton, doneButton])
		stack.axis = .horizontal
		stack.alignment = .center
		stack.spacing = 18
		stack.translatesAutoresizingMaskIntoConstraints = false
		addSubview(stack)

		NSLayoutConstraint.activate([
			heightAnchor.constraint(equalToConstant: 52),
			stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
			stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
			stack.centerYAnchor.constraint(equalTo: centerYAnchor)
		])
	}

	func configure(isTrash: Bool) {
		readButton.isHidden = isTrash
		archiveButton.isHidden = isTrash
		let cfg = UIImage.SymbolConfiguration(pointSize: 17, weight: .regular)
		if isTrash {
			trashButton.setImage(UIImage(systemName: "arrow.uturn.backward", withConfiguration: cfg), for: .normal)
			trashButton.tintColor = DesignTokens.Colors.accentAction
		} else {
			trashButton.setImage(UIImage(systemName: "trash", withConfiguration: cfg), for: .normal)
			trashButton.tintColor = DesignTokens.Colors.destructive
		}
	}

	func updateCount(_ count: Int) {
		countLabel.text = String(format: NSLocalizedString("%d selected", comment: "Multi-select count"), count)
		let enabled = count > 0
		readButton.isEnabled = enabled
		archiveButton.isEnabled = enabled
		trashButton.isEnabled = enabled
	}

	@objc private func didTapRead() { onMarkRead?() }
	@objc private func didTapArchive() { onArchive?() }
	@objc private func didTapTrash() { onDeleteOrRestore?() }
	@objc private func didTapDone() { onCancel?() }
}
