// The window's layout, opened offscreen on this repository: every pane inside
// the window, the search bar at the top, the graph taking the space, both when
// first opened and when reopened with saved divider positions.
// A standalone program: it needs an NSApplication.

#import "../src/HistoryWindowController.h"
#import "../src/HistoryCommitView.h"
#import "../src/HistoryModel.h"
#import "../src/HistoryActions.h"
#import "../src/HistorySidebar.h"
#import "../src/HistoryGraphView.h"
#import "../../Compare/src/compare_url.h"
#import "../../Compare/src/CompareDiffView.h"

@interface CompareDiffView (Tests)
- (NSString*)sideHeaderTextOnLeft:(BOOL)left;
@end

@interface HistoryWindowController (Find)
- (IBAction)findInComparison:(id)sender;
- (IBAction)findNextInComparison:(id)sender;
- (BOOL)validateMenuItem:(NSMenuItem*)item;
@end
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
	NSView* table   = controller.tableView.enclosingScrollView;
	NSView* sidebar = controller.sidebar.view;
	NSView* detail  = Find(content, [](NSView* v){ return [v isKindOfClass:HistoryCommitView.class]; });
	NSView* diff    = controller.diffView;
	CHECK(search && table && sidebar && detail && diff);

	NSRect s = InWindow(search), t = InWindow(table), b = InWindow(sidebar), d = InWindow(detail), f = InWindow(diff);
	printf("%s: content %s\n  search %s\n  table %s\n  sidebar %s\n  detail %s\n  diff %s\n", when, NSStringFromRect(bounds).UTF8String, NSStringFromRect(s).UTF8String, NSStringFromRect(t).UTF8String, NSStringFromRect(b).UTF8String, NSStringFromRect(d).UTF8String, NSStringFromRect(f).UTF8String);

	for(NSRect rect : { s, t, b, d, f })
		CHECK(NSContainsRect(NSInsetRect(bounds, -1, -1), rect));
	CHECK(NSMaxY(bounds) - NSMaxY(s) < 50);            // the bar is at the top (window coordinates: y up)
	CHECK(NSMaxY(t) <= NSMinY(s));                       // the graph is below it
	CHECK(NSHeight(t) > NSHeight(bounds) / 3);           // and takes the space
	CHECK(NSMinX(d) >= NSMaxX(t) - 1);                   // the detail is right of the graph,
	CHECK(fabs(NSMinY(d) - NSMinY(t)) < 2 && NSMaxY(d) <= NSMinY(s)); // as tall as it
	CHECK(NSWidth(d) >= 200 && NSWidth(d) < NSWidth(t)); // and narrower
	CHECK(NSMaxY(f) <= NSMinY(t) + 1);                   // the diff is below both,
	CHECK(fabs(NSMinX(f) - NSMinX(t)) < 2 && fabs(NSMaxX(f) - NSMaxX(d)) < 2); // across both
	CHECK(NSHeight(f) >= 80 && NSHeight(f) < NSHeight(bounds) / 2 + 10);
	CHECK(fabs(NSHeight(b) - NSHeight(bounds)) < 2);     // the sidebar is the window's height
	CHECK(NSWidth(b) >= 150 && NSWidth(b) < NSWidth(bounds) / 2);

	[window close];
	RunFor(0.2);
}

