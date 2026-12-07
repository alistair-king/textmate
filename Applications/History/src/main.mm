#import <Cocoa/Cocoa.h>
#import "HistoryWindowController.h"
#import "git_repository.h"
#import "history_url.h"
#import "../../Compare/src/compare_syntax.h"
#import "../../Compare/src/compare_menu.h"
#import <mach-o/dyld.h>
#import <OakSystem/application.h>
#import <Preferences/Keys.h>
#import <scm/drivers/api.h>
#import <settings/settings.h>
#import <io/path.h>
#import <ns/ns.h>
#import <oak/oak.h>

static NSString* GitExecutable;

@interface HistoryAppController : NSObject <NSApplicationDelegate>
@end

@implementation HistoryAppController
{
	NSMutableArray<HistoryWindowController*>* _controllers;
	BOOL _receivedRequest;
}

- (instancetype)init
{
	if(self = [super init])
		_controllers = [NSMutableArray array];
	return self;
}

- (void)applicationWillFinishLaunching:(NSNotification*)notification
{
	[self createMenu];
	[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(windowWillClose:) name:NSWindowWillCloseNotification object:nil];
}

// Opened by itself or by tm-history without a request: ask for a repository.
- (void)applicationDidFinishLaunching:(NSNotification*)notification
{
	if(![notification.userInfo[NSApplicationLaunchIsDefaultLaunchKey] boolValue])
		return; // launched to open a request
	dispatch_async(dispatch_get_main_queue(), ^{
		if(!_receivedRequest && !_controllers.count)
			[self openDocument:self];
	});
}

- (BOOL)applicationShouldHandleReopen:(NSApplication*)sender hasVisibleWindows:(BOOL)visible
{
	if(!visible)
		[self openDocument:self];
	return YES;
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication*)sender
{
	return YES;
}

- (BOOL)applicationSupportsSecureRestorableState:(NSApplication*)app
{
	return YES;
}

- (IBAction)openDocument:(id)sender
{
	NSOpenPanel* panel = [NSOpenPanel openPanel];
	panel.canChooseFiles          = NO;
	panel.canChooseDirectories    = YES;
	panel.allowsMultipleSelection = NO;
	panel.message                 = @"Choose a folder in a Git repository or worktree.";
	panel.prompt                  = @"Show History";
	if([panel runModal] == NSModalResponseOK && panel.URL.path)
		[self openRepositoryAtPath:panel.URL.path];
	else if(!_controllers.count)
		[NSApp terminate:self];
}

- (void)application:(NSApplication*)application openURLs:(NSArray<NSURL*>*)urls
{
	_receivedRequest = YES;
	for(NSURL* url in urls)
	{
		if(NSString* path = history::parse(url))
				[self openRepositoryAtPath:path.stringByStandardizingPath];
		else	NSLog(@"History: ignoring malformed request %@", url);
	}
}

- (void)openRepositoryAtPath:(NSString*)path
{
	history::repository_t repository;
	if(!history::resolve_repository(GitExecutable, path, &repository))
	{
		NSAlert* alert = [NSAlert new];
		alert.messageText     = @"This isn’t a Git repository.";
		alert.informativeText = GitExecutable
			? [NSString stringWithFormat:@"“%@” is not in a Git repository or worktree.", path.stringByAbbreviatingWithTildeInPath]
			: @"Git was not found. Install it, or set TM_GIT in TextMate’s settings to its location.";
		[alert runModal];
		if(!_controllers.count)
			[NSApp terminate:self];
		return;
	}

	for(HistoryWindowController* controller in _controllers)
	{
		if([controller.commonDir isEqualToString:repository.commonDir])
			return [controller showWindow:self];
	}

	HistoryWindowController* controller = [[HistoryWindowController alloc] initWithGit:GitExecutable commonDir:repository.commonDir name:repository.name worktree:repository.worktree];
	[_controllers addObject:controller];
	if(NSWindow* previous = NSApp.keyWindow)
		[controller.window setFrameTopLeftPoint:[controller.window cascadeTopLeftFromPoint:NSMakePoint(NSMinX(previous.frame), NSMaxY(previous.frame))]];
	[controller showWindow:self];
}

