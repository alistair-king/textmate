#import "HistoryWindowController.h"

@implementation HistoryWindowController
- (instancetype)initWithCommonDir:(NSString*)commonDir name:(NSString*)name worktree:(NSString*)worktree
{
	NSWindow* window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1000, 700) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
	if(self = [super initWithWindow:window])
	{
		_commonDir = commonDir;
		window.title    = name;
		window.subtitle = (worktree ?: commonDir).stringByAbbreviatingWithTildeInPath;
		window.minSize  = NSMakeSize(500, 300);
		window.tabbingMode = NSWindowTabbingModeDisallowed;
		[window center];
		window.frameAutosaveName = @"HistoryWindow";

		// Placeholder until the graph view (phase 3).
		NSTextField* label = [NSTextField wrappingLabelWithString:[NSString stringWithFormat:@"History of “%@” will appear here.\n\nGit folder: %@", name, commonDir.stringByAbbreviatingWithTildeInPath]];
		label.alignment = NSTextAlignmentCenter;
		label.textColor = NSColor.secondaryLabelColor;
		label.translatesAutoresizingMaskIntoConstraints = NO;
		[window.contentView addSubview:label];
		[NSLayoutConstraint activateConstraints:@[
			[label.centerXAnchor constraintEqualToAnchor:window.contentView.centerXAnchor],
			[label.centerYAnchor constraintEqualToAnchor:window.contentView.centerYAnchor],
			[label.widthAnchor constraintLessThanOrEqualToAnchor:window.contentView.widthAnchor constant:-40],
		]];
	}
	return self;
}
@end
