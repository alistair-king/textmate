import AppKit

@MainActor @objc public protocol OakCommandPaletteDelegate: AnyObject {
	func commandPaletteDidSelectItem(_ item: OakCommandPaletteItem)
	func commandPaletteDidDismiss()
	func commandPaletteRequestItems(forMode mode: Int) -> [OakCommandPaletteItem]
	func commandPaletteSearchDocument(_ query: String) -> [OakCommandPaletteItem]
	// Project actions; the palette is dismissed before these are sent.
	func commandPaletteRequestNewProject()
	func commandPaletteRequestAddProject()
	func commandPaletteRequestAddFolderAsProject(_ item: OakCommandPaletteItem)
	func commandPaletteRequestNewWorktree(_ item: OakCommandPaletteItem)
	func commandPaletteRequestRenameProject(_ item: OakCommandPaletteItem)
	func commandPaletteRequestRemoveProject(_ item: OakCommandPaletteItem)
	func commandPaletteRequestRemoveWorktree(_ item: OakCommandPaletteItem)
}
