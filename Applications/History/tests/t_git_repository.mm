#import "../src/git_repository.h"
#import <io/exec.h>

// Runs git in `folder`; nil on success, else its output. `output` gets stdout.
static NSString* Git (NSString* folder, NSArray<NSString*>* arguments, NSString** output = nullptr)
{
	NSTask* task = [NSTask new];
	task.executableURL = [NSURL fileURLWithPath:@HISTORY_TEST_GIT];
	task.currentDirectoryURL = [NSURL fileURLWithPath:folder];
	task.arguments = arguments;
	NSMutableDictionary* environment = [NSProcessInfo.processInfo.environment mutableCopy];
	[environment addEntriesFromDictionary:@{ @"GIT_AUTHOR_NAME": @"t", @"GIT_AUTHOR_EMAIL": @"t@t", @"GIT_COMMITTER_NAME": @"t", @"GIT_COMMITTER_EMAIL": @"t@t", @"GIT_CONFIG_GLOBAL": @"/dev/null", @"GIT_ADVICE": @"0" }];
	task.environment = environment;
	NSPipe* out = [NSPipe pipe];
	NSPipe* err = [NSPipe pipe];
	task.standardOutput = out;
	task.standardError  = err;
	[task launchAndReturnError:nil];
	NSData* data   = [out.fileHandleForReading readDataToEndOfFile];
	NSData* errors = [err.fileHandleForReading readDataToEndOfFile];
	[task waitUntilExit];
	if(output)
		*output = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
	return task.terminationStatus == 0 ? nil : [[NSString alloc] initWithData:errors encoding:NSUTF8StringEncoding];
}

static std::string Rev (NSString* folder, NSString* revision)
{
	NSString* output;
	OAK_ASSERT(Git(folder, @[ @"rev-parse", revision ], &output) == nil);
	return [output stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet].UTF8String;
}

static NSString* TemporaryFolder (NSString* prefix)
{
	NSString* folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[prefix stringByAppendingString:NSUUID.UUID.UUIDString]];
	[NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
	// The real path, as git records it: /var is /private/var. (NSString's
	// stringByResolvingSymlinksInPath strips /private again.)
	char real[PATH_MAX];
	return realpath(folder.fileSystemRepresentation, real) ? @(real) : folder;
}

// A repository `project` with a commit and a linked worktree, and a bare clone,
// in a fresh folder (real path: /tmp is /private/tmp).
static NSString* Fixture ()
{
	NSString* base = TemporaryFolder(@"history-repo-");
	// Reached through a symlink: resolving still gives the real paths.
	NSString* link = [base stringByAppendingPathComponent:@"link"];
	[NSFileManager.defaultManager createSymbolicLinkAtPath:link withDestinationPath:@"project" error:nil];
	NSString* project = [base stringByAppendingPathComponent:@"project"];
	[NSFileManager.defaultManager createDirectoryAtPath:[project stringByAppendingPathComponent:@"sub"] withIntermediateDirectories:YES attributes:nil error:nil];
	[@"x" writeToFile:[project stringByAppendingPathComponent:@"sub/file"] atomically:NO encoding:NSUTF8StringEncoding error:nil];
	OAK_ASSERT(Git(project, @[ @"init", @"-q", @"-b", @"main" ]) == nil);
	OAK_ASSERT(Git(project, @[ @"add", @"." ]) == nil);
	OAK_ASSERT(Git(project, @[ @"commit", @"-qm", @"first" ]) == nil);
	OAK_ASSERT(Git(project, @[ @"worktree", @"add", @"-q", @"-b", @"feature", @"../feature" ]) == nil);
	OAK_ASSERT(Git(base, @[ @"clone", @"-q", @"--bare", @"project", @"mirror.git" ]) == nil);
	return base;
}

