#import "HistoryModel.h"
#import "HistoryLogStream.h"
#import <os/log.h>
#import <ns/ns.h>
#import "../../Compare/src/compare_watch.h"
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
	std::map<std::string, NSUInteger> _rowOfCommit;
	BOOL _requesting; // a page is on its way
	BOOL _haveSnapshot;
	NSUInteger _searches;
	NSUInteger _detailReads;
	NSUInteger _fileReads;
	NSString* _filesFolder;      // the versions readFile: writes; nil until the first
	NSString* _shownFileFolder;  // the latest completed read's, kept while it is shown
	compare::folder_watch_t _watch;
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
	if(_filesFolder)
		[NSFileManager.defaultManager removeItemAtPath:_filesFolder error:nil];
}

- (NSUInteger)count                                         { return _commits.size(); }
- (history::commit_t const&)commitAtRow:(NSUInteger)row      { return _commits[row]; }
- (history::graph_row_t const&)graphRowAtRow:(NSUInteger)row { return _rows[row]; }
- (history::snapshot_t const&)snapshot                       { return _snapshot; }

- (NSInteger)rowForCommit:(std::string const&)commit
{
	auto it = _rowOfCommit.find(commit);
	return it == _rowOfCommit.end() ? -1 : NSInteger(it->second);
}

- (std::vector<history::label_t> const&)labelsAtRow:(NSUInteger)row
{
	static std::vector<history::label_t> const none;
	auto it = _labels.find(_commits[row].id);
	return it == _labels.end() ? none : it->second;
}

- (void)reload
{
	[self readSnapshotIfChanged:NO];
}

- (void)readSnapshotIfChanged:(BOOL)onlyIfChanged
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
			if(onlyIfChanged && (!ok || (model->_haveSnapshot && *snapshot == model->_snapshot)))
				return; // unchanged, or caught mid-update: a later event reads it again
			if(!ok)
				return [model failWithError:@"Could not read the repository’s branches and worktrees."];
			model->_snapshot = *snapshot;
			model->_haveSnapshot = YES;
			[model.delegate historyModelDidReadSnapshot:model];
			[model restart];
		});
	});
}

// MARK: - Watching

// Changes that can move a ref or a worktree; objects, logs, the index and lock files can't.
static BOOL IsRefChange (NSString* path, NSString* commonDir)
{
	NSString* prefix = [commonDir stringByAppendingString:@"/"];
	if(![path hasPrefix:prefix] || [path hasSuffix:@".lock"])
		return NO;
	NSString* relative = [path substringFromIndex:prefix.length];
	if([relative isEqualToString:@"HEAD"] || [relative isEqualToString:@"packed-refs"] || [relative isEqualToString:@"config"] || [relative hasPrefix:@"refs/"])
		return YES;
	return [relative hasPrefix:@"worktrees/"] && ([relative.lastPathComponent isEqualToString:@"HEAD"] || relative.pathComponents.count == 2); // a worktree's HEAD, or its folder added or removed
}

- (void)startWatching
{
	NSString* commonDir = _commonDir;
	__weak HistoryModel* weakSelf = self;
	NSArray* excluded = @[ [commonDir stringByAppendingPathComponent:@"objects"], [commonDir stringByAppendingPathComponent:@"logs"] ];
	_watch.start(@[ commonDir ], excluded, 0.2, ^(NSArray<NSString*>* paths){
		for(NSString* path in paths)
		{
			if(IsRefChange(path, commonDir))
				return [weakSelf readSnapshotIfChanged:YES];
		}
	});
}

- (void)failWithError:(NSString*)error
{
	_finished = YES;
	_error = error;
	[_delegate historyModel:self didFinishWithError:error];
}

- (void)setFilter:(history::filter_t)filter
{
	if(filter == _filter)
		return;
	_filter = filter;
	if(_haveSnapshot)
		[self restart];
}

