#import <Cocoa/Cocoa.h>
#import "history_filter.h"

@class HistorySidebar;

@protocol HistorySidebarDelegate <NSObject>
// The user chose another base branch.
- (void)sidebarDidChangeFilter:(HistorySidebar*)sidebar;
// The user clicked a worktree or branch: select its commit.
- (void)sidebar:(HistorySidebar*)sidebar selectCommit:(std::string const&)commit;
// The lane colour of a commit's row; nil until the row is laid out.
- (NSColor*)sidebar:(HistorySidebar*)sidebar colorOfCommit:(std::string const&)commit;
@end

// Worktrees and local branches as pills, coloured like their lines in the
// graph, the base branch first. Branches show how far they are ahead of (↑)
// and behind (↓) the base branch, which a branch's context menu changes.
@interface HistorySidebar : NSObject
- (instancetype)initWithGit:(NSString*)git commonDir:(NSString*)commonDir;
@property (nonatomic, readonly) NSView* view;
@property (nonatomic, weak) id <HistorySidebarDelegate> delegate;
// Setting it redraws the counts; the sidebar changes it and tells the delegate.
@property (nonatomic) history::filter_t filter;
- (void)setSnapshot:(history::snapshot_t const&)snapshot;
// Rows were laid out: pills may have their colours now.
- (void)redraw;

// Tests: what the user would see, and a click.
@property (nonatomic, readonly) NSTableView* tableView;
- (NSString*)textAtRow:(NSInteger)row;     // the pill's text, then the detail; a heading's title
- (NSColor*)colorAtRow:(NSInteger)row;     // the pill's lane colour; nil while grey, or for a heading
- (void)clickRow:(NSInteger)row;
@end
