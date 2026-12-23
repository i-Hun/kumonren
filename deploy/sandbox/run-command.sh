#!/bin/bash
# Runs one command of the model in /sandbox and prints its output.
# Usage: run-command.sh SECONDS BYTES COMMAND
# The last line is "EXIT_CODE TIMED_OUT CUT", the flags are 0 or 1.
seconds="$1" bytes="$2" command="$3"
output="$(mktemp)"
trap 'rm -f "$output"' EXIT

# A program left in the background keeps the pipe open, so nobody waits for the
# end of the pipe, and the reader must not hold the output of this script. A
# program that prints without end stops when `head` is full.
exec 3> >(exec stdbuf -o0 head -c "$bytes" > "$output" 2>/dev/null)
reader=$!
SECONDS=0
timeout --kill-after=2 "$seconds" bash -c "$command" </dev/null >&3 2>&1 3>&-
code=$? timed_out=0 cut=0
exec 3>&-
for _ in 1 2 3 4 5 6 7 8 9 10; do
  kill -0 "$reader" 2>/dev/null || break
  sleep 0.02
done

if [ "$SECONDS" -ge "$seconds" ] && { [ "$code" -eq 124 ] || [ "$code" -eq 137 ]; }; then
  timed_out=1
fi
if [ "$(stat -c %s "$output")" -ge "$bytes" ]; then cut=1; fi
# JSON and PostgreSQL take neither broken UTF-8 nor the null character.
tr -d '\000' < "$output" | iconv -c -f utf-8 -t utf-8
printf '\n%s %s %s' "$code" "$timed_out" "$cut"
