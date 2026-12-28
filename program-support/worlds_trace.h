// bin/build-program.sh puts this header at the top of a copy of main.m,
// and bin/trace_lines.py inserts the calls below into the copy without moving any line.
// For example, line 13's `NSInteger x = walk(2);` becomes
// `__worlds_line(__worlds_frame, 13); NSInteger x = walk(2); __worlds_signed(__worlds_frame, 13, "x", x);`.
// The rewriter reads each variable's type from clang's syntax tree, and picks the call that shows it.

#import <Foundation/Foundation.h>

// Each call of one of the student's functions, methods or blocks gets its own number,
// so a line that runs again in another call is announced again.
int __worlds_enter(void);
void __worlds_line(int frame, int line);

void __worlds_bool(int frame, int line, const char *name, int value);
void __worlds_objc_bool(int frame, int line, const char *name, int value);
void __worlds_char(int frame, int line, const char *name, int value);
void __worlds_signed(int frame, int line, const char *name, long long value);
void __worlds_unsigned(int frame, int line, const char *name, unsigned long long value);
void __worlds_float(int frame, int line, const char *name, float value);
void __worlds_double(int frame, int line, const char *name, double value);
// The size is an array's size, or 0 for a pointer, which is read until the string ends.
void __worlds_string(int frame, int line, const char *name, const char *value, unsigned long size);
void __worlds_ints(int frame, int line, const char *name, const int *value, unsigned long count);
void __worlds_longs(int frame, int line, const char *name, const long *value, unsigned long count);
void __worlds_doubles(int frame, int line, const char *name, const double *value, unsigned long count);
void __worlds_object(int frame, int line, const char *name, id value);
