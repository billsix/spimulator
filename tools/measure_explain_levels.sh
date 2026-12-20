#!/bin/bash
# Measure how much the teaching mode prints for one demo at each -explain level:
# lines, lines before the first step, steps, distinct instructions, and how often
# the per-step teaching blocks repeat. A report, not a gate; the line budgets in
# tasks/reference/teaching-mode-learner-model.md ("Testing contract") are set
# from its numbers.
#
# Run in the project container, from anywhere in the repository:
#   make shell-exec SCRIPT=tools/measure_explain_levels.sh
#
# DEMO names another .asm file (a path from the repository root). The narration
# is written to a temporary directory and removed; set KEEP to a directory to
# keep the L<N>.txt files for reading.
set -euo pipefail
shopt -s inherit_errexit

declare repository_root
repository_root="$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)"
readonly repository_root
cd "$repository_root"

readonly DEMO="${DEMO:-examples/src/intro/print1through10/print1through10.asm}"
declare simulator
simulator="$(command -v spimulator)"
readonly simulator

declare output_directory
if [[ -n "${KEEP:-}" ]]; then
  output_directory="$KEEP"
  mkdir -p "$output_directory"
else
  output_directory="$(mktemp -d)"
  trap 'rm -r "$output_directory"' EXIT
fi
readonly output_directory

declare level
declare narration
for level in 1 2 3 4; do
  narration="$output_directory/L$level.txt"
  # The narration goes to stderr; the program's own output is not measured.
  env -i "$simulator" -exception_file src/exceptions.s "-explain=$level" -f "$DEMO" \
    >/dev/null 2>"$narration"
  printf 'L%s: %s lines, %s before the first step, %s steps\n' \
    "$level" \
    "$(wc -l <"$narration")" \
    "$(($(grep -n -m1 '^Stepped at' "$narration" | cut -d: -f1) - 1))" \
    "$(grep -c '^Stepped at' "$narration")"
done

readonly LEVEL_2="$output_directory/L2.txt"
printf 'distinct instructions executed: %s\n' \
  "$(grep '^Stepped at' "$LEVEL_2" | sort -u | wc -l)"
printf 'how many instructions ran N times (count N):\n'
grep '^Stepped at' "$LEVEL_2" | sort | uniq -c | awk '{print $1}' | sort -n | uniq -c

declare block
for block in 'Try it yourself' 'Category:' 'COD' 'Modifiers in'; do
  printf 'L2 lines containing "%s": %s\n' "$block" "$(grep -c "$block" "$LEVEL_2")"
done
