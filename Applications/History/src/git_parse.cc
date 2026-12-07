#include "git_parse.h"
#include <cstdlib>
#include <cstring>
#include <algorithm>

namespace history {

	// The NUL-terminated fields of `output`; a trailing field without one is kept.
	static std::vector<std::string> Fields (std::string const& output)
	{
		std::vector<std::string> fields;
		size_t start = 0;
		while(start < output.size())
		{
			size_t end = output.find('\0', start);
			if(end == std::string::npos)
				end = output.size();
			fields.emplace_back(output, start, end - start);
			start = end + 1;
		}
		return fields;
	}

	static bool StartsWith (std::string const& str, std::string const& prefix)
	{
		return str.compare(0, prefix.size(), prefix) == 0;
	}

	std::vector<worktree_t> parse_worktrees (std::string const& output)
	{
		// Each line ends with a NUL; an empty line (two NULs) ends a worktree.
		std::vector<worktree_t> worktrees;
		for(std::string const& line : Fields(output))
		{
			if(StartsWith(line, "worktree "))
			{
				worktrees.emplace_back();
				worktrees.back().path = line.substr(9);
			}
			else if(worktrees.empty() || line.empty())
				continue;
			else if(StartsWith(line, "HEAD "))
				worktrees.back().head = line.substr(5);
			else if(StartsWith(line, "branch "))
				worktrees.back().branch = line.substr(7);
			else if(line == "bare")
				worktrees.back().bare = true;
			else if(line == "detached")
				worktrees.back().detached = true;
			else if(line == "locked" || StartsWith(line, "locked "))
				worktrees.back().locked = true;
			else if(line == "prunable" || StartsWith(line, "prunable "))
				worktrees.back().prunable = true;
		}
		return worktrees;
	}

	char const* const ref_format = "%(refname)%00%(objecttype)%00%(objectname)%00%(*objecttype)%00%(*objectname)%00%(symref)%00%(upstream)%00%(upstream:track,nobracket)";
	char const* const unpeeled_ref_format = "%(refname)%00%(objecttype)%00%(objectname)%00%00%00%(symref)%00%(upstream)%00%(upstream:track,nobracket)";

	std::string ref_t::short_name () const
	{
		for(char const* prefix : { "refs/heads/", "refs/remotes/", "refs/tags/" })
		{
			if(StartsWith(name, prefix))
				return name.substr(strlen(prefix));
		}
		return name;
	}

	// "ahead 2, behind 1", "ahead 2", "behind 1", "gone", or empty (in step, or no upstream).
	static void ParseTrack (std::string const& track, ref_t* ref)
	{
		ref->upstream_gone = track == "gone";
		size_t ahead = track.find("ahead ");
		if(ahead != std::string::npos)
			ref->ahead = atoi(track.c_str() + ahead + 6);
		size_t behind = track.find("behind ");
		if(behind != std::string::npos)
			ref->behind = atoi(track.c_str() + behind + 7);
	}

	std::vector<ref_t> parse_refs (std::string const& output, std::vector<std::string>* remote_heads)
	{
		std::vector<ref_t> refs;
		size_t start = 0;
		while(start < output.size())
		{
			size_t end = output.find('\n', start);
			if(end == std::string::npos)
				end = output.size();
			std::vector<std::string> fields = Fields(output.substr(start, end - start));
			start = end + 1;
			fields.resize(8); // empty trailing fields have no terminator
			if(fields[0].empty())
				continue;
			if(!fields[5].empty()) // a symbolic ref: refs/remotes/<remote>/HEAD
			{
				if(remote_heads && StartsWith(fields[0], "refs/remotes/"))
					remote_heads->push_back(fields[5]);
				continue;
			}

			ref_t ref;
			ref.name        = fields[0];
			ref.kind        = StartsWith(ref.name, "refs/remotes/") ? ref_kind_t::remote : StartsWith(ref.name, "refs/tags/") ? ref_kind_t::tag : ref_kind_t::branch;
			ref.object_type = fields[1];
			ref.object      = fields[2];
			// %(*…) peels a tag fully (a tag of a tag too); empty when it isn't a tag.
			std::string const& peeledType = fields[3].empty() ? fields[1] : fields[3];
			if(peeledType == "commit")
				ref.commit = fields[4].empty() ? fields[2] : fields[4];
			ref.upstream = fields[6];
			ParseTrack(fields[7], &ref);
			refs.push_back(ref);
		}
		return refs;
	}

