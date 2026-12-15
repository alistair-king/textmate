#import "AppController.h"
#import "CommandPaletteProjects.h"
#import "ProjectCreation.h"
#import "ProjectRegistry.h"
#import <DocumentWindow/WorktreeProject.h>
#import <OakAppKit/OakUIConstructionFunctions.h>
#import <scm/drivers/api.h>
#import <DocumentWindow/DocumentWindowController.h>
#import <kvdb/kvdb.h>
#import <document/OakDocument.h>

static NSString* const kUserDefaultsNewProjectParentKey = @"newProjectParentFolder";
static NSString* const kUserDefaultsNewProjectLayoutKey = @"newProjectLayout";

static NSString* GitExecutable ()
{
	std::string executable = scm::find_executable("git", "TM_GIT");
	return executable == NULL_STR ? nil : @(executable.c_str());
}

static void ShowError (NSString* message, NSString* detail)
{
	NSAlert* alert = [NSAlert new];
	alert.alertStyle      = NSAlertStyleWarning;
	alert.messageText     = message;
	alert.informativeText = detail ?: @"";
	[alert runModal];
}

// Saved window state (RecentProjects.db, keyed by folder) for folders at or
// below oldPath moves to newPath, paths inside it included.
static void MoveSavedWindowState (NSString* oldPath, NSString* newPath)
{
	NSString* appSupport = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"TextMate"];
	KVDB* db = [KVDB sharedDBUsingFile:@"RecentProjects.db" inDirectory:appSupport];
	for(NSDictionary* pair in db.allObjects)
	{
		NSString* key = pair[@"key"];
		if(![key isKindOfClass:NSString.class])
			continue;
		NSString* canonical = CommandPaletteCanonicalPath(key);
		if(![canonical isEqual:oldPath] && ![canonical hasPrefix:[oldPath stringByAppendingString:@"/"]])
			continue;
		[db removeValueForKey:key];
		[db setValue:ProjectCreationRewritePaths(pair[@"value"], oldPath, newPath) forKey:[newPath stringByAppendingString:[canonical substringFromIndex:oldPath.length]]];
	}
}

// A checkout in the worktrees layout makes its container a registered project.
static void RegisterContainerOf (NSString* checkout)
{
	if(NSString* container = WorktreeProjectContainer(checkout))
		[ProjectRegistry.sharedRegistry addContainer:container];
}

// Runs work on a worker thread behind a small progress window, then opens the
// returned folder as a project or reports the failure.
// `failed` may handle an error itself (returning YES) instead of the alert.
static void RunProjectTask (NSString* progressText, NSString* failureText, NSString* (^work)(NSError**), void (^succeeded)(NSString*) = nil, BOOL (^failed)(NSError*) = nil)
{
	NSProgressIndicator* spinner = [NSProgressIndicator new];
	spinner.style = NSProgressIndicatorStyleSpinning;
	spinner.controlSize = NSControlSizeSmall;
	[spinner startAnimation:nil];

	NSStackView* stack = [NSStackView stackViewWithViews:@[ spinner, OakCreateLabel(progressText) ]];
	stack.edgeInsets = NSEdgeInsetsMake(16, 20, 16, 20);

	NSPanel* panel = [[NSPanel alloc] initWithContentRect:NSZeroRect styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskUtilityWindow backing:NSBackingStoreBuffered defer:NO];
	panel.title = @"Project";
	panel.releasedWhenClosed = NO;
	panel.hidesOnDeactivate  = NO;
	panel.contentView = stack;
	[panel setContentSize:stack.fittingSize];
	[panel center];
	[panel orderFront:nil];

	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		NSError* error = nil;
		NSString* path = work(&error);
		dispatch_async(dispatch_get_main_queue(), ^{
			[spinner stopAnimation:nil];
			[panel close];
			if(path)
			{
				if(succeeded)
					succeeded(path);
				RegisterContainerOf(path);
				OakOpenDocuments(@[ path ]);
			}
			else if(!failed || !failed(error))
				ShowError(failureText, error.localizedDescription);
		});
	});
}

