//
//  RillinkEditFoldersViewController.swift
//  Rillink-iOS
//
//  Clean modal for reordering, renaming, adding, and safely deleting RSS folders (Spec Sections 4.3 & 10).
//

import UIKit
import Account

@MainActor final class RillinkEditFoldersViewController: UITableViewController {

	private var folders: [Folder] = []
	var onRequestAddFolder: (() -> Void)?

	init() {
		super.init(style: .insetGrouped)
	}

	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	override func viewDidLoad() {
		super.viewDidLoad()
		title = NSLocalizedString("Edit Folders", comment: "Edit Folders title")
		tableView.isEditing = true
		tableView.allowsSelectionDuringEditing = true

		navigationItem.leftBarButtonItem = UIBarButtonItem(
			barButtonSystemItem: .add,
			target: self,
			action: #selector(didTapAdd)
		)
		navigationItem.rightBarButtonItem = UIBarButtonItem(
			barButtonSystemItem: .done,
			target: self,
			action: #selector(didTapDone)
		)

		loadFolders()
	}

	private func loadFolders() {
		var collected: [Folder] = []
		for account in AccountManager.shared.sortedActiveAccounts {
			if let accountFolders = account.folders {
				collected.append(contentsOf: accountFolders)
			}
		}
		let order = AppDefaults.customFolderOrder
		collected.sort { lhs, rhs in
			let lk = folderKey(lhs)
			let rk = folderKey(rhs)
			let li = order.firstIndex(of: lk)
			let ri = order.firstIndex(of: rk)
			switch (li, ri) {
			case let (l?, r?): return l < r
			case (_?, nil): return true
			case (nil, _?): return false
			case (nil, nil): return lhs.nameForDisplay.localizedStandardCompare(rhs.nameForDisplay) == .orderedAscending
			}
		}
		folders = collected
		tableView.reloadData()
	}

	private func folderKey(_ folder: Folder) -> String {
		"\(folder.account?.accountID ?? "")::\(folder.folderID)"
	}

	private func persistOrder() {
		AppDefaults.customFolderOrder = folders.map { folderKey($0) }
	}

	@objc private func didTapAdd() {
		dismiss(animated: true) { [onRequestAddFolder] in
			onRequestAddFolder?()
		}
	}

	@objc private func didTapDone() {
		persistOrder()
		dismiss(animated: true)
	}

	// MARK: - Table Data Source

	override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
		folders.count
	}

	override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
		let cell = tableView.dequeueReusableCell(withIdentifier: "FolderRow") ?? UITableViewCell(style: .subtitle, reuseIdentifier: "FolderRow")
		let folder = folders[indexPath.row]
		cell.textLabel?.text = folder.nameForDisplay
		let feedCount = folder.topLevelFeeds.count
		cell.detailTextLabel?.text = String(format: NSLocalizedString("%d subscriptions", comment: "Folder feed count"), feedCount)
		cell.detailTextLabel?.textColor = DesignTokens.Colors.textMetadata
		return cell
	}

	override func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
		true
	}

	override func tableView(_ tableView: UITableView, moveRowAt sourceIndexPath: IndexPath, to destinationIndexPath: IndexPath) {
		let moved = folders.remove(at: sourceIndexPath.row)
		folders.insert(moved, at: destinationIndexPath.row)
		persistOrder()
	}

	override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
		tableView.deselectRow(at: indexPath, animated: true)
		let folder = folders[indexPath.row]
		promptRename(folder: folder)
	}

	override func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
		guard editingStyle == .delete else {
			return
		}
		let folder = folders[indexPath.row]
		confirmDelete(folder: folder)
	}

	private func promptRename(folder: Folder) {
		let alert = UIAlertController(
			title: NSLocalizedString("Rename Folder", comment: "Rename folder"),
			message: nil,
			preferredStyle: .alert
		)
		alert.addTextField { field in
			field.text = folder.nameForDisplay
			field.placeholder = NSLocalizedString("Folder Name", comment: "Folder name")
			field.autocapitalizationType = .words
		}
		alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Cancel"), style: .cancel))
		alert.addAction(UIAlertAction(title: NSLocalizedString("Rename", comment: "Rename"), style: .default) { [weak self] _ in
			guard let newName = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
				  !newName.isEmpty,
				  let account = folder.account else {
				return
			}
			Task { @MainActor in
				try? await account.renameFolder(folder, to: newName)
				self?.loadFolders()
			}
		})
		present(alert, animated: true)
	}

	private func confirmDelete(folder: Folder) {
		let alert = UIAlertController(
			title: String(format: NSLocalizedString("Delete “%@”?", comment: "Delete folder confirmation"), folder.nameForDisplay),
			message: NSLocalizedString("Choose whether to keep the feeds in this folder as unfiled subscriptions or remove them.", comment: "Delete folder message"),
			preferredStyle: .actionSheet
		)
		// Spec Section 4.3: default to preserving feeds & moving them to unfiled area
		alert.addAction(UIAlertAction(title: NSLocalizedString("Delete Folder (Keep Feeds)", comment: "Delete folder keep feeds"), style: .default) { [weak self] _ in
			guard let account = folder.account else {
				return
			}
			let feeds = Array(folder.topLevelFeeds)
			Task { @MainActor in
				for feed in feeds {
					await withCheckedContinuation { continuation in
						account.moveFeed(feed, from: folder, to: account) { _ in
							continuation.resume()
						}
					}
				}
				account.removeFolder(folder) { _ in
					Task { @MainActor in
						self?.loadFolders()
					}
				}
			}
		})
		alert.addAction(UIAlertAction(title: NSLocalizedString("Delete Folder & Unsubscribe", comment: "Delete folder and feeds"), style: .destructive) { [weak self] _ in
			folder.account?.removeFolder(folder) { _ in
				Task { @MainActor in
					self?.loadFolders()
				}
			}
		})
		alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: "Cancel"), style: .cancel))
		present(alert, animated: true)
	}
}
