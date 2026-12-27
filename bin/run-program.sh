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

cd "$1" || exit 1

exec ./program