void test_resolves_main_worktree_linked_worktree_and_bare_repository ()
{
	NSString* base = Fixture();
	NSString* git  = @HISTORY_TEST_GIT;
	NSString* commonDir = [base stringByAppendingPathComponent:@"project/.git"];

	history::repository_t main;
	OAK_ASSERT(history::resolve_repository(git, [base stringByAppendingPathComponent:@"project/sub"], &main));
	OAK_ASSERT([main.commonDir isEqualToString:commonDir]);
	OAK_ASSERT([main.worktree isEqualToString:[base stringByAppendingPathComponent:@"project"]]);
	OAK_ASSERT([main.name isEqualToString:@"project"]);

	history::repository_t viaLink;
	OAK_ASSERT(history::resolve_repository(git, [base stringByAppendingPathComponent:@"link/sub"], &viaLink));
	OAK_ASSERT([viaLink.commonDir isEqualToString:commonDir]);
	OAK_ASSERT([viaLink.worktree isEqualToString:main.worktree]);

	// A linked worktree is the same repository: same common Git folder and name.
	history::repository_t linked;
	OAK_ASSERT(history::resolve_repository(git, [base stringByAppendingPathComponent:@"feature"], &linked));
	OAK_ASSERT([linked.commonDir isEqualToString:commonDir]);
	OAK_ASSERT([linked.worktree isEqualToString:[base stringByAppendingPathComponent:@"feature"]]);
	OAK_ASSERT([linked.name isEqualToString:@"project"]);

	history::repository_t bare;
	OAK_ASSERT(history::resolve_repository(git, [base stringByAppendingPathComponent:@"mirror.git"], &bare));
	OAK_ASSERT([bare.commonDir isEqualToString:[base stringByAppendingPathComponent:@"mirror.git"]]);
	OAK_ASSERT(bare.worktree == nil);
	OAK_ASSERT([bare.name isEqualToString:@"mirror"]);

	[NSFileManager.defaultManager removeItemAtPath:base error:nil];
}

void test_a_folder_outside_any_repository_is_not_one ()
{
	NSString* folder = TemporaryFolder(@"history-none-");
	OAK_ASSERT(!history::resolve_repository(@HISTORY_TEST_GIT, folder, nullptr));
	OAK_ASSERT(!history::resolve_repository(nil, folder, nullptr));
	[NSFileManager.defaultManager removeItemAtPath:folder error:nil];
}

void test_environment_keeps_git_offline_and_read_only ()
{
	auto environment = history::git_environment();
	OAK_ASSERT_EQ(environment["GIT_NO_LAZY_FETCH"], "1");
	OAK_ASSERT_EQ(environment["GIT_OPTIONAL_LOCKS"], "0");
	OAK_ASSERT_EQ(environment["GIT_TERMINAL_PROMPT"], "0");
}

// MARK: - Reading a repository

// main: root → rename (+binary change) → merge of side; side: one commit by
// Sidney. origin/main (a fake remote, with origin/HEAD) is at the root and
// main tracks it. Tags: lightweight, annotated, a tag of that tag, one on a
// tree. Worktrees: one on branch wt, one detached.
struct rich_t { NSString* base; NSString* repo; NSString* commonDir; std::string root, side, rename, merge; };

