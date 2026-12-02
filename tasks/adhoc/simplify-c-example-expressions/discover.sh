#!/bin/bash
# List the compound conditions in the C examples: a `!` applied to a
# parenthesised expression, or a line with two or more && / || operators.
#   bash tasks/adhoc/simplify-c-example-expressions/discover.sh
cd "$(git rev-parse --show-toplevel)" || exit 1
git grep -n -E '!\s*\(|(&&|\|\|).*(&&|\|\|)' -- 'examples/src/**/*.c' 'examples/src/*.c'
