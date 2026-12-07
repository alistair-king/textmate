#import "git_repository.h"
#import <io/exec.h>
#import <io/environment.h>
#import <ns/ns.h>
#import <oak/oak.h>

namespace history {

	std::map<std::string, std::string> git_environment ()
	{
		auto environment = oak::basic_environment();
		environment["GIT_NO_LAZY_FETCH"]   = "1"; // partial clones: never fetch a missing object
		environment["GIT_OPTIONAL_LOCKS"]  = "0"; // reads don't refresh the index
		environment["GIT_TERMINAL_PROMPT"] = "0";
		return environment;
	}

	// Non-empty lines of a command's output, or nil when it failed.
	static NSArray<NSString*>* Lines (std::string const& output)
	{
		if(output == NULL_STR)
			return nil;
		NSMutableArray* lines = [NSMutableArray array];
		for(NSString* line in [to_ns(output) componentsSeparatedByString:@"\n"])
		{
			if(line.length)
				[lines addObject:line];
		}
		return lines;
	}

	// The canonical path: git reports paths as reached (/var or /private/var, via
	// a symlink or not), but one repository must have one identity.
	static NSString* RealPath (NSString* path)
	{
		char real[PATH_MAX];
		return path && realpath(path.fileSystemRepresentation, real) ? @(real) : path;
	}

	BOOL resolve_repository (NSString* git, NSString* path, repository_t* repository)
	{
		if(!git || !path)
			return NO;
		auto const environment = git_environment();
		NSArray* lines = Lines(io::exec(environment, to_s(git), "-C", path.fileSystemRepresentation, "rev-parse", "--path-format=absolute", "--is-bare-repository", "--git-common-dir", nullptr));
		if(lines.count != 2)
			return NO; // not in a repository

		repository_t result;
		result.commonDir = RealPath(lines[1]);
		// None in a bare repository, or for a path inside the Git folder.
		if(![lines[0] isEqualToString:@"true"])
			result.worktree = RealPath(Lines(io::exec(environment, to_s(git), "-C", path.fileSystemRepresentation, "rev-parse", "--show-toplevel", nullptr)).firstObject);
		// The common Git folder is <main worktree>/.git, or the bare repository itself (name.git).
		NSString* folder = [result.commonDir.lastPathComponent isEqualToString:@".git"] ? result.commonDir.stringByDeletingLastPathComponent : result.commonDir;
		result.name = [folder.lastPathComponent.pathExtension isEqualToString:@"git"] ? folder.lastPathComponent.stringByDeletingPathExtension : folder.lastPathComponent;
		if(repository)
			*repository = result;
		return YES;
	}

	// git --git-dir=<commonDir> <arguments>; NULL_STR when it fails.
	// log.showSignature would put verification text into output read as hashes and messages.
	static char const* const kNoSignatures = "log.showSignature=false";

	static std::string Git (NSString* git, NSString* commonDir, std::vector<std::string> arguments)
	{
		if(!git || !commonDir)
			return NULL_STR;
		arguments.insert(arguments.begin(), { to_s(git), "--git-dir=" + to_s(commonDir), "-c", kNoSignatures });
		return io::exec(git_environment(), arguments);
	}

	bool read_snapshot (NSString* git, NSString* commonDir, snapshot_t* snapshot)
	{
		std::string worktrees = Git(git, commonDir, { "worktree", "list", "--porcelain", "-z" });
		// Only tags are peeled: peeling reads each ref's object, slow with tens of thousands of remote branches.
		std::string branches  = Git(git, commonDir, { "for-each-ref", std::string("--format=") + unpeeled_ref_format, "refs/heads", "refs/remotes" });
		std::string tags      = Git(git, commonDir, { "for-each-ref", std::string("--format=") + ref_format, "refs/tags" });
		if(worktrees == NULL_STR || branches == NULL_STR || tags == NULL_STR)
			return false;
		std::string refs = branches + tags;
		std::vector<std::string> remoteHeads;
		snapshot->worktrees = parse_worktrees(worktrees);
		snapshot->refs      = parse_refs(refs, &remoteHeads);
		snapshot->base      = default_base(snapshot->refs, remoteHeads);
		return true;
	}

	bool ahead_behind (NSString* git, NSString* commonDir, std::string const& base, std::string const& branch, int* ahead, int* behind)
	{
		std::string output = Git(git, commonDir, { "rev-list", "--left-right", "--count", branch + "..." + base, "--" });
		return output != NULL_STR && parse_left_right(output, ahead, behind);
	}

