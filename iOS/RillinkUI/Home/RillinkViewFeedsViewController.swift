//
//  RillinkViewFeedsViewController.swift
//  Rillink-iOS
//
//  Auxiliary View Feeds screen for browsing & managing feeds inside a folder (Spec Section 4.4).
//

import UIKit
import Account
import Articles
import Images
import RSCore

@MainActor final class RillinkViewFeedsViewController: UIViewController, RillinkGestureParticipating {

	weak var coordinator: RillinkAppCoordinator?
	private let folder: Folder

	private var collectionView: UICollectionView!
	private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
	private var feedsByID: [String: Feed] = [:]
	private let refreshControl = UIRefreshControl()

	init(folder: Folder) {
		self.folder = folder
		super.init(nibName: nil, bundle: nil)
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	override func viewDidLoad() {
		super.viewDidLoad()
		view.backgroundColor = DesignTokens.Colors.surfaceCanvas
		configureCollectionView()
		configureDataSource()
		registerNotifications()
		reloadFeeds(animated: false)
	}

	override func viewWillAppear(_ animated: Bool) {
		super.viewWillAppear(animated)
		navigationController?.setNavigationBarHidden(true, animated: animated)
		navigationController?.setToolbarHidden(true, animated: animated)
		reloadFeeds(animated: false)
	}

	func menuScreenForGlobalSwipe() -> ActionMenuScreen? {
		coordinator?.buildMenuScreen(for: .viewFeeds(folder))
	}

	private func configureCollectionView() {
		let layout = UICollectionViewCompositionalLayout { _, env in
			let contentWidth = env.container.effectiveContentSize.width
			let horizontalInset = max(DesignTokens.Layout.timelineHorizontalInset, (contentWidth - DesignTokens.Layout.readableMaxWidth) * 0.5)

			let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(62))
			let item = NSCollectionLayoutItem(layoutSize: itemSize)
			let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(62))
			let group = NSCollectionLayoutGroup.vertical(layoutSize: groupSize, subitems: [item])
			let section = NSCollectionLayoutSection(group: group)
			section.interGroupSpacing = 6
			section.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: horizontalInset, bottom: 48, trailing: horizontalInset)

			let headerSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(84))
			let header = NSCollectionLayoutBoundarySupplementaryItem(
				layoutSize: headerSize,
				elementKind: UICollectionView.elementKindSectionHeader,
				alignment: .top
			)
			section.boundarySupplementaryItems = [header]
			return section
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

		collectionView.register(RillinkFeedRowCell.self, forCellWithReuseIdentifier: RillinkFeedRowCell.reuseIdentifier)
		collectionView.register(
			RillinkViewFeedsHeaderView.self,
			forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
			withReuseIdentifier: RillinkViewFeedsHeaderView.reuseIdentifier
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

		registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
			self.view.backgroundColor = DesignTokens.Colors.surfaceCanvas
			self.collectionView.backgroundColor = DesignTokens.Colors.surfaceCanvas
		}
	}

	private func configureDataSource() {
		dataSource = UICollectionViewDiffableDataSource<Int, String>(collectionView: collectionView) { [weak self] collectionView, indexPath, feedID in
			guard let self, let feed = self.feedsByID[feedID] else {
				return nil
			}
			let cell = collectionView.dequeueReusableCell(withReuseIdentifier: RillinkFeedRowCell.reuseIdentifier, for: indexPath) as! RillinkFeedRowCell
			let icon = IconImageCache.shared.imageForFeed(feed)
			let count = AppDefaults.unreadCountDisplay == .hidden ? 0 : feed.unreadCount
			cell.configure(feed: feed, iconImage: icon, unreadCount: count)
			return cell
		}

		dataSource.supplementaryViewProvider = { [weak self] collectionView, kind, indexPath in
			guard let self, kind == UICollectionView.elementKindSectionHeader else {
				return UICollectionReusableView()
			}
			let header = collectionView.dequeueReusableSupplementaryView(
				ofKind: kind,
				withReuseIdentifier: RillinkViewFeedsHeaderView.reuseIdentifier,
				for: indexPath
			) as! RillinkViewFeedsHeaderView
			header.configure(folderName: self.folder.nameForDisplay, subscriptionCount: self.feedsByID.count)
			return header
		}
	}

	private func registerNotifications() {
		let center = NotificationCenter.default
		for name: Notification.Name in [.UnreadCountDidChange, .ChildrenDidChange, .DisplayNameDidChange, .feedIconImageDidChange] {
			center.addObserver(self, selector: #selector(handleNotification), name: name, object: nil)
		}
	}

	@objc private func handleNotification() {
		reloadFeeds(animated: true)
	}

	func reloadFeeds(animated: Bool) {
		let sortedFeeds = Array(folder.topLevelFeeds)
			.filter { !$0.isSynthetic }
			.sorted { $0.nameForDisplay.localizedStandardCompare($1.nameForDisplay) == .orderedAscending }

		IconImageCache.shared.prefetchImagesForFeeds(sortedFeeds)

		feedsByID.removeAll()
		var ids: [String] = []
		for feed in sortedFeeds {
			feedsByID[feed.feedID] = feed
			ids.append(feed.feedID)
		}

		var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
		snapshot.appendSections([0])
		snapshot.appendItems(ids, toSection: 0)

		let previousSnapshot = dataSource.snapshot()
		let existingIDs = ids.filter { previousSnapshot.indexOfItem($0) != nil }
		if !existingIDs.isEmpty {
			snapshot.reconfigureItems(existingIDs)
		}

		dataSource.apply(snapshot, animatingDifferences: animated && !Motion.reduceMotion) { [weak self] in
			guard let self else {
				return
			}
			if let header = self.collectionView.supplementaryView(
				forElementKind: UICollectionView.elementKindSectionHeader,
				at: IndexPath(item: 0, section: 0)
			) as? RillinkViewFeedsHeaderView {
				header.configure(folderName: self.folder.nameForDisplay, subscriptionCount: ids.count)
			}
		}
	}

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
				  let feedID = self.dataSource.itemIdentifier(for: indexPath),
				  let feed = self.feedsByID[feedID] else {
				return nil
			}
			return .feed(feed)
		}
	}
}

