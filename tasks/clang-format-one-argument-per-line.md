# clang-format: one argument per line when a call does not fit

**Created:** 2026-12-03 (William Emerison Six <billsix@gmail.com>) — **done**
2026-12-03.

**Follow-on:** github.com/billsix/runClaudeInContainer
`tasks/clang-format-one-argument-per-line-default.md` (blocked until the maintainer has
lived with this style; then it becomes the fleet default).

## What was done

`.clang-format` was Google style with `SortIncludes: Never`, which bin-packs a long
call's arguments across lines. The maintainer wanted the Lisp layout instead: a call,
declaration or brace list that does not fit on one line gets one item per line, aligned
under the first. Decisions (William Emerison Six <billsix@gmail.com>, 2026-12-03): apply
it to declarations too, apply it to brace lists after measuring the churn, and no
`AlignConsecutive*` for now.

The file now reads:

```yaml
BasedOnStyle: google
SortIncludes: Never
BinPackArguments: false
BinPackParameters: false
AllowAllArgumentsOnNextLine: false
AllowAllParametersOfDeclarationOnNextLine: false
AlignAfterOpenBracket: Align
BinPackLongBracedList: false
```

clang-format 23 (Fedora 45's 23.1.6) also spells the first two
`PackArguments`/`PackParameters: {BinPack: OnePerLine}`. The `BinPack…: false` form was
kept because older clang-format (a Mac's Homebrew copy) also reads it.
`pgu/.clang-format`, the book's own style, was left alone.

**Churn, measured before committing** (tracked C sources, `git diff --shortstat`):

| Variant | Lines |
| -- | -- |
| arguments and parameters only | +1939 / −847 |
| plus `BinPackLongBracedList: false` | +3080 / −1054 |
| plus the opt-out below (committed) | +2072 / −882 (38 files) |

Almost all of the brace-list cost came from the four 256-entry `crctab` tables in
`examples/src/fileio/cksum/{cksum-1-stdin,cksum-core-test,cksum-core,cksum}.c`, which
went from 8 columns to one number per line. Each table is now fenced with a comment
giving the reason, then `/* clang-format off */` … `/* clang-format on */`. The marker
has to be a comment on its own: clang-format ignored it when reason text followed "off"
inside one multi-line comment. The opcode tables stayed readable at one element per line
and were not exempted.

Three commits on the branch: the config (plus the `CLAUDE.md` conventions line), the
reformat (a second `format.sh` run changes nothing), and the reformat's SHA added to
`.git-blame-ignore-revs`. The image gate (`make image`: 385 tests, then the UBSan and
ASan regression suites, 54 each) passed on the reformatted tree.
