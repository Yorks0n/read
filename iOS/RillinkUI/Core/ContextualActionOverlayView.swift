//
//  ContextualActionOverlayView.swift
//  Rillink-iOS
//
//  Unified right-aligned Contextual Action Overlay (CAO) for all menus and live Reader Display controls
//  (Spec Sections 9, 10, 11, 12, 13, 17.4).
//

import UIKit

@MainActor final class ContextualActionOverlayView: UIView {

	var onDismissRequested: (() -> Void)?
	var onDismissWithCompletion: ((@escaping () -> Void) -> Void)?
	var onDisplayTypographyDidChange: (() -> Void)?

	private enum OverlayPage {
		case menu(ActionMenuScreen)
		case displaySettings
	}

	private var pageStack: [OverlayPage] = []
	private var isTransitioning = false
	private var presentedAtTimestamp: CFTimeInterval = 0

	private let blurView = UIVisualEffectView(effect: nil)
	private let dimView = UIView()
	private let contentHostView = UIView()
	private let scrollView = UIScrollView()
	private let groupsStackView = UIStackView()
	private let closeButton = UIButton(type: .system)

	private lazy var dismissTapGesture: UITapGestureRecognizer = {
		let tap = UITapGestureRecognizer(target: self, action: #selector(handleBackdropTap(_:)))
		tap.delegate = self
		return tap
	}()

	private lazy var rightSwipeGesture: UIPanGestureRecognizer = {
		let pan = UIPanGestureRecognizer(target: self, action: #selector(handleRightSwipe(_:)))
		pan.delegate = self
		return pan
	}()

	override init(frame: CGRect) {
		super.init(frame: frame)
		commonInit()
	}

	required init?(coder: NSCoder) {
		super.init(coder: coder)
		commonInit()
	}

	private func commonInit() {
		backgroundColor = .clear
		isAccessibilityElement = false
		accessibilityViewIsModal = true

		blurView.translatesAutoresizingMaskIntoConstraints = false
		addSubview(blurView)

		dimView.translatesAutoresizingMaskIntoConstraints = false
		addSubview(dimView)

		contentHostView.translatesAutoresizingMaskIntoConstraints = false
		contentHostView.backgroundColor = .clear
		addSubview(contentHostView)

		scrollView.translatesAutoresizingMaskIntoConstraints = false
		scrollView.alwaysBounceVertical = true
		scrollView.showsVerticalScrollIndicator = false
		scrollView.showsHorizontalScrollIndicator = false
		scrollView.contentInsetAdjustmentBehavior = .never
		contentHostView.addSubview(scrollView)

		groupsStackView.axis = .vertical
		groupsStackView.alignment = .trailing
		groupsStackView.spacing = DesignTokens.Layout.menuGroupSpacing
		groupsStackView.translatesAutoresizingMaskIntoConstraints = false
		scrollView.addSubview(groupsStackView)

		closeButton.translatesAutoresizingMaskIntoConstraints = false
		closeButton.addTarget(self, action: #selector(handleCloseButtonTapped), for: .touchUpInside)
		closeButton.layer.cornerRadius = 22
		closeButton.accessibilityLabel = NSLocalizedString("Close Menu", comment: "Close overlay menu")
		addSubview(closeButton)

		NSLayoutConstraint.activate([
			blurView.topAnchor.constraint(equalTo: topAnchor),
			blurView.leadingAnchor.constraint(equalTo: leadingAnchor),
			blurView.trailingAnchor.constraint(equalTo: trailingAnchor),
			blurView.bottomAnchor.constraint(equalTo: bottomAnchor),

			dimView.topAnchor.constraint(equalTo: topAnchor),
			dimView.leadingAnchor.constraint(equalTo: leadingAnchor),
			dimView.trailingAnchor.constraint(equalTo: trailingAnchor),
			dimView.bottomAnchor.constraint(equalTo: bottomAnchor),

			contentHostView.topAnchor.constraint(equalTo: topAnchor),
			contentHostView.leadingAnchor.constraint(equalTo: leadingAnchor),
			contentHostView.trailingAnchor.constraint(equalTo: trailingAnchor),
			contentHostView.bottomAnchor.constraint(equalTo: bottomAnchor),

			scrollView.topAnchor.constraint(equalTo: contentHostView.topAnchor),
			scrollView.leadingAnchor.constraint(equalTo: contentHostView.leadingAnchor),
			scrollView.trailingAnchor.constraint(equalTo: contentHostView.trailingAnchor),
			scrollView.bottomAnchor.constraint(equalTo: contentHostView.bottomAnchor),

			groupsStackView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
			groupsStackView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
			groupsStackView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
			groupsStackView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
			groupsStackView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),

			closeButton.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 20),
			closeButton.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -16),
			closeButton.widthAnchor.constraint(equalToConstant: 44),
			closeButton.heightAnchor.constraint(equalToConstant: 44)
		])

		addGestureRecognizer(dismissTapGesture)
		addGestureRecognizer(rightSwipeGesture)

		updateBackdropAppearance(forDisplayPanel: false)
		registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
			let isDisplay = self.isShowingDisplayPanel
			self.updateBackdropAppearance(forDisplayPanel: isDisplay)
		}
	}

	private var isShowingDisplayPanel: Bool {
		if case .displaySettings = pageStack.last {
			return true
		}
		return false
	}

	override func layoutSubviews() {
		super.layoutSubviews()
		updateScrollInsets()
	}

	private func updateScrollInsets() {
		let topSafe = safeAreaInsets.top + 32
		let bottomSafe = safeAreaInsets.bottom + 84
		scrollView.contentInset = UIEdgeInsets(top: topSafe, left: 0, bottom: bottomSafe, right: 0)
		// Vertically center short menus gently biased toward comfortable thumb reach
		let contentHeight = groupsStackView.systemLayoutSizeFitting(
			CGSize(width: scrollView.bounds.width, height: UIView.layoutFittingCompressedSize.height),
			withHorizontalFittingPriority: .required,
			verticalFittingPriority: .fittingSizeLevel
		).height
		let available = scrollView.bounds.height - topSafe - bottomSafe
		if available > contentHeight && contentHeight > 0 {
			let extraTop = max(0, (available - contentHeight) * 0.56)
			scrollView.contentInset.top = topSafe + extraTop
		}
	}

	private func updateBackdropAppearance(forDisplayPanel: Bool) {
		let isDark = traitCollection.userInterfaceStyle == .dark
		if forDisplayPanel {
			// Lighter backdrop so the live background article remains legible during typography tuning (Spec Section 12.1).
			blurView.effect = nil
			dimView.backgroundColor = isDark
				? DesignTokens.Colors.hex(0x24262B, alpha: 0.42)
				: DesignTokens.Colors.hex(0xFFFFFF, alpha: 0.42)
		} else {
			blurView.effect = UIBlurEffect(style: isDark ? .systemThinMaterialDark : .systemThinMaterialLight)
			dimView.backgroundColor = isDark
				? DesignTokens.Colors.hex(0x24262B, alpha: 0.72)
				: DesignTokens.Colors.hex(0xF5F6F8, alpha: 0.78)
		}

		let isSubmenu = pageStack.count > 1
		let symbolName = isSubmenu ? "chevron.left" : "xmark"
		let config = UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
		closeButton.setImage(UIImage(systemName: symbolName, withConfiguration: config), for: .normal)
		closeButton.tintColor = DesignTokens.Colors.textPrimary
		closeButton.backgroundColor = isDark
			? DesignTokens.Colors.hex(0x383C44, alpha: 0.90)
			: DesignTokens.Colors.hex(0xFFFFFF, alpha: 0.92)
		closeButton.layer.borderWidth = 0.5
		closeButton.layer.borderColor = DesignTokens.Colors.borderHairline.resolvedColor(with: traitCollection).cgColor
		closeButton.accessibilityLabel = isSubmenu
			? NSLocalizedString("Back", comment: "Back to previous menu")
			: NSLocalizedString("Close Menu", comment: "Close overlay menu")
	}

	// MARK: - Public Presentation API

	func present(screen: ActionMenuScreen, animated: Bool = true) {
		presentedAtTimestamp = CACurrentMediaTime()
		pageStack = [.menu(screen)]
		rebuildContent(for: .menu(screen))
		updateBackdropAppearance(forDisplayPanel: false)
		layoutIfNeeded()
		updateScrollInsets()
		scrollView.setContentOffset(CGPoint(x: 0, y: -scrollView.contentInset.top), animated: false)

		if !animated || Motion.reduceMotion {
			blurView.alpha = 1
			dimView.alpha = 1
			closeButton.alpha = 1
			for subview in groupsStackView.arrangedSubviews {
				subview.alpha = 1
				subview.transform = .identity
			}
			return
		}

		blurView.alpha = 0
		dimView.alpha = 0
		closeButton.alpha = 0
		closeButton.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)

		let arranged = groupsStackView.arrangedSubviews
		for subview in arranged {
			subview.alpha = 0
			subview.transform = CGAffineTransform(translationX: 44, y: 0)
		}

		UIView.animate(
			withDuration: 0.28,
			delay: 0,
			options: [.curveEaseOut, .allowUserInteraction],
			animations: {
				self.blurView.alpha = 1
				self.dimView.alpha = 1
				self.closeButton.alpha = 1
				self.closeButton.transform = .identity
			}
		)

		// Spec Section 8.4 & 17.4: 20-40ms staggered group entrance from the right.
		for (index, subview) in arranged.enumerated() {
			let delay = 0.02 + Double(index) * 0.032
			UIView.animate(
				withDuration: 0.30,
				delay: delay,
				usingSpringWithDamping: 0.88,
				initialSpringVelocity: 0.35,
				options: [.allowUserInteraction],
				animations: {
					subview.alpha = 1
					subview.transform = .identity
				}
			)
		}
	}

	func dismiss(animated: Bool = true, completion: @escaping () -> Void) {
		guard !isTransitioning else {
			completion()
			return
		}
		isTransitioning = true

		if !animated || Motion.reduceMotion {
			isTransitioning = false
			completion()
			return
		}

		UIView.animate(
			withDuration: 0.18,
			delay: 0,
			options: [.curveEaseIn, .allowUserInteraction],
			animations: {
				self.blurView.alpha = 0
				self.dimView.alpha = 0
				self.closeButton.alpha = 0
				self.contentHostView.alpha = 0
				self.contentHostView.transform = CGAffineTransform(translationX: 52, y: 0)
			},
			completion: { _ in
				self.isTransitioning = false
				completion()
			}
		)
	}

	// MARK: - Submenu Navigation

	private func pushSubmenu(_ submenu: ActionMenuSubmenu) {
		let nextPage: OverlayPage
		switch submenu {
		case .screen(let builder):
			nextPage = .menu(builder())
		case .displaySettings:
			nextPage = .displaySettings
		}
		pageStack.append(nextPage)
		transitionToTopPage(direction: .forward)
	}

	@discardableResult
	func popSubmenuOrDismiss() -> Bool {
		if pageStack.count > 1 {
			pageStack.removeLast()
			transitionToTopPage(direction: .backward)
			return true
		}
		onDismissRequested?()
		return false
	}

	private enum TransitionDirection {
		case forward
		case backward
	}

	private func transitionToTopPage(direction: TransitionDirection) {
		guard let top = pageStack.last else {
			return
		}
		let isDisplay = isShowingDisplayPanel
		let offset: CGFloat = direction == .forward ? 40 : -34

		if Motion.reduceMotion {
			rebuildContent(for: top)
			updateBackdropAppearance(forDisplayPanel: isDisplay)
			layoutIfNeeded()
			updateScrollInsets()
			return
		}

		UIView.animate(withDuration: 0.14, delay: 0, options: [.curveEaseIn], animations: {
			self.contentHostView.alpha = 0
			self.contentHostView.transform = CGAffineTransform(translationX: -offset * 0.6, y: 0)
		}, completion: { _ in
			self.rebuildContent(for: top)
			self.updateBackdropAppearance(forDisplayPanel: isDisplay)
			self.layoutIfNeeded()
			self.updateScrollInsets()
			self.scrollView.setContentOffset(CGPoint(x: 0, y: -self.scrollView.contentInset.top), animated: false)
			self.contentHostView.transform = CGAffineTransform(translationX: offset, y: 0)
			UIView.animate(
				withDuration: 0.24,
				delay: 0,
				usingSpringWithDamping: 0.90,
				initialSpringVelocity: 0.2,
				options: [.allowUserInteraction],
				animations: {
					self.contentHostView.alpha = 1
					self.contentHostView.transform = .identity
				}
			)
		})
	}

	// MARK: - Building Menu Views

	private func rebuildContent(for page: OverlayPage) {
		for view in groupsStackView.arrangedSubviews {
			groupsStackView.removeArrangedSubview(view)
			view.removeFromSuperview()
		}

		switch page {
		case .menu(let screen):
			if let header = screen.header {
				groupsStackView.addArrangedSubview(makeHeaderView(header))
			}
			for group in screen.groups {
				groupsStackView.addArrangedSubview(makeGroupView(group))
			}
		case .displaySettings:
			groupsStackView.addArrangedSubview(makeDisplaySettingsPanel())
		}
	}

	private func makeHeaderView(_ header: ActionMenuHeader) -> UIView {
		let stack = UIStackView()
		stack.axis = .vertical
		stack.alignment = .trailing
		stack.spacing = 4
		stack.isLayoutMarginsRelativeArrangement = true
		stack.layoutMargins = UIEdgeInsets(top: 0, left: 32, bottom: 4, right: DesignTokens.Layout.menuRightInset)

		let titleLabel = UILabel()
		titleLabel.font = DesignTokens.Typography.menuHeaderTitle
		titleLabel.textColor = DesignTokens.Colors.textPrimary
		titleLabel.textAlignment = .right
		titleLabel.numberOfLines = 2
		titleLabel.text = header.title
		stack.addArrangedSubview(titleLabel)

		if let subtitle = header.subtitle, !subtitle.isEmpty {
			let subLabel = UILabel()
			subLabel.font = DesignTokens.Typography.menuHeaderSubtitle
			subLabel.textColor = DesignTokens.Colors.textMetadata
			subLabel.textAlignment = .right
			subLabel.numberOfLines = 1
			subLabel.text = subtitle
			stack.addArrangedSubview(subLabel)
		}

		return stack
	}

	private func makeGroupView(_ group: ActionMenuGroup) -> UIView {
		let stack = UIStackView()
		stack.axis = .vertical
		stack.alignment = .fill
		stack.spacing = 2
		stack.translatesAutoresizingMaskIntoConstraints = false

		if let title = group.title, !title.isEmpty {
			let labelContainer = UIView()
			let label = UILabel()
			label.translatesAutoresizingMaskIntoConstraints = false
			label.font = DesignTokens.Typography.menuSectionHeader
			label.textColor = DesignTokens.Colors.textMetadata
			label.textAlignment = .right
			label.attributedText = NSAttributedString(
				string: title.uppercased(),
				attributes: [
					.kern: DesignTokens.Layout.sectionHeaderTracking,
					.font: DesignTokens.Typography.menuSectionHeader,
					.foregroundColor: DesignTokens.Colors.textMetadata
				]
			)
			labelContainer.addSubview(label)
			NSLayoutConstraint.activate([
				label.topAnchor.constraint(equalTo: labelContainer.topAnchor, constant: 2),
				label.bottomAnchor.constraint(equalTo: labelContainer.bottomAnchor, constant: -6),
				label.leadingAnchor.constraint(equalTo: labelContainer.leadingAnchor, constant: 32),
				label.trailingAnchor.constraint(equalTo: labelContainer.trailingAnchor, constant: -DesignTokens.Layout.menuRightInset)
			])
			stack.addArrangedSubview(labelContainer)
		}

		for item in group.items {
			let row = OverlayActionRowButton(
				item: item,
				onTap: { [weak self] tapped in
					self?.handleItemSelection(tapped)
				},
				onLongPress: { [weak self] pressed in
					self?.handleItemLongPress(pressed)
				}
			)
			stack.addArrangedSubview(row)
		}

		let wrapper = UIView()
		wrapper.translatesAutoresizingMaskIntoConstraints = false
		wrapper.addSubview(stack)
		NSLayoutConstraint.activate([
			stack.topAnchor.constraint(equalTo: wrapper.topAnchor),
			stack.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor),
			stack.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
			stack.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),
			wrapper.widthAnchor.constraint(equalToConstant: bounds.width > 0 ? bounds.width : UIScreen.main.bounds.width)
		])
		return wrapper
	}

	private func handleItemLongPress(_ item: ActionMenuItem) {
		guard item.isEnabled, let submenu = item.longPressSubmenu else {
			return
		}
		Haptics.selection()
		pushSubmenu(submenu)
	}

	private func handleItemSelection(_ item: ActionMenuItem) {
		guard item.isEnabled else {
			return
		}
		Haptics.selection()

		if let submenu = item.submenu {
			pushSubmenu(submenu)
			return
		}

		if item.keepsOverlayOpen {
			item.handler?()
			// Refresh current screen if still open
			if case .menu = pageStack.last {
				onDisplayTypographyDidChange?()
			}
		} else {
			let handler = item.handler
			if let onDismissWithCompletion {
				onDismissWithCompletion {
					handler?()
				}
			} else {
				onDismissRequested?()
				if let handler {
					DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
						handler()
					}
				}
			}
		}
	}

	// MARK: - Live Reader Display Settings Panel (Spec Section 12.1)

	private func makeDisplaySettingsPanel() -> UIView {
		let panel = ReaderDisplaySettingsPanelView { [weak self] in
			self?.onDisplayTypographyDidChange?()
		}
		let container = UIView()
		container.translatesAutoresizingMaskIntoConstraints = false
		panel.translatesAutoresizingMaskIntoConstraints = false
		container.addSubview(panel)
		let width = min(bounds.width > 0 ? bounds.width - 36 : 330, 360)
		NSLayoutConstraint.activate([
			panel.topAnchor.constraint(equalTo: container.topAnchor, constant: 8),
			panel.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -8),
			panel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -18),
			panel.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 18),
			panel.widthAnchor.constraint(equalToConstant: width)
		])
		return container
	}

	// MARK: - Gestures & Actions

	@objc private func handleCloseButtonTapped() {
		Haptics.selection()
		popSubmenuOrDismiss()
	}

	@objc private func handleBackdropTap(_ gesture: UITapGestureRecognizer) {
		// Prevent accidental dismissal if user lifts finger right after long-press triggered the overlay.
		guard CACurrentMediaTime() - presentedAtTimestamp > 0.28 else {
			return
		}
		let location = gesture.location(in: self)
		if closeButton.frame.insetBy(dx: -8, dy: -8).contains(location) {
			return
		}
		onDismissRequested?()
	}

	@objc private func handleRightSwipe(_ gesture: UIPanGestureRecognizer) {
		let translation = gesture.translation(in: self)
		let velocity = gesture.velocity(in: self)

		switch gesture.state {
		case .changed:
			let dx = max(0, translation.x)
			contentHostView.transform = CGAffineTransform(translationX: dx * 0.72, y: 0)
			if pageStack.count == 1 {
				let fade = max(0.25, 1.0 - dx / 260.0)
				dimView.alpha = fade
				blurView.alpha = fade
			}
		case .ended, .cancelled:
			let shouldPopOrDismiss = translation.x > 64 || velocity.x > 420
			if shouldPopOrDismiss {
				Haptics.selection()
				if pageStack.count > 1 {
					contentHostView.transform = .identity
					popSubmenuOrDismiss()
				} else {
					onDismissRequested?()
				}
			} else {
				UIView.animate(
					withDuration: 0.24,
					delay: 0,
					usingSpringWithDamping: 0.88,
					initialSpringVelocity: 0.2,
					options: [.allowUserInteraction],
					animations: {
						self.contentHostView.transform = .identity
						self.dimView.alpha = 1
						self.blurView.alpha = 1
					}
				)
			}
		default:
			break
		}
	}
}

