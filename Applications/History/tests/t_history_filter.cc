#include "../src/history_filter.h"

using history::filter_t;
using history::ref_kind_t;
using strings = std::vector<std::string>;

// main (checked out in /r), feature (in /r-feature), old, origin/main, tags
// v1 and tree-tag (on a tree), and a detached worktree /r-detached.
static history::snapshot_t Snapshot ()
{
	history::snapshot_t snapshot;
	snapshot.worktrees = {
		{ "/r",          "c1", "refs/heads/main"    },
		{ "/r-feature",  "c2", "refs/heads/feature" },
		{ "/r-detached", "c3", "", false, true      },
	};
	auto ref = [](std::string name, ref_kind_t kind, std::string commit){ history::ref_t res; res.name = name; res.kind = kind; res.commit = commit; return res; };
	snapshot.refs = {
		ref("refs/heads/main", ref_kind_t::branch, "c1"),
		ref("refs/heads/feature", ref_kind_t::branch, "c2"),
		ref("refs/heads/old", ref_kind_t::branch, "c4"),
		ref("refs/remotes/origin/main", ref_kind_t::remote, "c1"),
		ref("refs/tags/v1", ref_kind_t::tag, "c4"),
		ref("refs/tags/tree-tag", ref_kind_t::tag, ""),
	};
	snapshot.base = "refs/remotes/origin/main";
	return snapshot;
}

void test_everything_is_shown_by_default ()
{
	auto snapshot = Snapshot();
	OAK_ASSERT(history::revisions(snapshot, { }) == strings({ "c3", "--branches", "--remotes" })); // tags only label
	for(auto const& ref : snapshot.refs)
		OAK_ASSERT_EQ(history::shows_ref(snapshot, { }, ref), !ref.commit.empty());
	OAK_ASSERT(history::shows_detached({ }, snapshot.worktrees[2]));
	OAK_ASSERT(!history::shows_detached({ }, snapshot.worktrees[0]));
}

void test_hidden_refs_are_excluded_by_their_short_names ()
{
	auto snapshot = Snapshot();
	filter_t filter;
	filter.hidden = { "refs/heads/old", "refs/remotes/origin/main", "refs/tags/v1", "/r-detached" };
	OAK_ASSERT(history::revisions(snapshot, filter) == strings({ "--exclude=old", "--branches", "--exclude=origin/main", "--remotes" }));
	OAK_ASSERT(!history::shows_ref(snapshot, filter, snapshot.refs[4])); // v1's label
	OAK_ASSERT(!history::shows_ref(snapshot, filter, snapshot.refs[2]));
	OAK_ASSERT(history::shows_ref(snapshot, filter, snapshot.refs[0]));
	OAK_ASSERT(!history::shows_detached(filter, snapshot.worktrees[2]));
}

void test_hidden_sections_are_left_out ()
{
	auto snapshot = Snapshot();
	filter_t filter;
	filter.hidden_kinds = { ref_kind_t::tag, ref_kind_t::remote };
	filter.hidden = { "refs/tags/v1" }; // in a hidden section: no --exclude needed
	OAK_ASSERT(history::revisions(snapshot, filter) == strings({ "c3", "--branches" }));
	OAK_ASSERT(!history::shows_ref(snapshot, filter, snapshot.refs[3]));

	filter.hidden_kinds.insert(ref_kind_t::branch);
	filter.hidden.insert("/r-detached");
	OAK_ASSERT(history::revisions(snapshot, filter).empty());
}

void test_worktree_branches_only_keeps_the_base ()
{
	auto snapshot = Snapshot();
	filter_t filter;
	filter.worktrees_only = true;
	OAK_ASSERT(history::revisions(snapshot, filter) == strings({ "c3", "refs/heads/main", "refs/heads/feature", "refs/remotes/origin/main" }));
	OAK_ASSERT(history::shows_ref(snapshot, filter, snapshot.refs[0]));
	OAK_ASSERT(!history::shows_ref(snapshot, filter, snapshot.refs[2])); // old: no worktree
	OAK_ASSERT(history::shows_ref(snapshot, filter, snapshot.refs[3]));  // the base
	OAK_ASSERT(!history::shows_ref(snapshot, filter, snapshot.refs[4])); // a tag

	// Hiding a worktree's branch drops it; the base stays even when hidden.
	filter.hidden = { "refs/heads/feature", "refs/remotes/origin/main" };
	OAK_ASSERT(history::revisions(snapshot, filter) == strings({ "c3", "refs/heads/main", "refs/remotes/origin/main" }));
	OAK_ASSERT(history::shows_ref(snapshot, filter, snapshot.refs[3]));
}

void test_the_chosen_base ()
{
	auto snapshot = Snapshot();
	filter_t filter;
	OAK_ASSERT_EQ(history::effective_base(snapshot, filter), "refs/remotes/origin/main");
	filter.base = "refs/heads/old";
	OAK_ASSERT_EQ(history::effective_base(snapshot, filter), "refs/heads/old");
	filter.worktrees_only = true;
	OAK_ASSERT(history::revisions(snapshot, filter).back() == "refs/heads/old");
	filter.base = "refs/heads/deleted"; // gone since it was chosen
	OAK_ASSERT_EQ(history::effective_base(snapshot, filter), "refs/remotes/origin/main");
	filter.base = "refs/tags/tree-tag"; // not a commit
	OAK_ASSERT_EQ(history::effective_base(snapshot, filter), "refs/remotes/origin/main");
}

void test_tags_never_add_history ()
{
	auto snapshot = Snapshot();
	filter_t filter;
	filter.hidden_kinds = { ref_kind_t::branch, ref_kind_t::remote };
	filter.hidden = { "/r-detached" };
	OAK_ASSERT(history::revisions(snapshot, filter).empty()); // shown tags alone draw nothing
	OAK_ASSERT(history::shows_ref(snapshot, filter, snapshot.refs[4]));
}

void test_the_spine_is_the_shown_base ()
{
	auto snapshot = Snapshot();
	filter_t filter;
	OAK_ASSERT_EQ(history::spine(snapshot, filter), "c1"); // origin/main
	filter.base = "refs/heads/feature";
	OAK_ASSERT_EQ(history::spine(snapshot, filter), "c2");
	filter.hidden = { "refs/heads/feature" }; // a hidden base has no line to keep
	OAK_ASSERT_EQ(history::spine(snapshot, filter), "");
	filter.worktrees_only = true; // where the base is always shown
	OAK_ASSERT_EQ(history::spine(snapshot, filter), "c2");
	filter = { };
	filter.hidden_kinds = { ref_kind_t::remote };
	OAK_ASSERT_EQ(history::spine(snapshot, filter), "");
}
