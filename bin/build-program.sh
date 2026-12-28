#!/usr/bin/env sh

# Synopsis:
# Build a program, once, before it is run.

# Arguments:
# $1: path to the folder that holds the program

# Output:
# Writes the program to the folder as "program", for bin/run-program.sh to run,
# and lists the features it adds to the runner's in "program.features".
# The exit code is the compiler's.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/"
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\tprograms.stdout\n' > "${INTEROP_CALLS}"
fi

runner_dir=$(cd "$(dirname "$0")/.." && pwd)
support_dir="${runner_dir}/program-support"
. "${runner_dir}/bin/objc-flags.sh"

cd "$1" || exit 1

: > program.features

# The student's own code is built first, so the compiler's errors and warnings describe it.
# shellcheck disable=SC2086
clang ${objc_flags} -Wall -o program ./*.m ${objc_libraries} || exit

if [ ! -f main.m ]; then
    exit 0
fi

# Then the program is built again from a copy of main.m that sends each print with its line.
# Every line stays where it was, so __LINE__ is the line in the student's main.m.
mkdir -p .worlds
{
    printf '#import "%s/worlds_stdout.h"\n' "${support_dir}"
    printf '#line 1 "main.m"\n'
    cat main.m
} > .worlds/main.m
other_files=$(ls ./*.m | grep -vx './main.m')

# If the copy doesn't build, the program built from the student's code is kept, and prints go to stdout.
# shellcheck disable=SC2086
if clang ${objc_flags} -w -iquote . -o .worlds/program .worlds/main.m ${other_files} \
    "${support_dir}/worlds_stdout.o" ${objc_libraries} > /dev/null 2>&1; then
    mv .worlds/program program
    printf 'programs.stdout_per_line\n' >> program.features
fi
exit 0