static NSString* Git (NSArray* arguments, NSString* folder)
{
	NSTask* task = [NSTask new];
	task.executableURL = [NSURL fileURLWithPath:@HISTORY_TEST_GIT];
	task.arguments = [@[ @"-C", folder ] arrayByAddingObjectsFromArray:arguments];
	NSMutableDictionary* environment = [NSProcessInfo.processInfo.environment mutableCopy];
	[environment addEntriesFromDictionary:@{ @"GIT_AUTHOR_NAME": @"t", @"GIT_AUTHOR_EMAIL": @"t@t", @"GIT_COMMITTER_NAME": @"t", @"GIT_COMMITTER_EMAIL": @"t@t", @"GIT_CONFIG_GLOBAL": @"/dev/null" }];
	task.environment = environment;
	NSPipe* output = [NSPipe pipe];
	task.standardOutput = output;
	task.standardError = [NSFileHandle fileHandleWithNullDevice];
	[task launchAndReturnError:nil];
	NSData* data = [output.fileHandleForReading readDataToEndOfFile];
	[task waitUntilExit];
	return task.terminationStatus == 0 ? [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : nil;
}

// 300 commits on main, and a second worktree.
static NSString* Fixture ()
{
	char real[PATH_MAX];
	NSString* folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"history-window-" stringByAppendingString:NSUUID.UUID.UUIDString]];
	[NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
	folder = @(realpath(folder.fileSystemRepresentation, real));
	NSString* repo = [folder stringByAppendingPathComponent:@"repo"];
	[NSFileManager.defaultManager createDirectoryAtPath:repo withIntermediateDirectories:YES attributes:nil error:nil];
	CHECK(Git(@[ @"init", @"-q", @"-b", @"main" ], repo) != nil);
	NSMutableString* stream = [NSMutableString string];
	for(int i = 1; i <= 300; ++i)
		[stream appendFormat:@"commit refs/heads/main\nmark :%d\ncommitter T <t@t> %d +0000\ndata <<END\ncommit %d\nEND\n%@\n", i, 1700000000 + i, i, i > 1 ? [NSString stringWithFormat:@"from :%d\n", i - 1] : @""];
	NSTask* import = [NSTask new];
	import.executableURL = [NSURL fileURLWithPath:@HISTORY_TEST_GIT];
	import.arguments = @[ @"-C", repo, @"fast-import", @"--quiet" ];
	NSPipe* input = [NSPipe pipe];
	import.standardInput = input;
	[import launchAndReturnError:nil];
	[input.fileHandleForWriting writeData:[stream dataUsingEncoding:NSUTF8StringEncoding]];
	[input.fileHandleForWriting closeFile];
	[import waitUntilExit];
	CHECK(Git(@[ @"reset", @"-q", @"--hard", @"main" ], repo) != nil);
	CHECK(Git(@[ @"worktree", @"add", @"-q", @"-b", @"other", @"../other", @"main~100" ], repo) != nil);
	return repo;
}

static NSInteger TopVisibleRow (NSTableView* tableView)
{
	return [tableView rowAtPoint:NSMakePoint(0, NSMinY(tableView.visibleRect) + tableView.enclosingScrollView.contentView.contentInsets.top + 1)];
}

// A commit made in a terminal shows up; the selected commit stays selected and the top row stays on top.
static void CheckLiveUpdate (NSString* repo)
{
	NSString* commonDir = [repo stringByAppendingPathComponent:@".git"];
	HistoryWindowController* controller = [[HistoryWindowController alloc] initWithGit:@HISTORY_TEST_GIT commonDir:commonDir name:@"repo" worktree:repo];
	[controller.window setFrame:NSMakeRect(100, 100, 1100, 720) display:YES];
	[controller showWindow:nil];
	HistoryModel* model = controller.model;
	NSTableView* tableView = controller.tableView;
	NSDate* deadline = [NSDate dateWithTimeIntervalSinceNow:10];
	while(!model.finished && deadline.timeIntervalSinceNow > 0)
	{
		[model loadMore];
		RunFor(0.05);
	}
	CHECK(model.count == 300);
	RunFor(0.5);

	NSClipView* clipView = tableView.enclosingScrollView.contentView;
	[clipView scrollToPoint:NSMakePoint(0, NSMinY([tableView rectOfRow:30]) - clipView.contentInsets.top)];
	[tableView.enclosingScrollView reflectScrolledClipView:clipView];
	[tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:40] byExtendingSelection:NO];
	RunFor(0.3);
	CHECK(TopVisibleRow(tableView) == 30);
	std::string top = [model commitAtRow:30].id, selected = [model commitAtRow:40].id;
	CHECK(controller.topVisibleCommit == top);

	CHECK(Git(@[ @"commit", @"-q", @"--allow-empty", @"-m", @"made in a terminal" ], repo) != nil);
	deadline = [NSDate dateWithTimeIntervalSinceNow:5];
	while(!(model.finished && model.count == 301) && deadline.timeIntervalSinceNow > 0)
		RunFor(0.05);
	RunFor(0.5);
	CHECK(model.count == 301);
	CHECK(model.count > 0 && [model commitAtRow:0].subject == "made in a terminal");
	CHECK(tableView.selectedRow == 41 && [model commitAtRow:tableView.selectedRow].id == selected);
	CHECK(TopVisibleRow(tableView) == 31 && [model commitAtRow:TopVisibleRow(tableView)].id == top);
	[controller.window close];
	RunFor(0.2);
}

