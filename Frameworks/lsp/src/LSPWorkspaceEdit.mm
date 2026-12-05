#import "LSPWorkspaceEdit.h"
#import <document/OakDocument.h>
#import <document/OakDocumentController.h>
#import <document/OakDocumentEditor.h>
#import <OakFoundation/NSString Additions.h>
#import <text/utf16.h>
#import <ns/ns.h>
#import <os/log.h>
#include <vector>

NSDictionary<NSString*, NSArray<NSDictionary*>*>* LSPEditsByURI (NSDictionary* workspaceEdit)
{
	NSMutableDictionary<NSString*, NSArray<NSDictionary*>*>* res = [NSMutableDictionary dictionary];
	if(![workspaceEdit isKindOfClass:NSDictionary.class])
		return res;

	if(NSArray* documentChanges = workspaceEdit[@"documentChanges"]; [documentChanges isKindOfClass:NSArray.class])
	{
		for(NSDictionary* change in documentChanges)
		{
			if(![change isKindOfClass:NSDictionary.class] || ![change[@"textDocument"] isKindOfClass:NSDictionary.class])
				continue; // a file operation (create, rename, delete)
			NSString* uri = change[@"textDocument"][@"uri"];
			NSArray* edits = change[@"edits"];
			if([uri isKindOfClass:NSString.class] && [edits isKindOfClass:NSArray.class])
				res[uri] = [(res[uri] ?: @[ ]) arrayByAddingObjectsFromArray:edits];
		}
	}
	else if(NSDictionary* changes = workspaceEdit[@"changes"]; [changes isKindOfClass:NSDictionary.class])
	{
		for(NSString* uri in changes)
		{
			if([changes[uri] isKindOfClass:NSArray.class])
				res[uri] = changes[uri];
		}
	}
	return res;
}

std::multimap<std::pair<size_t, size_t>, std::string> LSPReplacementsForEdits (std::string const& text, NSArray<NSDictionary*>* edits)
{
	std::vector<size_t> lineStarts(1, 0);
	for(size_t i = 0; i < text.size(); ++i)
	{
		if(text[i] == '\n')
			lineStarts.push_back(i + 1);
	}

	auto offset = [&](id position) -> size_t {
		if(![position isKindOfClass:NSDictionary.class])
			return text.size();
		NSInteger const line = [position[@"line"] respondsToSelector:@selector(integerValue)] ? [position[@"line"] integerValue] : 0;
		NSInteger const character = [position[@"character"] respondsToSelector:@selector(integerValue)] ? [position[@"character"] integerValue] : 0;
		if(line < 0)
			return 0;
		if((size_t)line >= lineStarts.size())
			return text.size();

		size_t const bol = lineStarts[line];
		size_t eol = (size_t)line + 1 < lineStarts.size() ? lineStarts[line + 1] - 1 : text.size();
		if(eol > bol && text[eol - 1] == '\r')
			--eol; // the line ending is not part of the line
		return bol + utf16::offset_for_column(text.substr(bol, eol - bol), std::max<NSInteger>(character, 0));
	};

	std::multimap<std::pair<size_t, size_t>, std::string> res;
	for(NSDictionary* edit in edits)
	{
		if(![edit isKindOfClass:NSDictionary.class] || ![edit[@"range"] isKindOfClass:NSDictionary.class] || ![edit[@"newText"] isKindOfClass:NSString.class])
			continue;
		size_t from = offset(edit[@"range"][@"start"]), to = offset(edit[@"range"][@"end"]);
		if(from > to)
			std::swap(from, to);
		res.emplace(std::make_pair(from, to), to_s(edit[@"newText"]));
	}
	return res;
}

static BOOL ApplyEditsToFile (NSString* path, NSArray<NSDictionary*>* edits, NSString** failureReason)
{
	NSError* error;
	NSString* content = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:&error];
	if(!content)
	{
		*failureReason = [NSString stringWithFormat:@"Cannot read %@: %@", path.lastPathComponent, error.localizedDescription];
		return NO;
	}

	std::string text = to_s(content);
	auto const replacements = LSPReplacementsForEdits(text, edits);
	for(auto it = replacements.rbegin(); it != replacements.rend(); ++it) // last first, so earlier offsets stay valid
		text.replace(it->first.first, it->first.second - it->first.first, it->second);

	if(![to_ns(text) writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error])
	{
		os_log_error(OS_LOG_DEFAULT, "[LSP] Failed to write %{public}@: %{public}@", path, error.localizedDescription);
		*failureReason = [NSString stringWithFormat:@"Cannot write %@: %@", path.lastPathComponent, error.localizedDescription];
		return NO;
	}
	return YES;
}

BOOL LSPApplyWorkspaceEdit (NSDictionary* workspaceEdit, NSString** failureReason)
{
	NSString* failure;
	NSDictionary<NSString*, NSArray<NSDictionary*>*>* editsByURI = LSPEditsByURI(workspaceEdit);
	for(NSString* uri in editsByURI)
	{
		NSArray<NSDictionary*>* edits = editsByURI[uri];
		NSString* path = [NSURL URLWithString:uri].path;
		if(!edits.count || !path)
			continue;

		OakDocument* document = [OakDocumentController.sharedInstance documentWithPath:path];
		if(document.isLoaded) // the server's positions are in the text it was sent, i.e. this buffer
		{
			OakDocumentEditor* editor = document.documentEditors.firstObject ?: [OakDocumentEditor documentEditorWithDocument:document fontScaleFactor:1 themeUUID:nil];
			[editor performReplacements:LSPReplacementsForEdits(to_s(document.content), edits)];
		}
		else
		{
			ApplyEditsToFile(path, edits, &failure);
		}
	}

	if(failureReason)
		*failureReason = failure;
	return failure == nil;
}
