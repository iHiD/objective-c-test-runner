#!/usr/bin/env sh

# Synopsis:
# Test bin/build-program.sh and bin/run-program.sh by building the programs in
# program-tests/ and running them with a stand-in for the caller on the other
# end of the two named pipes.

# Output:
# Outputs what differs from the expected calls, output and exit codes.

# Example:
# ./bin/run-program-tests.sh

exit_code=0
work_dir=$(mktemp -d)

# Copies a program's folder to a place the build can write to, and builds it.
# Every event the build sends is recorded in build-events.
# $1: program folder
build_program() {
    if [ -d "${work_dir}/program" ]; then rm -r "${work_dir}/program"; fi
    cp -r "$1" "${work_dir}/program"
    if [ -p "${work_dir}/build-calls" ]; then rm "${work_dir}/build-calls"; fi
    mkfifo "${work_dir}/build-calls"
    cat "${work_dir}/build-calls" > "${work_dir}/build-events" &
    reader=$!
    # The build opens the pipe more than once, so this end stays open until it has finished, as the caller's does.
    exec 7> "${work_dir}/build-calls"
    INTEROP_CALLS="${work_dir}/build-calls" bin/build-program.sh "${work_dir}/program" > "${work_dir}/build-output" 2> "${work_dir}/build-errors"
    build_exit_code=$?
    exec 7>&-
    wait "${reader}"
}

# Runs the built program, records each line it sends, and answers each one with the given reply.
# $1: reply to each call
run_program() {
    if [ -e "${work_dir}/calls" ]; then rm "${work_dir}/calls" "${work_dir}/replies"; fi
    mkfifo "${work_dir}/calls" "${work_dir}/replies"
    : > "${work_dir}/received"

    INTEROP_CALLS="${work_dir}/calls" INTEROP_REPLIES="${work_dir}/replies" \
        bin/run-program.sh "${work_dir}/program" > "${work_dir}/output" 2>&1 &
    program=$!

    # A program that never opens the pipes would leave these opens waiting, so they run in the background.
    (
        exec 3< "${work_dir}/calls" 4> "${work_dir}/replies"
        while IFS= read -r call <&3; do
            echo "${call}" >> "${work_dir}/received"
            case "${call}" in @*) continue ;; esac
            case "${call}" in
                program_started*) printf 'ok\n' >&4 ;;
                can_*) printf 'ok\ttrue\n' >&4 ;;
                *) printf '%b\n' "$1" >&4 ;;
            esac
        done
    ) &
    caller=$!

    wait "${program}"
    program_exit_code=$?
    # The caller may still be reading what the program sent. Opening a pipe to read and write doesn't wait,
    # and lets the caller's own opens finish if the program never opened the pipes.
    # The caller then reads to the end of the calls, and is stopped if it takes too long.
    exec 5<> "${work_dir}/calls" 6<> "${work_dir}/replies"
    exec 5>&- 6>&-
    (sleep 10; kill "${caller}" 2> /dev/null) &
    timer=$!
    wait "${caller}" 2> /dev/null
    kill "${timer}" 2> /dev/null
}

check() {
    if [ "$2" != "$3" ]; then
        echo "$1: expected '$3', got '$2'"
        exit_code=1
    fi
}

echo "maze: building once"
build_program program-tests/maze
check "maze: build exit code" "${build_exit_code}" 0
check "maze: build output" "$(cat "${work_dir}/build-output")" ""
check "maze: build events" "$(cat "${work_dir}/build-events")" "$(printf '@launched\tprograms.stdout\tprograms.structured_errors')"

echo "maze: every call gets ok"
run_program 'ok'
check "maze: exit code" "${program_exit_code}" 0
check "maze: calls" "$(cat "${work_dir}/received")" "$(cat program-tests/maze/expected_calls.txt)"
check "maze: output" "$(cat "${work_dir}/output")" ""

echo "maze: a call gets an error"
run_program 'error\tYou walked into a wall.'
check "maze: exit code after an error" "${program_exit_code}" 1
check "maze: calls after an error" "$(tail -n 1 "${work_dir}/received")" "$(printf 'move\t7')"

