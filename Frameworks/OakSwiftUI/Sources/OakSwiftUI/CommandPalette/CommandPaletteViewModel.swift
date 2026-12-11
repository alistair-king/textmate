import AppKit
import Combine

public enum PaletteMode: String, CaseIterable, Sendable {
	case recentProjects
	case commands
	case symbols
	case bundleEditor
	case goToLine
	case findInProject
	case settings

	public var prefix: Character? {
		switch self {
		case .recentProjects: return nil
		case .commands:       return ">"
		case .symbols:        return "@"
		case .bundleEditor:   return "#"
		case .goToLine:       return ":"
		case .findInProject:  return "/"
		case .settings:       return "~"
		}
	}

	public var label: String {
		switch self {
		case .recentProjects: return "Recent Projects"
		case .commands:       return "Commands"
		case .symbols:        return "Symbols"
		case .bundleEditor:   return "Bundles"
		case .goToLine:       return "Go to Line"
		case .findInProject:  return "Find"
		case .settings:       return "Settings"
		}
	}

	public var placeholder: String {
		switch self {
		case .recentProjects: return "Search recent projects..."
		case .commands:       return "Search commands..."
		case .symbols:        return "Search symbols..."
		case .bundleEditor:   return "Search bundles..."
		case .goToLine:       return "Type a line number..."
		case .findInProject:  return "Search in project..."
		case .settings:       return "Search settings..."
		}
	}

	public var intValue: Int {
		switch self {
		case .recentProjects: return 0
		case .commands:       return 1
		case .symbols:        return 2
		case .bundleEditor:   return 3
		case .goToLine:       return 4
		case .findInProject:  return 5
		case .settings:       return 6
		}
	}

	public init?(prefix: Character) {
		guard let mode = PaletteMode.allCases.first(where: { $0.prefix == prefix }) else {
			return nil
		}
		self = mode
	}
}

public struct RankedItem: Identifiable, Sendable {
	public let item: OakCommandPaletteItem
	public let matchedIndices: [Int]
	public let score: Double
	public var id: UUID { item.id }
}

public struct FrecencyEntry {
	public var count: Int
	public var lastUsed: TimeInterval

	public init(count: Int, lastUsed: TimeInterval) {
		self.count = count
		self.lastUsed = lastUsed
	}
}

@MainActor
public class CommandPaletteViewModel: ObservableObject {
	@Published public var filterText: String = "" {
		didSet { processFilterChange() }
	}
	@Published public private(set) var activeMode: PaletteMode = .recentProjects
	@Published public private(set) var filteredItems: [RankedItem] = []
	@Published public var selectedIndex: Int = 0

	public var onItemSelected: ((OakCommandPaletteItem) -> Void)?
	public var onDismiss: (() -> Void)?
	public var onModeSwitch: ((PaletteMode) -> [OakCommandPaletteItem])?
	public var onSearchDocument: ((String) -> [OakCommandPaletteItem])?
	public var onNewProject: (() -> Void)?
	public var onAddProject: (() -> Void)?
	public var onAddFolderAsProject: ((OakCommandPaletteItem) -> Void)?
	public var onNewWorktree: ((OakCommandPaletteItem) -> Void)?
	public var onRenameProject: ((OakCommandPaletteItem) -> Void)?
	public var onRemoveProject: ((OakCommandPaletteItem) -> Void)?
	public var onRemoveWorktree: ((OakCommandPaletteItem) -> Void)?

	private var itemsByMode: [PaletteMode: [OakCommandPaletteItem]] = [:]
	public private(set) var frecencyData: [String: FrecencyEntry] = [:]

	public init() {}

	public var queryText: String {
		guard let prefix = activeMode.prefix, filterText.first == prefix else {
			return filterText
		}
		return String(filterText.dropFirst())
	}

	public func setItems(_ items: [OakCommandPaletteItem], forMode mode: PaletteMode) {
		itemsByMode[mode] = items
		if mode == activeMode {
			applyFilter()
		}
	}

	public func updateProjects(_ items: [OakCommandPaletteItem]) {
		let selection = selectedItem?.actionIdentifier
		let previousIndex = selectedIndex
		setItems(items, forMode: .recentProjects)
		if activeMode == .recentProjects {
			selectedIndex = filteredItems.firstIndex { $0.item.actionIdentifier == selection } ?? min(previousIndex, max(filteredItems.count - 1, 0))
		}
	}

