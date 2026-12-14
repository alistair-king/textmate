import Foundation
import Testing
@testable import OakSwiftUI

@MainActor
@Suite("CommandPaletteViewModel")
struct CommandPaletteViewModelTests {
	@Test func defaultModeIsRecentProjects() {
		let vm = CommandPaletteViewModel()
		#expect(vm.activeMode == .recentProjects)
	}

	@Test func typingGreaterThanSwitchesToCommandsMode() {
		let vm = CommandPaletteViewModel()
		vm.filterText = ">format"
		#expect(vm.activeMode == .commands)
		#expect(vm.queryText == "format")
	}

	@Test func typingAtSwitchesToSymbolsMode() {
		let vm = CommandPaletteViewModel()
		vm.filterText = "@viewDidLoad"
		#expect(vm.activeMode == .symbols)
		#expect(vm.queryText == "viewDidLoad")
	}

	@Test func typingColonSwitchesToGoToLineMode() {
		let vm = CommandPaletteViewModel()
		vm.filterText = ":42"
		#expect(vm.activeMode == .goToLine)
		#expect(vm.queryText == "42")
	}

	@Test func typingTildeSwitchesToSettingsMode() {
		let vm = CommandPaletteViewModel()
		vm.filterText = "~wrap"
		#expect(vm.activeMode == .settings)
		#expect(vm.queryText == "wrap")
	}

	@Test func typingSlashSwitchesToFindMode() {
		let vm = CommandPaletteViewModel()
		vm.filterText = "/auth"
		#expect(vm.activeMode == .findInProject)
		#expect(vm.queryText == "auth")
	}

	@Test func typingHashSwitchesToBundleEditorMode() {
		let vm = CommandPaletteViewModel()
		vm.filterText = "#ruby"
		#expect(vm.activeMode == .bundleEditor)
		#expect(vm.queryText == "ruby")
	}

	@Test func emptyFilterDefaultsToRecentProjects() {
		let vm = CommandPaletteViewModel()
		vm.filterText = ">test"
		vm.filterText = ""
		#expect(vm.activeMode == .recentProjects)
	}

	@Test func fuzzyFilteringWorks() {
		let vm = CommandPaletteViewModel()
		let items = [
			OakCommandPaletteItem(title: "Format File", subtitle: "", keyEquivalent: "", category: .menuAction, actionIdentifier: "menu:formatFile:"),
			OakCommandPaletteItem(title: "Find in Project", subtitle: "", keyEquivalent: "", category: .menuAction, actionIdentifier: "menu:findInProject:"),
			OakCommandPaletteItem(title: "Open Recent", subtitle: "", keyEquivalent: "", category: .menuAction, actionIdentifier: "menu:openRecent:"),
		]
		vm.setItems(items, forMode: .commands)
		vm.filterText = ">fmt"
		#expect(vm.filteredItems.count == 1)
		#expect(vm.filteredItems.first?.item.title == "Format File")
	}

	@Test func frecencyBoostIncreasesScoreForRecentItems() {
		let vm = CommandPaletteViewModel()
		let now = Date().timeIntervalSinceReferenceDate

		vm.updateFrecency(for: "menu:formatFile:", at: now)
		vm.updateFrecency(for: "menu:formatFile:", at: now)
		vm.updateFrecency(for: "menu:formatFile:", at: now)

		let boost = vm.frecencyBoost(for: "menu:formatFile:")
		#expect(boost > 0)
	}

	@Test func frecencyBoostDecaysOverTime() {
		let vm = CommandPaletteViewModel()
		let now = Date().timeIntervalSinceReferenceDate
		let oneWeekAgo = now - 168 * 3600

		vm.updateFrecency(for: "old", at: oneWeekAgo)
		vm.updateFrecency(for: "recent", at: now)

		let oldBoost = vm.frecencyBoost(for: "old")
		let recentBoost = vm.frecencyBoost(for: "recent")
		#expect(recentBoost > oldBoost)
	}

