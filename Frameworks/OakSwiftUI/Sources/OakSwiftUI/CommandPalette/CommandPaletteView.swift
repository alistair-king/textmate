import SwiftUI

struct CommandPaletteView: View {
	@ObservedObject var viewModel: CommandPaletteViewModel
	@EnvironmentObject var theme: OakThemeEnvironment
	@FocusState private var isSearchFieldFocused: Bool

	var body: some View {
		VStack(spacing: 0) {
			searchField
			Divider()
			resultsList
		}
		.background {
			// Adjusting a semantic NSColor's alpha can resolve it under the
			// wrong appearance. Keep both colours dynamic; the system layer
			// underneath makes even translucent theme colours fully opaque.
			ZStack {
				Color(nsColor: .windowBackgroundColor)
				Color(nsColor: theme.backgroundColor)
			}
		}
		.clipShape(RoundedRectangle(cornerRadius: 6))
		.onKeyPress(.downArrow) { viewModel.selectNext(); return .handled }
		.onKeyPress(.upArrow) { viewModel.selectPrevious(); return .handled }
		.onKeyPress(.return) { viewModel.acceptSelection(); return .handled }
		.onKeyPress(.escape) { viewModel.requestDismiss(); return .handled }
		.onAppear { isSearchFieldFocused = true }
	}

	private var searchField: some View {
		HStack(spacing: 6) {
			if viewModel.activeMode != .recentProjects {
				modePill
			}
			TextField(viewModel.activeMode.placeholder, text: $viewModel.filterText)
				.textFieldStyle(.plain)
				.font(.system(size: theme.fontSize, design: .monospaced))
				.focused($isSearchFieldFocused)
			if viewModel.activeMode == .recentProjects {
				Menu {
					Button("New Project…") { viewModel.onNewProject?() }
					Button("Add Project…") { viewModel.onAddProject?() }
					if let item = viewModel.selectedItem, item.canAddWorktree {
						Button("New Worktree in \(item.projectGroupTitle)…") { viewModel.onNewWorktree?(item) }
					}
					if let item = viewModel.selectedItem, !item.projectContainerPath.isEmpty || item.isRecentFolder {
						Divider()
						projectActions(item)
					}
				} label: {
					Image(systemName: "ellipsis.circle")
				}
				.menuStyle(.borderlessButton)
				.fixedSize()
				.help("Project actions")
				.accessibilityLabel("Project actions")
			}
		}
		.padding(.horizontal, 12)
		.padding(.vertical, 8)
	}

	private var modePill: some View {
		Text(viewModel.activeMode.label)
			.font(.system(size: max(theme.fontSize - 2, 9), weight: .medium))
			.padding(.horizontal, 6)
			.padding(.vertical, 2)
			.background(Color.accentColor.opacity(0.2))
			.foregroundStyle(Color.accentColor)
			.clipShape(RoundedRectangle(cornerRadius: 4))
	}

	private var resultsList: some View {
		ScrollViewReader { proxy in
			ScrollView(.vertical) {
				LazyVStack(spacing: 0) {
					ForEach(Array(viewModel.filteredItems.enumerated()), id: \.element.id) { index, ranked in
						if viewModel.startsRecentFolders(at: index) {
							recentFoldersHeader
						}
						if viewModel.startsProjectGroup(at: index) {
							projectGroupHeader(ranked.item)
						}
						Group {
							if ranked.item.isProjectHeading {
								projectHeadingRow(ranked.item, isSelected: index == viewModel.selectedIndex)
							} else {
								CommandPaletteRowView(
									item: ranked.item,
									matchedIndices: ranked.matchedIndices,
									isSelected: index == viewModel.selectedIndex,
									isCompactProject: viewModel.isCompactProject(ranked.item)
								)
								.padding(.leading, viewModel.isIndented(ranked.item) ? 12 : 0)
								.overlay(alignment: .leading) {
									if viewModel.isIndented(ranked.item) {
										Rectangle().fill(Color.secondary.opacity(0.25)).frame(width: 1).padding(.leading, 4)
									}
								}
							}
						}
						.contextMenu {
							newWorktreeAction(ranked.item)
							projectActions(ranked.item)
						}
						.id(ranked.id)
						.contentShape(Rectangle())
						.onTapGesture {
							if ranked.item.enabled {
								viewModel.selectedIndex = index
								viewModel.acceptSelection()
							}
						}
					}
				}
				.padding(.vertical, 4)
				.padding(.horizontal, 4)
			}
			.frame(maxHeight: max(theme.fontSize * 2.4, 32) * 10 + 8)
			.onChange(of: viewModel.selectedIndex) { _, newValue in
				guard newValue < viewModel.filteredItems.count else { return }
				withAnimation(.easeOut(duration: 0.1)) {
					proxy.scrollTo(viewModel.filteredItems[newValue].id, anchor: .center)
				}
			}
		}
	}

