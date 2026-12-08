# History

History draws a Git repository's commits as a graph, with its worktrees, branches, remote branches and tags, and shows each commit's message and changed files. `Applications/History` builds `History.app`, a helper app embedded in TextMate's app bundle, like Compare. It only reads: it never fetches, and never changes the repository.

## Opening History

**Text → Repository History** (below **Compare To**, when that is shown) opens the repository of the front window's project, or of its document's folder when there is no project. Without either, History asks for a folder.

From the command line, run `tm-history [<folder>]`; without a folder it uses the current one. Opening History by itself asks for a folder in a Git repository or worktree.

There is one window per repository, shared by all its worktrees: opening any of them again brings that window to the front. The title is the repository's name and the subtitle the worktree it was opened from.

## The graph

Each row is a commit, newest first, with children always above their parents (`git log --topo-order`). Columns:

- **Graph:** one coloured line (lane) per line of history. A branch keeps its column and colour for as long as it runs. Lines curve where history splits and joins. A merge has a hollow dot.
- **Description:** labels, then the subject. Labels are:
  - a local branch, tinted with its lane's colour, with `↑n ↓n` when it is ahead of or behind its upstream, and `⊘` when its upstream has gone;
  - a branch checked out in a worktree, with a folder icon, and ` · folder` when the folder's name differs from the branch's;
  - a detached worktree, as its folder's name with a folder icon;
  - a remote branch, outlined, with a cloud icon;
  - a tag, in grey, with a tag icon.
- **Author** (hover for the email), **Date** ("Today 14:03" and so on) and **Commit** (the short hash).

History reads commits as you scroll, 1,000 at a time, so it opens quickly even on large repositories. The status line at the bottom says how many are loaded, and how many there are once it has them all.

Everything is read offline from what Git already has: remote branches are as of the last fetch. In a partial clone, History doesn't download missing objects; see [The detail pane](#the-detail-pane).

## The sidebar

The sidebar lists **Worktrees**, **Branches**, **Remote Branches** and **Tags**. Uncheck an item to hide it, or a section's header to hide the whole section. Remote Branches and Tags start collapsed, and remote branches start hidden, as a repository can have tens of thousands of them: check the section's header to show them.

- Hiding a branch or remote branch removes its label, and the commits only it reaches. Commits that a shown branch or worktree also reaches stay.
- Tags only label: a tag shows on a commit that a shown branch, remote branch or worktree reaches, and never brings in history of its own. So hiding `main` also hides the tags only `main` reaches. Hiding a tag removes just its label.
- A tag on something other than a commit (a tree, say) is listed as "not a commit" and can't be shown.
- Each local branch shows how far it is ahead of (↑) and behind (↓) the **base branch**, or `=` when level. The base is marked "base". It is the remote's default branch (`origin/HEAD`), else the first of `main`, `master` and `develop`. Right-click a branch or remote branch and choose **Use as Base Branch** to change it.
- When the base is shown, its line is the graph's spine: the leftmost column, straight down through its first parents. Branches newer than the base sit to its right and join it; above the base's newest commit the column stays empty. A hidden base (such as the default `origin/HEAD` while remote branches are hidden) has no spine.
- Right-click a worktree for its actions; see [Actions](#actions).

## Narrowing the graph

The bar above the graph has:

- **The search field.** Type and press Return to find commits whose message or author contains the text, ignoring case, or whose hash starts with it. Return selects the next match, Shift-Return the previous one, loading more history as needed and wrapping round at the end. The status line shows the number of matches ("or more" past 1,000 of messages or authors). Only commits in the graph as currently narrowed are searched.
- **Worktree branches only.** Shows just the branches checked out in worktrees, detached worktrees, and the base branch, so every worktree has something to join up with. The other sidebar checkboxes are greyed out while it's on.
- **First parent only.** Follows only the first parent of each merge, which shows a branch's own line of history.

Your choices, including the base branch, are remembered for each repository.

## The detail pane

Select a commit to see, to the right of the graph (drag the dividers to resize):

- the full message, with the subject in bold;
- the author with email and date, and the committer when different;
- the full hash;
- the parents. Click one to select it, loading history until it arrives. In first-parent mode, a merge's other parents are usually not in the graph: they show as "not in this view — Show", and **Show** turns first-parent off and selects the parent;
- the changed files, against the first parent for a merge, in a table below the message (drag the divider between them): the status (A, M, D, R…), the path, renames as `old → new`, and the lines added and deleted, or "binary". Rows alternate in colour; ↑ and ↓ step through the files, showing each one's changes.

Select a changed file to see its changes below, across the window: the parent's version on the left and the commit's on the right, lined up and highlighted in the file's language with your theme, as in [Compare](compare.md). The headers name the file's path in the repository and the two commits. Use next/previous change as in Compare; nothing can be copied across or edited. **Edit → Find → Find…** (⌘F) opens the diff's find bar when you are working in the details or the diff, and goes to the commit search field when you are in the graph, the sidebar or the search field; **Find Next** and **Find Previous** (⌘G, ⇧⌘G) search the diff. Selecting another commit clears it; a live update keeps it. Binary files, files over 8 MB and submodules show a note instead.

In a partial clone missing file contents, line counts aren't shown, renames show as a deletion and an addition, and a file's changes can't be shown. Missing trees mean no file list. History says which.

## Actions

Right-click a commit in the graph for:

- **Copy Hash** and **Copy Message** (the full message).
- For each worktree with that commit checked out: **Open in TextMate**, **Reveal in Finder**, and **Compare With ▸**, which lists the repository's other worktrees and opens the pair in [Compare](compare.md).

A worktree's context menu in the sidebar has the same worktree actions. None of them changes the repository.

## Live update

History watches the repository's Git folder. A commit, a new or moved branch, a fetch or a `git worktree add`, made anywhere (TextMate's terminal, another app), shows within about a second. The selected commit stays selected and the top row stays on top, even when new rows push them down. Only changes that can move a branch or worktree count: `git status` and similar commands don't redraw anything.

