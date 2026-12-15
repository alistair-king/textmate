# Projects popup

Press **Cmd+Shift+P** to open the projects popup. It lists your **projects**
first, then your **Recent Folders**.

With a window open, the popup is attached to it and closes when you click
elsewhere. With no windows open (at launch, or after closing the last one) it
stands alone and stays up when you click elsewhere or switch apps; Escape or a
choice closes it, and so does a window opening or coming forward (for example
a file opened from the Finder).

## Projects

A project is a folder named after it that holds the main branch's checkout and
each worktree beside it, every one in a folder of its own:

```text
~/Development/textmate/          ← the project
├── develop/                     ← main checkout (holds .git)
├── feature-x/                   ← worktree
└── fix-y/                       ← worktree
```

The list of projects is fixed: a folder becomes a project only when you make it
one, so opening other folders doesn't add to it. **New Project…** (with
Worktrees) registers the project it creates. **Projects → Add Project…** (also in
the popup's **…** menu, and as **Add as Project…** on a recent folder) registers
an existing one: choose the project's folder, or any folder inside one of its
worktrees if the project is already marked. A folder holding several
repositories and a folder without Git are refused. Adding a project
whose main checkout isn't marked yet sets `textmate.layout = worktrees` in its
local Git config, as New Project does, so window titles show the project's name.
The first time the popup opens, recent projects already laid out this way are
registered: those whose main checkout is marked, or whose folder is named after
the repository's `origin`.

Each project has a row of its own with its name, folder and worktree count, and
its worktrees below it: the main checkout first, then the others by name.
Choosing the project's row opens the worktree you're most likely to want: one
already in a window (the frontmost), otherwise the one used most recently,
otherwise the main checkout. Each row shows the
worktree's folder and the branch Git reports as checked out there (a detached
checkout shows a short commit ID), with **Current**, **Open** and **Locked**
markers. Only the main checkout and the folders beside it belong to a project; a
worktree made elsewhere (for example by an agent, under `.claude/worktrees/`)
is listed under Recent Folders if you open it. The project you're working in is
listed first; the others follow by name. A project whose folder is missing, for
example on a disk that isn't mounted, is left out until the folder is back.

Right-click a project or one of its worktrees for:

- **New Worktree…**: a branch checked out in a new folder beside the main
  checkout, named after the branch. If the branch already has a worktree, that
  opens instead. A local branch is used as is; otherwise TextMate asks
  `origin` for it and, if it's there, fetches it and tracks it (a single-branch
  clone's fetch configuration gains the branch). A branch `origin` doesn't
  have starts at the main checkout's current commit. Git's prompts are off, so
  fetching needs an SSH agent key or an HTTPS credential helper. If `origin`
  can't be reached, nothing is created: TextMate says so and offers **Create
  Without Fetching**, which uses a copy of the branch fetched earlier or
  starts a new one.
- **Remove Worktree…** (any worktree but the main checkout): deletes its folder
  with `git worktree remove`; its branch is kept. It's refused while a document
  from the worktree has unsaved changes in any window, and Git refuses a locked
  worktree. The confirmation says when the worktree has uncommitted changes or
  untracked files (they are lost) and when its windows will close (ending any
  terminals in them).
- **Rename Project…**: the name shown in the popup. The folder keeps its name;
  an empty name uses the folder's again.
- **Remove Project**: takes the project off the list. Its folders and worktrees
  are not touched; Add Project adds it again.

The **…** menu beside the search field offers New Project…, Add Project…, and
the same actions for the selected row.

### Converting a plain clone

Add Project… on a plain clone (the repository is the folder itself, as
`git clone` makes it) offers to convert it: `~/src/foo/` becomes the project
folder and the checkout moves into `~/src/foo/<branch>/`, named after its
current branch. Its existing worktrees are repaired so they keep working,
including any inside it, which move with it; uncommitted changes and untracked
files move too, and nothing is committed. The layout is marked, the project
registered, saved window state for the folder follows it, and the checkout
opens.

It's refused while a TextMate window has the folder or a file in it open, for
a detached HEAD (check out a branch first), and for the main checkout of a
project that already has worktrees beside it (add its folder instead). Close
terminals and other apps working in the folder first: their working directory
moves with it. If a step fails, the earlier steps are undone and the clone is
left as it was.

## Projects menu

The **Projects** menu acts on the project of the frontmost window:

- **Open Project…** (⌘⇧P) opens this popup.
- **New Project…** and **Add Project…**, as above.
- **New Worktree…**, as in the popup.
- **Open Worktree ▸** lists the project's worktrees (branch, and folder when
  it differs), the front window's ticked. Choosing one brings its window
  forward or opens it. A missing worktree is listed but can't be chosen.
- **Remove Worktree ▸** lists the worktrees other than the main checkout and
  removes the one you choose, as in the popup. Locked and missing ones are
  listed but can't be chosen.
- **Compare To ▸** (shown when there's another worktree) and **Repository
  History**: see [Compare](compare.md) and [History](history.md).
- **View Uncommitted Changes** opens Compare on the front window's worktree
  against its last commit: see [Uncommitted changes](compare.md#uncommitted-changes).

Without a registered project in front, New Worktree… is disabled and the
submenus say so; **Add Project…** makes a project of a folder. View
Uncommitted Changes needs only a folder in Git, project or not.

These replace the Git bundle's Worktrees commands (List, Open, Create and
Open, and Remove Worktree), which worked in any checkout but couldn't see
TextMate's windows or unsaved documents.

## Recent Folders

Recent Folders are the other folders you have opened, and those open in a
window, most recent first, under their own heading after the projects. Right-click
one for **Add as Project…**.
Repositories with several worktrees are grouped as they are among the projects.
Saved subfolders of a Git checkout are folded into one entry at the checkout's
root; independent nested repositories remain separate.

## Searching and opening

Type a project name, branch name, or folder fragment to filter the list.
Matching worktrees stay under their project's row, which then shows how many of
its worktrees match; projects still come before recent folders.
Existing command-palette prefixes such as `>` and `@` still select their normal
modes. Arrow keys move between rows, including projects' rows; the Recent Folders
heading is skipped. Select a row to
bring its window forward or open the folder with TextMate's normal project
session restoration. Opening another worktree doesn't change the branch of the
one you're in.

## Git information

Cached information appears immediately; Git information is refreshed in the
background each time the popup opens, keeping the search text and selection.
Branch changes made outside TextMate appear on the next refresh. Worktree
folders are resolved to canonical paths, so symbolic links don't create
duplicate entries. Each repository is asked with a two-second timeout, and
discovery doesn't change files or the index.

Projects are kept in `~/Library/Application Support/TextMate/Projects.plist`.
Each window's open tabs and layout are still saved per folder, as before.

## When a folder disappears

If a window's folder is removed or moved while the window is open, for example
by `git worktree remove` in a terminal, the window shows a sheet saying so:
**Close Window** closes it (asking about unsaved changes as usual), **Keep
Open** leaves it, with its documents, and doesn't ask again.