static NSArray<NSString*>* SidebarTexts (HistorySidebar* sidebar)
{
	NSMutableArray* texts = [NSMutableArray array];
	for(NSInteger row = 0; row < sidebar.tableView.numberOfRows; ++row)
		[texts addObject:[sidebar textAtRow:row]];
	return texts;
}

static NSMenuItem* MenuItem (NSMenu* menu, NSString* title)
{
	for(NSMenuItem* item in menu.itemArray)
	{
		if([item.title isEqualToString:title])
			return item;
	}
	return nil;
}

// The sidebar: worktrees and local branches as pills in their lanes' colours,
// grey until their tips load; a click selects the tip; the graph's menu chooses
// a remote base.
static void CheckSidebar (NSString* repo)
{
	NSString* tree = Git(@[ @"rev-parse", @"main^{tree}" ], repo);
	NSString* remote = Git(@[ @"commit-tree", @"-m", @"remote work", @"-p", @"main~10", tree ], repo);
	CHECK(Git(@[ @"update-ref", @"refs/remotes/origin/feature", remote ], repo) != nil);
	CHECK(Git(@[ @"update-ref", @"refs/remotes/origin/main", @"main" ], repo) != nil);

	NSString* commonDir = [repo stringByAppendingPathComponent:@".git"];
	HistoryWindowController* controller = [[HistoryWindowController alloc] initWithGit:@HISTORY_TEST_GIT commonDir:commonDir name:@"repo" worktree:repo];
	HistoryModel* model = controller.model;
	HistorySidebar* sidebar = controller.sidebar;
	model.pageSize = 50; // other's tip, main~100, isn't in the first page
	[model reload];
	[controller.window setFrame:NSMakeRect(100, 100, 1100, 720) display:YES];
	[controller showWindow:nil];
	NSArray* expected = @[ @"Worktrees", @"main · repo", @"other", @"Branches", @"main · repo base", @"other ↑0 ↓100" ];
	NSDate* deadline = [NSDate dateWithTimeIntervalSinceNow:10];
	while(![SidebarTexts(sidebar) isEqualToArray:expected] && deadline.timeIntervalSinceNow > 0)
		RunFor(0.05);
	CHECK([SidebarTexts(sidebar) isEqualToArray:expected]); // no remote branches, no tags
	if(![SidebarTexts(sidebar) isEqualToArray:expected])
		printf("sidebar: %s\n", SidebarTexts(sidebar).description.UTF8String);
	CHECK(!Find(sidebar.view, [](NSView* v){ return [v isKindOfClass:NSButton.class]; })); // no checkboxes
	std::string other = Git(@[ @"rev-parse", @"other" ], repo).UTF8String;
	CHECK(model.count < 300 && [model rowForCommit:other] == -1);

	NSColor* mainColor = HistoryLaneColor([model graphRowAtRow:0].color);
	CHECK([[sidebar colorAtRow:1] isEqual:mainColor] && [[sidebar colorAtRow:4] isEqual:mainColor]);
	CHECK([sidebar colorAtRow:2] == nil && [sidebar colorAtRow:5] == nil); // grey: not loaded

	// A click selects the tip, loading history until it arrives, and the pill takes its lane's colour.
	[sidebar clickRow:3]; // a heading: nothing
	CHECK(controller.tableView.selectedRow == -1);

	// VoiceOver: a heading is text, a pill a button named like what it shows, pressed as clicked.
	NSView* heading = [sidebar.tableView viewAtColumn:0 row:3 makeIfNecessary:YES];
	CHECK(heading.isAccessibilityElement && [heading.accessibilityRole isEqualToString:NSAccessibilityStaticTextRole] && [heading.accessibilityLabel isEqualToString:@"Branches"]);
	NSView* pill = [sidebar.tableView viewAtColumn:0 row:5 makeIfNecessary:YES];
	CHECK(pill.isAccessibilityElement && [pill.accessibilityRole isEqualToString:NSAccessibilityButtonRole]);
	CHECK([pill.accessibilityLabel isEqualToString:@"other ↑0 ↓100"]);
	CHECK([heading accessibilityPerformPress] == NO);
	CHECK([pill accessibilityPerformPress]);
	deadline = [NSDate dateWithTimeIntervalSinceNow:10];
	while(controller.tableView.selectedRow < 0 && deadline.timeIntervalSinceNow > 0)
		RunFor(0.05);
	NSInteger selected = controller.tableView.selectedRow;
	CHECK(selected >= 0 && [model commitAtRow:selected].id == other);
	CHECK(selected >= 0 && [[sidebar colorAtRow:5] isEqual:HistoryLaneColor([model graphRowAtRow:selected].color)]);

	// The remote branches label commits the local ones reach, and are never walked.
	while(!model.finished && deadline.timeIntervalSinceNow > 0)
	{
		[model loadMore];
		RunFor(0.05);
	}
	CHECK(model.count == 300);
	CHECK([model rowForCommit:remote.UTF8String] == -1);

	// The graph's menu chooses a remote base; it moves to the top of Branches.
	NSMenu* menu = [controller menuForRow:0];
	CHECK(MenuItem(menu, @"Use “main” as Base Branch").state == NSControlStateValueOn);
	NSMenuItem* useRemote = MenuItem(menu, @"Use “origin/main” as Base Branch");
	CHECK(useRemote && useRemote.state == NSControlStateValueOff);
	[NSApp sendAction:useRemote.action to:useRemote.target from:useRemote];
	expected = @[ @"Worktrees", @"main · repo", @"other", @"Branches", @"origin/main base", @"main · repo =", @"other ↑0 ↓100" ];
	deadline = [NSDate dateWithTimeIntervalSinceNow:10];
	while(![SidebarTexts(sidebar) isEqualToArray:expected] && deadline.timeIntervalSinceNow > 0)
		RunFor(0.05);
	CHECK([SidebarTexts(sidebar) isEqualToArray:expected]);
	if(![SidebarTexts(sidebar) isEqualToArray:expected])
		printf("sidebar: %s\n", SidebarTexts(sidebar).description.UTF8String);
	CHECK(model.filter.base == "refs/remotes/origin/main");
	CHECK([[controller menuForRow:0] itemArray].count && MenuItem([controller menuForRow:0], @"Use “origin/main” as Base Branch").state == NSControlStateValueOn);

	NSMenuItem* useMain = MenuItem([controller menuForRow:0], @"Use “main” as Base Branch");
	[NSApp sendAction:useMain.action to:useMain.target from:useMain];
	CHECK(model.filter.base == "refs/heads/main");
	[controller.window close];
	controller = nil;
	RunFor(0.2);
	CHECK(Git(@[ @"update-ref", @"-d", @"refs/remotes/origin/feature" ], repo) != nil);
	CHECK(Git(@[ @"update-ref", @"-d", @"refs/remotes/origin/main" ], repo) != nil);
}

