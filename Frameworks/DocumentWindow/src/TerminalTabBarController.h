#import <Cocoa/Cocoa.h>
@class OakTabBarView, OakTerminalPanelController;

@interface TerminalTabBarController : NSObject
@property (nonatomic, copy) void (^detachSessionHandler)(NSUUID*);
// The other windows a tab can move to (Move Tab To ▸), front to back, and the move itself.
@property (nonatomic, copy) NSArray<NSWindow*>* (^moveDestinationsProvider)(void);
@property (nonatomic, copy) void (^moveSessionHandler)(NSUUID*, NSWindow*);
// Fires after every reload, i.e. whenever the session list or one session's state changed.
@property (nonatomic, copy) void (^tabsDidReloadHandler)(void);
// Fires when the user dragged this bar's last tab to another window's bar.
@property (nonatomic, copy) void (^lastTabDraggedAwayHandler)(void);
@property (nonatomic, readonly) OakTabBarView* tabBar;
- (instancetype)initWithTerminalController:(OakTerminalPanelController*)controller;
@end
