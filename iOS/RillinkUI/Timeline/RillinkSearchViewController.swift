//
//  RillinkSearchViewController.swift
//  Rillink-iOS
//
//  Clean modal Search screen for Global Search (articles, folders, feeds) and Scoped Collection Search
//  (Spec Sections 10 & 11).
//

import UIKit
import Account
import Articles

@MainActor final class RillinkSearchViewController: UIViewController {

	enum Scope {
		case global
		case collection(title: String, articles: [Article], isTrash: Bool)
	}

	private let scope: Scope
	private let onSelectArticle: (Article, [Article], Bool) -> Void
	private let onSelectFolder: ((Folder) -> Void)?
	private let onSelectFeed: ((Feed) -> Void)?

	private let searchField = UITextField()
	private let cancelButton = UIButton(type: .system)
	private let tableView = UITableView(frame: .zero, style: .plain)

	private var matchingFolders: [Folder] = []
	private var matchingFeeds: [Feed] = []
	private var matchingArticles: [Article] = []
	private var searchTask: Task<Void, Never>?

	init(
		scope: Scope,
		onSelectArticle: @escaping (Article, [Article], Bool) -> Void,
		onSelectFolder: ((Folder) -> Void)? = nil,
		onSelectFeed: ((Feed) -> Void)? = nil
	) {
		self.scope = scope
		self.onSelectArticle = onSelectArticle
		self.onSelectFolder = onSelectFolder
		self.onSelectFeed = onSelectFeed
		super.init(nibName: nil, bundle: nil)
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	override func viewDidLoad() {
		super.viewDidLoad()
		view.backgroundColor = DesignTokens.Colors.surfaceCanvas
		setupUI()
	}

	override func viewDidAppear(_ animated: Bool) {
		super.viewDidAppear(animated)
		searchField.becomeFirstResponder()
	}

	private func setupUI() {
		let topBar = UIView()
		topBar.translatesAutoresizingMaskIntoConstraints = false
		view.addSubview(topBar)

		searchField.translatesAutoresizingMaskIntoConstraints = false
		searchField.backgroundColor = DesignTokens.Colors.surfaceSecondary
		searchField.layer.cornerRadius = 10
		searchField.font = DesignTokens.Typography.homeItem
		searchField.textColor = DesignTokens.Colors.textPrimary
		searchField.tintColor = DesignTokens.Colors.accentAction
		searchField.clearButtonMode = .whileEditing
		searchField.returnKeyType = .search
		searchField.autocorrectionType = .no
		searchField.delegate = self
		searchField.addTarget(self, action: #selector(queryDidChange), for: .editingChanged)

		let iconView = UIImageView(image: UIImage(systemName: "magnifyingglass"))
		iconView.tintColor = DesignTokens.Colors.textMetadata
		iconView.contentMode = .scaleAspectFit
		let leftContainer = UIView(frame: CGRect(x: 0, y: 0, width: 34, height: 36))
		iconView.frame = CGRect(x: 10, y: 9, width: 18, height: 18)
		leftContainer.addSubview(iconView)
		searchField.leftView = leftContainer
		searchField.leftViewMode = .always

		switch scope {
		case .global:
			searchField.placeholder = NSLocalizedString("Search articles, folders, feeds…", comment: "Global search placeholder")
		case .collection(let title, _, _):
			searchField.placeholder = String(format: NSLocalizedString("Search in %@…", comment: "Scoped search placeholder"), title)
		}

		cancelButton.translatesAutoresizingMaskIntoConstraints = false
		cancelButton.setTitle(NSLocalizedString("Cancel", comment: "Cancel search"), for: .normal)
		cancelButton.titleLabel?.font = UIFont.systemFont(ofSize: 16, weight: .regular)
		cancelButton.tintColor = DesignTokens.Colors.accentAction
		cancelButton.addTarget(self, action: #selector(didTapCancel), for: .touchUpInside)

		topBar.addSubview(searchField)
		topBar.addSubview(cancelButton)

		tableView.translatesAutoresizingMaskIntoConstraints = false
		tableView.backgroundColor = DesignTokens.Colors.surfaceCanvas
		tableView.separatorStyle = .none
		tableView.keyboardDismissMode = .onDrag
		tableView.dataSource = self
		tableView.delegate = self
		view.addSubview(tableView)

		NSLayoutConstraint.activate([
			topBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
			topBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
			topBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -18),
			topBar.heightAnchor.constraint(equalToConstant: 42),

			searchField.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
			searchField.topAnchor.constraint(equalTo: topBar.topAnchor),
			searchField.bottomAnchor.constraint(equalTo: topBar.bottomAnchor),
			searchField.trailingAnchor.constraint(equalTo: cancelButton.leadingAnchor, constant: -12),

			cancelButton.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
			cancelButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),

			tableView.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 12),
			tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
			tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
			tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
		])
	}

	@objc private func didTapCancel() {
		dismiss(animated: true)
	}

	@objc private func queryDidChange() {
		let query = searchField.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
		searchTask?.cancel()

		guard !query.isEmpty else {
			matchingFolders = []
			matchingFeeds = []
			matchingArticles = []
			tableView.reloadData()
			return
		}

		searchTask = Task { @MainActor [weak self] in
			try? await Task.sleep(for: .milliseconds(160))
			guard !Task.isCancelled, let self else {
				return
			}
			await self.runSearch(query: query)
		}
	}

