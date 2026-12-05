#import "../src/LSPWorkspaceEdit.h"
#import <document/OakDocumentController.h>

static std::string Apply (std::string text, NSArray<NSDictionary*>* edits)
{
	auto const replacements = LSPReplacementsForEdits(text, edits);
	for(auto it = replacements.rbegin(); it != replacements.rend(); ++it)
		text.replace(it->first.first, it->first.second - it->first.first, it->second);
	return text;
}

static NSDictionary* Edit (NSUInteger line, NSUInteger from, NSUInteger to, NSString* newText)
{
	return @{ @"range": @{ @"start": @{ @"line": @(line), @"character": @(from) }, @"end": @{ @"line": @(line), @"character": @(to) } }, @"newText": newText };
}

// Positions count UTF-16 code units: é is one (two bytes), 😀 two (four bytes).
void test_edits_use_utf16_columns ()
{
	std::string const text = "let s = \"é\"; foo\nx\U0001F600y = 1\n";
	OAK_ASSERT_EQ(Apply(text, @[ Edit(0, 13, 16, @"bar") ]), "let s = \"é\"; bar\nx\U0001F600y = 1\n");
	OAK_ASSERT_EQ(Apply(text, @[ Edit(1, 3, 4, @"z") ]), "let s = \"é\"; foo\nx\U0001F600z = 1\n");
	OAK_ASSERT_EQ(Apply(text, @[ Edit(0, 13, 16, @"a"), Edit(1, 0, 1, @"b") ]), "let s = \"é\"; a\nb\U0001F600y = 1\n");
}

void test_edits_clamp_to_the_line ()
{
	std::string const text = "ab\r\ncd";
	OAK_ASSERT_EQ(Apply(text, @[ Edit(0, 9, 9, @"!") ]), "ab!\r\ncd"); // before the line ending
	OAK_ASSERT_EQ(Apply(text, @[ Edit(7, 0, 0, @"!") ]), "ab\r\ncd!"); // past the last line: the end
	OAK_ASSERT_EQ(Apply(text, @[ @{ @"range": @"bogus", @"newText": @"x" }, @{ @"newText": @1 } ]), text); // malformed: skipped
}

void test_edits_by_uri ()
{
	NSDictionary* edit = Edit(0, 0, 1, @"x");
	NSDictionary* documentChanges = @{ @"documentChanges": @[
		@{ @"textDocument": @{ @"uri": @"file:///a" }, @"edits": @[ edit ] },
		@{ @"kind": @"create", @"uri": @"file:///b" },
		@{ @"textDocument": @{ @"uri": @"file:///a" }, @"edits": @[ edit ] },
	] };
	OAK_ASSERT_EQ(LSPEditsByURI(documentChanges).count, 1);
	OAK_ASSERT_EQ(LSPEditsByURI(documentChanges)[@"file:///a"].count, 2);
	OAK_ASSERT_EQ(LSPEditsByURI(@{ @"changes": @{ @"file:///c": @[ edit ] } })[@"file:///c"].count, 1);
	OAK_ASSERT_EQ(LSPEditsByURI(@{ @"changes": @"bogus" }).count, 0);
}

// A file no document has open is edited on disk.
void test_apply_edits_file_on_disk ()
{
	char pattern[] = "/tmp/textmate-lsp-edit-XXXXXX";
	OAK_ASSERT(mkdtemp(pattern) != nullptr);
	NSString* path = [@(pattern) stringByAppendingPathComponent:@"a.txt"];
	OAK_ASSERT([@"café = 1\n" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]);

	__block BOOL applied = NO;
	dispatch_sync(dispatch_get_main_queue(), ^{
		NSDictionary* workspaceEdit = @{ @"changes": @{ [NSURL fileURLWithPath:path].absoluteString: @[ Edit(0, 7, 8, @"2") ] } };
		applied = LSPApplyWorkspaceEdit(workspaceEdit, nullptr);
	});
	OAK_ASSERT(applied);
	OAK_ASSERT_EQ(std::string([NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil].UTF8String ?: ""), "café = 2\n");
	[NSFileManager.defaultManager removeItemAtPath:@(pattern) error:nil];
}
