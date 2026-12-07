#import <Foundation/Foundation.h>
#import "git_parse.h"

// One streaming `git log` (see history::log_arguments), read only as far as
// commits are requested: between requests git blocks on the full pipe.
//
// Results go to `handler` on the delivery queue: decoded commits in order, and
// once, `finished` (with `error` when git failed or stalled). Call
// -requestCommits: and -cancel on the delivery queue; after -cancel the handler
// is never called again, and the process (with anything it started) is stopped
// and reaped.
@interface HistoryLogStream : NSObject
- (instancetype)initWithGit:(NSString*)git arguments:(std::vector<std::string> const&)arguments queue:(dispatch_queue_t)queue handler:(void(^)(std::vector<history::commit_t> const& commits, BOOL finished, NSString* error))handler;
// Reads until `count` more commits are decoded (or git ends), then pauses.
- (void)requestCommits:(NSUInteger)count;
- (void)cancel;
// While commits are wanted, this long without output from git fails the stream.
@property (nonatomic) NSTimeInterval stallTimeout; // default 30 s
@property (nonatomic, readonly) pid_t pid;          // -1 when git could not start
@end