## Development

`make` builds `History.app` and the `tm-history` launcher and embeds them in TextMate's `Contents/Helpers` and `Contents/MacOS`. TextMate opens History with a `textmate-history://open?repository=<path>` URL, which `src/history_url.h` builds and parses for the launcher, the app and the **Repository History** menu item (`Applications/TextMate/src/AppController Menus.mm`).

Branches and remote branches are listed without peeling (which reads every ref's object, slow with tens of thousands); only tags are peeled. Every git command runs as `git --git-dir=<common Git folder> -c log.showSignature=false` (signature checks would print text into what History parses) with `GIT_NO_LAZY_FETCH=1` (no downloads in partial clones), `GIT_OPTIONAL_LOCKS=0` (no index refreshes) and `GIT_TERMINAL_PROMPT=0`. Git is found the way TextMate finds it (`TM_GIT`, then the path).

| File | Contents |
|---|---|
| `src/git_parse.{h,cc}` | Parsers for git's output (worktrees, refs, the log, changed files); no git, no AppKit |
| `src/git_repository.{h,mm}` | Runs git: the repository, snapshot (worktrees, refs, base), ahead/behind, commit detail, search, `in_history` |
| `src/HistoryLogStream.{h,mm}` | Streams `git log` a page at a time, with back-pressure, a stall watchdog and clean cancellation |
| `src/history_graph.{h,cc}` | Lane layout in the style of Git's `graph.c`: each row records its own line segments; the base keeps the first column |
| `src/history_filter.{h,cc}` | Turns the sidebar and bar choices into `git log` revisions (hidden refs via `--exclude`; never tags), which labels show, and the spine |
| `src/HistoryModel.{h,mm}` | The rows, labels, paging, search, detail reading, saved choices (`HistoryFilters` in History's defaults) and the Git folder watch (`compare::folder_watch_t`) |
| `src/HistoryWindowController.mm` | Window, bar, table, kept selection and scroll position, context menu |
| `src/HistoryGraphView.mm` | A row's lanes and dot, and its labels and subject |
| `src/HistorySidebar.mm` | The sidebar, its checkboxes and ahead/behind counts |
| `src/HistoryCommitView.mm` | The detail pane's message and metadata, and the table of changed files |
| `src/HistoryActions.mm` | Copy, Open in TextMate, Reveal in Finder, Compare With |

Tests (see CLAUDE.md for running them):

| Suite | Covers |
|---|---|
| `history-url` | The URL |
| `history-parse` | The parsers, on fixed output |
| `history-repository` | A temporary repository with a merge, a rename, a binary file, tags of each kind, worktrees and a fake remote: every parsed field, detail compared with `git show --numstat`, search, `in_history`, and a partial clone staying offline |
| `history-stream` | Paging and back-pressure, order, first parent, cancelling, git errors, a stalled git |
| `history-graph` | The layout on hand-checked shapes, random graphs and this repository's history: every line continuous and leading to its parent |
| `history-filter` | The revisions and labels for each choice |
| `history-model` | Paging, labels, reloads, each filter's commit count, search, saved choices, which parents are in view, live update; `history_model_tests --benchmark <git folder>` times a repository |
| `history-window` | The real window offscreen: the layout, a commit made elsewhere keeping the selection and top row, every action |
| `history-launch` | The app binary starts |
| `tm-history-help`, `tm-history-rejects-missing-folder` | The launcher |

`history-window` needs a GUI session.

The app icon, `resources/History.icns`, is drawn from TextMate's own icon by `resources/make_icon.swift`: the flower with a small vertical commit graph on its right, in the colours of History's lanes. After changing the script, run `swift Applications/History/resources/make_icon.swift` from the repository root and commit the new `History.icns`; the script also writes an uncommitted 1024 px `History-preview.png`.

A file's changes use Compare's `CompareDiffView` with `readOnly` set (no copy arrows, no language servers): History builds Compare's diff, tree, syntax and language sources into itself (`_history_diff_sources` in its CMakeLists) and loads the bundle index at startup as Compare does. `HistoryModel readFile:` reads the two blobs (`git cat-file blob`, from the ids `git diff-tree --raw` lists) into a temporary folder of its own, under the file's name so highlighting finds its type, and removes it when the window closes.

Ad-hoc signed builds (`CS_IDENTITY` `-`) have no Team ID, so the hardened runtime would refuse the build's dylibs: `Entitlements.plist` then sets `com.apple.security.cs.disable-library-validation`, by the same rule as Compare and ThemeEditor.
