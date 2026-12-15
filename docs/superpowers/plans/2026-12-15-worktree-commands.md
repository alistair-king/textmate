# Worktree commands in the app

**Date:** 2026-12-15
**Status:** approved 2026-12-15; steps 1–5 implemented (bundle changes on git-tmbundle branch `remove-worktree-commands`, uncommitted); awaiting manual check
**Branch:** `feature/projects-menu` (builds on the new Projects menu)

## Why

The Git bundle (`~/Development/git-tmbundle`) has four worktree commands: List,
Open, Create and Open, and Remove. They are Ruby scripts that can't see
TextMate's windows or unsaved documents, and they duplicate what the projects
popup already does for container projects. This is the first step in moving the
Git bundle's actions into the app: the worktree commands become native items in
the **Projects** menu, and the bundle's copies are removed.

## Decisions (2026-12-15)

| Question | Decision |
|---|---|
| Scope | Registered container projects only. Elsewhere the items are disabled; Add Project… (which can convert a plain clone) is the way in. |
| Where | The Projects menu, acting on the front window's project. The popup keeps its right-click items, sharing the same code. |
| Fetching | Fetch a branch that isn't local from `origin` first, as the bundle does. |
| Bundle | Remove the four commands, `worktrees.rb`, its tests and docs from git-tmbundle once the app has them. |

Defaults I've chosen for the details below, to confirm with this plan:

1. **Origin unreachable** (offline, auth fails): New Worktree says so and
   offers **Create New Branch** from the main checkout's commit, or Cancel. It
   never silently creates a local branch when a remote one might exist.
2. **No `origin` remote**: no fetch; local branch or new branch, as now.
3. **Branch already in a worktree**: that worktree opens instead (bundle
   behaviour; the app currently reports the folder exists).
4. **List Worktrees** is not carried over: the Open Worktree submenu and the
   popup show the same information.
5. **Remove** lists every linked worktree; locked and missing ones are shown
   disabled. The current window's worktree can be removed (the app closes its
   windows first, which the bundle couldn't).

## Menu

```text
Projects
  New Project…
  Add Project…
  ─────────
  New Worktree…                    (no shortcut)
  Open Worktree      ▸  develop — ~/Development/textmate/develop   ✓ (current)
                        feature-x — …/feature-x
                        fix-y — …/fix-y  (missing, disabled)
  Remove Worktree    ▸  feature-x
                        fix-y  (locked, disabled)
```

Disabled with no registered project in front (or no window).

## Code

```text
ProjectCreation.{h,mm}                       # Git operations, tested
  ProjectCreationAddWorktree(main, branch, git, allowFetch, &outcome, error)
    worktree with that branch exists   → return it (outcome: existing)
    local branch                       → worktree add <target> <branch>
    origin exists and fetching allowed:
      ls-remote --exit-code origin refs/heads/<branch>
        found     → refuse if a negative refspec excludes it
                    fetch origin +refs/heads/b:refs/remotes/origin/b
                    remote set-branches --add origin b   # single-branch clones
                    worktree add --track -b b <target> origin/b
        exit 2    → new branch from HEAD
        otherwise → error: origin unreachable (caller may retry without fetch)
    else                               → new branch from HEAD
  ProjectCreationListWorktrees(main, git)    # parses `worktree list --porcelain -z`
    → [{path, branch|detached, locked, prunable}]

AppController Projects.mm
  projectOfFrontWindow                       # registered container or nil
  newWorktree:            prompt branch → background task → open it
  updateOpenWorktreeMenu: / updateRemoveWorktreeMenu:   # MBMenuDelegate, built on open
  openWorktree:  (representedObject = path)  → OakOpenDocuments / existing window
  removeWorktreeFromMenu: → existing removeWorktree:inProject:
  validateMenuItem:       disables without a project

AppController.mm (popup)
  New Worktree… right-click → same newWorktree flow (shared helper)
```

The submenus run `git worktree list` when opened (milliseconds; synchronous,
like other menu delegates). Fetching runs in the background behind the existing
progress window, with prompts off (`GIT_TERMINAL_PROMPT=0`).

## Steps and checks

1. **Git layer**: fetch logic, existing-worktree reuse, listing.
   Check: `project-creation` tests against a local bare `origin` (as the
   bundle's tests do): remote branch fetched and tracked; branch pushed after
   clone is found; single-branch clone gets its mapping; negative refspec
   refused; unreachable origin reported, not turned into a new branch; existing
   worktree returned; listing parses locked/missing/detached. Mutation-check the
   unreachable-origin path.
2. **Projects menu**: three items, enablement, submenus.
   Check: `ctest` green; manual — menu disabled with no project; submenus list
   the worktrees; Open brings an open worktree's window forward.
3. **Shared New Worktree flow** for menu and popup, with the offline offer.
   Check: manual with network off.
4. **Docs**: `project-popup.md` (Projects menu section), checklist, this plan.
5. **Bundle** (git-tmbundle repo): delete the four commands, `Support/worktrees.rb`,
   its test, `docs/worktrees.md`; remove the Worktrees submenu from
   `info.plist`; README and CHANGELOG entries; keep `lib/git.rb` changes that
   other commands use. Check: the bundle's remaining tests pass; TextMate shows
   no Worktrees submenu under Bundles → Git.
6. Release build for a manual check.

## Risks

- `ls-remote` adds a network round-trip before every new worktree whose branch
  isn't local. Acceptable: it already happens for fetching, and it's behind a
  progress window.
- Users of the bundle in non-project checkouts lose the commands; they're told
  to Add Project. That's the agreed scope.

## Progress

- 2026-12-15: plan approved as proposed, defaults included.
- 2026-12-15: steps 1–4. `ProjectCreationAddWorktree` gained `fetch` (`ls-remote`, then fetch, fetch-mapping fix, negative-refspec refusal; unreachable origin is error `kProjectCreationOriginUnreachable`) and returns a branch's existing worktree; `ProjectCreationListWorktrees` parses `worktree list --porcelain -z`. Projects menu: New Worktree…, Open Worktree ▸, Remove Worktree ▸ (`AppController Projects.mm`), sharing the popup's flows; the unreachable case offers Create Without Fetching. Tests in `project-creation` against the clone's local `origin`; mutation of the unreachable path caught. `ctest` 69/69. Menu behaviour not covered by tests: manual checklist.- 2026-12-15: step 5 in git-tmbundle: commands, `worktrees.rb`, its test and docs, and the Worktrees submenu removed; README and CHANGELOG updated; remaining bundle tests pass.
- 2026-12-15: Compare To and Repository History moved from the Text menu to the end of the Projects menu.
- 2026-12-15: review fixes: a branch whose worktree folder is missing is reported instead of reused; a worktree counts as missing when its folder is gone (Git doesn't mark locked ones prunable). Tested and mutation-checked in `project-creation`.