- (void)restart
{
	[_stream cancel];
	_stream   = nil;
	_labels   = [self labelsForSnapshot:_snapshot];
	_layout   = history::graph_layout_t(history::spine(_snapshot, _filter));
	_commits.clear();
	_rows.clear();
	_rowOfCommit.clear();
	_graphWidth = 0;
	_finished   = NO;
	_error      = nil;
	_started    = CFAbsoluteTimeGetCurrent();
	[_delegate historyModel:self didLoadRowsFrom:0];

	std::vector<std::string> revisions = history::revisions(_snapshot, _filter);
	if(revisions.empty()) // everything hidden
		return [self append:{ } finished:YES error:nil];

	__weak HistoryModel* weakSelf = self;
	_stream = [[HistoryLogStream alloc] initWithGit:_git arguments:history::log_arguments(_commonDir, revisions, _filter.first_parent) queue:_queue handler:^(std::vector<history::commit_t> const& commits, BOOL finished, NSString* error){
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
		else if(history::shows_detached(_filter, worktree))
			labels[worktree.head].push_back({ history::label_t::detached, folder });
	}
	for(auto const& ref : snapshot.refs)
	{
		if(!history::shows_ref(snapshot, _filter, ref))
			continue;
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
		_rowOfCommit.emplace(commit.id, _commits.size());
		_rows.push_back(_layout.add(commit.id, history::graph_parents(commit.parents, _filter.first_parent)));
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
	if(row + _pageSize / 2 >= _commits.size())
		[self loadMore];
}

- (void)loadMore
{
	if(_finished || _requesting || !_stream)
		return;
	_requesting = YES;
	[_stream requestCommits:_pageSize];
}

// MARK: - Search

- (void)search:(NSString*)text completion:(void(^)(std::set<std::string> const& matches))completion
{
	NSUInteger search = ++_searches;
	NSString* git = _git, *commonDir = _commonDir;
	std::string query = to_s([text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]);
	std::vector<std::string> revisions = history::revisions(_snapshot, _filter);
	bool firstParent = _filter.first_parent;
	__weak HistoryModel* weakSelf = self;
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		auto matches = std::make_shared<std::set<std::string>>();
		size_t const limit = 1000;
		for(auto field : { history::search_field_t::message, history::search_field_t::author })
		{
			for(auto const& id : history::search_commits(git, commonDir, field, query, revisions, firstParent, limit))
				matches->insert(id);
		}
		std::string commit = history::commit_for_prefix(git, commonDir, query);
		if(!commit.empty())
			matches->insert(commit);
		dispatch_async(_queue, ^{
			HistoryModel* model = weakSelf;
			if(model && model->_searches == search)
				completion(*matches);
		});
	});
}

// MARK: - Detail

- (void)readFile:(history::file_change_t const&)fileReference completion:(void(^)(NSString* oldPath, NSString* newPath, NSString* problem))completion
{
	history::file_change_t file = fileReference; // a block keeps a reference, not the object: copy it
	NSUInteger read = ++_fileReads;
	if(!_filesFolder)
		_filesFolder = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"History-" stringByAppendingString:NSUUID.UUID.UUIDString]];
	NSString* folder = [_filesFolder stringByAppendingPathComponent:[NSString stringWithFormat:@"%lu", read]];
	NSString* git = _git, *commonDir = _commonDir;
	__weak HistoryModel* weakSelf = self;
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		NSString* paths[2] = {
			[folder stringByAppendingPathComponent:[@"old" stringByAppendingPathComponent:to_ns(file.old_path.empty() ? file.path : file.old_path).lastPathComponent]],
			[folder stringByAppendingPathComponent:[@"new" stringByAppendingPathComponent:to_ns(file.path).lastPathComponent]],
		};
		std::string const* objects[2] = { &file.old_object, &file.new_object };
		NSString* problem = nil;
		if(file.submodule)
			problem = [NSString stringWithFormat:@"A submodule: its commit changes from %@ to %@.", objects[0]->empty() ? @"none" : to_ns(objects[0]->substr(0, 8)), objects[1]->empty() ? @"none" : to_ns(objects[1]->substr(0, 8))];
		for(size_t i = 0; i < 2 && !problem; ++i)
		{
			if(objects[i]->empty())
				continue; // added or deleted: that side stays absent
			std::string bytes;
			if(!history::read_blob(git, commonDir, *objects[i], &bytes))
			{
				problem = @"This file’s contents aren’t available: this partial clone is missing them, and History doesn’t download anything.";
				break;
			}
			[NSFileManager.defaultManager createDirectoryAtPath:paths[i].stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
			if(![[NSData dataWithBytes:bytes.data() length:bytes.size()] writeToFile:paths[i] atomically:NO])
				problem = @"This file’s contents couldn’t be written to a temporary folder.";
		}
		NSString* oldPath = paths[0], *newPath = paths[1];
		dispatch_async(_queue, ^{
			HistoryModel* model = weakSelf;
			if(!model || model->_fileReads != read)
				return (void)[NSFileManager.defaultManager removeItemAtPath:folder error:nil];
			if(model->_shownFileFolder)
				[NSFileManager.defaultManager removeItemAtPath:model->_shownFileFolder error:nil];
			model->_shownFileFolder = folder;
			completion(problem ? nil : oldPath, problem ? nil : newPath, problem);
		});
	});
}

