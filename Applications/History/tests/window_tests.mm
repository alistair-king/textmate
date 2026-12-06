// The window's layout, opened offscreen on this repository: every pane inside
// the window, the search bar at the top, the graph taking the space, both when
// first opened and when reopened with saved divider positions.
// A standalone program: it needs an NSApplication.

#import "../src/HistoryWindowController.h"
#import "../src/HistoryCommitView.h"
#include <cstdio>

static int failures = 0;
#define CHECK(expr) do { if(!(expr)) { fprintf(stderr, "%s:%d: Assertion failed: %s\n", __FILE__, __LINE__, #expr); ++failures; } } while(false)

static void RunFor (NSTimeInterval seconds)
{
	NSDate* deadline = [NSDate dateWithTimeIntervalSinceNow:seconds];
	while(deadline.timeIntervalSinceNow > 0)
		CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, false);
}

template <typename F>
static NSView* Find (NSView* view, F predicate)
{
	if(predicate(view))
		return view;
	for(NSView* subview in view.subviews)
	{
		if(NSView* found = Find(subview, predicate))
			return found;
	}
	return nil;
}

static NSRect InWindow (NSView* view)
{
	return [view convertRect:view.bounds toView:nil];
}

static void CheckLayout (char const* when)
{
	HistoryWindowController* controller = [[HistoryWindowController alloc] initWithGit:@HISTORY_TEST_GIT commonDir:@HISTORY_SOURCE_DIR "/.git" name:@"develop" worktree:@HISTORY_SOURCE_DIR];
	NSWindow* window = controller.window;
	[window setFrame:NSMakeRect(100, 100, 1100, 720) display:YES];
	[controller showWindow:nil];
	RunFor(1.5);

	NSView* content = window.contentView;
	NSRect bounds = InWindow(content);
	NSView* search  = Find(content, [](NSView* v){ return [v isKindOfClass:NSSearchField.class]; });
	NSView* table   = Find(content, [](NSView* v){ return [v isKindOfClass:NSTableView.class] && ![v isKindOfClass:NSOutlineView.class]; }).enclosingScrollView;
	NSView* sidebar = Find(content, [](NSView* v){ return [v isKindOfClass:NSOutlineView.class]; }).enclosingScrollView;
	NSView* detail  = Find(content, [](NSView* v){ return [v isKindOfClass:HistoryCommitView.class]; });
	CHECK(search && table && sidebar && detail);

	NSRect s = InWindow(search), t = InWindow(table), b = InWindow(sidebar), d = InWindow(detail);
	printf("%s: content %s\n  search %s\n  table %s\n  sidebar %s\n  detail %s\n", when, NSStringFromRect(bounds).UTF8String, NSStringFromRect(s).UTF8String, NSStringFromRect(t).UTF8String, NSStringFromRect(b).UTF8String, NSStringFromRect(d).UTF8String);

	for(NSRect rect : { s, t, b, d })
		CHECK(NSContainsRect(NSInsetRect(bounds, -1, -1), rect));
	CHECK(NSMaxY(bounds) - NSMaxY(s) < 50);            // the bar is at the top (window coordinates: y up)
	CHECK(NSMaxY(t) <= NSMinY(s));                       // the graph is below it
	CHECK(NSHeight(t) > NSHeight(bounds) / 3);           // and takes the space
	CHECK(NSMaxY(d) <= NSMinY(t) + 1);                   // the detail is below the graph
	CHECK(NSHeight(d) >= 80 && NSHeight(d) < NSHeight(bounds) / 2);
	CHECK(fabs(NSHeight(b) - NSHeight(bounds)) < 2);     // the sidebar is the window's height
	CHECK(NSWidth(b) >= 150 && NSWidth(b) < NSWidth(bounds) / 2);

	[window close];
	RunFor(0.2);
}

int main (int argc, char const* argv[])
{
	@autoreleasepool {
		[NSUserDefaults.standardUserDefaults removePersistentDomainForName:NSProcessInfo.processInfo.processName];
		[NSApplication sharedApplication];
		[NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
		CheckLayout("first open");
		CheckLayout("reopened");
		[NSUserDefaults.standardUserDefaults removePersistentDomainForName:NSProcessInfo.processInfo.processName];
	}
	if(!failures)
		puts("History window tests passed.");
	return failures ? 1 : 0;
}
