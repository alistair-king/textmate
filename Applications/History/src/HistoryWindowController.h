#import <Cocoa/Cocoa.h>

// One window per repository (common Git folder); every worktree of it shares
// the window.
@interface HistoryWindowController : NSWindowController
- (instancetype)initWithGit:(NSString*)git commonDir:(NSString*)commonDir name:(NSString*)name worktree:(NSString*)worktree;
@property (nonatomic, readonly) NSString* commonDir;
@end
