#include "../src/git_parse.h"

static std::string const A(40, 'a'), B(40, 'b'), C(40, 'c'), T(40, 't'), U(40, 'u');

static std::string Z (std::initializer_list<std::string> fields) // each followed by NUL
{
	std::string res;
	for(auto const& field : fields)
		res += field + '\0';
	return res;
}

void test_worktrees ()
{
	std::string output = Z({ "worktree /r", "HEAD " + A, "branch refs/heads/main", "", "worktree /det", "HEAD " + B, "detached", "locked", "", "worktree /gone", "HEAD " + C, "branch refs/heads/old", "prunable gitdir file points to non-existent location", "", "worktree /bare.git", "bare", "" });
	auto worktrees = history::parse_worktrees(output);
	OAK_ASSERT_EQ(worktrees.size(), 4);
	OAK_ASSERT_EQ(worktrees[0].path, "/r");
	OAK_ASSERT_EQ(worktrees[0].head, A);
	OAK_ASSERT_EQ(worktrees[0].branch, "refs/heads/main");
	OAK_ASSERT(!worktrees[0].detached && !worktrees[0].locked);
	OAK_ASSERT(worktrees[1].detached && worktrees[1].locked && worktrees[1].branch.empty());
	OAK_ASSERT(worktrees[2].prunable);
	OAK_ASSERT(worktrees[3].bare && worktrees[3].head.empty());
}

static std::string RefLine (std::initializer_list<std::string> fields)
{
	std::string res;
	for(auto const& field : fields)
		res += (res.empty() ? "" : std::string(1, '\0')) + field;
	return res + "\n";
}

void test_refs_peel_tags_and_skip_symbolic_refs ()
{
	std::string output =
		RefLine({ "refs/heads/main", "commit", A, "", "", "", "refs/remotes/origin/main", "ahead 2, behind 1" }) +
		RefLine({ "refs/heads/gone", "commit", B, "", "", "", "refs/remotes/origin/gone", "gone" }) +
		RefLine({ "refs/remotes/origin/HEAD", "commit", A, "", "", "refs/remotes/origin/main", "", "" }) +
		RefLine({ "refs/remotes/origin/main", "commit", B, "", "", "", "", "" }) +
		RefLine({ "refs/tags/light", "commit", C, "", "", "", "", "" }) +
		RefLine({ "refs/tags/annotated", "tag", T, "commit", A, "", "", "" }) +
		RefLine({ "refs/tags/on-tree", "tag", U, "tree", B, "", "", "" });
	std::vector<std::string> remoteHeads;
	auto refs = history::parse_refs(output, &remoteHeads);
	OAK_ASSERT_EQ(refs.size(), 6);
	OAK_ASSERT_EQ(remoteHeads.size(), 1);
	OAK_ASSERT_EQ(remoteHeads[0], "refs/remotes/origin/main");

	OAK_ASSERT(refs[0].kind == history::ref_kind_t::branch);
	OAK_ASSERT_EQ(refs[0].short_name(), "main");
	OAK_ASSERT_EQ(refs[0].commit, A);
	OAK_ASSERT_EQ(refs[0].upstream, "refs/remotes/origin/main");
	OAK_ASSERT_EQ(refs[0].ahead, 2);
	OAK_ASSERT_EQ(refs[0].behind, 1);
	OAK_ASSERT(refs[1].upstream_gone && refs[1].ahead == 0);
	OAK_ASSERT(refs[2].kind == history::ref_kind_t::remote);
	OAK_ASSERT_EQ(refs[2].short_name(), "origin/main");
	OAK_ASSERT(refs[3].kind == history::ref_kind_t::tag);
	OAK_ASSERT_EQ(refs[3].commit, C);

	// An annotated tag labels the commit it peels to, not its own tag object.
	OAK_ASSERT_EQ(refs[4].object, T);
	OAK_ASSERT_EQ(refs[4].object_type, "tag");
	OAK_ASSERT_EQ(refs[4].commit, A);
	// A tag on a tree labels no commit.
	OAK_ASSERT(refs[5].commit.empty());
}

void test_default_base ()
{
	auto ref = [](std::string const& name){ history::ref_t r; r.name = name; r.commit = A; return r; };
	std::vector<history::ref_t> refs = { ref("refs/heads/develop"), ref("refs/heads/master"), ref("refs/remotes/upstream/trunk"), ref("refs/remotes/origin/main") };
	OAK_ASSERT_EQ(history::default_base(refs, { "refs/remotes/upstream/trunk", "refs/remotes/origin/main" }), "refs/remotes/origin/main");
	OAK_ASSERT_EQ(history::default_base(refs, { "refs/remotes/upstream/trunk" }), "refs/remotes/upstream/trunk");
	OAK_ASSERT_EQ(history::default_base(refs, { }), "refs/heads/master");
	OAK_ASSERT_EQ(history::default_base(refs, { "refs/remotes/origin/missing" }), "refs/heads/master");
	OAK_ASSERT_EQ(history::default_base({ ref("refs/heads/feature") }, { }), "");
}

