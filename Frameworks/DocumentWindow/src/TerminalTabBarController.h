#import <Cocoa/Cocoa.h>
@class OakTabBarView, OakTerminalPanelController;

@interface TerminalTabBarController : NSObject
@property (nonatomic, copy) void (^detachSessionHandler)(NSUUID*);
// Fires after every reload, i.e. whenever the session list or one session's state changed.
@property (nonatomic, copy) void (^tabsDidReloadHandler)(void);
// Fires when the user dragged this bar's last tab to another window's bar.
@property (nonatomic, copy) void (^lastTabDraggedAwayHandler)(void);
@property (nonatomic, readonly) OakTabBarView* tabBar;
- (instancetype)initWithTerminalController:(OakTerminalPanelController*)controller;
@end
