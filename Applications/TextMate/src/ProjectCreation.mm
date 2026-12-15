#import "ProjectCreation.h"
#include <unistd.h>
#include <fnmatch.h>

NSString* const kProjectCreationLayoutConfigKey = @"textmate.layout";
NSInteger const kProjectCreationOriginUnreachable = 2;

static NSError* Failure (NSString* message)
{
	return [NSError errorWithDomain:@"com.macromates.TextMate.ProjectCreation" code:1 userInfo:@{ NSLocalizedDescriptionKey: message }];
}

static NSString* Contents (FILE* fp)
{
	off_t size = lseek(fileno(fp), 0, SEEK_END);
	if(size <= 0)
		return @"";
	NSMutableData* data = [NSMutableData dataWithLength:size];
	if(pread(fileno(fp), data.mutableBytes, size, 0) != size)
		return @"";
	NSString* text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
	return [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

// No deadline: a clone takes as long as it takes. Output goes to files so a
// chatty clone cannot fill a pipe, and prompts are disabled so a missing
// credential fails instead of hanging.
static BOOL RunGit (NSString* git, NSString* directory, NSArray<NSString*>* arguments, NSString** output, NSError** error)
{
	FILE* out = tmpfile();
	FILE* err = tmpfile();
	if(!out || !err)
	{
		if(out) fclose(out);
		if(err) fclose(err);
		if(error) *error = Failure(@"Unable to create temporary files for Git.");
		return NO;
	}

	NSMutableDictionary* environment = [NSProcessInfo.processInfo.environment mutableCopy];
	for(NSString* key in @[ @"GIT_DIR", @"GIT_WORK_TREE", @"GIT_INDEX_FILE", @"GIT_OBJECT_DIRECTORY", @"GIT_ALTERNATE_OBJECT_DIRECTORIES", @"GIT_COMMON_DIR", @"GIT_NAMESPACE", @"GIT_PREFIX" ])
		[environment removeObjectForKey:key];
	environment[@"GIT_TERMINAL_PROMPT"] = @"0";

	NSTask* task = [NSTask new];
	task.executableURL       = [NSURL fileURLWithPath:git];
	task.currentDirectoryURL = [NSURL fileURLWithPath:directory isDirectory:YES];
	task.arguments           = arguments;
	task.environment         = environment;
	task.standardInput       = NSFileHandle.fileHandleWithNullDevice;
	task.standardOutput      = [[NSFileHandle alloc] initWithFileDescriptor:fileno(out) closeOnDealloc:NO];
	task.standardError       = [[NSFileHandle alloc] initWithFileDescriptor:fileno(err) closeOnDealloc:NO];

	NSError* launchError = nil;
	BOOL success = [task launchAndReturnError:&launchError];
	if(success)
	{
		[task waitUntilExit];
		success = task.terminationReason == NSTaskTerminationReasonExit && task.terminationStatus == 0;
	}

	NSString* standardOutput = Contents(out);
	NSString* standardError  = Contents(err);
	fclose(out);
	fclose(err);

	if(success && output)
		*output = standardOutput;
	else if(!success && error)
		*error = Failure(launchError.localizedDescription ?: (standardError.length ? standardError : [NSString stringWithFormat:@"git %@ failed.", arguments.firstObject]));
	return success;
}

static BOOL Exists (NSString* path)
{
	// Do not follow symbolic links: a dangling link still occupies the name.
	return [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil] != nil;
}

NSString* ProjectCreationNameProblem (NSString* name)
{
	if(!name.length)
		return @"Enter a project name.";
	if([name containsString:@"/"] || [name containsString:@":"] || [name hasPrefix:@"."])
		return @"A project name cannot contain “/” or “:”, or start with “.”.";
	return nil;
}

NSString* ProjectCreationBranchDirectoryName (NSString* branch)
{
	return [branch stringByReplacingOccurrencesOfString:@"/" withString:@"-"];
}

NSString* ProjectCreationWorktreeContainer (NSString* mainCheckout)
{
	return mainCheckout.stringByStandardizingPath.stringByDeletingLastPathComponent;
}

NSString* ProjectCreationCreate (NSString* parent, NSString* name, ProjectCreationLayout layout, NSString* remoteURL, NSString* git, NSError** error)
{
	name      = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
	remoteURL = [remoteURL stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
	if(NSString* problem = ProjectCreationNameProblem(name))
	{
		if(error) *error = Failure(problem);
		return nil;
	}

	NSFileManager* fm = NSFileManager.defaultManager;
	BOOL isDirectory = NO;
	if(![fm fileExistsAtPath:parent isDirectory:&isDirectory] || !isDirectory)
	{
		if(error) *error = Failure([NSString stringWithFormat:@"The folder “%@” does not exist.", parent.stringByAbbreviatingWithTildeInPath]);
		return nil;
	}

	NSString* target = [parent stringByAppendingPathComponent:name];
	if(Exists(target))
	{
		if(error) *error = Failure([NSString stringWithFormat:@"“%@” already exists.", target.stringByAbbreviatingWithTildeInPath]);
		return nil;
	}
	if(![fm createDirectoryAtPath:target withIntermediateDirectories:NO attributes:nil error:error])
		return nil;

	// The default branch is only known after cloning, so the worktrees layout
	// checks out into a temporary folder and renames it after the branch.
	NSString* checkout = target;
	if(layout == ProjectCreationLayoutWorktrees)
		checkout = [target stringByAppendingPathComponent:[@".textmate-new-" stringByAppendingString:NSUUID.UUID.UUIDString]];

	BOOL success = remoteURL.length
		? RunGit(git, target, @[ @"clone", @"--", remoteURL, checkout ], nil, error)
		: RunGit(git, target, @[ @"init", checkout ], nil, error);

	if(success && layout == ProjectCreationLayoutWorktrees)
	{
		NSString* branch = nil;
		if((success = RunGit(git, checkout, @[ @"symbolic-ref", @"--short", @"HEAD" ], &branch, error)))
		{
			NSString* named = [target stringByAppendingPathComponent:ProjectCreationBranchDirectoryName(branch)];
			if((success = [fm moveItemAtPath:checkout toPath:named error:error]))
			{
				checkout = named;
				success = RunGit(git, checkout, @[ @"config", kProjectCreationLayoutConfigKey, @"worktrees" ], nil, error);
			}
		}
	}

	if(!success)
	{
		[fm removeItemAtPath:target error:nil];
		return nil;
	}
	return checkout;
}

NSArray<NSDictionary*>* ProjectCreationListWorktrees (NSString* checkout, NSString* git, NSError** error)
{
	NSString* output;
	if(!RunGit(git, checkout, @[ @"worktree", @"list", @"--porcelain", @"-z" ], &output, error))
		return nil;

	// Records are NUL-separated "key value" fields, each record ending in an empty field.
	NSMutableArray* res = [NSMutableArray array];
	NSMutableDictionary* entry = nil;
	for(NSString* field in [output componentsSeparatedByString:@"\0"])
	{
		NSRange space = [field rangeOfString:@" "];
		NSString* key   = space.location == NSNotFound ? field : [field substringToIndex:space.location];
		NSString* value = space.location == NSNotFound ? nil : [field substringFromIndex:NSMaxRange(space)];
		// Missing means the folder is gone: Git doesn't mark a locked worktree
		// prunable even then, so its marker isn't used.
		BOOL isDirectory = NO;
		if([key isEqualToString:@"worktree"])
			[res addObject:(entry = [NSMutableDictionary dictionaryWithDictionary:@{ @"path": value, @"locked": @NO, @"missing": @(![NSFileManager.defaultManager fileExistsAtPath:value isDirectory:&isDirectory] || !isDirectory) }])];
		else if([key isEqualToString:@"branch"] && [value hasPrefix:@"refs/heads/"])
			entry[@"branch"] = [value substringFromIndex:11];
		else if([key isEqualToString:@"locked"])
			entry[@"locked"] = @YES;
	}
	return res;
}

// Whether origin's fetch configuration (git refspec globs, where * spans
// slashes) leaves branch out with a negative refspec; then it can't be tracked.
static BOOL OriginExcludesBranch (NSArray<NSString*>* refspecs, NSString* branch)
{
	NSString* ref = [@"refs/heads/" stringByAppendingString:branch];
	for(NSString* refspec in refspecs)
	{
		if([refspec hasPrefix:@"^"] && fnmatch([refspec substringFromIndex:1].UTF8String, ref.UTF8String, 0) == 0)
			return YES;
	}
	return NO;
}

// Looks branch up on origin and fetches it to origin/<branch>, widening a
// single-branch clone's fetch configuration so the branch can be tracked.
// Returns NO with an error when origin can't be reached or excludes it;
// otherwise `found` says whether origin has the branch.
static BOOL FetchFromOrigin (NSString* mainCheckout, NSString* branch, NSString* git, BOOL* found, NSError** error)
{
	NSString* heads;
	NSError* failure = nil;
	if(!RunGit(git, mainCheckout, @[ @"ls-remote", @"--heads", @"origin", [@"refs/heads/" stringByAppendingString:branch] ], &heads, &failure))
	{
		if(error) *error = [NSError errorWithDomain:@"com.macromates.TextMate.ProjectCreation" code:kProjectCreationOriginUnreachable userInfo:@{ NSLocalizedDescriptionKey: [NSString stringWithFormat:@"origin couldn’t be reached to look for “%@”: %@", branch, failure.localizedDescription] }];
		return NO;
	}
	if(!(*found = heads.length > 0))
		return YES;

	NSString* fetchConfig = @"";
	RunGit(git, mainCheckout, @[ @"config", @"--get-all", @"remote.origin.fetch" ], &fetchConfig, nil); // fails when there is none
	NSArray* refspecs = [fetchConfig componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
	if(OriginExcludesBranch(refspecs, branch))
	{
		if(error) *error = Failure([NSString stringWithFormat:@"origin’s fetch configuration excludes “%@”, so it can’t be tracked.", branch]);
		return NO;
	}

	NSString* tracking = [@"refs/remotes/origin/" stringByAppendingString:branch];
	if(!RunGit(git, mainCheckout, @[ @"fetch", @"--quiet", @"origin", [NSString stringWithFormat:@"+refs/heads/%@:%@", branch, tracking] ], nil, error))
		return NO;
	NSSet* covering = [NSSet setWithArray:@[ @"+refs/heads/*:refs/remotes/origin/*", @"refs/heads/*:refs/remotes/origin/*", [NSString stringWithFormat:@"+refs/heads/%@:%@", branch, tracking], [NSString stringWithFormat:@"refs/heads/%@:%@", branch, tracking] ]];
	if(![covering intersectsSet:[NSSet setWithArray:refspecs]])
		return RunGit(git, mainCheckout, @[ @"remote", @"set-branches", @"--add", @"origin", branch ], nil, error);
	return YES;
}

NSString* ProjectCreationAddWorktree (NSString* mainCheckout, NSString* branch, BOOL fetch, NSString* git, NSError** error)
{
	branch = [branch stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
	if(!branch.length || [branch hasPrefix:@"-"] || !RunGit(git, mainCheckout, @[ @"check-ref-format", @"--branch", branch ], nil, nil))
	{
		if(error) *error = Failure(branch.length ? [NSString stringWithFormat:@"“%@” is not a valid branch name.", branch] : @"Enter a branch name.");
		return nil;
	}

	NSArray* worktrees = ProjectCreationListWorktrees(mainCheckout, git, error);
	if(!worktrees)
		return nil;
	for(NSDictionary* worktree in worktrees)
	{
		if(![worktree[@"branch"] isEqualToString:branch])
			continue;
		if([worktree[@"missing"] boolValue])
		{
			if(error) *error = Failure([NSString stringWithFormat:@"“%@” is checked out in %@, which is missing. Restore the folder, or run git worktree prune (unlocking it first if it’s locked) to forget it.", branch, [worktree[@"path"] stringByAbbreviatingWithTildeInPath]]);
			return nil;
		}
		return worktree[@"path"];
	}

	NSString* target = [ProjectCreationWorktreeContainer(mainCheckout) stringByAppendingPathComponent:ProjectCreationBranchDirectoryName(branch)];
	if(Exists(target))
	{
		if(error) *error = Failure([NSString stringWithFormat:@"“%@” already exists.", target.stringByAbbreviatingWithTildeInPath]);
		return nil;
	}

	if(RunGit(git, mainCheckout, @[ @"rev-parse", @"--verify", @"--quiet", [@"refs/heads/" stringByAppendingString:branch] ], nil, nil))
		return RunGit(git, mainCheckout, @[ @"worktree", @"add", target, branch ], nil, error) ? target : nil;

	NSString* tracking = [@"refs/remotes/origin/" stringByAppendingString:branch];
	BOOL track = NO;
	if(fetch && RunGit(git, mainCheckout, @[ @"remote", @"get-url", @"origin" ], nil, nil))
	{
		if(!FetchFromOrigin(mainCheckout, branch, git, &track, error))
			return nil;
	}
	else
	{
		track = RunGit(git, mainCheckout, @[ @"rev-parse", @"--verify", @"--quiet", tracking ], nil, nil);
	}

	NSArray* arguments = track ? @[ @"worktree", @"add", @"--track", @"-b", branch, target, tracking ] : @[ @"worktree", @"add", @"-b", branch, target, @"HEAD" ];
	return RunGit(git, mainCheckout, arguments, nil, error) ? target : nil;
}

BOOL ProjectCreationWorktreeHasChanges (NSString* worktree, NSString* git, BOOL* hasChanges, NSError** error)
{
	NSString* output;
	if(!RunGit(git, worktree, @[ @"status", @"--porcelain", @"--untracked-files=normal" ], &output, error))
		return NO;
	*hasChanges = output.length > 0;
	return YES;
}

BOOL ProjectCreationRemoveWorktree (NSString* mainCheckout, NSString* worktree, BOOL force, NSString* git, NSError** error)
{
	NSArray* arguments = force ? @[ @"worktree", @"remove", @"--force", worktree ] : @[ @"worktree", @"remove", worktree ];
	return RunGit(git, mainCheckout, arguments, nil, error);
}

// The path with symbolic links resolved (/tmp → /private/tmp), as Git reports worktrees.
static NSString* RealPath (NSString* path)
{
	char buffer[PATH_MAX];
	return realpath(path.fileSystemRepresentation, buffer) ? @(buffer) : path.stringByStandardizingPath;
}

NSString* ProjectCreationConvertClone (NSString* clone, NSString* git, NSError** error)
{
	NSFileManager* fm = NSFileManager.defaultManager;
	clone = RealPath(clone);
	NSString* name = clone.lastPathComponent;
	BOOL isDirectory = NO;
	if(![fm fileExistsAtPath:[clone stringByAppendingPathComponent:@".git"] isDirectory:&isDirectory] || !isDirectory)
	{
		if(error) *error = Failure([NSString stringWithFormat:@"“%@” is not a repository’s main checkout.", name]);
		return nil;
	}
	NSString* branch;
	if(!RunGit(git, clone, @[ @"symbolic-ref", @"--quiet", @"--short", @"HEAD" ], &branch, nil) || !(branch = [branch stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]).length)
	{
		if(error) *error = Failure([NSString stringWithFormat:@"“%@” has no branch checked out. Check out a branch first: the checkout’s folder is named after it.", name]);
		return nil;
	}

	// Linked worktrees, to repair afterwards; those inside the clone move with it.
	NSString* list;
	if(!RunGit(git, clone, @[ @"worktree", @"list", @"--porcelain" ], &list, error))
		return nil;
	NSString* checkout = [clone stringByAppendingPathComponent:ProjectCreationBranchDirectoryName(branch)];
	NSMutableArray* linked = [NSMutableArray array];
	NSMutableArray* moved  = [NSMutableArray array];
	for(NSString* line in [list componentsSeparatedByString:@"\n"])
	{
		if(![line hasPrefix:@"worktree "])
			continue;
		NSString* path = RealPath([line substringFromIndex:9]);
		if([path isEqual:clone])
			continue; // the main checkout
		[linked addObject:path];
		[moved addObject:[path hasPrefix:[clone stringByAppendingString:@"/"]] ? [checkout stringByAppendingPathComponent:[path substringFromIndex:clone.length + 1]] : path];
	}

	NSString* temporary = [clone.stringByDeletingLastPathComponent stringByAppendingPathComponent:[NSString stringWithFormat:@".%@-converting-%@", name, NSUUID.UUID.UUIDString]];
	NSError* failure = nil;
	if(![fm moveItemAtPath:clone toPath:temporary error:&failure])
	{
		if(error) *error = failure;
		return nil;
	}
	if(![fm createDirectoryAtPath:clone withIntermediateDirectories:NO attributes:nil error:&failure])
	{
		[fm moveItemAtPath:temporary toPath:clone error:nil];
		if(error) *error = failure;
		return nil;
	}
	if(![fm moveItemAtPath:temporary toPath:checkout error:&failure])
	{
		rmdir(clone.fileSystemRepresentation);
		[fm moveItemAtPath:temporary toPath:clone error:nil];
		if(error) *error = failure;
		return nil;
	}
	if(!RunGit(git, checkout, [@[ @"worktree", @"repair" ] arrayByAddingObjectsFromArray:moved], nil, &failure) ||
		!RunGit(git, checkout, @[ @"config", kProjectCreationLayoutConfigKey, @"worktrees" ], nil, &failure))
	{
		// Back where it was, with its worktrees pointing at it again.
		[fm moveItemAtPath:checkout toPath:temporary error:nil];
		rmdir(clone.fileSystemRepresentation); // only if empty
		[fm moveItemAtPath:temporary toPath:clone error:nil];
		RunGit(git, clone, [@[ @"worktree", @"repair" ] arrayByAddingObjectsFromArray:linked], nil, nil);
		if(error) *error = failure;
		return nil;
	}
	return checkout;
}

id ProjectCreationRewritePaths (id plist, NSString* oldPath, NSString* newPath)
{
	if([plist isKindOfClass:NSDictionary.class])
	{
		NSMutableDictionary* res = [NSMutableDictionary dictionary];
		for(id key in plist)
			res[key] = ProjectCreationRewritePaths(plist[key], oldPath, newPath);
		return res;
	}
	if([plist isKindOfClass:NSArray.class])
	{
		NSMutableArray* res = [NSMutableArray array];
		for(id value in plist)
			[res addObject:ProjectCreationRewritePaths(value, oldPath, newPath)];
		return res;
	}
	if([plist isKindOfClass:NSString.class])
	{
		NSString* str = plist;
		NSString* oldURL = [NSURL fileURLWithPath:oldPath isDirectory:YES].absoluteString; // ends with "/"
		NSString* newURL = [NSURL fileURLWithPath:newPath isDirectory:YES].absoluteString;
		if([str isEqual:oldPath] || [str hasPrefix:[oldPath stringByAppendingString:@"/"]])
			return [newPath stringByAppendingString:[str substringFromIndex:oldPath.length]];
		if([str hasPrefix:oldURL])
			return [newURL stringByAppendingString:[str substringFromIndex:oldURL.length]];
		if([str isEqual:[oldURL substringToIndex:oldURL.length - 1]])
			return [newURL substringToIndex:newURL.length - 1];
	}
	return plist;
}

BOOL ProjectCreationMarkLayout (NSString* mainCheckout, NSString* git, NSError** error)
{
	return RunGit(git, mainCheckout, @[ @"config", kProjectCreationLayoutConfigKey, @"worktrees" ], nil, error);
}

NSString* ProjectCreationImportPath (NSString* folder)
{
	NSFileManager* fm = NSFileManager.defaultManager;
	if([fm fileExistsAtPath:[folder stringByAppendingPathComponent:@".git"]])
		return folder;

	// A container holds exactly one checkout whose .git is a directory (the
	// main checkout) and linked worktrees whose .git is a file.
	NSString* main = nil;
	NSMutableArray<NSString*>* linked = [NSMutableArray array];
	for(NSString* child in [fm contentsOfDirectoryAtPath:folder error:nil])
	{
		BOOL isDirectory = NO;
		NSString* checkout = [folder stringByAppendingPathComponent:child];
		if(![fm fileExistsAtPath:[checkout stringByAppendingPathComponent:@".git"] isDirectory:&isDirectory])
			continue;
		if(!isDirectory)
			[linked addObject:checkout];
		else if(main)
			return folder;
		else
			main = checkout;
	}
	if(!main)
		return folder;

	// A lone repository inside an ordinary folder (vendor/library) is not a
	// container: require the layout marker or a sibling worktree of it.
	NSString* gitDir = [main stringByAppendingPathComponent:@".git"];
	NSString* config = [NSString stringWithContentsOfFile:[gitDir stringByAppendingPathComponent:@"config"] encoding:NSUTF8StringEncoding error:nil];
	NSRegularExpression* marker = [NSRegularExpression regularExpressionWithPattern:@"^\\s*\\[textmate\\][^\\[]*^\\s*layout\\s*=\\s*worktrees\\s*$" options:NSRegularExpressionCaseInsensitive|NSRegularExpressionAnchorsMatchLines error:nil];
	if(config && [marker firstMatchInString:config options:0 range:NSMakeRange(0, config.length)])
		return main;

	NSString* worktrees = [[gitDir stringByAppendingPathComponent:@"worktrees"].stringByResolvingSymlinksInPath stringByAppendingString:@"/"];
	for(NSString* checkout in linked)
	{
		NSString* link = [NSString stringWithContentsOfFile:[checkout stringByAppendingPathComponent:@".git"] encoding:NSUTF8StringEncoding error:nil];
		if(![link hasPrefix:@"gitdir:"])
			continue;
		NSString* target = [[link substringFromIndex:7] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
		if(!target.isAbsolutePath) // worktree.useRelativePaths
			target = [checkout stringByAppendingPathComponent:target];
		if([target.stringByStandardizingPath.stringByResolvingSymlinksInPath hasPrefix:worktrees])
			return main;
	}
	return folder;
}
