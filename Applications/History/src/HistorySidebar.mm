#import "HistorySidebar.h"
#import "HistoryGraphView.h"
#import "git_repository.h"
#import "HistoryActions.h"
#import <ns/ns.h>
#include <map>

// A row: a heading, or a worktree's or branch's pill.
@interface HistorySidebarItem : NSObject
@property (nonatomic) NSString* heading;  // a heading's title; nil for a pill
@property (nonatomic) history::label_t label;
@property (nonatomic) std::string commit; // what a click selects; empty for a worktree with no commit yet
@property (nonatomic) std::string ref;    // the branch's full name; empty for a detached worktree
@property (nonatomic) NSString* path;     // a worktree's folder
@property (nonatomic) BOOL detached;
@end

@implementation HistorySidebarItem
@end

// Draws a heading, or a pill with its detail (counts, "base") after it. To
// accessibility, a heading is text and a pill a button that does what a click does.
@interface HistorySidebarCell : NSTableCellView
@property (nonatomic) HistorySidebarItem* item;
@property (nonatomic) NSColor* color;
@property (nonatomic) NSString* detail;
@property (nonatomic, copy) NSString* text;  // what it shows, as words
@property (nonatomic, copy) void (^press)();
@end

@implementation HistorySidebarCell
- (BOOL)isFlipped { return YES; }

- (BOOL)isAccessibilityElement       { return YES; }
- (NSAccessibilityRole)accessibilityRole { return _item.heading ? NSAccessibilityStaticTextRole : NSAccessibilityButtonRole; }
- (NSString*)accessibilityLabel      { return _text; }

- (BOOL)accessibilityPerformPress
{
	if(_item.heading || !_press)
		return NO;
	_press();
	return YES;
}

static NSDictionary* DetailAttributes ()
{
	return @{ NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightRegular], NSForegroundColorAttributeName: NSColor.secondaryLabelColor };
}

- (void)drawRect:(NSRect)dirtyRect
{
	NSRect bounds = self.bounds;
	if(_item.heading)
	{
		NSDictionary* attributes = @{ NSFontAttributeName: [NSFont systemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightSemibold], NSForegroundColorAttributeName: NSColor.secondaryLabelColor };
		NSSize size = [_item.heading sizeWithAttributes:attributes];
		[_item.heading drawAtPoint:NSMakePoint(4, NSMaxY(bounds) - size.height - 2) withAttributes:attributes];
		return;
	}
	NSDictionary* attributes = DetailAttributes();
	CGFloat detailWidth = _detail.length ? ceil([_detail sizeWithAttributes:attributes].width) + 6 : 0;
	CGFloat x = 4, y = floor((NSHeight(bounds) - kHistoryLabelHeight) / 2);
	x += HistoryDrawLabel(_item.label, _color, NSMakePoint(x, y), MAX(NSWidth(bounds) - x - detailWidth - 4, 30));
	if(_detail.length)
	{
		NSSize size = [_detail sizeWithAttributes:attributes];
		[_detail drawAtPoint:NSMakePoint(x + 6, floor((NSHeight(bounds) - size.height) / 2)) withAttributes:attributes];
	}
}
@end

@interface HistorySidebar () <NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate>
@end

@implementation HistorySidebar
{
	NSString* _git;
	NSString* _commonDir;
	NSArray<HistorySidebarItem*>* _items;
	history::snapshot_t _snapshot;
	std::map<std::string, std::pair<int, int>> _counts; // branch → ahead, behind the base
	NSUInteger _countsGeneration;
	std::string _countedBase;
	dispatch_queue_t _countQueue;
}

- (instancetype)initWithGit:(NSString*)git commonDir:(NSString*)commonDir
{
	if(self = [super init])
	{
		_git        = git;
		_commonDir  = commonDir;
		_countQueue = dispatch_queue_create("com.macromates.History.counts", DISPATCH_QUEUE_SERIAL);
		_items      = @[ ];

		_tableView = [NSTableView new];
		_tableView.identifier = @"HistorySidebar";
		_tableView.style = NSTableViewStyleSourceList;
		_tableView.headerView = nil;
		_tableView.rowHeight = 22;
		_tableView.intercellSpacing = NSMakeSize(0, 2);
		[_tableView addTableColumn:[[NSTableColumn alloc] initWithIdentifier:@"item"]];
		_tableView.dataSource = self;
		_tableView.delegate   = self;
		_tableView.target     = self;
		_tableView.action     = @selector(clicked:);
		_tableView.menu = [NSMenu new];
		_tableView.menu.delegate = self;

		NSScrollView* scrollView = [NSScrollView new];
		scrollView.documentView = _tableView;
		scrollView.hasVerticalScroller = YES;
		scrollView.autohidesScrollers = YES;
		scrollView.drawsBackground = NO;
		_view = scrollView;
	}
	return self;
}

