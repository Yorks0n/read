//
//  ActivityItemSourceTests.swift
//  Rillink-iOSTests
//
//  Created by Rizwan Mohamed Ibrahim on 3/11/26.
//

import Testing
import UIKit
@testable import Rillink

@MainActor @Suite struct ActivityItemSourceTests {

	@Test("Title is returned for each supported activity type",
	      arguments: [
		      "com.omnigroup.OmniFocus3.iOS.QuickEntry",
		      "com.culturedcode.ThingsiPhone.ShareExtension",
		      "com.buffer.buffer.Buffer"
	      ])
	func titleItemSourceReturnsTitleForSupportedActivity(rawValue: String) {
		let source = TitleActivityItemSource(title: "Test Title")

		let item = source.activityViewController(makeActivityViewController(), itemForActivityType: UIActivity.ActivityType(rawValue: rawValue))

		#expect(item as? String == "Test Title")
	}

	@Test func titleItemSourceReturnsNullForUnsupportedActivity() {
		let source = TitleActivityItemSource(title: "Test Title")

		let item = source.activityViewController(makeActivityViewController(), itemForActivityType: .postToFacebook)

		#expect(item is NSNull)
	}

	@Test func titleItemSourceReturnsNullWhenTitleIsMissing() {
		let source = TitleActivityItemSource(title: nil)

		let item = source.activityViewController(makeActivityViewController(), itemForActivityType: UIActivity.ActivityType(rawValue: "com.buffer.buffer.Buffer"))

		#expect(item is NSNull)
	}

	@Test func articleActivityItemSourceFallsBackToEmptySubject() {
		let source = ArticleActivityItemSource(url: URL(string: "https://netnewswire.com/story")!, subject: nil)

		#expect(source.activityViewController(makeActivityViewController(), subjectForActivityType: nil) == "")
	}

	@Test func titleItemSourcePlaceholderIsNeverNullWhenTitleIsMissing() {
		let source = TitleActivityItemSource(title: nil)
		let placeholder = source.activityViewControllerPlaceholderItem(makeActivityViewController())
		#expect(placeholder as? String == "")
		#expect(!(placeholder is NSNull))
	}

	@Test func articleActivityItemSourceProvidesLinkMetadata() {
		let url = URL(string: "https://netnewswire.com/story")!
		let source = ArticleActivityItemSource(url: url, subject: "Test Story")
		let metadata = source.activityViewControllerLinkMetadata(makeActivityViewController())
		#expect(metadata?.url == url)
		#expect(metadata?.originalURL == url)
		#expect(metadata?.title == "Test Story")
	}

	@Test func shareSheetPresentationWithNilAndNonNilTitleDoesNotCrash() async throws {
		let host = UIViewController()
		let windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
		let window = windowScene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
		window.rootViewController = host
		window.makeKeyAndVisible()

		for title in ["Test Story", nil] as [String?] {
			let itemSource = ArticleActivityItemSource(url: URL(string: "https://netnewswire.com/story")!, subject: title)
			let vc = UIActivityViewController(activityItems: [itemSource], applicationActivities: nil)
			if let popover = vc.popoverPresentationController {
				popover.sourceView = host.view
				popover.sourceRect = CGRect(x: host.view.bounds.midX, y: host.view.bounds.midY, width: 1, height: 1)
				popover.permittedArrowDirections = []
			}
			host.present(vc, animated: false)
			try await Task.sleep(for: .milliseconds(400))
			vc.dismiss(animated: false)
		}
	}

	private func makeActivityViewController() -> UIActivityViewController {
		UIActivityViewController(activityItems: [URL(string: "https://netnewswire.com")!], applicationActivities: nil)
	}
}
