#import <Foundation/Foundation.h>
#import "git_repository.h"
#import "history_graph.h"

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
// The table shows up to `row`: read more if that is near the end of what is loaded.
- (void)showingRow:(NSUInteger)row;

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