void test_log_decoder_across_every_split ()
{
	std::string output = Z({ A, B + " " + C, "Ann", "ann@x", "1700000000", "Cam", "1700000100", "Merge branch ‘x’" }) + Z({ B, "", "Bob", "bob@x", "1600000000", "Bob", "1600000000", "root" });
	for(size_t split = 0; split <= output.size(); ++split)
	{
		history::log_decoder_t decoder;
		std::vector<history::commit_t> commits;
		decoder.feed(output.data(), split, &commits);
		decoder.feed(output.data() + split, output.size() - split, &commits);
		OAK_ASSERT_EQ(commits.size(), 2);
		OAK_ASSERT(!decoder.has_partial_record());
		OAK_ASSERT_EQ(commits[0].id, A);
		OAK_ASSERT_EQ(commits[0].parents.size(), 2);
		OAK_ASSERT_EQ(commits[0].parents[1], C);
		OAK_ASSERT_EQ(commits[0].author_email, "ann@x");
		OAK_ASSERT_EQ(commits[0].commit_time, 1700000100);
		OAK_ASSERT_EQ(commits[0].subject, "Merge branch ‘x’");
		OAK_ASSERT(commits[1].parents.empty()); // a root commit
	}

	history::log_decoder_t decoder;
	std::vector<history::commit_t> commits;
	decoder.feed(output.data(), 50, &commits);
	OAK_ASSERT(commits.empty() && decoder.has_partial_record());
}

void test_changes_with_counts_renames_and_binary ()
{
	// As captured from git 2.54: raw records first, then numstat in the same order.
	std::string output = Z({ ":100644 100644 " + A + " " + B + " M", "bin.dat", ":100644 100644 " + A + " " + C + " R080", "keep.txt", "moved.txt", ":000000 100644 " + std::string(40, '0') + " " + A + " A", "new file.txt", "-\t-\tbin.dat", "1\t0\t", "keep.txt", "moved.txt", "12\t0\tnew file.txt" });
	bool counts = false;
	auto changes = history::parse_changes(output, &counts);
	OAK_ASSERT(counts);
	OAK_ASSERT_EQ(changes.size(), 3);
	OAK_ASSERT_EQ(changes[0].status, 'M');
	OAK_ASSERT(changes[0].binary);
	OAK_ASSERT_EQ(changes[1].status, 'R');
	OAK_ASSERT_EQ(changes[1].old_path, "keep.txt");
	OAK_ASSERT_EQ(changes[1].path, "moved.txt");
	OAK_ASSERT_EQ(changes[1].added, 1);
	OAK_ASSERT_EQ(changes[2].status, 'A');
	OAK_ASSERT_EQ(changes[2].path, "new file.txt");
	OAK_ASSERT_EQ(changes[2].added, 12);
	// The blobs compared; none for the side without the file.
	OAK_ASSERT_EQ(changes[0].old_object, A);
	OAK_ASSERT_EQ(changes[0].new_object, B);
	OAK_ASSERT_EQ(changes[1].new_object, C);
	OAK_ASSERT_EQ(changes[2].old_object, "");
	OAK_ASSERT_EQ(changes[2].new_object, A);
	OAK_ASSERT(!changes[0].submodule);
}

void test_a_submodule_change ()
{
	auto changes = history::parse_changes(Z({ ":160000 160000 " + A + " " + B + " M", "vendor/lib" }));
	OAK_ASSERT_EQ(changes.size(), 1);
	OAK_ASSERT(changes[0].submodule);
	OAK_ASSERT_EQ(changes[0].old_object, A);
}

void test_changes_without_counts ()
{
	// --raw alone, as when blobs are missing: files, but no counts.
	std::string output = Z({ ":100644 000000 " + A + " " + std::string(40, '0') + " D", "gone.txt" });
	bool counts = true;
	auto changes = history::parse_changes(output, &counts);
	OAK_ASSERT(!counts);
	OAK_ASSERT_EQ(changes.size(), 1);
	OAK_ASSERT_EQ(changes[0].status, 'D');
	OAK_ASSERT_EQ(changes[0].old_object, A);
	OAK_ASSERT_EQ(changes[0].new_object, "");

	OAK_ASSERT(history::parse_changes("", &counts).empty());
	OAK_ASSERT(counts); // nothing changed: nothing is missing
}

void test_left_right ()
{
	int left = -1, right = -1;
	OAK_ASSERT(history::parse_left_right("3\t5\n", &left, &right));
	OAK_ASSERT_EQ(left, 3);
	OAK_ASSERT_EQ(right, 5);
	OAK_ASSERT(!history::parse_left_right("", &left, &right));
	OAK_ASSERT(!history::parse_left_right("fatal", &left, &right));
}