static NSTextField* CreateTextField (NSString* placeholder)
{
	NSTextField* field = [NSTextField textFieldWithString:@""];
	field.placeholderString = placeholder;
	[field.widthAnchor constraintEqualToConstant:320].active = YES;
	return field;
}

static NSView* CreateForm (NSArray<NSArray<NSView*>*>* rows)
{
	NSMutableArray* gridRows = [NSMutableArray array];
	for(NSArray<NSView*>* row in rows)
		[gridRows addObject:@[ OakCreateLabel((NSString*)row[0], nil, NSTextAlignmentRight), row[1] ]];
	NSGridView* grid = [NSGridView gridViewWithViews:gridRows];
	grid.rowAlignment = NSGridRowAlignmentFirstBaseline;
	grid.rowSpacing   = 8;
	[grid columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing;
	[grid layoutSubtreeIfNeeded];
	grid.frame = { NSZeroPoint, grid.fittingSize };
	return grid;
}

@interface NewProjectForm : NSObject <NSTextFieldDelegate>
@property (nonatomic) NSTextField*   nameField;
@property (nonatomic) NSTextField*   remoteField;
@property (nonatomic) NSPopUpButton* layoutPopUp;
@property (nonatomic) NSTextField*   locationLabel;
@property (nonatomic) NSURL*         location;
@property (nonatomic) NSView*        view;
@property (nonatomic) BOOL           nameEdited;
@end

@implementation NewProjectForm
- (instancetype)init
{
	if(self = [super init])
	{
		NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
		NSString* parent = [defaults stringForKey:kUserDefaultsNewProjectParentKey] ?: [NSHomeDirectory() stringByAppendingPathComponent:@"Development"];
		BOOL isDirectory = NO;
		if(![NSFileManager.defaultManager fileExistsAtPath:parent isDirectory:&isDirectory] || !isDirectory)
			parent = NSHomeDirectory();

		_nameField   = CreateTextField(@"Project name");
		_remoteField = CreateTextField(@"Optional — leave empty for a new repository");
		_nameField.delegate = _remoteField.delegate = self;

		_layoutPopUp = OakCreatePopUpButton();
		[_layoutPopUp addItemsWithTitles:@[ @"Worktrees — Name/branch/", @"Single checkout — Name/" ]];
		[_layoutPopUp selectItemAtIndex:[defaults integerForKey:kUserDefaultsNewProjectLayoutKey] == ProjectCreationLayoutPlain ? 1 : 0];

		_locationLabel = OakCreateLabel();
		NSButton* choose = OakCreateButton(@"Choose…");
		choose.target = self;
		choose.action = @selector(chooseLocation:);
		NSStackView* locationRow = [NSStackView stackViewWithViews:@[ _locationLabel, choose ]];
		[_locationLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
		[locationRow.widthAnchor constraintEqualToConstant:320].active = YES;
		self.location = [NSURL fileURLWithPath:parent isDirectory:YES];

		_view = CreateForm(@[
			@[ @"Name:",       _nameField     ],
			@[ @"Clone from:", _remoteField   ],
			@[ @"Layout:",     _layoutPopUp   ],
			@[ @"Location:",   locationRow    ],
		]);
	}
	return self;
}

- (void)setLocation:(NSURL*)url
{
	_location = url;
	_locationLabel.stringValue = url.path.stringByAbbreviatingWithTildeInPath;
}

- (ProjectCreationLayout)layout
{
	return _layoutPopUp.indexOfSelectedItem == 1 ? ProjectCreationLayoutPlain : ProjectCreationLayoutWorktrees;
}

- (void)controlTextDidChange:(NSNotification*)notification
{
	if(notification.object == _nameField)
		_nameEdited = _nameField.stringValue.length != 0;
	else if(notification.object == _remoteField && !_nameEdited)
		_nameField.stringValue = CommandPaletteRepositoryName(_remoteField.stringValue) ?: @"";
}

- (void)chooseLocation:(id)sender
{
	NSOpenPanel* panel = NSOpenPanel.openPanel;
	panel.canChooseFiles          = NO;
	panel.canChooseDirectories    = YES;
	panel.canCreateDirectories    = YES;
	panel.prompt                  = @"Choose";
	panel.message                 = @"Choose the folder new projects are created in.";
	panel.directoryURL            = _location;
	if([panel runModal] == NSModalResponseOK)
		self.location = panel.URL;
}
@end

@implementation AppController (Projects)
- (IBAction)newProject:(id)sender
{
	NSString* git = GitExecutable();
	if(!git)
		return ShowError(@"Git was not found.", @"Install Git or set TM_GIT to its location.");

	NewProjectForm* form = [NewProjectForm new];
	NSString* name;
	while(true)
	{
		NSAlert* alert = [NSAlert new];
		alert.messageText     = @"New Project";
		alert.informativeText = @"With Worktrees, the project folder holds one folder per branch, starting with the default branch. Single checkout puts the repository in the project folder itself.";
		alert.accessoryView   = form.view;
		[alert addButtonWithTitle:@"Create"];
		[alert addButtonWithTitle:@"Cancel"];
		[alert layout];
		alert.window.initialFirstResponder = form.nameField;
		if([alert runModal] != NSAlertFirstButtonReturn)
			return;

		name = [form.nameField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
		NSString* problem = ProjectCreationNameProblem(name);
		if(!problem && [NSFileManager.defaultManager fileExistsAtPath:[form.location.path stringByAppendingPathComponent:name]])
			problem = [NSString stringWithFormat:@"“%@” already exists in %@.", name, form.location.path.stringByAbbreviatingWithTildeInPath];
		if(!problem)
			break;
		ShowError(@"The project could not be created.", problem);
	}

	NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
	[defaults setObject:form.location.path forKey:kUserDefaultsNewProjectParentKey];
	[defaults setInteger:form.layout forKey:kUserDefaultsNewProjectLayoutKey];

	NSString* parent = form.location.path;
	NSString* remote = form.remoteField.stringValue;
	ProjectCreationLayout layout = form.layout;
	NSString* progress = remote.length ? [NSString stringWithFormat:@"Cloning “%@”…", name] : [NSString stringWithFormat:@"Creating “%@”…", name];
	RunProjectTask(progress, @"The project could not be created.", ^NSString*(NSError** error){
		return ProjectCreationCreate(parent, name, layout, remote, git, error);
	});
}

// The worktree to open for a project chosen as a whole: one with a window
// (the frontmost), else the most recently used, else the main checkout.
- (NSString*)worktreeToOpenInProject:(NSString*)container
{
	NSString* prefix = [container stringByAppendingString:@"/"];
	for(NSWindow* window in NSApp.orderedWindows)
	{
		if(![window.delegate isKindOfClass:DocumentWindowController.class]) continue;
		NSString* path = CommandPaletteCanonicalPath([(DocumentWindowController*)window.delegate projectPath]);
		if([path hasPrefix:prefix])
			return [container stringByAppendingPathComponent:[path substringFromIndex:prefix.length].pathComponents.firstObject];
	}
	NSString* appSupport = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"TextMate"];
	NSMutableDictionary* lastUsed = [NSMutableDictionary dictionary];
	for(NSDictionary* pair in [KVDB sharedDBUsingFile:@"RecentProjects.db" inDirectory:appSupport].allObjects)
	{
		NSDate* date = pair[@"value"][@"lastRecentlyUsed"];
		if([pair[@"key"] isKindOfClass:NSString.class] && [date isKindOfClass:NSDate.class])
			lastUsed[pair[@"key"]] = date;
	}
	return ProjectRegistryLastUsedWorktree(container, lastUsed);
}

- (IBAction)addProject:(id)sender
{
	NSOpenPanel* panel = NSOpenPanel.openPanel;
	panel.canChooseFiles       = NO;
	panel.canChooseDirectories = YES;
	panel.prompt               = @"Add";
	panel.message              = @"Choose a project folder: the folder holding the main checkout and its worktrees.";
	if([panel runModal] == NSModalResponseOK)
		[self addProjectForFolder:panel.URL.path];
}

// Registers the project the folder stands for (marking its layout in Git's
// config if neither the marker nor its name says so) and opens its last-used worktree.
- (void)addProjectForFolder:(NSString*)folder
{
	NSString* problem;
	NSString* plainClone;
	NSString* container = ProjectRegistryContainerForFolder(folder, &problem, &plainClone);
	if(!container && plainClone)
		return [self convertCloneToProject:plainClone];
	if(!container)
		return ShowError(@"The folder can't be added as a project.", problem);

	NSString* mainCheckout = ProjectRegistryMainCheckout(container);
	if(!WorktreeProjectContainer(mainCheckout))
	{
		NSString* git = GitExecutable();
		NSError* error;
		if(!git)
			return ShowError(@"Git was not found.", @"Install Git or set TM_GIT to its location.");
		if(!ProjectCreationMarkLayout(mainCheckout, git, &error))
			return ShowError(@"The folder can't be added as a project.", error.localizedDescription);
	}
	[ProjectRegistry.sharedRegistry addContainer:container];
	OakOpenDocuments(@[ [self worktreeToOpenInProject:container] ]);
}

// Offers to convert a plain clone into the worktrees layout and add it:
// clone/ becomes the project folder, the checkout clone/<branch>/. Refused
// while a window has the folder open; saved window state follows the move.
- (void)convertCloneToProject:(NSString*)clone
{
	NSString* git = GitExecutable();
	if(!git)
		return ShowError(@"Git was not found.", @"Install Git or set TM_GIT to its location.");
	clone = CommandPaletteCanonicalPath(clone);
	NSString* name = clone.lastPathComponent;
	NSString* prefix = [clone stringByAppendingString:@"/"];
	for(NSWindow* window in NSApp.windows)
	{
		if(![window.delegate isKindOfClass:DocumentWindowController.class]) continue;
		DocumentWindowController* controller = (DocumentWindowController*)window.delegate;
		NSMutableArray* paths = [NSMutableArray arrayWithObject:CommandPaletteCanonicalPath(controller.projectPath) ?: @""];
		for(OakDocument* document in controller.documents)
			if(document.path) [paths addObject:CommandPaletteCanonicalPath(document.path)];
		for(NSString* path in paths)
		{
			if([path isEqual:clone] || [path hasPrefix:prefix])
				return ShowError([NSString stringWithFormat:@"“%@” is open in TextMate.", name], [NSString stringWithFormat:@"Close the windows using %@ (“%@”), then add it again.", clone.stringByAbbreviatingWithTildeInPath, window.title]);
		}
	}

	NSAlert* alert = [NSAlert new];
	alert.messageText     = [NSString stringWithFormat:@"Convert “%@” into a project?", name];
	alert.informativeText = [NSString stringWithFormat:@"%@ is a plain clone. TextMate moves its checkout into a folder inside it named after its branch, so %@ becomes the project folder with room for worktrees beside the checkout, and repairs its existing worktrees. Nothing is committed, and uncommitted work moves with it.\n\nFirst close terminals and other apps working in it: their working directory moves too.", clone.stringByAbbreviatingWithTildeInPath, name];
	[alert addButtonWithTitle:@"Convert"];
	[alert addButtonWithTitle:@"Cancel"];
	if([alert runModal] != NSAlertFirstButtonReturn)
		return;

	RunProjectTask([NSString stringWithFormat:@"Converting “%@”…", name], [NSString stringWithFormat:@"“%@” could not be converted.", name], ^NSString*(NSError** error){
		return ProjectCreationConvertClone(clone, git, error);
	}, ^(NSString* checkout){
		MoveSavedWindowState(clone, CommandPaletteCanonicalPath(checkout));
	});
}

// Deletes a linked worktree's folder (git worktree remove; its branch stays)
// after checks: never the main checkout, never with unsaved changes in a
// window; uncommitted changes and open windows are named in the confirmation.
- (void)removeWorktree:(NSString*)worktree inProject:(NSString*)container
{
	NSString* git = GitExecutable();
	if(!git)
		return ShowError(@"Git was not found.", @"Install Git or set TM_GIT to its location.");
	worktree = CommandPaletteCanonicalPath(worktree);
	NSString* name = worktree.lastPathComponent;
	NSString* mainCheckout = CommandPaletteCanonicalPath(ProjectRegistryMainCheckout(container));
	if(!mainCheckout || [worktree isEqual:mainCheckout])
		return ShowError(@"The main checkout can't be removed.", @"The project's other worktrees depend on it.");

	NSString* prefix = [worktree stringByAppendingString:@"/"];
	BOOL (^inWorktree)(NSString*) = ^BOOL(NSString* path){
		path = CommandPaletteCanonicalPath(path);
		return path && ([path isEqual:worktree] || [path hasPrefix:prefix]);
	};
	NSMutableArray<DocumentWindowController*>* windows = [NSMutableArray array];
	for(NSWindow* window in NSApp.windows)
	{
		if(![window.delegate isKindOfClass:DocumentWindowController.class]) continue;
		DocumentWindowController* controller = (DocumentWindowController*)window.delegate;
		for(OakDocument* document in controller.documents)
		{
			if(document.isDocumentEdited && inWorktree(document.path))
				return ShowError([NSString stringWithFormat:@"“%@” has unsaved changes.", name], [NSString stringWithFormat:@"%@ is open with unsaved changes. Save or close it first.", document.displayName]);
		}
		if(inWorktree(controller.projectPath))
			[windows addObject:controller];
	}

	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		BOOL hasChanges = NO;
		NSError* error = nil;
		BOOL known = ProjectCreationWorktreeHasChanges(worktree, git, &hasChanges, &error);
		dispatch_async(dispatch_get_main_queue(), ^{
			if(!known)
				return ShowError([NSString stringWithFormat:@"“%@” can't be removed.", name], error.localizedDescription);

			NSMutableArray* details = [NSMutableArray arrayWithObject:[NSString stringWithFormat:@"%@ will be deleted. Its branch is kept.", worktree.stringByAbbreviatingWithTildeInPath]];
			if(hasChanges)
				[details addObject:@"It has uncommitted changes or untracked files, which will be lost."];
			if(windows.count)
				[details addObject:windows.count == 1 ? @"Its window will close, ending any terminals in it." : [NSString stringWithFormat:@"Its %lu windows will close, ending any terminals in them.", windows.count]];

			NSAlert* alert = [NSAlert new];
			alert.alertStyle      = hasChanges ? NSAlertStyleCritical : NSAlertStyleWarning;
			alert.messageText     = [NSString stringWithFormat:@"Remove the worktree “%@”?", name];
			alert.informativeText = [details componentsJoinedByString:@" "];
			[alert addButtonWithTitle:@"Remove"].hasDestructiveAction = YES;
			[alert addButtonWithTitle:@"Cancel"];
			if([alert runModal] != NSAlertFirstButtonReturn)
				return;

			for(DocumentWindowController* controller in windows)
				[controller close];
			dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
				NSError* error = nil;
				BOOL removed = ProjectCreationRemoveWorktree(mainCheckout, worktree, hasChanges, git, &error);
				dispatch_async(dispatch_get_main_queue(), ^{
					if(!removed)
						ShowError([NSString stringWithFormat:@"“%@” could not be removed.", name], error.localizedDescription);
				});
			});
		});
	});
}

