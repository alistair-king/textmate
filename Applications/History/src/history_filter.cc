#include "history_filter.h"
#include <algorithm>

namespace history {

	namespace {
		// Tags are not walked: they label the history their branches reach.
		struct section_t { ref_kind_t kind; char const* flag; std::string prefix; };
		section_t const sections[] = {
			{ ref_kind_t::branch, "--branches", "refs/heads/"   },
			{ ref_kind_t::remote, "--remotes",  "refs/remotes/" },
		};

		ref_t const* find_ref (snapshot_t const& snapshot, std::string const& name)
		{
			auto it = std::find_if(snapshot.refs.begin(), snapshot.refs.end(), [&](ref_t const& ref){ return ref.name == name; });
			return it == snapshot.refs.end() || it->commit.empty() ? nullptr : &*it;
		}

		bool is_worktree_branch (snapshot_t const& snapshot, filter_t const& filter, std::string const& name)
		{
			if(filter.hidden.count(name) || filter.hidden_kinds.count(ref_kind_t::branch))
				return false;
			return std::any_of(snapshot.worktrees.begin(), snapshot.worktrees.end(), [&](worktree_t const& worktree){ return worktree.branch == name; });
		}
	}

	std::string effective_base (snapshot_t const& snapshot, filter_t const& filter)
	{
		return !filter.base.empty() && find_ref(snapshot, filter.base) ? filter.base : snapshot.base;
	}

	std::string spine (snapshot_t const& snapshot, filter_t const& filter)
	{
		ref_t const* base = find_ref(snapshot, effective_base(snapshot, filter));
		return base && shows_ref(snapshot, filter, *base) ? base->commit : std::string();
	}

	bool shows_detached (filter_t const& filter, worktree_t const& worktree)
	{
		return worktree.detached && !worktree.head.empty() && !filter.hidden.count(worktree.path);
	}

	bool shows_ref (snapshot_t const& snapshot, filter_t const& filter, ref_t const& ref)
	{
		if(ref.commit.empty())
			return false; // a tag on a tree or blob
		if(filter.worktrees_only) // the base always, so worktree branches have something to join
			return ref.name == effective_base(snapshot, filter) || is_worktree_branch(snapshot, filter, ref.name);
		return !filter.hidden_kinds.count(ref.kind) && !filter.hidden.count(ref.name);
	}

	std::vector<std::string> revisions (snapshot_t const& snapshot, filter_t const& filter)
	{
		std::vector<std::string> res;
		auto add = [&](std::string const& revision){
			if(std::find(res.begin(), res.end(), revision) == res.end())
				res.push_back(revision);
		};

		for(auto const& worktree : snapshot.worktrees)
		{
			if(shows_detached(filter, worktree))
				add(worktree.head);
		}

		if(filter.worktrees_only)
		{
			for(auto const& worktree : snapshot.worktrees)
			{
				if(!worktree.branch.empty() && find_ref(snapshot, worktree.branch) && is_worktree_branch(snapshot, filter, worktree.branch))
					add(worktree.branch);
			}
			std::string base = effective_base(snapshot, filter);
			if(!base.empty())
				add(base);
			return res;
		}

		for(auto const& section : sections)
		{
			if(filter.hidden_kinds.count(section.kind))
				continue;
			// An --exclude applies to the next --branches or --remotes, and matches whole names below its prefix.
			for(auto const& ref : snapshot.refs)
			{
				if(ref.kind == section.kind && filter.hidden.count(ref.name) && ref.name.compare(0, section.prefix.size(), section.prefix) == 0)
					res.push_back("--exclude=" + ref.name.substr(section.prefix.size()));
			}
			res.push_back(section.flag);
		}
		return res;
	}

} /* history */
