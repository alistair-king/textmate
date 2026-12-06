#import "../src/git_repository.h"

// Runs git in `folder`; nil on success, else its output.
static NSString* Git (NSString* folder, NSArray<NSString*>* arguments)
{
	NSTask* task = [NSTask new];
	task.executableURL = [NSURL fileURLWithPath:@HISTORY_TEST_GIT];
	task.currentDirectoryURL = [NSURL fileURLWithPath:folder];
	task.arguments = arguments;
	NSMutableDictionary* environment = [NSProcessInfo.processInfo.environment mutableCopy];
	[environment addEntriesFromDictionary:@{ @"GIT_AUTHOR_NAME": @"t", @"GIT_AUTHOR_EMAIL": @"t@t", @"GIT_COMMITTER_NAME": @"t", @"GIT_COMMITTER_EMAIL": @"t@t", @"GIT_CONFIG_GLOBAL": @"/dev/null" }];
	task.environment = environment;
	NSPipe* output = [NSPipe pipe];
	task.standardOutput = task.standardError = output;
	[task launchAndReturnError:nil];
	NSData* data = [output.fileHandleForReading readDataToEndOfFile];
	[task waitUntilExit];
	return task.terminationStatus == 0 ? nil : [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

// A repository `project` with a commit and a linked worktree, and a bare clone,
// in a fresh folder (real path: /tmp is /private/tmp).
static NSString* Fixture ()
{
	NSString* base = [[NSTemporaryDirectory() stringByAppendingPathComponent:[@"history-repo-" stringByAppendingString:NSUUID.UUID.UUIDString]] stringByResolvingSymlinksInPath];
	NSString* project = [base stringByAppendingPathComponent:@"project"];
	[NSFileManager.defaultManager createDirectoryAtPath:[project stringByAppendingPathComponent:@"sub"] withIntermediateDirectories:YES attributes:nil error:nil];
	base = base.stringByResolvingSymlinksInPath;
	project = [base stringByAppendingPathComponent:@"project"];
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
	NSString* folder = [[NSTemporaryDirectory() stringByAppendingPathComponent:[@"history-none-" stringByAppendingString:NSUUID.UUID.UUIDString]] stringByResolvingSymlinksInPath];
	[NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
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
