#!/usr/bin/env sh

# Synopsis:
# Compile the code that bin/build-program.sh links into every program to report crashes.
# The image's Dockerfile runs this once, when the image is built.

# Example:
# ./bin/prepare-structured-errors.sh

runner_dir=$(cd "$(dirname "$0")/.." && pwd)
. "${runner_dir}/bin/objc-flags.sh"

# shellcheck disable=SC2086
exec clang ${objc_flags} -Wall -g -O1 -c "${runner_dir}/program-support/crash_report.m" \
    -o "${runner_dir}/program-support/crash_report.o"
