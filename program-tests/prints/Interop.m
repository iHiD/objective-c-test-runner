#import "Interop.h"

#import <stdio.h>
#import <stdlib.h>
#import <string.h>
#import <unistd.h>

static FILE *calls;
static FILE *replies;
static char *reply;
static size_t replySize;

// A student's atexit handler or @catch block can't keep the program alive after _exit.
static void stop(int code)
{
    fflush(NULL);
    _exit(code);
}

static const char *sendCall(const char *call)
{
    fputs(call, calls);
    fputc('\n', calls);
    fflush(calls);

    if (getline(&reply, &replySize, replies) < 0)
        stop(1);
    reply[strcspn(reply, "\n")] = '\0';

    char *value = strchr(reply, '\t');
    if (value)
        *value++ = '\0';
    if (strcmp(reply, "done") == 0)
        stop(0);
    if (strcmp(reply, "ok") != 0)
        stop(1);
    return value ? value : "";
}

// This runs before main and before Foundation is ready, so it uses C only.
__attribute__((constructor)) static void startInterop(void)
{
    const char *callsPath = getenv("INTEROP_CALLS");
    const char *repliesPath = getenv("INTEROP_REPLIES");

    if (!callsPath || !repliesPath || !(calls = fopen(callsPath, "w")) ||
        !(replies = fopen(repliesPath, "r"))) {
        fputs("INTEROP_CALLS and INTEROP_REPLIES must name the two pipes.\n", stderr);
        _exit(1);
    }
    sendCall("program_started\t0");
}

@implementation Interop

+ (NSString *)exec:(NSString *)name line:(int)line arguments:(NSArray *)arguments
{
    NSMutableString *call = [NSMutableString stringWithFormat:@"%@\t%d", name, line];
    for (id argument in arguments) {
        [call appendFormat:@"\t%@", argument];
    }
    return [NSString stringWithUTF8String:sendCall([call UTF8String])];
}

@end