	std::string default_base (std::vector<ref_t> const& refs, std::vector<std::string> const& remote_heads)
	{
		auto exists = [&](std::string const& name){
			for(auto const& ref : refs)
			{
				if(ref.name == name && !ref.commit.empty())
					return true;
			}
			return false;
		};
		for(auto const& head : remote_heads)
		{
			if(StartsWith(head, "refs/remotes/origin/") && exists(head))
				return head;
		}
		for(auto const& head : remote_heads)
		{
			if(exists(head))
				return head;
		}
		for(char const* name : { "refs/heads/main", "refs/heads/master", "refs/heads/develop" })
		{
			if(exists(name))
				return name;
		}
		return "";
	}

	char const* const log_format = "%H%x00%P%x00%an%x00%ae%x00%at%x00%cn%x00%ct%x00%s";
	static size_t const kLogFields = 8;

	static std::vector<std::string> Split (std::string const& str, char separator)
	{
		std::vector<std::string> parts;
		size_t start = 0;
		while(start < str.size())
		{
			size_t end = str.find(separator, start);
			if(end == std::string::npos)
				end = str.size();
			if(end > start)
				parts.emplace_back(str, start, end - start);
			start = end + 1;
		}
		return parts;
	}

	void log_decoder_t::feed (char const* bytes, size_t length, std::vector<commit_t>* commits)
	{
		char const* end = bytes + length;
		while(bytes != end)
		{
			char const* nul = static_cast<char const*>(memchr(bytes, '\0', end - bytes));
			if(!nul)
			{
				_field.append(bytes, end);
				return;
			}
			_field.append(bytes, nul);
			bytes = nul + 1;
			_fields.push_back(std::move(_field));
			_field.clear();
			if(_fields.size() < kLogFields)
				continue;

			commit_t commit;
			commit.id           = _fields[0];
			commit.parents      = Split(_fields[1], ' ');
			commit.author       = _fields[2];
			commit.author_email = _fields[3];
			commit.author_time  = strtoll(_fields[4].c_str(), nullptr, 10);
			commit.committer    = _fields[5];
			commit.commit_time  = strtoll(_fields[6].c_str(), nullptr, 10);
			commit.subject      = _fields[7];
			commits->push_back(std::move(commit));
			_fields.clear();
		}
	}

	std::vector<file_change_t> parse_changes (std::string const& output, bool* counts)
	{
		std::vector<file_change_t> changes;
		std::vector<std::string> fields = Fields(output);
		size_t i = 0, counted = 0;
		while(i < fields.size())
		{
			std::string const& field = fields[i++];
			if(StartsWith(field, ":")) // ":100644 100644 <oid> <oid> R080", then the path(s)
			{
				size_t space = field.rfind(' ');
				file_change_t change;
				change.status = space != std::string::npos && space + 1 < field.size() ? field[space + 1] : 'M';
				std::vector<std::string> words; // modes, objects, status
				for(size_t from = 1, to; from < field.size(); from = to + 1)
				{
					to = std::min(field.find(' ', from), field.size());
					words.push_back(field.substr(from, to - from));
				}
				if(words.size() == 5)
				{
					auto object = [](std::string const& oid){ return oid.find_first_not_of('0') == std::string::npos ? std::string() : oid; };
					change.old_object = object(words[2]);
					change.new_object = object(words[3]);
					change.submodule  = words[0] == "160000" || words[1] == "160000";
				}
				bool twoPaths = change.status == 'R' || change.status == 'C';
				if(twoPaths && i + 1 < fields.size())
				{
					change.old_path = fields[i++];
					change.path     = fields[i++];
				}
				else if(i < fields.size())
				{
					change.path = fields[i++];
				}
				changes.push_back(change);
			}
			else if(!field.empty()) // "added\tdeleted\tpath", or "added\tdeleted\t" then two paths
			{
				size_t tab1 = field.find('\t'), tab2 = tab1 == std::string::npos ? tab1 : field.find('\t', tab1 + 1);
				if(tab2 == std::string::npos)
					continue;
				if(tab2 + 1 == field.size()) // a rename's two paths follow
					i += 2;
				if(counted < changes.size())
				{
					file_change_t& change = changes[counted++];
					change.binary = field[0] == '-';
					if(!change.binary)
					{
						change.added   = atoi(field.c_str());
						change.deleted = atoi(field.c_str() + tab1 + 1);
					}
				}
			}
		}
		if(counts)
			*counts = counted == changes.size();
		return changes;
	}

	bool parse_left_right (std::string const& output, int* left, int* right)
	{
		char* end = nullptr;
		long l = strtol(output.c_str(), &end, 10);
		if(end == output.c_str() || (*end != '\t' && *end != ' '))
			return false;
		char* rightStart = end + 1;
		long r = strtol(rightStart, &end, 10);
		if(end == rightStart)
			return false;
		*left = int(l);
		*right = int(r);
		return true;
	}

} /* history */
