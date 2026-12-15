#import "../src/compare_url.h"

static compare::request_t RoundTrip (NSString* left, NSString* right, NSString* focus)
{
	compare::request_t request;
	NSURL* url = compare::url(left, right, focus);
	OAK_ASSERT(url != nil);
	OAK_ASSERT(compare::parse(url, &request));
	return request;
}

void test_round_trip_plain_paths ()
{
	compare::request_t request = RoundTrip(@"/Users/me/develop", @"/Users/me/feature", nil);
	OAK_ASSERT([request.left isEqualToString:@"/Users/me/develop"]);
	OAK_ASSERT([request.right isEqualToString:@"/Users/me/feature"]);
	OAK_ASSERT(request.focus == nil);
}

void test_round_trip_separator_characters ()
{
	NSString* left  = @"/tmp/a&b=c+d#e;f%20g?h";
	NSString* right = @"/tmp/space é\ncheckout";
	compare::request_t request = RoundTrip(left, right, @"Frameworks/a&b");
	OAK_ASSERT([request.left isEqualToString:left]);
	OAK_ASSERT([request.right isEqualToString:right]);
	OAK_ASSERT([request.focus isEqualToString:@"Frameworks/a&b"]);
}

void test_empty_focus_is_omitted ()
{
	compare::request_t request = RoundTrip(@"/a", @"/b", @"");
	OAK_ASSERT(request.focus == nil);
	OAK_ASSERT([compare::url(@"/a", @"/b", @"").absoluteString rangeOfString:@"focus"].location == NSNotFound);
}

void test_rejects_invalid_requests ()
{
	OAK_ASSERT(compare::url(@"relative", @"/b") == nil);
	OAK_ASSERT(compare::url(@"/a", nil) == nil);
	OAK_ASSERT(compare::url(@"/a", @"/b", @"/absolute") == nil);
	OAK_ASSERT(compare::url(@"/a", @"/b", @"x/../y") == nil);
	OAK_ASSERT(compare::url(@"/a", @"/b", @"x//y") == nil);
	OAK_ASSERT(compare::url(@"/a", @"/b", @"./x") == nil);

	OAK_ASSERT(!compare::parse([NSURL URLWithString:@"textmate-theme-editor://compare/?left=%2Fa&right=%2Fb"], nullptr));
	OAK_ASSERT(!compare::parse([NSURL URLWithString:@"textmate-compare://other/?left=%2Fa&right=%2Fb"], nullptr));
	OAK_ASSERT(!compare::parse([NSURL URLWithString:@"textmate-compare://compare/?left=%2Fa"], nullptr));
	OAK_ASSERT(!compare::parse([NSURL URLWithString:@"textmate-compare://compare/?left=a&right=%2Fb"], nullptr));
	OAK_ASSERT(!compare::parse([NSURL URLWithString:@"textmate-compare://compare/?left=%2Fa&right=%2Fb&left=%2Fc"], nullptr));
	OAK_ASSERT(!compare::parse([NSURL URLWithString:@"textmate-compare://compare/?left=%2Fa&right=%2Fb&extra=1"], nullptr));
	OAK_ASSERT(!compare::parse([NSURL URLWithString:@"textmate-compare://compare/?left=%2Fa&right=%2Fb&focus=..%2Fx"], nullptr));
	OAK_ASSERT(!compare::parse([NSURL URLWithString:@"textmate-compare://compare/?left=%2Fa&right=%2Fb&flag"], nullptr));
}

void test_uncommitted_round_trip ()
{
	compare::request_t request;
	NSURL* url = compare::uncommitted_url(@"/tmp/a&b worktree", @"src/x");
	OAK_ASSERT(url != nil);
	OAK_ASSERT(compare::parse(url, &request));
	OAK_ASSERT(request.uncommitted);
	OAK_ASSERT(request.left == nil);
	OAK_ASSERT([request.right isEqualToString:@"/tmp/a&b worktree"]);
	OAK_ASSERT([request.focus isEqualToString:@"src/x"]);

	OAK_ASSERT(compare::parse(compare::url(@"/a", @"/b"), &request));
	OAK_ASSERT(!request.uncommitted);
}

void test_rejects_invalid_uncommitted_requests ()
{
	OAK_ASSERT(compare::uncommitted_url(@"relative") == nil);
	OAK_ASSERT(compare::uncommitted_url(@"/a", @"../x") == nil);

	OAK_ASSERT(!compare::parse([NSURL URLWithString:@"textmate-compare://uncommitted/"], nullptr));
	OAK_ASSERT(!compare::parse([NSURL URLWithString:@"textmate-compare://uncommitted/?root=a"], nullptr));
	OAK_ASSERT(!compare::parse([NSURL URLWithString:@"textmate-compare://uncommitted/?left=%2Fa&right=%2Fb"], nullptr));
	OAK_ASSERT(!compare::parse([NSURL URLWithString:@"textmate-compare://uncommitted/?root=%2Fa&root=%2Fb"], nullptr));
	OAK_ASSERT(!compare::parse([NSURL URLWithString:@"textmate-compare://compare/?root=%2Fa"], nullptr));
}

void test_parses_unencoded_plus_literally ()
{
	compare::request_t request;
	OAK_ASSERT(compare::parse([NSURL URLWithString:@"textmate-compare://compare/?left=%2Fa+b&right=%2Fc"], &request));
	OAK_ASSERT([request.left isEqualToString:@"/a+b"]);
}

// Decodes a txmt://open URL as TextMate's handler does: split on & and =,
// then percent-decode each part.
static NSDictionary<NSString*, NSString*>* TextMateParameters (NSURL* url)
{
	NSMutableDictionary* parameters = [NSMutableDictionary dictionary];
	for(NSString* part in [url.query componentsSeparatedByString:@"&"])
	{
		NSArray* keyValue = [part componentsSeparatedByString:@"="];
		if(keyValue.count == 2)
			parameters[[keyValue[0] stringByRemovingPercentEncoding]] = [keyValue[1] stringByRemovingPercentEncoding];
	}
	return parameters;
}

void test_textmate_url_opens_file_at_line ()
{
	NSURL* url = compare::textmate_url(@"/Users/me/develop/src/main.mm", 42);
	OAK_ASSERT([url.scheme isEqualToString:@"txmt"] && [url.host isEqualToString:@"open"]);
	NSDictionary* parameters = TextMateParameters(url);
	OAK_ASSERT([parameters[@"url"] isEqualToString:@"file:///Users/me/develop/src/main.mm"]);
	OAK_ASSERT([parameters[@"line"] isEqualToString:@"42"]);
	OAK_ASSERT(TextMateParameters(compare::textmate_url(@"/tmp/a.txt"))[@"line"] == nil);
}

void test_textmate_url_encodes_separators ()
{
	NSString* path = @"/tmp/a&b=c+d#e;f%20g?h/space é.txt";
	NSDictionary* parameters = TextMateParameters(compare::textmate_url(path, 1));
	OAK_ASSERT([parameters[@"url"] isEqualToString:[@"file://" stringByAppendingString:path]]);
	OAK_ASSERT(compare::textmate_url(@"relative/path") == nil);
}
