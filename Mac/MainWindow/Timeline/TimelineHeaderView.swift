//
//  TimelineHeaderView.swift
//  NetNewsWire
//
//  Rillink V1.0 inline article list top bar + header (Section 4.1):
//  - Top titlebar row: Expand Sidebar on left; Mark All as Read, Quick Find, Unread Filter, Density on right
//  - Below top bar: Title row (30pt Bold + semantic icon in Management -> 18pt Bold compact in Reading) + quiet Sort dropdown
//  - Contextual info strictly for Archive (disk usage) and Trash (retention + Empty Trash)
//  - Source filter pills (Plan A optical outset, neutral surfaceSelection active pill) for Unread / All Articles / Archive
//

import AppKit
import Images

final class TimelineHeaderView: NSView {

	var onToggleSidebarClicked: (() -> Void)?
	var onSearchClicked: (() -> Void)?
	var onMarkAllAsRead: (() -> Void)?
	var onToggleUnreadFilter: (() -> Void)?
	var onSelectDensity: ((TimelineDensity) -> Void)?
	var onSelectSourceFilter: ((TimelineSourceFilter) -> Void)?
	var onSelectSortKey: ((ArticleSortKey) -> Void)?
	var onSelectSortDirection: ((ComparisonResult) -> Void)?
	var onEmptyTrash: (() -> Void)?

	private(set) var isManagementMode = true

	// 44pt integrated titlebar utility row (aligned with traffic lights, sidebar collapse, and reader topbar)
	private let topUtilityBar = TimelineDraggableTopBarView()
	private let expandSidebarButton = TimelineHeaderHoverButton()
	private let topControlsStack = NSStackView()
	private let markAllAsReadButton = TimelineHeaderHoverButton()
	private let searchButton = TimelineHeaderHoverButton()
	private let unreadFilterButton = TimelineHeaderHoverButton()
	private let densityButton = TimelineHeaderHoverButton()

	// Content container below 44pt top bar (centered to 820pt in Management, full-width 18pt inset in Reading)
	private let contentContainer = NSView()
	private var contentLeadingConstraint: NSLayoutConstraint?
	private var contentTrailingConstraint: NSLayoutConstraint?
	private var contentTopConstraint: NSLayoutConstraint?

	// Title row (Title on left + quiet Sort dropdown on right in BOTH Management & Reading)
	private let titleRow = NSView()
	private let iconView = NSImageView()
	private var iconLeadingConstraint: NSLayoutConstraint?
	private var iconWidthConstraint: NSLayoutConstraint?
	private var iconTrailingConstraint: NSLayoutConstraint?
	private let titleLabel = NSTextField(labelWithString: "")
	private let sortButton = TimelineHeaderHoverButton()

	// Contextual subline (Archive / Trash only)
	private let contextRow = NSView()
	private let contextLabel = NSTextField(labelWithString: "")
	private let emptyTrashButton = TimelineHeaderHoverButton()
	private var contextRowHeightConstraint: NSLayoutConstraint?

	// Source filter pills (Unread / All Articles / Archive)
	private let sourceFilterRow = NSView()
	private let sourceFilterStack = NSStackView()
	private var sourcePillButtons = [TimelineSourceFilter: TimelineSourcePillButton]()
	private var sourceFilterRowHeightConstraint: NSLayoutConstraint?
	private var activeSourceFilter: TimelineSourceFilter = .all

