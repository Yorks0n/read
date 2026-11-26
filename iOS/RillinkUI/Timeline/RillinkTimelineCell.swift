//
//  RillinkTimelineCell.swift
//  Rillink-iOS
//
//  Chromeless editorial article cell supporting Standard & Compact layouts,
//  color-only read/unread transition (no unread dots, no dividers), and optional selection badge
//  when in multi-select mode (Spec Section 5).
//

import UIKit
import Articles
import Images

@MainActor enum RillinkArticleMetadataFormatter {

	static func metadataLine(for article: Article, includeSource: Bool = true) -> String {
		var parts: [String] = []
		if includeSource {
			let source = sourceDisplayName(for: article)
			if !source.isEmpty {
				parts.append(source)
			}
		}

		if article.isTrashedArticle {
			let trashedDate = article.dateModified ?? article.status.dateArrived
			let relative = relativeTimeString(for: trashedDate)
			parts.append(String(format: NSLocalizedString("Deleted %@", comment: "Trash deleted relative time"), relative))

			let retentionDays = TrashRetentionManager.shared.retentionPeriod.rawValue
			if retentionDays > 0 {
				let elapsed = max(0, Calendar.current.dateComponents([.day], from: trashedDate, to: Date()).day ?? 0)
				let remaining = max(0, retentionDays - elapsed)
				parts.append(String(format: NSLocalizedString("%dd left", comment: "Trash remaining days"), remaining))
			}
		} else {
			let relative = relativeTimeString(for: article.logicalDatePublished)
			if !relative.isEmpty {
				parts.append(relative)
			}
			if let minutes = estimatedReadingMinutes(for: article) {
				parts.append(String(format: NSLocalizedString("%d min read", comment: "Estimated reading time"), minutes))
			}
		}

		return parts.joined(separator: " · ")
	}

	static func sourceDisplayName(for article: Article) -> String {
		if let feedName = article.feed?.nameForDisplay, !feedName.isEmpty {
			return ArticleStringFormatter.shared.truncatedFeedName(feedName)
		}
		if let host = article.preferredURL?.host?.replacingOccurrences(of: "www.", with: "") {
			return host
		}
		return ""
	}

	static func relativeTimeString(for date: Date) -> String {
		let interval = Date().timeIntervalSince(date)
		if interval < 60 {
			return NSLocalizedString("Just now", comment: "Relative time just now")
		}
		if interval < 3600 {
			let mins = max(1, Int(interval / 60))
			return String(format: NSLocalizedString("%dm ago", comment: "Minutes ago"), mins)
		}
		if interval < 86400 {
			let hours = max(1, Int(interval / 3600))
			return String(format: NSLocalizedString("%dh ago", comment: "Hours ago"), hours)
		}
		if interval < 86400 * 7 {
			let days = max(1, Int(interval / 86400))
			return String(format: NSLocalizedString("%dd ago", comment: "Days ago"), days)
		}
		return ArticleStringFormatter.shared.dateString(date)
	}

	static func estimatedReadingMinutes(for article: Article) -> Int? {
		let source = article.contentText ?? article.contentHTML ?? article.summary ?? ""
		guard !source.isEmpty else {
			return nil
		}
		var inTag = false
		var latinWords = 0
		var inWord = false
		var cjkChars = 0

		for scalar in source.unicodeScalars {
			if scalar == "<" {
				inTag = true
				inWord = false
				continue
			}
			if scalar == ">" {
				inTag = false
				continue
			}
			if inTag {
				continue
			}
			let v = scalar.value
			if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0x3040...0x30FF).contains(v) || (0xAC00...0xD7AF).contains(v) {
				cjkChars += 1
				inWord = false
			} else if CharacterSet.alphanumerics.contains(scalar) {
				if !inWord {
					latinWords += 1
					inWord = true
				}
			} else {
				inWord = false
			}
		}

		let minutes = Double(latinWords) / 220.0 + Double(cjkChars) / 420.0
		guard minutes >= 0.35 else {
			return nil
		}
		return max(1, Int(minutes.rounded()))
	}
}

@MainActor final class RillinkTimelineCell: UICollectionViewCell {

