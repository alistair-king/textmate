// The model over a real repository: paging, labels, superseded reloads, and
// git stopping with the model. A standalone program: the model reports to a
// delegate object, which gen_test's namespaced test files cannot declare.
//
//   history_model_tests                    run the tests
//   history_model_tests --benchmark <dir>  time a repository's first rows and full load

#import "../src/HistoryModel.h"
#import <mach/mach.h>
#include <cstdio>

static int failures = 0;
#define CHECK(expr) do { if(!(expr)) { fprintf(stderr, "%s:%d: Assertion failed: %s\n", __FILE__, __LINE__, #expr); ++failures; } } while(false)

@interface ModelObserver : NSObject <HistoryModelDelegate>
@property (nonatomic) NSUInteger loads, reloads, snapshots;
@property (nonatomic) BOOL finished;
@property (nonatomic) NSString* error;
@property (nonatomic) CFAbsoluteTime firstRows;
@end

@implementation ModelObserver
- (void)historyModelDidReadSnapshot:(HistoryModel*)model
{
	++_snapshots;
}

- (void)historyModel:(HistoryModel*)model didLoadRowsFrom:(NSUInteger)first
{
	if(first == 0 && model.count == 0)
		++_reloads;
	else if(!_firstRows)
		_firstRows = CFAbsoluteTimeGetCurrent();
	++_loads;
}

- (void)historyModel:(HistoryModel*)model didFinishWithError:(NSString*)error
{
	_finished = YES;
	_error = error;
}
@end

static BOOL RunUntil (NSTimeInterval timeout, BOOL (^done)())
{
	NSDate* deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
	while(!done() && deadline.timeIntervalSinceNow > 0)
		CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, false);
	return done();
}

static NSString* Git (NSArray* arguments, NSString* folder = nil)
{
	NSTask* task = [NSTask new];
	task.executableURL = [NSURL fileURLWithPath:@HISTORY_TEST_GIT];
	task.arguments = arguments;
	if(folder)
		task.currentDirectoryURL = [NSURL fileURLWithPath:folder];
	NSMutableDictionary* environment = [NSProcessInfo.processInfo.environment mutableCopy];
	[environment addEntriesFromDictionary:@{ @"GIT_AUTHOR_NAME": @"t", @"GIT_AUTHOR_EMAIL": @"t@t", @"GIT_COMMITTER_NAME": @"t", @"GIT_COMMITTER_EMAIL": @"t@t", @"GIT_CONFIG_GLOBAL": @"/dev/null" }];
	task.environment = environment;
	NSPipe* output = [NSPipe pipe];
	task.standardOutput = output;
	task.standardError = [NSFileHandle fileHandleWithNullDevice];
	[task launchAndReturnError:nil];
	NSData* data = [output.fileHandleForReading readDataToEndOfFile];
	[task waitUntilExit];
	return task.terminationStatus == 0 ? [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : nil;
}

// 2,500 commits on main by fast-import, a branch "side" off commit 100, a
// branch "topic" merging side into main, a tag, and a detached worktree on main~10.
static NSString* Fixture ()
{
	char real[PATH_MAX];
	NSString* folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"history-model-" stringByAppendingString:NSUUID.UUID.UUIDString]];
	[NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
	folder = @(realpath(folder.fileSystemRepresentation, real));
	NSString* repo = [folder stringByAppendingPathComponent:@"repo"];
	CHECK(Git(@[ @"init", @"-q", @"-b", @"main", repo ]) != nil);

	NSMutableString* stream = [NSMutableString string];
	for(int i = 1; i <= 2500; ++i)
		[stream appendFormat:@"commit refs/heads/main\nmark :%d\ncommitter T <t@t> %d +0000\ndata <<END\ncommit %d\nEND\n%@\n", i, 1700000000 + i, i, i > 1 ? [NSString stringWithFormat:@"from :%d\n", i - 1] : @""];
	[stream appendString:@"commit refs/heads/side\nmark :9999\ncommitter T <t@t> 1800000000 +0000\ndata <<END\nside work\nEND\nfrom :100\n\n"];
	[stream appendString:@"commit refs/heads/topic\nmark :10000\ncommitter T <t@t> 1800000001 +0000\ndata <<END\nmerge side\nEND\nfrom :2500\nmerge :9999\n\n"];
	NSTask* import = [NSTask new];
	import.executableURL = [NSURL fileURLWithPath:@HISTORY_TEST_GIT];
	import.arguments = @[ @"-C", repo, @"fast-import", @"--quiet" ];
	NSPipe* input = [NSPipe pipe];
	import.standardInput = input;
	[import launchAndReturnError:nil];
	[input.fileHandleForWriting writeData:[stream dataUsingEncoding:NSUTF8StringEncoding]];
	[input.fileHandleForWriting closeFile];
	[import waitUntilExit];
	CHECK(import.terminationStatus == 0);
	CHECK(Git(@[ @"tag", @"v1", @"main~5" ], repo) != nil);
	CHECK(Git(@[ @"worktree", @"add", @"-q", @"--detach", @"../detached", @"main~10" ], repo) != nil);
	return [repo stringByAppendingPathComponent:@".git"];
}

