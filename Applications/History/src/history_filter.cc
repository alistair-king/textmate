#include "history_filter.h"
#include <algorithm>

namespace history {

	namespace {
		ref_t const* find_ref (snapshot_t const& snapshot, std::string const& name)
		{
			auto it = std::find_if(snapshot.refs.begin(), snapshot.refs.end(), [&](ref_t const& ref){ return ref.name == name; });
			return it == snapshot.refs.end() || it->commit.empty() ? nullptr : &*it;
		}
	}

	std::string effective_base (snapshot_t const& snapshot, filter_t const& filter)
	{
		return !filter.base.empty() && find_ref(snapshot, filter.base) ? filter.base : snapshot.base;
	}

	std::string spine (snapshot_t const& snapshot, filter_t const& filter)
	{
		ref_t const* base = find_ref(snapshot, effective_base(snapshot, filter));
		return base ? base->commit : std::string();
	}

	std::vector<std::string> revisions (snapshot_t const& snapshot, filter_t const& filter)
	{
		std::vector<std::string> res;
		for(auto const& worktree : snapshot.worktrees)
		{
			if(worktree.detached && !worktree.head.empty() && std::find(res.begin(), res.end(), worktree.head) == res.end())
				res.push_back(worktree.head);
		}
		if(std::any_of(snapshot.refs.begin(), snapshot.refs.end(), [](ref_t const& ref){ return ref.kind == ref_kind_t::branch && !ref.commit.empty(); }))
			res.push_back("--branches");
		ref_t const* base = find_ref(snapshot, effective_base(snapshot, filter));
		if(base && base->kind != ref_kind_t::branch)
			res.push_back(base->name);
		return res;
	}

} /* history */
