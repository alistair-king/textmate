#ifndef HISTORY_URL_H_R8M3TQ6Z
#define HISTORY_URL_H_R8M3TQ6Z

#import <Foundation/Foundation.h>
#import "../../Compare/src/compare_url.h"

// textmate-history://open?repository=<abs path>
//
// Shared by tm-history, History.app and TextMate's Window → Repository History.
// The path is any folder in a repository or worktree; History finds the
// repository. Values are encoded as Compare's are.

namespace history {

	static NSString* const kHistoryURLScheme = @"textmate-history";
	static NSString* const kHistoryURLHost   = @"open";

	inline NSURL* url (NSString* repository)
	{
		if(!repository.length || !repository.isAbsolutePath)
			return nil;
		NSURLComponents* components = [NSURLComponents new];
		components.scheme = kHistoryURLScheme;
		components.host   = kHistoryURLHost;
		components.path   = @"/";
		components.percentEncodedQuery = [@"repository=" stringByAppendingString:compare::encode_query_value(repository)];
		return components.URL;
	}

	// The requested path, or nil for anything else.
	inline NSString* parse (NSURL* url)
	{
		if(![url.scheme isEqualToString:kHistoryURLScheme] || ![url.host isEqualToString:kHistoryURLHost])
			return nil;
		NSString* query = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].percentEncodedQuery;
		if(![query hasPrefix:@"repository="] || [query rangeOfString:@"&"].location != NSNotFound)
			return nil;
		NSString* path = [[query substringFromIndex:@"repository=".length] stringByRemovingPercentEncoding];
		return path.isAbsolutePath ? path : nil;
	}

} /* history */

#endif /* end of include guard: HISTORY_URL_H_R8M3TQ6Z */
