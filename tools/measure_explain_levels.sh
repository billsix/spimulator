#!/bin/bash
# Measure how much the teaching mode prints for one demo at each -explain level:
# lines, and at level 2 how many instructions got a full block, how many a
# one-line repeat, and how many terms were explained. A report, not a gate; the
# level-1 line budget in tests/run-test.sh (the `explain` case) is set from its
# numbers (tasks/reference/teaching-mode-learner-model.md, "Testing contract").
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
# The engine measured: SPIMULATOR if set, else the working tree's build when
# there is one (the image's installed engine can be older than the tree), else
# the installed one.
declare simulator
if [[ -n "${SPIMULATOR:-}" ]]; then
  simulator="$SPIMULATOR"
elif [[ -x builddir/spimulator ]]; then
  simulator="builddir/spimulator"
else
  simulator="$(command -v spimulator)"
fi
readonly simulator
printf 'engine: %s\n' "$simulator"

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
  printf 'L%s: %s lines\n' "$level" "$(wc -l <"$narration")"
done

readonly LEVEL_2="$output_directory/L2.txt"
printf 'L2 full blocks (an instruction run for the first time): %s\n' \
  "$(grep -c '^  => ' "$LEVEL_2")"
printf 'L2 one-line repeats: %s\n' "$(grep -c '(pass [0-9]*)$' "$LEVEL_2")"
printf 'L2 blocks with a "new here" section: %s\n' "$(grep -c '^     new here ' "$LEVEL_2")"
printf 'L2 summary lines (startup, exit, skipped routines): %s\n' \
  "$(grep -c '^\[' "$LEVEL_2")"
