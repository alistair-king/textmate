import AppKit

@objc public enum OakCommandPaletteCategory: Int, Sendable {
	case menuAction = 0
	case bundleCommand
	case recentProject
	case symbol
	case bundleEditor
	case goToLine
	case findInProject
	case setting
}

@MainActor @objc public class OakCommandPaletteItem: NSObject, Identifiable {
	public let id = UUID()
	@objc public let title: String
	@objc public let subtitle: String
	@objc public let keyEquivalent: String
	@objc public let category: OakCommandPaletteCategory
	@objc public let actionIdentifier: String
	@objc public var icon: NSImage?
	@objc public var enabled: Bool = true
	@objc public var searchText: String = ""
	@objc public var statusText: String = ""
	@objc public var gitBranch: String = ""
	@objc public var projectGroupIdentifier: String = ""
	@objc public var projectGroupTitle: String = ""
	@objc public var projectGroupPath: String = ""
	@objc public var projectWorkspaceIdentifiers: [String] = []
	@objc public var workspaceAliases: [String] = []
	// A new worktree can be added beside this project's main checkout.
	@objc public var canAddWorktree: Bool = false
	// The registered project (container folder) this worktree belongs to; empty for a recent folder.
	@objc public var projectContainerPath: String = ""
	// A folder opened outside any registered project, listed after the projects.
	@objc public var isRecentFolder: Bool = false
	// A registered project's own row, heading its worktrees; choosing it opens the last-used one.
	@objc public var isProjectHeading: Bool = false
	// A registered project's linked worktree (not its main checkout), which Remove Worktree… deletes.
	@objc public var canRemoveWorktree: Bool = false
	@objc public weak var sourceMenuItem: NSMenuItem?

	@objc public init(title: String, subtitle: String, keyEquivalent: String,
	                  category: OakCommandPaletteCategory, actionIdentifier: String) {
		self.title = title
		self.subtitle = subtitle
		self.keyEquivalent = keyEquivalent
		self.category = category
		self.actionIdentifier = actionIdentifier
		super.init()
	}

	public var categorySymbolName: String {
		switch category {
		case .menuAction:     return "terminal.fill"
		case .bundleCommand:  return "terminal.fill"
		case .recentProject:  return projectGroupIdentifier.isEmpty ? "folder.fill" : "arrow.triangle.branch"
		case .symbol:         return "number"
		case .bundleEditor:   return "puzzlepiece.fill"
		case .goToLine:       return "text.cursor"
		case .findInProject:  return "magnifyingglass"
		case .setting:        return "gearshape"
		@unknown default:     return "questionmark.square"
		}
	}
}
