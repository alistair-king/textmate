#import "HistorySidebar.h"
#import "git_repository.h"
#import "HistoryActions.h"
#import <ns/ns.h>
#include <map>

static NSInteger const kWorktreeSection = -1; // the other sections are ref_kind_t values

@interface HistorySidebarItem : NSObject
@property (nonatomic) NSString* title;
@property (nonatomic) NSString* key;      // full ref name, or a detached worktree's path; nil for a section
@property (nonatomic) NSInteger section;
@property (nonatomic) NSString* detail;
@property (nonatomic) NSString* toolTip;
@property (nonatomic) NSString* path;     // a worktree's folder
@property (nonatomic) BOOL commit;        // NO for a tag on a tree or blob
@property (nonatomic) NSArray<HistorySidebarItem*>* children; // sections only
@end

@implementation HistorySidebarItem
@end

@interface HistorySidebarCell : NSTableCellView
@property (nonatomic) NSButton* checkbox;
@property (nonatomic) NSTextField* detail;
@end

@implementation HistorySidebarCell
- (instancetype)init
{
	if(self = [super initWithFrame:NSZeroRect])
	{
		_checkbox = [NSButton checkboxWithTitle:@"" target:nil action:nil];
		NSTextField* label = [NSTextField labelWithString:@""];
		label.lineBreakMode = NSLineBreakByTruncatingTail;
		[label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
		self.textField = label;
		_detail = [NSTextField labelWithString:@""];
		_detail.font = [NSFont monospacedDigitSystemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightRegular];
		_detail.textColor = NSColor.secondaryLabelColor;
		[_detail setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

		NSStackView* stack = [NSStackView stackViewWithViews:@[ _checkbox, label, _detail ]];
		stack.spacing = 4;
		stack.translatesAutoresizingMaskIntoConstraints = NO;
		[self addSubview:stack];
		[NSLayoutConstraint activateConstraints:@[
			[stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:2],
			[stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4],
			[stack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
		]];
	}
	return self;
}
@end

@interface HistorySidebar () <NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate>
@end

@implementation HistorySidebar
{
	NSString* _git;
	NSString* _commonDir;
	NSOutlineView* _outlineView;
	NSArray<HistorySidebarItem*>* _sections;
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

		_outlineView = [NSOutlineView new];
		_outlineView.style = NSTableViewStyleSourceList;
		_outlineView.headerView = nil;
		_outlineView.floatsGroupRows = NO;
		NSTableColumn* column = [[NSTableColumn alloc] initWithIdentifier:@"item"];
		[_outlineView addTableColumn:column];
		_outlineView.outlineTableColumn = column;
		_outlineView.dataSource = self;
		_outlineView.delegate   = self;
		_outlineView.menu = [NSMenu new];
		_outlineView.menu.delegate = self;

		NSScrollView* scrollView = [NSScrollView new];
		scrollView.documentView = _outlineView;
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

	NSMutableArray* worktrees = [NSMutableArray array];
	for(auto const& worktree : snapshot.worktrees)
	{
		if(worktree.bare)
			continue;
		HistorySidebarItem* item = [HistorySidebarItem new];
		item.title   = to_ns(worktree.path).lastPathComponent;
		item.toolTip = to_ns(worktree.path).stringByAbbreviatingWithTildeInPath;
		item.path    = to_ns(worktree.path);
		item.section = kWorktreeSection;
		item.commit  = !worktree.head.empty();
		if(!worktree.branch.empty())
			item.key = to_ns(worktree.branch);
		else if(worktree.detached)
			item.key = to_ns(worktree.path);
		[worktrees addObject:item];
	}

	NSMutableArray* refs[3] = { [NSMutableArray array], [NSMutableArray array], [NSMutableArray array] };
	for(auto const& ref : snapshot.refs)
	{
		HistorySidebarItem* item = [HistorySidebarItem new];
		item.title   = to_ns(ref.short_name());
		item.key     = to_ns(ref.name);
		item.section = NSInteger(ref.kind);
		item.commit  = !ref.commit.empty();
		[refs[int(ref.kind)] addObject:item];
	}

	auto section = [](NSString* title, NSInteger kind, NSArray* children){
		HistorySidebarItem* item = [HistorySidebarItem new];
		item.title    = title;
		item.section  = kind;
		item.children = children;
		return item;
	};
	_sections = @[
		section(@"Worktrees",       kWorktreeSection,                    worktrees),
		section(@"Branches",        NSInteger(history::ref_kind_t::branch), refs[0]),
		section(@"Remote Branches", NSInteger(history::ref_kind_t::remote), refs[1]),
		section(@"Tags",            NSInteger(history::ref_kind_t::tag),    refs[2]),
	];
	[_outlineView reloadData];
	for(HistorySidebarItem* item in _sections)
	{
		if(item.section != NSInteger(history::ref_kind_t::tag) && item.section != NSInteger(history::ref_kind_t::remote)) // can be long
			[_outlineView expandItem:item];
	}
	_countedBase = "";
	[self updateCounts];
}

- (void)setFilter:(history::filter_t)filter
{
	_filter = filter;
	[self updateCounts];
	[self redraw];
}

- (void)redraw
{
	[_outlineView reloadDataForRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, _outlineView.numberOfRows)] columnIndexes:[NSIndexSet indexSetWithIndex:0]];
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
	if(!item.key)
		return item.section == kWorktreeSection ? nil : [NSString stringWithFormat:@"%lu", (unsigned long)item.children.count];
	if(!item.commit)
		return @"not a commit";
	std::string key = to_s(item.key);
	if(key == history::effective_base(_snapshot, _filter))
		return @"base";
	auto counts = _counts.find(key);
	if(counts == _counts.end())
		return item.section == kWorktreeSection && key.front() == '/' ? @"detached" : nil;
	auto [ahead, behind] = counts->second;
	return ahead || behind ? [NSString stringWithFormat:@"↑%d ↓%d", ahead, behind] : @"=";
}

// MARK: - Checkboxes

- (BOOL)isShown:(HistorySidebarItem*)item
{
	if(!item.key)
		return !_filter.hidden_kinds.count(history::ref_kind_t(item.section));
	return item.commit && !_filter.hidden.count(to_s(item.key));
}

- (BOOL)isEnabled:(HistorySidebarItem*)item
{
	if(!item.commit && item.key)
		return NO;
	if(item.section == kWorktreeSection)
		return ![item.key hasPrefix:@"refs/heads/"] || !_filter.hidden_kinds.count(history::ref_kind_t::branch);
	if(_filter.worktrees_only) // only the Worktrees section applies
		return NO;
	return !item.key || !_filter.hidden_kinds.count(history::ref_kind_t(item.section));
}

- (void)toggle:(NSButton*)sender
{
	HistorySidebarItem* item = [_outlineView itemAtRow:[_outlineView rowForView:sender]];
	if(!item)
		return;
	history::filter_t filter = _filter;
	BOOL show = sender.state == NSControlStateValueOn;
	if(!item.key)
	{
		if(show)
				filter.hidden_kinds.erase(history::ref_kind_t(item.section));
		else	filter.hidden_kinds.insert(history::ref_kind_t(item.section));
	}
	else
	{
		if(show)
				filter.hidden.erase(to_s(item.key));
		else	filter.hidden.insert(to_s(item.key));
	}
	[self changeFilter:filter];
}

// MARK: - Base branch

- (void)menuNeedsUpdate:(NSMenu*)menu
{
	[menu removeAllItems];
	HistorySidebarItem* item = [_outlineView itemAtRow:_outlineView.clickedRow];
	if(item.path)
		[HistoryActions addWorktreeItemsTo:menu path:item.path worktrees:_snapshot.worktrees];
	if(!item.commit || (![item.key hasPrefix:@"refs/heads/"] && ![item.key hasPrefix:@"refs/remotes/"]))
		return;
	if(menu.numberOfItems)
		[menu addItem:NSMenuItem.separatorItem];
	NSMenuItem* menuItem = [menu addItemWithTitle:@"Use as Base Branch" action:@selector(useAsBase:) keyEquivalent:@""];
	menuItem.target = self;
	menuItem.representedObject = item.key;
	menuItem.state = to_s(item.key) == history::effective_base(_snapshot, _filter) ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)useAsBase:(NSMenuItem*)sender
{
	history::filter_t filter = _filter;
	filter.base = to_s(sender.representedObject);
	[self changeFilter:filter];
}

// MARK: - Outline

- (NSInteger)outlineView:(NSOutlineView*)outlineView numberOfChildrenOfItem:(HistorySidebarItem*)item
{
	return item ? item.children.count : _sections.count;
}

- (id)outlineView:(NSOutlineView*)outlineView child:(NSInteger)index ofItem:(HistorySidebarItem*)item
{
	return item ? item.children[index] : _sections[index];
}

- (BOOL)outlineView:(NSOutlineView*)outlineView isItemExpandable:(HistorySidebarItem*)item
{
	return item.children.count > 0;
}

- (BOOL)outlineView:(NSOutlineView*)outlineView shouldSelectItem:(id)item
{
	return NO;
}

- (NSView*)outlineView:(NSOutlineView*)outlineView viewForTableColumn:(NSTableColumn*)tableColumn item:(HistorySidebarItem*)item
{
	HistorySidebarCell* cell = [outlineView makeViewWithIdentifier:@"cell" owner:nil];
	if(!cell)
	{
		cell = [HistorySidebarCell new];
		cell.identifier = @"cell";
		cell.checkbox.target = self;
		cell.checkbox.action = @selector(toggle:);
	}
	BOOL section = item.key == nil;
	cell.textField.stringValue = item.title;
	cell.textField.font = section ? [NSFont systemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightSemibold] : [NSFont systemFontOfSize:NSFont.systemFontSize];
	cell.textField.textColor = section ? NSColor.secondaryLabelColor : NSColor.labelColor;
	cell.toolTip = item.toolTip;
	cell.checkbox.hidden  = section && item.section == kWorktreeSection;
	cell.checkbox.state   = [self isShown:item] ? NSControlStateValueOn : NSControlStateValueOff;
	cell.checkbox.enabled = [self isEnabled:item];
	cell.detail.stringValue = [self detailForItem:item] ?: @"";
	cell.detail.hidden = cell.detail.stringValue.length == 0;
	return cell;
}
@end
