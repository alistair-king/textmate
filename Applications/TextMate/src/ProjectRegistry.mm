#import "ProjectRegistry.h"
#import "CommandPaletteProjects.h"
#import <DocumentWindow/WorktreeProject.h>

static NSString* const kProjectsKey = @"projects";
static NSString* const kImportedKey = @"imported";
static NSString* const kPathKey     = @"path";
static NSString* const kNameKey     = @"name";

static BOOL IsDirectory (NSString* path)
{
	BOOL isDirectory = NO;
	return [NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&isDirectory] && isDirectory;
}

static BOOL ContainsPath (NSString* root, NSString* path)
{
	return [root isEqual:path] || [path hasPrefix:[root stringByAppendingString:@"/"]];
}

NSString* ProjectRegistryMainCheckout (NSString* container)
{
	NSArray* children = [[NSFileManager.defaultManager contentsOfDirectoryAtPath:container error:nil] sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
	for(NSString* child in children)
	{
		NSString* checkout = [container stringByAppendingPathComponent:child];
		if(IsDirectory([checkout stringByAppendingPathComponent:@".git"]))
			return checkout;
	}
	return nil;
}

// Folders below container holding a .git folder: main checkouts.
static NSArray<NSString*>* MainCheckouts (NSString* container)
{
	NSMutableArray* res = [NSMutableArray array];
	for(NSString* child in [NSFileManager.defaultManager contentsOfDirectoryAtPath:container error:nil])
	{
		NSString* checkout = [container stringByAppendingPathComponent:child];
		if(IsDirectory([checkout stringByAppendingPathComponent:@".git"]))
			[res addObject:checkout];
	}
	return res;
}

// Whether a main checkout has linked worktrees beside it: it is already a
// project's main checkout (unmarked), so its folder is the one to add.
static BOOL HasSiblingWorktrees (NSString* checkout)
{
	NSString* admin = [checkout stringByAppendingPathComponent:@".git/worktrees"];
	for(NSString* name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:admin error:nil])
	{
		NSString* gitFile = [[NSString stringWithContentsOfFile:[admin stringByAppendingPathComponent:[name stringByAppendingPathComponent:@"gitdir"]] encoding:NSUTF8StringEncoding error:nil] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
		NSString* worktree = gitFile.stringByDeletingLastPathComponent; // …/<worktree>/.git
		if(worktree.length && [CommandPaletteCanonicalPath(worktree.stringByDeletingLastPathComponent) isEqual:CommandPaletteCanonicalPath(checkout.stringByDeletingLastPathComponent)])
			return YES;
	}
	return NO;
}

NSString* ProjectRegistryContainerForFolder (NSString* folder, NSString** problem, NSString** plainClone)
{
	folder = CommandPaletteCanonicalPath(folder);
	NSString* name = folder.lastPathComponent;
	NSArray* mainCheckouts = MainCheckouts(folder);
	if(mainCheckouts.count == 1)
		return folder;
	if(mainCheckouts.count > 1)
	{
		if(problem) *problem = [NSString stringWithFormat:@"“%@” holds several repositories. Choose the folder of one project: the one holding its main checkout and worktrees.", name];
		return nil;
	}

	NSString* checkout = folder;
	while(checkout.length > 1 && ![NSFileManager.defaultManager fileExistsAtPath:[checkout stringByAppendingPathComponent:@".git"]])
		checkout = checkout.stringByDeletingLastPathComponent;
	if(checkout.length > 1)
	{
		if(NSString* container = WorktreeProjectContainer(checkout))
			return CommandPaletteCanonicalPath(container);
		if(plainClone && IsDirectory([checkout stringByAppendingPathComponent:@".git"]) && !HasSiblingWorktrees(checkout))
			*plainClone = checkout;
		if(problem) *problem = [NSString stringWithFormat:@"“%@” is not in a project folder. A project is a folder holding the main checkout in a folder of its own, with each worktree beside it: choose that folder. A plain clone can be converted into one.", checkout.lastPathComponent];
		return nil;
	}
	if(problem) *problem = [NSString stringWithFormat:@"“%@” holds no Git checkout.", name];
	return nil;
}

NSString* ProjectRegistryLastUsedWorktree (NSString* container, NSDictionary<NSString*, NSDate*>* lastUsed)
{
	container = CommandPaletteCanonicalPath(container);
	NSString* best = nil;
	NSDate* bestDate = nil;
	for(NSString* path in lastUsed)
	{
		NSString* canonical = CommandPaletteCanonicalPath(path);
		if(![canonical hasPrefix:[container stringByAppendingString:@"/"]])
			continue;
		// The worktree is the container's child the folder is in.
		NSString* child = [canonical substringFromIndex:container.length + 1].pathComponents.firstObject;
		NSString* worktree = [container stringByAppendingPathComponent:child];
		if(![NSFileManager.defaultManager fileExistsAtPath:[worktree stringByAppendingPathComponent:@".git"]])
			continue;
		if(!bestDate || [lastUsed[path] compare:bestDate] == NSOrderedDescending)
		{
			best = worktree;
			bestDate = lastUsed[path];
		}
	}
	return best ?: CommandPaletteCanonicalPath(ProjectRegistryMainCheckout(container));
}

@interface ProjectRegistry ()
@property (nonatomic) NSString* file;
@property (nonatomic) NSMutableArray<NSDictionary*>* entries; // { path, name? }
@property (nonatomic) BOOL imported;
@end

@implementation ProjectRegistry
+ (instancetype)sharedRegistry
{
	static ProjectRegistry* res;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSString* appSupport = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"TextMate"];
		res = [[ProjectRegistry alloc] initWithFile:[appSupport stringByAppendingPathComponent:@"Projects.plist"]];
	});
	return res;
}