static std::vector<std::string> LabelTexts (HistoryModel* model, std::string const& commit)
{
	for(NSUInteger row = 0; row < model.count; ++row)
	{
		if([model commitAtRow:row].id != commit)
			continue;
		std::vector<std::string> texts;
		for(auto const& label : [model labelsAtRow:row])
			texts.push_back(label.text);
		return texts;
	}
	return { };
}

static void TestPagingAndLabels (NSString* commonDir)
{
	ModelObserver* observer = [ModelObserver new];
	HistoryModel* model = [[HistoryModel alloc] initWithGit:@HISTORY_TEST_GIT commonDir:commonDir queue:dispatch_get_main_queue()];
	model.delegate = observer;
	model.pageSize = 500;
	[model reload];
	CHECK(RunUntil(10, ^{ return (BOOL)(model.count > 0); }));
	CHECK(model.count >= 500 && model.count < 2501);
	CHECK(!model.finished);

	// Without scrolling, nothing more is read.
	NSUInteger firstPage = model.count;
	RunUntil(0.5, ^{ return NO; });
	CHECK(model.count == firstPage);

	// Showing rows near the end reads the next page, and so on to the end.
	while(!model.finished && RunUntil(10, ^{ [model showingRow:model.count - 1]; return (BOOL)(model.count > firstPage || model.finished); }))
		firstPage = model.count;
	CHECK(RunUntil(10, ^{ return observer.finished; }));
	CHECK(observer.error == nil);
	CHECK(model.count == 2502); // main, side's own commit and topic's merge

	CHECK(LabelTexts(model, Git(@[ @"--git-dir", commonDir, @"rev-parse", @"main" ]).UTF8String) == std::vector<std::string>({ "main" }));
	CHECK(LabelTexts(model, Git(@[ @"--git-dir", commonDir, @"rev-parse", @"main~5" ]).UTF8String) == std::vector<std::string>({ "v1" }));
	CHECK(LabelTexts(model, Git(@[ @"--git-dir", commonDir, @"rev-parse", @"main~10" ]).UTF8String) == std::vector<std::string>({ "detached" }));
	CHECK(model.graphWidth >= 2); // side's lane beside main's

	// Every row's graph is drawn from the layout of all rows so far.
	CHECK([model graphRowAtRow:0].column == 0 || [model graphRowAtRow:0].column == 1);
}

static void TestReloadSupersedes (NSString* commonDir)
{
	ModelObserver* observer = [ModelObserver new];
	HistoryModel* model = [[HistoryModel alloc] initWithGit:@HISTORY_TEST_GIT commonDir:commonDir queue:dispatch_get_main_queue()];
	model.delegate = observer;
	model.pageSize = 100000;
	[model reload];
	[model reload]; // before the first one has read anything
	CHECK(RunUntil(20, ^{ return observer.finished; }));
	CHECK(model.count == 2502); // one history, not two appended
	CHECK(model.generation == 2);
	CHECK(observer.reloads == 1); // the first reload's snapshot was dropped
}