static rich_t const& Rich ()
{
	static rich_t rich = []{
		rich_t r;
		r.base = TemporaryFolder(@"history-rich-");
		r.repo = [r.base stringByAppendingPathComponent:@"rich"];
		r.commonDir = [r.repo stringByAppendingPathComponent:@".git"];
		[NSFileManager.defaultManager createDirectoryAtPath:r.repo withIntermediateDirectories:YES attributes:nil error:nil];
		[@"a\nb\nc\nd\n" writeToFile:[r.repo stringByAppendingPathComponent:@"keep.txt"] atomically:NO encoding:NSUTF8StringEncoding error:nil];
		[[NSData dataWithBytes:"\0\1" length:2] writeToFile:[r.repo stringByAppendingPathComponent:@"bin.dat"] atomically:NO];
		for(NSArray* arguments in @[ @[ @"init", @"-q", @"-b", @"main" ], @[ @"add", @"." ], @[ @"commit", @"-qm", @"root\n\nbody line" ] ])
			OAK_ASSERT(Git(r.repo, arguments) == nil);
		r.root = Rev(r.repo, @"HEAD");

		OAK_ASSERT(Git(r.repo, @[ @"checkout", @"-qb", @"side" ]) == nil);
		[@"s\n" writeToFile:[r.repo stringByAppendingPathComponent:@"side.txt"] atomically:NO encoding:NSUTF8StringEncoding error:nil];
		OAK_ASSERT(Git(r.repo, @[ @"add", @"side.txt" ]) == nil);
		OAK_ASSERT(Git(r.repo, @[ @"commit", @"-qm", @"side change", @"--author=Sidney <s@s>" ]) == nil);
		r.side = Rev(r.repo, @"HEAD");

		OAK_ASSERT(Git(r.repo, @[ @"checkout", @"-q", @"main" ]) == nil);
		OAK_ASSERT(Git(r.repo, @[ @"mv", @"keep.txt", @"moved.txt" ]) == nil);
		[@"a\nb\nc\nd\ne\n" writeToFile:[r.repo stringByAppendingPathComponent:@"moved.txt"] atomically:NO encoding:NSUTF8StringEncoding error:nil];
		[[NSData dataWithBytes:"\0\1\2" length:3] writeToFile:[r.repo stringByAppendingPathComponent:@"bin.dat"] atomically:NO];
		OAK_ASSERT(Git(r.repo, @[ @"commit", @"-qam", @"rename and binary" ]) == nil);
		r.rename = Rev(r.repo, @"HEAD");
		OAK_ASSERT(Git(r.repo, @[ @"merge", @"-q", @"--no-ff", @"-m", @"Merge side", @"side" ]) == nil);
		r.merge = Rev(r.repo, @"HEAD");

		for(NSArray* arguments in @[
			@[ @"update-ref", @"refs/remotes/origin/main", @(r.root.c_str()) ],
			@[ @"symbolic-ref", @"refs/remotes/origin/HEAD", @"refs/remotes/origin/main" ],
			@[ @"remote", @"add", @"origin", @"file:///nonexistent-history-remote" ],
			@[ @"config", @"branch.main.remote", @"origin" ],
			@[ @"config", @"branch.main.merge", @"refs/heads/main" ],
			@[ @"tag", @"light", @(r.root.c_str()) ],
			@[ @"tag", @"-a", @"t1", @"-m", @"t1" ],
			@[ @"tag", @"-a", @"t2", @"-m", @"t2", @"t1" ],
			@[ @"tag", @"-a", @"ontree", @"-m", @"tree", @"HEAD^{tree}" ],
			@[ @"worktree", @"add", @"-q", @"-b", @"wt", @"../rich-wt" ],
			@[ @"worktree", @"add", @"-q", @"--detach", @"../rich-detached", @(r.side.c_str()) ],
		])
			OAK_ASSERT(Git(r.repo, arguments) == nil);
		return r;
	}();
	return rich;
}

static history::ref_t const* FindRef (history::snapshot_t const& snapshot, std::string const& name)
{
	for(auto const& ref : snapshot.refs)
	{
		if(ref.name == name)
			return &ref;
	}
	return nullptr;
}

void test_snapshot ()
{
	rich_t const& r = Rich();
	history::snapshot_t snapshot;
	OAK_ASSERT(history::read_snapshot(@HISTORY_TEST_GIT, r.commonDir, &snapshot));

	OAK_ASSERT_EQ(snapshot.worktrees.size(), 3);
	OAK_ASSERT_EQ(snapshot.worktrees[0].path, r.repo.UTF8String);
	OAK_ASSERT_EQ(snapshot.worktrees[0].branch, "refs/heads/main");
	OAK_ASSERT_EQ(snapshot.worktrees[0].head, r.merge);
	bool detachedAtSide = false, onWt = false;
	for(auto const& worktree : snapshot.worktrees)
	{
		detachedAtSide = detachedAtSide || (worktree.detached && worktree.head == r.side);
		onWt = onWt || worktree.branch == "refs/heads/wt";
	}
	OAK_ASSERT(detachedAtSide && onWt);

	OAK_ASSERT_EQ(snapshot.base, "refs/remotes/origin/main");
	OAK_ASSERT(FindRef(snapshot, "refs/remotes/origin/HEAD") == nullptr);

	history::ref_t const* main = FindRef(snapshot, "refs/heads/main");
	OAK_ASSERT(main != nullptr);
	OAK_ASSERT_EQ(main->upstream, "refs/remotes/origin/main");
	OAK_ASSERT_EQ(main->ahead, 3); // side change, rename, merge
	OAK_ASSERT_EQ(main->behind, 0);

	history::ref_t const* light = FindRef(snapshot, "refs/tags/light");
	history::ref_t const* t1 = FindRef(snapshot, "refs/tags/t1");
	history::ref_t const* t2 = FindRef(snapshot, "refs/tags/t2");
	history::ref_t const* ontree = FindRef(snapshot, "refs/tags/ontree");
	OAK_ASSERT(light && t1 && t2 && ontree);
	OAK_ASSERT_EQ(light->commit, r.root);
	OAK_ASSERT_EQ(t1->object_type, "tag");
	OAK_ASSERT(t1->object != r.merge);
	OAK_ASSERT_EQ(t1->commit, r.merge);
	OAK_ASSERT_EQ(t2->commit, r.merge); // a tag of a tag peels to the commit
	OAK_ASSERT(ontree->commit.empty());
}