	private var currentSortParameters = ArticleSortParameters.newestFirst
	private var currentDensity = AppDefaults.timelineDensity
	private var isUnreadFiltered = false
	private var hasCollectionIcon = false
	private var isSidebarCollapsed = false

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		commonInit()
	}

	required init?(coder: NSCoder) {
		super.init(coder: coder)
		commonInit()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		applyColors()
	}

	override func layout() {
		super.layout()
		updateHorizontalCentering()
	}

	// MARK: - Public Configuration

	func configure(
		title: String,
		icon: IconImage?,
		showsSourceFilters: Bool,
		activeSourceFilter: TimelineSourceFilter,
		contextText: String?,
		showsEmptyTrashButton: Bool,
		isUnreadFiltered: Bool,
		showsUnreadFilterControl: Bool,
		sortParameters: ArticleSortParameters,
		density: TimelineDensity
	) {
		titleLabel.stringValue = title
		self.activeSourceFilter = activeSourceFilter
		self.isUnreadFiltered = isUnreadFiltered
		self.currentSortParameters = sortParameters
		self.currentDensity = density

		if let icon {
			hasCollectionIcon = true
			if icon.isSymbol {
				let configured = icon.image.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 22, weight: .medium)) ?? icon.image
				iconView.image = configured
				iconView.contentTintColor = icon.preferredColor ?? DesignTokens.Colors.accentAction
			} else {
				iconView.image = icon.image
				iconView.contentTintColor = nil
			}
		} else {
			hasCollectionIcon = false
			iconView.image = nil
		}

		unreadFilterButton.isHidden = !showsUnreadFilterControl

		// Contextual subtitle: strictly Archive / Trash only (Section 4.1).
		if let contextText, !contextText.isEmpty {
			contextLabel.stringValue = contextText
			emptyTrashButton.isHidden = !showsEmptyTrashButton
			contextRow.isHidden = false
			contextRowHeightConstraint?.constant = 20.0
		} else {
			contextLabel.stringValue = ""
			emptyTrashButton.isHidden = true
			contextRow.isHidden = true
			contextRowHeightConstraint?.constant = 0.0
		}

		// Source filter pills
		sourceFilterRow.isHidden = !showsSourceFilters
		sourceFilterRowHeightConstraint?.constant = showsSourceFilters ? 30.0 : 0.0

		updateSortButtonTitle()
		updateDensityButtonAppearance()
		updateUnreadFilterAppearance()
		updateSourcePillsAppearance()
		applyLayoutModeMetrics(animated: false)
		needsLayout = true
	}

	func setManagementMode(_ management: Bool, animated: Bool) {
		guard isManagementMode != management else {
			return
		}
		isManagementMode = management
		applyLayoutModeMetrics(animated: animated)
		applyColors(animatedBackground: animated)
		needsLayout = true
	}

	func setSidebarCollapsed(_ collapsed: Bool) {
		isSidebarCollapsed = collapsed
		expandSidebarButton.isHidden = !collapsed
	}

	var quickFindButton: NSButton { searchButton }

	func setCanMarkAllAsRead(_ canMark: Bool) {
		markAllAsReadButton.isEnabled = canMark
	}
}

// MARK: - Private Setup & Layout

private extension TimelineHeaderView {

