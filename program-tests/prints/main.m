#import "Maze.h"
#include <string.h>
#include <unistd.h>

int main(void)
{
    @autoreleasepool {
        printf("one %d\n", 1);
        printf("two %s\n",
               "lines");
        puts("a\ttab");
        putchar('!');
        fprintf(stdout, "to stdout\n");
        fprintf(stderr, "to stderr\n");
        fputs("back\\slash\n", stdout);
        fwrite("written\n", 1, strlen("written\n"), stdout);
        move(); printf("after %s\n", [@"move" UTF8String]);
        if (write(1, "plain\n", 6) != 6)
            return 1;
    }
    return 0;
}
