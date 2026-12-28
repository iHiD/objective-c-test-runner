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

# Then the program is built again from a copy of main.m that sends each line as it starts,
# and the variables each line set. Every line stays where it was, so __LINE__ is the line in the student's main.m.
# clang's syntax tree of main.m gives each statement's place and each variable's type.
# Foundation's headers are precompiled, so the tree holds only the program's own declarations.
mkdir -p .worlds
# shellcheck disable=SC2086
clang ${objc_flags} -w -include-pch "${support_dir}/prefix.pch" -fsyntax-only -Xclang -ast-dump=json main.m \
    > .worlds/main.json 2> /dev/null || exit 0
other_files=$(ls ./*.m | grep -vx './main.m')

# If the copy doesn't compile, it is written again without the variables on the lines clang names,
# because a value of a type the rewriter misread is the likeliest cause. If it still doesn't compile,
# the program built from the student's code is kept, and no lines are sent.
skipped=""
for attempt in 1 2; do
    {
        printf '#import "%s/worlds_trace.h"\n' "${support_dir}"
        printf '#line 1 "main.m"\n'
        python3 "${runner_dir}/bin/trace_lines.py" main.m .worlds/main.json "${skipped}"
    } > .worlds/main.m || exit 0
    # shellcheck disable=SC2086
    if clang ${objc_flags} -w -iquote . -o .worlds/program .worlds/main.m ${other_files} \
        "${support_dir}/worlds_trace.o" ${objc_libraries} 2> .worlds/errors; then
        mv .worlds/program program
        printf 'programs.executed_lines\n' >> program.features
        exit 0
    fi
    skipped=$(sed -n 's/^main\.m:\([0-9]*\):.*error:.*/\1/p' .worlds/errors | sort -un | paste -sd, -)
    [ -n "${skipped}" ] || exit 0
done
exit 0