	func commonInit() {
		wantsLayer = true

		// 1. Integrated 44pt Top Utility Bar (flush at y = 0, aligned with macOS traffic lights & Reader topbar)
		topUtilityBar.translatesAutoresizingMaskIntoConstraints = false
		addSubview(topUtilityBar)

		configureIconButton(
			expandSidebarButton,
			symbol: "sidebar.left",
			tooltip: NSLocalizedString("Show Sidebar (⌘\\)", comment: "Show Sidebar tooltip"),
			action: #selector(toggleSidebarClicked(_:))
		)
		expandSidebarButton.isHidden = !isSidebarCollapsed
		topUtilityBar.addSubview(expandSidebarButton)

		topControlsStack.translatesAutoresizingMaskIntoConstraints = false
		topControlsStack.orientation = .horizontal
		topControlsStack.alignment = .centerY
		topControlsStack.spacing = 4
		topUtilityBar.addSubview(topControlsStack)

		let markAllAsReadTitle = NSLocalizedString("Mark All as Read", comment: "Command")
		configureIconButton(markAllAsReadButton, symbol: "checkmark.circle", tooltip: markAllAsReadTitle, action: #selector(markAllAsReadClicked(_:)))
		markAllAsReadButton.setAccessibilityLabel(markAllAsReadTitle)
		markAllAsReadButton.isEnabled = false
		configureIconButton(searchButton, symbol: "magnifyingglass", tooltip: NSLocalizedString("Quick Find (⌘K)", comment: "Quick Find tooltip"), action: #selector(searchClicked(_:)))
		configureIconButton(unreadFilterButton, symbol: "line.3.horizontal.decrease.circle", tooltip: NSLocalizedString("Filter Unread (U)", comment: "Unread filter tooltip"), action: #selector(unreadFilterClicked(_:)))
		configureIconButton(densityButton, symbol: "text.alignleft", tooltip: NSLocalizedString("Display Density", comment: "Density tooltip"), action: #selector(densityClicked(_:)))

		topControlsStack.addArrangedSubview(markAllAsReadButton)
		topControlsStack.addArrangedSubview(searchButton)
		topControlsStack.addArrangedSubview(unreadFilterButton)
		topControlsStack.addArrangedSubview(densityButton)

		// 2. Content Container (Title + Sort + Context + Filter Pills)
		contentContainer.translatesAutoresizingMaskIntoConstraints = false
		addSubview(contentContainer)

		let leading = contentContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 28)
		let trailing = contentContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -28)
		let top = contentContainer.topAnchor.constraint(equalTo: topUtilityBar.bottomAnchor, constant: 4)
		contentLeadingConstraint = leading
		contentTrailingConstraint = trailing
		contentTopConstraint = top

		NSLayoutConstraint.activate([
			topUtilityBar.topAnchor.constraint(equalTo: topAnchor),
			topUtilityBar.leadingAnchor.constraint(equalTo: leadingAnchor),
			topUtilityBar.trailingAnchor.constraint(equalTo: trailingAnchor),
			topUtilityBar.heightAnchor.constraint(equalToConstant: 40.0),

			// Clears macOS traffic lights (~76pt) when sidebar is collapsed.
			expandSidebarButton.leadingAnchor.constraint(equalTo: topUtilityBar.leadingAnchor, constant: 82),
			expandSidebarButton.centerYAnchor.constraint(equalTo: topUtilityBar.centerYAnchor),
			expandSidebarButton.widthAnchor.constraint(equalToConstant: 26),
			expandSidebarButton.heightAnchor.constraint(equalToConstant: 26),

			topControlsStack.trailingAnchor.constraint(equalTo: topUtilityBar.trailingAnchor, constant: -16),
			topControlsStack.centerYAnchor.constraint(equalTo: topUtilityBar.centerYAnchor),

			markAllAsReadButton.widthAnchor.constraint(equalToConstant: 26),
			markAllAsReadButton.heightAnchor.constraint(equalToConstant: 26),
			searchButton.widthAnchor.constraint(equalToConstant: 26),
			searchButton.heightAnchor.constraint(equalToConstant: 26),
			unreadFilterButton.widthAnchor.constraint(equalToConstant: 26),
			unreadFilterButton.heightAnchor.constraint(equalToConstant: 26),
			densityButton.widthAnchor.constraint(equalToConstant: 26),
			densityButton.heightAnchor.constraint(equalToConstant: 26),

			leading,
			trailing,
			top,
			contentContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
		])

		// Title Row
		titleRow.translatesAutoresizingMaskIntoConstraints = false
		contentContainer.addSubview(titleRow)

		iconView.translatesAutoresizingMaskIntoConstraints = false
		iconView.imageScaling = .scaleProportionallyDown
		iconView.wantsLayer = true
		titleRow.addSubview(iconView)

		titleLabel.translatesAutoresizingMaskIntoConstraints = false
		titleLabel.font = DesignTokens.Typography.pageTitle
		titleLabel.lineBreakMode = .byTruncatingTail
		titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
		titleRow.addSubview(titleLabel)

		sortButton.translatesAutoresizingMaskIntoConstraints = false
		sortButton.isBordered = false
		sortButton.wantsLayer = true
		sortButton.layer?.cornerRadius = 7.0
		sortButton.focusRingShape = .roundedRect(7.0)
		sortButton.font = DesignTokens.Typography.controlLabel
		sortButton.imagePosition = .imageTrailing
		sortButton.imageHugsTitle = true
		sortButton.image = NSImage(systemSymbolName: "chevron.up.chevron.down", accessibilityDescription: "Sort")?
			.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9.0, weight: .semibold))
		sortButton.target = self
		sortButton.action = #selector(sortClicked(_:))
		sortButton.setContentHuggingPriority(.required, for: .horizontal)
		sortButton.setContentCompressionResistancePriority(.required, for: .horizontal)
		titleRow.addSubview(sortButton)

		let iconLead = iconView.leadingAnchor.constraint(equalTo: titleRow.leadingAnchor, constant: -2)
		let iconW = iconView.widthAnchor.constraint(equalToConstant: 24)
		let iconGap = titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10)
		iconLeadingConstraint = iconLead
		iconWidthConstraint = iconW
		iconTrailingConstraint = iconGap