- (void)setSnapshot:(history::snapshot_t const&)snapshot
{
	_snapshot = snapshot;
	[self rebuild];
	_countedBase = "";
	[self updateCounts];
}

// The rows: worktrees, then the base and the other local branches.
- (void)rebuild
{
	auto heading = [](NSString* title){
		HistorySidebarItem* item = [HistorySidebarItem new];
		item.heading = title;
		return item;
	};

	std::map<std::string, std::string> checkedOut; // branch → worktree folder
	NSMutableArray* items = [NSMutableArray array];
	for(auto const& worktree : _snapshot.worktrees)
	{
		if(worktree.bare)
			continue;
		if(!items.count)
			[items addObject:heading(@"Worktrees")];
		std::string folder = worktree.path.substr(worktree.path.rfind('/') + 1);
		HistorySidebarItem* item = [HistorySidebarItem new];
		item.path     = to_ns(worktree.path);
		item.commit   = worktree.head;
		item.ref      = worktree.branch;
		item.detached = worktree.branch.empty();
		if(worktree.branch.empty())
		{
			item.label = { history::label_t::detached, folder };
		}
		else
		{
			std::string branch = worktree.branch.substr(worktree.branch.compare(0, 11, "refs/heads/") == 0 ? 11 : 0);
			item.label = { history::label_t::branch, branch, folder };
			checkedOut[worktree.branch] = folder;
		}
		[items addObject:item];
	}

	std::string base = history::effective_base(_snapshot, _filter);
	NSMutableArray* branches = [NSMutableArray array];
	for(auto const& ref : _snapshot.refs)
	{
		if(ref.commit.empty() || (ref.kind != history::ref_kind_t::branch && ref.name != base))
			continue;
		HistorySidebarItem* item = [HistorySidebarItem new];
		history::label_t label = { ref.kind == history::ref_kind_t::branch ? history::label_t::branch : history::label_t::remote, ref.short_name() };
		auto worktree = checkedOut.find(ref.name);
		if(worktree != checkedOut.end())
			label.worktree = worktree->second;
		label.upstream_gone = ref.upstream_gone;
		item.label  = label;
		item.commit = ref.commit;
		item.ref    = ref.name;
		if(ref.name == base)
				[branches insertObject:item atIndex:0];
		else	[branches addObject:item];
	}
	if(branches.count)
	{
		[items addObject:heading(@"Branches")];
		[items addObjectsFromArray:branches];
	}

	_items = items;
	[_tableView reloadData];
}

- (void)setFilter:(history::filter_t)filter
{
	BOOL newBase = history::effective_base(_snapshot, filter) != history::effective_base(_snapshot, _filter);
	_filter = filter;
	if(newBase) // it moves to the top
		[self rebuild];
	[self updateCounts];
	[self redraw];
}

- (void)redraw
{
	for(NSInteger row = 0; row < _tableView.numberOfRows; ++row)
	{
		if(HistorySidebarCell* cell = [_tableView viewAtColumn:0 row:row makeIfNecessary:NO])
			[self configure:cell];
	}
}

- (void)changeFilter:(history::filter_t const&)filter
{
	self.filter = filter;
	[_delegate sidebarDidChangeFilter:self];
}

// MARK: - Ahead and behind the base

// Counts every local branch against the base, one at a time in the background.
- (void)updateCounts
{
	std::string base = history::effective_base(_snapshot, _filter);
	if(base == _countedBase)
		return;
	_countedBase = base;
	_counts.clear();
	NSUInteger generation = ++_countsGeneration;
	if(base.empty())
		return;

	NSString* git = _git, *commonDir = _commonDir;
	__weak HistorySidebar* weakSelf = self;
	for(auto const& ref : _snapshot.refs)
	{
		if(ref.kind != history::ref_kind_t::branch || ref.commit.empty() || ref.name == base)
			continue;
		std::string name = ref.name;
		dispatch_async(_countQueue, ^{
			HistorySidebar* sidebar = weakSelf;
			if(!sidebar || sidebar->_countsGeneration != generation) // superseded: skip git
				return;
			int ahead = 0, behind = 0;
			if(!history::ahead_behind(git, commonDir, base, name, &ahead, &behind))
				return;
			dispatch_async(dispatch_get_main_queue(), ^{
				HistorySidebar* sidebar = weakSelf;
				if(!sidebar || sidebar->_countsGeneration != generation)
					return;
				sidebar->_counts[name] = { ahead, behind };
				[sidebar redraw];
			});
		});
	}
}

