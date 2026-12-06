#import "HistoryActions.h"
#import "git_repository.h"
#import "../../Compare/src/compare_url.h"
#import <ns/ns.h>

static void (^Handler)(NSString*, id) = nil;

// The app History is a helper of (TextMate.app/Contents/Helpers/History.app),
// else an installed one, preferring the development build.
static NSURL* TextMateApplicationURL ()
{
	NSURL* helpers = NSBundle.mainBundle.bundleURL.URLByDeletingLastPathComponent;
	if([helpers.lastPathComponent isEqualToString:@"Helpers"])
	{
		NSURL* app = helpers.URLByDeletingLastPathComponent.URLByDeletingLastPathComponent;
		if([app.pathExtension isEqualToString:@"app"])
			return app;
	}
	for(NSString* identifier in @[ @"com.macromates.TextMate-dev", @"com.macromates.TextMate" ])
	{
		if(NSURL* app = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:identifier])
			return app;
	}
	return nil;
}

// Compare.app beside History.app, else an installed one.
static NSURL* CompareApplicationURL ()
{
	NSURL* sibling = [NSBundle.mainBundle.bundleURL.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"Compare.app"];
	if([NSFileManager.defaultManager fileExistsAtPath:sibling.path])
		return sibling;
	return [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.macromates.TextMate.Compare"];
}

static void ShowProblem (NSString* message, NSString* detail)
{
	NSAlert* alert = [NSAlert new];
	alert.messageText     = message;
	alert.informativeText = detail ?: @"";
	[alert runModal];
}

static void Open (NSArray<NSURL*>* urls, NSURL* app, NSString* name)
{
	if(!app)
		return ShowProblem([NSString stringWithFormat:@"%@ could not be found.", name], nil);
	NSWorkspaceOpenConfiguration* configuration = [NSWorkspaceOpenConfiguration configuration];
	configuration.activates = YES;
	[NSWorkspace.sharedWorkspace openURLs:urls withApplicationAtURL:app configuration:configuration completionHandler:^(NSRunningApplication*, NSError* error){
		if(error)
		{
			dispatch_async(dispatch_get_main_queue(), ^{
				ShowProblem([NSString stringWithFormat:@"%@ could not be opened.", name], error.localizedDescription);
			});
		}
	}];
}

static NSMenuItem* Item (NSString* title, SEL action, id object)
{
	NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:@""];
	item.target = HistoryActions.class;
	item.representedObject = object;
	return item;
}

@implementation HistoryActions
+ (void (^)(NSString*, id))handler           { return Handler; }
+ (void)setHandler:(void (^)(NSString*, id))handler { Handler = [handler copy]; }

+ (void)addCommitItemsTo:(NSMenu*)menu git:(NSString*)git commonDir:(NSString*)commonDir commit:(std::string const&)commit
{
	[menu addItem:Item(@"Copy Hash", @selector(copyHash:), to_ns(commit))];
	[menu addItem:Item(@"Copy Message", @selector(copyMessage:), @[ git, commonDir, to_ns(commit) ])];
}

+ (void)addWorktreeItemsTo:(NSMenu*)menu path:(NSString*)path worktrees:(std::vector<history::worktree_t> const&)worktrees
{
	NSString* name = path.lastPathComponent;
	[menu addItem:Item([NSString stringWithFormat:@"Open “%@” in TextMate", name], @selector(openInTextMate:), path)];
	[menu addItem:Item([NSString stringWithFormat:@"Reveal “%@” in Finder", name], @selector(revealInFinder:), path)];

	NSMenu* others = [NSMenu new];
	for(auto const& worktree : worktrees)
	{
		NSString* other = to_ns(worktree.path);
		if(worktree.bare || worktree.prunable || [other isEqualToString:path])
			continue;
		NSString* title = worktree.branch.empty() ? other.lastPathComponent : [NSString stringWithFormat:@"%@ (%@)", other.lastPathComponent, to_ns(worktree.branch.substr(worktree.branch.find('/', 5) + 1))];
		[others addItem:Item(title, @selector(compare:), @[ path, other ])];
	}
	NSMenuItem* compare = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:@"Compare “%@” With", name] action:nil keyEquivalent:@""];
	compare.submenu = others;
	compare.enabled = others.numberOfItems > 0;
	[menu addItem:compare];
}

+ (void)copyString:(NSString*)string
{
	if(Handler)
		return Handler(@"copy", string);
	[NSPasteboard.generalPasteboard clearContents];
	[NSPasteboard.generalPasteboard setString:string forType:NSPasteboardTypeString];
}

+ (void)copyHash:(NSMenuItem*)sender
{
	[self copyString:sender.representedObject];
}

+ (void)copyMessage:(NSMenuItem*)sender
{
	NSArray<NSString*>* arguments = sender.representedObject;
	std::string message;
	if(history::read_message(arguments[0], arguments[1], to_s(arguments[2]), &message))
			[self copyString:to_ns(message)];
	else	ShowProblem(@"The message could not be read.", nil);
}

+ (void)openInTextMate:(NSMenuItem*)sender
{
	NSArray* urls = @[ [NSURL fileURLWithPath:sender.representedObject isDirectory:YES] ];
	if(Handler)
		return Handler(@"open", urls);
	Open(urls, TextMateApplicationURL(), @"TextMate");
}

+ (void)revealInFinder:(NSMenuItem*)sender
{
	NSArray* urls = @[ [NSURL fileURLWithPath:sender.representedObject isDirectory:YES] ];
	if(Handler)
		return Handler(@"reveal", urls);
	[NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:urls];
}

+ (void)compare:(NSMenuItem*)sender
{
	NSArray<NSString*>* pair = sender.representedObject;
	NSURL* url = compare::url(pair[0], pair[1]);
	if(!url)
		return;
	if(Handler)
		return Handler(@"compare", @[ url ]);
	Open(@[ url ], CompareApplicationURL(), @"Compare");
}
@end
