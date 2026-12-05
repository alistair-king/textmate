#import <Foundation/Foundation.h>
#import <EditorContextProtocol.h>
#include <mutex>
#include <thread>

// Exercise the helper's registration and its wait for findings without opening
// a socket. Reviews are done by an agent in another terminal tab, played here by
// a thread claiming and answering; the helper itself never reviews.
static std::mutex stateMutex;
static NSMutableDictionary* currentTask;
static NSDictionary* enrolled;
static bool claimedByHelper = false;
static bool canceledByHelper = false;
static int failedPolls = 0; // a2a_get_task answers TextMate's busy timeout this many times
namespace editor_context {
static NSDictionary* query(NSString* method, NSDictionary* arguments) {
    std::lock_guard<std::mutex> lock(stateMutex);
    if([method isEqual:@"a2a_opt_in"]) {
        enrolled = arguments;
        return @{ @"cardUrl": @"test-card" };
    }
    if([method isEqual:@"a2a_send_review"]) {
        currentTask = [@{ @"id": @"test-task", @"status": @{ @"state": @"TASK_STATE_SUBMITTED" },
            @"history": @[@{ @"parts": @[@{ @"text": arguments[@"review"] }] }] } mutableCopy];
        return @{ @"cardUrl": @"test-card", @"task": [currentTask copy] };
    }
    if([method isEqual:@"a2a_claim"] || [method isEqual:@"a2a_reply"]) {
        claimedByHelper = true;
        return failure(@"The helper must not take or answer reviews.");
    }
    if([method isEqual:@"a2a_get_task"]) {
        if(failedPolls > 0) {
            --failedPolls;
            return failure(@"TextMate did not respond within three seconds.", @"timeout");
        }
        return [currentTask copy];
    }
    if([method isEqual:@"a2a_cancel_task"]) {
        canceledByHelper = true;
        currentTask[@"status"] = @{ @"state": @"TASK_STATE_CANCELED" };
        return [currentTask copy];
    }
    return failure(@"Unexpected test method.");
}
}
#import "../src/ReviewAutomation.h"

static void require(bool condition, NSString* message) {
    if(!condition) { fprintf(stderr, "%s\n", message.UTF8String); exit(1); }
}

static NSString* state() {
    std::lock_guard<std::mutex> lock(stateMutex);
    return currentTask[@"status"][@"state"];
}

// The reviewing agent in the other terminal: claims, then answers with findings.
static void claim() {
    std::lock_guard<std::mutex> lock(stateMutex);
    currentTask[@"status"] = @{ @"state": @"TASK_STATE_WORKING" };
}

static void answer(NSString* findings) {
    std::lock_guard<std::mutex> lock(stateMutex);
    currentTask[@"status"] = @{ @"state": @"TASK_STATE_COMPLETED" };
    currentTask[@"artifacts"] = @[@{ @"parts": @[@{ @"text": findings }] }];
}

static bool hasFindings(NSDictionary* result) {
    return [result[@"task"][@"status"][@"state"] isEqual:@"TASK_STATE_COMPLETED"] &&
        [result[@"task"][@"artifacts"][0][@"parts"][0][@"text"] containsString:@"example.cc:12"];
}

int main(int argc, char const* argv[]) {
    @autoreleasepool {
        NSString* scenario = argc > 1 ? @(argv[1]) : @"success";
        char pattern[] = "/tmp/textmate-review-test-XXXXXX";
        require(mkdtemp(pattern) != nullptr, @"Cannot create fixture directory.");
        NSString* directory = @(pattern);
        setenv("TM_A2A_AUTOMATIC", "1", 1);
        setenv("TM_A2A_PROJECT", directory.UTF8String, 1);
        ReviewAutomation automation;
        automation.claimWindow = 2;
        automation.callBudget  = 4;
        automation.start();
        require([enrolled[@"automatic"] boolValue], @"Helper did not register for automatic reviews.");
        require([enrolled[@"projectPath"] isEqual:[directory stringByResolvingSymlinksInPath]], @"Wrong project registered.");

        std::atomic<bool> canceled{false};
        NSDictionary* result = nil;
        if([scenario isEqual:@"transient"]) failedPolls = 5;
        std::thread sender([&] { @autoreleasepool {
            result = automation.send(@{ @"review": @"FIXED DIFF CONTENT", @"messageId": @"stable-diff" }, canceled);
        } });
        usleep(500000); // the helper waits; nothing reviews in its place
        require([state() isEqual:@"TASK_STATE_SUBMITTED"], @"The review was picked up without a reviewing agent.");

        if([scenario isEqual:@"success"] || [scenario isEqual:@"transient"]) { claim(); answer(@"example.cc:12 has a regression."); }
        if([scenario isEqual:@"cancel"]) canceled = true;
        if([scenario isEqual:@"cancel-working"]) { claim(); usleep(300000); canceled = true; }
        if([scenario isEqual:@"shutdown"]) automation.stop();
        if([scenario isEqual:@"in-progress"]) claim(); // the review outlasts the call
        sender.join();

        require(!claimedByHelper, @"The helper claimed or answered a review itself.");
        if([scenario isEqual:@"success"] || [scenario isEqual:@"transient"]) {
            require(hasFindings(result), @"Findings did not reach the sender (a busy TextMate must not end the wait).");
        }
        else if([scenario isEqual:@"unclaimed"]) {
            require([result[@"code"] isEqual:@"review_unclaimed"] && [result[@"taskId"] isEqual:@"test-task"], @"An unclaimed review did not end the wait, naming its task.");
            require(canceledByHelper, @"The unclaimed review was not canceled.");
        }
        else if([scenario isEqual:@"in-progress"]) {
            require([result[@"inProgress"] boolValue] && [result[@"taskId"] isEqual:@"test-task"] && [result[@"cardUrl"] isEqual:@"test-card"], @"A review still in progress did not return its task.");
            require(!canceledByHelper, @"A review the reviewer was working on was canceled.");
            std::thread reviewer([] { usleep(500000); answer(@"example.cc:12 has a regression."); });
            NSDictionary* waited = automation.wait(@{ @"cardUrl": result[@"cardUrl"], @"taskId": result[@"taskId"] }, canceled);
            reviewer.join();
            require(hasFindings(waited), @"a2a_wait_review did not return the findings.");
        }
        else if([scenario isEqual:@"cancel-working"]) {
            require([result[@"code"] isEqual:@"review_canceled"], @"Cancellation did not end the sender's wait.");
            require(!canceledByHelper && [state() isEqual:@"TASK_STATE_WORKING"], @"A claimed review was canceled with the wait.");
        }
        else {
            require([result[@"code"] isEqual:@"review_canceled"], @"Cancellation did not end the sender's wait.");
            require(canceledByHelper, @"The abandoned review was not canceled.");
        }
        [NSFileManager.defaultManager removeItemAtPath:directory error:nil];
        printf("Automatic review %s passed.\n", scenario.UTF8String);
    }
}
