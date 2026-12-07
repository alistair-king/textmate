#include "../src/history_graph.h"
#include <algorithm>
#include <map>
#include <random>
#include <set>

struct node_t { std::string id; std::vector<std::string> parents; };

static std::vector<history::graph_row_t> Layout (std::vector<node_t> const& nodes, std::string const& spine = "")
{
	history::graph_layout_t layout(spine);
	std::vector<history::graph_row_t> rows;
	for(auto const& node : nodes)
		rows.push_back(layout.add(node.id, node.parents));
	return rows;
}

// Every invariant a drawn graph needs; returns "" or what failed.
static std::string Validate (std::vector<node_t> const& nodes, std::vector<history::graph_row_t> const& rows)
{
	char buf[256];
	std::map<std::string, size_t> rowOf;
	for(size_t r = 0; r < nodes.size(); ++r)
		rowOf[nodes[r].id] = r;

	for(size_t r = 0; r < rows.size(); ++r)
	{
		auto const& row = rows[r];
		// Lanes entering a row are the lanes leaving the one above, once each, same colour.
		std::map<int, int> leaving, entering; // column → colour
		if(r > 0)
		{
			for(auto const& segment : rows[r-1].lower)
			{
				if(leaving.count(segment.to) && leaving[segment.to] != segment.color)
					return snprintf(buf, sizeof(buf), "row %zu: two colours leave column %d", r-1, segment.to), buf;
				leaving[segment.to] = segment.color;
			}
		}
		for(auto const& segment : row.upper)
		{
			if(entering.count(segment.from))
				return snprintf(buf, sizeof(buf), "row %zu: column %d enters twice", r, segment.from), buf;
			entering[segment.from] = segment.color;
			if(segment.to != segment.from && segment.to != row.column)
				return snprintf(buf, sizeof(buf), "row %zu: a lane bends but not to the dot", r), buf;
		}
		if(entering != leaving)
			return snprintf(buf, sizeof(buf), "row %zu: lanes entering differ from lanes leaving row %zu", r, r-1), buf;
		for(auto const& segment : row.lower)
		{
			if(segment.from != segment.to && segment.from != row.column)
				return snprintf(buf, sizeof(buf), "row %zu: a lane bends but not from the dot", r), buf;
			if(segment.from == segment.to && segment.from != row.column && entering.count(segment.from) == 0)
				return snprintf(buf, sizeof(buf), "row %zu: column %d passes by but came from nowhere", r, segment.from), buf;
		}
		// Each parent edge leads, through lanes passing by, to that parent's dot.
		std::vector<int> edges; // target column per graph parent, in order
		for(auto const& segment : row.lower)
		{
			if(segment.from == row.column)
				edges.push_back(segment.to);
		}
		if(edges.size() != nodes[r].parents.size())
			return snprintf(buf, sizeof(buf), "row %zu: %zu edges for %zu parents", r, edges.size(), nodes[r].parents.size()), buf;
		for(size_t p = 0; p < edges.size(); ++p)
		{
			if(!rowOf.count(nodes[r].parents[p]))
				continue; // not loaded: the lane runs off the bottom
			int column = edges[p];
			size_t target = rowOf[nodes[r].parents[p]];
			for(size_t k = r + 1; ; ++k)
			{
				auto const& next = rows[k];
				auto entry = std::find_if(next.upper.begin(), next.upper.end(), [&](auto const& s){ return s.from == column; });
				if(entry == next.upper.end())
					return snprintf(buf, sizeof(buf), "row %zu: edge to parent %zu lost at row %zu", r, p, k), buf;
				if(entry->to == next.column)
				{
					if(k != target)
						return snprintf(buf, sizeof(buf), "row %zu: edge to parent %zu ends at row %zu, not %zu", r, p, k, target), buf;
					break;
				}
				bool passes = std::any_of(next.lower.begin(), next.lower.end(), [&](auto const& s){ return s.from == column && s.to == column; });
				if(!passes)
					return snprintf(buf, sizeof(buf), "row %zu: edge to parent %zu stops at row %zu", r, p, k), buf;
			}
		}
	}
	// With every parent loaded, no lane is left waiting below the last row.
	bool complete = true;
	for(auto const& node : nodes)
	{
		for(auto const& parent : node.parents)
			complete = complete && rowOf.count(parent);
	}
	if(complete && !rows.empty() && !rows.back().lower.empty())
		return "lanes left waiting after the last row";
	return "";
}

