# Container projects: a project is the folder that holds its worktrees

**Date:** 2026-12-11
**Status:** approved 2026-12-11; phases 1–4 implemented; phase 4 awaiting manual check
**Branch:** `feature/container-projects`

## Why

To TextMate a project is just a folder: whatever folder a window opened. Any
folder you open is added to the projects popup (⌘⇧P), which lists every key of
`RecentProjects.db`, and a repository's worktrees are only grouped after the
fact.

The way the user works is different. A project is a folder named after it,
holding the main branch's checkout in a subfolder named after the branch, and
each worktree beside it:

```text
~/Development/textmate/          ← the project (container)
├── develop/                     ← main checkout, owns .git
├── feature-x/                   ← linked worktree
└── fix-y/                       ← linked worktree
```

The project should be that top folder, while each window works in one of its
worktrees, and the projects popup should be a static list of projects. This is
a step towards a TextMate that understands Git worktrees throughout.

## Terms

- **Project:** a registered container folder. It has a display name (the folder's name unless renamed).
- **Worktree:** a checkout in the container: the main checkout (the one holding `.git`) or a linked worktree beside it. Its branch is what Git reports, never its folder name.
- **Recent folder:** any other folder a window has opened.

## Decisions (agreed 2026-12-11)

| Topic | Decision |
|---|---|
| Window | One worktree per window, as now. `projectPath`, `TM_PROJECT_DIRECTORY`, `.tm_properties`' `projectDirectory`, the file browser's root, Find, ⌘T, language servers, the terminal and A2A stay at the worktree. The container is an identity and grouping level only. |
| The list | The ⌘⇧P projects popup lists registered projects with their worktrees, then a separate **Recent Folders** section. |
| Membership | Explicit only: New Project and **Add Project…** (which replaced Import Project, 2026-12-11). Opening a folder never registers it. Adding an unmarked project sets `textmate.layout = worktrees` in its local Git config (2026-12-11). |
| Registry | A list in TextMate's Application Support (`Projects.plist`): container path, display name. |
| Migration | On first use, recent projects already in the layout (marked `textmate.layout = worktrees`, or the container is named after the origin repository) are registered once. Everything else becomes a recent folder. `RecentProjects.db` stays as each worktree's saved window state. |
| Layout | Only the main checkout and its siblings in the container. Worktrees elsewhere (e.g. `.claude/worktrees/x`) are not part of the project; if opened they are recent folders. Bare-repository and nested `.worktrees/` layouts are not supported. |
| Choosing a project | Opens its last-used worktree (by `RecentProjects.db`'s `lastRecentlyUsed`), the main checkout if none. |
| Actions | New Worktree… (exists), **Remove Worktree…**, **Add Project…**, **Remove Project** (unregister only), **Rename Project…** (display name only). |
| Hiding | Hide/Show Workspace and Hide/Show Project are removed: Remove Project replaces them. |
| Plain clone given to Add Project | Offer to convert it to the layout (last phase). |
| Missing container | Left out of the list while missing (e.g. an unmounted disk); shown again when it returns. |
| Worktree vanishes under an open window | A sheet offers Close Window or Keep Open. |

## Phases

Each phase is usable on its own and ends with `ctest` green.

### Phase 1: the registry and the popup

```text
ProjectRegistry (Applications/TextMate/src/ProjectRegistry.{h,mm})
  file: ~/Library/Application Support/TextMate/Projects.plist
        { version: 1, imported: YES, projects: [ { path, name? } ] }
  projects                 → registered containers that exist, by display name
  add(container, name?)    / remove(container) / rename(container, name?)
  containerOf(path)        → the registered container holding path, or nil
  importOnce(recentPaths)  → registers containers of recents in the layout; sets imported
  mainCheckout(container)  → the child whose .git is a directory

Popup items (AppController projectItems…)
  for project in registry.projects:
    seeds += mainCheckout(project)                       // discovery runs git there
    rows  = worktrees git lists that are children of the container
            (cached metadata first; the main checkout alone before discovery)
    group = main checkout; title = display name; path = container
  recent folders = RecentProjects.db + open windows, minus anything inside a
                   registered container; marked isRecentFolder
```

- Container detection moves into `WorktreeProject.{h,mm}` as `WorktreeProjectContainer(checkout)`, with `WorktreeProjectName` built on it, so the import, the registry and window titles agree.
- New Project and Import Project register the container they create.
- The view model drops hiding, keeps project grouping, and sorts recent folders after projects under a **Recent Folders** heading.
- Context menus: on a project's rows and heading, New Worktree… (as now), Rename Project…, Remove Project; on a recent folder, nothing yet (Add Project… comes in phase 2).

**Checks:**
- A new `project-registry` test (on a temporary folder and plist) covers add/remove/rename, persistence, a missing container being left out and then coming back, `containerOf`, the main checkout, and a one-time import (marked layout, layout by name, plain clone left out, a second import doing nothing).
- `CommandPaletteViewModelTests` covers recent folders sorting after projects, the heading, and no hiding API.
- `command-palette-projects` and `project-creation` stay green, with registration after New Project.
- Manual: the popup shows registered projects only, then Recent Folders; opening a random folder adds it to Recent Folders only.

### Phase 2: Add Project and choosing a project

- **Add Project…** (File menu and a recent folder's context menu): a container, or a main checkout (registers its parent). A plain clone is refused for now with a pointer to phase 4.
- Project headings become selectable: Return or a click opens the last-used worktree.
- Every project, including single-worktree ones, gets a heading, so it can be chosen and renamed.

**Checks:** registry tests for Add Project's cases; view-model tests for selectable headings and keyboard order; manual run.

### Phase 3: Remove Worktree and vanished worktrees

- **Remove Worktree…**: refused for the main checkout; refused while a window has unsaved changes in it; asks when it has uncommitted changes or open windows; runs `git worktree remove` (with `--force` only after that confirmation) and closes its windows.
- A window whose worktree disappears (watched as History watches `.git/worktrees`) shows a sheet: Close Window or Keep Open.

**Checks:** tests on temporary repositories for each refusal and the removal; a DocumentWindow test for the sheet; manual run.

### Phase 4: converting a plain clone

- Offered by Add Project… for a plain clone: `foo/` becomes `foo/<branch>/`, by renaming to a temporary name, creating the container and moving the checkout in, then `git worktree repair` and saved state (`RecentProjects.db`) moved to the new paths.
- Refused while a window or terminal has the folder open; every step checked, and undone if a later one fails.

**Checks:** tests for a clone with and without linked worktrees, and a failure part-way leaving the original untouched.

## Risks

- **Two names for one folder.** Paths are compared after `CommandPaletteCanonicalPath` (symlinks, Unicode normalisation), as the popup does now.
- **Speed.** Discovery stays one `git worktree list` per registered project, in the background with cached rows first; the registry itself reads only files.
- **Lost hiding preferences.** Users who hid workspaces lose that list; the one-time import does not register hidden projects.

## Progress

- 2026-12-11: design agreed; plan written.
- 2026-12-11: phase 1 implemented: `ProjectRegistry` (with `project-registry` test), `WorktreeProjectContainer`, popup built from the registry with Recent Folders, Rename/Remove Project, hiding removed, New/Import Project register their container. `ctest` 69/69; `swift test --filter CommandPaletteViewModel` 24/24. Open: manual check; New Project's Single checkout layout is not registered (a plain repository is not a container; see phase 4).
- 2026-12-11: phase 1 checked by the user in a release build.
- 2026-12-11: phase 2 implemented: Add Project… replaces Import Project (File menu, popup … menu, Add as Project… on a recent folder) with `ProjectRegistryContainerForFolder`'s checks and the layout marker; every project has a selectable row opening `worktreeToOpenInProject:` (a window's worktree, else `ProjectRegistryLastUsedWorktree`, else the main checkout). `ctest` 69/69; Swift palette tests 25/25.
- 2026-12-11: phase 2 checked by the user in a release build.
- 2026-12-11: phase 3 implemented: Remove Worktree… (`removeWorktree:inProject:`, with `ProjectCreationWorktreeHasChanges` and `ProjectCreationRemoveWorktree`, tested in `project-creation`); any window whose project folder is deleted or renamed shows a Close Window / Keep Open sheet (a vnode watch on `projectPath`, tested in `DocumentWindow`). Watching the folder itself replaced watching `.git/worktrees`: it also covers folders that aren't worktrees. `ctest` 69/69; Swift palette tests 25/25.
- 2026-12-11: phase 3 checked by the user in a release build.
- 2026-12-11: phase 4 implemented: `ProjectCreationConvertClone` (rename to a temporary sibling, create the project folder, move the checkout in, `git worktree repair` with nested worktrees' new paths, mark the layout; each failure undoes the earlier steps) and `ProjectCreationRewritePaths` for `RecentProjects.db`, tested in `project-creation` (worktrees beside and inside, untracked files, a locked config making the last step fail, refusals). Add Project offers conversion only for a main checkout with no worktrees beside it. `ctest` 69/69.
