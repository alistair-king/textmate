#import <Cocoa/Cocoa.h>
#import "git_parse.h"

// Menu items for what History can do with a commit or a worktree, none of
// which changes the repository: copy a commit's hash or message, open a
// worktree in TextMate, reveal it in Finder, compare it with another
// worktree in Compare.
@interface HistoryActions : NSObject
// Copy Hash and Copy Message for `commit`; the message is read when chosen.
+ (void)addCommitItemsTo:(NSMenu*)menu git:(NSString*)git commonDir:(NSString*)commonDir commit:(std::string const&)commit;
// Open, Reveal and Compare With ▸ (every other worktree) for the worktree at `path`.
+ (void)addWorktreeItemsTo:(NSMenu*)menu path:(NSString*)path worktrees:(std::vector<history::worktree_t> const&)worktrees;

// Tests: when set, actions are reported here instead of performed. `action`
// is copy, open, reveal or compare; `argument` is the copied string, or the
// URLs to open (a folder for TextMate, a textmate-compare:// URL) or reveal.
@property (class, nonatomic, copy) void (^handler)(NSString* action, id argument);
@end
