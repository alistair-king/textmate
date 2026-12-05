#import "OakSystemCommandURLSchemeHandler.h"
#import "HOLocalContent.h"
#import <io/exec.h>
#import <oak/oak.h>

// This scheme handler implements a synchronous command execution bridge for WKWebView.
// JavaScript uses synchronous XMLHttpRequest to tm-system:// which blocks the JS thread
// until this handler returns. The command is executed, output collected, and returned as JSON.
// This preserves the synchronous TextMate.system(cmd, null) behavior the Git bundle depends on.

@implementation OakSystemCommandURLSchemeHandler
{
	NSMutableSet* _runningTasks; // WebKit raises when a stopped task is answered
}

- (void)webView:(WKWebView*)webView startURLSchemeTask:(id<WKURLSchemeTask>)urlSchemeTask
{
	if(_disabled || !HORequestIsFromLocalContent(urlSchemeTask.request))
	{
		[self respondToTask:urlSchemeTask withJSON:@{ @"outputString": @"", @"errorString": @"TextMate.system is not available to this page", @"status": @(-1) }];
		return;
	}

	// The command is passed as the request body (POST) or URL query parameter (GET)
	NSString* command = nil;

	if(NSData* body = urlSchemeTask.request.HTTPBody)
	{
		command = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
	}
	else
	{
		NSURLComponents* components = [NSURLComponents componentsWithURL:urlSchemeTask.request.URL resolvingAgainstBaseURL:NO];
		for(NSURLQueryItem* item in components.queryItems)
		{
			if([item.name isEqualToString:@"cmd"])
			{
				command = item.value;
				break;
			}
		}
	}

	if(!command || command.length == 0)
	{
		NSDictionary* errorResult = @{
			@"outputString": @"",
			@"errorString": @"No command provided",
			@"status": @(-1)
		};
		[self respondToTask:urlSchemeTask withJSON:errorResult];
		return;
	}

	io::process_t process = io::spawn(std::vector<std::string>{ "/bin/sh", "-c", [command UTF8String] }, _environment);
	if(!process)
	{
		NSDictionary* errorResult = @{
			@"outputString": @"",
			@"errorString": @"Failed to spawn process",
			@"status": @(-1)
		};
		[self respondToTask:urlSchemeTask withJSON:errorResult];
		return;
	}

	// Close stdin immediately for synchronous commands
	if(process.in != -1)
		close(process.in);

	// The page waits (synchronous XMLHttpRequest), TextMate does not: run the
	// command off the main thread, reading stdout and stderr together so a
	// full pipe cannot stall it.
	_runningTasks = _runningTasks ?: [NSMutableSet set];
	[_runningTasks addObject:urlSchemeTask];

	__block std::string stdoutStr, stderrStr;
	__block int status = 0;
	dispatch_group_t group = dispatch_group_create();
	dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
	dispatch_group_async(group, queue, ^{ io::exhaust_fd(process.out, &stdoutStr); });
	dispatch_group_async(group, queue, ^{ io::exhaust_fd(process.err, &stderrStr); });
	dispatch_group_async(group, queue, ^{
		if(waitpid(process.pid, &status, 0) != process.pid)
			perror("OakSystemCommandURLSchemeHandler: waitpid");
	});

	dispatch_group_notify(group, dispatch_get_main_queue(), ^{
		if(![_runningTasks containsObject:urlSchemeTask])
			return;
		[_runningTasks removeObject:urlSchemeTask];

		int exitCode = WIFEXITED(status) ? WEXITSTATUS(status) : -1;
		NSString* outStr = [NSString stringWithUTF8String:stdoutStr.c_str()] ?: @"";
		NSString* errStr = [NSString stringWithUTF8String:stderrStr.c_str()] ?: @"";
		[self respondToTask:urlSchemeTask withJSON:@{ @"outputString": outStr, @"errorString": errStr, @"status": @(exitCode) }];
	});
}

- (void)respondToTask:(id<WKURLSchemeTask>)urlSchemeTask withJSON:(NSDictionary*)dict
{
	NSData* jsonData = [NSJSONSerialization dataWithJSONObject:dict options:0 error:nil];
	if(!jsonData)
		jsonData = [@"{\"outputString\":\"\",\"errorString\":\"JSON serialization failed\",\"status\":-1}" dataUsingEncoding:NSUTF8StringEncoding];

	NSDictionary* headers = @{
		@"Content-Type": @"application/json",
		@"Content-Length": [NSString stringWithFormat:@"%lu", (unsigned long)jsonData.length],
		@"Access-Control-Allow-Origin": @"*"
	};

	NSHTTPURLResponse* response = [[NSHTTPURLResponse alloc] initWithURL:urlSchemeTask.request.URL
		statusCode:200 HTTPVersion:@"HTTP/1.1" headerFields:headers];
	[urlSchemeTask didReceiveResponse:response];
	[urlSchemeTask didReceiveData:jsonData];
	[urlSchemeTask didFinish];
}

- (void)webView:(WKWebView*)webView stopURLSchemeTask:(id<WKURLSchemeTask>)urlSchemeTask
{
	[_runningTasks removeObject:urlSchemeTask]; // the command runs on, unanswered
}
@end
