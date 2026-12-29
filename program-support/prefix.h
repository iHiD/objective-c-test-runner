// bin/prepare-executed-lines.sh precompiles this header, so clang's syntax tree of main.m
// leaves out Foundation's own declarations, and bin/build-program.sh reads it quickly.
#import <Foundation/Foundation.h>
