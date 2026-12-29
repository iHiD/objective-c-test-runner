// bin/build-program.sh puts this header at the top of a copy of main.m.
// Each print to stdout becomes a call that knows the line it was made on,
// so the caller can show the text against that line.
// clang gives __LINE__ the line where the call ends, when a call spans several lines.
// Foundation is imported first, so its own declarations of these functions come before the macros.
// NSLog writes to stderr, and is left as it is.

#import <Foundation/Foundation.h>

#include <stdarg.h>
#include <stdio.h>

int __worlds_printf(int line, const char *format, ...) __attribute__((format(printf, 2, 3)));
int __worlds_vprintf(int line, const char *format, va_list args);
int __worlds_fprintf(int line, FILE *stream, const char *format, ...) __attribute__((format(printf, 3, 4)));
int __worlds_vfprintf(int line, FILE *stream, const char *format, va_list args);
int __worlds_puts(int line, const char *text);
int __worlds_fputs(int line, const char *text, FILE *stream);
int __worlds_putchar(int line, int c);
int __worlds_fputc(int line, int c, FILE *stream);
size_t __worlds_fwrite(int line, const void *data, size_t size, size_t count, FILE *stream);

#undef printf
#undef vprintf
#undef fprintf
#undef vfprintf
#undef puts
#undef fputs
#undef putchar
#undef fputc
#undef putc
#undef fwrite

#define printf(...) __worlds_printf(__LINE__, __VA_ARGS__)
#define vprintf(format, args) __worlds_vprintf(__LINE__, format, args)
#define fprintf(stream, ...) __worlds_fprintf(__LINE__, stream, __VA_ARGS__)
#define vfprintf(stream, format, args) __worlds_vfprintf(__LINE__, stream, format, args)
#define puts(text) __worlds_puts(__LINE__, text)
#define fputs(text, stream) __worlds_fputs(__LINE__, text, stream)
#define putchar(c) __worlds_putchar(__LINE__, c)
#define fputc(c, stream) __worlds_fputc(__LINE__, c, stream)
#define putc(c, stream) __worlds_fputc(__LINE__, c, stream)
#define fwrite(data, size, count, stream) __worlds_fwrite(__LINE__, data, size, count, stream)
