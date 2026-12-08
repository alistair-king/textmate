#import <Cocoa/Cocoa.h>
#include <string>

@class HistoryModel, HistoryCommitView, CompareDiffView, HistorySidebar;

// One window per repository (common Git folder); every worktree of it shares
// the window.
@interface HistoryWindowController : NSWindowController
- (instancetype)initWithGit:(NSString*)git commonDir:(NSString*)commonDir name:(NSString*)name worktree:(NSString*)worktree;
@property (nonatomic, readonly) NSString* commonDir;

// Tests.
@property (nonatomic, readonly) HistoryModel* model;
@property (nonatomic, readonly) NSTableView* tableView;
@property (nonatomic, readonly) HistoryCommitView* commitView;
@property (nonatomic, readonly) CompareDiffView* diffView;
@property (nonatomic, readonly) HistorySidebar* sidebar;
@property (nonatomic, readonly) std::string topVisibleCommit;
- (NSMenu*)menuForRow:(NSInteger)row; // the graph's context menu
@end