// Every menu action, reported to the test handler instead of performed.
static void CheckActions (NSString* repo)
{
	NSString* commonDir = [repo stringByAppendingPathComponent:@".git"];
	NSString* other = [repo.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"other"];
	NSMutableArray* performed = [NSMutableArray array];
	HistoryActions.handler = ^(NSString* action, id argument){ [performed addObject:@[ action, argument ]]; };

	NSString* head = Git(@[ @"rev-parse", @"HEAD" ], repo);
	NSMenu* menu = [NSMenu new];
	[HistoryActions addCommitItemsTo:menu git:@HISTORY_TEST_GIT commonDir:commonDir commit:head.UTF8String];
	std::vector<history::worktree_t> worktrees = { { repo.UTF8String, head.UTF8String, "refs/heads/main" }, { other.UTF8String, "", "refs/heads/other" }, { "/gone", "", "", false, false, false, true } };
	[HistoryActions addWorktreeItemsTo:menu path:repo worktrees:worktrees];

	NSMutableArray* titles = [NSMutableArray array];
	for(NSMenuItem* item in menu.itemArray)
		[titles addObject:item.title];
	CHECK([titles isEqualToArray:(@[ @"Copy Hash", @"Copy Message", @"Open “repo” in TextMate", @"Reveal “repo” in Finder", @"Compare “repo” With" ])]);
	NSMenu* compare = menu.itemArray.lastObject.submenu;
	CHECK(compare.numberOfItems == 1 && [[compare itemAtIndex:0].title isEqualToString:@"other (other)"]); // not itself, not a prunable one

	NSMutableArray* items = [menu.itemArray mutableCopy];
	[items removeLastObject];
	[items addObject:[compare itemAtIndex:0]];
	for(NSMenuItem* item in items)
		[NSApp sendAction:item.action to:item.target from:item];

	NSURL* folder = [NSURL fileURLWithPath:repo isDirectory:YES];
	NSArray* expected = @[
		@[ @"copy", head ],
		@[ @"copy", @"made in a terminal" ],
		@[ @"open", @[ folder ] ],
		@[ @"reveal", @[ folder ] ],
		@[ @"compare", @[ compare::url(repo, other) ] ],
	];
	CHECK([performed isEqualToArray:expected]);
	if(![performed isEqualToArray:expected])
		printf("performed: %s\n", performed.description.UTF8String);
	HistoryActions.handler = nil;
}

