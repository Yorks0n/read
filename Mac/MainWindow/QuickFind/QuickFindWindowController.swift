//
//  QuickFindWindowController.swift
//  NetNewsWire
//
//  Spotlight-style Quick Find modal (`⌘K` / `/`) to jump between collections,
//  subscriptions, folders, and matching articles (Section 5.5).
//

import AppKit
import Account
import Articles

@MainActor enum QuickFindResult {
	case smartFeed(SidebarItem)
	case feed(Feed)
	case folder(Folder)
	case article(Article)

	var title: String {
		switch self {
		case .smartFeed(let item): item.nameForDisplay
		case .feed(let feed): feed.nameForDisplay
		case .folder(let folder): folder.nameForDisplay
		case .article(let article): ArticleStringFormatter.shared.truncatedTitle(article)
		}
	}

	var subtitle: String {
		switch self {
		case .smartFeed: NSLocalizedString("Collection", comment: "Quick Find collection badge")
		case .feed: NSLocalizedString("Subscription", comment: "Quick Find feed badge")
		case .folder: NSLocalizedString("Folder", comment: "Quick Find folder badge")
		case .article(let article): article.feed?.nameForDisplay ?? NSLocalizedString("Article", comment: "Quick Find article badge")
		}
	}

	var symbolName: String {
		switch self {
		case .smartFeed: "square.stack.fill"
		case .feed: "dot.radiowaves.up.forward"
		case .folder: "folder"
		case .article: "doc.text"
		}
	}
}

@MainActor final class QuickFindWindowController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {

	var onSelectResult: ((QuickFindResult) -> Void)?

	private let searchField = NSTextField()
	private let tableView = NSTableView()
	private var results = [QuickFindResult]()
	private var searchTask: Task<Void, Never>?
	private var mouseEventMonitor: Any?

	init() {
		let panel = NSPanel(
			contentRect: NSRect(x: 0, y: 0, width: 520, height: 360),
			styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
			backing: .buffered,
			defer: false
		)
		panel.titleVisibility = .hidden
		panel.titlebarAppearsTransparent = true
		panel.isMovableByWindowBackground = true
		panel.backgroundColor = .clear
		panel.isOpaque = false
		panel.hasShadow = true
		panel.level = .floating
		panel.acceptsMouseMovedEvents = true

		super.init(window: panel)
		panel.delegate = self
		setupUI(in: panel)
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	func toggle(relativeTo parentWindow: NSWindow, searchButton: NSButton?) {
		guard let panel = window else {
			return
		}
		if panel.parent != nil {
			dismiss()
			return
		}
		searchField.stringValue = ""
		updateResults(for: "")

		let parentFrame = parentWindow.frame
		let x = parentFrame.midX - panel.frame.width / 2.0
		let y = parentFrame.maxY - panel.frame.height - 96.0
		panel.setFrameOrigin(NSPoint(x: x, y: max(parentFrame.minY + 40, y)))

		parentWindow.addChildWindow(panel, ordered: .above)
		panel.makeKeyAndOrderFront(nil)
		panel.makeFirstResponder(searchField)
		mouseEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self, weak panel, weak searchButton] event in
			guard let self, let panel else {
				return event
			}
			if event.window === panel {
				if event.type == .mouseMoved {
					self.selectHoveredResult(at: event.locationInWindow)
				}
				return event
			}
			guard event.type != .mouseMoved else {
				return event
			}
			self.dismiss()
			// A click on the search button closes the panel through this monitor.
			if event.type == .leftMouseDown, let searchButton, !searchButton.isHiddenOrHasHiddenAncestor,
			   let window = event.window, searchButton.window === window,
			   searchButton.bounds.contains(searchButton.convert(event.locationInWindow, from: nil)) {
				return nil
			}
			return event
		}
	}

	func dismiss() {
		if let mouseEventMonitor {
			NSEvent.removeMonitor(mouseEventMonitor)
			self.mouseEventMonitor = nil
		}
		searchTask?.cancel()
		searchTask = nil
		guard let panel = window, let parentWindow = panel.parent else {
			return
		}
		parentWindow.removeChildWindow(panel)
		panel.orderOut(nil)
	}

	func windowDidResignKey(_ notification: Notification) {
		dismiss()
	}

	// MARK: - NSTextFieldDelegate

	func controlTextDidChange(_ obj: Notification) {
		updateResults(for: searchField.stringValue)
	}

	func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
		if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
			dismiss()
			return true
		}
		if commandSelector == #selector(NSResponder.moveDown(_:)) {
			let next = min(results.count - 1, tableView.selectedRow + 1)
			if next >= 0 {
				tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
				tableView.scrollRowToVisible(next)
			}
			return true
		}
		if commandSelector == #selector(NSResponder.moveUp(_:)) {
			let prev = max(0, tableView.selectedRow - 1)
			if !results.isEmpty {
				tableView.selectRowIndexes(IndexSet(integer: prev), byExtendingSelection: false)
				tableView.scrollRowToVisible(prev)
			}
			return true
		}
		if commandSelector == #selector(NSResponder.insertNewline(_:)) {
			confirmSelection()
			return true
		}
		return false
	}

	// MARK: - NSTableViewDataSource / Delegate

	func numberOfRows(in tableView: NSTableView) -> Int {
		results.count
	}

	func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
		guard row >= 0, row < results.count else {
			return nil
		}
		let result = results[row]
		let identifier = NSUserInterfaceItemIdentifier("QuickFindCell")
		let cell: NSTableCellView
		if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
			cell = reused
		} else {
			cell = makeCellView(identifier: identifier)
		}

		cell.imageView?.image = NSImage(systemSymbolName: result.symbolName, accessibilityDescription: nil)?
			.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .medium))
		cell.imageView?.contentTintColor = DesignTokens.Colors.textSecondary
		cell.textField?.stringValue = result.title
		if let subLabel = cell.viewWithTag(101) as? NSTextField {
			subLabel.stringValue = result.subtitle
		}
		return cell
	}

	func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
		38
	}

	@objc private func tableClicked(_ sender: Any?) {
		confirmSelection()
	}

	private func selectHoveredResult(at windowPoint: NSPoint) {
		let point = tableView.convert(windowPoint, from: nil)
		guard tableView.visibleRect.contains(point) else {
			return
		}
		let row = tableView.row(at: point)
		if row >= 0, row != tableView.selectedRow {
			tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
		}
	}

	private func confirmSelection() {
		let row = tableView.selectedRow
		guard row >= 0, row < results.count else {
			dismiss()
			return
		}
		let picked = results[row]
		dismiss()
		onSelectResult?(picked)
	}
}

