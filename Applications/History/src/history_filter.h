#ifndef HISTORY_FILTER_H_P8V3XQ6T
#define HISTORY_FILTER_H_P8V3XQ6T

#include "git_parse.h"
#include <set>
#include <string>
#include <vector>

// Which refs the graph shows, and the `git log` revisions that walk them.
// No git and no AppKit, so the rules are tested on made-up snapshots.

namespace history {

	struct filter_t
	{
		std::set<std::string> hidden;        // full ref names; a detached worktree's path
		std::set<ref_kind_t> hidden_kinds;   // whole sidebar sections
		bool worktrees_only = false;         // worktree branches, detached worktrees and the base
		bool first_parent   = false;
		std::string base;                    // full ref name; empty for the snapshot's default

		bool operator== (filter_t const& rhs) const = default;
	};

	// The chosen base if it still exists, else the snapshot's default; may be empty.
	std::string effective_base (snapshot_t const& snapshot, filter_t const& filter);

	// Revisions for `git log`, before its `--`: worktrees, branches and remote
	// branches, never tags, so a tag only labels history a shown branch
	// reaches. Hidden refs are left out with `--exclude`, so thousands of them
	// never become arguments. Empty when nothing is shown: git would otherwise
	// walk HEAD.
	std::vector<std::string> revisions (snapshot_t const& snapshot, filter_t const& filter);

	// The base's commit when the base is shown, for the graph to keep its line
	// in the first column; empty otherwise.
	std::string spine (snapshot_t const& snapshot, filter_t const& filter);

	// Whether a ref, or a detached worktree, is shown (has its label and history).
	bool shows_ref (snapshot_t const& snapshot, filter_t const& filter, ref_t const& ref);
	bool shows_detached (filter_t const& filter, worktree_t const& worktree);

} /* history */

#endif /* end of include guard: HISTORY_FILTER_H_P8V3XQ6T */