static NSString* StatusText (NSView* content)
{
	NSTextField* status = (NSTextField*)Find(content, [](NSView* v){ return [v isKindOfClass:NSTextField.class] && ![v isKindOfClass:NSSearchField.class] && [((NSTextField*)v).stringValue containsString:@"commit"] && !((NSTextField*)v).editable; });
	return status.stringValue ?: @"";
}

// Results arriving after the user moved on: a search after a live update, a
// cleared search, a deselected commit.
static void CheckStaleResults (NSString* repo)
{
	NSString* commonDir = [repo stringByAppendingPathComponent:@".git"];
	HistoryWindowController* controller = [[HistoryWindowController alloc] initWithGit:@HISTORY_TEST_GIT commonDir:commonDir name:@"repo" worktree:repo];
	[controller.window setFrame:NSMakeRect(100, 100, 1100, 720) display:YES];
	[controller showWindow:nil];
	HistoryModel* model = controller.model;
	NSTableView* tableView = controller.tableView;
	NSView* content = controller.window.contentView;
	NSSearchField* search = (NSSearchField*)Find(content, [](NSView* v){ return [v isKindOfClass:NSSearchField.class]; });
	HistoryCommitView* detail = (HistoryCommitView*)Find(content, [](NSView* v){ return [v isKindOfClass:HistoryCommitView.class]; });
	NSDate* deadline = [NSDate dateWithTimeIntervalSinceNow:10];
	while(!model.finished && deadline.timeIntervalSinceNow > 0)
		RunFor(0.05);
	RunFor(0.3);

	// 1. A search with no matches, then a matching commit made elsewhere: Return finds it.
	search.stringValue = @"appears later";
	[search sendAction:search.action to:search.target];
	RunFor(1);
	CHECK([StatusText(content) hasSuffix:@"no matches"]);
	CHECK(Git(@[ @"commit", @"-q", @"--allow-empty", @"-m", @"appears later" ], repo) != nil);
	deadline = [NSDate dateWithTimeIntervalSinceNow:5];
	while(!(model.finished && model.count == 302) && deadline.timeIntervalSinceNow > 0)
		RunFor(0.05);
	RunFor(1);
	CHECK([StatusText(content) hasSuffix:@"1 match"]);
	[search sendAction:search.action to:search.target];
	RunFor(0.5);
	CHECK(tableView.selectedRow == 0 && [model commitAtRow:0].subject == "appears later");

	// 2. A search cleared before its results arrive: they move nothing.
	[tableView deselectAll:nil];
	search.stringValue = @"commit 1";
	[search sendAction:search.action to:search.target];
	search.stringValue = @"";
	[search sendAction:search.action to:search.target];
	RunFor(1);
	CHECK(tableView.selectedRow == -1);
	CHECK(![StatusText(content) containsString:@"match"]);

	// 3. A commit deselected before its detail arrives: the pane stays empty.
	[tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:5] byExtendingSelection:NO];
	[tableView deselectAll:nil];
	RunFor(1);
	CHECK([detail.string isEqualToString:@"No commit selected"]);

	[controller.window close];
	RunFor(0.2);
}