echo "maze: a call gets done"
run_program 'done'
check "maze: exit code after done" "${program_exit_code}" 0
check "maze: calls after done" "$(tail -n 1 "${work_dir}/received")" "$(printf 'move\t7')"

echo "lines: each line is sent as it starts, then the variables it set"
build_program program-tests/lines
check "lines: build exit code" "${build_exit_code}" 0
run_program 'ok'
diff "${work_dir}/received" program-tests/lines/expected_calls.txt || exit_code=1
check "lines: exit code" "${program_exit_code}" 0
check "lines: output" "$(cat "${work_dir}/output")" ""

echo "long-loop: lines stop being sent after 10,000"
build_program program-tests/long-loop
check "long-loop: build exit code" "${build_exit_code}" 0
run_program 'ok'
check "long-loop: line events" "$(grep -c '^@line_started' "${work_dir}/received")" 10000
check "long-loop: stop event" "$(grep '^@lines_stopped' "${work_dir}/received" | tr '\t' ' ')" "@lines_stopped 8"
check "long-loop: output" "$(grep '^@stdout_written' "${work_dir}/received" | cut -f 3)" "499999500000\\n"

echo "prints: each print to stdout is sent with its line, and other output is left alone"
build_program program-tests/prints
check "prints: build exit code" "${build_exit_code}" 0
run_program 'ok'
diff "${work_dir}/received" program-tests/prints/expected_calls.txt || exit_code=1
check "prints: exit code" "${program_exit_code}" 0
check "prints: output" "$(cat "${work_dir}/output")" "$(printf 'to stderr\nplain')"

echo "warning: the program is built once, traced, and the warning names its line"
build_program program-tests/warning
check "warning: build exit code" "${build_exit_code}" 0
if ! grep -q "main\.m:5:9: warning: unused variable 'unused'" "${work_dir}/build-errors"; then
    echo "warning: expected a warning on main.m:5, got:"
    cat "${work_dir}/build-errors"
    exit_code=1
fi
run_program 'ok'
check "warning: lines sent" "$(grep -c '^@line_started' "${work_dir}/received")" 3

echo "without-foundation: a program that doesn't import Foundation gets the error, though the traced copy imports it"
build_program program-tests/without-foundation
check "without-foundation: build exit code" "${build_exit_code}" 1
if ! grep -q 'main\.m:5:[0-9]*: error' "${work_dir}/build-errors"; then
    echo "without-foundation: expected an error on main.m:5, got:"
    cat "${work_dir}/build-errors"
    exit_code=1
fi

echo "does-not-compile: the error names its line"
build_program program-tests/does-not-compile
check "does-not-compile: build exit code" "${build_exit_code}" 1
if ! grep -q 'main\.m:5:[0-9]*: error' "${work_dir}/build-errors"; then
    echo "does-not-compile: expected an error on main.m:5, got:"
    cat "${work_dir}/build-errors"
    exit_code=1
fi

echo "two-compile-errors: the build sends one event for each error"
build_program program-tests/two-compile-errors
check "two-compile-errors: build exit code" "${build_exit_code}" 1
diff "${work_dir}/build-events" program-tests/two-compile-errors/expected_events.txt || exit_code=1

echo "syntax-error: the build sends the first syntax error and no error after it"
build_program program-tests/syntax-error
check "syntax-error: build exit code" "${build_exit_code}" 1
diff "${work_dir}/build-events" program-tests/syntax-error/expected_events.txt || exit_code=1

echo "exception: the run sends the exception and the places in main.m that were running"
build_program program-tests/exception
check "exception: build exit code" "${build_exit_code}" 0
run_program 'ok'
check "exception: exit code" "${program_exit_code}" 1
diff "${work_dir}/received" program-tests/exception/expected_calls.txt || exit_code=1
check "exception: output" "$(cat "${work_dir}/output")" "Uncaught exception NSRangeException, reason: Index 2 is out of range 1 (in 'objectAtIndex:')"

echo "crash: the run sends the signal and the places in main.m that were running"
build_program program-tests/crash
check "crash: build exit code" "${build_exit_code}" 0
run_program 'ok'
check "crash: exit code" "${program_exit_code}" 139
diff "${work_dir}/received" program-tests/crash/expected_calls.txt || exit_code=1

exit ${exit_code}
