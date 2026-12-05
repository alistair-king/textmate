#import <Foundation/Foundation.h>

// HTML output from TextMate (command output, previews, local files) may use
// the TextMate JavaScript API; web content shown in it (frames, popups) may not.

inline BOOL HOIsLocalScheme (NSString* scheme)
{
	return scheme && [@[ @"file", @"tm-file", @"x-txmt-filehandle" ] containsObject:scheme.lowercaseString];
}

// For a URL scheme handler. WebKit sends no Origin for top-level and
// same-origin loads, the page's origin for cross-origin ones (e.g. "tm-file://",
// or "null" from file: pages), so a web frame's request names its site.
inline BOOL HORequestIsFromLocalContent (NSURLRequest* request)
{
	NSString* origin = [request valueForHTTPHeaderField:@"Origin"];
	if(origin && ![origin isEqualToString:@"null"] && !HOIsLocalScheme([NSURL URLWithString:origin].scheme))
		return NO;
	NSString* mainDocumentScheme = request.mainDocumentURL.scheme.lowercaseString;
	return ![@[ @"http", @"https" ] containsObject:mainDocumentScheme ?: @""];
}
