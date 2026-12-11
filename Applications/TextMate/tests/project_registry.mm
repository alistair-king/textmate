#import "../src/ProjectRegistry.h"
#import "../src/CommandPaletteProjects.h"

static int failures = 0;
#define CHECK(condition) do { if(!(condition)) { fprintf(stderr, "%s:%d: Assertion failed: %s\n", __FILE__, __LINE__, #condition); ++failures; } } while(0)

static void Git (NSString* executable, NSString* directory, NSArray* arguments)
{
	NSTask* task = [NSTask new];
	task.executableURL = [NSURL fileURLWithPath:executable];
	task.arguments = [@[@"-C", directory, @"-c", @"user.name=Test", @"-c", @"user.email=test@example.invalid", @"-c", @"commit.gpgsign=false", @"-c", @"core.hooksPath=/dev/null"] arrayByAddingObjectsFromArray:arguments];
	task.standardOutput = task.standardError = NSFileHandle.fileHandleWithNullDevice;
	[task launchAndReturnError:nil];
	[task waitUntilExit];
	if(task.terminationStatus != 0) { fprintf(stderr, "Fixture Git failed: %s\n", arguments.description.UTF8String); exit(1); }
}

// container/main with an initial commit, plus a linked worktree container/feature.
static NSString* MakeContainer (NSString* git, NSString* parent, NSString* name, NSString* remote, BOOL marked)
{
	NSString* container = [parent stringByAppendingPathComponent:name];
	NSString* main = [container stringByAppendingPathComponent:@"main"];
	[NSFileManager.defaultManager createDirectoryAtPath:main withIntermediateDirectories:YES attributes:nil error:nil];
	Git(git, main, @[ @"init", @"-q", @"-b", @"main" ]);
	Git(git, main, @[ @"commit", @"-q", @"--allow-empty", @"-m", @"initial" ]);
	if(remote) Git(git, main, @[ @"remote", @"add", @"origin", remote ]);
	if(marked) Git(git, main, @[ @"config", @"textmate.layout", @"worktrees" ]);
	Git(git, main, @[ @"worktree", @"add", @"-q", @"-b", @"feature", [container stringByAppendingPathComponent:@"feature"] ]);
	return CommandPaletteCanonicalPath(container);
}

