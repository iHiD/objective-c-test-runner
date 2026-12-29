#!/usr/bin/env python3

# Synopsis:
# Send a program's errors to the caller as error_raised and error_frame_added events.

# Usage:
# program_errors.py compile <program-dir> <compiler-output-file> <diagnostics-file>
#   Sends one event for each error clang found. The diagnostics file is clang's output with
#   each error's category and source ranges, and the compiler output is the text the student sees.
# program_errors.py crash <program-dir> <crash-report-file>
#   Sends the exception or signal that stopped the program, and the places in main.m that were running.

# Environment:
# INTEROP_CALLS is the path of the pipe the events are written to.

import os
import re
import signal
import subprocess
import sys

ENTRY_FILE = "main.m"
# For example `main.m:6:11:{6:6-6:10}{6:11-6:21}: error: no visible @interface ... [ARC Semantic Issue]`.
DIAGNOSTIC = re.compile(
    r"^(?P<file>[^\s:]+):(?P<line>\d+):(?P<column>\d+):(?P<ranges>(?:\{\d+:\d+-\d+:\d+\})*):? "
    r"(?P<level>error|fatal error|warning|note): (?P<message>.*?)(?: \[(?P<category>[^\]]+)\])?$"
)
RANGE = re.compile(r"\{(\d+):(\d+)-(\d+):(\d+)\}")
SYNTAX_CATEGORY = "Parse Issue"


def escape(field):
    return str(field).replace("\\", "\\\\").replace("\t", "\\t").replace("\n", "\\n").replace("\r", "\\r")


def send(events):
    calls = os.environ.get("INTEROP_CALLS")
    if not calls or not events:
        return
    with open(calls, "w") as pipe:
        for event in events:
            pipe.write("\t".join(escape(field) for field in event) + "\n")


def error_raised(kind, line, error_type, message, **pairs):
    event = ["@error_raised", kind, line or "", error_type, message]
    for name, value in pairs.items():
        if value not in (None, ""):
            event += [name, value]
    return event


# Each error in the compiler's text, keyed by its file, line and column.
# An error's text runs until the next error or warning, and includes its notes.
def error_texts(output):
    texts = {}
    current = None
    for text_line in output.splitlines():
        header = DIAGNOSTIC.match(text_line)
        if header and header["level"] != "note":
            current = None
        if header and header["level"] in ("error", "fatal error"):
            current = []
            texts.setdefault((os.path.basename(header["file"]), int(header["line"]), int(header["column"])), current)
        if re.match(r"^\d+ (?:errors?|warnings?)(?: and \d+ errors?)? generated\.$", text_line):
            current = None
        if current is not None:
            current.append(text_line)
    return {key: "\n".join(lines) for key, lines in texts.items()}


def compile_errors(output, diagnostics):
    texts = error_texts(output)
    events = []
    for text_line in diagnostics.splitlines():
        found = DIAGNOSTIC.match(text_line)
        if not found or found["level"] not in ("error", "fatal error"):
            continue
        file = os.path.basename(found["file"])
        line, column = int(found["line"]), int(found["column"])
        # clang marks the error with the range that holds its column, and the range's end is the column after it.
        end_line = end_column = None
        for start_line, start_column, last_line, after_column in (tuple(map(int, r)) for r in RANGE.findall(found["ranges"])):
            if (start_line, start_column) <= (line, column) <= (last_line, after_column):
                end_line, end_column = last_line, after_column - 1
                break
        syntax = found["category"] == SYNTAX_CATEGORY
        event = error_raised(
            "syntax" if syntax else "compile", line, "", found["message"],
            file=file,
            start_column=column,
            end_line=end_line,
            end_column=end_column,
            raw=texts.get((file, line, column), ""),
        )
        events.append(event)
        # The errors after a syntax error are often caused by it, so none of them is sent.
        if syntax:
            return events
    # A failed link, or a compiler that stopped before it found an error of its own, names no error.
    if not events:
        events.append(error_raised("compile", None, "", output.strip(), raw=output.strip()))
    return events


def unescape(field):
    return re.sub(r"\\(.)", lambda m: "\n" if m.group(1) == "n" else m.group(1), field)


# GNUstep's runtime names the code of `-[Robot moveBy:times:]` `_i_Robot__moveBy_times_`,
# and `+[Robot new]` in a category named Extra `_c_Robot_Extra_new`.
METHOD = re.compile(r"^_(?P<kind>[ic])_(?P<class>[A-Za-z0-9]+)_(?P<category>[A-Za-z0-9]*)_(?P<selector>.+)$")
# clang names a block after the function or method it is written in, so a block in main is `__main_block_invoke`,
# and one in a method has the method's name with its length in front, such as `__19_i_Robot__stepWith__block_invoke_2`.
BLOCK = re.compile(r"^__(?:\d+)?(?P<function>.+?)_block_invoke(?:_\d+)?$")


def function_name(name):
    block = BLOCK.match(name)
    if block:
        return "block in " + function_name(block["function"])
    method = METHOD.match(name)
    if method:
        category = f" ({method['category']})" if method["category"] else ""
        selector = method["selector"].replace("_", ":")
        return f"{'-' if method['kind'] == 'i' else '+'}[{method['class']}{category} {selector}]"
    return name


def crash_error(program_dir, report):
    lines = report.splitlines()
    if len(lines) < 2:
        return []
    if lines[0] == "exception":
        error_type, message = unescape(lines[1]), unescape(lines[2]) if len(lines) > 2 else ""
        addresses = lines[3:]
    else:
        signal_number = int(lines[1], 16)
        try:
            error_type = signal.Signals(signal_number).name
        except ValueError:
            error_type = f"signal {signal_number}"
        message = signal.strsignal(signal_number) or error_type
        addresses = lines[2:]
        if addresses and addresses[0].startswith("assertion "):
            message = "Assertion failed: " + unescape(addresses.pop(0)[len("assertion "):])

    frames = []
    if addresses:
        places = subprocess.run(
            ["addr2line", "--functions", "--exe", os.path.join(program_dir, "program"), *addresses],
            capture_output=True, text=True,
        ).stdout.splitlines()
        for function, place in zip(places[0::2], places[1::2]):
            file, _, line = place.rpartition(":")
            line = line.split(" ")[0]
            if os.path.basename(file) == ENTRY_FILE and line.isdigit() and int(line) > 0:
                frames.append((int(line), ENTRY_FILE, function_name(function)))

    line = frames[0][0] if frames else None
    events = [error_raised("runtime", line, error_type, message, file=ENTRY_FILE if frames else None)]
    events += [["@error_frame_added", frame_line, file, function] for frame_line, file, function in frames]
    return events


def read(path):
    with open(path, errors="replace") as source:
        return source.read()


def main():
    mode, program_dir = sys.argv[1:3]
    if mode == "compile":
        events = compile_errors(read(sys.argv[3]), read(sys.argv[4]))
    else:
        events = crash_error(program_dir, read(sys.argv[3]))
    send(events)


if __name__ == "__main__":
    main()
