# History: a Git branch and worktree visualizer

**Date:** 2026-12-06
**Status:** approved 2026-12-06; phases 0–7 done; the large-repository benchmark is open
**Branch:** `feature/history`

## Why

When several worktrees and branches are open at once, it's hard to see how they
relate: which branch is ahead of which, where they split, what's merged, and
which worktree has what checked out. History is a helper app, built like Compare
and ThemeEditor, that draws the repository as a commit graph (in the style of
GitKraken's) and shows each commit's message and changed files.

## Decisions (agreed 2026-12-06)

| Topic | Decision |
|---|---|
| Name | **History** (`History.app`), launcher `tm-history` |
| Branches shown | Worktrees, local branches, tags, and remote-tracking branches as last fetched. **No network access**: no fetch. |
| Actions | View, plus safe actions that don't change the repository: open a worktree in TextMate, compare two worktrees in Compare, copy hash or message, reveal a worktree in Finder |
| Commit detail | Full message, author, committer, dates, parents (clickable), and the changed files with +/− counts. No file diffs in v1. |
| History loaded | Every commit reachable from the shown refs, read lazily while scrolling |
| Opening | A TextMate menu item for the front project's repository; `tm-history [path]` from the shell; opening the app by itself asks for a repository. Same pattern as Compare. |
| Live update | Watch the repository's Git folder and redraw, keeping the selection and scroll position |
| Narrowing | Sidebar with checkboxes to hide branches; search commits (message, author, hash); "worktree branches only"; "first-parent only" |
| Tags (2026-12-07) | Tags only label commits a shown branch, remote branch or worktree reaches; they are not `git log` revisions, so hiding a branch hides the tags only it reaches |
| File changes (2026-12-07) | Click a changed file to see its two versions side by side in the detail pane, highlighted: Compare's diff view, read-only, over blobs written to a temporary folder; merges against the first parent |
| Base (2026-12-07) | A shown base is the graph's spine: its first-parent line keeps the leftmost column, reserved and empty until its newest commit |

## Architecture

```text
Applications/History/
├── CMakeLists.txt            # app bundle, tm-history, tests (mirrors Compare)
├── Info.plist, Entitlements.plist, resources/History.icns
├── src/
│   ├── main.mm               # NSApplication, URL scheme, chooser on plain launch
│   ├── launcher.mm           # tm-history [path] → textmate-history:// URL
│   ├── history_url.h         # URL encode/decode, shared with TextMate's menu item
│   ├── git_repository.{h,mm} # runs git, parses worktrees, refs, commits (no UI)
│   ├── history_graph.{h,cc}  # lane layout: pure C++, no git, no AppKit
│   ├── HistoryWindowController.{h,mm}  # window, split view, toolbar, search
│   ├── HistorySidebar.{h,mm}           # worktrees / branches / remotes / tags with checkboxes
│   ├── HistoryGraphView.{h,mm}         # table rows: lanes, ref labels, subject, author, date
│   └── HistoryCommitView.{h,mm}        # message, metadata, changed files
└── tests/
    ├── t_history_graph.cc    # layout on hand-built commit lists
    └── t_git_repository.mm   # parsing, against a temporary repository the test creates
```

TextMate gets a menu item that opens `Contents/Helpers/History.app` with a
`textmate-history://open?repository=<path>` URL, as `WorktreeCompareMenu.mm` does
for Compare. `textmate_embed(TextMate History "Helpers" DIRECTORY)` embeds it.

### Data: `git_repository`

Everything comes from the `git` command line, as in the rest of TextMate (no
libgit2). It runs on a background queue.

**Offline and read-only contract.** History never changes the repository and
never contacts a remote:

- Every git process gets `GIT_NO_LAZY_FETCH=1`. In a partial clone a read
  command would otherwise fetch missing objects; this was confirmed on a
  `--filter=blob:none` clone, where `diff-tree --numstat` fetched a blob.
- It also gets `GIT_OPTIONAL_LOCKS=0`, so reads don't refresh the index, and
  `GIT_TERMINAL_PROMPT=0`.
- A missing object is a normal result, not an error. It shows as "not
  available locally" for that item: a message, or a file's +/− counts.
- Nothing writes commit-graphs, runs `gc`, or changes config.

| Need | Command |
|---|---|
| Repository, common Git folder | `git rev-parse --show-toplevel --git-common-dir` |
| Worktrees | `git worktree list --porcelain -z` (path, HEAD, branch or detached, locked, prunable) |
| Refs | `git for-each-ref` over `refs/heads`, `refs/remotes`, `refs/tags`, with `%(refname)`, `%(objecttype)`, `%(objectname)`, `%(*objecttype)`, `%(*objectname)`, `%(upstream)`, `%(upstream:track)` |
| Commits | one streaming `git log --topo-order -z --format=%H%x00%P%x00%an%x00%ae%x00%at%x00%cn%x00%ct%x00%s <shown tips>` (`--first-parent` when chosen) |
| Message | `git show -s --format=%B <hash>` |
| Changed files: normal commit | `git diff-tree -r -z --no-commit-id --numstat -M <hash>^1 <hash>` |
| Changed files: merge | the same, against the first parent: `<hash>^1 <hash>`. A single-commit `diff-tree` lists nothing for a merge (confirmed). |
| Changed files: root commit | `git diff-tree -r -z --no-commit-id --numstat --root <hash>` |
| Changed files: blobs missing | `--raw` alone and without `-M`: it needs only trees. Counts are shown as unavailable, and a rename shows as a delete and an add, since rename detection compares contents (confirmed on a partial clone). |
| Search | `git log --format=%H -i --grep / --author … <shown tips>`; a hash prefix via `git rev-parse --verify --quiet <prefix>^{commit}` |

**Formats.** In `-z --numstat`, a binary file has `-` for both counts and shows
as "binary". A rename or copy is `added\tdeleted\t\0old path\0new path\0`: an
empty path field followed by two NUL-separated paths. A normal entry is
`added\tdeleted\tpath\0`. The parser and its tests cover all three.

**Refs.** Each ref keeps its own identity (full name, object ID, object type)
and the commit it peels to. Rows are labelled by the peeled commit: an annotated
tag's own ID is a tag object, not a commit in the graph (confirmed). A tag whose
peeled object is not a commit, such as a tree or blob, is listed in the sidebar
as "not a commit" and labels no row. Lightweight tags and branches peel to
themselves.

### The streaming `git log` process

- **Process:** spawned in its own process group, with `GIT_NO_LAZY_FETCH=1`.
  stdout and stderr are drained by separate dispatch sources, so a full stderr
  pipe can't stall git.
- **Lazy reading:** stdout is decoded incrementally into records separated by
  NUL fields, carrying partial records over between reads. It's read only
  while fewer than ~1,000 rows lie past the visible end. Otherwise the stdout
  source is suspended, and the pipe's back-pressure pauses git.
- **No overall timeout for the log:** git is meant to wait while nobody
  scrolls, so a timeout would kill a healthy reader. Instead a *progress*
  watchdog runs only while rows are wanted: no bytes for 30 s then fails the
  query with a message. One-shot commands (refs, worktrees, detail, search)
  keep a normal timeout.
- **Generations:** each query has a generation number. Changing the shown
  refs, first-parent mode or the repository's refs starts a new generation and
  cancels the old process. Results tagged with an old generation are dropped
  on the main thread.
- **Cancellation:** close stdout, send SIGTERM to the group, then SIGKILL after
  1 s; reap with `waitpid` only after signalling, so a reused process-group ID
  is never signalled. This is the same as `io::exec` since #32.

### Benchmarks (phase 3)

Time to the first 1,000 rows, and memory after loading 100,000, on:
- this repository (6,444 commits);
- a large repository (to be agreed);

each **with and without** a commit-graph file. History never writes one: with
`fetch.writeCommitGraph` off by default, many clones have none. Without one,
`--topo-order` walks the whole history before printing, so a slow first page
shows a spinner with a note that `git commit-graph write` (run by the user)
speeds it up. History never runs it itself.

### Lane layout: `history_graph`

This is the standard incremental algorithm, used by `git log --graph` and the
VS Code Git Graph extension. Commits arrive in topological order (children
before parents). An array of *lanes* holds, for each column, the commit that
column is waiting for.

**Parents and graph edges are separate.** Each commit keeps all its parents for
the detail pane. The layout gets only the *graph parents* of this traversal:

- In first-parent mode, only the first parent. `%P` still lists every parent
  there (confirmed). Feeding all of them in would leave lanes waiting for
  commits that never arrive, which is why Git's renderer excludes those edges.
- In normal mode, all parents. A parent outside the shown refs' history never
  arrives either, so its lane is closed when the stream ends, drawn as a short
  stub going off the bottom.

For each commit:

```text
column = leftmost lane waiting for this commit, or a new free lane
for each other lane also waiting for it: draw a merge-in edge, free that lane
first parent  → continues in `column`
other parents → a lane already waiting for that parent, or a new free lane
emit row { commit, column, edges in (from the row above), edges out (to the row below), colour per lane }
```

It's pure C++ with no git and no AppKit, so it's tested on hand-made commit
lists. Rows are computed as batches arrive, and each row stores only its own line
segments, so drawing a row needs nothing from other rows. Colours stay with a
lane for as long as it lives, keyed by branch where a branch tip starts it.

**References** (read on 2026-12-06):
- Git's `graph.c` (the `git log --graph` renderer)
- `mhutchie/vscode-git-graph`, `web/graph.ts`

### UI

```text
┌──────────────┬───────────────────────────────────────────────┐
│ Worktrees    │ ● ─┐  [develop] [▣ master] Merge pull request… │
│  ☑ master ▣  │ │  ●  [feature/history]  Plan the History app │
│  ☑ develop   │ ● ─┘                       Log how automatic…  │
│ Branches     │ │                          …                   │
│  ☑ feature/… ├───────────────────────────────────────────────┤
│ Remotes      │ Merge pull request #36 from …                  │
│  ☐ origin/…  │ Alistair King · 6 Dec 2026 · 71c809b ← 5962539 │
│ Tags         │ M  Frameworks/…/TerminalA2A.mm        +40 −8   │
└──────────────┴───────────────────────────────────────────────┘
toolbar: [Worktree branches only] [First parent] [↻]  🔍 search
```

- **Graph:** a view-based `NSTableView`, which only creates views for visible
  rows. Columns: graph, ref labels (branches, tags, `HEAD`, and a worktree badge
  with its folder name), subject, author, date, short hash.
- **Sidebar:** an `NSOutlineView` with sections for worktrees, local branches,
  remotes and tags, each with a checkbox. Hidden choices are remembered per
  repository in user defaults.
- **Detail:** the commit's message, metadata, and changed files below the
  graph. Clicking a parent selects it, loading further history if needed.
  Loading can't find a parent that this traversal leaves out. *Corrected
  during phase 5:* `git log` walks every parent of every commit it shows, so
  hiding a branch never leaves a shown commit's parent out; only first-parent
  mode does. There, a second or later parent that isn't loaded is checked
  (`in_history`: is it on the first-parent walk of the shown revisions?) and,
  if not, shown as "not in this view" with *Show*, which turns first-parent
  off, instead of loading forever.
- **Context menus:** Open Worktree in TextMate; Compare With ▸ (other worktrees,
  through Compare's URL); Copy Hash; Copy Message; Reveal in Finder.

### Live update

`compare::folder_watch_t` (`Applications/Compare/src/compare_watch.h`) watches
the common Git folder: `HEAD`, `refs/`, `packed-refs`, and `worktrees/*/HEAD`.
After a change it re-reads worktrees and refs. If any shown tip moved, it reloads
the graph, then re-selects the selected commit by hash and keeps the top visible
commit in place.

## Phases

Each phase builds, passes `ctest`, and is shown to you before the next one starts.

| # | Phase | Check |
|---|---|---|
| 0 | **Skeleton:** app target, embedding, `tm-history`, URL scheme, TextMate menu item, chooser window | `tm-history` in this repo opens an empty window titled with the repository; the menu item opens the same; `ctest` green |
| 1 | **Data:** `git_repository`: worktrees, refs, streaming log parser, detail, search | `t_git_repository` builds a temporary repository (branches, a merge, two worktrees, lightweight and annotated tags, a tag on a tree, a rename, a binary file, a fake remote) and checks every parsed field. A blob-filtered partial clone: no object is fetched (missing count unchanged) and counts are "unavailable". |
| 2 | **Layout:** `history_graph` | `t_history_graph`: linear, branch, merge, octopus, criss-cross, first-parent, many parallel branches. Lane and edge results checked by hand on each fixture, and compared with the reference implementations on the same shapes. |
| 3 | **Graph view:** lanes, ref labels, columns, lazy loading | The benchmarks above, with and without a commit-graph. Scrolling to the end is smooth. Superseded queries are dropped (test). No git process is left after closing the window. |
| 4 | **Sidebar and narrowing:** checkboxes, worktree-only, first-parent, search | Each option changes the graph as expected on the test repository; choices are remembered when reopened |
| 5 | **Commit detail** | Message, parents and files match `git show --stat` for a normal commit, a merge, the root commit, and a rename |
| 6 | **Live update and actions** | A commit, a new branch, or `git worktree add` in a terminal shows within ~1 s with the selection kept; every context-menu action works |
| 7 | **Docs:** `docs/history.md`, manual checklist entries, menu text | Docs match the behaviour |

## Progress

- **Phase 0, 2026-12-06:** done, commit `f419f2390`.
- **Phase 1, 2026-12-06:** done.
  - `git_parse` holds the pure parsers. `git_repository` holds the snapshot,
    ahead/behind, commit detail, search and hash prefix lookup.
    `HistoryLogStream` is the streaming reader.
  - Repository paths are canonicalised with `realpath`, so one repository has
    one window whether it's reached via `/var`, `/private/var` or a symlink.
  - `io::exec` gained an overload taking an argument vector.
  - Tests: `history-parse`, `history-repository` (including a partial clone),
    and `history-stream`, which uses a 3,060-commit fast-import fixture.
- **Phase 2, 2026-12-06:** done, commit `ea675acb5`.
  - `history_graph` uses `graph.c`'s column rules, checked against `graph.c`
    and `vscode-git-graph/web/graph.ts`. Only interesting parents are drawn
    (`next_interesting_parent` returns NULL under `--first-parent`). The
    approach is incremental, not Git Graph's branches-first one.
  - Unlike `graph.c`, lanes keep their column, and freed columns are reused,
    rather than shifted left.
  - `history-graph` validates every row's continuity and colours, and follows
    every parent edge to its parent's dot, with no lanes left at the end. It
    runs on hand-checked shapes (diamond, octopus, criss-cross, several
    roots, first-parent), 20 random graphs, and this repository's 6,446
    commits. Two deliberate breakages of the layout were caught.

- **Phase 3, 2026-12-06:** done, commit `4a1415129`; drawing confirmed by the user in the running app.
  - `HistoryModel` reads `--branches --remotes --tags` plus detached worktree
    heads, so tags on trees are skipped by git and there's no argv limit.
    Labels are pills; a branch checked out in a worktree shows the folder.
  - `HistoryLanesView` draws one row from its own segments; merges have
    hollow dots. Pages of 1,000 load as you scroll.
  - `history-model` covers paging, labels, superseded reloads, and git
    stopping when the model is released.
  - **Benchmarks** (debug build with ASan; this repository, 6,445 commits):

    | | First 1,000 rows | Everything | Width | Memory |
    |---|---|---|---|---|
    | With commit-graph | 86 ms | 146 ms | 6 columns | +21 MB |
    | Without | 100 ms | 125 ms | 6 columns | +21 MB |

    **Open:** the large-repository benchmark. The user hasn't picked a
    repository yet (CPython, Linux, or a local one).

- **Phase 4, 2026-12-06:** done; confirmed by the user in the running app.
  - `history_filter` turns the choices into `git log` revisions. Hidden refs
    are left out with `--exclude=<name below refs/heads/, refs/remotes/ or
    refs/tags/>` before `--branches`, `--remotes` or `--tags`, so hiding
    thousands of tags adds no arguments when the whole section is hidden.
    Checked on Git 2.54: `--exclude` matches whole names only (`feat` doesn't
    hide `feature`, `a` doesn't hide `a/b`), and excluding everything gives an
    empty log, not `HEAD`. When nothing is shown, git isn't run at all.
  - Hidden refs lose their labels too. A hidden branch's commits still show
    when another shown ref reaches them.
  - "Worktree branches only" walks worktree branches, detached worktrees and
    the base, and disables the Branches, Remote Branches and Tags checkboxes.
  - Search runs `--grep` and `--author` (fixed strings, ignoring case, at
    most 1,000 each) over the same revisions and mode, plus a hash prefix.
    Return selects the next match and Shift-Return the previous one, loading
    more history as needed and wrapping at the end.
  - The sidebar counts each local branch against the base in the background;
    a branch's or remote branch's context menu has *Use as Base Branch*.
  - Choices are saved per common Git folder under `HistoryFilters`.
  - Tests: `history-filter` (the revision and label rules) and `history-model`
    (counts for each option on a fixture with a merge, search, superseded
    searches, saved filters).

- **Phase 5, 2026-12-06:** done; confirmed by the user in the running app.
  - `HistoryCommitView` (below the graph, resizable) shows the message, author,
    committer when different, the full hash, parents as links, and the
    changed files against the first parent with +/− counts, renames as
    `old → new`, and notes for partial clones.
  - Clicking a parent selects it, loading history until it arrives.
  - Tests: `history-repository` compares files, counts and messages with
    `git show --numstat -M --diff-merges=first-parent` for the root commit, a
    rename with a binary file, a normal commit and a merge, and checks
    `in_history`; `history-model` checks which parents are in view in each mode.
  - Fixed after review: a crash on selecting a commit (the background read
    kept a reference to a temporary commit; regression test in
    `history-model`), and the search bar taking the graph's height (the bar
    now hugs vertically). `history-window` opens the window offscreen and
    checks every pane's frame, first open and reopened.

- **Phase 6, 2026-12-06:** done; confirmed by the user in the running app.
  - The model watches the common Git folder with `compare::folder_watch_t`
    (0.2 s latency, `objects/` and `logs/` excluded). Only `HEAD`,
    `packed-refs`, `config`, `refs/…` and `worktrees/<name>[/HEAD]` count, and
    never `.lock` files. It then rereads the snapshot and restarts the graph
    only if the snapshot differs (`snapshot_t` compares field by field).
  - The window keeps the selected commit and the top visible commit by hash
    through every restart (live updates and filter changes); a kept selection
    that is gone is dropped quietly.
  - `HistoryActions`: Copy Hash, Copy Message (`read_message`), Open in
    TextMate (the enclosing TextMate.app, else the installed one), Reveal in
    Finder, and Compare With ▸ every other non-prunable worktree through
    `compare::url` and the sibling Compare.app. In the graph's context menu
    (worktrees whose HEAD is that commit) and on the sidebar's worktree rows.
  - Fixed on the way: a clicked parent that needed more history never got
    selected (the pending hash was cleared before it was looked up).
  - Tests: `history-model` (a branch, a commit and `git worktree add` show
    up; an unchanged HEAD restarts nothing; an unrelated file isn't read) and
    `history-window` (on a fixture: a terminal commit keeps the selection and
    top row; every action reports the right string or URL). Removing the
    watcher, the top-row restore or the selection restore each fails it.

- **Phase 7, 2026-12-06:** done. `docs/history.md` (use, then development:
  files, tests, signing), a History section in
  `docs/manual-test-checklist.md`, and a line in `README.md`. The menu text
  (**Window → Repository History**) was settled in phase 0.

- **After phase 7, 2026-12-06: many remote branches.** The user works in
  repositories with about 50,000 branches. Remote branches now start hidden
  (and their section collapsed) in a repository without saved choices.
  Branches and remote branches are listed without peeling, which read every
  ref's object: only tags are peeled, in a second `for-each-ref`. Measured on
  this repository plus 50,000 remote branches (debug build with ASan,
  `history_model_tests --benchmark`): first 1,000 rows 667 ms before; after,
  428 ms with everything shown and 337 ms with remote branches hidden.
  Reading the refs alone went from 389 ms to about 100 ms.

- **2026-12-08: a sidebar of branch pills.** With 10,000 remote branches the
  collapsible, checkbox sections didn't help. Decisions (the user's):
  - The graph walks local branches, detached worktrees and the base branch,
    even a remote one, and nothing else: remote branches and tags only label.
    `filter_t` keeps just `first_parent` and `base`; older saved hidden refs
    are ignored.
  - The sidebar lists worktrees, then the base and local branches, as pills
    drawn like the graph's labels (`HistoryDrawLabel`, shared), in their tip
    row's lane colour, grey until that row loads. No checkboxes; a click
    selects the tip; ahead/behind counts stay after the pill.
  - Remote Branches and Tags sections, and the bar's "Worktree branches only",
    are gone. A remote base is chosen from the graph's context menu, which
    lists each branch and remote branch on the commit.
  - Tests: `history-filter` (the revisions), `history-model` (a remote branch
    isn't walked or searched unless it's the base, then it's the spine; a
    first-parent merge of it has a parent out of view; old saved keys
    ignored) and `history-window` (pill texts, no checkboxes, colours equal to
    the lane's, grey before loading, a click loading until the tip arrives,
    choosing a remote base). Making grey pills coloured, or walking
    `--remotes`, fails them.

- **2026-12-08: no first-parent mode.** At the user's request the graph
  always follows every parent; "First parent only" is gone, with everything
  that existed only for it: `filter_t::first_parent`, the `firstParent`
  arguments of `log_arguments` and `search_commits`, `graph_parents`,
  `in_history`, and the detail pane's "not in this view — Show" parent state
  (with every parent walked, each parent of a commit in the graph is in it).
  A saved `firstParent` key is ignored. Their tests went with them; a model
  test checks a merge's second parent, only reached through it, is loaded.

## Risks

- **Slow first rows on huge repositories:** `--topo-order` must walk the whole
  graph before printing, unless a commit-graph file exists. `gc` writes one by
  default, but `fetch` doesn't, so many clones lack it. History shows a spinner
  and suggests the command; it never writes one (read-only).
- **Lane width explosion** when many branches are visible at once: lanes are
  capped in width and long-unused lanes are compacted, as Git Graph does.
- **Detached HEADs and orphan branches** (several roots): the layout handles
  several roots, and the tests include them.

## Resolved questions (2026-12-06)

1. **Menu item:** *Window → Repository History*; moved to *Text → Repository History*, below Compare To, on 2026-12-08.
2. **"Worktree branches only"** always includes the base branch (below), so
   every worktree branch has something to join up with.
3. **Ahead/behind:** (a) each branch's upstream, labelled as such
   (`↑2 ↓1 origin/x`), and (b) against a **base branch**. The base defaults to
   the remote's default branch (`refs/remotes/origin/HEAD`), else the first of
   `main`, `master`, `develop` that exists, and can be changed in the sidebar.
   Counts use `git rev-list --left-right --count base...branch`, run in the
   background for each shown branch. Any two refs (c) is left for later.

## Review log

- **2026-12-06, external design review.** Six findings, all accepted. The four
  Git claims were checked with Git 2.54 on fixtures:
  - a single-commit `diff-tree` lists no files for a merge;
  - `%P` keeps omitted parents under `--first-parent`;
  - annotated tags need peeling, and one can point at a tree;
  - `diff-tree --numstat` lazily fetches in a partial clone, which
    `GIT_NO_LAZY_FETCH=1` prevents; and `fetch.writeCommitGraph` is off by
    default.

  Changes made:
  - the offline/read-only contract;
  - per-case changed-file commands and their formats;
  - graph parents separated from actual parents;
  - peeled refs;
  - the streaming process lifecycle;
  - benchmarks with and without a commit-graph;
  - open question 3.