private extension QuickFindWindowController {

	func setupUI(in panel: NSPanel) {
		let background = NSVisualEffectView()
		background.material = .popover
		background.blendingMode = .behindWindow
		background.state = .active
		background.wantsLayer = true
		background.layer?.cornerRadius = DesignTokens.Layout.popoverCornerRadius
		background.layer?.borderWidth = 0.5
		background.layer?.borderColor = DesignTokens.Colors.borderPopover.cgColor
		panel.contentView = background

		let icon = NSImageView()
		icon.translatesAutoresizingMaskIntoConstraints = false
		icon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Search")?
			.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 15, weight: .medium))
		icon.contentTintColor = DesignTokens.Colors.textMetadata
		background.addSubview(icon)

		searchField.translatesAutoresizingMaskIntoConstraints = false
		searchField.isBordered = false
		searchField.drawsBackground = false
		searchField.focusRingType = .none
		searchField.font = NSFont.systemFont(ofSize: 16, weight: .regular)
		searchField.placeholderString = NSLocalizedString("Jump to collection, feed, or search articles…", comment: "Quick Find placeholder")
		searchField.delegate = self
		background.addSubview(searchField)

		let divider = NSView()
		divider.translatesAutoresizingMaskIntoConstraints = false
		divider.wantsLayer = true
		divider.layer?.backgroundColor = DesignTokens.Colors.borderHairline.cgColor
		background.addSubview(divider)

		let scrollView = NSScrollView()
		scrollView.translatesAutoresizingMaskIntoConstraints = false
		scrollView.drawsBackground = false
		scrollView.hasVerticalScroller = true
		scrollView.autohidesScrollers = true
		background.addSubview(scrollView)

		let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
		tableView.addTableColumn(column)
		tableView.headerView = nil
		tableView.backgroundColor = .clear
		tableView.selectionHighlightStyle = .regular
		tableView.dataSource = self
		tableView.delegate = self
		tableView.target = self
		tableView.action = #selector(tableClicked(_:))
		scrollView.documentView = tableView

		NSLayoutConstraint.activate([
			icon.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 16),
			icon.topAnchor.constraint(equalTo: background.topAnchor, constant: 15),
			icon.widthAnchor.constraint(equalToConstant: 18),
			icon.heightAnchor.constraint(equalToConstant: 18),

			searchField.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
			searchField.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -16),
			searchField.centerYAnchor.constraint(equalTo: icon.centerYAnchor),

			divider.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 13),
			divider.leadingAnchor.constraint(equalTo: background.leadingAnchor),
			divider.trailingAnchor.constraint(equalTo: background.trailingAnchor),
			divider.heightAnchor.constraint(equalToConstant: 1),

			scrollView.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 4),
			scrollView.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 6),
			scrollView.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -6),
			scrollView.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -6)
		])
	}

	func makeCellView(identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
		let cell = NSTableCellView()
		cell.identifier = identifier

		let img = NSImageView()
		img.translatesAutoresizingMaskIntoConstraints = false
		cell.addSubview(img)
		cell.imageView = img

		let title = NSTextField(labelWithString: "")
		title.translatesAutoresizingMaskIntoConstraints = false
		title.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
		title.textColor = DesignTokens.Colors.textPrimary
		title.lineBreakMode = .byTruncatingTail
		cell.addSubview(title)
		cell.textField = title

		let sub = NSTextField(labelWithString: "")
		sub.tag = 101
		sub.translatesAutoresizingMaskIntoConstraints = false
		sub.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
		sub.textColor = DesignTokens.Colors.textMetadata
		sub.lineBreakMode = .byTruncatingTail
		sub.setContentHuggingPriority(.required, for: .horizontal)
		cell.addSubview(sub)

		NSLayoutConstraint.activate([
			img.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
			img.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
			img.widthAnchor.constraint(equalToConstant: 16),
			img.heightAnchor.constraint(equalToConstant: 16),

			title.leadingAnchor.constraint(equalTo: img.trailingAnchor, constant: 10),
			title.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
			title.trailingAnchor.constraint(lessThanOrEqualTo: sub.leadingAnchor, constant: -10),

			sub.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),
			sub.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
		])
		return cell
	}

	func updateResults(for rawQuery: String) {
		searchTask?.cancel()
		let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

		var localMatches = [QuickFindResult]()

		// 1. System Collections
		for item in SmartFeedsController.shared.shownSmartFeeds {
			if query.isEmpty || item.nameForDisplay.lowercased().contains(query) {
				localMatches.append(.smartFeed(item))
			}
		}

		// 2. Folders & RSS Feeds
		for account in AccountManager.shared.sortedActiveAccounts {
			if let folders = account.sortedFolders {
				for folder in folders where query.isEmpty || folder.nameForDisplay.lowercased().contains(query) {
					localMatches.append(.folder(folder))
				}
			}
			for feed in account.flattenedFeeds().sorted(by: { $0.nameForDisplay.localizedCaseInsensitiveCompare($1.nameForDisplay) == .orderedAscending }) {
				if feed.isSynthetic {
					continue
				}
				if query.isEmpty || feed.nameForDisplay.lowercased().contains(query) {
					localMatches.append(.feed(feed))
				}
			}
		}

		results = Array(localMatches.prefix(24))
		tableView.reloadData()
		if !results.isEmpty {
			tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
		}

		// 3. Full-text article search when query >= 2 chars
		guard query.count >= 2 else {
			return
		}

		let baseMatches = Array(localMatches.prefix(8))
		searchTask = Task { @MainActor [weak self] in
			try? await Task.sleep(nanoseconds: 90_000_000)
			guard !Task.isCancelled, let self else {
				return
			}
			let foundArticles = await AccountManager.shared.fetchArticlesAsync(.search(rawQuery))
			guard !Task.isCancelled else {
				return
			}
			let sorted = Array(foundArticles)
				.filter { !$0.isTrashedArticle }
				.sorted { $0.logicalDatePublished > $1.logicalDatePublished }
				.prefix(16)
				.map { QuickFindResult.article($0) }

			let selectedRow = self.tableView.selectedRow
			self.results = baseMatches + sorted
			self.tableView.reloadData()
			if !self.results.isEmpty {
				let row = (0..<baseMatches.count).contains(selectedRow) ? selectedRow : 0
				self.tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
			}
		}
	}
}