		NSLayoutConstraint.activate([
			titleRow.topAnchor.constraint(equalTo: contentContainer.topAnchor),
			titleRow.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
			titleRow.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),

			iconLead,
			iconView.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
			iconW,
			iconView.heightAnchor.constraint(equalToConstant: 24),

			iconGap,
			titleLabel.topAnchor.constraint(equalTo: titleRow.topAnchor),
			titleLabel.bottomAnchor.constraint(equalTo: titleRow.bottomAnchor),
			titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: sortButton.leadingAnchor, constant: -8),

			sortButton.trailingAnchor.constraint(equalTo: titleRow.trailingAnchor),
			sortButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
			sortButton.heightAnchor.constraint(equalToConstant: 26)
		])

		// Contextual subline row (Archive / Trash only)
		contextRow.translatesAutoresizingMaskIntoConstraints = false
		contextRow.isHidden = true
		contentContainer.addSubview(contextRow)

		contextLabel.translatesAutoresizingMaskIntoConstraints = false
		contextLabel.font = DesignTokens.Typography.listMeta
		contextLabel.lineBreakMode = .byTruncatingTail
		contextRow.addSubview(contextLabel)

		emptyTrashButton.translatesAutoresizingMaskIntoConstraints = false
		emptyTrashButton.isBordered = false
		emptyTrashButton.wantsLayer = true
		emptyTrashButton.layer?.cornerRadius = 6.0
		emptyTrashButton.focusRingShape = .roundedRect(6.0)
		emptyTrashButton.isDestructiveTint = true
		emptyTrashButton.title = NSLocalizedString("Empty Trash", comment: "Empty Trash button")
		emptyTrashButton.font = DesignTokens.Typography.controlLabel
		emptyTrashButton.target = self
		emptyTrashButton.action = #selector(emptyTrashClicked(_:))
		emptyTrashButton.isHidden = true
		contextRow.addSubview(emptyTrashButton)

		let ctxH = contextRow.heightAnchor.constraint(equalToConstant: 0)
		contextRowHeightConstraint = ctxH

		NSLayoutConstraint.activate([
			contextRow.topAnchor.constraint(equalTo: titleRow.bottomAnchor, constant: 4),
			contextRow.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
			contextRow.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
			ctxH,

			contextLabel.leadingAnchor.constraint(equalTo: contextRow.leadingAnchor),
			contextLabel.centerYAnchor.constraint(equalTo: contextRow.centerYAnchor),
			contextLabel.trailingAnchor.constraint(lessThanOrEqualTo: emptyTrashButton.leadingAnchor, constant: -8),

			emptyTrashButton.trailingAnchor.constraint(equalTo: contextRow.trailingAnchor),
			emptyTrashButton.centerYAnchor.constraint(equalTo: contextRow.centerYAnchor),
			emptyTrashButton.heightAnchor.constraint(equalToConstant: 22)
		])

		// Source Filter Row (Plan A Optical Outset: -10pt leading so first pill label aligns with article text baseline)
		sourceFilterRow.translatesAutoresizingMaskIntoConstraints = false
		sourceFilterRow.isHidden = true
		contentContainer.addSubview(sourceFilterRow)

		sourceFilterStack.translatesAutoresizingMaskIntoConstraints = false
		sourceFilterStack.orientation = .horizontal
		sourceFilterStack.alignment = .centerY
		sourceFilterStack.spacing = 4
		sourceFilterRow.addSubview(sourceFilterStack)

		for filter in TimelineSourceFilter.allCases {
			let pill = TimelineSourcePillButton(filter: filter) { [weak self] selectedFilter in
				self?.selectSourceFilter(selectedFilter)
			}
			pill.translatesAutoresizingMaskIntoConstraints = false
			pill.heightAnchor.constraint(equalToConstant: 24).isActive = true
			sourcePillButtons[filter] = pill
			sourceFilterStack.addArrangedSubview(pill)
		}

		let filterH = sourceFilterRow.heightAnchor.constraint(equalToConstant: 0)
		sourceFilterRowHeightConstraint = filterH

		NSLayoutConstraint.activate([
			sourceFilterRow.topAnchor.constraint(equalTo: contextRow.bottomAnchor, constant: 6),
			sourceFilterRow.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor, constant: -10),
			sourceFilterRow.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
			sourceFilterRow.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
			filterH,

			sourceFilterStack.leadingAnchor.constraint(equalTo: sourceFilterRow.leadingAnchor),
			sourceFilterStack.centerYAnchor.constraint(equalTo: sourceFilterRow.centerYAnchor)
		])

		sortButton.onHoverOrOpenChanged = { [weak self] _ in
			self?.updateSortButtonTitle()
		}

		applyColors()
		updateSortButtonTitle()
		updateSourcePillsAppearance()
	}

	func configureIconButton(_ button: NSButton, symbol: String, tooltip: String, action: Selector) {
		button.translatesAutoresizingMaskIntoConstraints = false
		button.isBordered = false
		button.wantsLayer = true
		button.layer?.cornerRadius = 6.0
		button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)?
			.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .regular))
		button.toolTip = tooltip
		button.target = self
		button.action = action
	}

	func updateHorizontalCentering() {
		let basePadding: CGFloat = isManagementMode ? 28.0 : 18.0
		let insetX: CGFloat
		if isManagementMode && bounds.width > DesignTokens.Layout.listManagementMaxContentWidth + basePadding * 2.0 {
			insetX = floor((bounds.width - DesignTokens.Layout.listManagementMaxContentWidth) / 2.0)
		} else {
			insetX = basePadding
		}
		if contentLeadingConstraint?.constant != insetX {
			contentLeadingConstraint?.constant = insetX
			contentTrailingConstraint?.constant = -insetX
		}
	}

	func applyLayoutModeMetrics(animated: Bool) {
		let showIcon = isManagementMode && hasCollectionIcon
		let targetFont = isManagementMode ? DesignTokens.Typography.pageTitle : DesignTokens.Typography.compactTitle
		let targetTop: CGFloat = isManagementMode ? 4.0 : 2.0
		let targetIconLead: CGFloat = showIcon ? -2.0 : 0.0
		let targetIconWidth: CGFloat = showIcon ? 24.0 : 0.0
		let targetIconGap: CGFloat = showIcon ? 10.0 : 0.0
		let targetIconAlpha: CGFloat = showIcon ? 1.0 : 0.0

		// Sort trigger remains visible in BOTH Management and Reading modes (matching Section 4.1 & prototype).
		sortButton.isHidden = false

		if animated && !Motion.reduceMotion {
			let transition = CATransition()
			transition.type = .fade
			transition.duration = Motion.layoutTransition
			transition.timingFunction = Motion.easeLayout
			titleLabel.wantsLayer = true
			titleLabel.layer?.add(transition, forKey: "rillink.title.morph")

			Motion.animate(duration: Motion.layoutTransition, timingFunction: Motion.easeLayout, allowsImplicitAnimation: true) {
				self.titleLabel.font = targetFont
				self.contentTopConstraint?.animator().constant = targetTop
				self.iconLeadingConstraint?.animator().constant = targetIconLead
				self.iconWidthConstraint?.animator().constant = targetIconWidth
				self.iconTrailingConstraint?.animator().constant = targetIconGap
				self.iconView.animator().alphaValue = targetIconAlpha
				self.updateHorizontalCentering()
				self.layoutSubtreeIfNeeded()
			}
		} else {
			titleLabel.font = targetFont
			contentTopConstraint?.constant = targetTop
			iconLeadingConstraint?.constant = targetIconLead
			iconWidthConstraint?.constant = targetIconWidth
			iconTrailingConstraint?.constant = targetIconGap
			iconView.alphaValue = targetIconAlpha
			updateHorizontalCentering()
			layoutSubtreeIfNeeded()
		}
	}

	func applyColors(animatedBackground: Bool = false) {
		effectiveAppearance.performAsCurrentDrawingAppearance {
			let bgColor = isManagementMode ? DesignTokens.Colors.surfaceCanvas : DesignTokens.Colors.surfaceListPane
			Motion.animateHoverLayer(
				layer,
				backgroundColor: bgColor.cgColor,
				animated: animatedBackground,
				duration: Motion.layoutTransition,
				timingFunction: Motion.easeLayout
			)
		}

		titleLabel.textColor = DesignTokens.Colors.textPrimary
		contextLabel.textColor = DesignTokens.Colors.textMetadata
		expandSidebarButton.contentTintColor = DesignTokens.Colors.textSecondary
		markAllAsReadButton.contentTintColor = DesignTokens.Colors.textSecondary
		searchButton.contentTintColor = DesignTokens.Colors.textSecondary
		densityButton.contentTintColor = DesignTokens.Colors.textSecondary

		sortButton.layer?.cornerRadius = 7.0
		sortButton.refreshFill()
		expandSidebarButton.refreshFill()
		markAllAsReadButton.refreshFill()
		searchButton.refreshFill()
		densityButton.refreshFill()
		emptyTrashButton.refreshFill()

		emptyTrashButton.attributedTitle = NSAttributedString(
			string: "  " + NSLocalizedString("Empty Trash", comment: "Empty Trash button") + "  ",
			attributes: [
				.font: DesignTokens.Typography.controlLabel,
				.foregroundColor: DesignTokens.Colors.gestureDelete
			]
		)

		updateUnreadFilterAppearance()
		updateSortButtonTitle()
		updateSourcePillsAppearance()
	}

	func updateUnreadFilterAppearance() {
		let symbol = isUnreadFiltered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle"
		unreadFilterButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Filter Unread")?
			.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13.5, weight: .regular))
		unreadFilterButton.contentTintColor = isUnreadFiltered ? DesignTokens.Colors.accentAction : DesignTokens.Colors.textSecondary
		unreadFilterButton.isActiveState = isUnreadFiltered
	}

	func updateDensityButtonAppearance() {
		let symbol: String
		switch currentDensity {
		case .minimal:
			symbol = "list.dash"
		case .comfortable:
			symbol = "text.alignleft"
		case .editorial:
			symbol = "rectangle.grid.1x2"
		}
		densityButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Display Density")?
			.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .regular))
	}

	func updateSortButtonTitle() {
		let title: String
		if currentSortParameters.key == .date {
			title = currentSortParameters.direction == .orderedDescending
				? NSLocalizedString("Newest first", comment: "Sort newest first")
				: NSLocalizedString("Oldest first", comment: "Sort oldest first")
		} else {
			title = currentSortParameters.key.localizedName
		}
		let textColor = sortButton.isHighlightedVisual ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textMetadata
		sortButton.attributedTitle = NSAttributedString(
			string: "  \(title) ",
			attributes: [
				.font: DesignTokens.Typography.controlLabel,
				.foregroundColor: textColor
			]
		)
		sortButton.contentTintColor = textColor
	}

	func updateSourcePillsAppearance() {
		for filter in TimelineSourceFilter.allCases {
			guard let button = sourcePillButtons[filter] else {
				continue
			}
			button.configure(title: filter.title, isActive: filter == activeSourceFilter)
		}
	}

	// MARK: - Actions

	@objc func toggleSidebarClicked(_ sender: Any?) {
		onToggleSidebarClicked?()
	}

	@objc func searchClicked(_ sender: Any?) {
		onSearchClicked?()
	}

	@objc func markAllAsReadClicked(_ sender: Any?) {
		onMarkAllAsRead?()
	}

	@objc func unreadFilterClicked(_ sender: Any?) {
		onToggleUnreadFilter?()
	}

	@objc func densityClicked(_ sender: NSButton) {
		let items = TimelineDensity.allCases.map { density in
			RillinkDropdownItem(
				id: "density_\(density.rawValue)",
				title: density.description,
				isSelected: density == currentDensity
			) { [weak self] in
				self?.currentDensity = density
				self?.updateDensityButtonAppearance()
				self?.onSelectDensity?(density)
			}
		}
		densityButton.isDropdownOpen = true
		let fromKeyboard = (sender as? RillinkInteractiveButton)?.isKeyboardFocused ?? false
		RillinkDropdownPresenter.shared.toggle(
			items: items,
			relativeTo: sender,
			alignTrailing: true,
			minWidth: 152,
			initialKeyboardFocus: fromKeyboard
		) { [weak self] in
			self?.densityButton.isDropdownOpen = false
		}
	}

	@objc func sortClicked(_ sender: NSButton) {
		let isOldest = currentSortParameters.key == .date && currentSortParameters.direction == .orderedAscending
		let isNewest = !isOldest
		let items: [RillinkDropdownItem] = [
			RillinkDropdownItem(id: "newest", title: NSLocalizedString("Newest first", comment: "Sort newest"), isSelected: isNewest) { [weak self] in
				self?.onSelectSortKey?(.date)
				self?.onSelectSortDirection?(.orderedDescending)
			},
			RillinkDropdownItem(id: "oldest", title: NSLocalizedString("Oldest first", comment: "Sort oldest"), isSelected: isOldest) { [weak self] in
				self?.onSelectSortKey?(.date)
				self?.onSelectSortDirection?(.orderedAscending)
			}
		]
		sortButton.isDropdownOpen = true
		let fromKeyboard = (sender as? RillinkInteractiveButton)?.isKeyboardFocused ?? false
		RillinkDropdownPresenter.shared.toggle(
			items: items,
			relativeTo: sender,
			alignTrailing: true,
			minWidth: 160,
			initialKeyboardFocus: fromKeyboard
		) { [weak self] in
			self?.sortButton.isDropdownOpen = false
		}
	}

	func selectSourceFilter(_ filter: TimelineSourceFilter) {
		guard filter != activeSourceFilter else {
			return
		}
		activeSourceFilter = filter
		updateSourcePillsAppearance()
		onSelectSourceFilter?(filter)
	}

	@objc func emptyTrashClicked(_ sender: Any?) {
		onEmptyTrash?()
	}
}

