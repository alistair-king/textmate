@class WKWebView;

@interface HOAutoScroll : NSObject
- (instancetype)initWithWebView:(WKWebView*)webView;
// Call when the navigation commits: the script must run in the new document.
- (void)install;
@end
