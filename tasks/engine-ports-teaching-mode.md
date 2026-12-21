# Port the teaching mode (`-explain`) to the Python, Haskell and Rust engines

**Completed:** 2026-12-21, on branch `engine-ports-teaching-mode` (go-ahead William
Emerison Six <billsix@gmail.com>, 2026-12-20; an earlier attempt's uncommitted partial
work was discarded by the maintainer before this one started).

**Created:** 2026-11-10 (William Emerison Six <billsix@gmail.com>). **Follows:**
`tasks/archive/2026/11/10/engine-ports.md`.

The three ports refused `-explain`, `-encoding`, `-practice`, `-explain-only` and the
REPL's `explain`, `more` and `watch` until the C teaching mode stopped changing
(`tasks/archive/2026/11/11/explain-mode-correctness-bugs.md`,
`tasks/archive/2026/12/20/explain-levels-redesign.md`). All three now narrate byte for
byte as C does, and every teaching-mode regression case runs against each port. The
durable design points are in `tasks/reference/engine-ports-design.md` ("The teaching
mode was ported last").

## Decisions

- **The mnemonic-to-C table is written in each port by hand**, not generated from
  `include/opcodes.tsv` (William Emerison Six <billsix@gmail.com>, 2026-12-20): it is
  keyed by mnemonic and operand count and includes pseudo-instructions, which that file
  does not list. The harness catches a copy that differs.
- **All three engines get the teaching mode** (William Emerison Six <billsix@gmail.com>,
  2026-12-20).
- **Byte-identical narration is the bar** (`port/README.md`); the narration prints no
  floats, so the float-digits exemption does not arise.
- **One agent per port, in parallel** (the agent, 2026-12-21), each touching only its
  own port's files, after the shared cases were committed: the ports share no source,
  and porting 5,700 lines of C three times does not fit one context. The lead checked
  each port's suite itself before committing it.

## What was done

1. **Cases first** (`93e9faca`). `port/meson.build` gives each port its own skip list
   (the third element of its `ports` entry), so a port was unskipped when done.
   `port/harness/corpus.txt` gained 28 `explain_*` cases (`tests/tt.explain.s` at each
   level, encoding and practice view; `tests/tt.explain_views.s` at each level and with
   `-explain-only`; the parity, branch (both modes) and pseudo programs; the built-in
   handler; the three usage errors) and `port/harness/repl_corpus/` two sessions
   (`explain.in`, `explain_watch.in`). `compare_engines.py` already ran every case with
   an empty environment, so stack addresses agree without `env -i`.
2. **Python** (`a9fc3030`): `port/python/spimulator_py/explain_source.py`,
   `explain_c.py`, `explain.py`, `explain_views.py`. Text C writes as UTF-8 goes through
   `utf8()` into the port's one-character-per-byte strings, so widths and the 80-column
   wrap count bytes; C's pointer comparisons of routine names are a `str` subclass
   compared with `is`; C's `snprintf` cuts are `fit(text, size)`.
3. **Rust** (`37e392a0`): `port/rust/src/explain_source.rs`, `explain_c.rs`,
   `explain.rs`, `explain_views.rs`; the session is `Machine::explain`. Routine names
   are one shared `Rc<[u8]>` each, compared with `Rc::ptr_eq`.
4. **Haskell** (`d859eda1`): `port/haskell/src/ExplainTypes.hs` (the session, one
   `IORef` record), `ExplainSource.hs`, `ExplainC.hs`, `Explain.hs`, `ExplainViews.hs`.
   C's pointer identity is a `Kept` value (file and serial number); the REPL keeps C's
   tab-completion suggestions in state but has no completion to show them.
5. **Unskipped and documented** (`d859eda1`, `f74b747b`): no port skips a regression
   case; the refusals are gone, and `CLAUDE.md`, `port/README.md`, the man page,
   `tasks/reference/engine-ports-design.md`,
   `tasks/reference/teaching-mode-learner-model.md` and `tasks/README.md` no longer say
   the ports lack the mode.
6. **`make ci-local`**: PASS on both jobs (`checks.yml:format` 4.0 min,
   `checks.yml:test` 3.1 min, images built without the layer cache); the image build ran
   433 meson tests, none failing, and the regression suite under UBSan, ASan and the
   software ALU.

## C quirks the porters found (reported, not fixed)

- `value_text` in `src/explain-c.c` tests the hex range on the signed value, so an
  unsigned comparison prints -1 as `4294967295` but 70000 as `0x00011170`. Proposed:
  `tasks/explain-unsigned-value-text-range.md`.
- C records which category or `u`/`i` modifier it has explained by string pointer; the
  three identical "`u`" literals count as one only because clang merges them. The ports
  compare by text, which is what C does in effect.
- `count_run` marks an empty slot with address 0 (no instruction is at 0); a null
  `explain_statement_target` is printed with `%s` (glibc's `(null)`; the ports copy it);
  `explain_before` returns before clearing the suggestions when the mode is off. None
  shows in output.

## Verification

Each port, with the teaching cases unskipped: `port-python` 107 tests, `port-rust` 107,
`port-haskell` 110 (with `haskell-annotations`, `haskell-examples` and hlint), all
passing; in each, `compare_engines.py` 66 cases and `compare_repl.py` 29 sessions pass.
Python `lint.sh` (2074 doctests), Rust `cargo fmt --check`, clippy (98 unit and 272 doc
tests) and ormolu are clean.
