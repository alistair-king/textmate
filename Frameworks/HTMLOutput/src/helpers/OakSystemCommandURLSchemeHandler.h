#import <WebKit/WebKit.h>

@interface OakSystemCommandURLSchemeHandler : NSObject <WKURLSchemeHandler>
@property (nonatomic) std::map<std::string, std::string> environment;
@property (nonatomic) BOOL disabled; // the command set disableJavaScriptAPI
@end
