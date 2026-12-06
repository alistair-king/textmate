#import "../src/HistoryLogStream.h"
#import "../src/git_repository.h"
#include <sys/wait.h>

// A repository of `kCommits` commits on main, with a side branch merged every
// 50 commits, made with git fast-import (one process). Real path.
static size_t const kCommits = 3000;

static NSString* Repository ()
{
	static NSString* repository = []{
		NSString* folder = [[NSTemporaryDirectory() stringByAppendingPathComponent:[@"history-stream-" stringByAppendingString:NSUUID.UUID.UUIDString]] stringByResolvingSymlinksInPath];
		[NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
		folder = folder.stringByResolvingSymlinksInPath;

		NSMutableString* stream = [NSMutableString string];
		NSUInteger mark = 0, previous = 0;
		for(size_t i = 0; i < kCommits; ++i)
		{
			NSUInteger commit = ++mark;
			[stream appendFormat:@"commit refs/heads/main\nmark :%lu\ncommitter T <t@t> %zu +0000\ndata <<END\ncommit %zu\nEND\n", commit, 1700000000 + i, i];
			if(previous)
				[stream appendFormat:@"from :%lu\n", previous];
			if(i % 50 == 49) // merge a one-commit side branch made from the previous commit
			{
				NSUInteger side = ++mark;
				NSString* sideCommit = [NSString stringWithFormat:@"commit refs/heads/side\nmark :%lu\ncommitter T <t@t> %zu +0000\ndata <<END\nside %zu\nEND\nfrom :%lu\n", side, 1700000000 + i, i, previous];
				[stream insertString:sideCommit atIndex:[stream rangeOfString:[NSString stringWithFormat:@"commit refs/heads/main\nmark :%lu\n", commit]].location];
				[stream appendFormat:@"merge :%lu\n", side];
			}
			[stream appendString:@"\n"];
			previous = commit;
		}

		NSTask* init = [NSTask launchedTaskWithExecutableURL:[NSURL fileURLWithPath:@HISTORY_TEST_GIT] arguments:@[ @"init", @"-q", @"-b", @"main", folder ] error:nil terminationHandler:nil];
		[init waitUntilExit];
		NSTask* import = [NSTask new];
		import.executableURL = [NSURL fileURLWithPath:@HISTORY_TEST_GIT];
		import.arguments = @[ @"-C", folder, @"fast-import", @"--quiet" ];
		NSPipe* input = [NSPipe pipe];
		import.standardInput = input;
		[import launchAndReturnError:nil];
		[input.fileHandleForWriting writeData:[stream dataUsingEncoding:NSUTF8StringEncoding]];
		[input.fileHandleForWriting closeFile];
		[import waitUntilExit];
		OAK_ASSERT_EQ(import.terminationStatus, 0);
		return [folder stringByAppendingPathComponent:@".git"];
	}();
	return repository;
}

static std::vector<std::string> RevList (std::vector<std::string> const& arguments)
{
	NSMutableArray* args = [NSMutableArray arrayWithObjects:[@"--git-dir=" stringByAppendingString:Repository()], @"rev-list", @"--topo-order", nil];
	for(auto const& argument : arguments)
		[args addObject:@(argument.c_str())];
	NSTask* task = [NSTask new];
	task.executableURL = [NSURL fileURLWithPath:@HISTORY_TEST_GIT];
	task.arguments = args;
	NSPipe* output = [NSPipe pipe];
	task.standardOutput = output;
	[task launchAndReturnError:nil];
	NSData* data = [output.fileHandleForReading readDataToEndOfFile];
	[task waitUntilExit];
	std::vector<std::string> ids;
	for(NSString* line in [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] componentsSeparatedByString:@"\n"])
	{
		if(line.length)
			ids.push_back(line.UTF8String);
	}
	return ids;
}

// A stream's results, filled on its delivery queue; read after `delivered`.
struct results_t
{
	std::vector<history::commit_t> commits;
	bool finished = false;
	NSString* error = nil;
	size_t deliveries = 0;
	dispatch_semaphore_t delivered = dispatch_semaphore_create(0);
};

struct collector_t
{
	dispatch_queue_t queue = dispatch_queue_create("history.test.delivery", DISPATCH_QUEUE_SERIAL);
	std::shared_ptr<results_t> results = std::make_shared<results_t>();

	HistoryLogStream* stream (std::vector<std::string> const& arguments, NSString* git = @HISTORY_TEST_GIT)
	{
		auto results = this->results;
		return [[HistoryLogStream alloc] initWithGit:git arguments:arguments queue:queue handler:^(std::vector<history::commit_t> const& batch, BOOL done, NSString* message){
			results->commits.insert(results->commits.end(), batch.begin(), batch.end());
			results->finished = done;
			results->error = message;
			++results->deliveries;
			dispatch_semaphore_signal(results->delivered);
		}];
	}

	bool wait (double seconds = 30)
	{
		return dispatch_semaphore_wait(results->delivered, dispatch_time(DISPATCH_TIME_NOW, seconds * NSEC_PER_SEC)) == 0;
	}