// MARK: - UIGestureRecognizerDelegate

extension ContextualActionOverlayView: UIGestureRecognizerDelegate {

	override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
		if gestureRecognizer === rightSwipeGesture {
			let velocity = rightSwipeGesture.velocity(in: self)
			return velocity.x > 0 && abs(velocity.x) > abs(velocity.y) * 1.15
		}
		return true
	}

	func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
		if gestureRecognizer === dismissTapGesture {
			if let touchedView = touch.view {
				if touchedView is UIControl || touchedView.isDescendant(of: closeButton) {
					return false
				}
				var current: UIView? = touchedView
				while let v = current {
					if v is OverlayActionRowButton || v is ReaderDisplaySettingsPanelView {
						return false
					}
					current = v.superview
				}
			}
		}
		if gestureRecognizer === rightSwipeGesture {
			if touch.view is UISlider {
				return false
			}
		}
		return true
	}
}

// MARK: - OverlayActionRowButton

@MainActor private final class OverlayActionRowButton: UIControl {

	private let item: ActionMenuItem
	private let onTap: (ActionMenuItem) -> Void
	private let onLongPress: ((ActionMenuItem) -> Void)?
	private let titleLabel = UILabel()
	private let iconImageView = UIImageView()
	private let checkImageView = UIImageView()