- (void)newWorktreeForRepository:(NSString*)repositoryPath projectName:(NSString*)projectName
{
	NSString* git = GitExecutable();
	if(!git)
		return ShowError(@"Git was not found.", @"Install Git or set TM_GIT to its location.");

	NSTextField* branchField = CreateTextField(@"feature/my-change");
	NSView* form = CreateForm(@[ @[ @"Branch:", branchField ] ]);
	NSString* container = ProjectCreationWorktreeContainer(repositoryPath).stringByAbbreviatingWithTildeInPath;

	NSString* branch;
	while(true)
	{
		NSAlert* alert = [NSAlert new];
		alert.messageText     = [NSString stringWithFormat:@"New Worktree in “%@”", projectName];
		alert.informativeText = [NSString stringWithFormat:@"The branch is checked out in %@/, in a folder named after it. If it already has a worktree, that opens. A local branch is used; otherwise it’s fetched from origin if it’s there, or starts as a new branch from the main checkout’s current commit.", container];
		alert.accessoryView   = form;
		[alert addButtonWithTitle:@"Create"];
		[alert addButtonWithTitle:@"Cancel"];
		[alert layout];
		alert.window.initialFirstResponder = branchField;
		if([alert runModal] != NSAlertFirstButtonReturn)
			return;

		branch = [branchField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
		if(branch.length)
			break;
		ShowError(@"The worktree could not be created.", @"Enter a branch name.");
	}

	[self addWorktreeForBranch:branch inRepository:repositoryPath fetch:YES git:git];
}

// With origin unreachable, offers to go on without fetching: an origin
// branch fetched earlier is used, otherwise a new branch starts locally.
- (void)addWorktreeForBranch:(NSString*)branch inRepository:(NSString*)repositoryPath fetch:(BOOL)fetch git:(NSString*)git
{
	RunProjectTask([NSString stringWithFormat:@"Creating worktree “%@”…", branch], @"The worktree could not be created.", ^NSString*(NSError** error){
		return ProjectCreationAddWorktree(repositoryPath, branch, fetch, git, error);
	}, nil, ^BOOL(NSError* error){
		if(error.code != kProjectCreationOriginUnreachable)
			return NO;
		NSAlert* alert = [NSAlert new];
		alert.messageText     = @"origin couldn’t be reached.";
		alert.informativeText = [NSString stringWithFormat:@"%@\n\nWithout fetching, “%@” is used if it was fetched from origin before; otherwise it starts as a new branch from the main checkout’s current commit.", error.localizedDescription, branch];
		[alert addButtonWithTitle:@"Create Without Fetching"];
		[alert addButtonWithTitle:@"Cancel"];
		if([alert runModal] == NSAlertFirstButtonReturn)
			[self addWorktreeForBranch:branch inRepository:repositoryPath fetch:NO git:git];
		return YES;
	});
}

// ==================
// = Projects menu =
// ==================

// The frontmost document window's folder, canonical, or nil.
static NSString* FrontWindowFolder ()
{
	for(NSWindow* window in NSApp.orderedWindows)
	{
		if([window.delegate isKindOfClass:DocumentWindowController.class])
			return CommandPaletteCanonicalPath([(DocumentWindowController*)window.delegate projectPath]);
	}
	return nil;
}

- (NSString*)frontProject
{
	NSString* folder = FrontWindowFolder();
	return folder ? [ProjectRegistry.sharedRegistry containerOfPath:folder] : nil;
}

- (IBAction)newWorktree:(id)sender
{
	if(NSString* container = [self frontProject])
	{
		if(NSString* mainCheckout = ProjectRegistryMainCheckout(container))
			[self newWorktreeForRepository:mainCheckout projectName:container.lastPathComponent];
	}
}

// The front project's worktrees that belong to it (its main checkout and the
// folders beside it), main checkout first; nil with a menu message otherwise.
- (NSArray<NSDictionary*>*)frontProjectWorktrees:(NSString**)container message:(NSString**)message
{
	NSString* git = GitExecutable();
	*container = [self frontProject];
	NSString* mainCheckout = *container ? ProjectRegistryMainCheckout(*container) : nil;
	if(!git || !mainCheckout)
	{
		*message = !*container ? @"No Project in Front" : (git ? @"No Main Checkout" : @"Git Not Found");
		return nil;
	}
	NSError* error;
	NSArray* worktrees = ProjectCreationListWorktrees(mainCheckout, git, &error);
	if(!worktrees)
	{
		*message = @"Worktrees Unavailable";
		return nil;
	}
	NSString* canonicalContainer = CommandPaletteCanonicalPath(*container);
	NSMutableArray* res = [NSMutableArray array];
	for(NSDictionary* worktree in worktrees)
	{
		if([CommandPaletteCanonicalPath([worktree[@"path"] stringByDeletingLastPathComponent]) isEqual:canonicalContainer])
			[res addObject:worktree];
	}
	return res;
}

static NSMenuItem* WorktreeMenuItem (NSDictionary* worktree, SEL action, NSString* note)
{
	NSString* path   = worktree[@"path"];
	NSString* branch = worktree[@"branch"] ?: @"detached";
	NSString* title  = [branch isEqualToString:path.lastPathComponent] ? branch : [NSString stringWithFormat:@"%@ — %@", branch, path.lastPathComponent];
	NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:note ? [NSString stringWithFormat:@"%@ (%@)", title, note] : title action:note ? NULL : action keyEquivalent:@""];
	item.toolTip = path.stringByAbbreviatingWithTildeInPath;
	return item;
}

