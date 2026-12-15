#import "../src/ProjectCreation.h"
#import "../src/CommandPaletteProjects.h"

static void Check(BOOL condition, NSString* message)
{
	if(!condition) { fprintf(stderr, "%s\n", message.UTF8String); exit(1); }
}

static NSString* Git(NSString* executable, NSString* directory, NSArray* arguments)
{
	NSPipe* pipe = [NSPipe pipe];
	NSTask* task = [NSTask new];
	task.executableURL = [NSURL fileURLWithPath:executable];
	task.arguments = [@[@"-C", directory, @"-c", @"user.name=Test", @"-c", @"user.email=test@example.invalid", @"-c", @"commit.gpgsign=false", @"-c", @"core.hooksPath=/dev/null"] arrayByAddingObjectsFromArray:arguments];
	task.standardOutput = pipe;
	task.standardError = NSFileHandle.fileHandleWithNullDevice;
	Check([task launchAndReturnError:nil], @"Could not run fixture Git");
	NSData* data = [pipe.fileHandleForReading readDataToEndOfFile];
	[task waitUntilExit];
	Check(task.terminationStatus == 0, [@"Fixture Git failed: " stringByAppendingString:arguments.description]);
	return [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

// Whether a Git command succeeds (for expected failures, which Git() treats as fatal).
static BOOL RunsQuietly(NSString* executable, NSString* directory, NSArray* arguments)
{
	NSTask* task = [NSTask new];
	task.executableURL = [NSURL fileURLWithPath:executable];
	task.arguments = [@[@"-C", directory] arrayByAddingObjectsFromArray:arguments];
	task.standardOutput = task.standardError = NSFileHandle.fileHandleWithNullDevice;
	Check([task launchAndReturnError:nil], @"Could not run fixture Git");
	[task waitUntilExit];
	return task.terminationStatus == 0;
}

static NSString* RealPath(NSString* path)
{
	char buffer[PATH_MAX];
	return realpath(path.fileSystemRepresentation, buffer) ? @(buffer) : path;
}

static NSArray* Contents(NSString* directory)
{
	return [[NSFileManager.defaultManager contentsOfDirectoryAtPath:directory error:nil] sortedArrayUsingSelector:@selector(compare:)];
}

int main(int argc, char const* argv[])
{
	@autoreleasepool {
		Check(argc == 2, @"Expected Git executable argument");
		NSString* git = @(argv[1]);
		NSFileManager* fm = NSFileManager.defaultManager;
		NSString* temporary = CommandPaletteCanonicalPath([NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]);
		NSString* parent = [temporary stringByAppendingPathComponent:@"Development"];
		[fm createDirectoryAtPath:parent withIntermediateDirectories:YES attributes:nil error:nil];

		// A remote whose default branch is "trunk", with an extra "topic" branch.
		NSString* source = [temporary stringByAppendingPathComponent:@"source"];
		[fm createDirectoryAtPath:source withIntermediateDirectories:YES attributes:nil error:nil];
		Git(git, source, @[@"init", @"-b", @"trunk"]);
		Git(git, source, @[@"commit", @"--allow-empty", @"-m", @"Initial"]);
		Git(git, source, @[@"branch", @"topic"]);

		Check([ProjectCreationNameProblem(@"") length] > 0, @"Empty names are rejected");
		Check([ProjectCreationNameProblem(@"a/b") length] > 0, @"Names with slashes are rejected");
		Check([ProjectCreationNameProblem(@".hidden") length] > 0, @"Hidden names are rejected");
		Check(ProjectCreationNameProblem(@"My Project") == nil, @"Ordinary names are accepted");
		Check([ProjectCreationBranchDirectoryName(@"feature/a/b") isEqual:@"feature-a-b"], @"Branch folders flatten slashes");

		// Worktrees layout from a clone: Name/<default branch>/, marked in config.
		NSError* error = nil;
		NSString* project = [parent stringByAppendingPathComponent:@"proj"];
		NSString* main = ProjectCreationCreate(parent, @"proj", ProjectCreationLayoutWorktrees, source, git, &error);
		Check([main isEqual:[project stringByAppendingPathComponent:@"trunk"]], [@"Clone is checked out under its default branch: " stringByAppendingString:main ?: error.localizedDescription]);
		Check([Contents(project) isEqual:@[@"trunk"]], @"No temporary folder is left in the project folder");
		Check([Git(git, main, @[@"config", @"textmate.layout"]) isEqual:@"worktrees"], @"Worktrees layout is recorded in the repository");
		NSDictionary* metadata = CommandPaletteWorktreeForPath(CommandPaletteWorktrees(@[main], git), main);
		Check(CommandPaletteUsesWorktreeLayout(metadata), @"Discovery recognises the created layout");
		Check([ProjectCreationImportPath(project) isEqual:main], @"Importing the project folder opens its main checkout");
		Check([ProjectCreationImportPath(main) isEqual:main], @"Importing a checkout opens it");

		// New worktrees go beside the main checkout.
		NSString* feature = ProjectCreationAddWorktree(main, @"feature/x", YES, git, &error);
		Check([feature isEqual:[project stringByAppendingPathComponent:@"feature-x"]], [@"New branch worktree: " stringByAppendingString:feature ?: error.localizedDescription]);
		Check([Git(git, feature, @[@"rev-parse", @"--abbrev-ref", @"HEAD"]) isEqual:@"feature/x"], @"New branch is checked out");
		Check([Git(git, feature, @[@"rev-parse", @"HEAD"]) isEqual:Git(git, main, @[@"rev-parse", @"HEAD"])], @"New branch starts at the main checkout");
		NSString* topic = ProjectCreationAddWorktree(main, @"topic", YES, git, &error);
		Check(topic != nil, [@"Remote branch worktree: " stringByAppendingString:error.localizedDescription ?: @""]);
		Check([Git(git, topic, @[@"rev-parse", @"--abbrev-ref", @"@{upstream}"]) isEqual:@"origin/topic"], @"Remote branches are tracked");
		Check([ProjectCreationImportPath(project) isEqual:main], @"Linked worktrees do not confuse importing");
		error = nil;
		NSString* again = ProjectCreationAddWorktree(main, @"feature/x", YES, git, &error);
		Check([RealPath(again) isEqual:RealPath(feature)], @"A branch that already has a worktree returns it");
		error = nil;
		Check(ProjectCreationAddWorktree(main, @"bad..name", YES, git, &error) == nil && error, @"Invalid branch names are rejected");
		Check(ProjectCreationAddWorktree(main, @"-f", YES, git, nil) == nil, @"Branch names cannot be options");

		// Converting a plain clone: clone/ becomes clone/<branch>/, its worktrees
		// (beside it, and nested inside it) still work, untracked files move too.
		NSString* clone = [parent stringByAppendingPathComponent:@"conv"];
		[fm createDirectoryAtPath:clone withIntermediateDirectories:YES attributes:nil error:nil];
		Git(git, clone, @[@"init", @"-q", @"-b", @"main"]);
		Git(git, clone, @[@"commit", @"-q", @"--allow-empty", @"-m", @"initial"]);
		NSString* beside = [parent stringByAppendingPathComponent:@"conv-feature"];
		Git(git, clone, @[@"worktree", @"add", @"-q", @"-b", @"feature", beside]);
		Git(git, clone, @[@"worktree", @"add", @"-q", @"-b", @"nested", [clone stringByAppendingPathComponent:@".worktrees/nested"]]);
		[@"keep" writeToFile:[clone stringByAppendingPathComponent:@"untracked.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
		error = nil;
		NSString* converted = ProjectCreationConvertClone(clone, git, &error);
		Check([converted isEqual:[RealPath(clone) stringByAppendingPathComponent:@"main"]], [@"Conversion: " stringByAppendingString:converted ?: error.localizedDescription]);
		Check([Contents(clone) isEqual:@[ @"main" ]], @"The project folder holds only the checkout");
		Check([fm fileExistsAtPath:[converted stringByAppendingPathComponent:@"untracked.txt"]], @"Untracked files move with the checkout");
		Check([Git(git, converted, @[@"config", @"textmate.layout"]) isEqual:@"worktrees"], @"The layout is marked");
		Check([Git(git, beside, @[@"rev-parse", @"--abbrev-ref", @"HEAD"]) isEqual:@"feature"], @"A worktree beside the clone still works");
		Check([Git(git, beside, @[@"rev-parse", @"--path-format=absolute", @"--git-common-dir"]) isEqual:[converted stringByAppendingPathComponent:@".git"]], @"It points at the moved repository");
		Check([Git(git, [converted stringByAppendingPathComponent:@".worktrees/nested"], @[@"rev-parse", @"--abbrev-ref", @"HEAD"]) isEqual:@"nested"], @"A worktree nested in the clone moves with it and still works");
		Check([Git(git, converted, @[@"worktree", @"list", @"--porcelain"]) containsString:[@"worktree " stringByAppendingString:[converted stringByAppendingPathComponent:@".worktrees/nested"]]], @"Git knows the nested worktree's new place");

		// A failure part-way (the config can't be written) undoes every step.
		NSString* locked = [parent stringByAppendingPathComponent:@"locked"];
		[fm createDirectoryAtPath:locked withIntermediateDirectories:YES attributes:nil error:nil];
		Git(git, locked, @[@"init", @"-q", @"-b", @"main"]);
		Git(git, locked, @[@"commit", @"-q", @"--allow-empty", @"-m", @"initial"]);
		NSString* lockedFeature = [parent stringByAppendingPathComponent:@"locked-feature"];
		Git(git, locked, @[@"worktree", @"add", @"-q", @"-b", @"feature", lockedFeature]);
		[@"" writeToFile:[locked stringByAppendingPathComponent:@".git/config.lock"] atomically:NO encoding:NSUTF8StringEncoding error:nil];
		NSArray* before = Contents(parent);
		error = nil;
		Check(ProjectCreationConvertClone(locked, git, &error) == nil && error, @"A failing conversion reports it");
		Check([Contents(parent) isEqual:before], @"Nothing is left behind");
		Check([fm fileExistsAtPath:[locked stringByAppendingPathComponent:@".git/HEAD"]], @"The clone is back where it was");
		Check([Git(git, lockedFeature, @[@"rev-parse", @"--path-format=absolute", @"--git-common-dir"]) isEqual:[RealPath(locked) stringByAppendingPathComponent:@".git"]], @"Its worktree points at it again");
		[fm removeItemAtPath:[locked stringByAppendingPathComponent:@".git/config.lock"] error:nil];

		// Refused: a linked worktree, a detached HEAD.
		error = nil;
		Check(ProjectCreationConvertClone(lockedFeature, git, &error) == nil && [error.localizedDescription containsString:@"main checkout"], @"A linked worktree is not converted");
		Git(git, locked, @[@"checkout", @"-q", @"--detach"]);
		error = nil;
		Check(ProjectCreationConvertClone(locked, git, &error) == nil && [error.localizedDescription containsString:@"no branch"], @"A detached HEAD is refused");
		Check([Contents(parent) isEqual:before], @"Refusals change nothing");

		// Saved window state follows the move.
		NSDictionary* state = @{ @"projectPath": clone, @"documents": @[ @{ @"path": [clone stringByAppendingPathComponent:@"a.txt"] }, @{ @"path": @"/elsewhere/b.txt" } ],
			@"fileBrowserURL": [NSURL fileURLWithPath:[clone stringByAppendingPathComponent:@"src"] isDirectory:YES].absoluteString, @"sibling": [clone stringByAppendingString:@"-feature/x"] };
		NSDictionary* rewritten = ProjectCreationRewritePaths(state, clone, converted);
		Check([rewritten[@"projectPath"] isEqual:converted], @"The project path is rewritten");
		Check([rewritten[@"documents"][0][@"path"] isEqual:[converted stringByAppendingPathComponent:@"a.txt"]] && [rewritten[@"documents"][1][@"path"] isEqual:@"/elsewhere/b.txt"], @"Document paths below it are rewritten, others kept");
		Check([rewritten[@"fileBrowserURL"] isEqual:[NSURL fileURLWithPath:[converted stringByAppendingPathComponent:@"src"] isDirectory:YES].absoluteString], @"File URLs are rewritten");
		Check([rewritten[@"sibling"] isEqual:state[@"sibling"]], @"A folder sharing the name's prefix is kept");

		// Fetching from origin. A branch pushed after the clone is found and
		// tracked; origin's fetch configuration is widened when narrowed.
		NSString* fetchMain = ProjectCreationCreate(parent, @"fetching", ProjectCreationLayoutWorktrees, source, git, &error);
		Check(fetchMain != nil, [@"Fetch fixture: " stringByAppendingString:error.localizedDescription ?: @""]);
		Git(git, source, @[@"branch", @"later"]);
		Check(!RunsQuietly(git, fetchMain, @[@"rev-parse", @"--verify", @"--quiet", @"refs/remotes/origin/later"]), @"The fixture's branch isn't fetched yet");
		NSString* later = ProjectCreationAddWorktree(fetchMain, @"later", YES, git, &error);
		Check(later != nil, [@"Pushed-later branch: " stringByAppendingString:error.localizedDescription ?: @""]);
		Check([Git(git, later, @[@"rev-parse", @"--abbrev-ref", @"@{upstream}"]) isEqual:@"origin/later"], @"A branch fetched from origin is tracked");

		Git(git, fetchMain, @[@"config", @"--replace-all", @"remote.origin.fetch", @"+refs/heads/trunk:refs/remotes/origin/trunk"]);
		Git(git, source, @[@"branch", @"narrow"]);
		NSString* narrow = ProjectCreationAddWorktree(fetchMain, @"narrow", YES, git, &error);
		Check([Git(git, narrow, @[@"rev-parse", @"--abbrev-ref", @"@{upstream}"]) isEqual:@"origin/narrow"], @"A single-branch clone can track a fetched branch");
		Check([Git(git, fetchMain, @[@"config", @"--get-all", @"remote.origin.fetch"]) containsString:@"refs/heads/narrow:refs/remotes/origin/narrow"], @"Its fetch configuration gains the branch");

		Git(git, fetchMain, @[@"config", @"--add", @"remote.origin.fetch", @"^refs/heads/private/*"]);
		Git(git, source, @[@"branch", @"private/x"]);
		error = nil;
		Check(ProjectCreationAddWorktree(fetchMain, @"private/x", YES, git, &error) == nil && [error.localizedDescription containsString:@"excludes"], @"A branch excluded by a negative refspec is refused");

		NSString* fresh2 = ProjectCreationAddWorktree(fetchMain, @"brand-new", YES, git, &error);
		Check(fresh2 && !RunsQuietly(git, fresh2, @[@"rev-parse", @"--abbrev-ref", @"@{upstream}"]), @"A branch origin doesn't have starts locally, untracked");

		// An unreachable origin is reported, never turned into a new branch;
		// without fetching, the branch starts locally.
		Git(git, fetchMain, @[@"remote", @"set-url", @"origin", [temporary stringByAppendingPathComponent:@"gone"]]);
		error = nil;
		Check(ProjectCreationAddWorktree(fetchMain, @"offline", YES, git, &error) == nil && error.code == kProjectCreationOriginUnreachable, @"An unreachable origin is an error");
		Check(![fm fileExistsAtPath:[fetchMain.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"offline"]], @"Nothing is created when origin is unreachable");
		Check(!RunsQuietly(git, fetchMain, @[@"rev-parse", @"--verify", @"--quiet", @"refs/heads/offline"]), @"No branch is created when origin is unreachable");
		Check(ProjectCreationAddWorktree(fetchMain, @"offline", NO, git, &error) != nil, @"Without fetching, the branch starts locally");

		// Listing: main checkout first, branches, detached, locked and missing.
		Git(git, fetchMain, @[@"worktree", @"add", @"--detach", [fetchMain.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"detached"], @"HEAD"]);
		Git(git, fetchMain, @[@"worktree", @"lock", later]);
		[fm removeItemAtPath:narrow error:nil];
		NSArray* listed = ProjectCreationListWorktrees(fetchMain, git, &error);
		NSMutableDictionary* byName = [NSMutableDictionary dictionary];
		for(NSDictionary* worktree in listed)
			byName[[worktree[@"path"] lastPathComponent]] = worktree;
		Check(listed.count == 6 && [[listed[0][@"path"] lastPathComponent] isEqual:@"trunk"] && [listed[0][@"branch"] isEqual:@"trunk"], @"The main checkout is listed first with its branch");
		Check(byName[@"detached"] && byName[@"detached"][@"branch"] == nil, @"A detached worktree has no branch");
		Check([byName[@"later"][@"locked"] boolValue] && ![byName[@"later"][@"missing"] boolValue], @"A locked worktree is marked locked");
		Check([byName[@"narrow"][@"missing"] boolValue], @"A deleted worktree is marked missing");

		// A locked worktree whose folder is gone is missing (Git doesn't mark it
		// prunable), and New Worktree reports it rather than returning it.
		[fm moveItemAtPath:later toPath:[later stringByAppendingString:@"-away"] error:nil];
		for(NSDictionary* worktree in ProjectCreationListWorktrees(fetchMain, git, &error))
		{
			if([[worktree[@"path"] lastPathComponent] isEqual:@"later"])
				Check([worktree[@"locked"] boolValue] && [worktree[@"missing"] boolValue], @"A locked worktree whose folder is gone is missing");
		}
		error = nil;
		Check(ProjectCreationAddWorktree(fetchMain, @"later", YES, git, &error) == nil && [error.localizedDescription containsString:@"missing"], @"A branch whose worktree is missing is reported, not returned");
		error = nil;
		Check(ProjectCreationAddWorktree(fetchMain, @"narrow", YES, git, &error) == nil && [error.localizedDescription containsString:@"missing"], @"Also when the missing worktree isn't locked");
		[fm moveItemAtPath:[later stringByAppendingString:@"-away"] toPath:later error:nil];
		Git(git, fetchMain, @[@"worktree", @"unlock", later]);

		// Single checkout layout from git init.
		NSString* plain = ProjectCreationCreate(parent, @"plain", ProjectCreationLayoutPlain, @"", git, &error);
		Check([plain isEqual:[parent stringByAppendingPathComponent:@"plain"]], [@"Plain project is the repository: " stringByAppendingString:plain ?: error.localizedDescription]);
		Check([fm fileExistsAtPath:[plain stringByAppendingPathComponent:@".git"]], @"Plain project is initialised");
		Check(!CommandPaletteUsesWorktreeLayout(CommandPaletteWorktreeForPath(CommandPaletteWorktrees(@[plain], git), plain)), @"Plain projects do not offer worktrees");

		// Worktrees layout from git init uses whatever default branch Git chose.
		NSString* fresh = ProjectCreationCreate(parent, @"fresh", ProjectCreationLayoutWorktrees, nil, git, &error);
		Check([fresh.stringByDeletingLastPathComponent isEqual:[parent stringByAppendingPathComponent:@"fresh"]], [@"New repository is nested in its project folder: " stringByAppendingString:fresh ?: error.localizedDescription]);
		Check([fresh.lastPathComponent isEqual:ProjectCreationBranchDirectoryName(Git(git, fresh, @[@"symbolic-ref", @"--short", @"HEAD"]))], @"New repository folder is named after its branch");

		// Failures leave nothing behind and never touch existing folders.
		error = nil;
		Check(ProjectCreationCreate(parent, @"proj", ProjectCreationLayoutPlain, @"", git, &error) == nil && error, @"Existing projects are not overwritten");
		Check([Contents(project) isEqual:(@[@"feature-x", @"topic", @"trunk"])], @"Existing project is untouched");

		// Removing a worktree: refused with changes unless forced, and when
		// locked; the branch is kept.
		BOOL hasChanges = YES;
		Check(ProjectCreationWorktreeHasChanges(topic, git, &hasChanges, &error) && !hasChanges, @"A fresh worktree has no changes");
		[@"scratch" writeToFile:[topic stringByAppendingPathComponent:@"untracked.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
		Check(ProjectCreationWorktreeHasChanges(topic, git, &hasChanges, &error) && hasChanges, @"An untracked file counts as a change");
		error = nil;
		Check(!ProjectCreationRemoveWorktree(main, topic, NO, git, &error) && error && [fm fileExistsAtPath:topic], @"Git refuses to remove a worktree with changes");
		Check(ProjectCreationRemoveWorktree(main, topic, YES, git, &error) && ![fm fileExistsAtPath:topic], [@"Forced removal: " stringByAppendingString:error.localizedDescription ?: @""]);
		Check([Git(git, main, @[@"rev-parse", @"--abbrev-ref", @"topic"]) isEqual:@"topic"], @"The removed worktree's branch is kept");
		Git(git, main, @[@"worktree", @"lock", feature]);
		error = nil;
		Check(!ProjectCreationRemoveWorktree(main, feature, YES, git, &error) && error && [fm fileExistsAtPath:feature], @"A locked worktree is not removed");
		Git(git, main, @[@"worktree", @"unlock", feature]);
		Check(ProjectCreationRemoveWorktree(main, feature, NO, git, &error) && ![fm fileExistsAtPath:feature], @"A clean worktree is removed");
		error = nil;
		Check(!ProjectCreationWorktreeHasChanges(feature, git, &hasChanges, &error) && error, @"A missing worktree's status is an error");

		error = nil;
		Check(ProjectCreationCreate(parent, @"broken", ProjectCreationLayoutWorktrees, [temporary stringByAppendingPathComponent:@"missing"], git, &error) == nil && error.localizedDescription.length, @"Failed clones report Git's error");
		Check(![fm fileExistsAtPath:[parent stringByAppendingPathComponent:@"broken"]], @"Failed clones are cleaned up");
		Check(ProjectCreationCreate([temporary stringByAppendingPathComponent:@"nowhere"], @"x", ProjectCreationLayoutPlain, @"", git, nil) == nil, @"A missing location is reported");

		// A lone repository in an ordinary folder is not a worktree container.
		NSString* vendor = [temporary stringByAppendingPathComponent:@"vendor"];
		NSString* library = [vendor stringByAppendingPathComponent:@"library"];
		[fm createDirectoryAtPath:library withIntermediateDirectories:YES attributes:nil error:nil];
		Git(git, library, @[@"init", @"-b", @"main"]);
		Check([ProjectCreationImportPath(vendor) isEqual:vendor], @"Importing a folder with one unrelated repository opens the folder");

		// A hand-made container without the marker is recognised by its linked worktree.
		NSString* hand = [temporary stringByAppendingPathComponent:@"hand"];
		NSString* handMain = [hand stringByAppendingPathComponent:@"main"];
		[fm createDirectoryAtPath:handMain withIntermediateDirectories:YES attributes:nil error:nil];
		Git(git, handMain, @[@"init", @"-b", @"main"]);
		Git(git, handMain, @[@"commit", @"--allow-empty", @"-m", @"Initial"]);
		Check([ProjectCreationImportPath(hand) isEqual:hand], @"Without a marker or worktrees the folder itself is opened");
		Git(git, handMain, @[@"worktree", @"add", @"-b", @"other", [hand stringByAppendingPathComponent:@"other"]]);
		Check([ProjectCreationImportPath(hand) isEqual:handMain], @"A linked sibling worktree identifies the container");

		NSString* empty = [temporary stringByAppendingPathComponent:@"empty"];
		[fm createDirectoryAtPath:empty withIntermediateDirectories:YES attributes:nil error:nil];
		Check([ProjectCreationImportPath(empty) isEqual:empty], @"Ordinary folders import as themselves");

		[fm removeItemAtPath:temporary error:nil];
		puts("Project creation checks passed.");
	}
	return 0;
}
