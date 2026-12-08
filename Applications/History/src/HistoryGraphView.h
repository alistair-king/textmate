#import <Cocoa/Cocoa.h>
#import "HistoryModel.h"

// The colour of a lane's colour index.
NSColor* HistoryLaneColor (int color);

extern CGFloat const kHistoryLaneWidth;

// Draws `label` as a pill at `origin` (top left, flipped), no wider than
// `maxWidth`, in `lane` (nil: grey, for a branch whose lane isn't known yet),
// as the graph and the sidebar show it. Returns the pill's width.
CGFloat HistoryDrawLabel (history::label_t const& label, NSColor* lane, NSPoint origin, CGFloat maxWidth);
extern CGFloat const kHistoryLabelHeight;

// One row's lanes and dot (history::graph_row_t), drawn on its own.
@interface HistoryLanesView : NSView
@property (nonatomic) history::graph_row_t row;
@property (nonatomic) BOOL merge; // the commit has more than one graph parent
@end

// A commit's labels as pills (worktrees, branches, remote branches, tags),
// then its subject.
@interface HistoryDescriptionView : NSView
@property (nonatomic) std::vector<history::label_t> labels;
@property (nonatomic) int laneColor; // branch pills take the commit's lane colour
@property (nonatomic, copy) NSString* subject;
@end
