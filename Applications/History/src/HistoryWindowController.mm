#import "HistoryWindowController.h"
#import "HistoryModel.h"
#import "HistoryGraphView.h"
#import <ns/ns.h>

static NSUserInterfaceItemIdentifier const kGraphColumn       = @"graph";
static NSUserInterfaceItemIdentifier const kDescriptionColumn = @"description";
static NSUserInterfaceItemIdentifier const kAuthorColumn      = @"author";
static NSUserInterfaceItemIdentifier const kDateColumn        = @"date";
static NSUserInterfaceItemIdentifier const kCommitColumn      = @"commit";

@interface HistoryWindowController () <NSTableViewDataSource, NSTableViewDelegate, HistoryModelDelegate>
@end

@implementation HistoryWindowController
{
	HistoryModel* _model;
	NSTableView* _tableView;
	NSTextField* _status;
	NSProgressIndicator* _spinner;
}

- (instancetype)initWithGit:(NSString*)git commonDir:(NSString*)commonDir name:(NSString*)name worktree:(NSString*)worktree
{
	NSWindow* window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1100, 720) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
	if(self = [super initWithWindow:window])
	{
		_commonDir = commonDir;
		window.title    = name;
		window.subtitle = (worktree ?: commonDir).stringByAbbreviatingWithTildeInPath;
		window.minSize  = NSMakeSize(500, 300);
		window.tabbingMode = NSWindowTabbingModeDisallowed;
		[window center];
		window.frameAutosaveName = @"HistoryWindow";
		[self createViews];

		_model = [[HistoryModel alloc] initWithGit:git commonDir:commonDir queue:dispatch_get_main_queue()];
		_model.delegate = self;
		[_spinner startAnimation:self];
		_status.stringValue = @"Reading history…";
		[_model reload];
	}
	return self;
}