	@Test func selectionNavigationWorks() {
		let vm = CommandPaletteViewModel()
		let items = [
			OakCommandPaletteItem(title: "Aa", subtitle: "", keyEquivalent: "", category: .menuAction, actionIdentifier: "a"),
			OakCommandPaletteItem(title: "Bb", subtitle: "", keyEquivalent: "", category: .menuAction, actionIdentifier: "b"),
			OakCommandPaletteItem(title: "Cc", subtitle: "", keyEquivalent: "", category: .menuAction, actionIdentifier: "c"),
		]
		vm.setItems(items, forMode: .commands)
		vm.filterText = ">"
		#expect(vm.selectedIndex == 0)
		vm.selectNext()
		#expect(vm.selectedIndex == 1)
		vm.selectNext()
		#expect(vm.selectedIndex == 2)
		vm.selectNext()
		#expect(vm.selectedIndex == 2)
		vm.selectPrevious()
		#expect(vm.selectedIndex == 1)
	}

	@Test func projectsSearchBranchesAndPaths() {
		let vm = CommandPaletteViewModel()
		let item = OakCommandPaletteItem(title: "textmate · topic/palette", subtitle: "~/hidden/location", keyEquivalent: "", category: .recentProject, actionIdentifier: "project:/hidden/location")
		item.searchText = "/hidden/location topic/palette"
		vm.setItems([item], forMode: .recentProjects)
		vm.filterText = "palette"
		#expect(vm.filteredItems.count == 1)
		#expect(!vm.filteredItems[0].matchedIndices.isEmpty)
		vm.filterText = "hidden"
		#expect(vm.filteredItems.count == 1)
		#expect(vm.filteredItems[0].matchedIndices.isEmpty)
	}

	@Test func projectRefreshPreservesSearchAndSelectedWorkspace() {
		let vm = CommandPaletteViewModel()
		func item(_ path: String, _ branch: String) -> OakCommandPaletteItem {
			OakCommandPaletteItem(title: "textmate · \(branch)", subtitle: path, keyEquivalent: "", category: .recentProject, actionIdentifier: "project:\(path)")
		}
		vm.setItems([item("/a", "main"), item("/b", "feature")], forMode: .recentProjects)
		vm.filterText = "textmate"
		vm.selectNext()
		let selected = vm.selectedItem?.actionIdentifier
		vm.updateProjects([item("/new", "discovered"), item("/b", "new-branch"), item("/a", "main")])
		#expect(vm.filterText == "textmate")
		#expect(vm.selectedItem?.actionIdentifier == selected)
		#expect(vm.selectedItem?.title == "textmate · new-branch")
	}

	@Test func projectRefreshDoesNotChangeCommandMode() {
		let vm = CommandPaletteViewModel()
		let command = OakCommandPaletteItem(title: "Build", subtitle: "", keyEquivalent: "", category: .menuAction, actionIdentifier: "menu:build")
		vm.setItems([command], forMode: .commands)
		vm.filterText = ">build"
		vm.updateProjects([])
		#expect(vm.activeMode == .commands)
		#expect(vm.selectedItem?.actionIdentifier == "menu:build")
	}

	private func workspace(_ path: String, branch: String, repository: String) -> OakCommandPaletteItem {
		let item = OakCommandPaletteItem(title: "textmate · \(branch)", subtitle: path, keyEquivalent: "", category: .recentProject, actionIdentifier: "project:\(path)")
		item.projectGroupIdentifier = repository
		item.projectGroupTitle = "textmate"
		item.projectGroupPath = repository
		item.gitBranch = branch
		item.searchText = "\(path) \(repository)"
		return item
	}

	@Test func relatedWorkspacesStayTogetherAndHeadersAreNotSelectable() {
		let vm = CommandPaletteViewModel()
		vm.setItems([
			workspace("/a/main", branch: "main", repository: "/a"),
			workspace("/b/main", branch: "main", repository: "/b"),
			workspace("/a/feature", branch: "feature", repository: "/a"),
		], forMode: .recentProjects)
		#expect(vm.filteredItems.map(\.item.actionIdentifier) == ["project:/a/main", "project:/a/feature", "project:/b/main"])
		#expect(vm.startsProjectGroup(at: 0))
		#expect(!vm.startsProjectGroup(at: 1))
		#expect(!vm.startsProjectGroup(at: 2))
		#expect(vm.isCompactProject(vm.filteredItems[2].item))
		#expect(vm.projectGroupCaption(for: "/a") == "2 workspaces")
		vm.selectNext()
		#expect(vm.selectedItem?.actionIdentifier == "project:/a/feature")
		vm.selectNext()
		#expect(vm.selectedItem?.actionIdentifier == "project:/b/main")
	}

