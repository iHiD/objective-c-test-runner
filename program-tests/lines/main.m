#import "Maze.h"

#define STEPS 3

@interface Robot : NSObject
@property NSInteger moves;
- (void)step;
- (NSInteger)stepsAfter:(NSInteger)extra;
@end

@implementation Robot
- (void)step
{
    self.moves += 1;
}

- (NSInteger)stepsAfter:(NSInteger)extra
{
    return self.moves + extra;
}
@end

static NSInteger total;

static void bump(NSInteger *value) { *value += 1; }

static NSInteger walk(NSInteger steps)
{
    NSInteger done = 0;
    for (NSInteger i = 0; i < steps; i++)
        done++;
    return done;
}

int main(void)
{
    @autoreleasepool {
        NSInteger x = walk(2);
        double half = x / 2.0;
        if (x > 1) x = 0; else
            x = 5;
        NSString *name = @"Robot";
        const char *word = "bob";
        char letter = 'q';
        BOOL ok = YES;
        int numbers[3] = {1, 2, 3};
        numbers[1] = 20;
        NSMutableArray *path = [NSMutableArray array];
        [path addObject:@(x)];
        NSDictionary *places = @{@"home": @1};
        Robot *robot = [Robot new];
        [robot step];
        NSInteger later = [robot stepsAfter:STEPS];
        bump(&x);
        total += STEPS;
        while (canMove() && total < 5)
            total++;
        int n = 0;
        do {
            n++;
        } while (n < 2);
        switch (n) {
        case 2:
            x = 7;
            break;
        default:
            x = 8;
        }
        for (NSNumber *step in path) {
            name = [name stringByAppendingFormat:@"%@", step];
        }
        void (^turn)(void) = ^{
            turnLeft();
        };
        turn();
        printf("%s %g %ld %c %d %s %ld %lu\n", [name UTF8String], half, (long)x, letter, ok, word, (long)later,
               (unsigned long)[places count]);
    }
    return 0;
}
