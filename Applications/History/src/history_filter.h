#ifndef HISTORY_FILTER_H_P8V3XQ6T
#define HISTORY_FILTER_H_P8V3XQ6T

#include "git_parse.h"
#include <string>
#include <vector>

// What the graph walks: the `git log` revisions, and the base branch.
// No git and no AppKit, so the rules are tested on made-up snapshots.

namespace history {

	struct filter_t
	{
		std::string base; // full ref name; empty for the snapshot's default

		bool operator== (filter_t const& rhs) const = default;
	};

	// The chosen base if it still exists, else the snapshot's default; may be empty.
	std::string effective_base (snapshot_t const& snapshot, filter_t const& filter);

	// Revisions for `git log`, before its `--`: detached worktrees, every local
	// branch, and the base when it is a remote branch. Other remote branches
	// and tags are never walked, so a repository's thousands of them cost
	// nothing: they only label history the local branches reach. Empty when
	// there is nothing to walk: git would otherwise walk HEAD.
	std::vector<std::string> revisions (snapshot_t const& snapshot, filter_t const& filter);

	// The base's commit, for the graph to keep its line in the first column;
	// empty without a base.
	std::string spine (snapshot_t const& snapshot, filter_t const& filter);

} /* history */

#endif /* end of include guard: HISTORY_FILTER_H_P8V3XQ6T */