- (void)createViews
{
	_tableView = [NSTableView new];
	_tableView.style = NSTableViewStyleFullWidth;
	_tableView.rowHeight = 24;
	_tableView.intercellSpacing = NSMakeSize(0, 0);
	_tableView.usesAlternatingRowBackgroundColors = YES;
	_tableView.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
	_tableView.dataSource = self;
	_tableView.delegate   = self;
	_tableView.autosaveName = @"HistoryTable";
	_tableView.autosaveTableColumns = YES;

	struct { NSUserInterfaceItemIdentifier identifier; NSString* title; CGFloat width; } const columns[] = {
		{ kGraphColumn,       @"Graph",       60  },
		{ kDescriptionColumn, @"Description", 560 },
		{ kAuthorColumn,      @"Author",      150 },
		{ kDateColumn,        @"Date",        150 },
		{ kCommitColumn,      @"Commit",      80  },
	};
	for(auto const& info : columns)
	{
		NSTableColumn* column = [[NSTableColumn alloc] initWithIdentifier:info.identifier];
		column.title = info.title;
		column.width = info.width;
		column.minWidth = 30;
		[_tableView addTableColumn:column];
	}

	NSScrollView* scrollView = [NSScrollView new];
	scrollView.documentView = _tableView;
	scrollView.hasVerticalScroller = YES;
	scrollView.hasHorizontalScroller = YES;
	scrollView.autohidesScrollers = YES;
	scrollView.contentView.postsBoundsChangedNotifications = YES;
	[NSNotificationCenter.defaultCenter addObserver:self selector:@selector(scrolled:) name:NSViewBoundsDidChangeNotification object:scrollView.contentView];

	_status = [NSTextField labelWithString:@""];
	_status.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
	_status.textColor = NSColor.secondaryLabelColor;
	_status.lineBreakMode = NSLineBreakByTruncatingTail;
	_spinner = [NSProgressIndicator new];
	_spinner.style = NSProgressIndicatorStyleSpinning;
	_spinner.controlSize = NSControlSizeSmall;
	_spinner.displayedWhenStopped = NO;

	NSView* content = self.window.contentView;
	for(NSView* view in @[ scrollView, _status, _spinner ])
	{
		view.translatesAutoresizingMaskIntoConstraints = NO;
		[content addSubview:view];
	}
	[_status setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
	[NSLayoutConstraint activateConstraints:@[
		[scrollView.topAnchor constraintEqualToAnchor:content.topAnchor],
		[scrollView.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
		[scrollView.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
		[_spinner.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:10],
		[_spinner.centerYAnchor constraintEqualToAnchor:_status.centerYAnchor],
		[_status.leadingAnchor constraintEqualToAnchor:_spinner.trailingAnchor constant:6],
		[_status.trailingAnchor constraintLessThanOrEqualToAnchor:content.trailingAnchor constant:-10],
		[_status.topAnchor constraintEqualToAnchor:scrollView.bottomAnchor constant:5],
		[_status.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-6],
	]];
}

- (void)dealloc
{
	[NSNotificationCenter.defaultCenter removeObserver:self];
}

// MARK: - Model

- (void)historyModel:(HistoryModel*)model didLoadRowsFrom:(NSUInteger)first
{
	if(first == 0)
			[_tableView reloadData];
	else	[_tableView noteNumberOfRowsChanged];

	NSTableColumn* graph = [_tableView tableColumnWithIdentifier:kGraphColumn];
	CGFloat width = 12 + MAX(model.graphWidth, 1) * kHistoryLaneWidth;
	if(width > graph.width)
		graph.width = width;
	if(!model.finished)
		_status.stringValue = [NSString stringWithFormat:@"%@ commits loaded…", [NSNumberFormatter localizedStringFromNumber:@(model.count) numberStyle:NSNumberFormatterDecimalStyle]];
	[self scrolled:nil]; // a short first page may already be all that shows
}

- (void)historyModel:(HistoryModel*)model didFinishWithError:(NSString*)error
{
	[_spinner stopAnimation:self];
	NSString* count = [NSNumberFormatter localizedStringFromNumber:@(model.count) numberStyle:NSNumberFormatterDecimalStyle];
	_status.stringValue = error ? [NSString stringWithFormat:@"Couldn’t read the history: %@", error] : [NSString stringWithFormat:@"%@ commit%@", count, model.count == 1 ? @"" : @"s"];
}

- (void)scrolled:(NSNotification*)notification
{
	NSRange visible = [_tableView rowsInRect:_tableView.visibleRect];
	[_model showingRow:NSMaxRange(visible)];
}

// MARK: - Table

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tableView
{
	return _model.count;
}

static NSTableCellView* TextCell (NSTableView* tableView, NSUserInterfaceItemIdentifier identifier)
{
	NSTableCellView* cell = [tableView makeViewWithIdentifier:identifier owner:nil];
	if(!cell)
	{
		cell = [NSTableCellView new];
		cell.identifier = identifier;
		NSTextField* field = [NSTextField labelWithString:@""];
		field.lineBreakMode = NSLineBreakByTruncatingTail;
		field.translatesAutoresizingMaskIntoConstraints = NO;
		if([identifier isEqualToString:kCommitColumn])
			field.font = [NSFont monospacedSystemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightRegular];
		if(![identifier isEqualToString:kAuthorColumn])
			field.textColor = NSColor.secondaryLabelColor;
		[cell addSubview:field];
		cell.textField = field;
		[NSLayoutConstraint activateConstraints:@[
			[field.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:4],
			[field.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-4],
			[field.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
		]];
	}
	return cell;
}

static NSString* FormatDate (int64_t seconds)
{
	static NSDateFormatter* formatter = []{
		NSDateFormatter* res = [NSDateFormatter new];
		res.dateStyle = NSDateFormatterMediumStyle;
		res.timeStyle = NSDateFormatterShortStyle;
		res.doesRelativeDateFormatting = YES;
		return res;
	}();
	return [formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:seconds]];
}

- (NSView*)tableView:(NSTableView*)tableView viewForTableColumn:(NSTableColumn*)tableColumn row:(NSInteger)row
{
	history::commit_t const& commit = [_model commitAtRow:row];
	NSUserInterfaceItemIdentifier identifier = tableColumn.identifier;
	if([identifier isEqualToString:kGraphColumn])
	{
		HistoryLanesView* view = [tableView makeViewWithIdentifier:identifier owner:nil] ?: [HistoryLanesView new];
		view.identifier = identifier;
		view.row   = [_model graphRowAtRow:row];
		view.merge = commit.parents.size() > 1;
		return view;
	}
	if([identifier isEqualToString:kDescriptionColumn])
	{
		HistoryDescriptionView* view = [tableView makeViewWithIdentifier:identifier owner:nil] ?: [HistoryDescriptionView new];
		view.identifier = identifier;
		view.labels    = [_model labelsAtRow:row];
		view.laneColor = [_model graphRowAtRow:row].color;
		view.subject   = to_ns(commit.subject);
		return view;
	}

	NSTableCellView* cell = TextCell(tableView, identifier);
	if([identifier isEqualToString:kAuthorColumn])
		cell.textField.stringValue = to_ns(commit.author);
	else if([identifier isEqualToString:kDateColumn])
		cell.textField.stringValue = FormatDate(commit.author_time);
	else
		cell.textField.stringValue = to_ns(commit.id.substr(0, 8));
	cell.textField.toolTip = [identifier isEqualToString:kAuthorColumn] ? to_ns(commit.author_email) : nil;
	return cell;
}
@end