	static let reuseIdentifier = "RillinkTimelineCell"

	private let highlightView = UIView()
	private let mainHStack = UIStackView()
	private let selectionBadgeView = UIImageView()
	private let textStack = UIStackView()
	private let titleLabel = UILabel()
	private let metaLabel = UILabel()
	private let summaryLabel = UILabel()
	private let thumbnailImageView = UIImageView()

	private var currentArticleID: String?
	private var currentReadState: Bool = false

	override init(frame: CGRect) {
		super.init(frame: frame)
		setup()
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	override func prepareForReuse() {
		super.prepareForReuse()
		currentArticleID = nil
		thumbnailImageView.image = nil
		thumbnailImageView.isHidden = true
		selectionBadgeView.isHidden = true
		highlightView.backgroundColor = .clear
	}

	private func setup() {
		contentView.backgroundColor = .clear

		highlightView.translatesAutoresizingMaskIntoConstraints = false
		highlightView.layer.cornerRadius = 10
		contentView.addSubview(highlightView)

		selectionBadgeView.translatesAutoresizingMaskIntoConstraints = false
		selectionBadgeView.contentMode = .scaleAspectFit
		selectionBadgeView.isHidden = true
		NSLayoutConstraint.activate([
			selectionBadgeView.widthAnchor.constraint(equalToConstant: 22),
			selectionBadgeView.heightAnchor.constraint(equalToConstant: 22)
		])

		titleLabel.numberOfLines = 3
		titleLabel.lineBreakMode = .byTruncatingTail
		titleLabel.adjustsFontForContentSizeCategory = true

		metaLabel.numberOfLines = 1
		metaLabel.lineBreakMode = .byTruncatingTail
		metaLabel.adjustsFontForContentSizeCategory = true
		metaLabel.font = DesignTokens.Typography.timelineMeta
		metaLabel.textColor = DesignTokens.Colors.textMetadata

		summaryLabel.numberOfLines = 2
		summaryLabel.lineBreakMode = .byTruncatingTail
		summaryLabel.adjustsFontForContentSizeCategory = true
		summaryLabel.font = DesignTokens.Typography.timelineSummary

		textStack.axis = .vertical
		textStack.alignment = .fill
		textStack.spacing = 4
		textStack.addArrangedSubview(titleLabel)
		textStack.addArrangedSubview(metaLabel)
		textStack.addArrangedSubview(summaryLabel)

		thumbnailImageView.translatesAutoresizingMaskIntoConstraints = false
		thumbnailImageView.contentMode = .scaleAspectFill
		thumbnailImageView.clipsToBounds = true
		thumbnailImageView.layer.cornerRadius = DesignTokens.Layout.thumbnailCornerRadius
		thumbnailImageView.backgroundColor = DesignTokens.Colors.surfaceSecondary
		thumbnailImageView.isHidden = true
		NSLayoutConstraint.activate([
			thumbnailImageView.widthAnchor.constraint(equalToConstant: DesignTokens.Layout.thumbnailSize),
			thumbnailImageView.heightAnchor.constraint(equalToConstant: DesignTokens.Layout.thumbnailSize)
		])

		mainHStack.axis = .horizontal
		mainHStack.alignment = .top
		mainHStack.spacing = 14
		mainHStack.translatesAutoresizingMaskIntoConstraints = false
		mainHStack.addArrangedSubview(selectionBadgeView)
		mainHStack.addArrangedSubview(textStack)
		mainHStack.addArrangedSubview(thumbnailImageView)
		contentView.addSubview(mainHStack)

		NSLayoutConstraint.activate([
			highlightView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: -4),
			highlightView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: 4),
			highlightView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: -10),
			highlightView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: 10),

			mainHStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 2),
			mainHStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
			mainHStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
			mainHStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -2)
		])
	}

	func configure(
		article: Article,
		style: ArticleListStyle,
		includeSourceInMeta: Bool,
		thumbnail: UIImage?,
		hasThumbnailURL: Bool,
		isMultiSelecting: Bool,
		isArticleSelected: Bool
	) {
		let isSameArticle = (currentArticleID == article.articleID)
		let readStateChanged = isSameArticle && (currentReadState != article.status.read)
		currentArticleID = article.articleID
		currentReadState = article.status.read

		let rawTitle = ArticleStringFormatter.shared.truncatedTitle(article)
		let rawSummary = ArticleStringFormatter.shared.truncatedSummary(article)
		let displayTitle = rawTitle.isEmpty ? (rawSummary.isEmpty ? NSLocalizedString("(Untitled)", comment: "Untitled article") : rawSummary) : rawTitle

		titleLabel.font = style == .standard ? DesignTokens.Typography.timelineTitleStandard : DesignTokens.Typography.timelineTitleCompact
		titleLabel.numberOfLines = style == .standard ? 3 : 2
		titleLabel.text = displayTitle

		metaLabel.font = DesignTokens.Typography.timelineMeta
		metaLabel.textColor = DesignTokens.Colors.textMetadata
		metaLabel.text = RillinkArticleMetadataFormatter.metadataLine(for: article, includeSource: includeSourceInMeta)

		let showSummary = (style == .standard) && !rawSummary.isEmpty && !rawTitle.isEmpty
		summaryLabel.isHidden = !showSummary
		summaryLabel.font = DesignTokens.Typography.timelineSummary
		summaryLabel.text = showSummary ? rawSummary : nil

		let showThumb = (style == .standard) && (thumbnail != nil || hasThumbnailURL)
		thumbnailImageView.isHidden = !showThumb
		if showThumb {
			if thumbnail != nil && thumbnailImageView.image == nil && isSameArticle && !Motion.reduceMotion {
				Motion.crossDissolve(thumbnailImageView, duration: Motion.fast) {
					self.thumbnailImageView.image = thumbnail
				}
			} else {
				thumbnailImageView.image = thumbnail
			}
		} else {
			thumbnailImageView.image = nil
		}

		// Multi-select mode indicator (only visible when explicitly activated via Select Articles)
		selectionBadgeView.isHidden = !isMultiSelecting
		if isMultiSelecting {
			let symbol = isArticleSelected ? "checkmark.circle.fill" : "circle"
			let config = UIImage.SymbolConfiguration(pointSize: 19, weight: .regular)
			selectionBadgeView.image = UIImage(systemName: symbol, withConfiguration: config)
			selectionBadgeView.tintColor = isArticleSelected ? DesignTokens.Colors.accentAction : DesignTokens.Colors.textMetadata
		}

		applyReadColors(isRead: article.status.read, animated: readStateChanged)

		isAccessibilityElement = true
		let statusText = article.status.read ? "" : "\(NSLocalizedString("Unread", comment: "Unread")), "
		accessibilityLabel = "\(statusText)\(displayTitle), \(metaLabel.text ?? "")"
		accessibilityTraits = isArticleSelected ? [.button, .selected] : .button
	}

	func updateThumbnail(_ image: UIImage) {
		guard !thumbnailImageView.isHidden else {
			return
		}
		if thumbnailImageView.image == nil && !Motion.reduceMotion {
			Motion.crossDissolve(thumbnailImageView, duration: Motion.fast) {
				self.thumbnailImageView.image = image
			}
		} else {
			thumbnailImageView.image = image
		}
	}

	/// Color-only transition for read/unread state (250ms ease-out, no weight/layout shift, Spec Section 5.3).
	private func applyReadColors(isRead: Bool, animated: Bool) {
		let titleColor = isRead ? DesignTokens.Colors.textRead : DesignTokens.Colors.textPrimary
		let summaryColor = isRead ? DesignTokens.Colors.textRead : DesignTokens.Colors.textSecondary

		if animated && !Motion.reduceMotion {
			UIView.transition(with: titleLabel, duration: 0.25, options: [.transitionCrossDissolve, .allowUserInteraction]) {
				self.titleLabel.textColor = titleColor
			}
			if !summaryLabel.isHidden {
				UIView.transition(with: summaryLabel, duration: 0.25, options: [.transitionCrossDissolve, .allowUserInteraction]) {
					self.summaryLabel.textColor = summaryColor
				}
			}
		} else {
			titleLabel.textColor = titleColor
			summaryLabel.textColor = summaryColor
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