// Loads everything with `filter`, returning the row count.
static NSUInteger LoadAll (NSString* commonDir, history::filter_t const& filter, HistoryModel** modelOut = nil)
{
	ModelObserver* observer = [ModelObserver new];
	HistoryModel* model = [[HistoryModel alloc] initWithGit:@HISTORY_TEST_GIT commonDir:commonDir queue:dispatch_get_main_queue()];
	model.delegate = observer;
	model.pageSize = 100000;
	model.filter = filter;
	[model reload];
	CHECK(RunUntil(20, ^{ return observer.finished; }));
	CHECK(observer.error == nil);
	if(modelOut)
		*modelOut = model;
	return model.count;
}

static void TestFilters (NSString* commonDir)
{
	std::string side = Git(@[ @"--git-dir", commonDir, @"rev-parse", @"side" ]).UTF8String;

	history::filter_t hideSide;
	hideSide.hidden = { "refs/heads/side" };
	HistoryModel* model;
	CHECK(LoadAll(commonDir, hideSide, &model) == 2502); // still reached through topic's merge
	CHECK(LabelTexts(model, side).empty());              // but not labelled

	history::filter_t firstParent = hideSide;
	firstParent.first_parent = true;
	CHECK(LoadAll(commonDir, firstParent, &model) == 2501); // side's commit is only a second parent
	CHECK(model.graphWidth == 2); // topic beside the base's line (main), joining it at main's tip

	history::filter_t worktrees; // main (the repository's own worktree), the detached one, and the base
	worktrees.worktrees_only = true;
	CHECK(LoadAll(commonDir, worktrees, &model) == 2500);
	CHECK(LabelTexts(model, Git(@[ @"--git-dir", commonDir, @"rev-parse", @"main~5" ]).UTF8String).empty()); // no tags

	// A tag on history no shown branch reaches labels nothing and adds nothing.
	NSString* repo = commonDir.stringByDeletingLastPathComponent;
	NSString* tree = Git(@[ @"hash-object", @"-w", @"-t", @"tree", @"/dev/null" ], repo);
	NSString* orphan = Git(@[ @"commit-tree", @"-m", @"only tagged", [tree stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ], repo);
	orphan = [orphan stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
	CHECK(Git(@[ @"tag", @"orphan", orphan ], repo) != nil);
	CHECK(LoadAll(commonDir, { }, &model) == 2502);
	CHECK([model rowForCommit:orphan.UTF8String] == -1);
	CHECK(Git(@[ @"tag", @"-d", @"orphan" ], repo) != nil);

	// The base (main) keeps the first column, though topic's merge is newer.
	CHECK([model commitAtRow:0].subject == "merge side");
	CHECK([model graphRowAtRow:0].column == 1);
	for(NSUInteger row = 0; row < model.count; ++row)
	{
		if([model commitAtRow:row].subject.compare(0, 7, "commit ") == 0 && [model graphRowAtRow:row].column != 0)
		{
			CHECK(!"a commit on main left the first column");
			break;
		}
	}

	history::filter_t nothing; // every section and the detached worktree hidden
	nothing.hidden_kinds = { history::ref_kind_t::branch, history::ref_kind_t::remote, history::ref_kind_t::tag };
	nothing.hidden = { [commonDir.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"detached"].UTF8String };
	CHECK(LoadAll(commonDir, nothing) == 0);

	// Changing the filter of a loaded model starts again from the same snapshot.
	LoadAll(commonDir, { }, &model);
	CHECK(model.count == 2502);
	ModelObserver* observer = [ModelObserver new]; // the delegate is weak: LoadAll's is gone
	model.delegate = observer;
	model.filter = firstParent;
	CHECK(RunUntil(20, ^{ return observer.finished; }));
	CHECK(model.count == 2501);
	CHECK(model.generation == 1); // no new snapshot
}

static std::set<std::string> Search (HistoryModel* model, NSString* text)
{
	__block std::set<std::string> res;
	__block BOOL done = NO;
	[model search:text completion:^(std::set<std::string> const& matches){
		res = matches;
		done = YES;
	}];
	CHECK(RunUntil(10, ^{ return done; }));
	return res;
}

static void TestSearch (NSString* commonDir)
{
	HistoryModel* model;
	LoadAll(commonDir, { }, &model);
	CHECK(Search(model, @"COMMIT 25").size() == 12); // 25, 250–259, 2500: ignoring case
	CHECK(Search(model, @"side work").size() == 1);
	std::string third = Git(@[ @"--git-dir", commonDir, @"rev-parse", @"main~3" ]).UTF8String;
	CHECK(Search(model, @(third.substr(0, 10).c_str())) == std::set<std::string>({ third }));
	CHECK(Search(model, @"no such text").empty());

	// The filter applies: in first-parent mode side's commit isn't walked.
	history::filter_t firstParent;
	firstParent.hidden = { "refs/heads/side" };
	firstParent.first_parent = true;
	LoadAll(commonDir, firstParent, &model);
	CHECK(Search(model, @"side work").empty());
	CHECK([model rowForCommit:third] >= 0);

	// A later search supersedes an earlier one.
	__block int completions = 0;
	[model search:@"commit 1" completion:^(std::set<std::string> const&){ ++completions; }];
	[model search:@"commit 2" completion:^(std::set<std::string> const&){ completions += 10; }];
	RunUntil(5, ^{ return (BOOL)(completions >= 10); });
	RunUntil(0.3, ^{ return NO; });
	CHECK(completions == 10);
}

static std::vector<bool> ParentsInView (HistoryModel* model, std::string const& id, history::commit_detail_t* detail = nullptr)
{
	__block std::vector<bool> res;
	__block BOOL done = NO;
	NSInteger row = [model rowForCommit:id];
	CHECK(row >= 0);
	if(row < 0)
		return res;
	[model readDetailOf:[model commitAtRow:row] completion:^(history::commit_detail_t const& d, std::vector<bool> const& inView){
		if(detail)
			*detail = d;
		res = inView;
		done = YES;
	}];
	CHECK(RunUntil(10, ^{ return done; }));
	return res;
}

static void TestDetailParents (NSString* commonDir)
{
	std::string topic = Git(@[ @"--git-dir", commonDir, @"rev-parse", @"topic" ]).UTF8String;
	HistoryModel* model;
	LoadAll(commonDir, { }, &model);
	history::commit_detail_t detail;
	CHECK(ParentsInView(model, topic, &detail) == std::vector<bool>({ true, true }));
	CHECK(detail.message == "merge side");
	CHECK(detail.files_available && detail.files.empty()); // fast-import commits have no files

	// The commit passed in is gone before git runs, as when the window passes a local copy.
	__block std::vector<bool> fromTemporary;
	@autoreleasepool {
		history::commit_t temporary = [model commitAtRow:[model rowForCommit:topic]];
		[model readDetailOf:temporary completion:^(history::commit_detail_t const&, std::vector<bool> const& inView){ fromTemporary = inView; }];
		temporary = { };
	}
	CHECK(RunUntil(10, ^{ return (BOOL)!fromTemporary.empty(); }));
	CHECK(fromTemporary == std::vector<bool>({ true, true }));

	history::filter_t firstParent;
	firstParent.first_parent = true;
	LoadAll(commonDir, firstParent, &model); // side is still a tip of its own
	CHECK(ParentsInView(model, topic) == std::vector<bool>({ true, true }));

	firstParent.hidden = { "refs/heads/side" };
	LoadAll(commonDir, firstParent, &model); // now nothing reaches it
	CHECK(ParentsInView(model, topic) == std::vector<bool>({ true, false }));

	history::filter_t hidden; // hiding side outside first-parent mode leaves it reachable
	hidden.hidden = { "refs/heads/side" };
	LoadAll(commonDir, hidden, &model);
	CHECK(ParentsInView(model, topic) == std::vector<bool>({ true, true }));
}

static void TestSavedFilters ()
{
	NSString* repository = [@"/nonexistent/" stringByAppendingString:NSUUID.UUID.UUIDString];
	history::filter_t unsaved; // remote branches hidden until shown
	unsaved.hidden_kinds = { history::ref_kind_t::remote };
	CHECK([HistoryModel savedFilterForRepository:repository] == unsaved);
	history::filter_t filter;
	filter.hidden = { "refs/heads/x", "/some/worktree" };
	filter.hidden_kinds = { history::ref_kind_t::tag };
	filter.worktrees_only = true;
	filter.first_parent = true;
	filter.base = "refs/heads/develop";
	[HistoryModel saveFilter:filter forRepository:repository];
	CHECK([HistoryModel savedFilterForRepository:repository] == filter);
	CHECK([HistoryModel savedFilterForRepository:@"/another"] == unsaved);

	history::filter_t everything; // showing them all is remembered too
	[HistoryModel saveFilter:everything forRepository:repository];
	CHECK([HistoryModel savedFilterForRepository:repository] == everything);

	NSMutableDictionary* filters = [[NSUserDefaults.standardUserDefaults dictionaryForKey:@"HistoryFilters"] mutableCopy];
	[filters removeObjectForKey:repository];
	[NSUserDefaults.standardUserDefaults setObject:filters forKey:@"HistoryFilters"];
}

// Changes made with git elsewhere show up; changes that move no ref restart nothing.
// Changes the fixture, so it runs last.
static void TestWatching (NSString* commonDir)
{
	NSString* repo = commonDir.stringByDeletingLastPathComponent;
	ModelObserver* observer = [ModelObserver new];
	HistoryModel* model = [[HistoryModel alloc] initWithGit:@HISTORY_TEST_GIT commonDir:commonDir queue:dispatch_get_main_queue()];
	model.delegate = observer;
	model.pageSize = 100000;
	[model reload];
	[model startWatching];
	CHECK(RunUntil(20, ^{ return observer.finished; }));
	NSUInteger count = model.count;
	RunUntil(0.5, ^{ return NO; }); // FSEvents may report the fixture's own creation

	// A ref that doesn't move (HEAD rewritten as it was): read, but no restart.
	NSUInteger generation = model.generation, snapshots = observer.snapshots, reloads = observer.reloads;
	NSString* head = [commonDir stringByAppendingPathComponent:@"HEAD"];
	[[NSString stringWithContentsOfFile:head encoding:NSUTF8StringEncoding error:nil] writeToFile:head atomically:NO encoding:NSUTF8StringEncoding error:nil];
	CHECK(RunUntil(5, ^{ return (BOOL)(model.generation > generation); }));
	RunUntil(0.5, ^{ return NO; });
	CHECK(observer.snapshots == snapshots && observer.reloads == reloads);

	// A file that can't move a ref: not even read.
	generation = model.generation;
	[@"x" writeToFile:[commonDir stringByAppendingPathComponent:@"description"] atomically:NO encoding:NSUTF8StringEncoding error:nil];
	RunUntil(1, ^{ return NO; });
	CHECK(model.generation == generation);

	// A new branch.
	CHECK(Git(@[ @"branch", @"watched", @"main~3" ], repo) != nil);
	std::string watched = Git(@[ @"rev-parse", @"main~3" ], repo).UTF8String;
	CHECK(RunUntil(5, ^{ return (BOOL)(observer.snapshots > snapshots && model.count == count); }));
	CHECK(RunUntil(5, ^{ return (BOOL)(LabelTexts(model, watched) == std::vector<std::string>({ "watched" })); }));

	// A new commit on the checked-out branch.
	snapshots = observer.snapshots;
	CHECK(Git(@[ @"commit", @"-q", @"--allow-empty", @"-m", @"made elsewhere" ], repo) != nil);
	CHECK(RunUntil(5, ^{ return (BOOL)(observer.snapshots > snapshots && model.count == count + 1); }));
	NSInteger row = [model rowForCommit:Git(@[ @"rev-parse", @"HEAD" ], repo).UTF8String]; // not row 0: topic and side are dated 2027
	CHECK(row >= 0 && [model commitAtRow:row].subject == "made elsewhere");

	// A new worktree.
	snapshots = observer.snapshots;
	CHECK(Git(@[ @"worktree", @"add", @"-q", @"--detach", @"../added", @"main~20" ], repo) != nil);
	std::string added = Git(@[ @"rev-parse", @"main~20" ], repo).UTF8String;
	CHECK(RunUntil(5, ^{ return (BOOL)(LabelTexts(model, added) == std::vector<std::string>({ "added" })); }));
}

static BOOL GitRunningFor (NSString* commonDir)
{
	NSTask* task = [NSTask launchedTaskWithExecutableURL:[NSURL fileURLWithPath:@"/usr/bin/pgrep"] arguments:@[ @"-f", @"--", [@"--git-dir=" stringByAppendingString:commonDir] ] error:nil terminationHandler:nil];
	[task waitUntilExit];
	return task.terminationStatus == 0;
}

static void TestGitStopsWithTheModel (NSString* commonDir)
{
	@autoreleasepool {
		ModelObserver* observer = [ModelObserver new];
		HistoryModel* model = [[HistoryModel alloc] initWithGit:@HISTORY_TEST_GIT commonDir:commonDir queue:dispatch_get_main_queue()];
		model.delegate = observer;
		model.pageSize = 10; // git stays, blocked on the pipe
		[model reload];
		CHECK(RunUntil(10, ^{ return (BOOL)(model.count > 0); }));
		CHECK(GitRunningFor(commonDir));
	} // the window closed: the model goes
	CHECK(RunUntil(5, ^{ return (BOOL)!GitRunningFor(commonDir); }));
}

static size_t ResidentBytes ()
{
	mach_task_basic_info_data_t info;
	mach_msg_type_number_t count = MACH_TASK_BASIC_INFO_COUNT;
	return task_info(mach_task_self(), MACH_TASK_BASIC_INFO, (task_info_t)&info, &count) == KERN_SUCCESS ? info.resident_size : 0;
}

static int Benchmark (NSString* commonDir, history::filter_t const& filter, char const* label)
{
	size_t before = ResidentBytes();
	ModelObserver* observer = [ModelObserver new];
	HistoryModel* model = [[HistoryModel alloc] initWithGit:@HISTORY_TEST_GIT commonDir:commonDir queue:dispatch_get_main_queue()];
	model.delegate = observer;
	model.filter = filter;
	CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
	[model reload];
	RunUntil(600, ^{ return (BOOL)(model.count >= 1000 || observer.finished); });
	CFAbsoluteTime first = CFAbsoluteTimeGetCurrent();
	model.pageSize = 100000;
	while(!observer.finished && RunUntil(600, ^{ [model showingRow:model.count]; return (BOOL)(observer.finished || model.count >= 100000); }))
	{
		if(model.count >= 100000)
			break;
	}
	CFAbsoluteTime end = CFAbsoluteTimeGetCurrent();
	printf("%s, %s\n  first %lu rows: %.0f ms\n  %lu rows%s: %.0f ms, %d columns wide, +%.0f MB resident\n", commonDir.UTF8String, label,
		(unsigned long)MIN(model.count, (NSUInteger)1000), (first - start) * 1000, (unsigned long)model.count, observer.finished ? " (all)" : "", (end - start) * 1000, model.graphWidth, (ResidentBytes() - before) / 1e6);
	return observer.error ? 1 : 0;
}

int main (int argc, char const* argv[])
{
	@autoreleasepool {
		if(argc == 3 && strcmp(argv[1], "--benchmark") == 0)
		{
			history::filter_t defaults; // as for a repository opened the first time
			defaults.hidden_kinds = { history::ref_kind_t::remote };
			return Benchmark(@(argv[2]), { }, "everything shown") | Benchmark(@(argv[2]), defaults, "remote branches hidden");
		}

		NSString* commonDir = Fixture();
		TestPagingAndLabels(commonDir);
		TestReloadSupersedes(commonDir);
		TestGitStopsWithTheModel(commonDir);
		TestFilters(commonDir);
		TestSearch(commonDir);
		TestSavedFilters();
		TestDetailParents(commonDir);
		TestWatching(commonDir);
		[NSFileManager.defaultManager removeItemAtPath:commonDir.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent error:nil];
	}
	if(!failures)
		puts("History model tests passed.");
	return failures ? 1 : 0;
}
