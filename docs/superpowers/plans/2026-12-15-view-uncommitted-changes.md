# View Uncommitted Changes

Date: 2026-12-15. Status: **implemented** on `feature/view-uncommitted-changes`;
steps 1–6 done (`ctest` 69/69). Not yet tried by hand in the running app.

Changes from the plan made while building it:

- The left header reads **Last commit**, with "HEAD 1a2b3c4" beside it, rather
  than "HEAD" twice. The window title is "<worktree> — Uncommitted Changes".
- The snapshot is in `~/Library/Caches/com.macromates.TextMate.Compare/Uncommitted/<UUID>/`
  (Compare's real bundle identifier), one folder per window, rather than a
  hash of the worktree path. The expanded folders are remembered under the
  worktree path.
- Show Ignored Files stays off in these windows even when it is on for
  Compare in general.
- After review (three findings, all fixed): both sides are listed from the
  `git status` paths alone, rather than through `git ls-files`, so an ignored
  file Git stops tracking isn't shown as deleted. The changed files are
  checked out again on every comparison, replacing only those that differ,
  rather than cached by HEAD's object id, so filter changes are picked up.
  Index changes also trigger a comparison.
- TextMate's action is on `WorktreeCompareMenu` (`viewUncommittedChanges:`,
  `canViewUncommittedChanges`), reusing its cached worktree root and focus.
  `AppController` forwards to it.

**Projects → View Uncommitted Changes** opens Compare on the front window's
worktree, with the last commit (HEAD) on the left and the worktree as it is on
disk on the right. Compare only compares folders on disk, so HEAD's versions of
the changed files are written to a snapshot folder that Compare owns.

## Decisions

| Question | Decision |
|---|---|
| Where the HEAD side comes from | A snapshot of only the changed files. Compare is limited to those paths. |
| What counts as uncommitted | The worktree compared with HEAD: staged and unstaged changes, plus untracked files that aren't ignored (what `git status` lists). |
| Entry point | One Projects menu item, acting on the front window's worktree. |
| Copying | The left (HEAD) side is read-only. Copying left → right reverts a change, with Undo. |

Decisions taken in this plan, open to change:

- **Compare builds the snapshot, not TextMate.** The snapshot has to be rebuilt
  each time Compare compares again (a file is edited, a commit is made), so it
  belongs to Compare's refresh. TextMate only sends a URL.
- **The snapshot is built the way `git difftool --dir-diff` builds its left
  folder.** It is a checkout from a temporary index, rather than raw blobs from
  `git cat-file`. A checkout applies the same filters as the worktree (line
  endings, `.gitattributes`, symbolic links, file modes). Raw blobs would show
  false differences wherever those filters change a file.
- **No `tm-compare --uncommitted` option for now.** It can be added later.

## Design

### URL (`compare_url.h`)

A new host alongside `compare`:

```
textmate-compare://uncommitted?root=<abs worktree path>[&focus=<rel path>]
```

`request_t` gains `uncommitted` (a BOOL); `root` is carried in `right`.
`compare::uncommitted_url(root, focus)` builds the URL and `parse` accepts it.

### Snapshot and changed paths (`compare_tree.{h,mm}`)

```text
CompareUncommittedSnapshot(worktree, snapshot, git) -> set of relative paths, or nil on failure
  paths = git status --porcelain=v1 -z --no-renames --untracked-files=all --no-optional-locks
          (both sides of every entry; an unborn HEAD means every file counts as added)
  head  = git ls-tree -r -z --name-only HEAD -- paths   (the ones HEAD has; none if HEAD is unborn)
  delete from snapshot every file that is not in head
  GIT_INDEX_FILE=<temp> git read-tree HEAD
  GIT_INDEX_FILE=<temp> git checkout-index -f -z --stdin --prefix=<snapshot>/  < head
  return paths
```

- `--no-optional-locks` keeps `git status` from rewriting the index while you
  are using Git yourself.
- The `GIT_*` variables are cleared the same way Compare's `GitOutput` does it.

