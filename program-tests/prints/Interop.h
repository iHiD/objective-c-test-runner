#import <Foundation/Foundation.h>

@interface Interop : NSObject

// Sends a call and returns the reply's value.
// Each argument is an NSString or an NSNumber.
+ (NSString *)exec:(NSString *)name line:(int)line arguments:(NSArray *)arguments;

@end
