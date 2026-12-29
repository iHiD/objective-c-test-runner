// Linked into every program that bin/build-program.sh builds.
// When the program crashes, or an exception reaches the top without a @catch,
// this writes what stopped it and the addresses on the stack to the file named by PROGRAM_CRASH_REPORT,
// so bin/run-program.sh can say where it stopped.
// After a signal, the program dies of the same signal, so its exit code and error output are unchanged.
// After an exception, it prints the exception's name and reason, as GNUstep does, and exits with 1.

// musl names the registers in a ucontext_t, such as REG_RIP, only with _GNU_SOURCE.
#define _GNU_SOURCE

#import <Foundation/Foundation.h>

#include <fcntl.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <ucontext.h>
#include <unistd.h>
#include <unwind.h>

#define MAX_FRAMES 100

static const int crash_signals[] = {SIGSEGV, SIGBUS, SIGFPE, SIGILL, SIGABRT};
static const char *report_path;
static int report_fd = -1;
static int frames;
static uintptr_t asserted_from[MAX_FRAMES];
static int asserted_frames;
static const char *failed_assertion;
static char alternate_stack[64 * 1024];

static void write_text(const char *text, size_t length)
{
    while (length > 0) {
        ssize_t written = write(report_fd, text, length);
        if (written <= 0)
            return;
        text += written;
        length -= (size_t)written;
    }
}

// A report's fields are one on each line, so new lines and backslashes in them are escaped.
static void write_field(const char *text)
{
    for (const char *c = text; *c; c++) {
        if (*c == '\n')
            write_text("\\n", 2);
        else if (*c == '\\')
            write_text("\\\\", 2);
        else
            write_text(c, 1);
    }
    write_text("\n", 1);
}

static void write_number(uintptr_t value)
{
    char digits[2 + 2 * sizeof value + 1];
    int length = 0;
    digits[length++] = '0';
    digits[length++] = 'x';
    for (int shift = (int)(8 * sizeof value) - 4; shift >= 0; shift -= 4)
        digits[length++] = "0123456789abcdef"[(value >> shift) & 15];
    digits[length++] = '\n';
    write_text(digits, (size_t)length);
}

static uintptr_t frame_address(struct _Unwind_Context *context)
{
    int before = 0;
    uintptr_t address = _Unwind_GetIPInfo(context, &before);
    // A return address points after the call, so step back into the call itself.
    return !before && address > 0 ? address - 1 : address;
}

static _Unwind_Reason_Code write_frame(struct _Unwind_Context *context, void *unused)
{
    (void)unused;
    write_number(frame_address(context));
    return ++frames < MAX_FRAMES ? _URC_NO_REASON : _URC_END_OF_STACK;
}

static _Unwind_Reason_Code keep_frame(struct _Unwind_Context *context, void *unused)
{
    (void)unused;
    asserted_from[asserted_frames] = frame_address(context);
    return ++asserted_frames < MAX_FRAMES ? _URC_NO_REASON : _URC_END_OF_STACK;
}

#if defined(__x86_64__)
// musl's return from a signal handler has no unwind information on x86-64, so the unwinder stops in
// the handler. There the stack is walked from the registers the signal interrupted, through the
// frame pointers that the program's code keeps, because it is built without optimisation.
// Each frame must sit higher on the stack than the one before, and within 64 MB of the stack pointer.
static void write_interrupted_frames(const ucontext_t *context)
{
    uintptr_t stack_pointer = (uintptr_t)context->uc_mcontext.gregs[REG_RSP];
    const uintptr_t *frame = (const uintptr_t *)context->uc_mcontext.gregs[REG_RBP];
    write_number((uintptr_t)context->uc_mcontext.gregs[REG_RIP]);
    for (frames = 1; frames < MAX_FRAMES; frames++) {
        uintptr_t address = (uintptr_t)frame;
        if (address < stack_pointer || address - stack_pointer > ((uintptr_t)64 << 20) || address % 8 != 0)
            return;
        if (frame[1] == 0)
            return;
        write_number(frame[1] - 1);
        if (frame[0] <= address)
            return;
        frame = (const uintptr_t *)frame[0];
    }
}
#endif

static void report_crash(int signal_number, siginfo_t *info, void *context)
{
    (void)info;
    (void)context;
    report_fd = open(report_path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (report_fd >= 0) {
        write_text("signal\n", 7);
        write_number((uintptr_t)signal_number);
        // The C library's abort has no unwind information, so the stack of a failed assertion
        // is the one kept when the assertion failed.
        if (failed_assertion) {
            write_text("assertion ", 10);
            write_field(failed_assertion);
            for (int i = 0; i < asserted_frames; i++)
                write_number(asserted_from[i]);
        } else {
#if defined(__x86_64__)
            write_interrupted_frames(context);
#else
            _Unwind_Backtrace(write_frame, NULL);
#endif
        }
        close(report_fd);
    }
    signal(signal_number, SIG_DFL);
    raise(signal_number);
}

// libobjc2 calls this when a throw finds no @catch, before anything unwinds,
// so the stack still holds the place that threw.
static void report_exception(NSException *exception)
{
    const char *name = [[exception name] UTF8String] ?: "";
    const char *reason = [[exception reason] UTF8String] ?: "";

    report_fd = open(report_path, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (report_fd >= 0) {
        write_text("exception\n", 10);
        write_field(name);
        write_field(reason);
        _Unwind_Backtrace(write_frame, NULL);
        close(report_fd);
    }
    fflush(stdout);
    fprintf(stderr, "Uncaught exception %s, reason: %s\n", name, reason);
    fflush(NULL);
    _exit(1);
}

// bin/build-program.sh links with --wrap=__assert_fail, so assert calls this first.
void __real___assert_fail(const char *assertion, const char *file, int line, const char *function);

void __wrap___assert_fail(const char *assertion, const char *file, int line, const char *function)
{
    if (report_path) {
        failed_assertion = assertion;
        _Unwind_Backtrace(keep_frame, NULL);
    }
    __real___assert_fail(assertion, file, line, function);
}

__attribute__((constructor)) static void start_crash_report(void)
{
    report_path = getenv("PROGRAM_CRASH_REPORT");
    if (!report_path)
        return;

    NSSetUncaughtExceptionHandler(report_exception);

    // A stack of its own lets the handler run when the program has run out of stack.
    stack_t stack = {.ss_sp = alternate_stack, .ss_size = sizeof alternate_stack};
    sigaltstack(&stack, NULL);

    struct sigaction action;
    memset(&action, 0, sizeof action);
    action.sa_sigaction = report_crash;
    action.sa_flags = SA_SIGINFO | SA_ONSTACK | SA_RESETHAND;
    sigemptyset(&action.sa_mask);
    for (size_t i = 0; i < sizeof crash_signals / sizeof crash_signals[0]; i++)
        sigaction(crash_signals[i], &action, NULL);
}
