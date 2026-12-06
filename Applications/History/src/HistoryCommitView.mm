#import "HistoryCommitView.h"
#import <ns/ns.h>

static NSString* const kSelectScheme = @"history-commit";
static NSString* const kShowScheme   = @"history-show";

@interface HistoryCommitView () <NSTextViewDelegate>
@end

@implementation HistoryCommitView
{
	NSTextView* _textView;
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
		scrollView.translatesAutoresizingMaskIntoConstraints = NO;
		[self addSubview:scrollView];
		[NSLayoutConstraint activateConstraints:@[
			[scrollView.topAnchor constraintEqualToAnchor:self.topAnchor],
			[scrollView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
			[scrollView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
			[scrollView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
		]];
		[self showCommit:nullptr detail:nullptr parents:{ }];
	}
	return self;
}

- (NSString*)string
{
	return _textView.string;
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

	if(!commit)
	{
		append(@"No commit selected", secondary);
		[_textView.textStorage setAttributedString:text];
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
		NSDictionary* added   = @{ NSFontAttributeName: mono, NSForegroundColorAttributeName: NSColor.systemGreenColor };
		NSDictionary* deleted = @{ NSFontAttributeName: mono, NSForegroundColorAttributeName: NSColor.systemRedColor };
		NSDictionary* code    = @{ NSFontAttributeName: mono, NSForegroundColorAttributeName: NSColor.labelColor };
		NSDictionary* dim     = @{ NSFontAttributeName: mono, NSForegroundColorAttributeName: NSColor.secondaryLabelColor };
		for(auto const& file : detail->files)
		{
			append([NSString stringWithFormat:@"%c  ", file.status], file.status == 'A' ? added : file.status == 'D' ? deleted : dim);
			if(!file.old_path.empty())
				append([NSString stringWithFormat:@"%@ → ", to_ns(file.old_path)], dim);
			append(to_ns(file.path), code);
			if(file.binary)
			{
				append(@"  binary", dim);
			}
			else if(detail->counts_available)
			{
				append([NSString stringWithFormat:@"  +%d", file.added], added);
				append([NSString stringWithFormat:@" −%d", file.deleted], deleted);
			}
			append(@"\n", code);
		}
	}
	[_textView.textStorage setAttributedString:text];
	[_textView scrollRangeToVisible:NSMakeRange(0, 0)];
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