private final class TimelineDraggableTopBarView: NSView {
	override var mouseDownCanMoveWindow: Bool {
		true
	}
}

private final class TimelineHeaderHoverButton: RillinkInteractiveButton {

	var onHoverOrOpenChanged: ((Bool) -> Void)?

	var isActiveState = false {
		didSet {
			visualStateDidChange(animated: true)
		}
	}

	var isDestructiveTint = false {
		didSet {
			visualStateDidChange(animated: false)
		}
	}

	var isDropdownOpen = false {
		didSet {
			if isDropdownOpen != oldValue {
				visualStateDidChange(animated: true)
				onHoverOrOpenChanged?(isHighlightedVisual)
			}
		}
	}

	var isHighlightedVisual: Bool {
		isHovered || isDropdownOpen || isPressed
	}

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		focusRingShape = .roundedRect(6.0)
		layer?.cornerRadius = 6.0
	}

	required init?(coder: NSCoder) {
		super.init(coder: coder)
		focusRingShape = .roundedRect(6.0)
		layer?.cornerRadius = 6.0
	}

	func refreshFill() {
		visualStateDidChange(animated: false)
	}

	override func visualStateDidChange(animated: Bool) {
		onHoverOrOpenChanged?(isHighlightedVisual)
		let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
		effectiveAppearance.performAsCurrentDrawingAppearance {
			let color: CGColor
			if isDestructiveTint {
				let base = DesignTokens.Colors.gestureDelete
				if isPressed && isEnabled {
					color = base.withAlphaComponent(0.28).cgColor
				} else if isHovered && isEnabled {
					color = base.withAlphaComponent(0.20).cgColor
				} else {
					color = base.withAlphaComponent(0.14).cgColor
				}
			} else if isPressed && isEnabled {
				color = isActiveState
					? DesignTokens.Colors.accentAction.withAlphaComponent(isDark ? 0.28 : 0.20).cgColor
					: DesignTokens.Colors.surfaceSelection.cgColor
			} else if isActiveState {
				color = DesignTokens.Colors.accentActionSoft.cgColor
			} else if isDropdownOpen {
				color = DesignTokens.Colors.surfaceSelection.cgColor
			} else if isEnabled && isHovered {
				color = DesignTokens.Colors.surfaceHover.cgColor
			} else {
				color = NSColor.clear.cgColor
			}
			Motion.animateHoverLayer(layer, backgroundColor: color, animated: animated)
		}
	}
}

