project('spimulator', 'c',
  version: '1.0',
  default_options: ['c_std=gnu23', 'warning_level=3']
)

# Warning flags.  Probed per-compiler with has_argument() so an unknown spelling
# is dropped rather than failing the build under the core's -Werror — the image
# builds spim with clang (Dockerfile) while the host dev build is often gcc.
#   -Wno-zero-length-array : spim uses flexible array members.
#   -Wunused-function      : catches dead static fns like the late parse_br_imm32.
#   -Wshadow               : prevents inner-scope rebinding bugs.
#     gcc also reports a variable named after a typedef (clang does not), so no
#     variable is named `statement`, `operand` or `label`, which are types of the
#     core: such a variable is `the_statement`, `the_operand`, `label_text`.
#   -Wno-string-concatenation : clang only; explain.c's category/modifier teaching
#     tables deliberately concatenate a description across several adjacent string
#     literals, which clang's heuristic reads as a possible missing comma.
cc = meson.get_compiler('c')
foreach warg : [
    '-Wno-zero-length-array',
    '-Wunused-function',
    '-Wshadow',
    '-Wno-string-concatenation',
  ]
  if cc.has_argument(warg)
    add_project_arguments(warg, language: 'c')
  endif
endforeach
# -Wimplicit-fallthrough: surface unannotated switch fallthroughs.  GCC's level 5
# means ONLY the C23 [[fallthrough]] attribute counts (comment-style "/* fall
# through */" does not) — one true way to say "I meant to flow into the next
# case."  clang has only the plain form; use whichever the compiler accepts.
if cc.has_argument('-Wimplicit-fallthrough=5')
  add_project_arguments('-Wimplicit-fallthrough=5', language: 'c')
elif cc.has_argument('-Wimplicit-fallthrough')
  add_project_arguments('-Wimplicit-fallthrough', language: 'c')
endif


# BSD-licensed line-editing library. Auto by default; gate with
# -Dline_editing=disabled to skip if not packaged, or -Dline_editing=enabled
# to fail hard if missing.
#
# -Dmusl_prefix=DIR links spimulator, and only spimulator, with the vendored musl
# (tasks/reference/static-musl-binary.md): clang takes the C library's headers and
# archives from DIR, and libedit and ncurses, built against it, come from there too.
musl_prefix = get_option('musl_prefix')
musl_args = []
musl_link_args = []
if musl_prefix != ''
  musl_args = ['--target=' + host_machine.cpu_family() + '-linux-musl',
               '--sysroot=' + musl_prefix]
  musl_link_args = musl_args + ['-static']
  libedit_dep = declare_dependency(
    link_args: [musl_prefix / 'lib' / 'libedit.a', musl_prefix / 'lib' / 'libncurses.a'])
else
  libedit_dep = dependency('libedit', required: get_option('line_editing'))
endif
if libedit_dep.found()
  add_project_arguments('-DHAVE_LIBEDIT=1', language: 'c')
endif

# Host endianness.  The simulator's mem_word is the host's int32_t, so
# byte-extraction shifts in memory.c / data.c / run.c (LWL/LWR/SWL/SWR)
# depend on the host's byte order.  Auto-detect rather than requiring
# the user to pass -DSPIM_BIGENDIAN by hand.
if host_machine.endian() == 'big'
  add_project_arguments('-DSPIM_BIGENDIAN', language: 'c')
endif


# Generate config.h from config.h.in.  Currently no substitutions
# are performed; the call is scaffolding for future build-time knobs.
configure_file(
  input: 'include/config.h.in',
  output: 'config.h',
  configuration: configuration_data()
)

# Source files.  The hand-written parser became the sole parser in
# Phase 5 of the parser migration (2026-05-19); flex+bison and their
# `find_program` calls + custom_target rules were removed at the
# same time.  See tasks/handwritten-parser-migration.md.
source_files = files(
  'src/spim-utils.c',
  'src/run.c',
  'src/alu.c',
  'src/memory.c',
  'src/instruction.c',
  'src/opcode-tables.c',
  'src/data.c',
  'src/symbol-table.c',
  'src/syscall.c',
  'src/display-utils.c',
  'src/string-stream.c',
  'src/explain.c',
  'src/explain-c.c',
  'src/explain-source.c',
  'src/explain-views.c',
  'src/scanner.c',
  'src/parser.c',
  'src/pseudo-op.c',
  'src/assembler-event.c',
  'src/ast.c'
)

spim_source_files = source_files + files('src/spim.c')

# Include directories
# Note: meson.current_build_dir() allows accessing generated files
inc = include_directories('include')
spimulator_inc = inc
# C23's <stdbit.h> (run.c's stdc_leading_zeros and stdc_leading_ones): musl
# 1.2.6 has none, so include/compat supplies the two functions when the C
# library lacks the header.  spimulator's C library may not be the system's.
if not cc.has_header('stdbit.h')
  inc = include_directories('include', 'include/compat')
