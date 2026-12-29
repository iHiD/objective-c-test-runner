#!/usr/bin/env sh

# Synopsis:
# Build a program, once, before it is run.

# Arguments:
# $1: path to the folder that holds the program

# Output:
# Writes the program to the folder as "program", for bin/run-program.sh to run,
# and lists the features it adds to the runner's in "program.features".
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
support_dir="${runner_dir}/program-support"
. "${runner_dir}/bin/objc-flags.sh"

cd "$1" || exit 1

: > program.features

# The program is built from a copy of main.m that sends each line as it starts,
# the variables each line set, and each print with its line.
# Every line stays where it was, so __LINE__ is the line in the student's main.m.
# clang's syntax tree of main.m gives each statement's place and each variable's type,
# and the compiler's warnings about the student's code.
# Foundation's headers are precompiled, so the tree holds only the program's own declarations.
mkdir -p .worlds

# Writes the copy, with lines traced when $1 is "lines", and builds it.
# $2 lists the lines whose variables are left out.
build_copy() {
    other_files=$(ls ./*.m | grep -vx './main.m')
    {
        if [ "$1" = lines ]; then printf '#import "%s/worlds_trace.h"\n' "${support_dir}"; fi
        printf '#import "%s/worlds_stdout.h"\n' "${support_dir}"
        printf '#line 1 "main.m"\n'
        if [ "$1" = lines ]; then
            python3 "${runner_dir}/bin/trace_lines.py" ./main.m .worlds/main.json "$2" || return
        else
            cat main.m
        fi
    } > .worlds/main.m || return
    # shellcheck disable=SC2086
    clang ${objc_flags} -w -g -no-pie -iquote . -o .worlds/program .worlds/main.m ${other_files} \
        "${support_dir}/worlds_trace.o" "${support_dir}/worlds_stdout.o" "${support_dir}/crash_report.o" \
        ${objc_libraries} -Wl,--wrap=__assert_fail 2> .worlds/errors
}

# If the traced copy doesn't compile, it is written again without the variables on the lines clang names,
# because a value of a type the rewriter misread is the likeliest cause. If it still doesn't compile,
# the copy is built with prints alone. Writes the features of the copy that was built to .worlds/features.
build_traced() {
    # shellcheck disable=SC2086
    clang ${objc_flags} -Wall -include-pch "${support_dir}/prefix.pch" -fsyntax-only -Xclang -ast-dump=json ./main.m \
        > .worlds/main.json 2> .worlds/warnings || return
    tree=true
    skipped=""
    for attempt in 1 2; do
        if build_copy lines "${skipped}"; then
            printf 'programs.executed_lines\nprograms.stdout_per_line\n' > .worlds/features
            return 0
        fi
        skipped=$(sed -n 's/^main\.m:\([0-9]*\):.*error:.*/\1/p' .worlds/errors | sort -un | paste -sd, -)
        [ -n "${skipped}" ] || break
    done
    build_copy prints || return
    printf 'programs.stdout_per_line\n' > .worlds/features
}

use_traced() {
    mv .worlds/program program
    cat .worlds/features >> program.features
}

# The copy starts with Foundation's headers. If main.m imports Foundation itself, the copy compiles
# only when the student's code does, and the warnings clang gave while making the syntax tree are
# the ones the student's code gives, so the program is built once.
# While the copy is built, clang lists the headers main.m imports.
tree=false
traced=false
if [ -f main.m ]; then
    # shellcheck disable=SC2086
    clang ${objc_flags} -M ./main.m > .worlds/headers 2> /dev/null &
    headers=$!
    if build_traced; then traced=true; fi
    if wait "${headers}" && "${traced}" && grep -q '/Foundation/Foundation\.h' .worlds/headers; then
        cat .worlds/warnings >&2
        use_traced
        exit 0
    fi
fi

# Otherwise the student's own code is built, so the compiler's errors and warnings describe it.
# The program is built with debug information and without PIE, so bin/run-program.sh can look up
# the addresses in a crash report, and with assert's failure going through program-support/crash_report.m,
# which keeps the stack.
compiler_output=$(mktemp)
# shellcheck disable=SC2086
clang ${objc_flags} -Wall -g -no-pie -o program ./*.m "${support_dir}/crash_report.o" \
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
if [ "${exit_code}" -ne 0 ] || [ ! -f main.m ]; then
    exit "${exit_code}"
fi

# The student's code compiles, so a copy built above can be used.
# If clang couldn't make the syntax tree, the copy is built with prints alone.
if ! "${traced}" && ! "${tree}" && build_copy prints; then
    printf 'programs.stdout_per_line\n' > .worlds/features
    traced=true
fi
if "${traced}"; then use_traced; fi
exit 0
