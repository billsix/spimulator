# Make the example C use only constructs that the paired assembly has

**Status:** proposed — needs go-ahead

**Priority:** 3

**Difficulty:** 6

**Created:** 2026-12-22 (William Emerison Six <billsix@gmail.com>)

## BLUF

Find every place where an example's C uses something its paired assembly does not have,
or has in another form. Step 1 lists them all and updates the examples' C style doc,
then **stops for the maintainer to commit**. Later steps change the C, one construct at
a time, to something equivalent to the assembly. Done means each listed construct is
either gone from the examples or recorded as a deliberate exception.

## Context (read first)

- `tasks/reference/example-c-teaching-style.md`: the examples' C style. This is the doc
  step 1 updates.
- `tasks/reference/spimc-subset.md`: SpimC, the subset the mini C compiler accepts. It
  already leaves out `static` locals, `switch`, `?:` and `struct`, and lists "Demos
  outside SpimC". It accepts string literals. The two docs must agree when this is done,
  and `tasks/mini-c-compiler.md` depends on that subset.
- `tasks/reference/mips-asm-teaching-style.md`: the assembly side, including the SYMBOL
  TABLE that maps C variables to memory.
- The demos are `examples/src/**/*.c` with their `.asm` siblings. Whether `pgu/`'s C is
  included is for step 1 to propose; the style doc covers it today.

**The maintainer's two examples:**

- **`static` locals.** The assembly has only a label in `.data`, visible to the whole
  file. A quick search on 2026-12-22 found them in `arguments/tee/tee.c`,
  `tee-dynamic.c`, `fileio/cat/cat.c`, `cp/cp.c`, `cksum/cksum.c`, `cksum-core.c` and
  `nologin/nologin.c`. The equivalent is a file-scope variable.
- **String literals in an expression**, such as `print_string("hello world\n")`. The
  assembly defines the bytes under a label in `.data` and loads the address. The
  equivalent is a named file-scope `char` array. Nearly every demo prints one, so this
  is the largest change.

**Others to look for** (a starting list, not checked): `switch`; `?:`; the value of an
assignment or `n++` used inside an expression; `&&` and `||` where the assembly computes
both sides, or the reverse; array and `for` initializers; `sizeof`; implicit widening of
`char`; one variable that the assembly keeps in two places; a C function with no routine
of its own; an argument the assembly passes differently.

## Plan

### Step 1: the list and the style doc, then stop

- [ ] Read each `.c` beside its `.asm`. Take construct counts from the clang AST, not
  from a text search, so that none is missed.
- [ ] Write the list to `tasks/reference/example-c-assembly-mismatches.md`: for each
  construct, what the C says, what the assembly has, the equivalent C, and every file
  that uses it.
- [ ] Update `example-c-teaching-style.md` with a rule for each construct, and
  `spimc-subset.md` where it now differs.
- [ ] **Stop. Stage it and report; the maintainer commits before step 2.**

### Step 2 onward: change the C, one construct per commit

- [ ] Start with `static` locals (few files), then string literals, then the rest in the
  order step 1 proposes. If the list is long, give each construct its own task.
- [ ] For each: change the C; check that names match the labels in the `.asm`; update
  the SYMBOL TABLE where a name moved; keep the documented build commands working.
- [ ] Check what quotes the changed lines: the `pgu/` book includes regions of these
  files, and `examples/READING-ORDER.md` describes them.

## Verification

The examples suite passes with its goldens unchanged (it runs both the native C and the
assembly), as does the `documented-commands` test. The mini compiler still compiles the
demos it compiled before.

## Open questions

None block step 1. Step 1 will bring the list, and any construct where the plain C reads
so badly that an exception looks better, back for a decision.
