// Linked into every program that bin/build-program.sh builds with line tracing.
// It receives the calls that bin/trace_lines.py inserts into a copy of main.m.
// Each line is sent to the caller as @line_started when it starts, and each variable
// a line set as @variable_changed after it, on the pipe that carries the program's calls.
// Each event is written straight away, and the interop library flushes each call, so the caller
// reads lines, changes and calls in the order they happened, even if the program crashes.

#import "worlds_trace.h"

#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define LINE_LIMIT 10000
#define VALUE_LIMIT 200
#define ITEM_LIMIT 20
#define DEPTH_LIMIT 3
#define SEEN_SLOTS 4096

static int calls = -2;
static int stopped;
static int lines;
static int frames;
static int last_frame = -1;
static int last_line = -1;
// While a value is shown, its description method may run the student's own traced code.
// Those lines belong to the tracer's work, so they aren't sent.
static int showing;

// The last value sent for each variable of each call, so a value that hasn't changed isn't sent again.
// Two variables that share a slot each push the other out, which only means a value is sent again.
static struct {
    uint64_t variable;
    uint64_t value;
} seen[SEEN_SLOTS];

static uint64_t hash(uint64_t start, const char *data, size_t length)
{
    uint64_t h = start ^ 14695981039346656037ULL;
    for (size_t i = 0; i < length; i++) {
        h ^= (unsigned char)data[i];
        h *= 1099511628211ULL;
    }
    return h | 1;
}

static int open_calls(void)
{
    if (calls == -2) {
        const char *path = getenv("INTEROP_CALLS");
        calls = path ? open(path, O_WRONLY | O_CLOEXEC) : -1;
    }
    return calls;
}

static void write_all(const char *data, size_t length)
{
    while (length > 0) {
        ssize_t written = write(calls, data, length);
        if (written < 0 && errno == EINTR)
            continue;
        if (written <= 0)
            return;
        data += written;
        length -= (size_t)written;
    }
}

static int quiet(void)
{
    return stopped || showing || open_calls() < 0;
}

int __worlds_enter(void)
{
    return frames++;
}

void __worlds_line(int frame, int line)
{
    if (quiet())
        return;
    // Several statements on one line, such as a one-line if, are one run of that line.
    if (frame == last_frame && line == last_line)
        return;
    last_frame = frame;
    last_line = line;

    char event[48];
    int length;
    if (++lines > LINE_LIMIT) {
        stopped = 1;
        length = snprintf(event, sizeof event, "@lines_stopped\t%d\n", line);
    } else {
        length = snprintf(event, sizeof event, "@line_started\t%d\n", line);
    }
    write_all(event, (size_t)length);
}

// A growing piece of text for one value, which stops growing once it is too long to be useful.
struct text {
    char data[VALUE_LIMIT + 4];
    size_t length;
    int full;
};

static void add(struct text *text, const char *data, size_t length)
{
    if (text->full)
        return;
    if (text->length + length > VALUE_LIMIT) {
        length = VALUE_LIMIT - text->length;
        text->full = 1;
    }
    memcpy(text->data + text->length, data, length);
    text->length += length;
    if (text->full) {
        memcpy(text->data + text->length, "...", 3);
        text->length += 3;
    }
}

static void add_format(struct text *text, const char *format, ...) __attribute__((format(printf, 2, 3)));

static void add_format(struct text *text, const char *format, ...)
{
    char part[64];
    va_list args;
    va_start(args, format);
    int length = vsnprintf(part, sizeof part, format, args);
    va_end(args);
    if (length > 0)
        add(text, part, (size_t)length < sizeof part ? (size_t)length : sizeof part - 1);
}

// Adds a character as Objective-C writes it in a string or a character literal.
static void add_escaped(struct text *text, char c, char quote)
{
    switch (c) {
    case '\n': add(text, "\\n", 2); break;
    case '\t': add(text, "\\t", 2); break;
    case '\r': add(text, "\\r", 2); break;
    case '\0': add(text, "\\0", 2); break;
    case '\\': add(text, "\\\\", 2); break;
    default:
        if (c == quote)
            add(text, "\\", 1);
        add(text, &c, 1);
    }
}

static void add_quoted(struct text *text, const char *value, size_t length)
{
    add(text, "\"", 1);
    for (size_t i = 0; i < length && !text->full; i++)
        add_escaped(text, value[i], '"');
    add(text, "\"", 1);
}