endif
if not cc.has_header('stdbit.h', args: musl_args)
  spimulator_inc = include_directories('include', 'include/compat')
endif

link_libraries = [
  meson.get_compiler('c').find_library('m')
]

# Executable.  -Werror is scoped to the simulator core here (not a global
# `werror=true`) so the teaching demos under examples/ — deliberately simple
# C read against generated asm, out of the modernization scope — are not gated
# by it.  Override with -Dcore_werror=false.
core_c_args = []
# Integer-conversion gate for the core: flag silent narrowing / sign-flip
# conversions (the simulator core was made clean under these 2026-10-16; see the
# integer-conversion-hardening task). The image build enforces it under clang; a
# host gcc build is checked by hand (gcc's -Wsign-conversion is the stricter of
# the two, and the core is clean under both).
#
# -Wswitch-enum: a switch on an enum must name every member, even when it has a
# default.  Every switch in the core has a default (a fatal one where the cases
# are exhaustive), and a default turns off -Wswitch's missing-member warning, so
# this flag keeps that compile-time check.
foreach warg : ['-Wconversion', '-Wsign-conversion', '-Wswitch-enum']
  if cc.has_argument(warg)
    core_c_args += warg
  endif
endforeach
if get_option('core_werror')
  core_c_args += '-Werror'
endif
# -Dsoftware_alu=true runs every integer instruction on the bit-level ALU in
# src/alu.c instead of the host's operators (include/alu.h).  Off by default:
# it is many times slower.  The image build tests a second build with it on.
if get_option('software_alu')
  core_c_args += '-DSPIM_SOFTWARE_ALU=1'
endif
spimulator_exe = executable('spimulator',
  spim_source_files,
  include_directories: spimulator_inc,
  c_args: core_c_args + musl_args,
  link_args: musl_link_args,
  dependencies: link_libraries + [libedit_dep],
  install: true
)

# The layer under the graphical teaching mode's window (gui/session.h), as a program
# that takes commands and answers in JSON.  port/meson.build compares its answers with
# the Python and Rust ports'.  The window itself is built by gui/build-window.sh, in
# the image that has its libraries.
gui_session_exe = executable('spimulator-c-session',
  source_files + files('gui/compiler.c', 'gui/session.c', 'gui/session-json.c',
                       'gui/session-program.c', 'gui/text-buffer.c'),
  include_directories: [inc, include_directories('gui')],
  c_args: core_c_args + [
    '-DEXAMPLES_DIRECTORY="@0@"'.format(meson.current_source_dir() / 'examples' / 'src'),
    # The compiler's executable, which examples/src/meson.build makes.
    '-DSPIMCC_PROGRAM="@0@"'.format(meson.current_build_dir() / 'examples' / 'src' / 'spimcc'),
  ],
  dependencies: link_libraries,
  install: false
)

# The bit-level ALU against the host's arithmetic, on edge values and a fixed
# pseudo-random sweep, in every build (tests/alu-check.c).  Its own suite, so
# the sanitizer and software-ALU gates, which build only `spimulator` and run
# the regression suite, do not need it.
alu_check_exe = executable('alu-check',
  files('tests/alu-check.c', 'src/alu.c'),
  include_directories: inc,
  c_args: core_c_args,
  build_by_default: true,
  install: false
)
# Seven seconds alone, and past meson's 30 when every other suite runs beside it.
test('alu_check', alu_check_exe, suite: 'alu', timeout: 300)

# Install the man page. Meson uses the filename's trailing digit as the
# section number, so Documentation/spimulator.1 installs to share/man/man1/spimulator.1.
install_man('Documentation/spimulator.1')

# --- Regression tests ----------------------------------------------------
#
# All driven by tests/run-test.sh, which encodes the per-test invocation
# (some need stdin, some need argv, some check the exit code, some check
# substring output).  Run with `meson test -C builddir`.

test_driver = files('tests/run-test.sh')
exception_file = meson.current_source_dir() / 'src' / 'exceptions.s'

regression_tests = [
  # Standard "Passed all tests" sentinel
  'bare', 'core', 'le', 'dir', 'octal_escape', 'backslash_escape', 'zero_constant',
  'explain_unsigned',
  'argv', 'multifile', 'alu_bare',
  'fpu_bare',
  'read_int_eof', 'read_int_space_sep',
  # Custom criteria
  'read_char_eof', 'args_cmd', 'disasm',
  # Unix-process conformance (exit codes)
  'return_value', 'unaligned', 'missing_main', 'parse_error', 'stderr_split',
  'parse_error_data_list',
  # Engine fixes made before the ports (self-checking), and the ones the
  # ports found
  'engine_fixes', 'text_before_data', 'load_error', 'repl_no_operand',
  'repl_dot', 'missing_flag_value', 'hazard_barrier', 'cop2_rejected', 'paired_single_rejected', 'ast_lines', 'indirect_forms', 'label_expression', 'cop1x_decode', 'range_checks', 'register_pair', 'print_all_regs_twice', 'assemble_odd_end', 'small_text_segments', 'stack_overflow', 'kernel_round_trip', 'imm_range',
  # Exception-handler paths
  'divide_by_zero', 'core_default_handler',
  # Full-output goldens
  'core_full',
  # Teaching-mode golden output; the program runs the same with -explain;
  # REPL step reports exceptions
  'explain', 'explain_parity', 'explain_branch_targets', 'explain_pseudo',
  'explain_views', 'explain_flags',
  'repl_step_exception',
  # Assemble-time event trace (Phase 1 of parse-tree migration)
  'listing',
  # AST parser parity + print-ast
  'ast_parity', 'ast_parity_all', 'print_ast',
  # Pseudo-op AST wrapping
  'show_expansion',
]

