#!/bin/bash
# Convert every example's C and assembly.  os.h is changed by hand: its variables are as
# wide as a register.
cd "$(git rev-parse --show-toplevel)" || exit 1
here=tasks/adhoc/precise-integer-types
status=0
git ls-files -z 'examples/src/*.c' 'examples/src/*.h' ':!examples/src/os.h' \
    ':!examples/src/lang/spimcc/expressions.c' |
    xargs -0 python3 "$here/convert_c.py" || status=1
git ls-files -z 'examples/src/*.asm' | xargs -0 python3 "$here/convert_asm.py" || status=1
exit $status