	bool read_message (NSString* git, NSString* commonDir, std::string const& commit, std::string* message)
	{
		std::string output = Git(git, commonDir, { "log", "-1", "--format=%B", commit, "--" });
		if(output == NULL_STR)
			return false;
		while(!output.empty() && output.back() == '\n')
			output.pop_back();
		*message = output;
		return true;
	}

	bool read_blob (NSString* git, NSString* commonDir, std::string const& object, std::string* bytes)
	{
		std::string output = Git(git, commonDir, { "cat-file", "blob", object });
		if(output == NULL_STR)
			return false;
		bytes->swap(output);
		return true;
	}

	commit_detail_t read_commit_detail (NSString* git, NSString* commonDir, commit_t const& commit)
	{
		commit_detail_t detail;
		detail.message_available = read_message(git, commonDir, commit.id, &detail.message);

		// Against the first parent, for merges too: a single-commit diff-tree of a merge lists nothing.
		std::vector<std::string> range = commit.parents.empty() ? std::vector<std::string>{ "--root", commit.id } : std::vector<std::string>{ commit.parents.front(), commit.id };
		std::vector<std::string> withCounts = { "diff-tree", "-r", "-z", "--no-commit-id", "-M", "--raw", "--numstat" };
		withCounts.insert(withCounts.end(), range.begin(), range.end());
		std::string output = Git(git, commonDir, withCounts);
		if(output == NULL_STR) // blobs missing (partial clone): the raw records need only trees
		{
			// Rename detection (-M) compares contents, so it is left out: a rename shows as D and A.
			std::vector<std::string> treesOnly = { "diff-tree", "-r", "-z", "--no-commit-id", "--raw" };
			treesOnly.insert(treesOnly.end(), range.begin(), range.end());
			output = Git(git, commonDir, treesOnly);
		}
		if((detail.files_available = output != NULL_STR))
			detail.files = parse_changes(output, &detail.counts_available);
		return detail;
	}

	std::vector<std::string> search_commits (NSString* git, NSString* commonDir, search_field_t field, std::string const& text, std::vector<std::string> const& tips, bool firstParent, size_t limit)
	{
		if(text.empty() || tips.empty())
			return { };
		std::vector<std::string> arguments = { "log", "--topo-order", "--format=%H", "-i", "--fixed-strings", "--max-count=" + std::to_string(limit), (field == search_field_t::message ? "--grep=" : "--author=") + text };
		if(firstParent)
			arguments.push_back("--first-parent");
		arguments.insert(arguments.end(), tips.begin(), tips.end());
		arguments.push_back("--");
		std::vector<std::string> ids;
		std::string output = Git(git, commonDir, arguments);
		if(output == NULL_STR)
			return ids;
		size_t start = 0;
		while(start < output.size())
		{
			size_t end = output.find('\n', start);
			if(end == std::string::npos)
				end = output.size();
			if(end > start)
				ids.emplace_back(output, start, end - start);
			start = end + 1;
		}
		return ids;
	}

	bool in_history (NSString* git, NSString* commonDir, std::string const& commit, std::vector<std::string> const& revisions, bool firstParent)
	{
		if(revisions.empty())
			return false;
		std::vector<std::string> arguments;
		if(firstParent) // --not would also follow only first parents of the excluded side, so list the walk
				arguments = { "rev-list", "--first-parent" };
		else	arguments = { "rev-list", "-1", commit, "--not" }; // nothing left when the revisions reach it
		arguments.insert(arguments.end(), revisions.begin(), revisions.end());
		arguments.push_back("--");
		std::string output = Git(git, commonDir, arguments);
		if(output == NULL_STR)
			return false;
		if(!firstParent)
			return output.empty();
		size_t found = output.find(commit + "\n");
		return found != std::string::npos && (found == 0 || output[found-1] == '\n');
	}

	std::string commit_for_prefix (NSString* git, NSString* commonDir, std::string const& prefix)
	{
		if(prefix.size() < 4 || prefix.size() > 40 || prefix.find_first_not_of("0123456789abcdefABCDEF") != std::string::npos)
			return "";
		std::string output = Git(git, commonDir, { "rev-parse", "--verify", "--quiet", prefix + "^{commit}" });
		while(!output.empty() && output != NULL_STR && output.back() == '\n')
			output.pop_back();
		return output == NULL_STR ? "" : output;
	}

	std::vector<std::string> log_arguments (NSString* commonDir, std::vector<std::string> const& tips, bool firstParent)
	{
		std::vector<std::string> arguments = { "--git-dir=" + to_s(commonDir), "-c", kNoSignatures, "log", "-z", "--topo-order", std::string("--format=") + log_format };
		if(firstParent)
			arguments.push_back("--first-parent");
		arguments.insert(arguments.end(), tips.begin(), tips.end());
		arguments.push_back("--");
		return arguments;
	}

} /* history */