foreach name : regression_tests
  test(name, test_driver,
       args: [spimulator_exe.full_path(), exception_file, name],
       suite: 'regression')
endforeach

# Every generated opcode table must match the data files it comes from
# (tools/gen_opcodes.py; regenerate with `make generate`).
# The man page names every option, prompt command and syscall the engine has
# (tools/check_man_page.py reads them from src/spim.c and spim-syscall.h).
test('man_page_coverage', find_program('python3'),
     args: [meson.current_source_dir() / 'tools' / 'check_man_page.py',
            meson.current_source_dir()],
     suite: 'regression')
test('generated_opcode_tables', find_program('python3'),
     args: [meson.current_source_dir() / 'tools' / 'gen_opcodes.py', '--check'],
     suite: 'regression')
# So must the explanation pages of the graphical teaching mode (tools/gen_gui_pages.py).
test('generated_gui_pages', find_program('python3'),
     args: [meson.current_source_dir() / 'tools' / 'gen_gui_pages.py', '--check'],
     suite: 'regression')
# Every SYMBOL TABLE comment block in the repo's assembly has the shape the
# teaching mode reads (src/explain-source.c): tools/check_asm_canonical.py.
test('symbol_tables', find_program('python3'),
     args: [meson.current_source_dir() / 'tools' / 'check_asm_canonical.py',
            '--symbol-tables'],
     suite: 'regression')
# Every listing in the pgu book names a doc-region of an example, never a line
# number, and the region is there: tools/check_sphinx_regions.py.
test('book_regions', find_program('python3'),
     args: [meson.current_source_dir() / 'tools' / 'check_sphinx_regions.py',
            meson.current_source_dir() / 'pgu' / 'docs' / 'source'],
     suite: 'regression')

# The C coding standard's dispatch rules (every switch has a default, every
# if/else-if chain an else, one chain per decision): tools/c_dispatch_check.py
# reads clang's AST of src/*.c through this build's compile_commands.json and
# fails on any site not accepted with a `dispatch-check: ok` comment.  It runs
# clang itself, so it needs clang installed, whichever compiler builds spim.
clang_for_ast = find_program('clang', required: false)
if clang_for_ast.found()
  # Both checks run clang over every src/*.c and gui/*.c: about 4 s alone, but over meson's
  # default 30 s while the port suites run in parallel during the image build.
  ast_check_timeout = 300
  test('dispatch_check', find_program('python3'),
       args: [meson.current_source_dir() / 'tools' / 'c_dispatch_check.py',
              meson.current_build_dir(), 'src', 'gui'],
       workdir: meson.current_source_dir(),
       suite: 'regression', timeout: ast_check_timeout)
  # The C coding standard's designated-initializer rule: every struct or union
  # initializer in the core is written `{.name = …}`.  tools/c_designated_init_check.py
  # reads the same AST and fails on a positional one not accepted with a
  # `designated-init-check: ok` comment.  Scoped to the core: the teaching C under
  # examples/ stays in the subset that spimcc compiles.
  test('designated_init_check', find_program('python3'),
       args: [meson.current_source_dir() / 'tools' / 'c_designated_init_check.py',
              meson.current_build_dir(), 'src', 'include', 'gui'],
       workdir: meson.current_source_dir(),
       suite: 'regression', timeout: ast_check_timeout)
endif

# A debugger steps from src/ into the C library, libedit and ncurses, and shows
# their sources (tests/check-libc-debugging.sh); only the vendored ones, built with
# debug information, allow it.
if musl_prefix != ''
  foreach debugger : ['gdb', 'lldb']
    test('libc-debugging-' + debugger, files('tests/check-libc-debugging.sh'),
         args: [debugger, spimulator_exe.full_path(),
                meson.current_source_dir() / 'helloworld.s'],
         suite: 'libc', timeout: 120)
  endforeach
endif

# --- Examples curriculum (paired C + MIPS-asm teaching demos) -----------
# Builds the demos and registers `examples`-suite tests that validate
# both the C and asm sides against pinned `.expected` goldens.
subdir('examples/src')

# --- Ports of the engine, tested against the C engine (tasks/reference/engine-ports-design.md)
subdir('port')