- (void)windowWillClose:(NSNotification*)notification
{
	for(HistoryWindowController* controller in [_controllers copy])
	{
		if(controller.window == notification.object)
		{
			dispatch_async(dispatch_get_main_queue(), ^{
				[_controllers removeObject:controller];
			});
		}
	}
}

- (void)createMenu
{
	NSMenu* menu = [NSMenu new];

	NSMenuItem* app = [NSMenuItem new];
	app.submenu = [NSMenu new];
	[app.submenu addItemWithTitle:@"Hide History" action:@selector(hide:) keyEquivalent:@"h"];
	[app.submenu addItem:NSMenuItem.separatorItem];
	[app.submenu addItemWithTitle:@"Quit History" action:@selector(terminate:) keyEquivalent:@"q"];
	[menu addItem:app];

	NSMenuItem* file = [NSMenuItem new];
	file.submenu = [[NSMenu alloc] initWithTitle:@"File"];
	[file.submenu addItemWithTitle:@"Open Repository…" action:@selector(openDocument:) keyEquivalent:@"o"];
	[file.submenu addItemWithTitle:@"Close Window" action:@selector(performClose:) keyEquivalent:@"w"];
	[menu addItem:file];

	NSMenuItem* edit = [NSMenuItem new];
	edit.submenu = [[NSMenu alloc] initWithTitle:@"Edit"];
	[edit.submenu addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
	[edit.submenu addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
	[edit.submenu addItem:NSMenuItem.separatorItem];
	NSMenuItem* find = [edit.submenu addItemWithTitle:@"Find" action:NULL keyEquivalent:@""];
	find.submenu = compare::find_menu(); // the shown file's find bar, or the commit search (HistoryWindowController)
	[menu addItem:edit];

	NSMenuItem* window = [NSMenuItem new];
	window.submenu = [[NSMenu alloc] initWithTitle:@"Window"];
	[window.submenu addItemWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
	[window.submenu addItemWithTitle:@"Zoom" action:@selector(performZoom:) keyEquivalent:@""];
	[menu addItem:window];

	NSApp.mainMenu = menu;
	NSApp.windowsMenu = window.submenu;
}
@end

int main (int argc, char const* argv[])
{
	@autoreleasepool
	{
		// Share TextMate’s support folder, settings and preferences, as Compare
		// does, so Git is found the same way TextMate finds it (TM_GIT).
		oak::application_t application(argc, argv);
		oak::application_t::set_name("TextMate");
		uint32_t length = 0;
		_NSGetExecutablePath(nullptr, &length);
		std::vector<char> executablePath(length);
		_NSGetExecutablePath(executablePath.data(), &length);
		NSString* executable = to_ns(path::resolve(executablePath.data()));
		NSBundle* bundle = [NSBundle bundleWithPath:executable.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent];
		NSBundle* containingBundle = [NSBundle bundleWithPath:bundle.bundlePath.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent];
		if([containingBundle.bundleIdentifier hasPrefix:@"com.macromates.TextMate"])
			bundle = containingBundle;
		if(bundle.bundleIdentifier)
			oak::application_t::set_path(to_s(bundle.bundlePath));
		else
			bundle = NSBundle.mainBundle;
		if(bundle.bundleIdentifier && ![bundle.bundleIdentifier isEqualToString:NSBundle.mainBundle.bundleIdentifier])
			[NSUserDefaults.standardUserDefaults addSuiteNamed:bundle.bundleIdentifier];
		RegisterDefaults();
		settings_t::set_global_settings_path(oak::application_t::support("Global.tmProperties"));
		if(NSString* defaults = [bundle pathForResource:@"Default" ofType:@"tmProperties"])
			settings_t::set_default_settings_path(to_s(defaults));

		// Used by the history-launch test: reaching this point means dyld loaded
		// every library under the app's real signature and entitlements.
		if(argc == 2 && strcmp(argv[1], "--check-launch") == 0)
		{
			fprintf(stdout, "History launched\n");
			return 0;
		}

		// The bundle catalogue (grammars, themes) for highlighting a commit's files, as Compare does.
		compare::load_bundle_index();

		std::string git = scm::find_executable("git", "TM_GIT");
		GitExecutable = git == NULL_STR ? nil : to_ns(git);

		[NSApplication sharedApplication];
		[NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
		HistoryAppController* controller = [HistoryAppController new];
		NSApp.delegate = controller;
		[NSApp run];
	}
	return 0;
}