static std::vector<int> Columns (std::vector<history::graph_row_t> const& rows)
{
	std::vector<int> columns;
	for(auto const& row : rows)
		columns.push_back(row.column);
	return columns;
}

void test_linear_history_is_one_column ()
{
	std::vector<node_t> nodes = { { "c", { "b" } }, { "b", { "a" } }, { "a", { } } };
	auto rows = Layout(nodes);
	OAK_ASSERT_EQ(Validate(nodes, rows), "");
	OAK_ASSERT(Columns(rows) == std::vector<int>({ 0, 0, 0 }));
	OAK_ASSERT(rows[2].lower.empty()); // the root ends its lane
	OAK_ASSERT_EQ(rows[0].color, rows[2].color);
}

void test_branch_and_merge ()
{
	// m merges s into b; both come from r.
	std::vector<node_t> nodes = { { "m", { "b", "s" } }, { "s", { "r" } }, { "b", { "r" } }, { "r", { } } };
	auto rows = Layout(nodes);
	OAK_ASSERT_EQ(Validate(nodes, rows), "");
	OAK_ASSERT(Columns(rows) == std::vector<int>({ 0, 1, 0, 0 }));
	// m: first parent straight down, the second to a new lane on the right.
	OAK_ASSERT(rows[0].lower.size() == 2 && rows[0].lower[0].to == 0 && rows[0].lower[1].to == 1);
	OAK_ASSERT(rows[0].lower[1].color != rows[0].color);
	// r: the side lane joins it.
	OAK_ASSERT(rows[3].upper.size() == 2 && rows[3].upper[1].from == 1 && rows[3].upper[1].to == 0);
	OAK_ASSERT_EQ(rows[3].width, 2);
}

void test_two_tips_and_a_freed_column_is_reused ()
{
	// Tips x and y; y's lane ends at their fork point f; then tip z reuses column 1.
	std::vector<node_t> nodes = { { "x", { "f" } }, { "y", { "f" } }, { "f", { "g" } }, { "z", { "g" } }, { "g", { } } };
	auto rows = Layout(nodes);
	OAK_ASSERT_EQ(Validate(nodes, rows), "");
	OAK_ASSERT(Columns(rows) == std::vector<int>({ 0, 1, 0, 1, 0 }));
	OAK_ASSERT_EQ(rows[2].width, 2); // y joins f
	OAK_ASSERT(rows[3].color != rows[1].color); // a new lane, a new colour
}

void test_octopus_merge ()
{
	std::vector<node_t> nodes = { { "o", { "a", "b", "c" } }, { "c", { "r" } }, { "b", { "r" } }, { "a", { "r" } }, { "r", { } } };
	auto rows = Layout(nodes);
	OAK_ASSERT_EQ(Validate(nodes, rows), "");
	OAK_ASSERT(Columns(rows) == std::vector<int>({ 0, 2, 1, 0, 0 }));
	OAK_ASSERT_EQ(rows[0].lower.size(), 3);
	OAK_ASSERT_EQ(rows[4].upper.size(), 3); // three lanes meet at the root
}

void test_criss_cross_merge ()
{
	// Each of m1 and m2 merges both a and b.
	std::vector<node_t> nodes = { { "m1", { "a", "b" } }, { "m2", { "b", "a" } }, { "a", { "r" } }, { "b", { "r" } }, { "r", { } } };
	auto rows = Layout(nodes);
	OAK_ASSERT_EQ(Validate(nodes, rows), "");
}

