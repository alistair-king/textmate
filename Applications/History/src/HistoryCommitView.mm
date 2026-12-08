#import "HistoryCommitView.h"
#import <ns/ns.h>

static NSString* const kSelectScheme = @"history-commit";
static NSString* const kShowScheme   = @"history-show";
static NSUserInterfaceItemIdentifier const kStatusColumn  = @"status";
static NSUserInterfaceItemIdentifier const kFileColumn    = @"file";
static NSUserInterfaceItemIdentifier const kAddedColumn   = @"added";
static NSUserInterfaceItemIdentifier const kDeletedColumn = @"deleted";

@interface HistoryCommitView () <NSTextViewDelegate, NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation HistoryCommitView
{
	NSTextView* _textView;                     // the message, fields and a line about the files
	NSSplitView* _split;                       // the text | the files
	NSScrollView* _filesScrollView;
	NSView* _filesPane;                        // the table, inset from the edges
	NSTableView* _filesTable;
	BOOL _positioned;                          // the divider has its first position
	BOOL _reloadingFiles;                      // selection changes are the reload's, not the user's
	std::string _commit;                       // shown; empty for none
	std::vector<history::file_change_t> _files;
	BOOL _counts;                              // the files have line counts
}

- (instancetype)initWithFrame:(NSRect)frame
{
	if(self = [super initWithFrame:frame])
	{
		NSScrollView* scrollView = [NSTextView scrollableTextView];
		_textView = scrollView.documentView;
		_textView.editable = NO;
		_textView.selectable = YES;
		_textView.textContainerInset = NSMakeSize(10, 8);
		_textView.delegate = self;
		_textView.linkTextAttributes = @{ NSForegroundColorAttributeName: NSColor.linkColor, NSCursorAttributeName: NSCursor.pointingHandCursor };

		_filesTable = [NSTableView new];
		_filesTable.dataSource = self;
		_filesTable.delegate   = self;
		_filesTable.usesAlternatingRowBackgroundColors = YES;
		_filesTable.style = NSTableViewStyleFullWidth;
		_filesTable.rowSizeStyle = NSTableViewRowSizeStyleCustom;
		_filesTable.rowHeight = 24; // space above and below the centred text
		_filesTable.intercellSpacing = NSMakeSize(6, 0);
		_filesTable.columnAutoresizingStyle = NSTableViewUniformColumnAutoresizingStyle; // only the file column resizes
		for(NSArray* spec in @[ @[ kStatusColumn, @"", @22 ], @[ kFileColumn, @"File", @200 ], @[ kAddedColumn, @"+", @44 ], @[ kDeletedColumn, @"−", @44 ] ])
		{
			NSTableColumn* column = [[NSTableColumn alloc] initWithIdentifier:spec[0]];
			column.title = spec[1];
			column.width = [spec[2] doubleValue];
			if(spec[0] != kFileColumn)
				column.resizingMask = NSTableColumnNoResizing;
			if(spec[0] == kAddedColumn || spec[0] == kDeletedColumn)
				column.headerCell.alignment = NSTextAlignmentRight;
			[_filesTable addTableColumn:column];
		}
		_filesScrollView = [NSScrollView new];
		_filesScrollView.documentView = _filesTable;
		_filesScrollView.hasVerticalScroller = YES;
		_filesScrollView.borderType = NSBezelBorder;
		_filesScrollView.translatesAutoresizingMaskIntoConstraints = NO;
		_filesPane = [NSView new];
		[_filesPane addSubview:_filesScrollView];
		[NSLayoutConstraint activateConstraints:@[ // the message's text inset at the sides
			[_filesScrollView.topAnchor constraintEqualToAnchor:_filesPane.topAnchor constant:14], // apart from the message
			[_filesScrollView.bottomAnchor constraintEqualToAnchor:_filesPane.bottomAnchor constant:-10],
			[_filesScrollView.leadingAnchor constraintEqualToAnchor:_filesPane.leadingAnchor constant:10],
			[_filesScrollView.trailingAnchor constraintEqualToAnchor:_filesPane.trailingAnchor constant:-10],
		]];

		_split = [NSSplitView new];
		_split.vertical = NO;
		_split.dividerStyle = NSSplitViewDividerStyleThin;
		[_split addArrangedSubview:scrollView];
		[_split addArrangedSubview:_filesPane];
		[_split setHoldingPriority:NSLayoutPriorityDefaultLow + 10 forSubviewAtIndex:0]; // the files take resizing
		[scrollView.heightAnchor constraintGreaterThanOrEqualToConstant:60].active = YES;
		[_filesPane.heightAnchor constraintGreaterThanOrEqualToConstant:60].active = YES;
		_split.translatesAutoresizingMaskIntoConstraints = NO;
		[self addSubview:_split];
		[NSLayoutConstraint activateConstraints:@[
			[_split.topAnchor constraintEqualToAnchor:self.topAnchor],
			[_split.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
			[_split.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
			[_split.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
		]];
		[self showCommit:nullptr detail:nullptr parents:{ }];
	}
	return self;
}

- (NSString*)string
{
	return _textView.string;
}

- (NSTableView*)fileTableView
{
	return _filesTable;
}

// The divider's first position, once there is a height to divide; saved after.
- (void)layout
{
	[super layout];
	if(_positioned || NSHeight(_split.bounds) < 1)
		return;
	_positioned = YES;
	[_split setPosition:round(NSHeight(_split.bounds) * 0.45) ofDividerAtIndex:0];
	_split.autosaveName = @"HistoryCommitFilesSplitView";
}

static NSString* FormatDate (int64_t seconds)
{
	return [NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:seconds] dateStyle:NSDateFormatterLongStyle timeStyle:NSDateFormatterShortStyle];
}

- (void)showCommit:(history::commit_t const*)commit detail:(history::commit_detail_t const*)detail parents:(std::vector<history::parent_t> const&)parents
{
	NSFont* font      = [NSFont systemFontOfSize:NSFont.systemFontSize];
	NSFont* bold      = [NSFont boldSystemFontOfSize:NSFont.systemFontSize + 1];
	NSFont* mono      = [NSFont monospacedSystemFontOfSize:NSFont.smallSystemFontSize + 1 weight:NSFontWeightRegular];
	NSMutableParagraphStyle* fields = [NSMutableParagraphStyle new];
	fields.tabStops = @[ [[NSTextTab alloc] initWithTextAlignment:NSTextAlignmentLeft location:80 options:@{ }] ];
	fields.headIndent = 80;
	NSDictionary* plain     = @{ NSFontAttributeName: font, NSForegroundColorAttributeName: NSColor.labelColor };
	NSDictionary* secondary = @{ NSFontAttributeName: font, NSForegroundColorAttributeName: NSColor.secondaryLabelColor };

	NSMutableAttributedString* text = [NSMutableAttributedString new];
	auto append = [&](NSString* string, NSDictionary* attributes){
		[text appendAttributedString:[[NSAttributedString alloc] initWithString:string attributes:attributes]];
	};

	if(!commit || commit->id != _commit)
		_selectedFile = -1;
	_commit = commit ? commit->id : std::string();
	_files.clear();
	if(!commit)
	{
		append(@"No commit selected", secondary);
		[_textView.textStorage setAttributedString:text];
		[self reloadFiles];
		return;
	}

	// The message: its subject in bold.
	std::string message = detail && detail->message_available ? detail->message : commit->subject;
	size_t newline = message.find('\n');
	append(to_ns(message.substr(0, newline)), @{ NSFontAttributeName: bold, NSForegroundColorAttributeName: NSColor.labelColor });
	if(newline != std::string::npos)
		append(to_ns(message.substr(newline)), plain);
	append(@"\n\n", plain);

	// Fields, labels in a column.
	auto field = [&](NSString* label, NSAttributedString* value){
		NSUInteger start = text.length;
		append([label stringByAppendingString:@"\t"], secondary);
		[text appendAttributedString:value];
		append(@"\n", plain);
		[text addAttribute:NSParagraphStyleAttributeName value:fields range:NSMakeRange(start, text.length - start)];
	};
	auto string = [&](NSString* value, NSDictionary* attributes = nil){
		return [[NSAttributedString alloc] initWithString:value attributes:attributes ?: plain];
	};

	field(@"Author", string([NSString stringWithFormat:@"%@ <%@>, %@", to_ns(commit->author), to_ns(commit->author_email), FormatDate(commit->author_time)]));
	if(commit->committer != commit->author || commit->commit_time != commit->author_time)
		field(@"Committer", string([NSString stringWithFormat:@"%@, %@", to_ns(commit->committer), FormatDate(commit->commit_time)]));
	field(@"Commit", string(to_ns(commit->id), @{ NSFontAttributeName: mono, NSForegroundColorAttributeName: NSColor.labelColor }));

	for(size_t i = 0; i < parents.size(); ++i)
	{
		auto const& parent = parents[i];
		NSMutableAttributedString* value = [NSMutableAttributedString new];
		NSString* shortID = to_ns(parent.id.substr(0, 8));
		if(parent.state == history::parent_t::in_view)
		{
			NSURL* url = [NSURL URLWithString:[NSString stringWithFormat:@"%@:%s", kSelectScheme, parent.id.c_str()]];
			[value appendAttributedString:string(shortID, @{ NSFontAttributeName: mono, NSLinkAttributeName: url })];
			if(!parent.subject.empty())
				[value appendAttributedString:string([@"  " stringByAppendingString:to_ns(parent.subject)])];
		}
		else
		{
			[value appendAttributedString:string(shortID, @{ NSFontAttributeName: mono, NSForegroundColorAttributeName: NSColor.secondaryLabelColor })];
			if(parent.state == history::parent_t::checking)
			{
				[value appendAttributedString:string(@"  …", secondary)];
			}
			else
			{
				NSURL* url = [NSURL URLWithString:[NSString stringWithFormat:@"%@:%s", kShowScheme, parent.id.c_str()]];
				[value appendAttributedString:string(@"  not in this view — ", secondary)];
				[value appendAttributedString:string(@"Show", @{ NSFontAttributeName: font, NSLinkAttributeName: url })];
			}
		}
		field(i == 0 ? (parents.size() == 1 ? @"Parent" : @"Parents") : @"", value);
	}

	// Changed files.
	append(@"\n", plain);
	if(!detail)
	{
		append(@"Reading changes…", secondary);
	}
	else if(!detail->files_available)
	{
		append(@"Changed files aren’t available: this partial clone is missing the commit’s trees.", secondary);
	}
	else
	{
		NSString* against = commit->parents.size() > 1 ? @" against the first parent" : @"";
		append([NSString stringWithFormat:@"%zu changed file%@%@\n", detail->files.size(), detail->files.size() == 1 ? @"" : @"s", against], secondary);
		if(!detail->counts_available)
			append(@"Line counts aren’t available, and renames show as a deletion and an addition: this partial clone is missing file contents.\n", secondary);
		_files  = detail->files;
		_counts = detail->counts_available;
	}
	while(text.length && [text.string characterAtIndex:text.length - 1] == '\n')
		[text deleteCharactersInRange:NSMakeRange(text.length - 1, 1)];
	[_textView.textStorage setAttributedString:text];
	[_textView scrollRangeToVisible:NSMakeRange(0, 0)];
	[self reloadFiles];
}

// The table shows _files, keeping the selected one; hidden without files.
- (void)reloadFiles
{
	_reloadingFiles = YES;
	[_filesTable reloadData];
	if(_selectedFile >= 0 && size_t(_selectedFile) < _files.size())
		[_filesTable selectRowIndexes:[NSIndexSet indexSetWithIndex:_selectedFile] byExtendingSelection:NO];
	else
		[_filesTable deselectAll:nil];
	_reloadingFiles = NO;
	_filesPane.hidden = _files.empty();
}

- (void)selectFile:(NSInteger)index
{
	if(index < 0 || size_t(index) >= _files.size())
		return;
	if(_filesTable.selectedRow == index) // no change for the table to report: tell the delegate here
	{
		_selectedFile = index;
		[_delegate commitView:self selectFile:_files[index]];
		return;
	}
	[_filesTable selectRowIndexes:[NSIndexSet indexSetWithIndex:index] byExtendingSelection:NO];
	[_filesTable scrollRowToVisible:index];
}

// MARK: - Files table

- (NSInteger)numberOfRowsInTableView:(NSTableView*)tableView
{
	return _files.size();
}

- (NSView*)tableView:(NSTableView*)tableView viewForTableColumn:(NSTableColumn*)column row:(NSInteger)row
{
	NSTableCellView* cell = [tableView makeViewWithIdentifier:column.identifier owner:self];
	if(!cell) // the text centred vertically in its row
	{
		cell = [NSTableCellView new];
		cell.identifier = column.identifier;
		NSTextField* label = [NSTextField labelWithString:@""];
		label.maximumNumberOfLines = 1;
		label.cell.usesSingleLineMode = YES;
		[label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
		label.translatesAutoresizingMaskIntoConstraints = NO;
		[cell addSubview:label];
		cell.textField = label;
		[NSLayoutConstraint activateConstraints:@[
			[label.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor],
			[label.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor],
			[label.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
		]];
	}
	NSTextField* field = cell.textField;
	auto const& file = _files[row];
	NSFont* mono = [NSFont monospacedSystemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightRegular];
	// An attributed string's paragraph style, not the field's settings, decides wrapping and alignment.
	NSMutableParagraphStyle* paragraph = [NSMutableParagraphStyle new];
	paragraph.lineBreakMode = column.identifier == kFileColumn ? NSLineBreakByTruncatingMiddle : NSLineBreakByClipping;
	paragraph.alignment = column.identifier == kAddedColumn || column.identifier == kDeletedColumn ? NSTextAlignmentRight : NSTextAlignmentLeft;
	auto string = [&](NSString* text, NSColor* color){
		return [[NSAttributedString alloc] initWithString:text attributes:@{ NSFontAttributeName: mono, NSForegroundColorAttributeName: color, NSParagraphStyleAttributeName: paragraph }];
	};
	NSString* path = to_ns(file.path);
	field.toolTip = nil;
	if(column.identifier == kStatusColumn)
	{
		field.attributedStringValue = string([NSString stringWithFormat:@"%c", file.status], file.status == 'A' ? NSColor.systemGreenColor : file.status == 'D' ? NSColor.systemRedColor : NSColor.secondaryLabelColor);
	}
	else if(column.identifier == kFileColumn)
	{
		NSMutableAttributedString* value = [NSMutableAttributedString new];
		if(!file.old_path.empty())
			[value appendAttributedString:string([to_ns(file.old_path) stringByAppendingString:@" → "], NSColor.secondaryLabelColor)];
		[value appendAttributedString:string(path, NSColor.labelColor)];
		field.attributedStringValue = value;
		field.toolTip = value.string;
	}
	else if(column.identifier == kAddedColumn)
	{
		field.attributedStringValue = file.binary ? string(@"binary", NSColor.secondaryLabelColor) : string(_counts ? [NSString stringWithFormat:@"%d", file.added] : @"", NSColor.systemGreenColor);
	}
	else
	{
		field.attributedStringValue = string(_counts && !file.binary ? [NSString stringWithFormat:@"%d", file.deleted] : @"", NSColor.systemRedColor);
	}
	return cell;
}

- (void)tableViewSelectionDidChange:(NSNotification*)notification
{
	if(_reloadingFiles)
		return;
	NSInteger row = _filesTable.selectedRow;
	_selectedFile = row >= 0 && size_t(row) < _files.size() ? row : -1;
	if(_selectedFile >= 0)
		[_delegate commitView:self selectFile:_files[_selectedFile]];
}

- (BOOL)textView:(NSTextView*)textView clickedOnLink:(id)link atIndex:(NSUInteger)charIndex
{
	NSURL* url = [link isKindOfClass:NSURL.class] ? link : nil;
	std::string commit = to_s(url.resourceSpecifier ?: @"");
	if([url.scheme isEqualToString:kSelectScheme])
		[_delegate commitView:self selectCommit:commit];
	else if([url.scheme isEqualToString:kShowScheme])
		[_delegate commitView:self showCommit:commit];
	else
		return NO;
	return YES;
}
@end
