#!/usr/bin/env bash
# Discover the worklist: every example .asm with a C original (same stem,
# .c), and for each the C functions it defines and whether the .asm has a
# label of that name (my_main and _start map to main).  Run from the repo root.
# Output, one line per .asm: PATH<TAB>FUNCTIONS<TAB>MISSING (labels absent).
set -u
cd "$(git rev-parse --show-toplevel)" || exit 1
git ls-files 'examples/src/*.asm' | while read -r asm; do
  c=${asm%.asm}.c
  [ -f "$c" ] || continue
  functions=$(rg -o --no-filename -r '$1' \
    '^(?:__attribute__\(\(\w+\)\)\s+)?(?:static\s+)?(?:const\s+)?(?:unsigned\s+|signed\s+)?\w+\s*\**\s*(\w+)\s*\([^;]*$' "$c" |
    sort -u | tr '\n' ' ')
  missing=""
  for f in $functions; do
    label=$f
    case $f in my_main | _start) label=main ;; *) ;; esac
    rg -q "^\s*$label:" "$asm" || missing="$missing$f "
  done
  printf '%s\t%s\t%s\n' "$asm" "$functions" "$missing"
done