void test_a_parent_already_expected_by_another_lane ()
{
	// t1 and t2 both have p as first parent: two lanes, joined at p.
	std::vector<node_t> nodes = { { "t1", { "p" } }, { "t2", { "p" } }, { "p", { } } };
	auto rows = Layout(nodes);
	OAK_ASSERT_EQ(Validate(nodes, rows), "");
	OAK_ASSERT(Columns(rows) == std::vector<int>({ 0, 1, 0 }));
	// A merge whose second parent is already expected joins that lane, without a new one.
	std::vector<node_t> merge = { { "s", { "p" } }, { "m", { "q", "p" } }, { "q", { "p" } }, { "p", { } } };
	auto mergeRows = Layout(merge);
	OAK_ASSERT_EQ(Validate(merge, mergeRows), "");
	OAK_ASSERT_EQ(mergeRows[1].lower.size(), 3); // own lane, the edge to s's lane, s's lane passing by
	OAK_ASSERT_EQ(mergeRows[1].width, 2);
}

void test_several_roots ()
{
	std::vector<node_t> nodes = { { "m", { "a", "b" } }, { "a", { } }, { "b", { } } };
	auto rows = Layout(nodes);
	OAK_ASSERT_EQ(Validate(nodes, rows), "");
	OAK_ASSERT(rows[1].lower.size() == 1 && rows[1].lower[0].from == 1); // only b's lane goes on
	OAK_ASSERT(rows[2].lower.empty());
}

void test_first_parent_draws_only_the_first ()
{
	OAK_ASSERT(history::graph_parents({ "a", "b" }, true) == std::vector<std::string>({ "a" }));
	OAK_ASSERT(history::graph_parents({ "a", "b" }, false) == std::vector<std::string>({ "a", "b" }));
	OAK_ASSERT(history::graph_parents({ }, true).empty());

	// git log --first-parent never prints s, so no lane may wait for it.
	std::vector<node_t> nodes = { { "m", history::graph_parents({ "b", "s" }, true) }, { "b", { "r" } }, { "r", { } } };
	auto rows = Layout(nodes);
	OAK_ASSERT_EQ(Validate(nodes, rows), "");
	for(auto const& row : rows)
		OAK_ASSERT_EQ(row.width, 1);
}

void test_a_partially_loaded_history ()
{
	// Rows laid out before the rest arrives are final: adding more doesn't change them.
	std::vector<node_t> nodes = { { "m", { "b", "s" } }, { "s", { "r" } }, { "b", { "r" } }, { "r", { } } };
	history::graph_layout_t layout;
	auto first = layout.add(nodes[0].id, nodes[0].parents);
	auto all = Layout(nodes);
	OAK_ASSERT(first.lower == all[0].lower && first.upper == all[0].upper);
}

void test_random_graphs ()
{
	std::mt19937 random(12345);
	for(int round = 0; round < 20; ++round)
	{
		// Topological order by construction: parents come later in the list.
		size_t const count = 250;
		std::vector<node_t> nodes(count);
		for(size_t i = 0; i < count; ++i)
			nodes[i].id = std::to_string(round) + ":" + std::to_string(i);
		for(size_t i = 0; i + 1 < count; ++i)
		{
			size_t parents = random() % 10 == 0 ? 0 : random() % 6 == 0 ? 2 + random() % 2 : 1;
			std::set<size_t> chosen;
			for(size_t p = 0; p < parents; ++p)
				chosen.insert(i + 1 + random() % std::min<size_t>(20, count - i - 1));
			for(size_t p : chosen)
				nodes[i].parents.push_back(nodes[p].id);
		}
		auto rows = Layout(nodes);
		OAK_ASSERT_EQ(Validate(nodes, rows), "");
	}
}

void test_the_spine_keeps_the_first_column ()
{
	// t (newer) merges s into b's line, f branches off b and is newer too; the spine is b.
	std::vector<node_t> nodes = { { "t", { "b", "s" } }, { "f", { "b" } }, { "s", { "a" } }, { "b", { "a" } }, { "a", { } } };
	auto rows = Layout(nodes, "b");
	OAK_ASSERT_EQ(Validate(nodes, rows), "");
	OAK_ASSERT(Columns(rows) == std::vector<int>({ 1, 3, 2, 0, 0 }));
	for(size_t r = 0; r < 3; ++r) // nothing is drawn in the first column above b
	{
		for(auto const& segments : { rows[r].upper, rows[r].lower })
			OAK_ASSERT(std::none_of(segments.begin(), segments.end(), [](auto const& s){ return s.from == 0 || s.to == 0; }));
	}
	OAK_ASSERT(std::count_if(rows[3].upper.begin(), rows[3].upper.end(), [](auto const& s){ return s.to == 0; }) == 2); // t's and f's lanes join b
	OAK_ASSERT_EQ(rows[3].color, 0); // the first colour is the spine's

	// A spine that never arrives leaves the first column empty.
	rows = Layout({ { "c", { "b" } }, { "b", { } } }, "x");
	OAK_ASSERT(Columns(rows) == std::vector<int>({ 1, 1 }));
}

