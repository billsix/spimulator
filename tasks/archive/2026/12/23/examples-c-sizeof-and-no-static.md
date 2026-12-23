# Examples: bring back the `sizeof` calculations, and drop the word `static`

**Done:** 2026-12-23

**Created:** 2026-12-23 (William Emerison Six <billsix@gmail.com>)

Two changes to the C under `examples/src`, both asked for by the maintainer after
`tasks/archive/2026/12/23/examples-c-match-the-assembly.md`: the `sizeof` calculations
it had replaced with numbers came back, and the keyword `static` was removed ("that
keyword will only confuse the new people").

## What was done

- **`sizeof`:** the buffer sizes (`sizeof(buf)`), the table counts
  (`sizeof(cases) / sizeof(cases[0])`) and the digit buffers of `print-int.c` and
  `print-uint.c` are calculations again. The assembly keeps its number, and the comment
  beside it quotes the calculation.
- **`static`:** removed from every example, the library sources and `spimcc.c` included.
  The assembly headers that explained a buffer by "C `static`" now say it is file-scope.
- **`spimcc`** reads `sizeof name[0]`, which the table counts use. It still accepts
  `static` at file scope, for C a student brings.
- **`spimcc` compiles itself again.** Since `e42a5ce4` one of its own `#define`s had
  been wrapped over two lines, which it cannot read. `test-spimcc.sh` now checks on
  every run that it accepts its own source.
- **The rules** in `tasks/reference/example-c-teaching-style.md`,
  `tasks/reference/example-c-assembly-mismatches.md` and
  `tasks/reference/spimc-subset.md` say all this.

## Decisions

- **Buffers that had been `static` locals stay at file scope.** Without the keyword a
  local would be on the stack, and the assembly has them in `.data`.
- **`examples/src/os.h` keeps `static inline`.** Several files of one program include
  it; without `static` each would define `os_write` and the program would not link.
- **`nologin` keeps `print_string(altMessage)`.** Its old `sizeof(alt) - 1` was the
  length for an `os_write` call the assembly does not make.
- **`pgu/`'s C was left alone:** it is the book's own code, and still has `static`.

## Verification

- `make ci-local`, images built without the layer cache: both jobs passed (format; test,
  which is the image build with every suite and the sanitizers). The maintainer merged
  the work while the test job ran, so the files in the tested image were compared with
  `master`: the same.
- The examples suite passed after each of the two changes with its goldens unchanged,
  and `tools/check_asm_canonical.py --symbol-tables` found no problem.
- `test-spimcc.sh --self-host` passed: the compiler, run on spim, compiles its own
  source to the same assembly.
- The book's HTML was built with the sandbox's Sphinx, not the image's, without a
  warning; the first and last line of every C block it takes from the examples were
  read. No line range had to move.
