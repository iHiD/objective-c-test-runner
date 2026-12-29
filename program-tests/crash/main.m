#import "Maze.h"

static void first(int *cells)
{
    cells[0] = 1;
}

static void count(int *cells)
{
    first(cells);
}

int main(void)
{
    @autoreleasepool {
        move();
        count(NULL);
    }
    return 0;
}