static void AddMenuMessage (NSMenu* menu, NSString* message)
{
	[menu addItemWithTitle:message action:NULL keyEquivalent:@""];
}

- (void)updateOpenWorktreeMenu:(NSMenu*)aMenu
{
	NSString* container;
	NSString* message;
	NSArray* worktrees = [self frontProjectWorktrees:&container message:&message];
	if(!worktrees)
		return AddMenuMessage(aMenu, message);

	NSString* front = FrontWindowFolder();
	for(NSDictionary* worktree in worktrees)
	{
		NSMenuItem* item = WorktreeMenuItem(worktree, @selector(openWorktreeFromMenu:), [worktree[@"missing"] boolValue] ? @"missing" : nil);
		item.target = self;
		item.representedObject = worktree[@"path"];
		NSString* path = CommandPaletteCanonicalPath(worktree[@"path"]);
		if(front && ([front isEqual:path] || [front hasPrefix:[path stringByAppendingString:@"/"]]))
			item.state = NSControlStateValueOn;
		[aMenu addItem:item];
	}
}

- (void)updateRemoveWorktreeMenu:(NSMenu*)aMenu
{
	NSString* container;
	NSString* message;
	NSArray* worktrees = [self frontProjectWorktrees:&container message:&message];
	if(!worktrees)
		return AddMenuMessage(aMenu, message);
	if(worktrees.count < 2)
		return AddMenuMessage(aMenu, @"No Other Worktrees");

	for(NSDictionary* worktree in [worktrees subarrayWithRange:NSMakeRange(1, worktrees.count - 1)]) // not the main checkout
	{
		NSString* note = [worktree[@"locked"] boolValue] ? @"locked" : ([worktree[@"missing"] boolValue] ? @"missing" : nil);
		NSMenuItem* item = WorktreeMenuItem(worktree, @selector(removeWorktreeFromMenu:), note);
		item.target = self;
		item.representedObject = @[ worktree[@"path"], container ];
		[aMenu addItem:item];
	}
}

- (void)openWorktreeFromMenu:(NSMenuItem*)sender
{
	OakOpenDocuments(@[ sender.representedObject ]);
}

- (void)removeWorktreeFromMenu:(NSMenuItem*)sender
{
	NSArray* pathAndContainer = sender.representedObject;
	[self removeWorktree:pathAndContainer[0] inProject:pathAndContainer[1]];
}
@end
