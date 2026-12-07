#ifndef GIT_PARSE_H_H5Q2ZB7M
#define GIT_PARSE_H_H5Q2ZB7M

#include <cstdint>
#include <string>
#include <vector>

// Parsers for the output of the git commands History runs. No git, no AppKit:
// each takes the command's output as bytes, so they are tested on fixed text.

namespace history {

	struct worktree_t
	{
		std::string path;
		std::string head;      // commit ID; empty for a worktree with no commit yet
		std::string branch;    // full ref name, e.g. refs/heads/main; empty when detached or bare
		bool bare     = false;
		bool detached = false;
		bool locked   = false;
		bool prunable = false; // its folder is gone

		bool operator== (worktree_t const&) const = default;
	};

	// `git worktree list --porcelain -z`
	std::vector<worktree_t> parse_worktrees (std::string const& output);

	enum class ref_kind_t { branch, remote, tag };

	struct ref_t
	{
		std::string name;         // full name, e.g. refs/tags/v1
		ref_kind_t kind = ref_kind_t::branch;
		std::string object;       // what the ref points to: for an annotated tag, the tag object
		std::string object_type;  // commit, tag, tree, blob
		std::string commit;       // the commit it peels to; empty when it peels to a tree or blob
		std::string upstream;     // full name of the configured upstream, if any
		bool upstream_gone = false;
		int ahead = 0, behind = 0; // against the upstream

		std::string short_name () const; // main, origin/main, v1

		bool operator== (ref_t const&) const = default;
	};

	// Format and parser for `git for-each-ref --format=<ref_format> refs/heads refs/remotes refs/tags`.
	// Symbolic refs (a remote's HEAD) are not listed; `remote_heads` gets what they point to,
	// e.g. refs/remotes/origin/main, in order.
	extern char const* const ref_format;
	// The same fields without peeling, which reads every ref's object: for
	// branches and remote branches, which can't be annotated tags.
	extern char const* const unpeeled_ref_format;
	std::vector<ref_t> parse_refs (std::string const& output, std::vector<std::string>* remote_heads = nullptr);

	// The branch others are compared with: a remote's default branch (origin's
	// first), else the first of main, master, develop; empty when there is none.
	std::string default_base (std::vector<ref_t> const& refs, std::vector<std::string> const& remote_heads);

	// What History reads before the log: worktrees, refs and the default base.
	struct snapshot_t
	{
		std::vector<worktree_t> worktrees;
		std::vector<ref_t> refs;  // branches, remote-tracking branches, tags
		std::string base;         // full name of the default base branch; may be empty

		bool operator== (snapshot_t const&) const = default;
	};

	struct commit_t
	{
		std::string id;
		std::vector<std::string> parents; // all of them, whatever the traversal
		std::string author, author_email;
		int64_t author_time = 0;          // seconds since 1970
		std::string committer;
		int64_t commit_time = 0;
		std::string subject;
	};

	// Format and incremental decoder for `git log -z --format=<log_format>`:
	// every field ends with a NUL, so a record is a fixed number of fields.
	extern char const* const log_format;
	struct log_decoder_t
	{
		// Decodes what `bytes` completes; a record split across calls is kept for the next.
		void feed (char const* bytes, size_t length, std::vector<commit_t>* commits);
		bool has_partial_record () const { return !_field.empty() || !_fields.empty(); }

	private:
		std::string _field;
		std::vector<std::string> _fields;
	};

	struct file_change_t
	{
		char status = 'M';     // A, M, D, R, C, T (type change)
		std::string path;      // the new path
		std::string old_path;  // renames and copies
		int added = 0, deleted = 0;
		bool binary = false;   // counts are meaningless
		std::string old_object, new_object; // the blobs compared; empty for the side without the file (A, D)
		bool submodule = false; // a gitlink: the objects are commits in another repository
	};

	// `git diff-tree -r -z --raw [--numstat]`: the raw records, with the numstat
	// records that follow them (same order) giving the counts. Without numstat
	// (missing blobs), the counts stay 0 and `counts` is false.
	std::vector<file_change_t> parse_changes (std::string const& output, bool* counts = nullptr);

	// `git rev-list --left-right --count a...b` → { left, right }; false when malformed.
	bool parse_left_right (std::string const& output, int* left, int* right);

} /* history */

#endif /* end of include guard: GIT_PARSE_H_H5Q2ZB7M */