void test_a_second_parent_on_the_spine ()
{
	// m's second parent is the spine's tip: its edge goes to a lane of its own, which joins the spine at b.
	std::vector<node_t> nodes = { { "m", { "r", "b" } }, { "b", { "r" } }, { "r", { } } };
	auto rows = Layout(nodes, "b");
	OAK_ASSERT_EQ(Validate(nodes, rows), "");
	OAK_ASSERT(Columns(rows) == std::vector<int>({ 1, 0, 0 }));
}

void test_this_repository ()
{
	// TextMate's own history: thousands of commits, many merges.
	FILE* log = popen("'" HISTORY_TEST_GIT "' -C '" HISTORY_SOURCE_DIR "' log --all --topo-order --format='%H %P' 2>/dev/null", "r");
	OAK_ASSERT(log != nullptr);
	std::vector<node_t> nodes;
	char line[4096];
	while(fgets(line, sizeof(line), log))
	{
		std::vector<std::string> ids;
		for(char* token = strtok(line, " \n"); token; token = strtok(nullptr, " \n"))
			ids.push_back(token);
		if(!ids.empty())
			nodes.push_back({ ids.front(), std::vector<std::string>(ids.begin() + 1, ids.end()) });
	}
	pclose(log);
	if(nodes.empty())
		return; // not a git checkout

	auto rows = Layout(nodes);
	OAK_ASSERT_EQ(Validate(nodes, rows), "");

	// With HEAD as the spine, its first-parent line is the first column all the way down.
	FILE* spineLog = popen("'" HISTORY_TEST_GIT "' -C '" HISTORY_SOURCE_DIR "' rev-list --first-parent HEAD 2>/dev/null", "r");
	std::set<std::string> spine;
	while(fgets(line, sizeof(line), spineLog))
		spine.insert(std::string(line, strcspn(line, "\n")));
	pclose(spineLog);
	std::string head;
	for(auto const& node : nodes) // HEAD is the first spine commit in topological order
	{
		if(spine.count(node.id)) { head = node.id; break; }
	}
	auto spineRows = Layout(nodes, head);
	OAK_ASSERT_EQ(Validate(nodes, spineRows), "");
	size_t onSpine = 0;
	for(size_t r = 0; r < nodes.size(); ++r)
	{
		if(spine.count(nodes[r].id))
		{
			OAK_ASSERT_EQ(spineRows[r].column, 0);
			++onSpine;
		}
	}
	OAK_ASSERT_EQ(onSpine, spine.size());

	int width = 0;
	for(auto const& row : rows)
		width = std::max(width, row.width);
	OAK_ASSERT(width < 64); // stays readable

	// First-parent: one lane per tip, none waiting for second parents.
	for(auto& node : nodes)
		node.parents = history::graph_parents(node.parents, true);
	FILE* firstParent = popen("'" HISTORY_TEST_GIT "' -C '" HISTORY_SOURCE_DIR "' log --all --topo-order --first-parent --format=%H 2>/dev/null", "r");
	std::set<std::string> shown;
	while(fgets(line, sizeof(line), firstParent))
		shown.insert(std::string(line, strcspn(line, "\n")));
	pclose(firstParent);
	std::vector<node_t> firstParentNodes;
	for(auto const& node : nodes)
	{
		if(shown.count(node.id))
			firstParentNodes.push_back(node);
	}
	OAK_ASSERT_EQ(Validate(firstParentNodes, Layout(firstParentNodes)), "");
}
