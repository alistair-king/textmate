#import "FormattersPreferences.h"
#import "FormatterRegistry.h"
#import "Keys.h"
#import <OakAppKit/NSImage Additions.h>
#import <OakAppKit/OakUIConstructionFunctions.h>

static NSString* const kColumnEnabled   = @"enabled";
static NSString* const kColumnGlob      = @"glob";
static NSString* const kColumnName      = @"name";
static NSString* const kColumnCommand   = @"command";
static NSString* const kColumnStatus    = @"status";
static NSString* const kColumnAllowed   = @"allowed";

// The formatCommand answers, sorted by command.
static NSArray<NSString*>* ApprovedCommands ()
{
	NSDictionary* approvals = [NSUserDefaults.standardUserDefaults dictionaryForKey:kUserDefaultsFormatCommandApprovalsKey];
	return [approvals.allKeys sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
}

@interface FormattersPreferences () <NSTableViewDelegate, NSTableViewDataSource>
{
	NSTableView* _tableView;
	NSTableView* _approvalsTableView; // formatCommand answers
	NSArray<NSString*>* _approvedCommands;
	NSButton* _removeApprovalButton;
}
@end

@implementation FormattersPreferences
- (NSImage*)toolbarItemImage { return PreferencesToolbarImage(@"hammer", @"Formatters", nil); }

- (id)init
{
	if(self = [self initWithNibName:nil bundle:nil])
	{
		self.identifier = @"Formatters";
		self.title      = @"Formatters";
	}
	return self;
}

- (NSTableColumn*)columnWithIdentifier:(NSUserInterfaceItemIdentifier)identifier title:(NSString*)title editable:(BOOL)editable width:(CGFloat)width resizingMask:(NSTableColumnResizingOptions)resizingMask
{
	NSTableColumn* col = [[NSTableColumn alloc] initWithIdentifier:identifier];
	col.title        = title;
	col.editable     = editable;
	col.width        = width;
	col.resizingMask = resizingMask;
	if(resizingMask == NSTableColumnNoResizing)
	{
		col.minWidth = width;
		col.maxWidth = width;
	}
	return col;
}

- (void)loadView
{
	NSTableColumn* enabledCol = [self columnWithIdentifier:kColumnEnabled title:@""          editable:YES width:20  resizingMask:NSTableColumnNoResizing];
	NSTableColumn* globCol    = [self columnWithIdentifier:kColumnGlob    title:@"File Type" editable:NO  width:120 resizingMask:NSTableColumnUserResizingMask];
	NSTableColumn* nameCol    = [self columnWithIdentifier:kColumnName    title:@"Formatter" editable:NO  width:100 resizingMask:NSTableColumnUserResizingMask];
	NSTableColumn* commandCol = [self columnWithIdentifier:kColumnCommand title:@"Command"   editable:YES width:260 resizingMask:NSTableColumnAutoresizingMask];
	NSTableColumn* statusCol  = [self columnWithIdentifier:kColumnStatus  title:@"Status"    editable:NO  width:60  resizingMask:NSTableColumnNoResizing];

	NSButtonCell* checkboxCell = [[NSButtonCell alloc] init];
	checkboxCell.buttonType  = NSButtonTypeSwitch;
	checkboxCell.controlSize = NSControlSizeSmall;
	checkboxCell.title       = @"";
	enabledCol.dataCell = checkboxCell;

	_tableView = [[NSTableView alloc] initWithFrame:NSZeroRect];
	_tableView.allowsColumnReordering  = NO;
	_tableView.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
	_tableView.delegate                = self;
	_tableView.dataSource              = self;
	_tableView.usesAlternatingRowBackgroundColors = YES;

	for(NSTableColumn* col in @[ enabledCol, globCol, nameCol, commandCol, statusCol ])
		[_tableView addTableColumn:col];

	NSScrollView* scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
	scrollView.hasVerticalScroller   = YES;
	scrollView.hasHorizontalScroller = NO;
	scrollView.autohidesScrollers    = YES;
	scrollView.borderType            = NSBezelBorder;
	scrollView.documentView          = _tableView;

	NSButton* detectButton = OakCreateButton(@"Re-detect");
	detectButton.target = self;
	detectButton.action = @selector(redetect:);

	NSTextField* infoLabel = OakCreateLabel(@"Formatters are used when no formatCommand is set in .tm_properties. Configure formatCommand there to override.");
	infoLabel.textColor = NSColor.secondaryLabelColor;
	[infoLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

	// The formatCommand values from .tm_properties that were asked about: a project
	// can ship one, so each runs only once allowed. Removing one asks again.
	NSTableColumn* allowedCol   = [self columnWithIdentifier:kColumnAllowed title:@"Allowed" editable:YES width:60 resizingMask:NSTableColumnNoResizing];
	NSTableColumn* approvedCol  = [self columnWithIdentifier:kColumnCommand title:@"Command" editable:NO width:480 resizingMask:NSTableColumnAutoresizingMask];
	NSButtonCell* allowedCell = [[NSButtonCell alloc] init];
	allowedCell.buttonType  = NSButtonTypeSwitch;
	allowedCell.controlSize = NSControlSizeSmall;
	allowedCell.title       = @"";
	allowedCol.dataCell = allowedCell;

	_approvalsTableView = [[NSTableView alloc] initWithFrame:NSZeroRect];
	_approvalsTableView.allowsColumnReordering  = NO;
	_approvalsTableView.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
	_approvalsTableView.delegate                = self;
	_approvalsTableView.dataSource              = self;
	_approvalsTableView.usesAlternatingRowBackgroundColors = YES;
	for(NSTableColumn* col in @[ allowedCol, approvedCol ])
		[_approvalsTableView addTableColumn:col];

	NSScrollView* approvalsScrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
	approvalsScrollView.hasVerticalScroller = YES;
	approvalsScrollView.autohidesScrollers  = YES;
	approvalsScrollView.borderType          = NSBezelBorder;
	approvalsScrollView.documentView        = _approvalsTableView;

	NSTextField* approvalsLabel = OakCreateLabel(@"Commands from .tm_properties (formatCommand) run only once allowed:");
	NSTextField* approvalsInfo  = OakCreateLabel(@"Remove one to be asked again the next time it would run.");
	approvalsInfo.textColor = NSColor.secondaryLabelColor;
	[approvalsInfo setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

	_removeApprovalButton = OakCreateButton(@"Remove");
	_removeApprovalButton.target  = self;
	_removeApprovalButton.action  = @selector(removeApproval:);
	_removeApprovalButton.enabled = NO;
	[_removeApprovalButton setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

	NSView* view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 622, 600)];

	NSDictionary* views = @{
		@"scrollView":     scrollView,
		@"detect":         detectButton,
		@"info":           infoLabel,
		@"approvalsLabel": approvalsLabel,
		@"approvals":      approvalsScrollView,
		@"approvalsInfo":  approvalsInfo,
		@"remove":         _removeApprovalButton,
	};

	OakAddAutoLayoutViewsToSuperview(views.allValues, view);

	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-[scrollView(>=50)]-|" options:0 metrics:nil views:views]];
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-[info]-[detect]-|" options:NSLayoutFormatAlignAllCenterY metrics:nil views:views]];
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-[approvalsLabel]-(>=8)-|" options:0 metrics:nil views:views]];
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-[approvals]-|" options:0 metrics:nil views:views]];
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-[approvalsInfo]-[remove]-|" options:NSLayoutFormatAlignAllCenterY metrics:nil views:views]];
	[view addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|-[scrollView(>=50)]-8-[detect]-20-[approvalsLabel]-6-[approvals(==120)]-8-[remove]-|" options:0 metrics:nil views:views]];

	self.view = view;
	_approvedCommands = ApprovedCommands();
}

- (void)viewWillAppear
{
	[super viewWillAppear];
	_approvedCommands = ApprovedCommands(); // answered from the editor meanwhile
	[_approvalsTableView reloadData]; // keeps the selection, so Remove follows it
	_removeApprovalButton.enabled = _approvalsTableView.selectedRow != -1;
}

- (void)setAnswer:(id)answer forCommand:(NSString*)command
{
	NSMutableDictionary* approvals = [[NSUserDefaults.standardUserDefaults dictionaryForKey:kUserDefaultsFormatCommandApprovalsKey] mutableCopy] ?: [NSMutableDictionary dictionary];
	approvals[command] = answer;
	[NSUserDefaults.standardUserDefaults setObject:approvals forKey:kUserDefaultsFormatCommandApprovalsKey];
	_approvedCommands = ApprovedCommands();
	[_approvalsTableView reloadData];
	_removeApprovalButton.enabled = _approvalsTableView.selectedRow != -1;
}

- (IBAction)removeApproval:(id)sender
{
	NSInteger row = _approvalsTableView.selectedRow;
	if(row >= 0 && row < _approvedCommands.count)
		[self setAnswer:nil forCommand:_approvedCommands[row]];
}

- (void)tableViewSelectionDidChange:(NSNotification*)notification
{
	if(notification.object == _approvalsTableView)
		_removeApprovalButton.enabled = _approvalsTableView.selectedRow != -1;
}

- (IBAction)redetect:(id)sender
{
	[[FormatterRegistry sharedInstance] detectAll];
	[_tableView reloadData];
}

// ========================
// = NSTableView Delegate =
// ========================

- (void)tableView:(NSTableView*)tableView willDisplayCell:(id)cell forTableColumn:(NSTableColumn*)col row:(NSInteger)row
{
	if(tableView == _approvalsTableView)
		return;
	FormatterEntry* entry = [FormatterRegistry sharedInstance].allEntries[row];
	if([col.identifier isEqualToString:kColumnStatus])
	{
		NSTextFieldCell* textCell = cell;
		textCell.textColor = entry.detectedPath ? NSColor.systemGreenColor : NSColor.secondaryLabelColor;
	}
}

// ==========================
// = NSTableView DataSource =
// ==========================

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tableView
{
	if(tableView == _approvalsTableView)
		return _approvedCommands.count;
	return [FormatterRegistry sharedInstance].allEntries.count;
}

- (id)tableView:(NSTableView*)tableView objectValueForTableColumn:(NSTableColumn*)col row:(NSInteger)row
{
	if(tableView == _approvalsTableView)
	{
		NSString* command = _approvedCommands[row];
		if([col.identifier isEqualToString:kColumnAllowed])
			return @([[NSUserDefaults.standardUserDefaults dictionaryForKey:kUserDefaultsFormatCommandApprovalsKey][command] boolValue]);
		return command;
	}
	FormatterEntry* entry = [FormatterRegistry sharedInstance].allEntries[row];
	if([col.identifier isEqualToString:kColumnEnabled])
		return @(entry.enabled);
	else if([col.identifier isEqualToString:kColumnGlob])
		return entry.fileTypeGlob;
	else if([col.identifier isEqualToString:kColumnName])
		return entry.formatterName;
	else if([col.identifier isEqualToString:kColumnCommand])
		return entry.command;
	else if([col.identifier isEqualToString:kColumnStatus])
		return entry.detectedPath ? @"Found" : @"Not found";
	return nil;
}

- (void)tableView:(NSTableView*)tableView setObjectValue:(id)value forTableColumn:(NSTableColumn*)col row:(NSInteger)row
{
	if(tableView == _approvalsTableView)
	{
		if([col.identifier isEqualToString:kColumnAllowed] && row < _approvedCommands.count)
			[self setAnswer:@([value boolValue]) forCommand:_approvedCommands[row]];
		return;
	}
	if([col.identifier isEqualToString:kColumnEnabled])
		[[FormatterRegistry sharedInstance] setEnabled:[value boolValue] forEntryAtIndex:row];
	else if([col.identifier isEqualToString:kColumnCommand])
		[[FormatterRegistry sharedInstance] setCommand:value forEntryAtIndex:row];
}
@end