static void add_double(struct text *text, double value)
{
    // The shortest form that reads back as the same number, so 0.1 shows as 0.1.
    char part[40];
    for (int digits = 1; digits <= 17; digits++) {
        snprintf(part, sizeof part, "%.*g", digits, value);
        if (strtod(part, NULL) == value)
            break;
    }
    add(text, part, strlen(part));
}

// Sends the change, unless this variable already had this value in this call.
static void send_change(int frame, int line, const char *name, struct text *value)
{
    if (quiet())
        return;
    size_t name_length = strlen(name);
    uint64_t variable = hash((uint64_t)frame, name, name_length);
    uint64_t value_hash = hash(0, value->data, value->length);
    size_t slot = (size_t)(variable % SEEN_SLOTS);
    if (seen[slot].variable == variable && seen[slot].value == value_hash)
        return;
    seen[slot].variable = variable;
    seen[slot].value = value_hash;

    // The fields are escaped for the pipe, as the caller expects.
    char event[64 + 2 * (VALUE_LIMIT + 4) + 256];
    size_t length = (size_t)snprintf(event, 64, "@variable_changed\t%d\t", line);
    for (size_t i = 0; i < name_length && i < 255; i++)
        event[length++] = name[i];
    event[length++] = '\t';
    for (size_t i = 0; i < value->length; i++) {
        char c = value->data[i];
        switch (c) {
        case '\t': event[length++] = '\\'; event[length++] = 't'; break;
        case '\n': event[length++] = '\\'; event[length++] = 'n'; break;
        case '\r': event[length++] = '\\'; event[length++] = 'r'; break;
        case '\\': event[length++] = '\\'; event[length++] = '\\'; break;
        default: event[length++] = c;
        }
    }
    event[length++] = '\n';
    write_all(event, length);
}

void __worlds_bool(int frame, int line, const char *name, int value)
{
    if (quiet())
        return;
    struct text text = {.length = 0};
    add_format(&text, "%s", value ? "true" : "false");
    send_change(frame, line, name, &text);
}

void __worlds_objc_bool(int frame, int line, const char *name, int value)
{
    if (quiet())
        return;
    struct text text = {.length = 0};
    if (value == 0 || value == 1)
        add_format(&text, "%s", value ? "YES" : "NO");
    else
        add_format(&text, "%d", value);
    send_change(frame, line, name, &text);
}

void __worlds_char(int frame, int line, const char *name, int value)
{
    if (quiet())
        return;
    struct text text = {.length = 0};
    add(&text, "'", 1);
    add_escaped(&text, (char)value, '\'');
    add(&text, "'", 1);
    send_change(frame, line, name, &text);
}

void __worlds_signed(int frame, int line, const char *name, long long value)
{
    if (quiet())
        return;
    struct text text = {.length = 0};
    add_format(&text, "%lld", value);
    send_change(frame, line, name, &text);
}

void __worlds_unsigned(int frame, int line, const char *name, unsigned long long value)
{
    if (quiet())
        return;
    struct text text = {.length = 0};
    add_format(&text, "%llu", value);
    send_change(frame, line, name, &text);
}

void __worlds_double(int frame, int line, const char *name, double value)
{
    if (quiet())
        return;
    struct text text = {.length = 0};
    add_double(&text, value);
    send_change(frame, line, name, &text);
}

void __worlds_float(int frame, int line, const char *name, float value)
{
    if (quiet())
        return;
    // The shortest form that reads back as the same float, so 0.1f shows as 0.1.
    char part[40];
    for (int digits = 1; digits <= 9; digits++) {
        snprintf(part, sizeof part, "%.*g", digits, (double)value);
        if (strtof(part, NULL) == value)
            break;
    }
    struct text text = {.length = 0};
    add(&text, part, strlen(part));
    send_change(frame, line, name, &text);
}

void __worlds_string(int frame, int line, const char *name, const char *value, unsigned long size)
{
    if (quiet())
        return;
    struct text text = {.length = 0};
    if (!value) {
        add(&text, "NULL", 4);
    } else {
        // An array is read no further than its end. A pointer is read until the string ends or is too long to show.
        add_quoted(&text, value, strnlen(value, size ? size : VALUE_LIMIT + 1));
    }
    send_change(frame, line, name, &text);
}

void __worlds_ints(int frame, int line, const char *name, const int *value, unsigned long count)
{
    if (quiet())
        return;
    struct text text = {.length = 0};
    add(&text, "{", 1);
    for (unsigned long i = 0; i < count && i < ITEM_LIMIT; i++)
        add_format(&text, i ? ", %d" : "%d", value[i]);
    add(&text, count > ITEM_LIMIT ? ", ...}" : "}", count > ITEM_LIMIT ? 6 : 1);
    send_change(frame, line, name, &text);
}