extension RillinkViewFeedsViewController: UICollectionViewDelegate {

	func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
		collectionView.deselectItem(at: indexPath, animated: true)
		guard let feedID = dataSource.itemIdentifier(for: indexPath),
			  let feed = feedsByID[feedID] else {
			return
		}
		coordinator?.openCollection(.feed(feed))
	}
}

// MARK: - View Feeds Header & Cell

@MainActor private final class RillinkViewFeedsHeaderView: UICollectionReusableView {

	static let reuseIdentifier = "RillinkViewFeedsHeaderView"
	private let titleLabel = UILabel()
	private let countLabel = UILabel()

	override init(frame: CGRect) {
		super.init(frame: frame)
		let stack = UIStackView(arrangedSubviews: [titleLabel, countLabel])
		stack.axis = .vertical
		stack.spacing = 6
		stack.translatesAutoresizingMaskIntoConstraints = false
		addSubview(stack)

		titleLabel.font = DesignTokens.Typography.timelinePageTitle
		titleLabel.textColor = DesignTokens.Colors.textPrimary
		titleLabel.numberOfLines = 2
		titleLabel.adjustsFontForContentSizeCategory = true

		countLabel.adjustsFontForContentSizeCategory = true

		NSLayoutConstraint.activate([
			stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
			stack.leadingAnchor.constraint(equalTo: leadingAnchor),
			stack.trailingAnchor.constraint(equalTo: trailingAnchor),
			stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14)
		])
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	func configure(folderName: String, subscriptionCount: Int) {
		titleLabel.text = folderName
		let format = subscriptionCount == 1
			? NSLocalizedString("%d SUBSCRIPTION", comment: "Single subscription count")
			: NSLocalizedString("%d SUBSCRIPTIONS", comment: "Multiple subscriptions count")
		countLabel.attributedText = NSAttributedString(
			string: String(format: format, subscriptionCount),
			attributes: [
				.kern: DesignTokens.Layout.sectionHeaderTracking,
				.font: DesignTokens.Typography.homeSectionHeader,
				.foregroundColor: DesignTokens.Colors.textMetadata
			]
		)
	}
}

@MainActor private final class RillinkFeedRowCell: UICollectionViewCell {

	static let reuseIdentifier = "RillinkFeedRowCell"

	private let highlightView = UIView()
	private let avatarContainer = UIView()
	private let avatarImageView = UIImageView()
	private let monogramLabel = UILabel()
	private let titleLabel = UILabel()
	private let domainLabel = UILabel()
	private let countLabel = UILabel()

