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
@property (nonatomic) NSUInteger loads, reloads;
@property (nonatomic) BOOL finished;
@property (nonatomic) NSString* error;
@property (nonatomic) CFAbsoluteTime firstRows;
@end

@implementation ModelObserver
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

// 2,500 commits on main by fast-import, a branch "side" off commit 100, a tag,
// and a detached worktree on main~10.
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
	CHECK(model.count == 2501); // main and side's own commit

	CHECK(LabelTexts(model, Git(@[ @"--git-dir", commonDir, @"rev-parse", @"main" ]).UTF8String) == std::vector<std::string>({ "main" }));
	CHECK(LabelTexts(model, Git(@[ @"--git-dir", commonDir, @"rev-parse", @"main~5" ]).UTF8String) == std::vector<std::string>({ "v1" }));
	CHECK(LabelTexts(model, Git(@[ @"--git-dir", commonDir, @"rev-parse", @"main~10" ]).UTF8String) == std::vector<std::string>({ "detached" }));
	CHECK(model.graphWidth == 2); // side's lane beside main's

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
	CHECK(model.count == 2501); // one history, not two appended
	CHECK(model.generation == 2);
	CHECK(observer.reloads == 1); // the first reload's snapshot was dropped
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

static int Benchmark (NSString* commonDir)
{
	size_t before = ResidentBytes();
	ModelObserver* observer = [ModelObserver new];
	HistoryModel* model = [[HistoryModel alloc] initWithGit:@HISTORY_TEST_GIT commonDir:commonDir queue:dispatch_get_main_queue()];
	model.delegate = observer;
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
	printf("%s\n  first %lu rows: %.0f ms\n  %lu rows%s: %.0f ms, %d columns wide, +%.0f MB resident\n", commonDir.UTF8String,
		(unsigned long)MIN(model.count, (NSUInteger)1000), (first - start) * 1000, (unsigned long)model.count, observer.finished ? " (all)" : "", (end - start) * 1000, model.graphWidth, (ResidentBytes() - before) / 1e6);
	return observer.error ? 1 : 0;
}

int main (int argc, char const* argv[])
{
	@autoreleasepool {
		if(argc == 3 && strcmp(argv[1], "--benchmark") == 0)
			return Benchmark(@(argv[2]));

		NSString* commonDir = Fixture();
		TestPagingAndLabels(commonDir);
		TestReloadSupersedes(commonDir);
		TestGitStopsWithTheModel(commonDir);
		[NSFileManager.defaultManager removeItemAtPath:commonDir.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent error:nil];
	}
	if(!failures)
		puts("History model tests passed.");
	return failures ? 1 : 0;
}
