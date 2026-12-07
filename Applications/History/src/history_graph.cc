#include "history_graph.h"
#include <algorithm>

namespace history {

	std::vector<std::string> graph_parents (std::vector<std::string> const& parents, bool firstParent)
	{
		if(firstParent && parents.size() > 1)
			return { parents.front() };
		return parents;
	}

	graph_layout_t::graph_layout_t (std::string const& spine)
	{
		if(!spine.empty())
			_lanes.push_back({ spine, _nextColor++, true });
	}

	int graph_layout_t::free_lane (std::vector<lane_t> const& lanes) const
	{
		for(size_t i = 0; i < lanes.size(); ++i)
		{
			if(lanes[i].expects.empty())
				return int(i);
		}
		return int(lanes.size());
	}

	graph_row_t graph_layout_t::add (std::string const& commit, std::vector<std::string> const& graphParents)
	{
		graph_row_t row;

		// Upper half: the commit takes the leftmost lane expecting it; any others join it.
		int column = -1;
		for(size_t i = 0; i < _lanes.size(); ++i)
		{
			if(_lanes[i].expects == commit && column == -1)
				column = int(i);
		}
		if(column == -1) // nothing expects it: a branch tip, in a free lane
		{
			column = free_lane(_lanes);
			if(column == int(_lanes.size()))
				_lanes.emplace_back();
			_lanes[column].color = _nextColor++;
		}
		for(size_t i = 0; i < _lanes.size(); ++i)
		{
			if(_lanes[i].expects.empty())
				continue;
			if(_lanes[i].reserved)
				continue; // the spine has not arrived: nothing to draw
			if(_lanes[i].expects == commit)
			{
				row.upper.push_back({ int(i), column, _lanes[i].color });
				if(int(i) != column)
					_lanes[i].expects.clear();
			}
			else
			{
				row.upper.push_back({ int(i), int(i), _lanes[i].color });
			}
		}
		_lanes[column].reserved = false;
		row.column = column;
		row.color  = _lanes[column].color;

		// Lower half: the first parent continues the commit's lane; another parent
		// joins a lane already expecting it, or takes a free one.
		// Lanes created at this dot start there: they have no line from above.
		std::vector<bool> created(_lanes.size(), false);
		_lanes[column].expects = graphParents.empty() ? std::string() : graphParents.front();
		for(size_t p = 1; p < graphParents.size(); ++p)
		{
			int target = -1;
			for(size_t i = 0; i < _lanes.size() && target == -1; ++i)
			{
				if(_lanes[i].expects == graphParents[p] && !_lanes[i].reserved)
					target = int(i);
			}
			if(target == -1)
			{
				target = free_lane(_lanes);
				if(target == int(_lanes.size()))
				{
					_lanes.emplace_back();
					created.push_back(false);
				}
				_lanes[target] = { graphParents[p], _nextColor++ };
				created[target] = true;
			}
			row.lower.push_back({ column, target, _lanes[target].color });
		}
		for(size_t i = 0; i < _lanes.size(); ++i)
		{
			if(_lanes[i].expects.empty() || _lanes[i].reserved)
				continue;
			if(int(i) == column)
				row.lower.insert(row.lower.begin(), { column, column, _lanes[i].color });
			else if(!created[i]) // passing by; it may also take an edge from the dot
				row.lower.push_back({ int(i), int(i), _lanes[i].color });
		}

		while(!_lanes.empty() && _lanes.back().expects.empty())
			_lanes.pop_back();

		int width = column + 1;
		for(auto const& segment : row.upper)
			width = std::max(width, std::max(segment.from, segment.to) + 1);
		for(auto const& segment : row.lower)
			width = std::max(width, std::max(segment.from, segment.to) + 1);
		row.width = width;
		return row;
	}

} /* history */