	init(
		item: ActionMenuItem,
		onTap: @escaping (ActionMenuItem) -> Void,
		onLongPress: ((ActionMenuItem) -> Void)? = nil
	) {
		self.item = item
		self.onTap = onTap
		self.onLongPress = onLongPress
		super.init(frame: .zero)
		setup()
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	private func setup() {
		translatesAutoresizingMaskIntoConstraints = false
		isEnabled = item.isEnabled
		alpha = item.isEnabled ? 1.0 : 0.42
		isAccessibilityElement = true
		accessibilityLabel = item.title
		accessibilityTraits = item.isSelected ? [.button, .selected] : .button

		let rightInset = DesignTokens.Layout.menuRightInset
		let spacing = DesignTokens.Layout.menuTextIconSpacing
		let iconSize = DesignTokens.Layout.menuIconSize

		titleLabel.translatesAutoresizingMaskIntoConstraints = false
		titleLabel.text = item.title
		titleLabel.textAlignment = .right
		titleLabel.font = item.isSelected ? DesignTokens.Typography.menuItemEmphasized : DesignTokens.Typography.menuItem
		if item.isDestructive {
			titleLabel.textColor = DesignTokens.Colors.destructive
		} else if item.isSelected {
			titleLabel.textColor = DesignTokens.Colors.accentAction
		} else {
			titleLabel.textColor = DesignTokens.Colors.textPrimary
		}

		let symbolConfig = UIImage.SymbolConfiguration(pointSize: iconSize - 2, weight: .regular)
		iconImageView.translatesAutoresizingMaskIntoConstraints = false
		iconImageView.contentMode = .scaleAspectFit
		iconImageView.image = UIImage(systemName: item.systemImage, withConfiguration: symbolConfig)
		if item.isDestructive {
			iconImageView.tintColor = DesignTokens.Colors.destructive
		} else if let customTint = item.iconTint {
			iconImageView.tintColor = customTint
		} else if item.isSelected {
			iconImageView.tintColor = DesignTokens.Colors.accentAction
		} else {
			iconImageView.tintColor = DesignTokens.Colors.textSecondary
		}

		checkImageView.translatesAutoresizingMaskIntoConstraints = false
		checkImageView.contentMode = .scaleAspectFit
		let checkConfig = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
		checkImageView.image = UIImage(systemName: "checkmark", withConfiguration: checkConfig)
		checkImageView.tintColor = DesignTokens.Colors.accentAction
		checkImageView.isHidden = !(item.isSelected && item.showsCheckmarkWhenSelected)

		addSubview(checkImageView)
		addSubview(titleLabel)
		addSubview(iconImageView)

		NSLayoutConstraint.activate([
			heightAnchor.constraint(greaterThanOrEqualToConstant: DesignTokens.Layout.menuRowHeight),

			iconImageView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -rightInset),
			iconImageView.centerYAnchor.constraint(equalTo: centerYAnchor),
			iconImageView.widthAnchor.constraint(equalToConstant: 26),
			iconImageView.heightAnchor.constraint(equalToConstant: 26),

			titleLabel.trailingAnchor.constraint(equalTo: iconImageView.leadingAnchor, constant: -spacing),
			titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
			titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: checkImageView.trailingAnchor, constant: 10),

			checkImageView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24),
			checkImageView.centerYAnchor.constraint(equalTo: centerYAnchor),
			checkImageView.widthAnchor.constraint(equalToConstant: 16),
			checkImageView.heightAnchor.constraint(equalToConstant: 16)
		])

		addTarget(self, action: #selector(handleTouchUpInside), for: .touchUpInside)

		if item.longPressSubmenu != nil {
			let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPressGesture(_:)))
			longPress.minimumPressDuration = 0.35
			longPress.cancelsTouchesInView = true
			addGestureRecognizer(longPress)
		}
	}

	override var isHighlighted: Bool {
		didSet {
			let bg = isHighlighted ? DesignTokens.Colors.surfaceHighlight : .clear
			UIView.animate(withDuration: 0.12) {
				self.backgroundColor = bg
			}
		}
	}

	@objc private func handleTouchUpInside() {
		onTap(item)
	}

	@objc private func handleLongPressGesture(_ gesture: UILongPressGestureRecognizer) {
		guard gesture.state == .began else {
			return
		}
		isHighlighted = false
		onLongPress?(item)
	}
}

