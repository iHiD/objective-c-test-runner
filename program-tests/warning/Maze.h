#import <Foundation/Foundation.h>

#import "Interop.h"

// Each function is a macro, so that __LINE__ is the line of the code that calls it.

// Moves the character one cell forward.
// void move(void)
#define move() ((void)[Interop exec:@"move" line:__LINE__ arguments:@[]])

// Turns the character 90 degrees to its left.
// void turnLeft(void)
#define turnLeft() ((void)[Interop exec:@"turn_left" line:__LINE__ arguments:@[]])

// Turns the character 90 degrees to its right.
// void turnRight(void)
#define turnRight() ((void)[Interop exec:@"turn_right" line:__LINE__ arguments:@[]])

// Says whether the cell ahead of the character is free.
// BOOL canMove(void)
#define canMove() [[Interop exec:@"can_move" line:__LINE__ arguments:@[]] isEqualToString:@"true"]

// Says whether the cell to the character's left is free.
// BOOL canTurnLeft(void)
#define canTurnLeft() [[Interop exec:@"can_turn_left" line:__LINE__ arguments:@[]] isEqualToString:@"true"]

// Says whether the cell to the character's right is free.
// BOOL canTurnRight(void)
#define canTurnRight() [[Interop exec:@"can_turn_right" line:__LINE__ arguments:@[]] isEqualToString:@"true"]
