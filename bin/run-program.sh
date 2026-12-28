#!/usr/bin/env sh

# Synopsis:
# Run a program built by bin/build-program.sh, once.

# Arguments:
# $1: path to the folder that holds the program

# Output:
# The program's own stdout, stderr and exit code.
# INTEROP_CALLS and INTEROP_REPLIES are passed through to the program.

# Example:
# ./bin/run-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/run-program.sh path/to/program/folder/"
    exit 1
fi

# The program inherits this open end of the calls pipe, so a caller that reads
# the pipe until it closes also reads the program's calls.
# The build lists the features it added, one on each line, in program.features.
if [ -n "${INTEROP_CALLS:-}" ]; then
    exec 9> "${INTEROP_CALLS}"
    {
        printf '@launched\tprograms.stdout'
        if [ -f "$1/program.features" ]; then
            while IFS= read -r feature; do printf '\t%s' "${feature}"; done < "$1/program.features"
        fi
        printf '\n'
    } >&9
fi

cd "$1" || exit 1

exec ./program
