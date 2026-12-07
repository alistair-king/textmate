#import <Cocoa/Cocoa.h>
#import "git_parse.h"
#import "git_repository.h"

@class HistoryCommitView;

@protocol HistoryCommitViewDelegate <NSObject>
// A parent in this view was clicked.
- (void)commitView:(HistoryCommitView*)view selectCommit:(std::string const&)commit;
// Show was clicked for a parent this view leaves out.
- (void)commitView:(HistoryCommitView*)view showCommit:(std::string const&)commit;
// A changed file was clicked.
- (void)commitView:(HistoryCommitView*)view selectFile:(history::file_change_t const&)file;
@end

namespace history {

	struct parent_t
	{
		std::string id;
		std::string subject;  // empty until loaded
		enum state_t { checking, in_view, not_in_view } state = checking;
	};

} /* history */

// A commit's message, author, committer and parents, read-only and
// selectable, above a table of its changed files (against its first parent).
@interface HistoryCommitView : NSView
@property (nonatomic, weak) id <HistoryCommitViewDelegate> delegate;
// No commit: a placeholder. No detail: still loading. The selected file stays
// while the same commit is shown again.
- (void)showCommit:(history::commit_t const*)commit detail:(history::commit_detail_t const*)detail parents:(std::vector<history::parent_t> const&)parents;
// The changed file marked as selected, -1 for none. Selecting one tells the
// delegate, as clicking it does.
@property (nonatomic, readonly) NSInteger selectedFile;
- (void)selectFile:(NSInteger)index;
@property (nonatomic, readonly) NSTableView* fileTableView; // the changed files, a row each (tests)
@property (nonatomic, readonly) NSString* string; // what is shown (tests)
@end