// MARK: - ReaderDisplaySettingsPanelView (Spec Section 12.1)

@MainActor private final class ReaderDisplaySettingsPanelView: UIView {

	private let onUpdate: () -> Void

	private let themeSegment = UISegmentedControl(items: [
		NSLocalizedString("System", comment: "System theme"),
		NSLocalizedString("Light", comment: "Light theme"),
		NSLocalizedString("Dark", comment: "Dark theme")
	])
	private let typefaceSegment = UISegmentedControl(items: [
		NSLocalizedString("SF Pro", comment: "Sans typeface"),
		NSLocalizedString("New York", comment: "Serif typeface")
	])
	private let sizeSlider = UISlider()
	private let sizeValueLabel = UILabel()
	private let lineHeightSlider = UISlider()
	private let lineHeightValueLabel = UILabel()
	private let marginSlider = UISlider()
	private let marginValueLabel = UILabel()

	init(onUpdate: @escaping () -> Void) {
		self.onUpdate = onUpdate
		super.init(frame: .zero)
		setup()
		syncControlsFromDefaults()
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	private func setup() {
		backgroundColor = DesignTokens.Colors.surfaceMenuRow
		layer.cornerRadius = 16
		layer.borderWidth = 0.5
		layer.borderColor = DesignTokens.Colors.borderHairline.cgColor
		layer.shadowColor = UIColor.black.cgColor
		layer.shadowOpacity = 0.12
		layer.shadowRadius = 20
		layer.shadowOffset = CGSize(width: 0, height: 8)

		let stack = UIStackView()
		stack.axis = .vertical
		stack.spacing = 16
		stack.translatesAutoresizingMaskIntoConstraints = false
		addSubview(stack)

		NSLayoutConstraint.activate([
			stack.topAnchor.constraint(equalTo: topAnchor, constant: 18),
			stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
			stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
			stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -18)
		])

		let header = UILabel()
		header.font = DesignTokens.Typography.menuHeaderTitle
		header.textColor = DesignTokens.Colors.textPrimary
		header.text = NSLocalizedString("Display", comment: "Reader Display settings")
		stack.addArrangedSubview(header)

		// Theme
		themeSegment.addTarget(self, action: #selector(themeChanged), for: .valueChanged)
		stack.addArrangedSubview(makeLabeledControl(NSLocalizedString("Theme", comment: "Theme label"), control: themeSegment))

		// Typeface
		typefaceSegment.addTarget(self, action: #selector(typefaceChanged), for: .valueChanged)
		stack.addArrangedSubview(makeLabeledControl(NSLocalizedString("Typeface", comment: "Typeface label"), control: typefaceSegment))

		// Text Size
		sizeSlider.minimumValue = 14
		sizeSlider.maximumValue = 24
		sizeSlider.tintColor = DesignTokens.Colors.accentAction
		sizeSlider.addTarget(self, action: #selector(sizeChanged), for: .valueChanged)
		stack.addArrangedSubview(makeSliderRow(title: NSLocalizedString("Text Size", comment: "Text Size"), valueLabel: sizeValueLabel, slider: sizeSlider))

		// Line Height
		lineHeightSlider.minimumValue = 1.40
		lineHeightSlider.maximumValue = 2.00
		lineHeightSlider.tintColor = DesignTokens.Colors.accentAction
		lineHeightSlider.addTarget(self, action: #selector(lineHeightChanged), for: .valueChanged)
		stack.addArrangedSubview(makeSliderRow(title: NSLocalizedString("Line Height", comment: "Line Height"), valueLabel: lineHeightValueLabel, slider: lineHeightSlider))

		// Horizontal Margins
		marginSlider.minimumValue = 16
		marginSlider.maximumValue = 36
		marginSlider.tintColor = DesignTokens.Colors.accentAction
		marginSlider.addTarget(self, action: #selector(marginChanged), for: .valueChanged)
		stack.addArrangedSubview(makeSliderRow(title: NSLocalizedString("Margins", comment: "Margins"), valueLabel: marginValueLabel, slider: marginSlider))

		// Restore Defaults
		let restoreButton = UIButton(type: .system)
		restoreButton.setTitle(NSLocalizedString("Restore Defaults", comment: "Restore default display settings"), for: .normal)
		restoreButton.titleLabel?.font = UIFont.systemFont(ofSize: 14.5, weight: .medium)
		restoreButton.tintColor = DesignTokens.Colors.accentAction
		restoreButton.contentHorizontalAlignment = .trailing
		restoreButton.addTarget(self, action: #selector(restoreDefaultsTapped), for: .touchUpInside)
		stack.addArrangedSubview(restoreButton)
	}

	private func makeLabeledControl(_ title: String, control: UIView) -> UIView {
		let v = UIStackView()
		v.axis = .vertical
		v.spacing = 6
		let label = UILabel()
		label.font = DesignTokens.Typography.timelineMeta
		label.textColor = DesignTokens.Colors.textMetadata
		label.text = title
		v.addArrangedSubview(label)
		v.addArrangedSubview(control)
		return v
	}

	private func makeSliderRow(title: String, valueLabel: UILabel, slider: UISlider) -> UIView {
		let v = UIStackView()
		v.axis = .vertical
		v.spacing = 4

		let top = UIStackView()
		top.axis = .horizontal
		let titleLabel = UILabel()
		titleLabel.font = DesignTokens.Typography.timelineMeta
		titleLabel.textColor = DesignTokens.Colors.textMetadata
		titleLabel.text = title

		valueLabel.font = DesignTokens.Typography.homeCount
		valueLabel.textColor = DesignTokens.Colors.textPrimary
		valueLabel.textAlignment = .right

		top.addArrangedSubview(titleLabel)
		top.addArrangedSubview(valueLabel)
		v.addArrangedSubview(top)
		v.addArrangedSubview(slider)
		return v
	}

	private func syncControlsFromDefaults() {
		switch AppDefaults.userInterfaceColorPalette {
		case .automatic: themeSegment.selectedSegmentIndex = 0
		case .light: themeSegment.selectedSegmentIndex = 1
		case .dark: themeSegment.selectedSegmentIndex = 2
		}

		typefaceSegment.selectedSegmentIndex = AppDefaults.readerFontFamily == .serif ? 1 : 0

		let size = AppDefaults.readerFontSize
		sizeSlider.value = Float(size)
		sizeValueLabel.text = "\(size) pt"

		let lh = AppDefaults.readerLineHeightValue
		lineHeightSlider.value = Float(lh)
		lineHeightValueLabel.text = String(format: "%.2f", lh)

		let margin = AppDefaults.readerHorizontalMargin
		marginSlider.value = Float(margin)
		marginValueLabel.text = "\(margin) pt"
	}

	@objc private func themeChanged() {
		Haptics.selection()
		switch themeSegment.selectedSegmentIndex {
		case 1: AppDefaults.userInterfaceColorPalette = .light
		case 2: AppDefaults.userInterfaceColorPalette = .dark
		default: AppDefaults.userInterfaceColorPalette = .automatic
		}
		onUpdate()
	}

	@objc private func typefaceChanged() {
		Haptics.selection()
		AppDefaults.readerFontFamily = typefaceSegment.selectedSegmentIndex == 1 ? .serif : .sans
		onUpdate()
	}

	@objc private func sizeChanged() {
		let rounded = Int(sizeSlider.value.rounded())
		sizeValueLabel.text = "\(rounded) pt"
		if AppDefaults.readerFontSize != rounded {
			AppDefaults.readerFontSize = rounded
			onUpdate()
		}
	}

	@objc private func lineHeightChanged() {
		let stepped = (Double(lineHeightSlider.value) * 20.0).rounded() / 20.0
		lineHeightValueLabel.text = String(format: "%.2f", stepped)
		if abs(AppDefaults.readerLineHeightValue - stepped) > 0.001 {
			AppDefaults.readerLineHeightValue = stepped
			onUpdate()
		}
	}

	@objc private func marginChanged() {
		let rounded = Int(marginSlider.value.rounded())
		marginValueLabel.text = "\(rounded) pt"
		if AppDefaults.readerHorizontalMargin != rounded {
			AppDefaults.readerHorizontalMargin = rounded
			onUpdate()
		}
	}

	@objc private func restoreDefaultsTapped() {
		Haptics.selection()
		AppDefaults.resetReaderDisplayDefaults()
		syncControlsFromDefaults()
		onUpdate()
	}
}