- (void)readDetailOf:(history::commit_t const&)commitReference completion:(void(^)(history::commit_detail_t const& detail, std::vector<bool> const& parentsInView))completion
{
	history::commit_t commit = commitReference; // a block keeps a reference, not the object: copy it
	NSUInteger read = ++_detailReads;
	NSString* git = _git, *commonDir = _commonDir;
	std::vector<std::string> revisions = history::revisions(_snapshot, _filter);
	bool firstParent = _filter.first_parent;
	// git log walks every parent of what it shows, so only first-parent mode
	// leaves parents out: there, the second and later ones unless loaded.
	std::vector<bool> known;
	for(size_t i = 0; i < commit.parents.size(); ++i)
		known.push_back(i == 0 || !firstParent || _rowOfCommit.count(commit.parents[i]));
	__weak HistoryModel* weakSelf = self;
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		auto detail = std::make_shared<history::commit_detail_t>(history::read_commit_detail(git, commonDir, commit));
		auto inView = std::make_shared<std::vector<bool>>(known);
		for(size_t i = 0; i < commit.parents.size(); ++i)
		{
			if(!(*inView)[i])
				(*inView)[i] = history::in_history(git, commonDir, commit.parents[i], revisions, firstParent);
		}
		dispatch_async(_queue, ^{
			HistoryModel* model = weakSelf;
			if(model && model->_detailReads == read)
				completion(*detail, *inView);
		});
	});
}

// MARK: - Saved filters

static NSString* const kFiltersKey = @"HistoryFilters"; // common Git folder → filter

static NSArray<NSNumber*>* KindNumbers (std::set<history::ref_kind_t> const& kinds)
{
	NSMutableArray* res = [NSMutableArray array];
	for(auto kind : kinds)
		[res addObject:@(int(kind))];
	return res;
}

+ (history::filter_t)savedFilterForRepository:(NSString*)commonDir
{
	history::filter_t filter;
	NSDictionary* saved = [[NSUserDefaults.standardUserDefaults dictionaryForKey:kFiltersKey] objectForKey:commonDir];
	if(![saved isKindOfClass:NSDictionary.class])
	{
		filter.hidden_kinds = { history::ref_kind_t::remote }; // a repository can have tens of thousands
		return filter;
	}
	for(NSString* name in saved[@"hidden"])
		filter.hidden.insert(to_s(name));
	for(NSNumber* kind in saved[@"hiddenKinds"])
	{
		if(kind.intValue >= int(history::ref_kind_t::branch) && kind.intValue <= int(history::ref_kind_t::tag))
			filter.hidden_kinds.insert(history::ref_kind_t(kind.intValue));
	}
	filter.worktrees_only = [saved[@"worktreesOnly"] boolValue];
	filter.first_parent   = [saved[@"firstParent"] boolValue];
	filter.base           = to_s(saved[@"base"] ?: @"");
	return filter;
}

+ (void)saveFilter:(history::filter_t const&)filter forRepository:(NSString*)commonDir
{
	NSMutableArray* hidden = [NSMutableArray array];
	for(auto const& name : filter.hidden)
		[hidden addObject:to_ns(name)];
	NSMutableDictionary* filters = [[NSUserDefaults.standardUserDefaults dictionaryForKey:kFiltersKey] mutableCopy] ?: [NSMutableDictionary dictionary];
	filters[commonDir] = @{
		@"hidden":        hidden,
		@"hiddenKinds":   KindNumbers(filter.hidden_kinds),
		@"worktreesOnly": @(filter.worktrees_only),
		@"firstParent":   @(filter.first_parent),
		@"base":          to_ns(filter.base),
	};
	[NSUserDefaults.standardUserDefaults setObject:filters forKey:kFiltersKey];
}
@end
