#import "HistoryGraphView.h"
#import <ns/ns.h>

CGFloat const kHistoryLaneWidth = 14;

NSColor* HistoryLaneColor (int color)
{
	static NSArray<NSColor*>* palette = @[ NSColor.systemBlueColor, NSColor.systemPinkColor, NSColor.systemGreenColor, NSColor.systemOrangeColor, NSColor.systemPurpleColor, NSColor.systemTealColor, NSColor.systemRedColor, NSColor.systemYellowColor, NSColor.systemIndigoColor, NSColor.systemBrownColor ];
	return palette[(color % palette.count + palette.count) % palette.count];
}

static CGFloat LaneX (int column)
{
	return 6 + column * kHistoryLaneWidth + kHistoryLaneWidth / 2;
}

@implementation HistoryLanesView
- (BOOL)isFlipped { return YES; }

- (void)setRow:(history::graph_row_t)row
{
	_row = row;
	self.needsDisplay = YES;
}

// A line from (x1, y1) to (x2, y2), curving with vertical ends when it bends.
static void StrokeSegment (CGFloat x1, CGFloat y1, CGFloat x2, CGFloat y2, NSColor* color)
{
	NSBezierPath* path = [NSBezierPath bezierPath];
	path.lineWidth = 2;
	[path moveToPoint:NSMakePoint(x1, y1)];
	if(x1 == x2)
			[path lineToPoint:NSMakePoint(x2, y2)];
	else	[path curveToPoint:NSMakePoint(x2, y2) controlPoint1:NSMakePoint(x1, (y1 + y2) / 2) controlPoint2:NSMakePoint(x2, (y1 + y2) / 2)];
	[color setStroke];
	[path stroke];
}

- (void)drawRect:(NSRect)dirtyRect
{
	CGFloat height = NSHeight(self.bounds), middle = height / 2;
	for(auto const& segment : _row.upper)
		StrokeSegment(LaneX(segment.from), 0, LaneX(segment.to), middle, HistoryLaneColor(segment.color));
	for(auto const& segment : _row.lower)
		StrokeSegment(LaneX(segment.from), middle, LaneX(segment.to), height, HistoryLaneColor(segment.color));

	CGFloat radius = 4.5;
	NSRect dot = NSMakeRect(LaneX(_row.column) - radius, middle - radius, 2 * radius, 2 * radius);
	NSBezierPath* circle = [NSBezierPath bezierPathWithOvalInRect:dot];
	if(_merge) // hollow, as a merge only joins lines
	{
		[NSColor.textBackgroundColor setFill];
		[circle fill];
		circle.lineWidth = 2;
		[HistoryLaneColor(_row.color) setStroke];
		[circle stroke];
	}
	else
	{
		[HistoryLaneColor(_row.color) setFill];
		[circle fill];
	}
}
@end

@implementation HistoryDescriptionView
- (BOOL)isFlipped { return YES; }

- (void)setLabels:(std::vector<history::label_t>)labels
{
	_labels = labels;
	self.needsDisplay = YES;
}

- (void)setSubject:(NSString*)subject
{
	_subject = [subject copy];
	self.needsDisplay = YES;
}

static NSString* LabelText (history::label_t const& label)
{
	NSMutableString* text = [to_ns(label.text) mutableCopy];
	if(!label.worktree.empty() && label.worktree != label.text)
		[text appendFormat:@" · %@", to_ns(label.worktree)];
	if(label.upstream_gone)
		[text appendString:@" ⊘"];
	if(label.ahead)
		[text appendFormat:@" ↑%d", label.ahead];
	if(label.behind)
		[text appendFormat:@" ↓%d", label.behind];
	return text;
}

CGFloat const kHistoryLabelHeight = 16;

CGFloat HistoryDrawLabel (history::label_t const& label, NSColor* lane, NSPoint origin, CGFloat maxWidth)
{
	lane = lane ?: NSColor.systemGrayColor;
	NSFont* font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightMedium];
	NSString* symbol = label.kind == history::label_t::tag ? @"tag.fill" : !label.worktree.empty() || label.kind == history::label_t::detached ? @"folder.fill" : label.kind == history::label_t::remote ? @"cloud" : nil;
	NSColor* fill = label.kind == history::label_t::tag ? NSColor.quaternaryLabelColor : label.kind == history::label_t::remote ? NSColor.clearColor : [lane colorWithAlphaComponent:label.worktree.empty() && label.kind != history::label_t::detached ? 0.25 : 0.45];
	NSColor* stroke = label.kind == history::label_t::remote ? [lane colorWithAlphaComponent:0.7] : nil;

	NSMutableParagraphStyle* style = [NSMutableParagraphStyle new];
	style.lineBreakMode = NSLineBreakByTruncatingTail;
	NSDictionary* attributes = @{ NSFontAttributeName: font, NSForegroundColorAttributeName: NSColor.labelColor, NSParagraphStyleAttributeName: style };
	NSString* text = LabelText(label);
	CGFloat textWidth = ceil([text sizeWithAttributes:attributes].width);
	CGFloat iconWidth = symbol ? 13 : 0;
	NSRect pill = NSMakeRect(origin.x, origin.y, MIN(textWidth + iconWidth + 12, maxWidth), kHistoryLabelHeight);
	NSBezierPath* path = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(pill, 0.5, 0.5) xRadius:4 yRadius:4];
	[fill setFill];
	[path fill];
	if(stroke)
	{
		[stroke setStroke];
		[path stroke];
	}
	CGFloat textX = NSMinX(pill) + 6;
	if(symbol)
	{
		NSImage* image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
		NSImageSymbolConfiguration* configuration = [NSImageSymbolConfiguration configurationWithPointSize:9 weight:NSFontWeightMedium];
		image = [image imageWithSymbolConfiguration:configuration];
		NSSize size = image.size;
		[image drawInRect:NSMakeRect(textX, NSMidY(pill) - size.height / 2, size.width, size.height) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:0.8 respectFlipped:YES hints:nil];
		textX += iconWidth;
	}
	[text drawInRect:NSMakeRect(textX, NSMinY(pill) + 1, NSMaxX(pill) - textX - 6, kHistoryLabelHeight) withAttributes:attributes];
	return NSWidth(pill);
}

- (void)drawRect:(NSRect)dirtyRect
{
	NSRect bounds = self.bounds;
	CGFloat x = 2, y = floor((NSHeight(bounds) - kHistoryLabelHeight) / 2);
	for(auto const& label : _labels)
	{
		if(x > NSWidth(bounds) / 2)
			break; // leave room for the subject
		x += HistoryDrawLabel(label, HistoryLaneColor(_laneColor), NSMakePoint(x, y), 220) + 4;
	}

	NSMutableParagraphStyle* style = [NSMutableParagraphStyle new];
	style.lineBreakMode = NSLineBreakByTruncatingTail;
	NSDictionary* attributes = @{ NSFontAttributeName: [NSFont systemFontOfSize:NSFont.systemFontSize], NSForegroundColorAttributeName: NSColor.labelColor, NSParagraphStyleAttributeName: style };
	CGFloat textHeight = ceil([NSFont systemFontOfSize:NSFont.systemFontSize].boundingRectForFont.size.height);
	[_subject drawInRect:NSMakeRect(x + 2, floor((NSHeight(bounds) - textHeight) / 2), NSWidth(bounds) - x - 4, textHeight) withAttributes:attributes];
}
@end
