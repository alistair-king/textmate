#ifndef GIT_REPOSITORY_H_W4N9KD2P
#define GIT_REPOSITORY_H_W4N9KD2P

#import <Foundation/Foundation.h>
#include <map>
#include <string>

// Reads a Git repository for History. Every command runs offline and changes
// nothing: no lazy fetching of missing objects in partial clones, no optional
// index refreshes, no credential prompts.

namespace history {

	// The environment every git command History runs gets.
	std::map<std::string, std::string> git_environment ();

	struct repository_t
	{
		NSString* worktree  = nil; // the worktree containing the requested path; nil for a bare repository
		NSString* commonDir = nil; // the Git folder shared by all worktrees: identifies the repository
		NSString* name      = nil; // for the window title
	};

	// The repository containing `path`, or NO when it is in none (or git fails).
	BOOL resolve_repository (NSString* git, NSString* path, repository_t* repository);

} /* history */

#endif /* end of include guard: GIT_REPOSITORY_H_W4N9KD2P */
