#import <Cocoa/Cocoa.h>
#import "git_parse.h"
#import "git_repository.h"

@class HistoryCommitView;

@protocol HistoryCommitViewDelegate <NSObject>
// A parent in this view was clicked.
- (void)commitView:(HistoryCommitView*)view selectCommit:(std::string const&)commit;
// Show was clicked for a parent this view leaves out.
- (void)commitView:(HistoryCommitView*)view showCommit:(std::string const&)commit;
@end

namespace history {

	struct parent_t
	{
		std::string id;
		std::string subject;  // empty until loaded
		enum state_t { checking, in_view, not_in_view } state = checking;
	};

} /* history */

// A commit's message, author, committer, parents and changed files (against
// its first parent), read-only and selectable.
@interface HistoryCommitView : NSView
@property (nonatomic, weak) id <HistoryCommitViewDelegate> delegate;
// No commit: a placeholder. No detail: still loading.
- (void)showCommit:(history::commit_t const*)commit detail:(history::commit_detail_t const*)detail parents:(std::vector<history::parent_t> const&)parents;
@property (nonatomic, readonly) NSString* string; // what is shown (tests)
@end
