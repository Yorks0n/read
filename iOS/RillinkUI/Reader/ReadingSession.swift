//
//  ReadingSession.swift
//  Rillink-iOS
//
//  Fixed reading queue snapshot created upon opening an article from Timeline (Spec Section 6.3).
//  Immune to Unread removal, background feed refreshes, and cross-device status sync.
//

import Foundation
import Articles

@MainActor final class ReadingSession {

	private(set) var articles: [Article]
	private(set) var currentIndex: Int
	let isTrash: Bool

	init(articles: [Article], startingAt article: Article, isTrash: Bool = false) {
		if let index = articles.firstIndex(where: { $0.articleID == article.articleID && $0.accountID == article.accountID }) {
			self.articles = articles
			self.currentIndex = index
		} else {
			self.articles = [article]
			self.currentIndex = 0
		}
		self.isTrash = isTrash
	}

	var currentArticle: Article? {
		guard currentIndex >= 0 && currentIndex < articles.count else {
			return nil
		}
		return articles[currentIndex]
	}

	var previousArticle: Article? {
		let idx = currentIndex - 1
		guard idx >= 0 && idx < articles.count else {
			return nil
		}
		return articles[idx]
	}

	var nextArticle: Article? {
		let idx = currentIndex + 1
		guard idx >= 0 && idx < articles.count else {
			return nil
		}
		return articles[idx]
	}

	var hasPrevious: Bool {
		previousArticle != nil
	}

	var hasNext: Bool {
		nextArticle != nil
	}

	@discardableResult
	func moveToNext() -> Article? {
		guard hasNext else {
			return nil
		}
		currentIndex += 1
		return currentArticle
	}

	@discardableResult
	func moveToPrevious() -> Article? {
		guard hasPrevious else {
			return nil
		}
		currentIndex -= 1
		return currentArticle
	}

	/// Removes the current article (e.g. after Move to Trash) and advances to the neighbor article.
	@discardableResult
	func removeCurrentAndAdvance() -> Article? {
		guard currentIndex >= 0 && currentIndex < articles.count else {
			return nil
		}
		articles.remove(at: currentIndex)
		if articles.isEmpty {
			currentIndex = 0
			return nil
		}
		if currentIndex >= articles.count {
			currentIndex = articles.count - 1
		}
		return articles[currentIndex]
	}
}
