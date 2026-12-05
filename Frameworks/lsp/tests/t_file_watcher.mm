#import "../src/LSPFileWatcher.h"

// With the workspace at /, walking up from a changed folder to check excludes
// must stop at / (its own parent) instead of looping forever.
void test_rescan_with_workspace_at_root_finishes ()
{
	char pattern[] = "/tmp/textmate-lsp-watch-XXXXXX";
	OAK_ASSERT(mkdtemp(pattern) != nullptr);
	NSString* folder = [@(pattern) stringByResolvingSymlinksInPath];

	LSPFileWatcher* watcher = [[LSPFileWatcher alloc] initWithRootDirectory:@"/" excludes:@[ @"node_modules" ]];
	watcher.watchAll = YES;
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	[watcher asyncDiffForChangedDirectory:folder onQueue:dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0) completion:^(NSArray<NSDictionary*>*){
		dispatch_semaphore_signal(done);
	}];
	OAK_ASSERT(dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)) == 0);
	rmdir(pattern);
}
