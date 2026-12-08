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

void test_local_branches_and_a_remote_base_are_walked ()
{
	auto snapshot = Snapshot();
	OAK_ASSERT(history::revisions(snapshot, { }) == strings({ "c3", "--branches", "refs/remotes/origin/main" })); // tags and other remotes only label
}

void test_a_local_base_adds_nothing ()
{
	auto snapshot = Snapshot();
	filter_t filter;
	filter.base = "refs/heads/old";
	OAK_ASSERT(history::revisions(snapshot, filter) == strings({ "c3", "--branches" }));
}

void test_nothing_to_walk ()
{
	history::snapshot_t snapshot; // a new repository: no commits, no branches
	OAK_ASSERT(history::revisions(snapshot, { }).empty());
	auto ref = [](std::string name, ref_kind_t kind, std::string commit){ history::ref_t res; res.name = name; res.kind = kind; res.commit = commit; return res; };
	snapshot.refs = { ref("refs/tags/v1", ref_kind_t::tag, "c1"), ref("refs/remotes/origin/x", ref_kind_t::remote, "c2") };
	OAK_ASSERT(history::revisions(snapshot, { }).empty()); // no base: the remote is only a label
}

void test_the_chosen_base ()
{
	auto snapshot = Snapshot();
	filter_t filter;
	OAK_ASSERT_EQ(history::effective_base(snapshot, filter), "refs/remotes/origin/main");
	filter.base = "refs/heads/old";
	OAK_ASSERT_EQ(history::effective_base(snapshot, filter), "refs/heads/old");
	filter.base = "refs/heads/deleted"; // gone since it was chosen
	OAK_ASSERT_EQ(history::effective_base(snapshot, filter), "refs/remotes/origin/main");
	filter.base = "refs/tags/tree-tag"; // not a commit
	OAK_ASSERT_EQ(history::effective_base(snapshot, filter), "refs/remotes/origin/main");
}

void test_the_spine_is_the_base ()
{
	auto snapshot = Snapshot();
	filter_t filter;
	OAK_ASSERT_EQ(history::spine(snapshot, filter), "c1"); // origin/main
	filter.base = "refs/heads/feature";
	OAK_ASSERT_EQ(history::spine(snapshot, filter), "c2");
	snapshot.base = "";
	OAK_ASSERT_EQ(history::spine(snapshot, { }), "");
}
