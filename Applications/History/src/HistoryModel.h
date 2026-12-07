#import <Foundation/Foundation.h>
#import "git_repository.h"
#import "history_graph.h"
#import "history_filter.h"
#include <set>

namespace history {

	// A label on a commit's row.
	struct label_t
	{
		enum kind_t { detached, branch, remote, tag } kind; // detached: a detached worktree's own label
		std::string text;       // branch, remote branch or tag name; a detached worktree's folder name
		std::string worktree;   // the folder name of the worktree a branch is checked out in, if any
		int ahead = 0, behind = 0; // a branch against its upstream
		bool upstream_gone = false;
	};

} /* history */

@class HistoryModel;

@protocol HistoryModelDelegate <NSObject>
// The refs and worktrees were read (before the rows that follow).
- (void)historyModelDidReadSnapshot:(HistoryModel*)model;
// Rows were appended (from `first`), or everything was reloaded (first == 0).
- (void)historyModel:(HistoryModel*)model didLoadRowsFrom:(NSUInteger)first;
// Loading finished, or failed with `error`.
- (void)historyModel:(HistoryModel*)model didFinishWithError:(NSString*)error;
@end

// The commits of one repository, read by a HistoryLogStream only as far as
// they are shown, with their graph rows and labels. Use from the queue it was
// created with (the main queue in the app).
@interface HistoryModel : NSObject
- (instancetype)initWithGit:(NSString*)git commonDir:(NSString*)commonDir queue:(dispatch_queue_t)queue;
@property (nonatomic, weak) id <HistoryModelDelegate> delegate;
@property (nonatomic) NSUInteger pageSize; // commits read ahead of what is shown; default 1,000

// Reads the snapshot (refs, worktrees) and starts the history again.
- (void)reload;
// Watches the Git folder (HEAD, refs, packed-refs, config, worktrees' HEADs):
// after a change, reads the snapshot again and, if it differs, starts the
// history again. Stops with the model.
- (void)startWatching;
// The table shows up to `row`: read more if that is near the end of what is loaded.
- (void)showingRow:(NSUInteger)row;
// Reads the next page, if there is one and none is on its way.
- (void)loadMore;

// What is shown. Setting a different filter starts the history again from the same snapshot.
@property (nonatomic) history::filter_t filter;
// Filters are remembered per repository (common Git folder). A repository
// without one starts with remote branches hidden.
+ (history::filter_t)savedFilterForRepository:(NSString*)commonDir;
+ (void)saveFilter:(history::filter_t const&)filter forRepository:(NSString*)commonDir;

// Commits shown by the filter whose message or author contains `text`
// (ignoring case), or whose hash starts with it. A later search supersedes
// an earlier one's completion.
- (void)search:(NSString*)text completion:(void(^)(std::set<std::string> const& matches))completion;
- (NSInteger)rowForCommit:(std::string const&)commit; // -1 when not loaded

// Reads a commit's message and changed files, and which of its parents this
// view can reach (those it can't are never loaded). A later call supersedes
// an earlier one's completion.
- (void)readDetailOf:(history::commit_t const&)commit completion:(void(^)(history::commit_detail_t const& detail, std::vector<bool> const& parentsInView))completion;

// Writes both versions of a changed file (from read_commit_detail) to a folder
// of the model's own, removed with it, under the file's own name so that
// highlighting finds its type. A side the commit adds or deletes is a path
// left absent. `problem` instead when they can't be shown: a submodule, or
// contents this partial clone lacks. A later call supersedes an earlier
// one's completion.
- (void)readFile:(history::file_change_t const&)file completion:(void(^)(NSString* oldPath, NSString* newPath, NSString* problem))completion;

@property (nonatomic, readonly) NSUInteger count;     // rows loaded
@property (nonatomic, readonly) BOOL finished;        // everything is loaded
@property (nonatomic, readonly) NSString* error;
@property (nonatomic, readonly) int graphWidth;       // the widest row loaded, in columns
@property (nonatomic, readonly) NSUInteger generation; // counts reloads (tests)
- (history::commit_t const&)commitAtRow:(NSUInteger)row;
- (history::graph_row_t const&)graphRowAtRow:(NSUInteger)row;
- (std::vector<history::label_t> const&)labelsAtRow:(NSUInteger)row;
@property (nonatomic, readonly) history::snapshot_t const& snapshot;
@end
