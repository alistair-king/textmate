#pragma once
#import <EditorContextProtocol.h>
// editor_context::query comes from the includer: the helper's connection, or a test double.
#include <atomic>

// Each live MCP helper registers its terminal as a reviewer for its project.
// Reviews are done by the agent in another terminal tab, where the user sees
// them: TextMate types a prompt there and that agent claims and answers.
class ReviewAutomation {
    std::atomic<bool> stopping{false};
    NSString* directory = nil;
    NSString* project = nil;

    void identifyProject() {
        directory = [directory stringByResolvingSymlinksInPath];
        project = directory;
        NSTask* git = [[NSTask alloc] init];
        git.executableURL = [NSURL fileURLWithPath:@"/usr/bin/git"];
        git.currentDirectoryURL = [NSURL fileURLWithPath:directory];
        git.arguments = @[@"rev-parse", @"--show-toplevel", @"--path-format=absolute", @"--git-common-dir"];
        NSPipe* output = [NSPipe pipe];
        git.standardOutput = output;
        git.standardError = NSFileHandle.fileHandleWithNullDevice;
        git.standardInput = NSFileHandle.fileHandleWithNullDevice;
        if(![git launchAndReturnError:nil]) return;
        double deadline = editor_context::now() + 2;
        while(git.running && editor_context::now() < deadline) usleep(20000);
        if(git.running) {
            [git terminate];
            [git waitUntilExit];
            return;
        }
        if(git.terminationStatus) return;
        NSString* text = [[NSString alloc] initWithData:[output.fileHandleForReading readDataToEndOfFile] encoding:NSUTF8StringEncoding];
        NSArray* paths = [text componentsSeparatedByString:@"\n"];
        if(paths.count < 2 || ![paths[0] isAbsolutePath] || ![paths[1] isAbsolutePath]) return;
        directory = [paths[0] stringByResolvingSymlinksInPath];
        project = [paths[1] stringByResolvingSymlinksInPath];
    }

    std::atomic<bool> registered{false};

    void registerSession() {
        NSDictionary* result = editor_context::query(@"a2a_opt_in", @{
            @"projectPath": directory, @"projectId": project, @"automatic": @YES });
        if(result[@"error"]) fprintf(stderr, "textmate-mcp: Automatic review registration failed: %s\n", [result[@"error"] UTF8String]);
        else registered = true;
    }

    // Answers that say nothing about the review: TextMate was busy or the
    // connection failed. Waiting continues; anything else ends it.
    static bool transient(NSDictionary* result) {
        return [@[@"timeout", @"invalid_response", @"connection_failed", @"socket_error", @"service_unavailable"] containsObject:result[@"code"] ?: @""];
    }

    static NSDictionary* withTask(NSDictionary* result, NSDictionary* lookup) {
        NSMutableDictionary* res = [result mutableCopy];
        [res addEntriesFromDictionary:lookup];
        return res;
    }

public:
    // A review must be claimed within claimWindow seconds or it is canceled. One
    // call waits at most callBudget seconds, under MCP clients' tool timeouts
    // (Codex: 720 s); a claimed review is never canceled, a2a_wait_review waits on.
    double claimWindow = 180, callBudget = 600; // seconds; variables for tests

    void start() {
        NSDictionary* environment = NSProcessInfo.processInfo.environment;
        if(directory || ![environment[@"TM_A2A_AUTOMATIC"] isEqual:@"1"] || ![environment[@"TM_A2A_PROJECT"] isAbsolutePath]) return;
        directory = environment[@"TM_A2A_PROJECT"];
        identifyProject();
        registerSession();
    }
    // Ends waits for findings so shutdown is not held up by them.
    void stop() { stopping = true; }

    NSDictionary* send(NSDictionary* arguments, std::atomic<bool>& cancelled) {
        if(directory && !arguments[@"cardUrl"] && !registered) registerSession(); // TextMate was busy at launch
        NSDictionary* submission = editor_context::query(@"a2a_send_review", arguments);
        if(arguments[@"cardUrl"] || submission[@"error"] || !submission[@"task"][@"id"]) return submission;
        NSDictionary* lookup = @{ @"cardUrl": submission[@"cardUrl"], @"taskId": submission[@"task"][@"id"] };
        return wait(lookup, submission[@"task"], cancelled);
    }

    // a2a_wait_review: waits on for the findings of a review sent from this session.
    NSDictionary* wait(NSDictionary* lookup, std::atomic<bool>& cancelled) {
        NSDictionary* task = editor_context::query(@"a2a_get_task", lookup);
        if(task[@"error"] && !transient(task)) return withTask(task, lookup);
        return wait(lookup, task[@"error"] ? nil : task, cancelled);
    }

private:
    NSDictionary* wait(NSDictionary* lookup, NSDictionary* task, std::atomic<bool>& cancelled) {
        double const start = editor_context::now();
        while(!cancelled && !stopping) {
            NSString* state = task[@"status"][@"state"];
            if(task && ![@[@"TASK_STATE_SUBMITTED", @"TASK_STATE_WORKING"] containsObject:state])
                return @{ @"cardUrl": lookup[@"cardUrl"], @"task": task };
            double const elapsed = editor_context::now() - start;
            if([state isEqual:@"TASK_STATE_SUBMITTED"] && elapsed >= claimWindow) {
                editor_context::query(@"a2a_cancel_task", lookup);
                return withTask(editor_context::failure(@"No agent claimed the review within three minutes, so it was canceled. The reviewer may be busy with long work or waiting for input in its terminal; request the review again later.", @"review_unclaimed"), lookup);
            }
            if(elapsed >= callBudget)
                return @{ @"cardUrl": lookup[@"cardUrl"], @"taskId": lookup[@"taskId"], @"task": task ?: NSNull.null, @"inProgress": @YES,
                    @"next": @"The reviewer is still working on this review. Call a2a_wait_review with this cardUrl and taskId to wait for its findings." };
            usleep(200000);
            NSDictionary* next = editor_context::query(@"a2a_get_task", lookup);
            if(next[@"error"] && !transient(next)) return withTask(next, lookup);
            if(!next[@"error"]) task = next;
        }
        // The client gave up or this helper is stopping: a queued request is withdrawn,
        // a claimed one is left to finish, its findings readable with a2a_get_task.
        if(![task[@"status"][@"state"] isEqual:@"TASK_STATE_WORKING"])
            editor_context::query(@"a2a_cancel_task", lookup);
        return withTask(editor_context::failure(@"The wait for findings was canceled.", @"review_canceled"), lookup);
    }
};