	public func selectNext() {
		if selectedIndex < filteredItems.count - 1 {
			selectedIndex += 1
		}
	}

	public func selectPrevious() {
		if selectedIndex > 0 {
			selectedIndex -= 1
		}
	}

	public func acceptSelection() {
		guard selectedIndex >= 0, selectedIndex < filteredItems.count else { return }
		let item = filteredItems[selectedIndex].item
		guard item.enabled else { return }
		onItemSelected?(item)
	}

	public func requestDismiss() {
		onDismiss?()
	}

	public func updateFrecency(for identifier: String, at timestamp: TimeInterval? = nil) {
		let ts = timestamp ?? Date().timeIntervalSinceReferenceDate
		var entry = frecencyData[identifier] ?? FrecencyEntry(count: 0, lastUsed: ts)
		entry.count += 1
		entry.lastUsed = ts
		frecencyData[identifier] = entry
	}

	public func frecencyBoost(for identifier: String) -> Double {
		guard let entry = frecencyData[identifier] else { return 0 }
		let now = Date().timeIntervalSinceReferenceDate
		let hoursSinceLastUse = (now - entry.lastUsed) / 3600.0
		return Double(min(entry.count, 20)) * exp(-hoursSinceLastUse / 168.0)
	}

	public func loadFrecency(_ data: [String: FrecencyEntry]) {
		frecencyData = data
	}

	public var selectedItem: OakCommandPaletteItem? {
		guard selectedIndex >= 0, selectedIndex < filteredItems.count else { return nil }
		return filteredItems[selectedIndex].item
	}

	private func processFilterChange() {
		let newMode: PaletteMode
		if let first = filterText.first, let mode = PaletteMode(prefix: first) {
			newMode = mode
		} else {
			newMode = .recentProjects
		}

		if newMode != activeMode {
			activeMode = newMode
			// goToLine generates synthetic items — no delegate needed
			if newMode != .goToLine {
				// Settings always re-fetch (titles change based on toggle state)
				let shouldRefresh = newMode == .settings || itemsByMode[newMode] == nil
				if shouldRefresh, let items = onModeSwitch?(newMode) {
					itemsByMode[newMode] = items.isEmpty ? nil : items
				}
			}
		}

		// Find mode searches the current document — re-query on every keystroke
		if activeMode == .findInProject {
			let q = queryText
			if !q.isEmpty, let items = onSearchDocument?(q), !items.isEmpty {
				itemsByMode[.findInProject] = items
			} else {
				itemsByMode[.findInProject] = nil
			}
		}

		applyFilter()
		selectedIndex = 0
	}

	private func applyFilter() {
		let query = queryText

		// GoToLine generates a synthetic item from the query
		if activeMode == .goToLine {
			filteredItems = goToLineItems(query: query)
			return
		}

		guard let storedItems = itemsByMode[activeMode] else {
			filteredItems = []
			return
		}
		let items = storedItems

		if query.isEmpty {
			filteredItems = groupProjects(items.map { RankedItem(item: $0, matchedIndices: [], score: 0) })
			return
		}

		let matches = items
			.compactMap { item -> RankedItem? in
				let titleMatch = FuzzyMatcher.score(item.title, query: query)
				let searchMatch = item.searchText.isEmpty ? nil : FuzzyMatcher.score(item.searchText, query: query)
				guard let result = titleMatch ?? searchMatch else { return nil }
				let frecency = frecencyBoost(for: item.actionIdentifier)
				let combinedScore = Double(result.score) * (1.0 + frecency) * (titleMatch == nil ? 0.6 : 1.0)
				return RankedItem(item: item, matchedIndices: titleMatch?.matchedIndices ?? [], score: combinedScore)
			}
			.sorted { $0.score > $1.score }
		filteredItems = groupProjects(matches)
	}

