#import "../src/history_url.h"

void test_round_trip ()
{
	for(NSString* path in @[ @"/Users/me/develop", @"/tmp/a&b=c+d#e;f%20g?h", @"/tmp/space é\ncheckout" ])
	{
		NSURL* url = history::url(path);
		OAK_ASSERT(url != nil);
		OAK_ASSERT([history::parse(url) isEqualToString:path]);
	}
}

void test_rejects_other_requests ()
{
	OAK_ASSERT(history::url(@"relative/path") == nil);
	OAK_ASSERT(history::url(@"") == nil);
	OAK_ASSERT(history::parse([NSURL URLWithString:@"textmate-compare://open?repository=%2Ftmp"]) == nil);
	OAK_ASSERT(history::parse([NSURL URLWithString:@"textmate-history://other?repository=%2Ftmp"]) == nil);
	OAK_ASSERT(history::parse([NSURL URLWithString:@"textmate-history://open?repository=tmp"]) == nil);
	OAK_ASSERT(history::parse([NSURL URLWithString:@"textmate-history://open?repository=%2Ftmp&x=1"]) == nil);
	OAK_ASSERT(history::parse([NSURL URLWithString:@"textmate-history://open?path=%2Ftmp"]) == nil);
}