	@Test func searchKeepsMatchingWorkspacesGroupedAndCountsSiblings() {
		let vm = CommandPaletteViewModel()
		vm.setItems([
			workspace("/a/main", branch: "main", repository: "/a"),
			workspace("/b/main", branch: "main", repository: "/b"),
			workspace("/a/unique", branch: "unique", repository: "/a"),
		], forMode: .recentProjects)
		vm.filterText = "textmate"
		#expect(vm.filteredItems[0].item.projectGroupIdentifier == vm.filteredItems[1].item.projectGroupIdentifier)
		vm.filterText = "unique"
		#expect(vm.filteredItems.count == 1)
		#expect(vm.startsProjectGroup(at: 0))
		#expect(vm.projectGroupCaption(for: "/a") == "1 of 2 workspaces")
	}

	@Test func repositoriesWithTheSameNameRemainSeparateGroups() {
		let vm = CommandPaletteViewModel()
		vm.setItems([
			workspace("/first/textmate", branch: "main", repository: "/first/textmate"),
			workspace("/second/textmate", branch: "main", repository: "/second/textmate"),
		], forMode: .recentProjects)
		#expect(!vm.startsProjectGroup(at: 0))
		#expect(!vm.startsProjectGroup(at: 1))
		#expect(vm.filteredItems.allSatisfy { vm.isCompactProject($0.item) })
		#expect(vm.projectGroupCaption(for: "/first/textmate") == "1 workspace")
	}

	@Test func groupingRefreshPreservesTheSelectedWorkspace() {
		let vm = CommandPaletteViewModel()
		let main = workspace("/a/main", branch: "main", repository: "")
		let other = workspace("/b/main", branch: "main", repository: "")
		let feature = workspace("/a/feature", branch: "feature", repository: "")
		vm.setItems([main, other, feature], forMode: .recentProjects)
		vm.selectNext()
		vm.selectNext()
		vm.updateProjects([
			workspace("/a/main", branch: "main", repository: "/a"),
			workspace("/b/main", branch: "main", repository: "/b"),
			workspace("/a/feature", branch: "feature", repository: "/a"),
		])
		#expect(vm.selectedIndex == 1)
		#expect(vm.selectedItem?.actionIdentifier == "project:/a/feature")
	}

	@Test func singleCheckoutIsCompactAndDoesNotHaveASeparateHeading() {
		let vm = CommandPaletteViewModel()
		let item = workspace("/project", branch: "main", repository: "/project")
		item.projectWorkspaceIdentifiers = [item.actionIdentifier]
		vm.setItems([item], forMode: .recentProjects)
		#expect(vm.isCompactProject(item))
		#expect(!vm.startsProjectGroup(at: 0))
		#expect(!vm.hasMultipleProjectWorkspaces(item))
	}

	@Test func multiWorktreeLayoutRemainsExpandedWhenSearchMatchesOneCheckout() {
		let vm = CommandPaletteViewModel()
		let main = workspace("/project", branch: "main", repository: "/project")
		let feature = workspace("/feature", branch: "feature", repository: "/project")
		vm.setItems([main, feature], forMode: .recentProjects)
		vm.filterText = "feature"
		#expect(vm.filteredItems.count == 1)
		#expect(vm.startsProjectGroup(at: 0))
		#expect(!vm.isCompactProject(feature))
		feature.projectWorkspaceIdentifiers = [main.actionIdentifier, feature.actionIdentifier]
		vm.updateProjects([feature])
		#expect(vm.hasMultipleProjectWorkspaces(feature))
		#expect(!vm.isCompactProject(feature))
	}

