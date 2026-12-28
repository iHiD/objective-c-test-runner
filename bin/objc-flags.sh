# shellcheck shell=sh
# Sourced by the scripts that compile Objective-C, so every part of a program is built the same way.

# These are the flags for clang with the GNUstep 2.2 runtime (libobjc2) and GNUstep's Foundation.
objc_flags="-fobjc-runtime=gnustep-2.2 -fobjc-arc -fblocks -fexceptions -fobjc-exceptions \
-D_NATIVE_OBJC_EXCEPTIONS -DGNUSTEP -DGNUSTEP_BASE_LIBRARY=1 -DGNUSTEP_RUNTIME=1 -D_NONFRAGILE_ABI=1 \
-fconstant-string-class=NSConstantString -pthread -I/usr/local/include"
objc_libraries="-fuse-ld=lld -L/usr/local/lib -lgnustep-base -lobjc -lm"