void test_ahead_behind_against_a_base ()
{
	rich_t const& r = Rich();
	int ahead = -1, behind = -1;
	OAK_ASSERT(history::ahead_behind(@HISTORY_TEST_GIT, r.commonDir, "refs/remotes/origin/main", "refs/heads/side", &ahead, &behind));
	OAK_ASSERT_EQ(ahead, 1);
	OAK_ASSERT_EQ(behind, 0);
	OAK_ASSERT(history::ahead_behind(@HISTORY_TEST_GIT, r.commonDir, "refs/heads/main", "refs/heads/side", &ahead, &behind));
	OAK_ASSERT_EQ(ahead, 0);
	OAK_ASSERT_EQ(behind, 2); // rename, merge
	OAK_ASSERT(!history::ahead_behind(@HISTORY_TEST_GIT, r.commonDir, "refs/heads/main", "refs/heads/nonexistent", &ahead, &behind));
}

static history::commit_t Commit (std::string const& id, std::vector<std::string> const& parents)
{
	history::commit_t commit;
	commit.id = id;
	commit.parents = parents;
	return commit;
}

void test_commit_detail ()
{
	rich_t const& r = Rich();
	NSString* git = @HISTORY_TEST_GIT;

	auto root = history::read_commit_detail(git, r.commonDir, Commit(r.root, { }));
	OAK_ASSERT(root.message_available);
	OAK_ASSERT_EQ(root.message, "root\n\nbody line");
	OAK_ASSERT(root.files_available && root.counts_available);
	OAK_ASSERT_EQ(root.files.size(), 2);

	auto rename = history::read_commit_detail(git, r.commonDir, Commit(r.rename, { r.root }));
	OAK_ASSERT_EQ(rename.files.size(), 2);
	OAK_ASSERT_EQ(rename.files[0].path, "bin.dat");
	OAK_ASSERT(rename.files[0].binary);
	OAK_ASSERT_EQ(rename.files[1].status, 'R');
	OAK_ASSERT_EQ(rename.files[1].old_path, "keep.txt");
	OAK_ASSERT_EQ(rename.files[1].path, "moved.txt");
	OAK_ASSERT_EQ(rename.files[1].added, 1);

	// A merge, against its first parent: what the merge brought in.
	auto merge = history::read_commit_detail(git, r.commonDir, Commit(r.merge, { r.rename, r.side }));
	OAK_ASSERT_EQ(merge.files.size(), 1);
	OAK_ASSERT_EQ(merge.files[0].status, 'A');
	OAK_ASSERT_EQ(merge.files[0].path, "side.txt");
	OAK_ASSERT_EQ(merge.files[0].added, 1);
}

// The files and counts match `git show --numstat`, which for a merge shows
// the change against its first parent with --diff-merges=first-parent.
void test_commit_detail_matches_git_show ()
{
	rich_t const& r = Rich();
	for(auto const& commit : { Commit(r.root, { }), Commit(r.rename, { r.root }), Commit(r.side, { r.root }), Commit(r.merge, { r.rename, r.side }) })
	{
		NSString* output;
		OAK_ASSERT(Git(r.repo, @[ @"show", @"--numstat", @"-M", @"--diff-merges=first-parent", @"--format=", @(commit.id.c_str()) ], &output) == nil);
		NSMutableArray* expected = [NSMutableArray array];
		for(NSString* line in [output componentsSeparatedByString:@"\n"])
		{
			if(line.length)
				[expected addObject:line];
		}

		auto detail = history::read_commit_detail(@HISTORY_TEST_GIT, r.commonDir, commit);
		NSMutableArray* actual = [NSMutableArray array];
		for(auto const& file : detail.files)
		{
			NSString* counts = file.binary ? @"-\t-" : [NSString stringWithFormat:@"%d\t%d", file.added, file.deleted];
			NSString* path = file.old_path.empty() ? @(file.path.c_str()) : [NSString stringWithFormat:@"%s => %s", file.old_path.c_str(), file.path.c_str()];
			[actual addObject:[NSString stringWithFormat:@"%@\t%@", counts, path]];
		}
		OAK_ASSERT_EQ(std::string([actual componentsJoinedByString:@"|"].UTF8String), std::string([expected componentsJoinedByString:@"|"].UTF8String));

		NSString* message;
		OAK_ASSERT(Git(r.repo, @[ @"show", @"-s", @"--format=%B", @(commit.id.c_str()) ], &message) == nil);
		OAK_ASSERT_EQ(detail.message, std::string([message stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet].UTF8String));
	}
}

