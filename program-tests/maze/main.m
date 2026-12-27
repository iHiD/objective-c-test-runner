#import "Maze.h"

int main(void)
{
    @autoreleasepool {
        printf("Starting\n");
        move();
        if (canMove()) {
            turnLeft();
        }
        move();
        printf("Finished\n");
    }
    return 0;
}