	private func projectGroupHeader(_ item: OakCommandPaletteItem) -> some View {
		projectGroupLabel(item, isSelected: false)
			.contextMenu {
				newWorktreeAction(item)
				projectActions(item)
			}
	}

	// A registered project's own row: selectable, it opens the last-used worktree.
	private func projectHeadingRow(_ item: OakCommandPaletteItem, isSelected: Bool) -> some View {
		projectGroupLabel(item, isSelected: isSelected)
			.background(isSelected ? Color.accentColor : Color.clear)
			.foregroundStyle(isSelected ? Color(nsColor: .alternateSelectedControlTextColor) : Color(nsColor: theme.foregroundColor))
			.cornerRadius(4)
			.padding(.top, 4)
			.accessibilityAddTraits(.isButton)
			.accessibilityHint("Opens the project's last-used worktree")
	}

	private func projectGroupLabel(_ item: OakCommandPaletteItem, isSelected: Bool) -> some View {
		HStack(spacing: 8) {
			Image(systemName: "folder.fill")
				.foregroundStyle(.secondary)
			VStack(alignment: .leading, spacing: 1) {
				Text(item.projectGroupTitle)
					.font(.system(size: theme.fontSize, weight: .semibold))
					.lineLimit(1)
				Text(item.projectGroupPath)
					.font(.system(size: max(theme.fontSize - 2, 9), design: .monospaced))
					.foregroundStyle(.secondary)
					.lineLimit(1)
					.truncationMode(.middle)
			}
			Spacer(minLength: 4)
			Text(viewModel.projectGroupCaption(for: item.projectGroupIdentifier))
				.font(.system(size: max(theme.fontSize - 2, 9)))
				.foregroundStyle(.secondary)
				.lineLimit(1)
		}
		.padding(.horizontal, 8)
		.padding(.top, 10)
		.padding(.bottom, 5)
		.accessibilityElement(children: .combine)
		.accessibilityAddTraits(.isHeader)
	}

	private var recentFoldersHeader: some View {
		Text("Recent Folders")
			.font(.system(size: max(theme.fontSize - 2, 9), weight: .semibold))
			.foregroundStyle(.secondary)
			.frame(maxWidth: .infinity, alignment: .leading)
			.padding(.horizontal, 8)
			.padding(.top, 10)
			.padding(.bottom, 4)
			.accessibilityAddTraits(.isHeader)
	}

	@ViewBuilder private func newWorktreeAction(_ item: OakCommandPaletteItem) -> some View {
		if item.canAddWorktree {
			Button("New Worktree…") { viewModel.onNewWorktree?(item) }
			Divider()
		}
	}

	// Rename and remove a registered project; neither touches its folders.
	@ViewBuilder private func projectActions(_ item: OakCommandPaletteItem) -> some View {
		if !item.projectContainerPath.isEmpty {
			if item.canRemoveWorktree {
				Button("Remove Worktree…") { viewModel.onRemoveWorktree?(item) }
				Divider()
			}
			Button("Rename Project…") { viewModel.onRenameProject?(item) }
			Button("Remove Project") { viewModel.onRemoveProject?(item) }
		} else if item.isRecentFolder {
			Button("Add as Project…") { viewModel.onAddFolderAsProject?(item) }
		}
	}
}
