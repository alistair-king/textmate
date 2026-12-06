#import "HistoryLogStream.h"
#import "git_repository.h"
#import <io/exec.h>
#import <ns/ns.h>
#include <atomic>
#include <signal.h>
#include <sys/wait.h>

@implementation HistoryLogStream
{
	dispatch_queue_t _deliveryQueue;
	dispatch_queue_t _queue; // everything below is touched only here
	void (^_handler)(std::vector<history::commit_t> const&, BOOL, NSString*);
	std::atomic<bool> _cancelled;

	dispatch_source_t _stdout, _stderr, _watchdog;
	BOOL _stdoutSuspended, _stdoutDone, _stderrDone, _reaped, _finished;
	NSUInteger _wanted;
	history::log_decoder_t _decoder;
	std::vector<history::commit_t> _pending;
	std::string _errors;
	CFAbsoluteTime _lastOutput;
}

- (instancetype)initWithGit:(NSString*)git arguments:(std::vector<std::string> const&)arguments queue:(dispatch_queue_t)queue handler:(void(^)(std::vector<history::commit_t> const&, BOOL, NSString*))handler
{
	if(self = [super init])
	{
		_deliveryQueue = queue;
		_queue         = dispatch_queue_create("com.macromates.History.log", DISPATCH_QUEUE_SERIAL);
		_handler       = [handler copy];
		_stallTimeout  = 30;
		_pid           = -1;
		_cancelled     = false;

		std::vector<std::string> command = arguments;
		command.insert(command.begin(), to_s(git));
		io::process_t process = io::spawn(command, history::git_environment()); // its own process group
		if(!process)
		{
			_finished = _reaped = YES;
			[self deliver:{ } finished:YES error:@"Could not start git."];
			return self;
		}
		close(process.in);
		_pid = process.pid;

		__weak HistoryLogStream* weakSelf = self;
		_stdout = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, process.out, 0, _queue);
		dispatch_source_set_event_handler(_stdout, ^{ [weakSelf readOutput]; });
		dispatch_source_set_cancel_handler(_stdout, ^{ close(process.out); });
		_stdoutSuspended = YES; // resumed by the first request

		_stderr = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, process.err, 0, _queue);
		dispatch_source_set_event_handler(_stderr, ^{ [weakSelf readErrors]; });
		dispatch_source_set_cancel_handler(_stderr, ^{ close(process.err); });
		dispatch_resume(_stderr); // always drained, so git never blocks on it
	}
	return self;
}

- (void)dealloc
{
	[self stopProcess];
}

- (void)requestCommits:(NSUInteger)count
{
	dispatch_async(_queue, ^{
		if(_finished || _cancelled)
			return;
		_wanted += count;
		_lastOutput = CFAbsoluteTimeGetCurrent();
		[self startWatchdog];
		if(_stdoutSuspended)
		{
			_stdoutSuspended = NO;
			dispatch_resume(_stdout);
		}
	});
}

- (void)cancel
{
	_cancelled = true;
	dispatch_async(_queue, ^{ [self stopProcess]; });
}

// MARK: - Reading (on _queue)

- (void)readOutput
{
	char buffer[65536];
	ssize_t length = read((int)dispatch_source_get_handle(_stdout), buffer, sizeof(buffer));
	if(length < 0 && errno == EINTR)
		return;
	if(length <= 0)
	{
		_stdoutDone = YES;
		dispatch_source_cancel(_stdout);
		[self finishIfDone];
		return;
	}

	_lastOutput = CFAbsoluteTimeGetCurrent();
	size_t before = _pending.size();
	_decoder.feed(buffer, length, &_pending);
	size_t decoded = _pending.size() - before;
	_wanted = decoded < _wanted ? _wanted - decoded : 0;
	if(_wanted == 0)
	{
		_stdoutSuspended = YES;
		dispatch_suspend(_stdout); // git now blocks once the pipe is full
		[self stopWatchdog];
		[self deliver:std::move(_pending) finished:NO error:nil];
		_pending.clear();
	}
}