int main (int argc, char const* argv[])
{
	@autoreleasepool {
		if(argc != 2) { fprintf(stderr, "Expected Git executable argument\n"); return 1; }
		NSString* git = @(argv[1]);
		NSFileManager* fm = NSFileManager.defaultManager;
		NSString* temporary = CommandPaletteCanonicalPath([NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]);
		NSString* parent = [temporary stringByAppendingPathComponent:@"Development"];
		[fm createDirectoryAtPath:parent withIntermediateDirectories:YES attributes:nil error:nil];
		NSString* file = [temporary stringByAppendingPathComponent:@"Projects.plist"];

		NSString* marked = MakeContainer(git, parent, @"marked", nil, YES);                           // textmate.layout = worktrees
		NSString* named  = MakeContainer(git, parent, @"widget", @"git@example.com:me/widget.git", NO); // container named after origin
		NSString* other  = MakeContainer(git, parent, @"elsewhere", @"https://example.com/x/thing.git", NO); // neither: not a layout
		NSString* plain  = [parent stringByAppendingPathComponent:@"plain"];                           // a plain clone
		[fm createDirectoryAtPath:plain withIntermediateDirectories:YES attributes:nil error:nil];
		Git(git, plain, @[ @"init", @"-q" ]);
		NSString* hidden = MakeContainer(git, parent, @"hidden", nil, YES);

		// The main checkout is the child holding .git as a folder.
		CHECK([ProjectRegistryMainCheckout(marked) isEqual:[marked stringByAppendingPathComponent:@"main"]]);
		CHECK(ProjectRegistryMainCheckout(temporary) == nil); // no child holds a .git folder

		// The one-time import registers recents already in the layout, from any
		// worktree or subfolder; a plain clone, an unmarked container and a
		// project hidden in the old popup are left out.
		NSString* subfolder = [named stringByAppendingPathComponent:@"feature/src"];
		[fm createDirectoryAtPath:subfolder withIntermediateDirectories:YES attributes:nil error:nil];
		ProjectRegistry* registry = [[ProjectRegistry alloc] initWithFile:file];
		CHECK(registry.projects.count == 0);
		[registry importOnceFromPaths:@[ [marked stringByAppendingPathComponent:@"main"], subfolder, [other stringByAppendingPathComponent:@"main"], plain, [hidden stringByAppendingPathComponent:@"feature"] ]
		       excludingMainCheckouts:[NSSet setWithObject:[hidden stringByAppendingPathComponent:@"main"]]];
		NSArray* paths = [registry.projects valueForKey:@"path"];
		CHECK([paths isEqual:(@[ marked, named ])]);
		CHECK([[registry.projects valueForKey:@"name"] isEqual:(@[ @"marked", @"widget" ])]);

		// Only once: a later import changes nothing, also after reloading the file.
		[registry removeContainer:named];
		registry = [[ProjectRegistry alloc] initWithFile:file];
		[registry importOnceFromPaths:@[ subfolder ] excludingMainCheckouts:[NSSet set]];
		CHECK([[registry.projects valueForKey:@"path"] isEqual:(@[ marked ])]);

		// Add, rename (sorted by display name), and persistence.
		[registry addContainer:named];
		[registry addContainer:[named stringByAppendingString:@"/"]]; // the same container
		CHECK(registry.projects.count == 2);
		[registry renameContainer:named to:@"  Alpha  "];
		registry = [[ProjectRegistry alloc] initWithFile:file];
		CHECK([[registry.projects valueForKey:@"name"] isEqual:(@[ @"Alpha", @"marked" ])]);
		CHECK([[registry.projects valueForKey:@"path"] isEqual:(@[ named, marked ])]);
		[registry renameContainer:named to:@""];
		CHECK([[registry.projects valueForKey:@"name"] isEqual:(@[ @"marked", @"widget" ])]);

		// containerOfPath: any folder inside a registered container, not a sibling with a common prefix.
		CHECK([[registry containerOfPath:subfolder] isEqual:named]);
		CHECK([[registry containerOfPath:named] isEqual:named]);
		CHECK([registry containerOfPath:[parent stringByAppendingPathComponent:@"widget-2"]] == nil);
		CHECK([registry containerOfPath:plain] == nil);

		// A missing container is left out until it is back.
		NSString* moved = [parent stringByAppendingPathComponent:@"away"];
		CHECK([fm moveItemAtPath:marked toPath:moved error:nil]);
		CHECK([[registry.projects valueForKey:@"path"] isEqual:(@[ named ])]);
		CHECK([[registry containerOfPath:[marked stringByAppendingPathComponent:@"main"]] isEqual:marked]);
		CHECK([fm moveItemAtPath:moved toPath:marked error:nil]);
		CHECK([[registry.projects valueForKey:@"path"] isEqual:(@[ marked, named ])]);

		// Removing unregisters only: the folders stay.
		[registry removeContainer:marked];
		CHECK([[registry.projects valueForKey:@"path"] isEqual:(@[ named ])]);
		CHECK([fm fileExistsAtPath:[marked stringByAppendingPathComponent:@"main/.git"]]);

		// Add Project: which folders stand for a project.
		NSString* problem = nil;
		CHECK([ProjectRegistryContainerForFolder(other, &problem) isEqual:other]); // one main checkout, unmarked: the user says so
		CHECK([ProjectRegistryContainerForFolder([marked stringByAppendingPathComponent:@"feature"], nil) isEqual:marked]);
		[fm createDirectoryAtPath:[marked stringByAppendingPathComponent:@"main/src"] withIntermediateDirectories:YES attributes:nil error:nil];
		CHECK([ProjectRegistryContainerForFolder([marked stringByAppendingPathComponent:@"main/src"], nil) isEqual:marked]);
		problem = nil;
		NSString* notAClone = nil;
		CHECK(ProjectRegistryContainerForFolder([other stringByAppendingPathComponent:@"main"], &problem, &notAClone) == nil); // unmarked layout: choose the container
		CHECK([problem containsString:@"not in a project folder"]);
		CHECK(notAClone == nil); // it has a worktree beside it: never offered for conversion
		problem = nil;
		NSString* clone = nil;
		CHECK(ProjectRegistryContainerForFolder(plain, &problem, &clone) == nil);
		CHECK([problem containsString:@"plain clone"]);
		CHECK([clone isEqual:plain]); // offered for conversion
		clone = nil;
		CHECK(ProjectRegistryContainerForFolder([named stringByAppendingPathComponent:@"feature"], nil, &clone) && clone == nil);
		[fm createDirectoryAtPath:[plain stringByAppendingPathComponent:@"src"] withIntermediateDirectories:YES attributes:nil error:nil];
		CHECK(ProjectRegistryContainerForFolder([plain stringByAppendingPathComponent:@"src"], nil, &clone) == nil && [clone isEqual:plain]);
		NSString* repositories = [temporary stringByAppendingPathComponent:@"repositories"];
		for(NSString* clone in @[ @"one", @"two" ])
		{
			[fm createDirectoryAtPath:[repositories stringByAppendingPathComponent:clone] withIntermediateDirectories:YES attributes:nil error:nil];
			Git(git, [repositories stringByAppendingPathComponent:clone], @[ @"init", @"-q" ]);
		}
		problem = nil;
		CHECK(ProjectRegistryContainerForFolder(repositories, &problem) == nil);
		CHECK([problem containsString:@"several repositories"]);
		problem = nil;
		CHECK(ProjectRegistryContainerForFolder(temporary, &problem) == nil);
		CHECK([problem containsString:@"no Git checkout"]);

		// Choosing a project opens its most recently used worktree that still exists.
		NSDate* now = NSDate.date;
		NSDictionary* lastUsed = @{
			[marked stringByAppendingPathComponent:@"main"]: [now dateByAddingTimeInterval:-30],
			[marked stringByAppendingPathComponent:@"feature/src"]: [now dateByAddingTimeInterval:-20], // a subfolder counts for its worktree
			[marked stringByAppendingPathComponent:@"removed"]: now,                                       // gone
			[named stringByAppendingPathComponent:@"main"]: now,                                           // another project
		};
		CHECK([ProjectRegistryLastUsedWorktree(marked, lastUsed) isEqual:[marked stringByAppendingPathComponent:@"feature"]]);
		CHECK([ProjectRegistryLastUsedWorktree(marked, @{}) isEqual:[marked stringByAppendingPathComponent:@"main"]]);

		[fm removeItemAtPath:temporary error:nil];
		if(failures == 0) printf("project-registry: all checks passed\n");
		return failures ? 1 : 0;
	}
}