// Each changed file's two versions, byte for byte, as the fixture wrote them.
void test_file_versions ()
{
	rich_t const& r = Rich();
	NSString* git = @HISTORY_TEST_GIT;
	auto Blob = [&](std::string const& object){
		std::string bytes;
		OAK_ASSERT(history::read_blob(git, r.commonDir, object, &bytes));
		return bytes;
	};
	auto rename = history::read_commit_detail(git, r.commonDir, Commit(r.rename, { r.root }));
	OAK_ASSERT_EQ(rename.files.size(), 2);
	OAK_ASSERT_EQ(Blob(rename.files[0].old_object), std::string("\0\1", 2)); // bin.dat
	OAK_ASSERT_EQ(Blob(rename.files[0].new_object), std::string("\0\1\2", 3));
	OAK_ASSERT_EQ(Blob(rename.files[1].old_object), "a\nb\nc\nd\n");     // keep.txt
	OAK_ASSERT_EQ(Blob(rename.files[1].new_object), "a\nb\nc\nd\ne\n");  // moved.txt

	auto side = history::read_commit_detail(git, r.commonDir, Commit(r.side, { r.root }));
	OAK_ASSERT_EQ(side.files.size(), 1);
	OAK_ASSERT_EQ(side.files[0].old_object, ""); // added
	OAK_ASSERT_EQ(Blob(side.files[0].new_object), "s\n");

	std::string bytes;
	OAK_ASSERT(!history::read_blob(git, r.commonDir, std::string(40, 'f'), &bytes));
}

// log.showSignature makes git print verification text before each commit's
// own output, which History would read as part of the hash and message.
void test_signature_settings_are_ignored ()
{
	NSString* base = TemporaryFolder(@"history-signed-");
	NSString* key  = [base stringByAppendingPathComponent:@"key"];
	NSTask* keygen = [NSTask launchedTaskWithExecutableURL:[NSURL fileURLWithPath:@"/usr/bin/ssh-keygen"] arguments:@[ @"-q", @"-t", @"ed25519", @"-N", @"", @"-f", key ] error:nil terminationHandler:nil];
	[keygen waitUntilExit];
	OAK_ASSERT_EQ(keygen.terminationStatus, 0);
	NSString* repo = [base stringByAppendingPathComponent:@"repo"];
	OAK_ASSERT(Git(base, @[ @"init", @"-q", @"-b", @"main", repo ]) == nil);
	for(NSArray* arguments in @[ @[ @"config", @"gpg.format", @"ssh" ], @[ @"config", @"user.signingkey", [key stringByAppendingString:@".pub"] ], @[ @"commit", @"-q", @"--allow-empty", @"-S", @"-m", @"signed work" ], @[ @"config", @"log.showSignature", @"true" ] ])
		OAK_ASSERT(Git(repo, arguments) == nil);
	std::string head = Rev(repo, @"HEAD");
	NSString* commonDir = [repo stringByAppendingPathComponent:@".git"];
	NSString* git = @HISTORY_TEST_GIT;

	std::vector<std::string> command = history::log_arguments(commonDir, { "HEAD" }, false);
	command.insert(command.begin(), HISTORY_TEST_GIT);
	std::string output = io::exec(history::git_environment(), command);
	std::vector<history::commit_t> commits;
	history::log_decoder_t decoder;
	decoder.feed(output.data(), output.size(), &commits);
	OAK_ASSERT_EQ(commits.size(), 1);
	OAK_ASSERT_EQ(commits[0].id, head);
	OAK_ASSERT_EQ(commits[0].subject, "signed work");

	std::string message;
	OAK_ASSERT(history::read_message(git, commonDir, head, &message));
	OAK_ASSERT_EQ(message, "signed work");
	OAK_ASSERT(history::search_commits(git, commonDir, history::search_field_t::message, "signed", { "HEAD" }, false, 10) == std::vector<std::string>({ head }));
	[NSFileManager.defaultManager removeItemAtPath:base error:nil];
}

