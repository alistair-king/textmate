#ifndef HISTORY_GRAPH_H_Q7C4VJ9N
#define HISTORY_GRAPH_H_Q7C4VJ9N

#include <string>
#include <vector>

// Lane layout for the commit graph: each commit gets a column, and each row
// records the line segments drawn in it, so a row is drawn without looking at
// any other. Commits are added in topological order (children first), as
// `git log --topo-order` prints them, and laid out as they arrive.
//
// The algorithm is git's own (graph.c, graph_update_columns): a column holds
// the commit it expects next; a commit takes the leftmost column expecting it
// (other columns expecting it join it), or a free column if none does (a
// branch tip). Its first parent continues its column; another parent joins a
// column already expecting it, or takes a free one. Columns keep their place;
// a freed column is reused, and free columns at the right end are dropped.
//
// A spine (the base branch's commit) has the first column from the start:
// reserved and drawn empty until that commit arrives, then its first-parent
// line, which keeps the column because a commit takes the leftmost one
// expecting it. A merge's edge to the spine's commit takes a lane of its own,
// so nothing is drawn in the reserved column.

namespace history {

	// A line in one half of a row: from column `from` at the half's top to
	// column `to` at its bottom. The upper half ends, and the lower half starts,
	// at the commit's dot.
	struct segment_t
	{
		int from, to;
		int color; // the lane's colour index, stable for as long as the lane lives
		bool operator== (segment_t const& rhs) const { return from == rhs.from && to == rhs.to && color == rhs.color; }
	};

	struct graph_row_t
	{
		int column = 0;                 // where the commit's dot is
		int color  = 0;                 // the colour of the commit's lane
		std::vector<segment_t> upper;   // lanes coming in: passing by (from == to) or joining the dot (to == column)
		std::vector<segment_t> lower;   // lanes going on: passing by (from == to) or leaving the dot (from == column)
		int width = 0;                  // columns used in this row
	};

	// The parents the graph draws: in first-parent mode only the first, as git
	// log's own graph does. A commit keeps all its parents for its details.
	std::vector<std::string> graph_parents (std::vector<std::string> const& parents, bool firstParent);

	struct graph_layout_t
	{
		explicit graph_layout_t (std::string const& spine = "");
		graph_row_t add (std::string const& commit, std::vector<std::string> const& graphParents);

	private:
		struct lane_t { std::string expects; int color = 0; bool reserved = false; }; // free when `expects` is empty; reserved for the spine, undrawn
		int free_lane (std::vector<lane_t> const& lanes) const;
		std::vector<lane_t> _lanes;
		int _nextColor = 0;
	};

} /* history */

#endif /* end of include guard: HISTORY_GRAPH_H_Q7C4VJ9N */
