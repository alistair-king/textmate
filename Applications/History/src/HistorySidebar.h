#import <Cocoa/Cocoa.h>
#import "history_filter.h"

@class HistorySidebar;

@protocol HistorySidebarDelegate <NSObject>
// The user showed or hid something, or chose another base branch.
- (void)sidebarDidChangeFilter:(HistorySidebar*)sidebar;
@end

// Worktrees, branches, remote branches and tags, each with a checkbox that
// shows or hides it. Branches show how far they are ahead of (↑) and behind
// (↓) the base branch, which a branch's context menu changes.
@interface HistorySidebar : NSObject
- (instancetype)initWithGit:(NSString*)git commonDir:(NSString*)commonDir;
@property (nonatomic, readonly) NSView* view;
@property (nonatomic, weak) id <HistorySidebarDelegate> delegate;
// Setting it redraws the checkboxes; the sidebar changes it and tells the delegate.
@property (nonatomic) history::filter_t filter;
- (void)setSnapshot:(history::snapshot_t const&)snapshot;
@end