- (void)readErrors
{
	char buffer[4096];
	ssize_t length = read((int)dispatch_source_get_handle(_stderr), buffer, sizeof(buffer));
	if(length < 0 && errno == EINTR)
		return;
	if(length <= 0)
	{
		_stderrDone = YES;
		dispatch_source_cancel(_stderr);
		[self finishIfDone];
		return;
	}
	if(_errors.size() < 65536)
		_errors.append(buffer, length);
}

// Both pipes closed: git has exited (or closed them); reap it and report.
- (void)finishIfDone
{
	if(!_stdoutDone || !_stderrDone || _finished)
		return;
	_finished = YES;
	[self stopWatchdog];
	int status = 0;
	BOOL exited = waitpid(_pid, &status, 0) == _pid;
	_reaped = YES;

	NSString* error = nil;
	if(!exited || !WIFEXITED(status) || WEXITSTATUS(status) != 0)
	{
		NSString* message = [to_ns(_errors) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
		error = message.length ? message : @"git log failed.";
	}
	else if(_decoder.has_partial_record())
	{
		error = @"git log ended in the middle of a commit.";
	}
	[self deliver:std::move(_pending) finished:YES error:error];
	_pending.clear();
}

- (void)deliver:(std::vector<history::commit_t>)commits finished:(BOOL)finished error:(NSString*)error
{
	auto handler = _handler;
	auto shared  = std::make_shared<std::vector<history::commit_t>>(std::move(commits));
	__weak HistoryLogStream* weakSelf = self;
	dispatch_async(_deliveryQueue, ^{
		HistoryLogStream* strongSelf = weakSelf;
		if(strongSelf && !strongSelf->_cancelled)
			handler(*shared, finished, error);
	});
}

// MARK: - Stall watchdog (on _queue)

- (void)startWatchdog
{
	if(_watchdog)
		return;
	_watchdog = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
	NSTimeInterval interval = MIN(1.0, _stallTimeout / 2);
	dispatch_source_set_timer(_watchdog, dispatch_time(DISPATCH_TIME_NOW, interval * NSEC_PER_SEC), interval * NSEC_PER_SEC, 0.1 * NSEC_PER_SEC);
	__weak HistoryLogStream* weakSelf = self;
	dispatch_source_set_event_handler(_watchdog, ^{ [weakSelf checkForStall]; });
	dispatch_resume(_watchdog);
}

- (void)stopWatchdog
{
	if(_watchdog)
		dispatch_source_cancel(_watchdog);
	_watchdog = nil;
}

- (void)checkForStall
{
	if(_finished || CFAbsoluteTimeGetCurrent() - _lastOutput < _stallTimeout)
		return;
	[self deliver:std::move(_pending) finished:YES error:[NSString stringWithFormat:@"git produced no output for %.0f seconds.", _stallTimeout]];
	_pending.clear();
	[self stopProcess];
}

// MARK: - Stopping (on _queue, or from dealloc)

// Signals the process group before reaping its leader: an unreaped leader keeps
// the group's ID from being reused, so the signal cannot reach another process.
- (void)stopProcess
{
	_finished = YES;
	[self stopWatchdog];
	for(dispatch_source_t source : { _stdout, _stderr })
	{
		if(source && !dispatch_source_testcancel(source))
			dispatch_source_cancel(source);
	}
	if(_stdoutSuspended)
	{
		_stdoutSuspended = NO;
		dispatch_resume(_stdout); // a suspended source must be resumed to finish cancelling
	}
	if(_reaped || _pid <= 0)
		return;
	_reaped = YES;

	kill(-_pid, SIGTERM);
	for(int i = 0; i < 100; ++i)
	{
		if(waitpid(_pid, nullptr, WNOHANG) == _pid)
			return;
		usleep(10000);
	}
	kill(-_pid, SIGKILL);
	waitpid(_pid, nullptr, 0);
}
@end
