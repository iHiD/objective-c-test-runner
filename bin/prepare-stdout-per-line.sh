#!/usr/bin/env sh

# Synopsis:
# Compile the code that bin/build-program.sh links into every program to send its prints with their lines.
# The image's Dockerfile runs this once, when the image is built.

# Example:
# ./bin/prepare-stdout-per-line.sh

runner_dir=$(cd "$(dirname "$0")/.." && pwd)

exec clang -std=c99 -Wall -Wextra -O1 -c "${runner_dir}/program-support/worlds_stdout.c" \
    -o "${runner_dir}/program-support/worlds_stdout.o"
