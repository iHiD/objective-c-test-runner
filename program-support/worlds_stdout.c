// Linked into every program that bin/build-program.sh builds, with worlds_stdout.h.
// Each print to stdout is sent to the caller as @stdout_written, with its line and its text,
// on the pipe that carries the program's calls. Each event is written straight away,
// and the interop library flushes each call, so the caller reads prints and calls in the order they happened.
// Prints to other streams, and every print when there is no pipe, go where they always went.

#define _POSIX_C_SOURCE 200809L

#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int calls = -2;

static int pipe_for(FILE *stream)
{
   if (stream != stdout)
      return -1;
   if (calls == -2) {
      const char *path = getenv("INTEROP_CALLS");
      calls = path ? open(path, O_WRONLY | O_CLOEXEC) : -1;
   }
   return calls;
}

static void write_all(int fd, const char *data, size_t length)
{
   while (length > 0) {
      ssize_t written = write(fd, data, length);
      if (written < 0 && errno == EINTR)
         continue;
      if (written <= 0)
         return;
      data += written;
      length -= (size_t)written;
   }
}

static void send(int fd, int line, const char *text, size_t length)
{
   char start[48];
   size_t size = (size_t)snprintf(start, sizeof start, "@stdout_written\t%d\t", line);
   // Each character becomes at most two, and the event ends with a new line.
   char *event = malloc(size + 2 * length + 1);
   if (!event)
      return;
   memcpy(event, start, size);
   for (size_t i = 0; i < length; i++) {
      char c = text[i];
      switch (c) {
      case '\t': event[size++] = '\\'; event[size++] = 't'; break;
      case '\n': event[size++] = '\\'; event[size++] = 'n'; break;
      case '\r': event[size++] = '\\'; event[size++] = 'r'; break;
      case '\\': event[size++] = '\\'; event[size++] = '\\'; break;
      default: event[size++] = c;
      }
   }
   event[size++] = '\n';
   write_all(fd, event, size);
   free(event);
}

int __worlds_vfprintf(int line, FILE *stream, const char *format, va_list args)
{
   int fd = pipe_for(stream);
   if (fd < 0)
      return vfprintf(stream, format, args);

   char small[1024];
   va_list copy;
   va_copy(copy, args);
   int length = vsnprintf(small, sizeof small, format, copy);
   va_end(copy);
   if (length < 0)
      return length;
   if ((size_t)length < sizeof small) {
      send(fd, line, small, (size_t)length);
      return length;
   }
   char *large = malloc((size_t)length + 1);
   if (!large)
      return -1;
   vsnprintf(large, (size_t)length + 1, format, args);
   send(fd, line, large, (size_t)length);
   free(large);
   return length;
}

int __worlds_vprintf(int line, const char *format, va_list args)
{
   return __worlds_vfprintf(line, stdout, format, args);
}

int __worlds_fprintf(int line, FILE *stream, const char *format, ...)
{
   va_list args;
   va_start(args, format);
   int length = __worlds_vfprintf(line, stream, format, args);
   va_end(args);
   return length;
}

int __worlds_printf(int line, const char *format, ...)
{
   va_list args;
   va_start(args, format);
   int length = __worlds_vfprintf(line, stdout, format, args);
   va_end(args);
   return length;
}

int __worlds_fputs(int line, const char *text, FILE *stream)
{
   int fd = pipe_for(stream);
   if (fd < 0)
      return fputs(text, stream);
   send(fd, line, text, strlen(text));
   return 1;
}

int __worlds_puts(int line, const char *text)
{
   int fd = pipe_for(stdout);
   if (fd < 0)
      return puts(text);
   size_t length = strlen(text);
   char *with_new_line = malloc(length + 1);
   if (!with_new_line)
      return EOF;
   memcpy(with_new_line, text, length);
   with_new_line[length] = '\n';
   send(fd, line, with_new_line, length + 1);
   free(with_new_line);
   return 1;
}

int __worlds_fputc(int line, int c, FILE *stream)
{
   int fd = pipe_for(stream);
   if (fd < 0)
      return fputc(c, stream);
   char text = (char)c;
   send(fd, line, &text, 1);
   return (unsigned char)c;
}

int __worlds_putchar(int line, int c)
{
   return __worlds_fputc(line, c, stdout);
}

size_t __worlds_fwrite(int line, const void *data, size_t size, size_t count, FILE *stream)
{
   int fd = pipe_for(stream);
   if (fd < 0)
      return fwrite(data, size, count, stream);
   if (size > 0 && count > 0)
      send(fd, line, data, size * count);
   return count;
}