void __worlds_longs(int frame, int line, const char *name, const long *value, unsigned long count)
{
    if (quiet())
        return;
    struct text text = {.length = 0};
    add(&text, "{", 1);
    for (unsigned long i = 0; i < count && i < ITEM_LIMIT; i++)
        add_format(&text, i ? ", %ld" : "%ld", value[i]);
    add(&text, count > ITEM_LIMIT ? ", ...}" : "}", count > ITEM_LIMIT ? 6 : 1);
    send_change(frame, line, name, &text);
}

void __worlds_doubles(int frame, int line, const char *name, const double *value, unsigned long count)
{
    if (quiet())
        return;
    struct text text = {.length = 0};
    add(&text, "{", 1);
    for (unsigned long i = 0; i < count && i < ITEM_LIMIT; i++) {
        if (i)
            add(&text, ", ", 2);
        add_double(&text, value[i]);
    }
    add(&text, count > ITEM_LIMIT ? ", ...}" : "}", count > ITEM_LIMIT ? 6 : 1);
    send_change(frame, line, name, &text);
}

static void add_utf8(struct text *text, NSString *string)
{
    const char *utf8 = [string UTF8String];
    if (utf8)
        add(text, utf8, strlen(utf8));
}

// Shows an object as Objective-C would write it as a literal where it can,
// so a string shows as @"Robot", a number as @2 and an array as @[@1, @2].
static void add_object(struct text *text, id value, int depth)
{
    if (text->full)
        return;
    if (value == nil) {
        add(text, "nil", 3);
    } else if ([value isKindOfClass:[NSString class]]) {
        add(text, "@", 1);
        const char *utf8 = [value UTF8String];
        add_quoted(text, utf8, strlen(utf8));
    } else if ([value isKindOfClass:[NSNumber class]]) {
        if (value == (id)[NSNumber numberWithBool:YES])
            add(text, "@YES", 4);
        else if (value == (id)[NSNumber numberWithBool:NO])
            add(text, "@NO", 3);
        else {
            add(text, "@", 1);
            add_utf8(text, [value description]);
        }
    } else if ([value isKindOfClass:[NSException class]]) {
        // GNUstep's description of an exception has its address and its user info, and crashed a program later on.
        add(text, "<", 1);
        add_utf8(text, [value name]);
        add(text, ": ", 2);
        add_utf8(text, [value reason]);
        add(text, ">", 1);
    } else if ([value isKindOfClass:[NSNull class]]) {
        add(text, "[NSNull null]", 13);
    } else if ([value isKindOfClass:[NSArray class]] && depth < DEPTH_LIMIT) {
        NSArray *items = value;
        add(text, "@[", 2);
        for (NSUInteger i = 0; i < [items count] && i < ITEM_LIMIT && !text->full; i++) {
            if (i)
                add(text, ", ", 2);
            add_object(text, items[i], depth + 1);
        }
        add(text, [items count] > ITEM_LIMIT ? ", ...]" : "]", [items count] > ITEM_LIMIT ? 6 : 1);
    } else if ([value isKindOfClass:[NSDictionary class]] && depth < DEPTH_LIMIT) {
        NSDictionary *pairs = value;
        add(text, "@{", 2);
        NSUInteger i = 0;
        for (id key in pairs) {
            if (i >= ITEM_LIMIT || text->full)
                break;
            if (i++)
                add(text, ", ", 2);
            add_object(text, key, depth + 1);
            add(text, ": ", 2);
            add_object(text, pairs[key], depth + 1);
        }
        add(text, [pairs count] > ITEM_LIMIT ? ", ...}" : "}", [pairs count] > ITEM_LIMIT ? 6 : 1);
    } else if ([[value class] instanceMethodForSelector:@selector(description)] ==
                   [NSObject instanceMethodForSelector:@selector(description)]) {
        // NSObject's own description has the object's address, which changes from run to run.
        add(text, "<", 1);
        add_utf8(text, NSStringFromClass([value class]));
        add(text, ">", 1);
    } else {
        add_utf8(text, [value description]);
    }
}

void __worlds_object(int frame, int line, const char *name, id value)
{
    if (quiet())
        return;
    struct text text = {.length = 0};
    showing++;
    @try {
        add_object(&text, value, 0);
    } @catch (id exception) {
        text.length = 0;
        text.full = 0;
        add(&text, "<", 1);
        add_utf8(&text, NSStringFromClass([value class]));
        add(&text, ">", 1);
    }
    showing--;
    send_change(frame, line, name, &text);
}
