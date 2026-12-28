#import "Maze.h"

static NSNumber *third(NSArray *steps)
{
    return [steps objectAtIndex:2];
}

int main(void)
{
    @autoreleasepool {
        move();
        NSArray *steps = @[@1];
        printf("%s\n", [[third(steps) description] UTF8String]);
    }
    return 0;
}
