#import "HistoryModel.h"
#import "HistoryLogStream.h"
#import <os/log.h>
#include <map>

@implementation HistoryModel
{
	NSString* _git;
	NSString* _commonDir;
	dispatch_queue_t _queue;
	history::snapshot_t _snapshot;
	std::map<std::string, std::vector<history::label_t>> _labels; // by commit
	HistoryLogStream* _stream;
	history::graph_layout_t _layout;
	std::vector<history::commit_t> _commits;
	std::vector<history::graph_row_t> _rows;
	BOOL _requesting; // a page is on its way
	CFAbsoluteTime _started;
}

- (instancetype)initWithGit:(NSString*)git commonDir:(NSString*)commonDir queue:(dispatch_queue_t)queue
{
	if(self = [super init])
	{
		_git       = git;
		_commonDir = commonDir;
		_queue     = queue;
		_pageSize  = 1000;
	}
	return self;
}

- (void)dealloc
{
	[_stream cancel]; // closing the window stops git
}

- (NSUInteger)count                                         { return _commits.size(); }
- (history::commit_t const&)commitAtRow:(NSUInteger)row      { return _commits[row]; }
- (history::graph_row_t const&)graphRowAtRow:(NSUInteger)row { return _rows[row]; }
- (history::snapshot_t const&)snapshot                       { return _snapshot; }

- (std::vector<history::label_t> const&)labelsAtRow:(NSUInteger)row
{
	static std::vector<history::label_t> const none;
	auto it = _labels.find(_commits[row].id);
	return it == _labels.end() ? none : it->second;
}

- (void)reload
{
	NSUInteger generation = ++_generation;
	NSString* git = _git, *commonDir = _commonDir;
	__weak HistoryModel* weakSelf = self;
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		auto snapshot = std::make_shared<history::snapshot_t>();
		BOOL ok = history::read_snapshot(git, commonDir, snapshot.get());
		dispatch_async(_queue, ^{
			HistoryModel* model = weakSelf;
			if(!model || model->_generation != generation)
				return; // superseded by a later reload
			if(ok)
					[model startWithSnapshot:*snapshot];
			else	[model failWithError:@"Could not read the repository’s branches and worktrees."];
		});
	});
}

- (void)failWithError:(NSString*)error
{
	_finished = YES;
	_error = error;
	[_delegate historyModel:self didFinishWithError:error];
}

- (void)startWithSnapshot:(history::snapshot_t const&)snapshot
{
	[_stream cancel];
	_snapshot = snapshot;
	_labels   = [self labelsForSnapshot:snapshot];
	_layout   = { };
	_commits.clear();
	_rows.clear();
	_graphWidth = 0;
	_finished   = NO;
	_error      = nil;
	_started    = CFAbsoluteTimeGetCurrent();
	[_delegate historyModel:self didLoadRowsFrom:0];

	// Every branch, remote-tracking branch and tag (tags on trees or blobs are
	// skipped by git), and the commits detached worktrees are on.
	std::vector<std::string> revisions = { "--branches", "--remotes", "--tags" };
	for(auto const& worktree : snapshot.worktrees)
	{
		if(worktree.detached && !worktree.head.empty())
			revisions.push_back(worktree.head);
	}

	__weak HistoryModel* weakSelf = self;
	_stream = [[HistoryLogStream alloc] initWithGit:_git arguments:history::log_arguments(_commonDir, revisions, false) queue:_queue handler:^(std::vector<history::commit_t> const& commits, BOOL finished, NSString* error){
		[weakSelf append:commits finished:finished error:error];
	}];
	_requesting = YES;
	[_stream requestCommits:_pageSize];
}

- (std::map<std::string, std::vector<history::label_t>>)labelsForSnapshot:(history::snapshot_t const&)snapshot
{
	std::map<std::string, std::vector<history::label_t>> labels;
	std::map<std::string, std::string> checkedOut; // branch → worktree folder
	for(auto const& worktree : snapshot.worktrees)
	{
		std::string folder = worktree.path.substr(worktree.path.rfind('/') + 1);
		if(!worktree.branch.empty())
			checkedOut[worktree.branch] = folder;
		else if(worktree.detached && !worktree.head.empty())
			labels[worktree.head].push_back({ history::label_t::detached, folder });
	}
	for(auto const& ref : snapshot.refs)
	{
		if(ref.commit.empty())
			continue; // a tag on a tree or blob
		history::label_t label = { ref.kind == history::ref_kind_t::branch ? history::label_t::branch : ref.kind == history::ref_kind_t::remote ? history::label_t::remote : history::label_t::tag, ref.short_name() };
		auto worktree = checkedOut.find(ref.name);
		if(worktree != checkedOut.end())
			label.worktree = worktree->second;
		label.ahead         = ref.ahead;
		label.behind        = ref.behind;
		label.upstream_gone = ref.upstream_gone;
		labels[ref.commit].push_back(label);
	}
	// Worktrees first, then branches, remote branches, tags (each in ref order).
	for(auto& entry : labels)
		std::stable_sort(entry.second.begin(), entry.second.end(), [](auto const& a, auto const& b){ return (a.worktree.empty() ? a.kind : -1) < (b.worktree.empty() ? b.kind : -1); });
	return labels;
}

- (void)append:(std::vector<history::commit_t> const&)commits finished:(BOOL)finished error:(NSString*)error
{
	NSUInteger first = _commits.size();
	if(first == 0 && !commits.empty())
		os_log(OS_LOG_DEFAULT, "History: first %zu commits after %.0f ms", commits.size(), (CFAbsoluteTimeGetCurrent() - _started) * 1000);
	for(auto const& commit : commits)
	{
		_rows.push_back(_layout.add(commit.id, history::graph_parents(commit.parents, false)));
		_graphWidth = std::max(_graphWidth, _rows.back().width);
		_commits.push_back(commit);
	}
	_requesting = NO;
	if(!commits.empty())
		[_delegate historyModel:self didLoadRowsFrom:first];
	if(finished)
	{
		_finished = YES;
		_error = error;
		_stream = nil;
		os_log(OS_LOG_DEFAULT, "History: %zu commits after %.0f ms", _commits.size(), (CFAbsoluteTimeGetCurrent() - _started) * 1000);
		[_delegate historyModel:self didFinishWithError:error];
	}
}

- (void)showingRow:(NSUInteger)row
{
	if(_finished || _requesting || !_stream || row + _pageSize / 2 < _commits.size())
		return;
	_requesting = YES;
	[_stream requestCommits:_pageSize];
}
@end