	void wait_until_finished ()
	{
		while(!results->finished && wait())
			;
	}

	void on_queue (void(^block)()) { dispatch_sync(queue, block); }
};

static bool Running (pid_t pid)
{
	return waitpid(pid, nullptr, WNOHANG) == 0; // our child, not yet exited (reaped only by the stream)
}

void test_reads_in_pages_and_waits_between_them ()
{
	collector_t collector;
	HistoryLogStream* stream = collector.stream(history::log_arguments(Repository(), { "refs/heads/main" }, false));
	collector.on_queue(^{ [stream requestCommits:100]; });
	OAK_ASSERT(collector.wait());
	OAK_ASSERT(!collector.results->finished);
	size_t firstPage = collector.results->commits.size();
	OAK_ASSERT(firstPage >= 100);
	OAK_ASSERT(firstPage < kCommits);

	// Paused: nothing more arrives, and git is still there, blocked on the pipe.
	OAK_ASSERT(!collector.wait(0.5));
	OAK_ASSERT_EQ(collector.results->commits.size(), firstPage);
	OAK_ASSERT(Running(stream.pid));

	collector.on_queue(^{ [stream requestCommits:1000000]; });
	collector.wait_until_finished();
	OAK_ASSERT(collector.results->finished);
	OAK_ASSERT(collector.results->error == nil);

	// Every commit, in git's topological order.
	std::vector<std::string> expected = RevList({ "refs/heads/main" });
	OAK_ASSERT_EQ(expected.size(), kCommits + kCommits / 50);
	OAK_ASSERT_EQ(collector.results->commits.size(), expected.size());
	for(size_t i = 0; i < expected.size(); ++i)
		OAK_ASSERT_EQ(collector.results->commits[i].id, expected[i]);
	OAK_ASSERT_EQ(collector.results->commits[0].parents.size(), 2); // the tip, commit 2999, is a merge
}

void test_first_parent ()
{
	collector_t collector;
	HistoryLogStream* stream = collector.stream(history::log_arguments(Repository(), { "refs/heads/main" }, true));
	collector.on_queue(^{ [stream requestCommits:1000000]; });
	collector.wait_until_finished();
	OAK_ASSERT_EQ(collector.results->commits.size(), kCommits);
	// %P still lists every parent: the layout must not use them all (see the plan).
	size_t merges = 0;
	for(auto const& commit : collector.results->commits)
		merges += commit.parents.size() == 2 ? 1 : 0;
	OAK_ASSERT_EQ(merges, kCommits / 50);
}

void test_cancel_stops_git_and_delivers_nothing_more ()
{
	collector_t collector;
	HistoryLogStream* stream = collector.stream(history::log_arguments(Repository(), { "refs/heads/main" }, false));
	collector.on_queue(^{ [stream requestCommits:100]; });
	OAK_ASSERT(collector.wait());
	pid_t pid = stream.pid;
	size_t deliveries = collector.results->deliveries;

	collector.on_queue(^{
		[stream cancel];
		[stream requestCommits:1000000]; // ignored once cancelled
	});
	bool gone = false;
	for(int i = 0; i < 300 && !gone; ++i)
	{
		gone = kill(pid, 0) == -1 && errno == ESRCH; // exited and reaped
		usleep(10000);
	}
	OAK_ASSERT(gone);
	OAK_ASSERT(!collector.wait(0.5));
	OAK_ASSERT_EQ(collector.results->deliveries, deliveries);
}

void test_git_failure_is_reported ()
{
	collector_t collector;
	HistoryLogStream* stream = collector.stream(history::log_arguments(Repository(), { "refs/heads/nonexistent" }, false));
	collector.on_queue(^{ [stream requestCommits:100]; });
	OAK_ASSERT(collector.wait());
	OAK_ASSERT(collector.results->finished);
	OAK_ASSERT(collector.results->commits.empty());
	OAK_ASSERT(collector.results->error != nil);
	OAK_ASSERT([collector.results->error containsString:@"nonexistent"]);
}

void test_a_stalled_git_is_stopped ()
{
	// Stands in for a git that prints nothing: a shell that sleeps, with a child.
	collector_t collector;
	HistoryLogStream* stream = collector.stream({ "-c", "sleep 30 & wait" }, @"/bin/sh");
	stream.stallTimeout = 0.5;
	pid_t pid = stream.pid;
	CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
	collector.on_queue(^{ [stream requestCommits:100]; });
	OAK_ASSERT(collector.wait(10));
	OAK_ASSERT(collector.results->finished);
	OAK_ASSERT([collector.results->error containsString:@"no output"]);
	OAK_ASSERT(CFAbsoluteTimeGetCurrent() - start < 5);
	bool gone = false;
	for(int i = 0; i < 300 && !gone; ++i)
	{
		gone = kill(pid, 0) == -1 && errno == ESRCH;
		usleep(10000);
	}
	OAK_ASSERT(gone);
	// The sleep it started went with it: nothing is left in its process group.
	OAK_ASSERT(kill(-pid, 0) == -1 && errno == ESRCH);
}