	// Group after ranking: projects keep their recency/best-match order, and
	// matching workspaces stay together. Headers are presentation only and
	// never take up a keyboard selection index.
	private func groupProjects(_ items: [RankedItem]) -> [RankedItem] {
		guard activeMode == .recentProjects else { return items }
		var keys: [String] = []
		var groups: [String: [RankedItem]] = [:]
		for ranked in items {
			let group = ranked.item.projectGroupIdentifier
			let key = group.isEmpty ? "item:\(ranked.item.actionIdentifier)" : "group:\(group)"
			if groups[key] == nil { keys.append(key) }
			groups[key, default: []].append(ranked)
		}
		// A project's heading leads its group, also when a search matched only worktrees.
		let headings = (itemsByMode[.recentProjects] ?? []).filter(\.isProjectHeading)
		for key in keys {
			guard var group = groups[key], let first = group.first, !first.item.projectContainerPath.isEmpty else { continue }
			if let index = group.firstIndex(where: \.item.isProjectHeading) {
				group.insert(group.remove(at: index), at: 0)
			} else if let heading = headings.first(where: { $0.projectGroupIdentifier == first.item.projectGroupIdentifier }) {
				group.insert(RankedItem(item: heading, matchedIndices: [], score: 0), at: 0)
			}
			groups[key] = group
		}
		// Registered projects first, then recent folders, each in ranked order.
		let ordered = keys.filter { !(groups[$0]?.first?.item.isRecentFolder ?? false) } + keys.filter { groups[$0]?.first?.item.isRecentFolder ?? false }
		return ordered.flatMap { groups[$0] ?? [] }
	}

	// The first recent folder, which the view heads with "Recent Folders".
	public func startsRecentFolders(at index: Int) -> Bool {
		guard activeMode == .recentProjects, filteredItems.indices.contains(index), filteredItems[index].item.isRecentFolder else { return false }
		return index == 0 || !filteredItems[index - 1].item.isRecentFolder
	}

	// A heading drawn above a recent folder's worktrees; a registered project has its own heading row.
	public func startsProjectGroup(at index: Int) -> Bool {
		guard activeMode == .recentProjects, filteredItems.indices.contains(index), filteredItems[index].item.projectContainerPath.isEmpty else { return false }
		guard hasMultipleProjectWorkspaces(filteredItems[index].item) else { return false }
		let group = filteredItems[index].item.projectGroupIdentifier
		return !group.isEmpty && (index == 0 || filteredItems[index - 1].item.projectGroupIdentifier != group)
	}

	public func hasMultipleProjectWorkspaces(_ item: OakCommandPaletteItem) -> Bool {
		guard item.category == .recentProject, !item.projectGroupIdentifier.isEmpty else { return false }
		// Count the known checkouts, not just the current search matches. A
		// branch/path search must not make a multi-worktree project collapse.
		let siblings = (itemsByMode[.recentProjects] ?? []).filter { $0.projectGroupIdentifier == item.projectGroupIdentifier && !$0.isProjectHeading }
		return Set(siblings.map(\.actionIdentifier) + item.projectWorkspaceIdentifiers).count > 1
	}

	public func isCompactProject(_ item: OakCommandPaletteItem) -> Bool {
		item.category == .recentProject && !item.projectGroupIdentifier.isEmpty && item.projectContainerPath.isEmpty && !hasMultipleProjectWorkspaces(item)
	}

	// Worktree rows under a heading are indented beside a guide line.
	public func isIndented(_ item: OakCommandPaletteItem) -> Bool {
		!item.isProjectHeading && (!item.projectContainerPath.isEmpty || hasMultipleProjectWorkspaces(item))
	}

	public func projectGroupCaption(for identifier: String) -> String {
		let total = (itemsByMode[.recentProjects] ?? []).filter { $0.projectGroupIdentifier == identifier && !$0.isProjectHeading }.count
		let visible = filteredItems.filter { $0.item.projectGroupIdentifier == identifier && !$0.item.isProjectHeading }.count
		if visible != total { return "\(visible) of \(total) workspaces" }
		return "\(total) workspace\(total == 1 ? "" : "s")"
	}

	private func goToLineItems(query: String) -> [RankedItem] {
		let lineStr = query.isEmpty ? "..." : query
		let title = "Go to line \(lineStr)"
		let item = OakCommandPaletteItem(
			title: title, subtitle: "", keyEquivalent: "",
			category: .goToLine, actionIdentifier: "line:\(query)")
		return [RankedItem(item: item, matchedIndices: [], score: 0)]
	}

	// findInProject is no longer synthetic — items are provided by the delegate
}