static NSString* DataString (NSData* data)
{
	return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : @"";
}

// Clicking a changed file shows its two versions side by side; another commit clears them.
static void CheckFileChanges ()
{
	char real[PATH_MAX];
	NSString* folder = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"history-files-" stringByAppendingString:NSUUID.UUID.UUIDString]];
	[NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
	NSString* repo = [@(realpath(folder.fileSystemRepresentation, real)) stringByAppendingPathComponent:@"repo"];
	[NSFileManager.defaultManager createDirectoryAtPath:repo withIntermediateDirectories:YES attributes:nil error:nil];
	CHECK(Git(@[ @"init", @"-q", @"-b", @"main" ], repo) != nil);
	[@"one\ntwo\n" writeToFile:[repo stringByAppendingPathComponent:@"a.txt"] atomically:NO encoding:NSUTF8StringEncoding error:nil];
	CHECK(Git(@[ @"add", @"." ], repo) != nil);
	CHECK(Git(@[ @"commit", @"-qm", @"first" ], repo) != nil);
	[@"one\nthree\n" writeToFile:[repo stringByAppendingPathComponent:@"a.txt"] atomically:NO encoding:NSUTF8StringEncoding error:nil];
	[@"n\n" writeToFile:[repo stringByAppendingPathComponent:@"new.txt"] atomically:NO encoding:NSUTF8StringEncoding error:nil];
	CHECK(Git(@[ @"add", @"." ], repo) != nil);
	CHECK(Git(@[ @"commit", @"-qm", @"second" ], repo) != nil);

	HistoryWindowController* controller = [[HistoryWindowController alloc] initWithGit:@HISTORY_TEST_GIT commonDir:[repo stringByAppendingPathComponent:@".git"] name:@"repo" worktree:repo];
	[controller.window setFrame:NSMakeRect(100, 100, 1100, 720) display:YES];
	[controller showWindow:nil];
	HistoryModel* model = controller.model;
	CompareDiffView* diffView = controller.diffView;
	HistoryCommitView* commitView = controller.commitView;
	NSDate* deadline = [NSDate dateWithTimeIntervalSinceNow:10];
	while(!(model.finished && model.count == 2) && deadline.timeIntervalSinceNow > 0)
		RunFor(0.05);
	CHECK(diffView.readOnly && !diffView.node);

	auto showFile = ^BOOL (NSInteger index){
		[commitView selectFile:index];
		NSDate* until = [NSDate dateWithTimeIntervalSinceNow:5];
		while(!(diffView.node && !diffView.loading && !diffView.showingLoading) && until.timeIntervalSinceNow > 0)
			RunFor(0.05);
		return diffView.node != nil;
	};
	[controller.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO]; // second
	deadline = [NSDate dateWithTimeIntervalSinceNow:5];
	while(![commitView.string containsString:@"2 changed files"] && deadline.timeIntervalSinceNow > 0)
		RunFor(0.05);

	// Selecting another commit goes straight from one detail to the next, with no subject-only placeholder between.
	[controller.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO]; // first
	BOOL placeholder = NO;
	deadline = [NSDate dateWithTimeIntervalSinceNow:5];
	while(![commitView.string containsString:@"1 changed file"] && deadline.timeIntervalSinceNow > 0)
	{
		placeholder |= [commitView.string containsString:@"Reading changes"];
		RunFor(0.005);
	}
	CHECK(!placeholder && [commitView.string hasPrefix:@"first"]);
	[controller.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO]; // second
	deadline = [NSDate dateWithTimeIntervalSinceNow:5];
	while(![commitView.string containsString:@"2 changed files"] && deadline.timeIntervalSinceNow > 0)
	{
		placeholder |= [commitView.string containsString:@"Reading changes"];
		RunFor(0.005);
	}
	CHECK(!placeholder);

	CHECK(showFile(0)); // a.txt, modified
	CHECK(commitView.selectedFile == 0);
	CHECK([DataString([diffView comparedDataOnLeft:YES]) isEqualToString:@"one\ntwo\n"]);
	CHECK([DataString([diffView comparedDataOnLeft:NO]) isEqualToString:@"one\nthree\n"]);
	CHECK(diffView.changeCount == 1);
	NSString* left = [diffView sideHeaderTextOnLeft:YES];
	CHECK([left hasPrefix:@"a.txt|parent "] && [left hasSuffix:@"|a.txt"]); // the repository's path, not the temporary copy's

	// Edit → Find: from the graph, the commit search; from the diff, its find bar.
	NSWindow* window = controller.window;
	NSMenuItem* findNext = [[NSMenuItem alloc] initWithTitle:@"Find Next" action:@selector(findNextInComparison:) keyEquivalent:@"g"];
	[window makeFirstResponder:controller.tableView];
	[controller findInComparison:nil];
	CHECK(!diffView.findBarVisible);
	CHECK([window.firstResponder isKindOfClass:NSText.class] && [((NSText*)window.firstResponder).delegate isKindOfClass:NSSearchField.class]);
	CHECK(![controller validateMenuItem:findNext]); // nothing to find yet
	[window makeFirstResponder:diffView.leftTextView];
	[controller findInComparison:nil];
	CHECK(diffView.findBarVisible);
	diffView.findString = @"three";
	CHECK([controller validateMenuItem:findNext]);
	[controller findNextInComparison:nil];
	CHECK(diffView.findMatchCount == 1 && diffView.currentFindMatch == 0 && !diffView.currentFindMatchIsOnLeft);
	[diffView hideFindBar:nil];

	// The files are a table, a row each, in alternating colours; ↓ steps to the next file and shows it.
	NSTableView* files = commitView.fileTableView;
	CHECK(files.numberOfRows == 2 && files.usesAlternatingRowBackgroundColors && !files.enclosingScrollView.hidden);
	CHECK(files.rowHeight >= 22); // room above and below the text
	CHECK(files.selectedRow == 0);
	CHECK(NSMinY(InWindow(files.enclosingScrollView)) < NSMinY(InWindow(commitView)) + NSHeight(InWindow(commitView)) / 2 + 1); // below the message
	NSRect table = InWindow(files.enclosingScrollView), pane = InWindow(commitView);
	CHECK(NSMinX(table) - NSMinX(pane) >= 8 && NSMaxX(pane) - NSMaxX(table) >= 8 && NSMinY(table) - NSMinY(pane) >= 6); // inset from the pane's edges
	NSView* message = Find(commitView, [](NSView* v){ return [v isKindOfClass:NSTextView.class]; }).enclosingScrollView;
	CHECK(NSMinY(InWindow(message)) - NSMaxY(table) >= 12); // blank space between the message and the table
	for(NSInteger column = 0; column < files.numberOfColumns; ++column) // each cell's text centred in its row
	{
		NSTableCellView* cell = [files viewAtColumn:column row:0 makeIfNecessary:YES];
		CHECK([cell isKindOfClass:NSTableCellView.class] && cell.textField);
		[cell layoutSubtreeIfNeeded];
		CHECK(fabs(NSMidY(cell.textField.frame) - NSMidY(cell.bounds)) < 1);
	}
	// One line per row: a path too long for its column is cut short in the middle, never wrapped; counts align right.
	auto paragraph = ^NSParagraphStyle* (NSInteger column){
		NSTableCellView* cell = [files viewAtColumn:column row:0 makeIfNecessary:YES];
		NSAttributedString* text = cell.textField.attributedStringValue;
		return text.length ? [text attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:nullptr] : nil;
	};
	CHECK(paragraph(1).lineBreakMode == NSLineBreakByTruncatingMiddle);
	CHECK(paragraph(2).alignment == NSTextAlignmentRight && paragraph(3).alignment == NSTextAlignmentRight);
	NSTableCellView* fileCell = [files viewAtColumn:1 row:0 makeIfNecessary:YES];
	CHECK(fileCell.textField.maximumNumberOfLines == 1 && fileCell.textField.cell.usesSingleLineMode);
	[window makeFirstResponder:files];
	NSString* down = [NSString stringWithFormat:@"%C", (unichar)NSDownArrowFunctionKey];
	[window sendEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:NSEventModifierFlagFunction|NSEventModifierFlagNumericPad timestamp:0 windowNumber:window.windowNumber context:nil characters:down charactersIgnoringModifiers:down isARepeat:NO keyCode:125]];
	deadline = [NSDate dateWithTimeIntervalSinceNow:5];
	while(![DataString([diffView comparedDataOnLeft:NO]) isEqualToString:@"n\n"] && deadline.timeIntervalSinceNow > 0)
		RunFor(0.05);
	CHECK(files.selectedRow == 1 && commitView.selectedFile == 1);
	CHECK([DataString([diffView comparedDataOnLeft:NO]) isEqualToString:@"n\n"]);

	CHECK(showFile(1)); // new.txt, added
	CHECK([DataString([diffView comparedDataOnLeft:YES]) isEqualToString:@""]);
	CHECK([DataString([diffView comparedDataOnLeft:NO]) isEqualToString:@"n\n"]);

	// A commit made elsewhere reloads the graph: the commit, its file and the diff stay.
	CHECK(Git(@[ @"commit", @"-q", @"--allow-empty", @"-m", @"third" ], repo) != nil);
	deadline = [NSDate dateWithTimeIntervalSinceNow:5];
	while(!(model.finished && model.count == 3) && deadline.timeIntervalSinceNow > 0)
		RunFor(0.05);
	RunFor(1);
	CHECK(model.count == 3 && controller.tableView.selectedRow == 1);
	CHECK(commitView.selectedFile == 1);
	CHECK([DataString([diffView comparedDataOnLeft:NO]) isEqualToString:@"n\n"]);
	CHECK([commitView.string containsString:@"2 changed files"]);

	// Selecting another commit before the file arrives: it never shows.
	[commitView selectFile:0];
	[controller.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:2] byExtendingSelection:NO]; // first
	RunFor(1);
	CHECK(![diffView comparedDataOnLeft:NO] && commitView.selectedFile == -1); // the message, no contents

	// The selected commit removed elsewhere: once the graph reloads, nothing is selected or shown.
	[controller.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO]; // third
	RunFor(0.5);
	CHECK([commitView.string hasPrefix:@"third"]);
	CHECK(Git(@[ @"reset", @"-q", @"--hard", @"HEAD~1" ], repo) != nil);
	deadline = [NSDate dateWithTimeIntervalSinceNow:5];
	while(!(model.finished && model.count == 2) && deadline.timeIntervalSinceNow > 0)
		RunFor(0.05);
	RunFor(1);
	CHECK(controller.tableView.selectedRow == -1);
	CHECK([commitView.string isEqualToString:@"No commit selected"]);

	[controller.window close];
	controller = nil;
	RunFor(0.2);
	[NSFileManager.defaultManager removeItemAtPath:folder error:nil];
}

int main (int argc, char const* argv[])
{
	@autoreleasepool {
		[NSUserDefaults.standardUserDefaults removePersistentDomainForName:NSProcessInfo.processInfo.processName];
		[NSApplication sharedApplication];
		[NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
		CheckLayout("first open");
		CheckLayout("reopened");
		NSString* repo = Fixture();
		CheckSidebar(repo);
		CheckLiveUpdate(repo);
		CheckActions(repo);
		CheckStaleResults(repo);
		CheckFileChanges();
		[NSFileManager.defaultManager removeItemAtPath:repo.stringByDeletingLastPathComponent error:nil];
		[NSUserDefaults.standardUserDefaults removePersistentDomainForName:NSProcessInfo.processInfo.processName];
	}
	if(!failures)
		puts("History window tests passed.");
	return failures ? 1 : 0;
}