void test_in_history ()
{
	rich_t const& r = Rich();
	NSString* git = @HISTORY_TEST_GIT;
	std::vector<std::string> main = { "refs/heads/main" };
	OAK_ASSERT(history::in_history(git, r.commonDir, r.side, main, false));  // the merge's second parent
	OAK_ASSERT(!history::in_history(git, r.commonDir, r.side, main, true));  // not on main's first-parent line
	OAK_ASSERT(history::in_history(git, r.commonDir, r.root, main, true));
	OAK_ASSERT(history::in_history(git, r.commonDir, r.side, { "--branches" }, true)); // side is a tip itself
	OAK_ASSERT(!history::in_history(git, r.commonDir, r.side, { "--exclude=side", "--exclude=main", "--exclude=wt", "--branches" }, true));
	OAK_ASSERT(!history::in_history(git, r.commonDir, r.merge, { "refs/remotes/origin/main" }, false)); // origin/main is the root
	OAK_ASSERT(!history::in_history(git, r.commonDir, r.root, { }, false));
}

void test_search ()
{
	rich_t const& r = Rich();
	NSString* git = @HISTORY_TEST_GIT;
	std::vector<std::string> tips = { "refs/heads/main" };

	auto byMessage = history::search_commits(git, r.commonDir, history::search_field_t::message, "RENAME", tips, false, 100);
	OAK_ASSERT_EQ(byMessage.size(), 1);
	OAK_ASSERT_EQ(byMessage[0], r.rename);
	auto byAuthor = history::search_commits(git, r.commonDir, history::search_field_t::author, "sidney", tips, false, 100);
	OAK_ASSERT_EQ(byAuthor.size(), 1);
	OAK_ASSERT_EQ(byAuthor[0], r.side);
	// Fixed strings: "." matches only a literal dot.
	OAK_ASSERT(history::search_commits(git, r.commonDir, history::search_field_t::message, ".", tips, false, 100).empty());
	// First parent: the side commit is not on main's own line.
	OAK_ASSERT(history::search_commits(git, r.commonDir, history::search_field_t::author, "sidney", tips, true, 100).empty());

	OAK_ASSERT_EQ(history::commit_for_prefix(git, r.commonDir, r.merge.substr(0, 10)), r.merge);
	OAK_ASSERT_EQ(history::commit_for_prefix(git, r.commonDir, "abc"), "");        // too short
	OAK_ASSERT_EQ(history::commit_for_prefix(git, r.commonDir, "zzzzzzz"), "");    // not hex
	OAK_ASSERT_EQ(history::commit_for_prefix(git, r.commonDir, "0000000000"), ""); // no such commit
}

static int MissingObjects (NSString* repo)
{
	NSString* output;
	OAK_ASSERT(Git(repo, @[ @"rev-list", @"--objects", @"--all", @"--missing=print" ], &output) == nil);
	int missing = 0;
	for(NSString* line in [output componentsSeparatedByString:@"\n"])
		missing += [line hasPrefix:@"?"] ? 1 : 0;
	return missing;
}

// A blob-filtered clone: History must not fetch what is missing.
void test_partial_clone_stays_offline ()
{
	rich_t const& r = Rich();
	OAK_ASSERT(Git(r.repo, @[ @"config", @"uploadpack.allowFilter", @"true" ]) == nil);
	NSString* partial = [r.base stringByAppendingPathComponent:@"partial"];
	OAK_ASSERT(Git(r.base, @[ @"clone", @"-q", @"--no-checkout", @"--filter=blob:none", [@"file://" stringByAppendingString:r.repo], partial ]) == nil);
	int missing = MissingObjects(partial);
	OAK_ASSERT(missing > 0);

	auto detail = history::read_commit_detail(@HISTORY_TEST_GIT, [partial stringByAppendingPathComponent:@".git"], Commit(r.rename, { r.root }));
	OAK_ASSERT(detail.message_available);
	OAK_ASSERT(detail.files_available);   // trees are there
	OAK_ASSERT(!detail.counts_available); // blobs are not
	// Without blobs no rename detection: bin.dat changed, keep.txt deleted, moved.txt added.
	OAK_ASSERT_EQ(detail.files.size(), 3);
	OAK_ASSERT_EQ(detail.files[1].status, 'D');
	OAK_ASSERT_EQ(detail.files[2].status, 'A');
	std::string bytes; // a file's contents: not there, and not fetched
	OAK_ASSERT(!detail.files[2].new_object.empty());
	OAK_ASSERT(!history::read_blob(@HISTORY_TEST_GIT, [partial stringByAppendingPathComponent:@".git"], detail.files[2].new_object, &bytes));
	OAK_ASSERT_EQ(MissingObjects(partial), missing); // nothing was fetched
}
