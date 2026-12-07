#ifndef GIT_REPOSITORY_H_W4N9KD2P
#define GIT_REPOSITORY_H_W4N9KD2P

#import <Foundation/Foundation.h>
#include "git_parse.h"
#include <map>
#include <string>
#include <vector>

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

	// Everything below runs git against `commonDir` (repository_t::commonDir)
	// and returns false or empty when git fails; nothing is fetched or written.

	bool read_snapshot (NSString* git, NSString* commonDir, snapshot_t* snapshot);

	// Commits on `branch` but not `base` (ahead), and the reverse (behind).
	bool ahead_behind (NSString* git, NSString* commonDir, std::string const& base, std::string const& branch, int* ahead, int* behind);

	struct commit_detail_t
	{
		std::string message;              // the full message
		bool message_available = false;
		std::vector<file_change_t> files; // against the first parent; for a root commit, everything
		bool files_available   = false;   // false when the trees are missing (partial clone)
		bool counts_available  = false;   // false when blobs are missing: no +/− counts, and renames show as D and A
	};
	// A commit's full message, without trailing newlines; false when git fails.
	bool read_message (NSString* git, NSString* commonDir, std::string const& commit, std::string* message);

	commit_detail_t read_commit_detail (NSString* git, NSString* commonDir, commit_t const& commit);

	// A blob's bytes (file_change_t's objects); false when git fails, such as
	// for a blob a partial clone lacks (never fetched).
	bool read_blob (NSString* git, NSString* commonDir, std::string const& object, std::string* bytes);

	// Commits matching `text` (fixed string, ignoring case) in the history of
	// `tips`, in the graph's order, at most `limit`.
	enum class search_field_t { message, author };
	std::vector<std::string> search_commits (NSString* git, NSString* commonDir, search_field_t field, std::string const& text, std::vector<std::string> const& tips, bool firstParent, size_t limit);

	// Whether `git log <revisions>` (following first parents only, with
	// `firstParent`) reaches `commit`: a parent outside it can't be loaded.
	bool in_history (NSString* git, NSString* commonDir, std::string const& commit, std::vector<std::string> const& revisions, bool firstParent);

	// The commit a hash prefix (4–40 hex digits) names, or empty.
	std::string commit_for_prefix (NSString* git, NSString* commonDir, std::string const& prefix);

	// The arguments for `git log` over `tips` (the graph's traversal), without the git executable.
	std::vector<std::string> log_arguments (NSString* commonDir, std::vector<std::string> const& tips, bool firstParent);

} /* history */

#endif /* end of include guard: GIT_REPOSITORY_H_W4N9KD2P */
