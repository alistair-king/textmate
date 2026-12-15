@interface AppController : NSObject <NSMenuDelegate>
{
	NSMenu* bundlesMenu;
	NSMenu* themesMenu;
	NSMenu* spellingMenu;
	NSMenu* wrapColumnMenu;

	IBOutlet NSPanel* goToLinePanel;
	IBOutlet NSTextField* goToLineTextField;

	struct
	{
		std::string filter_string;
		BOOL key_equivalent;
		BOOL all_scopes;
		int search_type;
	} bundleItemSearch;
}

- (IBAction)orderFrontFindPanel:(id)sender;

- (IBAction)orderFrontGoToLinePanel:(id)sender;
- (IBAction)performGoToLine:(id)sender;

- (IBAction)showBundleItemChooser:(id)sender;
- (IBAction)showCommandPalette:(id)sender;

- (IBAction)showPreferences:(id)sender;
- (IBAction)showBundleEditor:(id)sender;

- (IBAction)newDocumentAndActivate:(id)sender;
- (IBAction)openDocumentAndActivate:(id)sender;

- (IBAction)runPageLayout:(id)sender;
// The projects panel, shown at launch without arguments and when reactivated
// without windows. It does not need a document window.
- (void)showProjectsPanel;
// Set when documents arrive before launch finishes (command line, Finder, URLs).
@property (nonatomic) BOOL launchOpenedDocuments;
@end

@interface AppController (Documents)
- (void)newDocument:(id)sender;
- (void)openDocument:(id)sender;
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication*)sender;
@end

@interface AppController (Projects)
- (IBAction)newProject:(id)sender;
- (IBAction)addProject:(id)sender;
- (void)addProjectForFolder:(NSString*)folder;
- (NSString*)worktreeToOpenInProject:(NSString*)container;
- (void)removeWorktree:(NSString*)worktree inProject:(NSString*)container;
- (NSString*)frontProject; // registered container of the frontmost window's folder, or nil
- (IBAction)newWorktree:(id)sender;
- (void)newWorktreeForRepository:(NSString*)repositoryPath projectName:(NSString*)projectName;
@end

@interface AppController (BundlesMenu)
- (BOOL)validateThemeMenuItem:(NSMenuItem*)item;
- (IBAction)openThemeEditor:(id)sender;
// Window → Repository History: History.app for the front project's repository.
- (IBAction)openRepositoryHistory:(id)sender;
- (IBAction)viewUncommittedChanges:(id)sender; // the front window's worktree in Compare
@end

void OakOpenDocuments (NSArray* paths, BOOL treatFilePackageAsFolder = NO);