	private func runSearch(query: String) async {
		let lower = query.lowercased()
		switch scope {
		case .global:
			var folders: [Folder] = []
			var feeds: [Feed] = []
			for account in AccountManager.shared.sortedActiveAccounts {
				if let accountFolders = account.folders {
					folders.append(contentsOf: accountFolders.filter { $0.nameForDisplay.lowercased().contains(lower) })
				}
				feeds.append(contentsOf: account.flattenedFeeds().filter { !$0.isSynthetic && $0.nameForDisplay.lowercased().contains(lower) })
			}
			matchingFolders = folders
			matchingFeeds = feeds

			let articleSet = await AccountManager.shared.fetchArticlesAsync(.search(query))
			matchingArticles = articleSet
				.filter { !$0.isTrashedArticle }
				.sorted { $0.logicalDatePublished > $1.logicalDatePublished }

		case .collection(_, let articles, _):
			matchingFolders = []
			matchingFeeds = []
			matchingArticles = articles.filter { article in
				let titleMatch = (article.title ?? "").lowercased().contains(lower)
				let summaryMatch = (article.summary ?? "").lowercased().contains(lower)
				let feedMatch = (article.feed?.nameForDisplay ?? "").lowercased().contains(lower)
				let bodyMatch = (article.contentText ?? "").lowercased().contains(lower)
				return titleMatch || summaryMatch || feedMatch || bodyMatch
			}
		}
		tableView.reloadData()
	}

	private var activeSections: [SearchSection] {
		var result: [SearchSection] = []
		if !matchingFolders.isEmpty { result.append(.folders) }
		if !matchingFeeds.isEmpty { result.append(.feeds) }
		if !matchingArticles.isEmpty { result.append(.articles) }
		return result
	}

	private enum SearchSection {
		case folders
		case feeds
		case articles

		var title: String {
			switch self {
			case .folders: NSLocalizedString("Folders", comment: "Search section folders")
			case .feeds: NSLocalizedString("Subscriptions", comment: "Search section subscriptions")
			case .articles: NSLocalizedString("Articles", comment: "Search section articles")
			}
		}
	}
}

extension RillinkSearchViewController: UITextFieldDelegate {
	func textFieldShouldReturn(_ textField: UITextField) -> Bool {
		textField.resignFirstResponder()
		return true
	}
}

extension RillinkSearchViewController: UITableViewDataSource, UITableViewDelegate {

	func numberOfSections(in tableView: UITableView) -> Int {
		activeSections.count
	}

	func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
		switch activeSections[section] {
		case .folders: matchingFolders.count
		case .feeds: matchingFeeds.count
		case .articles: matchingArticles.count
		}
	}

	func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
		let container = UIView()
		container.backgroundColor = DesignTokens.Colors.surfaceCanvas
		let label = UILabel()
		label.translatesAutoresizingMaskIntoConstraints = false
		label.attributedText = NSAttributedString(
			string: activeSections[section].title.uppercased(),
			attributes: [
				.kern: DesignTokens.Layout.sectionHeaderTracking,
				.font: DesignTokens.Typography.homeSectionHeader,
				.foregroundColor: DesignTokens.Colors.textMetadata
			]
		)
		container.addSubview(label)
		NSLayoutConstraint.activate([
			label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 22),
			label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -22),
			label.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
			label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -6)
		])
		return container
	}

	func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
		let cell = tableView.dequeueReusableCell(withIdentifier: "SearchCell") ?? UITableViewCell(style: .subtitle, reuseIdentifier: "SearchCell")
		cell.backgroundColor = DesignTokens.Colors.surfaceCanvas
		cell.selectionStyle = .none

		switch activeSections[indexPath.section] {
		case .folders:
			let folder = matchingFolders[indexPath.row]
			cell.textLabel?.font = DesignTokens.Typography.homeItem
			cell.textLabel?.textColor = DesignTokens.Colors.textPrimary
			cell.textLabel?.text = folder.nameForDisplay
			cell.detailTextLabel?.text = nil

		case .feeds:
			let feed = matchingFeeds[indexPath.row]
			cell.textLabel?.font = DesignTokens.Typography.homeItem
			cell.textLabel?.textColor = DesignTokens.Colors.textPrimary
			cell.textLabel?.text = feed.nameForDisplay
			cell.detailTextLabel?.font = DesignTokens.Typography.timelineMeta
			cell.detailTextLabel?.textColor = DesignTokens.Colors.textMetadata
			cell.detailTextLabel?.text = feed.homePageURL ?? feed.url

		case .articles:
			let article = matchingArticles[indexPath.row]
			cell.textLabel?.font = DesignTokens.Typography.timelineTitleCompact
			cell.textLabel?.numberOfLines = 2
			cell.textLabel?.textColor = article.status.read ? DesignTokens.Colors.textRead : DesignTokens.Colors.textPrimary
			cell.textLabel?.text = ArticleStringFormatter.shared.truncatedTitle(article)
			cell.detailTextLabel?.font = DesignTokens.Typography.timelineMeta
			cell.detailTextLabel?.textColor = DesignTokens.Colors.textMetadata
			cell.detailTextLabel?.text = RillinkArticleMetadataFormatter.metadataLine(for: article, includeSource: true)
		}
		return cell
	}

	func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
		switch activeSections[indexPath.section] {
		case .folders:
			let folder = matchingFolders[indexPath.row]
			dismiss(animated: true) { [onSelectFolder] in
				onSelectFolder?(folder)
			}
		case .feeds:
			let feed = matchingFeeds[indexPath.row]
			dismiss(animated: true) { [onSelectFeed] in
				onSelectFeed?(feed)
			}
		case .articles:
			let article = matchingArticles[indexPath.row]
			let list = matchingArticles
			let isTrash: Bool
			if case .collection(_, _, let trashFlag) = scope {
				isTrash = trashFlag
			} else {
				isTrash = false
			}
			dismiss(animated: true) { [onSelectArticle] in
				onSelectArticle(article, list, isTrash)
			}
		}
	}
}
