#!/usr/bin/env sh

# Synopsis:
# Run a program built by bin/build-program.sh, once.

# Arguments:
# $1: path to the folder that holds the program

# Output:
# The program's own stdout, stderr and exit code.
# INTEROP_CALLS and INTEROP_REPLIES are passed through to the program.
# If an exception stops the program, or it crashes, the script also sends an error_raised event
# to the caller, then an error_frame_added event for each place in main.m that was running.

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
        printf '@launched\tprograms.stdout\tprograms.structured_errors'
        if [ -f "$1/program.features" ]; then
            while IFS= read -r feature; do printf '\t%s' "${feature}"; done < "$1/program.features"
        fi
        printf '\n'
    } >&9
fi

runner_dir=$(cd "$(dirname "$0")/.." && pwd)

cd "$1" || exit 1

crash_report=$(mktemp)
trap 'rm "${crash_report}"; exit 143' TERM

PROGRAM_CRASH_REPORT="${crash_report}" ./program
exit_code=$?

if [ -s "${crash_report}" ]; then
    python3 "${runner_dir}/bin/program_errors.py" crash . "${crash_report}"
fi
rm "${crash_report}"
exit "${exit_code}"