- (NSString*)detailForItem:(HistorySidebarItem*)item
{
	if(item.detached)
		return @"detached";
	if(item.ref.empty() || item.path) // a worktree's branch: its counts are in Branches
		return nil;
	if(item.ref == history::effective_base(_snapshot, _filter))
		return @"base";
	auto counts = _counts.find(item.ref);
	if(counts == _counts.end())
		return nil;
	auto [ahead, behind] = counts->second;
	return ahead || behind ? [NSString stringWithFormat:@"↑%d ↓%d", ahead, behind] : @"=";
}

// MARK: - Clicks and the context menu

- (void)clicked:(id)sender
{
	[self clickRow:_tableView.clickedRow];
}

- (void)clickRow:(NSInteger)row
{
	if(row >= 0 && row < NSInteger(_items.count))
		[self selectItem:_items[row]];
}

- (void)selectItem:(HistorySidebarItem*)item
{
	if(!item.commit.empty())
		[_delegate sidebar:self selectCommit:item.commit];
}

- (void)menuNeedsUpdate:(NSMenu*)menu
{
	[menu removeAllItems];
	NSInteger row = _tableView.clickedRow;
	HistorySidebarItem* item = row >= 0 && row < NSInteger(_items.count) ? _items[row] : nil;
	if(item.path)
		[HistoryActions addWorktreeItemsTo:menu path:item.path worktrees:_snapshot.worktrees];
	if(item.ref.empty() || item.commit.empty())
		return;
	if(menu.numberOfItems)
		[menu addItem:NSMenuItem.separatorItem];
	NSMenuItem* menuItem = [menu addItemWithTitle:@"Use as Base Branch" action:@selector(useAsBase:) keyEquivalent:@""];
	menuItem.target = self;
	menuItem.representedObject = to_ns(item.ref);
	menuItem.state = item.ref == history::effective_base(_snapshot, _filter) ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)useAsBase:(NSMenuItem*)sender
{
	history::filter_t filter = _filter;
	filter.base = to_s(sender.representedObject);
	[self changeFilter:filter];
}

// MARK: - Table

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tableView
{
	return _items.count;
}

- (BOOL)tableView:(NSTableView*)tableView shouldSelectRow:(NSInteger)row
{
	return NO; // a click selects the commit in the graph
}

- (void)configure:(HistorySidebarCell*)cell
{
	HistorySidebarItem* item = cell.item;
	cell.color   = item.heading || item.commit.empty() ? nil : [_delegate sidebar:self colorOfCommit:item.commit];
	cell.detail  = item.heading ? nil : [self detailForItem:item];
	cell.text    = [self textForItem:item];
	cell.toolTip = item.path.stringByAbbreviatingWithTildeInPath;
	cell.needsDisplay = YES;
}

- (NSView*)tableView:(NSTableView*)tableView viewForTableColumn:(NSTableColumn*)tableColumn row:(NSInteger)row
{
	HistorySidebarCell* cell = [tableView makeViewWithIdentifier:@"cell" owner:nil];
	if(!cell)
	{
		cell = [HistorySidebarCell new];
		cell.identifier = @"cell";
	}
	HistorySidebarItem* item = _items[row];
	__weak HistorySidebar* weakSelf = self;
	cell.item  = item;
	cell.press = ^{ [weakSelf selectItem:item]; };
	[self configure:cell];
	return cell;
}

// MARK: - Text, for accessibility and tests

- (NSString*)textAtRow:(NSInteger)row
{
	return [self textForItem:_items[row]];
}

// The pill's text, then the detail; a heading's title.
- (NSString*)textForItem:(HistorySidebarItem*)item
{
	if(item.heading)
		return item.heading;
	NSString* text = to_ns(item.label.text);
	if(!item.label.worktree.empty() && item.label.worktree != item.label.text)
		text = [text stringByAppendingFormat:@" · %@", to_ns(item.label.worktree)];
	NSString* detail = [self detailForItem:item];
	return detail ? [text stringByAppendingFormat:@" %@", detail] : text;
}

- (NSColor*)colorAtRow:(NSInteger)row
{
	HistorySidebarItem* item = _items[row];
	return item.heading || item.commit.empty() ? nil : [_delegate sidebar:self colorOfCommit:item.commit];
}
@end
