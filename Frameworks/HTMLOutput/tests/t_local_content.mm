#import "../src/helpers/HOLocalContent.h"

static NSURLRequest* Request (NSString* url, NSString* origin, NSString* mainDocument)
{
	NSMutableURLRequest* request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
	if(origin)
		[request setValue:origin forHTTPHeaderField:@"Origin"];
	request.mainDocumentURL = mainDocument ? [NSURL URLWithString:mainDocument] : nil;
	return request;
}

// TextMate's own pages reach tm-system:// and tm-file://; web content shown
// in HTML output (a remote iframe or popup) does not. WebKit sends no Origin
// for same-origin loads and the page's origin for cross-origin ones.
void test_requests_from_web_content_are_refused ()
{
	OAK_ASSERT(HORequestIsFromLocalContent(Request(@"tm-system://localhost/run", @"tm-file://", @"tm-file:///tmp/page.html")));
	OAK_ASSERT(HORequestIsFromLocalContent(Request(@"tm-file:///etc/hosts", nil, @"tm-file:///tmp/page.html")));
	OAK_ASSERT(HORequestIsFromLocalContent(Request(@"tm-system://localhost/run", @"null", @"file:///tmp/page.html")));
	OAK_ASSERT(HORequestIsFromLocalContent(Request(@"tm-system://localhost/run", @"x-txmt-filehandle://job", nil)));

	OAK_ASSERT(!HORequestIsFromLocalContent(Request(@"tm-system://localhost/run", @"http://example.com", @"tm-file:///tmp/page.html"))); // iframe
	OAK_ASSERT(!HORequestIsFromLocalContent(Request(@"tm-file:///etc/hosts", @"https://example.com", @"tm-file:///tmp/page.html")));
	OAK_ASSERT(!HORequestIsFromLocalContent(Request(@"tm-file:///etc/hosts", nil, @"https://example.com/"))); // popup
}

void test_local_schemes ()
{
	for(NSString* scheme in @[ @"file", @"tm-file", @"x-txmt-filehandle", @"TM-FILE" ])
		OAK_ASSERT(HOIsLocalScheme(scheme));
	for(NSString* scheme in @[ @"http", @"https", @"about", @"data", @"" ])
		OAK_ASSERT(!HOIsLocalScheme(scheme));
	OAK_ASSERT(!HOIsLocalScheme(nil));
}
