#import "HistoryWindowController.h"
#import "HistoryModel.h"
#import "HistoryGraphView.h"
#import "HistorySidebar.h"
#import "HistoryCommitView.h"
#import <ns/ns.h>

static NSUserInterfaceItemIdentifier const kGraphColumn       = @"graph";
static NSUserInterfaceItemIdentifier const kDescriptionColumn = @"description";
static NSUserInterfaceItemIdentifier const kAuthorColumn      = @"author";
static NSUserInterfaceItemIdentifier const kDateColumn        = @"date";
static NSUserInterfaceItemIdentifier const kCommitColumn      = @"commit";

@interface HistoryWindowController () <NSTableViewDataSource, NSTableViewDelegate, NSSplitViewDelegate, HistoryModelDelegate, HistorySidebarDelegate, HistoryCommitViewDelegate>
@end

@implementation HistoryWindowController
{
	HistoryModel* _model;
	NSTableView* _tableView;
	NSTextField* _status;
	NSProgressIndicator* _spinner;
	HistorySidebar* _sidebar;
	NSSearchField* _searchField;
	NSButton* _worktreesOnly;
	NSButton* _firstParent;

	NSString* _searchText;            // what the matches are for; nil without a search
	std::set<std::string> _matches;
	BOOL _searching;                  // matches are on their way
	int _pendingFind;                 // ±1: find the next or previous match once more rows load

	HistoryCommitView* _commitView;
	std::string _pendingCommit;       // select once loaded (a clicked parent)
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

		_sidebar = [[HistorySidebar alloc] initWithGit:git commonDir:commonDir];
		_sidebar.delegate = self;
		[self createViews];

		_model = [[HistoryModel alloc] initWithGit:git commonDir:commonDir queue:dispatch_get_main_queue()];
		_model.delegate = self;
		_model.filter   = [HistoryModel savedFilterForRepository:commonDir];
		[self filterDidChange];
		[_model reload];
		[self updateStatus];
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

	_searchField = [NSSearchField new];
	_searchField.placeholderString = @"Message, author or hash";
	_searchField.sendsWholeSearchString = YES; // searches on Return, not on every key
	_searchField.target = self;
	_searchField.action = @selector(search:);
	_searchField.toolTip = @"Return finds the next match, Shift-Return the previous one";
	_worktreesOnly = [NSButton checkboxWithTitle:@"Worktree branches only" target:self action:@selector(toggleWorktreesOnly:)];
	_worktreesOnly.toolTip = @"Show only branches checked out in a worktree, and the base branch";
	_firstParent = [NSButton checkboxWithTitle:@"First parent only" target:self action:@selector(toggleFirstParent:)];
	_firstParent.toolTip = @"Follow only the first parent of merges";
	NSStackView* bar = [NSStackView stackViewWithViews:@[ _searchField, _worktreesOnly, _firstParent ]];
	bar.spacing = 12;
	bar.edgeInsets = NSEdgeInsetsMake(6, 10, 6, 10);
	[bar setHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationVertical]; // the graph, not the bar, takes spare height
	[_searchField.widthAnchor constraintGreaterThanOrEqualToConstant:160].active = YES;
	[_searchField setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

	_commitView = [HistoryCommitView new];
	_commitView.delegate = self;
	NSSplitView* graphSplit = [NSSplitView new];
	graphSplit.vertical = NO;
	graphSplit.dividerStyle = NSSplitViewDividerStyleThin;
	[graphSplit addArrangedSubview:scrollView];
	[graphSplit addArrangedSubview:_commitView];
	[graphSplit setHoldingPriority:NSLayoutPriorityDefaultLow + 10 forSubviewAtIndex:1]; // the graph takes resizing
	[scrollView.heightAnchor constraintGreaterThanOrEqualToConstant:120].active = YES;
	[_commitView.heightAnchor constraintGreaterThanOrEqualToConstant:80].active = YES;

	NSView* graphPane = [NSView new];
	for(NSView* view in @[ bar, graphSplit, _status, _spinner ])
	{
		view.translatesAutoresizingMaskIntoConstraints = NO;
		[graphPane addSubview:view];
	}
	NSView* content = graphPane;
	[_status setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
	[NSLayoutConstraint activateConstraints:@[
		[bar.topAnchor constraintEqualToAnchor:content.topAnchor],
		[bar.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
		[bar.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
		[graphSplit.topAnchor constraintEqualToAnchor:bar.bottomAnchor],
		[graphSplit.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
		[graphSplit.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
		[_spinner.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:10],
		[_spinner.centerYAnchor constraintEqualToAnchor:_status.centerYAnchor],
		[_status.leadingAnchor constraintEqualToAnchor:_spinner.trailingAnchor constant:6],
		[_status.trailingAnchor constraintLessThanOrEqualToAnchor:content.trailingAnchor constant:-10],
		[_status.topAnchor constraintEqualToAnchor:graphSplit.bottomAnchor constant:5],
		[_status.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-6],
	]];

	NSSplitView* splitView = [NSSplitView new];
	splitView.vertical = YES;
	splitView.dividerStyle = NSSplitViewDividerStyleThin;
	splitView.delegate = self;
	[splitView addArrangedSubview:_sidebar.view];
	[splitView addArrangedSubview:graphPane];
	[splitView setHoldingPriority:NSLayoutPriorityDefaultLow + 10 forSubviewAtIndex:0]; // the graph takes resizing
	[_sidebar.view.widthAnchor constraintGreaterThanOrEqualToConstant:150].active = YES;
	[graphPane.widthAnchor constraintGreaterThanOrEqualToConstant:350].active = YES;
	self.window.contentView = splitView;
	[splitView setPosition:230 ofDividerAtIndex:0];
	splitView.autosaveName = @"HistorySplitView";
	[self.window layoutIfNeeded];
	[graphSplit setPosition:NSHeight(graphSplit.bounds) - 240 ofDividerAtIndex:0];
	graphSplit.autosaveName = @"HistoryGraphSplitView";
}

- (void)dealloc
{
	[NSNotificationCenter.defaultCenter removeObserver:self];
}

// MARK: - Model

- (void)historyModelDidReadSnapshot:(HistoryModel*)model
{
	[_sidebar setSnapshot:model.snapshot];
}

- (void)historyModel:(HistoryModel*)model didLoadRowsFrom:(NSUInteger)first
{
	if(first == 0)
	{
		[_tableView reloadData];
		[self showSelectedCommit];
	}
	else
	{
		[_tableView noteNumberOfRowsChanged];
	}

	NSTableColumn* graph = [_tableView tableColumnWithIdentifier:kGraphColumn];
	CGFloat width = 12 + MAX(model.graphWidth, 1) * kHistoryLaneWidth;
	if(width > graph.width)
		graph.width = width;
	[self updateStatus];
	[self scrolled:nil]; // a short first page may already be all that shows
	if(_pendingFind)
		[self findMatch:_pendingFind > 0];
	if(!_pendingCommit.empty())
		[self selectCommit:_pendingCommit];
}

- (void)historyModel:(HistoryModel*)model didFinishWithError:(NSString*)error
{
	[self updateStatus];
	if(_pendingFind)
		[self findMatch:_pendingFind > 0];
	if(!_pendingCommit.empty())
		[self selectCommit:_pendingCommit];
}

- (void)updateStatus
{
	NSString* count = [NSNumberFormatter localizedStringFromNumber:@(_model.count) numberStyle:NSNumberFormatterDecimalStyle];
	NSString* status;
	if(_model.error)
		status = [NSString stringWithFormat:@"Couldn’t read the history: %@", _model.error];
	else if(_model.finished)
		status = _model.count == 0 ? @"Nothing shown: everything is hidden" : [NSString stringWithFormat:@"%@ commit%@", count, _model.count == 1 ? @"" : @"s"];
	else
		status = _model.count == 0 ? @"Reading history…" : [NSString stringWithFormat:@"%@ commits loaded…", count];

	if(_searching)
		status = [status stringByAppendingString:@" — searching…"];
	else if(_searchText && _matches.empty())
		status = [status stringByAppendingString:@" — no matches"];
	else if(_searchText)
		status = [status stringByAppendingFormat:@" — %@ match%@%@", [NSNumberFormatter localizedStringFromNumber:@(_matches.size()) numberStyle:NSNumberFormatterDecimalStyle], _matches.size() == 1 ? @"" : @"es", _matches.size() >= 1000 ? @" or more" : @""];
	_status.stringValue = status;

	if(!_model.finished || _searching || _pendingFind || !_pendingCommit.empty())
			[_spinner startAnimation:self];
	else	[_spinner stopAnimation:self];
}

// MARK: - Filters

- (void)sidebarDidChangeFilter:(HistorySidebar*)sidebar
{
	_model.filter = sidebar.filter;
	[self filterDidChange];
}

- (void)toggleWorktreesOnly:(NSButton*)sender
{
	history::filter_t filter = _model.filter;
	filter.worktrees_only = sender.state == NSControlStateValueOn;
	_model.filter = filter;
	[self filterDidChange];
}

- (void)toggleFirstParent:(NSButton*)sender
{
	history::filter_t filter = _model.filter;
	filter.first_parent = sender.state == NSControlStateValueOn;
	_model.filter = filter;
	[self filterDidChange];
}

// The model's filter changed: show and remember it, and search what is now shown.
- (void)filterDidChange
{
	history::filter_t filter = _model.filter;
	_sidebar.filter      = filter;
	_worktreesOnly.state = filter.worktrees_only ? NSControlStateValueOn : NSControlStateValueOff;
	_firstParent.state   = filter.first_parent ? NSControlStateValueOn : NSControlStateValueOff;
	[HistoryModel saveFilter:filter forRepository:_commonDir];
	_pendingFind = 0;
	_pendingCommit.clear();
	if(_searchText)
		[self startSearch:_searchText thenFind:NO];
	[self updateStatus];
}

// MARK: - Commit detail

- (void)tableViewSelectionDidChange:(NSNotification*)notification
{
	[self showSelectedCommit];
}

- (std::vector<history::parent_t>)parentsOf:(history::commit_t const&)commit inView:(std::vector<bool> const*)inView
{
	std::vector<history::parent_t> parents;
	for(size_t i = 0; i < commit.parents.size(); ++i)
	{
		history::parent_t parent = { commit.parents[i] };
		NSInteger row = [_model rowForCommit:parent.id];
		if(row >= 0)
			parent.subject = [_model commitAtRow:row].subject;
		if(inView)
			parent.state = (*inView)[i] ? history::parent_t::in_view : history::parent_t::not_in_view;
		else if(row >= 0)
			parent.state = history::parent_t::in_view;
		parents.push_back(parent);
	}
	return parents;
}

- (void)showSelectedCommit
{
	NSInteger row = _tableView.selectedRow;
	if(row < 0 || row >= NSInteger(_model.count))
		return [_commitView showCommit:nullptr detail:nullptr parents:{ }];

	history::commit_t commit = [_model commitAtRow:row];
	[_commitView showCommit:&commit detail:nullptr parents:[self parentsOf:commit inView:nullptr]];
	__weak HistoryWindowController* weakSelf = self;
	[_model readDetailOf:commit completion:^(history::commit_detail_t const& detail, std::vector<bool> const& parentsInView){
		HistoryWindowController* controller = weakSelf;
		if(controller)
			[controller->_commitView showCommit:&commit detail:&detail parents:[controller parentsOf:commit inView:&parentsInView]];
	}];
}

- (void)commitView:(HistoryCommitView*)view selectCommit:(std::string const&)commit
{
	[self selectCommit:commit];
}

- (void)commitView:(HistoryCommitView*)view showCommit:(std::string const&)commit
{
	history::filter_t filter = _model.filter;
	filter.first_parent = false; // the only mode that leaves parents out
	_model.filter = filter;
	[self filterDidChange];
	[self selectCommit:commit];
}

// Selects `commit`, loading history until it arrives.
- (void)selectCommit:(std::string const&)commit
{
	_pendingCommit.clear();
	NSInteger row = [_model rowForCommit:commit];
	if(row >= 0)
	{
		[_tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
		[_tableView scrollRowToVisible:row];
		[self.window makeFirstResponder:_tableView];
	}
	else if(!_model.finished)
	{
		_pendingCommit = commit;
		[_model loadMore];
	}
	else
	{
		NSBeep(); // not in this view after all
	}
	[self updateStatus];
}

// MARK: - Search

- (void)search:(NSSearchField*)sender
{
	NSString* text = [sender.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
	BOOL backward = (NSApp.currentEvent.modifierFlags & NSEventModifierFlagShift) != 0;
	if(text.length == 0)
	{
		_searchText = nil;
		_matches.clear();
		_searching = NO;
		_pendingFind = 0;
		[self updateStatus];
	}
	else if([text isEqualToString:_searchText] && !_searching)
	{
		[self findMatch:!backward];
	}
	else
	{
		[self startSearch:text thenFind:YES];
	}
}

- (void)startSearch:(NSString*)text thenFind:(BOOL)find
{
	_searchText = text;
	_searching  = YES;
	_matches.clear();
	_pendingFind = 0;
	__weak HistoryWindowController* weakSelf = self;
	[_model search:text completion:^(std::set<std::string> const& matches){
		HistoryWindowController* controller = weakSelf;
		if(!controller)
			return;
		controller->_matches   = matches;
		controller->_searching = NO;
		[controller updateStatus];
		if(find)
			[controller findMatch:YES];
	}];
	[self updateStatus];
}

// Selects the next (or previous) match after the selection, loading more
// history while none is loaded, and wrapping around at the end.
- (void)findMatch:(BOOL)forward
{
	_pendingFind = 0;
	if(_matches.empty())
		return [self updateStatus];

	NSInteger count = _model.count, selected = _tableView.selectedRow;
	auto matchesRow = [&](NSInteger row){ return _matches.count([_model commitAtRow:row].id) != 0; };
	NSInteger found = -1;
	if(forward)
	{
		for(NSInteger row = selected + 1; row < count && found < 0; ++row)
			found = matchesRow(row) ? row : -1;
	}
	else
	{
		for(NSInteger row = selected - 1; row >= 0 && found < 0; --row)
			found = matchesRow(row) ? row : -1;
	}

	if(found < 0 && !_model.finished) // further on, or (going back) wrapping to the end
	{
		_pendingFind = forward ? 1 : -1;
		[_model loadMore];
		return [self updateStatus];
	}
	if(found < 0) // wrap around
	{
		if(forward)
		{
			for(NSInteger row = 0; row <= selected && row < count && found < 0; ++row)
				found = matchesRow(row) ? row : -1;
		}
		else
		{
			for(NSInteger row = count - 1; row >= selected && row >= 0 && found < 0; --row)
				found = matchesRow(row) ? row : -1;
		}
	}
	if(found >= 0)
	{
		[_tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:found] byExtendingSelection:NO];
		[_tableView scrollRowToVisible:found];
	}
	else
	{
		NSBeep(); // matches outside this view, e.g. a hash on a hidden branch
	}
	[self updateStatus];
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