- (instancetype)initWithFile:(NSString*)path
{
	if(self = [super init])
	{
		_file = path;
		NSDictionary* plist = [NSDictionary dictionaryWithContentsOfFile:path];
		_entries = [NSMutableArray array];
		for(NSDictionary* entry in plist[kProjectsKey])
		{
			if([entry isKindOfClass:NSDictionary.class] && [entry[kPathKey] isKindOfClass:NSString.class])
				[_entries addObject:entry];
		}
		_imported = [plist[kImportedKey] boolValue];
	}
	return self;
}

- (void)save
{
	[NSFileManager.defaultManager createDirectoryAtPath:_file.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
	[@{ @"version": @1, kImportedKey: @(_imported), kProjectsKey: _entries } writeToFile:_file atomically:YES];
}

- (NSUInteger)indexOfContainer:(NSString*)path
{
	NSString* canonical = CommandPaletteCanonicalPath(path);
	return [_entries indexOfObjectPassingTest:^BOOL(NSDictionary* entry, NSUInteger, BOOL*){ return [entry[kPathKey] isEqual:canonical]; }];
}

- (NSArray<NSDictionary<NSString*, NSString*>*>*)projects
{
	NSMutableArray* res = [NSMutableArray array];
	for(NSDictionary* entry in _entries)
	{
		if(IsDirectory(entry[kPathKey]))
			[res addObject:@{ kPathKey: entry[kPathKey], kNameKey: entry[kNameKey] ?: [entry[kPathKey] lastPathComponent] }];
	}
	return [res sortedArrayUsingComparator:^NSComparisonResult(NSDictionary* lhs, NSDictionary* rhs){
		return [lhs[kNameKey] localizedStandardCompare:rhs[kNameKey]];
	}];
}

- (void)addContainer:(NSString*)path
{
	if(!path.length || [self indexOfContainer:path] != NSNotFound)
		return;
	[_entries addObject:@{ kPathKey: CommandPaletteCanonicalPath(path) }];
	[self save];
}

- (void)removeContainer:(NSString*)path
{
	NSUInteger index = [self indexOfContainer:path];
	if(index == NSNotFound)
		return;
	[_entries removeObjectAtIndex:index];
	[self save];
}

- (void)renameContainer:(NSString*)path to:(NSString*)name
{
	NSUInteger index = [self indexOfContainer:path];
	if(index == NSNotFound)
		return;
	NSMutableDictionary* entry = [_entries[index] mutableCopy];
	name = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
	if(name.length && ![name isEqual:[entry[kPathKey] lastPathComponent]])
		entry[kNameKey] = name;
	else
		[entry removeObjectForKey:kNameKey];
	_entries[index] = entry;
	[self save];
}

- (NSString*)containerOfPath:(NSString*)path
{
	if(!path.length)
		return nil;
	NSString* canonical = CommandPaletteCanonicalPath(path);
	for(NSDictionary* entry in _entries)
	{
		if(ContainsPath(entry[kPathKey], canonical))
			return entry[kPathKey];
	}
	return nil;
}

- (void)importOnceFromPaths:(NSArray<NSString*>*)paths excludingMainCheckouts:(NSSet<NSString*>*)excluded
{
	if(_imported)
		return;
	for(NSString* path in paths)
	{
		// A recent folder may be a subfolder of its checkout.
		NSString* checkout = CommandPaletteCanonicalPath(path);
		while(checkout.length > 1 && ![NSFileManager.defaultManager fileExistsAtPath:[checkout stringByAppendingPathComponent:@".git"]])
			checkout = checkout.stringByDeletingLastPathComponent;
		NSString* container = WorktreeProjectContainer(checkout);
		NSString* mainCheckout = container ? ProjectRegistryMainCheckout(container) : nil;
		if(container && !(mainCheckout && [excluded containsObject:CommandPaletteCanonicalPath(mainCheckout)]) && [self indexOfContainer:container] == NSNotFound)
			[_entries addObject:@{ kPathKey: CommandPaletteCanonicalPath(container) }];
	}
	_imported = YES;
	[self save];
}
@end
