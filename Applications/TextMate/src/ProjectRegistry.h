#import <Foundation/Foundation.h>

// The registered projects: container folders, each holding a main checkout and
// its linked worktrees as siblings (docs/superpowers/plans/2026-12-11-container-projects.md).
// Opening a folder never registers it; New Project and Add Project do. Paths are canonical (CommandPaletteCanonicalPath). Reads files
// only, no Git. Use from the main thread.
@interface ProjectRegistry : NSObject
+ (instancetype)sharedRegistry; // Application Support/TextMate/Projects.plist
- (instancetype)initWithFile:(NSString*)path;

// Registered containers that exist, by display name: { path, name }. A missing
// one (moved, or on an unmounted disk) is left out until it is back.
@property (nonatomic, readonly) NSArray<NSDictionary<NSString*, NSString*>*>* projects;
- (void)addContainer:(NSString*)path;
- (void)removeContainer:(NSString*)path;
// nil or empty: the folder's own name again.
- (void)renameContainer:(NSString*)path to:(NSString*)name;
// The registered container (existing or not) that holds path, or nil.
- (NSString*)containerOfPath:(NSString*)path;

// Registers, the first time only, the containers of these folders that are
// already in the layout (WorktreeProjectContainer). Main checkouts in
// `excluded` are skipped: projects hidden in the old popup.
- (void)importOnceFromPaths:(NSArray<NSString*>*)paths excludingMainCheckouts:(NSSet<NSString*>*)excluded;
@end

// The container's main checkout: the child whose .git is a folder, or nil.
NSString* ProjectRegistryMainCheckout (NSString* container);

// Add Project: the container a chosen folder stands for, or nil with the
// reason in `problem`. Accepted: a folder holding exactly one main checkout
// (with any worktrees beside it), or a folder inside a checkout that is
// already in the layout (WorktreeProjectContainer). Refused: a plain clone,
// a folder of several repositories, and anything without Git. For a plain
// clone `plainClone` is its checkout, which ProjectCreationConvertClone can convert.
NSString* ProjectRegistryContainerForFolder (NSString* folder, NSString** problem, NSString** plainClone = nullptr);

// The worktree of `container` to open when the project itself is chosen: of
// its folders in `lastUsed` (path → date, any folder inside a worktree), the
// most recent that still exists; otherwise the main checkout.
NSString* ProjectRegistryLastUsedWorktree (NSString* container, NSDictionary<NSString*, NSDate*>* lastUsed);
