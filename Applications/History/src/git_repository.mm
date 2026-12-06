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

	BOOL resolve_repository (NSString* git, NSString* path, repository_t* repository)
	{
		if(!git || !path)
			return NO;
		auto const environment = git_environment();
		NSArray* lines = Lines(io::exec(environment, to_s(git), "-C", path.fileSystemRepresentation, "rev-parse", "--path-format=absolute", "--is-bare-repository", "--git-common-dir", nullptr));
		if(lines.count != 2)
			return NO; // not in a repository

		repository_t result;
		result.commonDir = [lines[1] stringByStandardizingPath];
		// None in a bare repository, or for a path inside the Git folder.
		if(![lines[0] isEqualToString:@"true"])
			result.worktree = [Lines(io::exec(environment, to_s(git), "-C", path.fileSystemRepresentation, "rev-parse", "--show-toplevel", nullptr)).firstObject stringByStandardizingPath];
		// The common Git folder is <main worktree>/.git, or the bare repository itself (name.git).
		NSString* folder = [result.commonDir.lastPathComponent isEqualToString:@".git"] ? result.commonDir.stringByDeletingLastPathComponent : result.commonDir;
		result.name = [folder.lastPathComponent.pathExtension isEqualToString:@"git"] ? folder.lastPathComponent.stringByDeletingPathExtension : folder.lastPathComponent;
		if(repository)
			*repository = result;
		return YES;
	}

} /* history */
