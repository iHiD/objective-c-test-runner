#!/usr/bin/env sh

# Synopsis:
# Build what bin/build-program.sh needs to trace a program's lines.
# The image's Dockerfile runs this once, when the image is built.

# Output:
# program-support/prefix.pch, Foundation's headers precompiled with the flags every program is built with,
# and program-support/worlds_trace.o, the code that sends the lines and variables.

# Example:
# ./bin/prepare-executed-lines.sh

runner_dir=$(cd "$(dirname "$0")/.." && pwd)
. "${runner_dir}/bin/objc-flags.sh"
support_dir="${runner_dir}/program-support"

# shellcheck disable=SC2086
clang ${objc_flags} -x objective-c-header "${support_dir}/prefix.h" -o "${support_dir}/prefix.pch" || exit
# shellcheck disable=SC2086
exec clang ${objc_flags} -Wall -O1 -c "${support_dir}/worlds_trace.m" -o "${support_dir}/worlds_trace.o"
