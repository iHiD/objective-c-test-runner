#!/usr/bin/env sh

# Synopsis:
# Build a program, once, before it is run.

# Arguments:
# $1: path to the folder that holds the program

# Output:
# Writes the program to the folder as "program", for bin/run-program.sh to run.
# The exit code is the compiler's.
# If the program doesn't compile, the script also sends an error_raised event to the caller for each error.

# Example:
# ./bin/build-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/build-program.sh path/to/program/folder/"
    exit 1
fi

if [ -n "${INTEROP_CALLS:-}" ]; then
    printf '@launched\tprograms.stdout\tprograms.structured_errors\n' > "${INTEROP_CALLS}"
fi

runner_dir=$(cd "$(dirname "$0")/.." && pwd)
. "${runner_dir}/bin/objc-flags.sh"

cd "$1" || exit 1

# The program is built with debug information and without PIE, so bin/run-program.sh can look up
# the addresses in a crash report, and with assert's failure going through program-support/crash_report.m,
# which keeps the stack.
compiler_output=$(mktemp)
# shellcheck disable=SC2086
clang ${objc_flags} -Wall -g -no-pie -o program ./*.m "${runner_dir}/program-support/crash_report.o" \
    ${objc_libraries} -Wl,--wrap=__assert_fail 2> "${compiler_output}"
exit_code=$?
cat "${compiler_output}" >&2

# clang is run again to find the errors, with each one's category and source ranges,
# so the text the student sees stays as clang usually writes it.
if [ "${exit_code}" -ne 0 ]; then
    diagnostics=$(mktemp)
    # shellcheck disable=SC2086
    clang ${objc_flags} -fsyntax-only -fno-color-diagnostics -fno-caret-diagnostics \
        -fdiagnostics-show-category=name -fdiagnostics-print-source-range-info ./*.m 2> "${diagnostics}"
    python3 "${runner_dir}/bin/program_errors.py" compile . "${compiler_output}" "${diagnostics}"
    rm "${diagnostics}"
fi
rm "${compiler_output}"
exit "${exit_code}"