/// Custom pill control with mathematically centered label and symmetric 10pt horizontal padding
/// so Plan A (-10pt row outset) locks the first pill's text left edge strictly to the title/article rail.
private final class TimelineSourcePillButton: RillinkInteractiveButton {

	private let filter: TimelineSourceFilter
	private let onSelect: (TimelineSourceFilter) -> Void
	private let titleLabel = NSTextField(labelWithString: "")
	private var isActivePill = false

	init(filter: TimelineSourceFilter, onSelect: @escaping (TimelineSourceFilter) -> Void) {
		self.filter = filter
		self.onSelect = onSelect
		super.init(frame: .zero)

		title = ""
		image = nil
		focusRingShape = .capsule
		layer?.cornerRadius = 12.0
		target = self
		action = #selector(pillClicked(_:))
		setAccessibilityRole(.radioButton)
		setAccessibilityLabel(filter.title)

		titleLabel.translatesAutoresizingMaskIntoConstraints = false
		titleLabel.stringValue = filter.title
		titleLabel.alignment = .center
		titleLabel.lineBreakMode = .byClipping
		titleLabel.isSelectable = false
		titleLabel.setAccessibilityElement(false)
		addSubview(titleLabel)

		NSLayoutConstraint.activate([
			titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10.0),
			titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10.0),
			titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
		])

		visualStateDidChange(animated: false)
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	func configure(title: String, isActive: Bool) {
		titleLabel.stringValue = title
		setAccessibilityLabel(title)
		let changed = isActivePill != isActive
		isActivePill = isActive
		visualStateDidChange(animated: true)
		if changed {
			NSAccessibility.post(element: self, notification: .valueChanged)
		}
	}

	@objc private func pillClicked(_ sender: Any?) {
		onSelect(filter)
	}

	override func accessibilityRole() -> NSAccessibility.Role? {
		.radioButton
	}

	override func accessibilityValue() -> Any? {
		NSNumber(value: isActivePill)
	}

	override func accessibilityPerformPress() -> Bool {
		onSelect(filter)
		return true
	}

	override func visualStateDidChange(animated: Bool) {
		let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
		effectiveAppearance.performAsCurrentDrawingAppearance {
			let bgColor: CGColor
			if isPressed {
				let pressedColor = isActivePill
					? (DesignTokens.Colors.surfaceSelection.blended(withFraction: isDark ? 0.14 : 0.08, of: isDark ? .white : .black) ?? DesignTokens.Colors.surfaceSelection)
					: DesignTokens.Colors.surfaceSelection
				bgColor = pressedColor.cgColor
			} else if isActivePill {
				bgColor = DesignTokens.Colors.surfaceSelection.cgColor
			} else if isHovered {
				bgColor = DesignTokens.Colors.surfaceHover.cgColor
			} else {
				bgColor = NSColor.clear.cgColor
			}
			Motion.animateHoverLayer(layer, backgroundColor: bgColor, animated: animated)

			let textColor: NSColor = (isActivePill || isHovered || isPressed)
				? DesignTokens.Colors.textPrimary
				: DesignTokens.Colors.textMetadata

			titleLabel.font = NSFont.systemFont(ofSize: 12.0, weight: isActivePill ? .semibold : .medium)
			titleLabel.textColor = textColor
		}
	}
}