`compare_options_t` gains `NSSet* only_paths`. When it is set,
`CompareListEntries` keeps only those paths and the folders above them, on both
sides. The left side, the snapshot, is not a Git folder, so it is walked; the
filter is what makes that cheap and correct.

The snapshot lives in Compare's caches folder:
`~/Library/Caches/com.macromates.Compare/uncommitted/<hash of worktree path>`.
It is removed when the window closes, and stale ones are removed at launch.

### Window (`CompareWindowController.mm`, `main.mm`)

`initWithUncommittedRoot:focus:` keeps a single `_uncommitted` flag, with
`_leftPath` = the snapshot folder and `_rightPath` = the worktree. Everything
else stays as it is for a folder comparison. Where the flag matters:

| Place | Uncommitted mode |
|---|---|
| `refresh:` worker | Calls `CompareUncommittedSnapshot` before `CompareBuildTree` and passes the paths as `only_paths`. If it fails, the window shows the reason, as a failed listing does now. |
| Left header | Name "HEAD", branch label "HEAD 1a2b3c4" (the commit it shows). |
| Title | "<worktree name> — Uncommitted Changes". |
| Watching | Watches only the worktree, not the snapshot, since writing the snapshot would otherwise trigger a refresh loop. Also watches the worktree's Git folder for `HEAD` and `logs/HEAD`, so a commit, checkout or reset compares again. Other changes inside `.git` are still ignored. |
| Copy to the Left, ← arrows, Save on the left, Move to Trash on the left, Edit Left in TextMate | Disabled: the left side is read-only. |
| Swap Left and Right, Show Ignored Files | Disabled: neither makes sense against a snapshot. |
| Reopening | Asking for the same worktree again brings its window to the front (keyed by the worktree). |

Copy to the Right reverts a change through the existing transfer code, with
Undo, and needs no new code. Two cases to note:

- A deleted file shows as only on the left, and copying it restores it.
- A new file shows as only on the right. There is nothing to copy for it, so
  Move to Trash is the way to drop it.

### TextMate (`AppController.mm`, `WorktreeCompareMenu.{h,mm}`)

- Add **View Uncommitted Changes** to the Projects menu, after Repository
  History, with no shortcut.
- It opens `compare::uncommitted_url(root, focus)` through the same launch code
  as Compare To. That code is factored out of `openComparison:` so both can use
  it.
- The worktree root comes from the existing worktree discovery, from the front
  window's folder; the focus is the project folder within it.
- The item is enabled when the front window's folder is inside a Git work tree,
  whether or not it is a registered project.

### Documentation

- `docs/compare.md`: a new section, "Uncommitted changes".
- `docs/project-popup.md`: the Projects menu list.
- The manual test checklist.

## Steps

| # | Step | Check |
|---|---|---|
| 1 | URL host, builder and parser | `compare` suite: round trip, `root` required, `focus` validated, unknown parameters refused |
| 2 | `CompareUncommittedSnapshot` and `only_paths` | `compare-tree`: a fixture repository with a modified file, a staged file, a staged-then-modified file, a deleted file, an untracked file, an ignored file, a symbolic link, a mode change, a CRLF file under `text=auto`, and an unborn HEAD. Check the snapshot's contents and listing, and that a second run after a commit drops the committed file. |
| 3 | Window mode | `compare-window`: the uncommitted window lists only the changes; left copies, Swap and Edit Left are disabled; Copy to the Right reverts a file and Undo restores it; editing a worktree file and committing both compare again. |
| 4 | TextMate menu item | `worktree-compare-menu`: disabled outside Git, and the URL it opens (root and focus). |
| 5 | Docs and checklist | Read through. |
| 6 | Full run | `make`, then `ctest` with 69 or more passing; `compare-window` needs the GUI session. |

## Reference

- `git difftool --dir-diff` (`builtin/difftool.c` in Git) builds folders of
  only the changed files, using a temporary index and `checkout-index`. This
  plan uses the same approach for the left side.
  Source: <https://github.com/git/git/blob/master/builtin/difftool.c>. I have
  not checked how the current version does it.
