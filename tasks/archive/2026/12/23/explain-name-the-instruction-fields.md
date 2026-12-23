# Teaching mode: say what rs, rt and the other instruction fields are

**Done:** 2026-12-23. Requested by William Emerison Six <billsix@gmail.com>, 2026-12-22:
"In the explain mode, put in somewhere what RS and RT are, or other things like that".

The encoding views labelled fields `rs`, `rt` and `rd` and never said what the names
mean. They now explain them, in the C engine and all three ports:

- **`fields`**, above a drawing: what the layout (R-type, I-type, J-type) and each field
  name mean, each once in a session. Asking `more` for the field box explains all of its
  names again.
- **`here`**, under every drawing: what each register field does in this instruction,
  with the registers filled in, such as "rs ($sp) holds the base address, and rt ($ra)
  is read: the register stored." It is repeated every time because `rt`'s role changes
  from one instruction to the next. Where a field is unused or does not name a register
  (the branches of the REGIMM group, the coprocessors), it says so.
- **`new here`**, at level 3: the `$rd, $rs, $rt` that the pseudo-instruction prose
  uses, and "COD", the textbook whose sections it cites.

`rs`, `rt` and `shamt` joined `tests/explain-glossary.tsv` at level 3, so the test
rejects them in the views of levels 1 and 2. `PC`, `$at` and `HI`/`LO` already had
entries.

The role sentences are in `r_field_roles` and `i_field_roles` (`src/explain.c`), one per
opcode group, and in the same functions of each port. Verified by the full meson run
(434 tests, the comparison of each port with C included). That comparison caught one
wrong sentence in the Rust port ("floating- point"), which was fixed before the commit.