	// Registered projects come first, recent folders after them under their own
	// heading, also when a recent folder ranks higher in a search.
	@Test func recentFoldersFollowRegisteredProjects() {
		let vm = CommandPaletteViewModel()
		let folder = workspace("/scratch", branch: "", repository: "")
		folder.isRecentFolder = true
		let (heading, main, feature) = registeredProject()
		let outside = workspace("/elsewhere/agent", branch: "agent", repository: "recent:/textmate/develop")
		outside.isRecentFolder = true
		vm.setItems([folder, main, outside, heading, feature], forMode: .recentProjects)
		#expect(vm.filteredItems.map(\.item.actionIdentifier) == ["projectgroup:/textmate", "project:/textmate/develop", "project:/textmate/feature", "project:/scratch", "project:/elsewhere/agent"])
		#expect(!vm.startsProjectGroup(at: 0)) // the heading is a row of its own
		#expect(!vm.startsRecentFolders(at: 0))
		#expect(vm.startsRecentFolders(at: 3))
		#expect(!vm.startsRecentFolders(at: 4))
		#expect(vm.projectGroupCaption(for: "/textmate/develop") == "2 workspaces")

		vm.filterText = "scratch"
		#expect(vm.filteredItems.map(\.item.actionIdentifier) == ["project:/scratch"])
		#expect(vm.startsRecentFolders(at: 0))

		// Keyboard order follows what is shown; the Recent Folders heading takes no index.
		vm.filterText = ""
		vm.selectNext(); vm.selectNext(); vm.selectNext()
		#expect(vm.selectedItem?.actionIdentifier == "project:/scratch")
	}

	// A registered project's heading is a selectable row leading its worktrees,
	// kept when a search matches only a worktree, and each project has one,
	// also with a single worktree.
	@Test func projectHeadingsAreSelectableRows() {
		let vm = CommandPaletteViewModel()
		let (heading, main, feature) = registeredProject()
		vm.setItems([main, feature, heading], forMode: .recentProjects)
		#expect(vm.filteredItems.first?.item.isProjectHeading == true)
		#expect(vm.selectedItem?.actionIdentifier == "projectgroup:/textmate")
		#expect(vm.isIndented(main) && vm.isIndented(feature) && !vm.isIndented(heading))
		#expect(!vm.isCompactProject(main))

		vm.filterText = "feature"
		#expect(vm.filteredItems.map(\.item.actionIdentifier) == ["projectgroup:/textmate", "project:/textmate/feature"])
		#expect(vm.projectGroupCaption(for: "/textmate/develop") == "1 of 2 workspaces")
		vm.selectNext()
		#expect(vm.selectedItem?.actionIdentifier == "project:/textmate/feature")

		vm.filterText = ""
		vm.setItems([heading, main], forMode: .recentProjects)
		#expect(vm.filteredItems.map(\.item.actionIdentifier) == ["projectgroup:/textmate", "project:/textmate/develop"])
		#expect(vm.isIndented(main))
	}

	private func registeredProject() -> (OakCommandPaletteItem, OakCommandPaletteItem, OakCommandPaletteItem) {
		let heading = OakCommandPaletteItem(title: "textmate", subtitle: "/textmate", keyEquivalent: "", category: .recentProject, actionIdentifier: "projectgroup:/textmate")
		heading.isProjectHeading = true
		heading.searchText = "textmate /textmate"
		let main = workspace("/textmate/develop", branch: "develop", repository: "/textmate/develop")
		let feature = workspace("/textmate/feature", branch: "feature", repository: "/textmate/develop")
		for item in [heading, main, feature] {
			item.projectGroupIdentifier = "/textmate/develop"
			item.projectContainerPath = "/textmate"
		}
		return (heading, main, feature)
	}

	@Test func withoutRecentFoldersThereIsNoHeading() {
		let vm = CommandPaletteViewModel()
		let main = workspace("/a/main", branch: "main", repository: "/a")
		main.projectContainerPath = "/a"
		vm.setItems([main], forMode: .recentProjects)
		#expect(!vm.startsRecentFolders(at: 0))
	}

	@Test func commandsStayAvailableBesideProjects() {
		let vm = CommandPaletteViewModel()
		let plain = workspace("/plain", branch: "", repository: "")
		plain.isRecentFolder = true
		let command = OakCommandPaletteItem(title: "Build", subtitle: "", keyEquivalent: "", category: .menuAction, actionIdentifier: "menu:build")
		vm.setItems([plain], forMode: .recentProjects)
		vm.setItems([command], forMode: .commands)
		vm.filterText = ">build"
		#expect(vm.selectedItem?.actionIdentifier == command.actionIdentifier)
		#expect(!vm.startsRecentFolders(at: 0))
		vm.filterText = ""
		#expect(vm.filteredItems.count == 1)
	}
}
