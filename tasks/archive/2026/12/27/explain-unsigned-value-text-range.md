# An unsigned value in the teaching mode is measured as unsigned

**Completed:** 2026-12-27, on branch `ten-task-batch-2026-12-27`.

**Asked for by:** William Emerison Six <billsix@gmail.com> (go-ahead 2026-12-27).

## What was wrong

`value_text` in `src/explain-c.c` shows a value too large to be a count in hexadecimal.
It decided "too large" by the signed range (below -32768 or above 65535) before it
looked at `is_unsigned`. So in an unsigned branch a register holding -1 was inside the
range and printed as `4294967295`, while one holding 70000 printed as `0x00011170`: the
larger number in decimal beside the smaller in hexadecimal.

```
=> taken: t1 (0x00011170) < t0 (4294967295) is true, so line 15 runs next
```

## What was done

- `value_text` measures an unsigned value as unsigned: above 65535 is hexadecimal, so -1
  is `0xffffffff`. A signed value is measured as before.
- The same in `_value_text` (`port/python/spimulator_py/explain_c.py`), `valueText`
  (`port/haskell/src/ExplainC.hs`) and `value_text` (`port/rust/src/explain_c.rs`). The
  Python and Haskell doc-comment examples that showed `4294967295` are corrected.
- `tests/tt.explain_unsigned.s` and the regression case `explain_unsigned`
  (`tests/run-test.sh`, `meson.build`): three unsigned branches and a signed one, with
  and without `-delayed_branches`, checking the four outcome lines and that `4294967295`
  appears nowhere. The harness compares the ports with C on it at levels 1 and 2
  (`port/harness/corpus.txt`).

## Checks

- Before the change all four engines printed the line above; after it, `t0 (0xffffffff)`
  in the unsigned branches and `t0 (-1)` in the signed one.
- `meson test`: 456 passed. The teaching-mode goldens are compared in that run and none
  changed, so no golden held an unsigned branch on a large value. They were not
  regenerated.
