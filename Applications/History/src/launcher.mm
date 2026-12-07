#import <AppKit/AppKit.h>
#import <mach-o/dyld.h>
#import "history_url.h"
#include <vector>

static char const* const kUsage =
	"Usage: tm-history [<folder>]\n"
	"Opens TextMate's History of the Git repository containing <folder>\n"
	"(default: the current folder): its branches, worktrees and commits.\n";

// TextMate.app/Contents/Helpers/History.app, beside this launcher's MacOS folder.
static NSURL* HistoryApplicationURL ()
{
	uint32_t length = 0;
	_NSGetExecutablePath(nullptr, &length);
	std::vector<char> buffer(length);
	_NSGetExecutablePath(buffer.data(), &length);
	NSString* executable = [[NSString stringWithUTF8String:buffer.data()] stringByResolvingSymlinksInPath];
	NSString* contents = executable.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
	return [NSURL fileURLWithPath:[contents stringByAppendingPathComponent:@"Helpers/History.app"] isDirectory:YES];
}

int main (int argc, char const* argv[])
{
	@autoreleasepool
	{
		char const* folder = nullptr;
		for(int i = 1; i < argc; ++i)
		{
			if(strcmp(argv[i], "--help") == 0 || strcmp(argv[i], "-h") == 0)
			{
				fputs(kUsage, stdout);
				return 0;
			}
			else if(argv[i][0] == '-' || folder)
			{
				fputs(kUsage, stderr);
				return 1;
			}
			folder = argv[i];
		}

		NSFileManager* fm = NSFileManager.defaultManager;
		NSString* path = folder ? [fm stringWithFileSystemRepresentation:folder length:strlen(folder)] : fm.currentDirectoryPath;
		if(!path.isAbsolutePath)
			path = [fm.currentDirectoryPath stringByAppendingPathComponent:path];
		path = path.stringByStandardizingPath.stringByResolvingSymlinksInPath;
		BOOL isDirectory = NO;
		if(![fm fileExistsAtPath:path isDirectory:&isDirectory] || !isDirectory)
		{
			fprintf(stderr, "tm-history: %s is not a folder\n", folder ?: path.fileSystemRepresentation);
			return 1;
		}

		NSURL* app = HistoryApplicationURL();
		NSWorkspaceOpenConfiguration* configuration = [NSWorkspaceOpenConfiguration configuration];
		configuration.activates = YES;
		dispatch_semaphore_t finished = dispatch_semaphore_create(0);
		__block NSError* launchError = nil;
		[NSWorkspace.sharedWorkspace openURLs:@[ history::url(path) ] withApplicationAtURL:app configuration:configuration completionHandler:^(NSRunningApplication* runningApp, NSError* error) {
			launchError = error;
			dispatch_semaphore_signal(finished);
		}];
		if(dispatch_semaphore_wait(finished, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC)) != 0)
		{
			fprintf(stderr, "tm-history: timed out launching %s\n", app.fileSystemRepresentation);
			return 1;
		}
		if(launchError)
		{
			fprintf(stderr, "tm-history: could not launch %s: %s\n", app.fileSystemRepresentation, launchError.localizedDescription.UTF8String);
			return 1;
		}
		return 0;
	}
}