	override init(frame: CGRect) {
		super.init(frame: frame)
		setup()
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	private func setup() {
		highlightView.translatesAutoresizingMaskIntoConstraints = false
		highlightView.layer.cornerRadius = 10
		contentView.addSubview(highlightView)

		avatarContainer.translatesAutoresizingMaskIntoConstraints = false
		avatarContainer.backgroundColor = DesignTokens.Colors.surfaceSecondary
		avatarContainer.layer.cornerRadius = 7
		avatarContainer.clipsToBounds = true
		contentView.addSubview(avatarContainer)

		avatarImageView.translatesAutoresizingMaskIntoConstraints = false
		avatarImageView.contentMode = .scaleAspectFill
		avatarContainer.addSubview(avatarImageView)

		monogramLabel.translatesAutoresizingMaskIntoConstraints = false
		monogramLabel.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
		monogramLabel.textColor = DesignTokens.Colors.textSecondary
		monogramLabel.textAlignment = .center
		avatarContainer.addSubview(monogramLabel)

		titleLabel.font = DesignTokens.Typography.timelineTitleCompact
		titleLabel.textColor = DesignTokens.Colors.textPrimary
		titleLabel.lineBreakMode = .byTruncatingTail
		titleLabel.adjustsFontForContentSizeCategory = true

		domainLabel.font = DesignTokens.Typography.timelineMeta
		domainLabel.textColor = DesignTokens.Colors.textMetadata
		domainLabel.lineBreakMode = .byTruncatingTail
		domainLabel.adjustsFontForContentSizeCategory = true

		let textStack = UIStackView(arrangedSubviews: [titleLabel, domainLabel])
		textStack.axis = .vertical
		textStack.spacing = 2
		textStack.translatesAutoresizingMaskIntoConstraints = false
		contentView.addSubview(textStack)

		countLabel.translatesAutoresizingMaskIntoConstraints = false
		countLabel.font = DesignTokens.Typography.homeCount
		countLabel.textColor = DesignTokens.Colors.textMetadata
		countLabel.textAlignment = .right
		countLabel.setContentHuggingPriority(.required, for: .horizontal)
		countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
		contentView.addSubview(countLabel)

		NSLayoutConstraint.activate([
			contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 56),

			highlightView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 2),
			highlightView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -2),
			highlightView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: -10),
			highlightView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: 10),

			avatarContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
			avatarContainer.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
			avatarContainer.widthAnchor.constraint(equalToConstant: 30),
			avatarContainer.heightAnchor.constraint(equalToConstant: 30),

			avatarImageView.topAnchor.constraint(equalTo: avatarContainer.topAnchor),
			avatarImageView.bottomAnchor.constraint(equalTo: avatarContainer.bottomAnchor),
			avatarImageView.leadingAnchor.constraint(equalTo: avatarContainer.leadingAnchor),
			avatarImageView.trailingAnchor.constraint(equalTo: avatarContainer.trailingAnchor),

			monogramLabel.centerXAnchor.constraint(equalTo: avatarContainer.centerXAnchor),
			monogramLabel.centerYAnchor.constraint(equalTo: avatarContainer.centerYAnchor),

			textStack.leadingAnchor.constraint(equalTo: avatarContainer.trailingAnchor, constant: 12),
			textStack.trailingAnchor.constraint(lessThanOrEqualTo: countLabel.leadingAnchor, constant: -12),
			textStack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
			textStack.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 8),
			textStack.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -8),

			countLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
			countLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)
		])
	}

	func configure(feed: Feed, iconImage: IconImage?, unreadCount: Int) {
		titleLabel.text = feed.nameForDisplay
		let rawURL = feed.homePageURL ?? feed.url
		let host = URL(string: rawURL)?.host?.replacingOccurrences(of: "www.", with: "") ?? rawURL
		domainLabel.text = host
		domainLabel.isHidden = host.isEmpty

		if let img = iconImage?.image, !iconImage!.isSymbol {
			avatarImageView.image = img
			avatarImageView.isHidden = false
			monogramLabel.isHidden = true
		} else {
			avatarImageView.image = nil
			avatarImageView.isHidden = true
			monogramLabel.isHidden = false
			monogramLabel.text = String(feed.nameForDisplay.prefix(1)).uppercased()
		}

		if unreadCount > 0 {
			countLabel.isHidden = false
			countLabel.text = "\(unreadCount)"
		} else {
			countLabel.isHidden = true
			countLabel.text = nil
		}
	}

	override var isHighlighted: Bool {
		didSet {
			let bg: UIColor = isHighlighted ? DesignTokens.Colors.surfaceHighlight : .clear
			UIView.animate(withDuration: 0.12) {
				self.highlightView.backgroundColor = bg
			}
		}
	}
}
