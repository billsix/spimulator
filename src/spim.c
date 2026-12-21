/* SPIM S20 MIPS simulator.
   Terminal interface for SPIM simulator.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#include "config.h"

#include <unistd.h>
#include <stdio.h>
#include <ctype.h>
#include <setjmp.h>
#include <signal.h>
#include <arpa/inet.h>

#include <sys/types.h>
#include <sys/select.h>
#include <sys/time.h>
#include <termios.h>

#include <stdarg.h>

#include "spim.h"
#include "string-stream.h"
#include "spim-utils.h"
#include "instruction.h"
#include "registers.h"
#include "memory.h"
#include "parser.h"
#include "symbol-table.h"
#include "scanner.h"
#include "tokens.h"
#include "data.h"
#include "explain.h"
#include "assembler-event.h"

/* When built with AddressSanitizer, default LeakSanitizer OFF.  spim is a
   short-lived process that intentionally leaves some allocations reachable at
   exit (symbol tables, parsed program, etc.); the ASan build gate is for memory
   *corruption* (buffer overflow / use-after-free), not exit-time leaks.  This
   weak hook sets the default independent of the environment or test harness; it
   compiles to nothing in a normal (non-ASan) build.  A dedicated leak audit, if
   ever wanted, can flip this. */
#if defined(__has_feature)
#if __has_feature(address_sanitizer)
#define SPIM_ASAN_BUILD 1
#endif
#elif defined(__SANITIZE_ADDRESS__)
#define SPIM_ASAN_BUILD 1
#endif
#ifdef SPIM_ASAN_BUILD
const char* __asan_default_options(void);
const char* __asan_default_options(void) { return "detect_leaks=0"; }
#endif

#ifdef HAVE_LIBEDIT
#include <editline/readline.h>
#include <stdlib.h>
#include <string.h>
static char history_path[1024] = {};
static void save_history_at_exit(void) {
  if (history_path[0] != '\0') write_history(history_path);
}

/* Tab-completion at the (spim) prompt.
 *
 * Two completion sources, dispatched by where the cursor is when the
 * student presses Tab:
 *   - Cursor at column 0  -> REPL command names (load, breakpoint, ...)
 *   - Cursor past column 0 -> "Try it yourself" suggestions cached by
 *                              explain.c for the most recent instruction
 *
 * spim_commands must stay in sync with read_assembly_command()'s
 * string_prefix table further below. Alphabetical order so the listing
 * libedit prints on Tab-Tab reads cleanly. */
static const char* const spim_commands[] = {"args",
                                            "breakpoint",
                                            "continue",
                                            "delete",
                                            "disasm",
                                            "dump",
                                            "dumpnative",
                                            "exit",
                                            "explain",
                                            "help",
                                            "list",
                                            "load",
                                            "more",
                                            "print",
                                            "print_all_regs",
                                            "print_symbols",
                                            "quit",
                                            "read",
                                            "reinitialize",
                                            "run",
                                            "step",
                                            "watch",
                                            nullptr};

static char* command_generator(const char* text, int state) {
  static size_t index;
  static size_t text_length;
  if (state == 0) {
    index = 0;
    text_length = strlen(text);
  }
  while (spim_commands[index] != nullptr) {
    const char* const s = spim_commands[index++];
    if (strncmp(s, text, text_length) == 0) return strdup(s);
  }
  return nullptr;
}

static char* suggestion_generator(const char* text, int state) {
  static size_t index;
  static size_t text_length;
  if (state == 0) {
    index = 0;
    text_length = strlen(text);
  }
  const size_t n = explain_suggestion_count();
  while (index < n) {
    const char* const s = explain_suggestion(index++);
    if (s == nullptr) continue;
    /* Suggestions are stored as full commands ("print $a0"). When the
       student has already typed `print ` and hits Tab, libedit passes
       us just `$a0` (or the prefix thereof) as `text`. Strip a leading
       space-separated word from the candidate before the prefix check
       so the operand portion still matches. Degrades gracefully if
       there's no space: tail == s, prefix check runs on the whole. */
    const char* tail = s;
    const char* const space = strchr(s, ' ');
    if (space != nullptr) tail = space + 1;
    if (strncmp(tail, text, text_length) == 0) return strdup(tail);
  }
  return nullptr;
}

/* Helper used by line_is_file_command / line_is_label_command. True if
   the current line starts with any of the given command names followed
   by whitespace. */
static bool line_starts_with_command(const char* const* commands) {
  const char* line = rl_line_buffer;
  if (line == nullptr) return false;
  while (*line == ' ' || *line == '\t') line++;
  for (size_t i = 0; commands[i] != nullptr; i++) {
    const size_t length = strlen(commands[i]);
    if (strncmp(line, commands[i], length) == 0 &&
        (line[length] == ' ' || line[length] == '\t')) {
      return true;
    }
  }
  return false;
}

/* True if the current line begins with a file-taking REPL command
   followed by whitespace — those are the prompts where the student
   expects libedit's default filename completion to kick in. */
static bool line_is_file_command(void) {
  static const char* const commands[] = {"load",
                                         "read",
                                         "dump",
                                         "dumpnative",
                                         nullptr};
  return line_starts_with_command(commands);
}

/* True if the current line begins with a REPL command whose argument
   is a label/address — `breakpoint` and `delete` accept either a hex
   address (TOKEN_INTEGER) or a symbol name (TOKEN_IDENTIFIER); tab-completion
   offers the symbol names defined in the loaded program. */
static bool line_is_label_command(void) {
  static const char* const commands[] = {"breakpoint", "delete", nullptr};
  return line_starts_with_command(commands);
}

/* Snapshot of label names taken on each Tab. The pointers point into
   the symbol table's own storage (label->name), so we don't strdup —
   but we re-collect on every state==0 call in case the symbol table
   changed (e.g. after `reinit` + `load`). */
static const char** label_names_cache = nullptr;
static size_t label_names_cache_count = 0;
static size_t label_names_cache_cap = 0;

static void label_collect_callback(const label* entry,
                                   [[maybe_unused]] void* context) {
  if (entry == nullptr || entry->name == nullptr) return;
  if (label_names_cache_count >= label_names_cache_cap) {
    const size_t new_cap =
        label_names_cache_cap == 0 ? 32 : label_names_cache_cap * 2;
    const char** const new_array =
        realloc(label_names_cache, new_cap * sizeof(*label_names_cache));
    if (new_array == nullptr) return;
    label_names_cache = new_array;
    label_names_cache_cap = new_cap;
  }
  label_names_cache[label_names_cache_count++] = entry->name;
}

static char* label_generator(const char* text, int state) {
  static size_t index;
  static size_t text_length;
  if (state == 0) {
    label_names_cache_count = 0;
    for_each_label(label_collect_callback, nullptr);
    index = 0;
    text_length = strlen(text);
  }
  while (index < label_names_cache_count) {
    const char* const s = label_names_cache[index++];
    if (strncmp(s, text, text_length) == 0) return strdup(s);
  }
  return nullptr;
}

static char** spim_completion(const char* text,
                              int start,
                              [[maybe_unused]] int end) {
  /* Reset append-character to the default (space) per call — we'll
     override below for the quoted-filename case so the closing `"` is
     auto-inserted on a unique match. */
  rl_completion_append_character = ' ';

  if (start == 0) {
    /* First word of the line: REPL command names. */
    rl_attempted_completion_over = 1;
    return rl_completion_matches(text, command_generator);
  } else if (line_is_file_command()) {
    /* `load `, `read `, `dump `, `dumpnative ` — filename completion.
       libedit doesn't auto-fall-back to filename completion when we
       return nullptr the way GNU readline does, so we drive
       rl_filename_completion_function explicitly. Two cases: */
    rl_attempted_completion_over = 1;
    if (text[0] == '"') {
      /* Quoted form (`load "...`). Strip the leading `"` before passing
         to the filename completer, then prepend it back to each match
         so libedit's insertion-into-line still aligns with `text`. The
         closing `"` is appended on a unique match via
         rl_completion_append_character. */
      char** m =
          rl_completion_matches(text + 1, rl_filename_completion_function);
      if (m != nullptr) {
        for (int i = 0; m[i] != nullptr; i++) {
          const size_t l = strlen(m[i]);
          char* re = malloc(l + 2);
          if (re == nullptr) continue;
          re[0] = '"';
          memcpy(re + 1, m[i], l + 1);
          free(m[i]);
          m[i] = re;
        }
      }
      rl_completion_append_character = '"';
      return m;
    }
    /* Unquoted form (`load tt.s` style). The simulator's parser
       requires quotes around the filename, but offering the names
       still helps the student see what's available — they can wrap
       it in quotes themselves. */
    return rl_completion_matches(text, rl_filename_completion_function);
  } else if (line_is_label_command()) {
    /* `breakpoint ` / `delete ` — argument is a label or hex address.
       Offer label completion from the loaded program's symbol table. */
    rl_attempted_completion_over = 1;
    return rl_completion_matches(text, label_generator);
  } else {
    /* Past the first word, not a file/label command: offer the cached
       "Try it yourself" suggestions from the most recent instruction. */
    rl_attempted_completion_over = 1;
    return rl_completion_matches(text, suggestion_generator);
  }
}
#endif

/* Internal functions: */

static void console_to_program(void);
static void console_to_spim(void);
[[noreturn]] static void control_c_seen(int argument);
/* True, after reporting it, if flag argv[index] -- one that takes a value -- is
   the last argument, so there is no value to read. */
static bool flag_value_missing(int index, int argc, char** argv) {
  if (index + 1 < argc) return false;
  fprintf(stderr, "spimulator: %s requires a value\n", argv[index]);
  return true;
}

static void flush_to_newline(void);
static int get_optional_integer(void);
static bool parse_spim_command(bool redo);
static void print_register(int register_no);

static void print_floating_point_register(int register_no);
static int print_register_from_string(char* register_name);
static void print_all_registers(bool hex_flag);
static int read_assembly_command(void);
static bool string_prefix(char* prefix, char* command, int min_match);
[[noreturn]] static void top_level(void);
static int read_token(void);
[[nodiscard]] static bool write_assembled_code(const char* program_name);
static void dump_data_segment(bool kernel_also);
static void dump_text_segment(bool kernel_also);

/* Exported Variables: */

/* Not local, but not export so all files don't need setjmp.h */
static jmp_buf spim_top_level_environment; /* For ^C */
/* True once a setjmp has filled spim_top_level_environment.  Before that (while
   the -f files load in batch mode) there is no top level to return to, so
   run_error and ^C end the run instead of longjmp-ing through an unset
   jmp_buf. */
static bool top_level_environment_ready = false;

bool bare_machine = false;              /* => simulate bare machine */
bool delayed_branches = false;          /* => simulate delayed branches */
bool delayed_loads = false;             /* => simulate delayed loads */
bool accept_pseudo_instructions = true; /* => parse pseudo instructions  */
bool quiet = false;                     /* => no warning messages */
static bool assemble = false; /* => assemble, disassemble to file and exit */
/* Sentinel pointer routes initialize_world to the embedded handler;
   the SPIM_EXCEPTION_HANDLER env var or -exception_file CLI flag
   replace it with an on-disk path that gets opened with fopen.
   See include/spim-utils.h. */
char* exception_file_name = SPIM_DEFAULT_EXCEPTIONS_SENTINEL;
port message_out, console_out, console_input;
bool mapped_io = false;    /* => activate memory-mapped IO */
int spim_return_value = 0; /* Value returned when spim exits */

/* Local variables: */

/* => load standard exception handler */
static bool load_exception_handler = true;
static bool console_state_saved;

static struct termios saved_console_state;
static int program_argc;
static char** program_argv;
static bool dump_user_segments = false;
static bool dump_all_segments = false;

/* -listing FILE — write an assemble-time event trace here.
   Opened in main() when the flag is seen; observer is installed
   before any read_assembly_file() call so all label/instruction/
   data events get captured.  Closed at exit. */
static FILE* listing_file = nullptr;

static void close_listing_file(void) {
  if (listing_file != nullptr && listing_file != stderr) {
    fclose(listing_file);
    listing_file = nullptr;
  }
}

static const char* segment_name(assembler_segment segment) {
  switch (segment) {
    case ASSEMBLER_SEGMENT_TEXT:
      return "text";
    case ASSEMBLER_SEGMENT_DATA:
      return "data";
    case ASSEMBLER_SEGMENT_KERNEL_TEXT:
      return "ktext";
    case ASSEMBLER_SEGMENT_KERNEL_DATA:
      return "kdata";
    default:
      /* Never reached: the cases above list every assembler_segment, and the
       * build's -Wswitch-enum fails if a new one is added without a case. */
      fatal_error("internal error: seg_name: unknown segment %d\n",
                  (int)segment);
  }
}

static void listing_observer(const assembler_event* event) {
  if (listing_file == nullptr) return;
  switch (event->kind) {
    case ASSEMBLER_EVENT_LABEL_DEFINITION:
      fprintf(listing_file,
              "line %4d  label  %-24s defined at 0x%08x%s\n",
              event->source_line,
              event->payload.label_definition.name,
              event->address,
              event->payload.label_definition.global ? "  (global)" : "");
      break;
    case ASSEMBLER_EVENT_TEXT_INSTRUCTION: {
      char* const disassembly = instruction_to_string(event->address);
      fprintf(listing_file,
              "line %4d  text   0x%08x  %-32s  0x%08x\n",
              event->source_line,
              event->address,
              disassembly ? disassembly : "",
              event->payload.text_instruction.encoding);
      break;
    }
    case ASSEMBLER_EVENT_DATA_BYTE:
      fprintf(listing_file,
              "line %4d  data   0x%08x  byte    0x%02x\n",
              event->source_line,
              event->address,
              event->payload.data_integer.value & 0xff);
      break;
    case ASSEMBLER_EVENT_DATA_HALF:
      fprintf(listing_file,
              "line %4d  data   0x%08x  half    0x%04x\n",
              event->source_line,
              event->address,
              event->payload.data_integer.value & 0xffff);
      break;
    case ASSEMBLER_EVENT_DATA_WORD:
      fprintf(listing_file,
              "line %4d  data   0x%08x  word    0x%08x\n",
              event->source_line,
              event->address,
              (uint32_t)event->payload.data_integer.value);
      break;
    case ASSEMBLER_EVENT_DATA_DOUBLE:
      fprintf(listing_file,
              "line %4d  data   0x%08x  double  %.18g\n",
              event->source_line,
              event->address,
              event->payload.data_double.value);
      break;
    case ASSEMBLER_EVENT_DATA_STRING:
      fprintf(listing_file,
              "line %4d  data   0x%08x  string  len=%d%s\n",
              event->source_line,
              event->address,
              event->payload.data_string.length,
              event->payload.data_string.null_term ? " (+\\0)" : "");
      break;
    case ASSEMBLER_EVENT_ALIGN:
      fprintf(listing_file,
              "line %4d  align  0x%08x  +%d bytes in %s\n",
              event->source_line,
              event->address,
              event->payload.align.new_program_counter_offset,
              segment_name(event->payload.align.segment));
      break;
    case ASSEMBLER_EVENT_SEGMENT_CHANGE:
      fprintf(listing_file,
              "line %4d  seg    %s  at 0x%08x\n",
              event->source_line,
              segment_name(event->payload.segment_change.segment),
              event->address);
      break;
    case ASSEMBLER_EVENT_FORWARD_REF:
      fprintf(listing_file,
              "line %4d  fref   0x%08x  uses unresolved symbol '%s'\n",
              event->source_line,
              event->payload.forward_ref.from,
              event->payload.forward_ref.symbol);
      break;
    case ASSEMBLER_EVENT_FORWARD_RESOLVED:
      fprintf(listing_file,
              "line %4d  fres   0x%08x  patched '%s' = 0x%08x\n",
              event->source_line,
              event->payload.forward_resolved.at,
              event->payload.forward_resolved.symbol,
              (uint32_t)event->payload.forward_resolved.value);
      break;
    default:
      /* Never reached: the cases above list every assembler_event_kind, and the
       * build's -Wswitch-enum fails if a new one is added without a case. */
      fatal_error(
          "internal error: listing_observer: unknown assembler event kind %d\n",
          (int)event->kind);
  }
}

int main(int argc, char** argv) {
  /* setjmp function (the -file run below): its locals keep their
     original declarations; none is moved past or across a setjmp. */
  int i;
  bool assembly_file_loaded = false;
  bool assembly_file_attempted =
      false;                      /* -file was given (even if load failed) */
  bool world_initialized = false; /* initialize_world() called yet? */
  int last_file_index = -1;       /* argv index of the last loaded -f file */
  int print_usage_message = 0;

  console_out.file = stdout;
  message_out.file = stderr;

  /* Input comes directly (not through stdio): */
  console_input.descriptor = 0;

  if (getenv("SPIM_EXCEPTION_HANDLER") != nullptr)
    exception_file_name = getenv("SPIM_EXCEPTION_HANDLER");

  for (i = 1; i < argc; i++) {
    if (strings_equal(argv[i], "-asm") || strings_equal(argv[i], "-a")) {
      bare_machine = false;
      delayed_branches = false;
      delayed_loads = false;
    } else if (strings_equal(argv[i], "-bare") ||
               strings_equal(argv[i], "-b")) {
      bare_machine = true;
      delayed_branches = true;
      delayed_loads = true;
      quiet = true;
    } else if (strings_equal(argv[i], "-delayed_branches") ||
               strings_equal(argv[i], "-db")) {
      delayed_branches = true;
    } else if (strings_equal(argv[i], "-delayed_loads") ||
               strings_equal(argv[i], "-dl")) {
      delayed_loads = true;
    } else if (strings_equal(argv[i], "-exception") ||
               strings_equal(argv[i], "-e")) {
      load_exception_handler = true;
    } else if (strings_equal(argv[i], "-noexception") ||
               strings_equal(argv[i], "-ne")) {
      load_exception_handler = false;
    } else if (strings_equal(argv[i], "-exception_file") ||
               strings_equal(argv[i], "-ef")) {
      if (flag_value_missing(i, argc, argv))
        print_usage_message = 1;
      else {
        exception_file_name = argv[++i];
        load_exception_handler = true;
      }
    } else if (strings_equal(argv[i], "-mapped_io") ||
               strings_equal(argv[i], "-mio")) {
      mapped_io = true;
    } else if (strings_equal(argv[i], "-nomapped_io") ||
               strings_equal(argv[i], "-nmio")) {
      mapped_io = false;
    } else if (strings_equal(argv[i], "-pseudo") ||
               strings_equal(argv[i], "-p")) {
      accept_pseudo_instructions = true;
    } else if (strings_equal(argv[i], "-nopseudo") ||
               strings_equal(argv[i], "-np")) {
      accept_pseudo_instructions = false;
    } else if (strings_equal(argv[i], "-quiet") ||
               strings_equal(argv[i], "-q")) {
      quiet = true;
    } else if (strings_equal(argv[i], "-noquiet") ||
               strings_equal(argv[i], "-nq")) {
      quiet = false;
    } else if (strings_equal(argv[i], "-noexplain") ||
               strings_equal(argv[i], "-nx")) {
      explain_level = 0;
    } else if (strncmp(argv[i], "-explain=", 9) == 0 ||
               strncmp(argv[i], "-x=", 3) == 0) {
      /* -explain=N / -x=N form. N must be a single digit 0..4. */
      const char* v = strchr(argv[i], '=') + 1;
      if (v[0] >= '0' && v[0] <= '4' && v[1] == '\0') {
        explain_level = v[0] - '0';
      } else {
        fprintf(stderr, "spimulator: %s requires a level in 0..4\n", argv[i]);
        print_usage_message = 1;
      }
    } else if (strings_equal(argv[i], "-explain") ||
               strings_equal(argv[i], "-x")) {
      /* Bare -explain / -x is level 1, the view for a beginner.  An
         optional next argument sets another level: `-explain 2`. */
      if (i + 1 < argc && argv[i + 1][0] >= '0' && argv[i + 1][0] <= '4' &&
          argv[i + 1][1] == '\0') {
        explain_level = argv[i + 1][0] - '0';
        i++;
      } else {
        explain_level = 1;
      }
    } else if (strings_equal(argv[i], "-encoding") ||
               strings_equal(argv[i], "-encoding=box")) {
      explain_encoding = EXPLAIN_ENCODING_BOX;
    } else if (strings_equal(argv[i], "-encoding=decode")) {
      explain_encoding = EXPLAIN_ENCODING_DECODE;
    } else if (strings_equal(argv[i], "-encoding=off")) {
      explain_encoding = EXPLAIN_ENCODING_OFF;
    } else if (strncmp(argv[i], "-encoding=", 10) == 0) {
      fprintf(stderr,
              "spimulator: %s: -encoding takes box, decode or off\n",
              argv[i]);
      print_usage_message = 1;
    } else if (strings_equal(argv[i], "-practice") ||
               strings_equal(argv[i], "-practice=marked")) {
      explain_practice = EXPLAIN_PRACTICE_MARKED;
    } else if (strings_equal(argv[i], "-practice=unmarked")) {
      explain_practice = EXPLAIN_PRACTICE_UNMARKED;
    } else if (strncmp(argv[i], "-practice=", 10) == 0) {
      fprintf(stderr,
              "spimulator: %s: -practice takes marked or unmarked\n",
              argv[i]);
      print_usage_message = 1;
    } else if (strncmp(argv[i], "-explain-only=", 14) == 0 &&
               argv[i][14] != '\0') {
      explain_only(argv[i] + 14);
    } else if (strings_equal(argv[i], "-trap") ||
               strings_equal(argv[i], "-t")) {
      load_exception_handler = true;
    } else if (strings_equal(argv[i], "-notrap") ||
               strings_equal(argv[i], "-nt")) {
      load_exception_handler = false;
    } else if (strings_equal(argv[i], "-trap_file") ||
               strings_equal(argv[i], "-tf")) {
      if (flag_value_missing(i, argc, argv))
        print_usage_message = 1;
      else {
        exception_file_name = argv[++i];
        load_exception_handler = true;
      }
    } else if (strings_equal(argv[i], "-stext") ||
               strings_equal(argv[i], "-st")) {
      if (flag_value_missing(i, argc, argv))
        print_usage_message = 1;
      else
        initial_text_size = atoi(argv[++i]);
    } else if (strings_equal(argv[i], "-sdata") ||
               strings_equal(argv[i], "-sd")) {
      if (flag_value_missing(i, argc, argv))
        print_usage_message = 1;
      else
        initial_data_size = atoi(argv[++i]);
    } else if (strings_equal(argv[i], "-ldata") ||
               strings_equal(argv[i], "-ld")) {
      if (flag_value_missing(i, argc, argv))
        print_usage_message = 1;
      else
        initial_data_limit = (memory_address)atoi(argv[++i]);
    } else if (strings_equal(argv[i], "-sstack") ||
               strings_equal(argv[i], "-ss")) {
      if (flag_value_missing(i, argc, argv))
        print_usage_message = 1;
      else
        initial_stack_size = atoi(argv[++i]);
    } else if (strings_equal(argv[i], "-lstack") ||
               strings_equal(argv[i], "-ls")) {
      if (flag_value_missing(i, argc, argv))
        print_usage_message = 1;
      else
        initial_stack_limit = (memory_address)atoi(argv[++i]);
    } else if (strings_equal(argv[i], "-sktext") ||
               strings_equal(argv[i], "-skt")) {
      if (flag_value_missing(i, argc, argv))
        print_usage_message = 1;
      else
        initial_kernel_text_size = atoi(argv[++i]);
    } else if (strings_equal(argv[i], "-skdata") ||
               strings_equal(argv[i], "-skd")) {
      if (flag_value_missing(i, argc, argv))
        print_usage_message = 1;
      else
        initial_kernel_data_size = atoi(argv[++i]);
    } else if (strings_equal(argv[i], "-lkdata") ||
               strings_equal(argv[i], "-lkd")) {
      if (flag_value_missing(i, argc, argv))
        print_usage_message = 1;
      else
        initial_kernel_data_limit = (memory_address)atoi(argv[++i]);
    } else if (((strings_equal(argv[i], "-file") ||
                 strings_equal(argv[i], "-f")) &&
                (i + 1 < argc))
               /* Assume this argument is a program's file name and everything
                  following are arguments to the program */
               || (argv[i][0] != '-')) {
      /* Two shapes share this branch:
         - explicit `-f file.asm`: may repeat; each file accumulates
           into one symbol table the same way REPL `load` does.
         - positional bare-arg shortcut (`spim main.asm args...`):
           one-shot — the bare arg is both the file and argv[0],
           subsequent bare args become program argv. */
      bool is_explicit_file = (argv[i][0] == '-');

      /* If a file already loaded and we hit a bare arg, that bare arg
         starts the program's argv — stop parsing spim flags.  Also
         catches the single-positional-shortcut case via the break
         below (we won't return here). */
      if (!is_explicit_file && assembly_file_loaded) {
        break;
      }

      int file_index = is_explicit_file ? (i + 1) : i;

      /* Lazy-init the simulator world the first time we load a file.
         Multiple loads accumulate into the same world. */
      if (!world_initialized) {
        initialize_world(load_exception_handler ? exception_file_name : nullptr,
                         !quiet);
        world_initialized = true;
      }

      assembly_file_attempted = true;
      if (!read_assembly_file(argv[file_index])) {
        /* fopen failure (error already printed by read_assembly_file).
           Leave assembly_file_loaded false so the post-loop check
           returns non-zero. */
        break;
      }
      assembly_file_loaded = true;
      last_file_index = file_index;

      if (is_explicit_file) {
        /* Skip past the filename arg; the for-loop's i++ then advances
           to the token after it. */
        i = file_index;
        continue;
      } else {
        /* Positional shortcut: argv[file_index] is both the file and
           argv[0]; everything after is program argv. */
        program_argc = argc - file_index;
        program_argv = &argv[file_index];
        break;
      }
    } else if (strings_equal(argv[i], "-assemble")) {
      assemble = true;
    } else if (strings_equal(argv[i], "-print-ast")) {
      /* Build the AST, dump it to stderr, and skip the emit phase so
         spim doesn't commit anything to memory. */
      parser_set_print_ast(true, stderr);
      parser_set_print_ast_only(true);
    } else if (strings_equal(argv[i], "-show-expansion")) {
      /* Dump just the pseudo-op wrappers and their expansion children.
         Focused teaching view of "what does each pseudo-op become."
         Skips emit. */
      parser_set_show_expansion(true, stderr);
      parser_set_print_ast_only(true);
    } else if (strings_equal(argv[i], "-print-ast-json")) {
      /* Dump the AST as JSON.  Used by external tooling (GUI, etc.).
         Goes to stdout so the JSON can be piped to a parser; the
         "Loaded:" banner stays on stderr.  Skips emit. */
      parser_set_print_ast_json(true, stdout);
      parser_set_print_ast_only(true);
    } else if (strings_equal(argv[i], "-listing")) {
      if (i + 1 >= argc) {
        error("\n-listing requires a filename argument\n");
        print_usage_message = 1;
        continue;
      }
      const char* path = argv[++i];
      if (strings_equal(path, "-")) {
        listing_file = stderr;
      } else {
        listing_file = fopen(path, "w");
        if (listing_file == nullptr) {
          error("\nCannot open listing file '%s'\n", path);
          print_usage_message = 1;
          continue;
        }
      }
      assembler_set_observer(listing_observer);
      atexit(close_listing_file);
    } else if (strings_equal(argv[i], "-dump")) {
      dump_user_segments = true;
    } else if (strings_equal(argv[i], "-full_dump")) {
      dump_all_segments = true;
    } else {
      error("\nUnknown argument: %s (ignored)\n", argv[i]);
      print_usage_message = 1;
    }
  }

  /* Multi-`-f` path: if files loaded via explicit `-f` but no
     trailing positional args set program_argc/argv, argv[0] is the
     last loaded file by convention.  (Positional-shortcut case
     already set program_argc/argv inside the loop.) */
  if (assembly_file_loaded && program_argc == 0) {
    program_argc = argc - last_file_index;
    program_argv = &argv[last_file_index];
  }

  if (print_usage_message) {
    error(
        "Usage: spimulator [option ...] [-file] file [-file file ...] [program arguments]\n\
	-asm, -a		Extended machine (pseudo-ops, no delayed branches and loads) (default)\n\
	-bare, -b		Bare machine (no pseudo-ops, delayed branches and loads)\n\
	-delayed_branches, -db	Execute delayed branches\n\
	-delayed_loads, -dl	Execute delayed loads\n\
	-pseudo, -p		Accept pseudo-instructions (default)\n\
	-nopseudo, -np		Do not accept pseudo-instructions\n\
	-exception, -e		Load the exception handler (default); also -trap, -t\n\
	-noexception, -ne	Do not load the exception handler; also -notrap, -nt\n\
	-exception_file <file>, -ef <file>\n\
				Load <file> as the exception handler; also -trap_file, -tf\n\
	-quiet, -q		Do not print warnings\n\
	-noquiet, -nq		Print warnings (default)\n\
	-explain [N], -x [N]	Narrate every instruction (teaching mode).\n\
				Level N selects the view: 1 = each instruction beside\n\
				its C (default when N omitted), 2 = what each\n\
				instruction read and wrote, 3 = the machine's rules\n\
				and the bit-field box, 4 = level 3 with the decoder\n\
				walkthrough.  Also accepts -explain=N.\n\
	-encoding[=box|decode|off]\n\
				Show (or with off, hide) the instruction's encoding\n\
				after each step; implies at least -explain=2\n\
	-explain-only=LABELS	Narrate only the routines named (comma-separated);\n\
				summarize the rest in one line each\n\
	-practice[=unmarked]	In place of the narration, show the registers after\n\
				each step as a debugger does, with the changes\n\
				marked (or with unmarked, not marked)\n\
	-noexplain, -nx		Disable teaching mode (default)\n\
	-mapped_io, -mio	Enable memory-mapped IO\n\
	-nomapped_io, -nmio	Do not enable memory-mapped IO (default)\n\
	-stext, -st <size>	Initial text segment size, in bytes\n\
	-sdata, -sd <size>	Initial data segment size, in bytes\n\
	-sstack, -ss <size>	Initial stack segment size, in bytes\n\
	-sktext, -skt <size>	Initial kernel text segment size, in bytes\n\
	-skdata, -skd <size>	Initial kernel data segment size, in bytes\n\
	-ldata, -ld <size>	Data segment size limit, in bytes\n\
	-lstack, -ls <size>	Stack segment size limit, in bytes\n\
	-lkdata, -lkd <size>	Kernel data segment size limit, in bytes\n\
	-file <file>, -f <file>	Assembly code file; repeat to load several into one\n\
				symbol table (forward references resolve across files).\n\
				A bare argument is loaded as a file too; the arguments\n\
				after the last file are the program's arguments.\n\
	-assemble		Write assembled code to <file>.out\n\
	-listing <file>		Write assemble-time event trace to <file> (use - for stderr)\n\
	-print-ast		Parse to AST, print it to stderr, and exit without emitting any code\n\
	-print-ast-json		Parse to AST, dump JSON to stdout (for tooling), and exit\n\
	-show-expansion		Parse to AST, print just the pseudo-op wrappers + their expansion, and exit\n\
	-dump			Write user data and text segments into files\n\
	-full_dump		Write user and kernel data and text into files.\n");
  }

  if (!assembly_file_loaded) {
    /* -file was given but the file couldn't be opened: don't fall through to
       the REPL — a non-interactive pipeline would hang on stdin.  Exit with a
       non-zero shell status so a Makefile/CI can detect the failure. */
    if (assembly_file_attempted) {
      return spim_return_value != 0 ? spim_return_value : 2;
    }

    initialize_world(load_exception_handler ? exception_file_name : nullptr,
                     !quiet);
    initialize_run_stack(program_argc, program_argv);
    top_level();
  } else /* assembly_file_loaded */
  {
    /* If the assembler reported any error during parse, the program is not in
       a runnable state — refuse to run it and exit non-zero so the shell can
       tell that the build failed. */
    if (parse_errors_seen > 0) {
      return spim_return_value != 0 ? spim_return_value : 2;
    } else if (parser_get_print_ast_only()) {
      /* -print-ast: AST already dumped in parse_file; nothing was
         emitted to memory.  Exit cleanly. */
      return 0;
    } else if (assemble) {
      return write_assembled_code(program_argv[0]);
    } else if (dump_user_segments) {
      dump_data_segment(false);
      dump_text_segment(false);
    } else if (dump_all_segments) {
      dump_data_segment(true);
      dump_text_segment(true);
    } else {
      bool continuable;
      console_to_program();
      initialize_run_stack(program_argc, program_argv);
      top_level_environment_ready = true;
      if (!setjmp(spim_top_level_environment)) {
        char* undefined_labels = undefined_symbol_string();
        if (undefined_labels != nullptr) {
          write_output(message_out, "The following symbols are undefined:\n");
          write_output(message_out, "%s", undefined_labels);
          write_output(message_out, "\n");
          free(undefined_labels);
          /* Linker-equivalent failure.  Skip the run; jumping into undefined
             memory would just emit a runtime-error message and exit 0. */
          console_to_spim();
          return spim_return_value != 0 ? spim_return_value : 1;
        }
        /* Batch mode: breakpoint-hit return is meaningless here (no REPL
           to drop into); status flows out via spim_return_value. */
        (void)run_program(find_symbol_address(DEFAULT_RUN_LOCATION),
                          DEFAULT_RUN_STEPS,
                          false,
                          false,
                          &continuable);
      } else if (spim_return_value == 0) {
        /* run_error stopped the run (it printed why, e.g. a stack that cannot
           grow): exit 1, as a run-time error while loading does, unless the
           program already set its own status. */
        spim_return_value = 1;
      } else {
        /* run_error stopped the run after the program set its status. */
      }
      console_to_spim();

      /* If any runtime fault fired (address/bus/alignment/overflow/etc.) and
         the program didn't otherwise set its own exit status via exit2, lift
         the fault into a shell-visible non-zero exit code.  Convention:
         128 + ExcCode, mirroring the shell's "128 + signum" form for
         processes killed by a signal.  An explicit exit2(N) where N != 0
         takes precedence — the program said what it meant. */
      spim_return_value = program_exit_status();
    }
  }

  return (spim_return_value);
}

#ifndef HAVE_LIBEDIT
/* Read one command line from stdin, the way the line editor does: prompt
   only on a terminal, and read one byte at a time so a program the line
   runs can read the rest of stdin.  Returns the line without its newline
   (heap-allocated), or nullptr at end of input. */
static char* read_command_line(void) {
  if (isatty(STDIN_FILENO)) {
    write_output(message_out, "(spim) ");
    fflush(stdout);
  }
  size_t cap = 128;
  size_t length = 0;
  char* line = allocate_or_exit(cap);
  while (true) {
    char c;
    if (read(STDIN_FILENO, &c, 1) <= 0) {
      if (length == 0) {
        free(line);
        return nullptr;
      }
      break;
    } else if (c == '\n') {
      break;
    } else {
      if (length + 1 >= cap) {
        cap *= 2;
        char* const grown = realloc(line, cap);
        if (grown == nullptr) fatal_error("Out of memory reading a command\n");
        line = grown;
      }
      line[length++] = c;
    }
  }
  line[length] = '\0';
  return line;
}
#endif

/* Top-level read-eval-print loop for SPIM. */

[[noreturn]] static void top_level(void) {
  /* setjmp function: the locals the landing pad below reads after a
     longjmp, and that change after setjmp returns, are volatile (C23
     7.13.2.1); none is moved or made const. */
  volatile bool redo = false; /* => reexecute last command */

  (void)signal(SIGINT, control_c_seen);
  scanner_initialize(stdin);
  set_input_file_name("<standard input>");

#ifdef HAVE_LIBEDIT
  /* Persistent REPL history at ~/.spimulator_history, the same idiom gdb,
     sqlite3, and python use. atexit() catches EXIT_COMMAND's exit(0) too. */
  using_history();
  const char* home = getenv("HOME");
  if (home != nullptr) {
    snprintf(history_path,
             sizeof(history_path),
             "%s/.spimulator_history",
             home);
    read_history(history_path);
    atexit(save_history_at_exit);
  }

  /* Tab completion: dispatch to commands / suggestions based on cursor
     column. Trim the word-break set to whitespace only — the libedit
     defaults include `$` (among other punctuation), which would split
     `print $a0` so the cursor word is just the empty string after the
     `$`. That makes Tab on "print $" append the common prefix "$" to an
     empty word, producing "print $$" instead of offering the register
     names. Both variables matter: rl_completer_word_break_characters is
     what the completer consults, but libedit also falls back to / mixes
     with rl_basic_word_break_characters in some code paths. Override
     both to whitespace-only. */
  rl_attempted_completion_function = spim_completion;
  rl_completer_word_break_characters = (char*)" \t\n";
  rl_basic_word_break_characters = " \t\n";
#endif

  /* Per-iteration scratch — declared outside so the setjmp landing pad can
     unwind them if a SIGINT longjmps us out of parse_spim_command mid-line. */
  char* volatile repl_line = nullptr;
  char* volatile repl_buffer = nullptr;
  FILE* volatile repl_file = nullptr;
  volatile bool scanner_pushed = false;

  while (true) {
    top_level_environment_ready = true;
    if (setjmp(spim_top_level_environment)) {
      /* Returned via control_c_seen longjmp. Unwind any in-flight
         scanner state so the flex buffer stack doesn't grow each Ctrl-C. */
      if (scanner_pushed) {
        scanner_pop_source();
        scanner_pushed = false;
      }
      if (repl_file) {
        fclose(repl_file);
        repl_file = nullptr;
      }
      free(repl_buffer);
      repl_buffer = nullptr;
      free(repl_line);
      repl_line = nullptr;
      redo = false;
      fflush(stdout);
      fflush(stderr);
      continue;
    }

    if (!redo) {
#ifdef HAVE_LIBEDIT
      repl_line = readline("(spim) ");
#else
      repl_line = read_command_line();
#endif
      if (repl_line == nullptr) {
        /* Ctrl-D / EOF — exit cleanly. atexit handler writes history. */
        write_output(message_out, "\n");
        console_to_spim();
        exit(0);
      }
#ifdef HAVE_LIBEDIT
      if (*repl_line != '\0') add_history(repl_line);
#endif

      /* Append '\n' so flex sees TOKEN_NEWLINE exactly once per command,
         matching the stdin path. Wrap the buffer in a FILE* via fmemopen and
         reuse the existing scanner_push_source mechanism — flex sees a normal
         input source, parse_spim_command is unaware of libedit. */
      size_t length = strlen(repl_line);
      repl_buffer = malloc(length + 2);
      if (repl_buffer == nullptr) {
        free(repl_line);
        repl_line = nullptr;
        continue;
      }
      memcpy(repl_buffer, repl_line, length);
      repl_buffer[length] = '\n';
      repl_buffer[length + 1] = '\0';
      repl_file = fmemopen(repl_buffer, length + 1, "r");
      if (repl_file == nullptr) {
        free(repl_buffer);
        repl_buffer = nullptr;
        free(repl_line);
        repl_line = nullptr;
        continue;
      }
      scanner_push_source(repl_file);
      scanner_pushed = true;
    }

    redo = parse_spim_command(redo);

    if (scanner_pushed) {
      scanner_pop_source();
      scanner_pushed = false;
    }
    if (repl_file) {
      fclose(repl_file);
      repl_file = nullptr;
    }
    free(repl_buffer);
    repl_buffer = nullptr;
    free(repl_line);
    repl_line = nullptr;
    fflush(stdout);
    fflush(stderr);
  }
}

[[noreturn]] static void control_c_seen([[maybe_unused]] int argument) {
  console_to_spim();
  write_output(message_out, "\nExecution interrupted\n");
  if (!top_level_environment_ready) exit(1);
  longjmp(spim_top_level_environment, 1);
}

/* SPIM commands */

enum {
  UNKNOWN_COMMAND = 0,
  EXIT_COMMAND,
  READ_COMMAND,
  RUN_COMMAND,
  STEP_COMMAND,
  PRINT_COMMAND,
  PRINT_SYMBOL_COMMAND,
  PRINT_ALL_REGISTERS_COMMAND,
  REINITIALIZE_COMMAND,
  ASSEMBLE_COMMAND,
  REDO_COMMAND,
  NOP_COMMAND,
  HELP_COMMAND,
  CONTINUE_COMMAND,
  SET_BREAKPOINT_COMMAND,
  DELETE_BREAKPOINT_COMMAND,
  LIST_BREAKPOINT_COMMAND,
  DUMP_NATIVE_TEXT_COMMAND,
  DUMP_TEXT_COMMAND,
  DISASSEMBLY_COMMAND,
  ARGUMENTS_COMMAND,
  EXPLAIN_COMMAND,
  MORE_COMMAND,
  WATCH_COMMAND
};

/* Parse a SPIM command from the currently open file and execute it.
   If REDO is true, don't read a new command; just rexecute the
   previous one.  Return true if the command was to redo the previous
   command. */

static bool parse_spim_command(bool redo) {
  static int previous_command = NOP_COMMAND; /* Default redo */
  static int previous_token;
  const int command = redo ? previous_command : read_assembly_command();

  switch (command) {
    case EXIT_COMMAND:
      console_to_spim();
      exit(0);

    case READ_COMMAND: {
      const int token = (redo ? previous_token : read_token());

      if (!redo) flush_to_newline();
      if (token == TOKEN_STRING) {
        /* Loading a file points the scanner at it; save the command
           input around the load so the next command is read from it. */
        scanner_push_source(nullptr);
        (void)read_assembly_file((char*)scan_value.pointer);
        scanner_pop_source();
      } else
        error("Must supply a filename to read\n");
      previous_command = READ_COMMAND;
      return (0);
    }

    case RUN_COMMAND: {
      static memory_address address;
      bool continuable;

      address = (redo ? address : ((memory_address)get_optional_integer()));
      if (address == 0) address = starting_address();

      initialize_run_stack(program_argc, program_argv);
      console_to_program();
      if (address != 0) {
        char* const undefined_labels = undefined_symbol_string();
        if (undefined_labels != nullptr) {
          write_output(message_out, "The following symbols are undefined:\n");
          write_output(message_out, "%s", undefined_labels);
          write_output(message_out, "\n");
          free(undefined_labels);
        }

        if (run_program(address, DEFAULT_RUN_STEPS, false, false, &continuable))
          write_output(message_out,
                       "Breakpoint encountered at 0x%08x\n",
                       PROGRAM_COUNTER);
      }
      console_to_spim();

      previous_command = RUN_COMMAND;
      return (0);
    }

    case CONTINUE_COMMAND: {
      if (PROGRAM_COUNTER != 0) {
        bool continuable;
        console_to_program();
        if (run_program(PROGRAM_COUNTER,
                        DEFAULT_RUN_STEPS,
                        false,
                        true,
                        &continuable))
          write_output(message_out,
                       "Breakpoint encountered at 0x%08x\n",
                       PROGRAM_COUNTER);
        console_to_spim();
      }
      previous_command = CONTINUE_COMMAND;
      return (0);
    }

    case EXPLAIN_COMMAND: {
      const int token = read_token();
      if (token == TOKEN_INTEGER && scan_value.integer >= 0 &&
          scan_value.integer <= 4) {
        explain_set_level(scan_value.integer);
        flush_to_newline();
      } else if (token == TOKEN_NEWLINE) {
        explain_set_level(explain_level);
      } else {
        write_output(message_out, "explain takes a level from 0 to 4\n");
        flush_to_newline();
      }
      previous_command = NOP_COMMAND;
      return (0);
    }

    case MORE_COMMAND:
      flush_to_newline();
      explain_more();
      previous_command = NOP_COMMAND;
      return (0);

    case WATCH_COMMAND: {
      switch (read_token()) {
        case TOKEN_REGISTER:
          explain_watch(scan_value.integer, nullptr);
          flush_to_newline();
          break;
        case TOKEN_IDENTIFIER:
          explain_watch(-1, (char*)scan_value.pointer);
          flush_to_newline();
          break;
        case TOKEN_NEWLINE:
          explain_watch(-1, nullptr);
          break;
        default:
          write_output(message_out,
                       "watch takes a register ($t0) or a C variable\n");
          flush_to_newline();
          break;
      }
      previous_command = NOP_COMMAND;
      return (0);
    }

    case STEP_COMMAND: {
      static int steps;

      steps = (redo ? steps : get_optional_integer());
      const memory_address address =
          PROGRAM_COUNTER == 0 ? starting_address() : PROGRAM_COUNTER;

      if (steps == 0) steps = 1;
      if (address != 0) {
        bool continuable;
        console_to_program();
        if (run_program(address, steps, true, true, &continuable))
          write_output(message_out,
                       "Breakpoint encountered at 0x%08x\n",
                       PROGRAM_COUNTER);
        console_to_spim();
      }

      previous_command = STEP_COMMAND;
      return (0);
    }

    case PRINT_COMMAND: {
      const int token = (redo ? previous_token : read_token());
      static int location;
      /* Set true if we've already consumed TOKEN_NEWLINE while parsing a
       * base+offset suffix, so the trailing flush_to_newline doesn't gobble the
       * next command's tokens. */
      bool consumed_newline = false;

      switch (token) {
        case TOKEN_REGISTER:
          if (redo)
            location += 1;
          else
            location = scan_value.integer;
          print_register(location);
          break;
        case TOKEN_FLOATING_POINT_REGISTER:
          if (redo)
            location += 2;
          else
            location = scan_value.integer;
          print_floating_point_register(location);
          break;
        case TOKEN_INTEGER: {
          if (redo) {
            location += 4;
            print_memory((memory_address)location);
          } else {
            const int integer_value = scan_value.integer;
            /* Peek for the N($reg) base+offset form so students can inspect
             * memory using the same syntax they wrote in load/store ops. */
            const int next = read_token();
            if (next == '(') {
              const int register_token = read_token();
              const int register_number =
                  (register_token == TOKEN_REGISTER) ? scan_value.integer : -1;
              const int close =
                  (register_token == TOKEN_REGISTER) ? read_token() : 0;
              if (register_token == TOKEN_NEWLINE || close == TOKEN_NEWLINE)
                consumed_newline = true;
              if (register_number < 0 || close != ')') {
                error("expected $reg) after '(' in print N($reg) form\n");
              } else {
                location =
                    general_purpose_registers[register_number] + integer_value;
                print_memory((memory_address)location);
              }
            } else {
              /* Not the base+offset form — treat integer_value as an absolute
               * address (the standard form). */
              location = integer_value;
              print_memory((memory_address)location);
              if (next == TOKEN_NEWLINE) consumed_newline = true;
            }
          }
          break;
        }
        case TOKEN_IDENTIFIER:
          if (!print_register_from_string((char*)scan_value.pointer)) {
            if (redo)
              location += 4;
            else
              location = (int)find_symbol_address((char*)scan_value.pointer);

            if (location != 0)
              print_memory((memory_address)location);
            else
              error("Unknown label: %s\n", (char*)scan_value.pointer);
          }
          break;
        default:
          error("Print what?\n");
          break;
      }
      if (!redo && !consumed_newline) flush_to_newline();
      previous_command = PRINT_COMMAND;
      previous_token = token;
      return (0);
    }

    case PRINT_SYMBOL_COMMAND:
      print_symbols();
      if (!redo) flush_to_newline();
      previous_command = NOP_COMMAND;
      return (0);

    case PRINT_ALL_REGISTERS_COMMAND: {
      bool hex_flag = false;
      const int token = (redo ? previous_token : read_token());
      if (token == TOKEN_IDENTIFIER &&
          strings_equal((char*)scan_value.pointer, "hex"))
        hex_flag = true;
      print_all_registers(hex_flag);
      /* With no operand the token read was the newline itself; flushing
         would read on into the next line. */
      if (!redo && token != TOKEN_NEWLINE) flush_to_newline();
      previous_command = NOP_COMMAND;
      return (0);
    }

    case REINITIALIZE_COMMAND:
      flush_to_newline();
      initialize_world(load_exception_handler ? exception_file_name : nullptr,
                       !quiet);
      initialize_run_stack(program_argc, program_argv);
      write_startup_message();
      /* Drop stale Tab-completion suggestions from the prior program — the
         memory addresses they reference don't survive the reinit. */
      explain_clear_suggestions();
      previous_command = NOP_COMMAND;
      return (0);

    case ASSEMBLE_COMMAND:
      (void)parse_file();
      previous_command = ASSEMBLE_COMMAND;
      return (0);

    case REDO_COMMAND:
      return (1);

    case NOP_COMMAND:
      previous_command = NOP_COMMAND;
      return (0);

    case ARGUMENTS_COMMAND: {
      /* gdb-style `set args`: replace the args the *next* `run` (or
         reinitialize) will pass to the program.  argv[0] is preserved
         as whatever the command-line gave us, so demos that print
         their own program name still work. */
      static char** owned_argv = nullptr;
      static char** owned_strings = nullptr;
      static int owned_strings_length = 0;

      /* Stash argv[0] before freeing the prior vector — program_argv
         may point into the prior owned_argv. */
      char* const argv0 = (program_argv != nullptr && program_argc >= 1)
                              ? program_argv[0]
                              : (char*)"<repl>";

      if (owned_strings != nullptr) {
        for (int i = 0; i < owned_strings_length; i++) free(owned_strings[i]);
        free(owned_strings);
        owned_strings = nullptr;
        owned_strings_length = 0;
      }
      free(owned_argv);
      owned_argv = nullptr;

      int t;
      int cap = 0;
      while ((t = read_token()) != TOKEN_NEWLINE && t != 0) {
        char* s = nullptr;
        switch (t) {
          case TOKEN_STRING:
          case TOKEN_IDENTIFIER:
            s = strdup((char*)scan_value.pointer);
            break;
          case TOKEN_INTEGER: {
            char buffer[32];
            snprintf(buffer, sizeof(buffer), "%d", scan_value.integer);
            s = strdup(buffer);
            break;
          }
          default:
            /* Any other token is not an argument: skip it. */
            continue;
        }
        if (owned_strings_length + 1 > cap) {
          cap = cap == 0 ? 4 : cap * 2;
          owned_strings =
              reallocate_or_exit(owned_strings, (size_t)cap * sizeof(char*));
        }
        owned_strings[owned_strings_length++] = s;
      }

      owned_argv =
          allocate_or_exit((size_t)(owned_strings_length + 1) * sizeof(char*));
      owned_argv[0] = argv0;
      for (int i = 0; i < owned_strings_length; i++)
        owned_argv[1 + i] = owned_strings[i];
      program_argc = 1 + owned_strings_length;
      program_argv = owned_argv;

      previous_command = ARGUMENTS_COMMAND;
      return (0);
    }

    case HELP_COMMAND:
      if (!redo) flush_to_newline();
      write_output(message_out, "\nSPIM is a MIPS32 simulator.\n");
      write_output(message_out, "Its top-level commands are:\n");
      write_output(message_out, "exit  -- Exit the simulator\n");
      write_output(message_out, "quit  -- Exit the simulator\n");
      write_output(
          message_out,
          "read \"FILE\" -- Read FILE containing assembly code into memory\n");
      write_output(message_out, "load \"FILE\" -- Same as read\n");
      write_output(message_out,
                   "run <ADDR> -- Start the program at (optional) ADDRESS\n");
      write_output(message_out,
                   "args <ARG ...> -- Set the args the next `run` will pass "
                   "to the program;\n"
                   "                  argv[0] stays as the loaded program "
                   "path.  `args`\n"
                   "                  with no operands clears the args.\n");
      write_output(
          message_out,
          "step <N> -- Step the program for N instructions (default 1)\n");
      write_output(message_out,
                   "explain <N> -- Set the teaching mode's level (0 to 4; 0 "
                   "is off)\n");
      write_output(message_out,
                   "more -- Show the step just narrated in more detail\n");
      write_output(message_out,
                   "watch <NAME> -- Narrate only the steps that touch register "
                   "or variable NAME\n"
                   "                (no NAME: every step)\n");
      write_output(message_out,
                   "continue -- Continue program execution without stepping\n");
      write_output(message_out, "print $N -- Print register N\n");
      write_output(message_out,
                   "print $fN -- Print floating point register N\n");
      write_output(message_out,
                   "print ADDR -- Print contents of memory at ADDRESS\n");
      write_output(message_out, "print_symbols -- Print all global symbols\n");
      write_output(message_out, "print_all_regs -- Print all MIPS registers\n");
      write_output(message_out,
                   "print_all_regs hex -- Print all MIPS registers in hex\n");
      write_output(message_out,
                   "reinitialize -- Clear the memory and registers\n");
      write_output(message_out,
                   "breakpoint <ADDR> -- Set a breakpoint at address ADDR\n");
      write_output(message_out,
                   "delete <ADDR> -- Delete breakpoint at address ADDR\n");
      write_output(message_out, "list -- List all breakpoints\n");
      write_output(message_out,
                   "dump [ \"FILE\" ] -- Dump binary code to spim.dump or FILE "
                   "in network byte order\n");
      write_output(message_out,
                   "dumpnative [ \"FILE\" ] -- Dump binary code to spim.dump "
                   "or FILE in host byte order\n");
      write_output(message_out,
                   "disasm -- Print a disassembly listing of the loaded "
                   "program's text segment\n");
      write_output(message_out,
                   ". -- Rest of line is assembly instruction to execute\n");
      write_output(message_out,
                   "<cr> -- Newline reexecutes previous command\n");
      write_output(message_out, "? -- Print this message\n");

      write_output(
          message_out,
          "\nMost commands can be abbreviated to their unique prefix\n");
      write_output(message_out,
                   "e.g., ex(it), re(ad), l(oad), ru(n), s(tep), p(rint)\n\n");
      previous_command = HELP_COMMAND;
      return (0);

    case SET_BREAKPOINT_COMMAND:
    case DELETE_BREAKPOINT_COMMAND: {
      const int token = (redo ? previous_token : read_token());
      static memory_address address;

      if (!redo && token != TOKEN_NEWLINE) flush_to_newline();
      if (token == TOKEN_INTEGER)
        address = redo ? address + 4 : (memory_address)scan_value.integer;
      else if (token == TOKEN_IDENTIFIER)
        address =
            redo ? address + 4 : find_symbol_address((char*)scan_value.pointer);
      else {
        error("Must supply an address for breakpoint\n");
        return (0);
      }
      if (command == SET_BREAKPOINT_COMMAND)
        add_breakpoint(address);
      else
        delete_breakpoint(address);
      previous_command = command;

      return (0);
    }

    case LIST_BREAKPOINT_COMMAND:
      if (!redo) flush_to_newline();
      list_breakpoints();
      previous_command = LIST_BREAKPOINT_COMMAND;
      return (0);

    case DUMP_NATIVE_TEXT_COMMAND:
    case DUMP_TEXT_COMMAND: {
      const int token = (redo ? previous_token : read_token());

      char* filename = nullptr;

      if (token == TOKEN_STRING)
        filename = (char*)scan_value.pointer;
      else if (token == TOKEN_NEWLINE)
        filename = "spim.dump";
      else {
        fprintf(stderr,
                "usage: %s [ \"filename\" ]\n",
                (command == DUMP_TEXT_COMMAND ? "dump" : "dumpnative"));
        return (0);
      }

      FILE* const file = fopen(filename, "wbt");
      if (file == nullptr) {
        perror(filename);
        return (0);
      }

      user_kernel_text_segment(false);
      const memory_address dump_start =
          find_symbol_address(END_OF_TRAP_HANDLER_SYMBOL);
      const memory_address dump_end = current_text_location();

      int words = 0;
      for (memory_address address = dump_start; address < dump_end;
           address += BYTES_PER_WORD) {
        int32_t code = instruction_encode(memory_read_instruction(address));
        if (command == DUMP_TEXT_COMMAND)
          code =
              (int32_t)htonl((uint32_t)code); /* dump in network byte order */
        (void)fwrite(&code, 1, sizeof(code), file);
        words += 1;
      }

      fclose(file);
      fprintf(stderr,
              "Dumped %d words starting at 0x%08x to file %s\n",
              words,
              (unsigned int)dump_start,
              filename);

      previous_command = command;
      return (0);
    }

    case DISASSEMBLY_COMMAND:
      print_text_listing();
      if (!redo) flush_to_newline();
      previous_command = NOP_COMMAND;
      return (0);

    default:
      while (read_token() != TOKEN_NEWLINE) {
      }
      error("Unknown spim command\n");
      return (0);
  }
}

/* Read a SPIM command with the scanner and return its ennuemerated
   value. */

static int read_assembly_command(void) {
  const int token = read_token();

  if (token == TOKEN_NEWLINE) /* Blank line means redo */
    return (REDO_COMMAND);
  else if (token != TOKEN_IDENTIFIER) /* Better be a string */
    return (UNKNOWN_COMMAND);
  else if (string_prefix((char*)scan_value.pointer, "explain", 3))
    return (EXPLAIN_COMMAND);
  else if (string_prefix((char*)scan_value.pointer, "more", 1))
    return (MORE_COMMAND);
  else if (string_prefix((char*)scan_value.pointer, "watch", 1))
    return (WATCH_COMMAND);
  else if (string_prefix((char*)scan_value.pointer, "exit", 2))
    return (EXIT_COMMAND);
  else if (string_prefix((char*)scan_value.pointer, "quit", 2))
    return (EXIT_COMMAND);
  else if (string_prefix((char*)scan_value.pointer, "print", 1))
    return (PRINT_COMMAND);
  else if (string_prefix((char*)scan_value.pointer, "print_symbols", 7))
    return (PRINT_SYMBOL_COMMAND);
  else if (string_prefix((char*)scan_value.pointer, "print_all_regs", 7))
    return (PRINT_ALL_REGISTERS_COMMAND);
  else if (string_prefix((char*)scan_value.pointer, "run", 2))
    return (RUN_COMMAND);
  else if (string_prefix((char*)scan_value.pointer, "args", 2))
    return (ARGUMENTS_COMMAND);
  else if (string_prefix((char*)scan_value.pointer, "read", 2))
    return (READ_COMMAND);
  else if (string_prefix((char*)scan_value.pointer, "load", 2))
    return (READ_COMMAND);
  else if (string_prefix((char*)scan_value.pointer, "reinitialize", 6))
    return (REINITIALIZE_COMMAND);
  else if (string_prefix((char*)scan_value.pointer, "step", 1))
    return (STEP_COMMAND);
  else if (string_prefix((char*)scan_value.pointer, "help", 1))
    return (HELP_COMMAND);
  else if (string_prefix((char*)scan_value.pointer, "continue", 1))
    return (CONTINUE_COMMAND);
  else if (string_prefix((char*)scan_value.pointer, "breakpoint", 2))
    return (SET_BREAKPOINT_COMMAND);
  else if (string_prefix((char*)scan_value.pointer, "delete", 1))
    return (DELETE_BREAKPOINT_COMMAND);
  else if (string_prefix((char*)scan_value.pointer, "list", 2))
    return (LIST_BREAKPOINT_COMMAND);
  else if (string_prefix((char*)scan_value.pointer, "dumpnative", 5))
    return (DUMP_NATIVE_TEXT_COMMAND);
  else if (string_prefix((char*)scan_value.pointer, "dump", 4))
    return (DUMP_TEXT_COMMAND);
  /* Min abbreviation is "dis", not "di" — `di` is the MIPS32r2
     disable-interrupts mnemonic, which the scanner tokenizes as an
     opcode before command dispatch ever sees it. */
  else if (string_prefix((char*)scan_value.pointer, "disasm", 3))
    return (DISASSEMBLY_COMMAND);
  else if (*(char*)scan_value.pointer == '?')
    return (HELP_COMMAND);
  else if (*(char*)scan_value.pointer == '.')
    return (ASSEMBLE_COMMAND);
  else
    return (UNKNOWN_COMMAND);
}

/* Return true if STRING1 is a prefix of STRING2 at least MIN_MATCH
   characters long. */

static bool string_prefix(char* prefix, char* command, int min_match) {
  for (; *prefix == *command && *prefix != '\0'; prefix++, command++)
    min_match--;
  return (*prefix == '\0' && min_match <= 0);
}

/* Read and return an integer from the current line of input.  If the
   line doesn't contain an integer, return 0.  In either case, flush the
   rest of the line, including the newline. */

static int get_optional_integer(void) {
  const int token = read_token();

  if (token == TOKEN_INTEGER) {
    flush_to_newline();
    return (scan_value.integer);
  } else if (token == TOKEN_NEWLINE)
    return (0);
  else {
    flush_to_newline();
    return (0);
  }
}

/* Flush the rest of the input line up to and including the next newline. */

static void flush_to_newline(void) {
  while (read_token() != TOKEN_NEWLINE) {
  }
}

/* Print register number N. */

static void print_register(int register_no) {
  write_output(message_out,
               "Reg %d = 0x%08x (%d)\n",
               register_no,
               general_purpose_registers[register_no],
               general_purpose_registers[register_no]);
}

static void print_floating_point_register(int register_no) {
  if ((register_no & 1) == 0)
    write_output(message_out,
                 "FP reg %d = %g (double)\n",
                 register_no,
                 FLOATING_POINT_REGISTER_DOUBLE(register_no));
  write_output(message_out,
               "FP reg %d = %g (single)\n",
               register_no,
               FLOATING_POINT_REGISTER_SINGLE(register_no));
}

static int print_register_from_string(char* register_name) {
  char s[100];
  char* s1 = s;

  /* Conver to lower case */
  while (*register_name != '\0' && s1 - s < 100)
    *s1++ = (char)tolower(*register_name++);
  *s1 = '\0';
  /* Drop leading $ */
  if (s[0] == '$')
    s1 = s + 1;
  else
    s1 = s;

  if (strings_equal(s1, "pc"))
    write_output(message_out,
                 "PC = 0x%08x (%d)\n",
                 PROGRAM_COUNTER,
                 PROGRAM_COUNTER);
  else if (strings_equal(s1, "hi"))
    write_output(message_out,
                 "HI = 0x%08x (%d)\n",
                 MULTIPLY_DIVIDE_HIGH,
                 MULTIPLY_DIVIDE_HIGH);
  else if (strings_equal(s1, "lo"))
    write_output(message_out,
                 "LO = 0x%08x (%d)\n",
                 MULTIPLY_DIVIDE_LOW,
                 MULTIPLY_DIVIDE_LOW);
  else if (strings_equal(s1, "fpcond"))
    write_output(message_out,
                 "FCSR = 0x%08x (%d)\n",
                 floating_point_control_status_register,
                 floating_point_control_status_register);
  else if (strings_equal(s1, "cause"))
    write_output(message_out,
                 "Cause = 0x%08x (%d)\n",
                 coprocessor_0_cause,
                 coprocessor_0_cause);
  else if (strings_equal(s1, "epc"))
    write_output(message_out,
                 "EPC = 0x%08x (%d)\n",
                 coprocessor_0_exception_program_counter,
                 coprocessor_0_exception_program_counter);
  else if (strings_equal(s1, "status"))
    write_output(message_out,
                 "Status = 0x%08x (%d)\n",
                 coprocessor_0_status,
                 coprocessor_0_status);
  else if (strings_equal(s1, "badvaddr"))
    write_output(message_out,
                 "BadVAddr = 0x%08x (%d)\n",
                 coprocessor_0_bad_virtual_address,
                 coprocessor_0_bad_virtual_address);
  else
    return (0);

  return (1);
}

static void print_all_registers(bool hex_flag) {
  static string_stream stream;

  stream_clear(&stream);
  format_registers(&stream, hex_flag, hex_flag);
  write_output(message_out, "%s\n", stream_to_string(&stream));
}

static bool write_assembled_code(const char* program_name) {
  if (parse_error_occurred) {
    return (parse_error_occurred);
  }

  FILE* file = nullptr;
  {
    const unsigned long filename_length = strlen(program_name) + 5;
    char* const filename = (char*)allocate_or_exit(filename_length);
    strlcpy(filename, program_name, filename_length);
    strlcat(filename, ".out", filename_length);

    file = fopen(filename, "wt");
    if (file == nullptr) {
      perror(filename);
      free(filename);
      return (true);
    }
    free(filename);
  }

  /* dump text segment */
  user_kernel_text_segment(false);
  memory_address dump_start = find_symbol_address(END_OF_TRAP_HANDLER_SYMBOL);
  memory_address dump_end = current_text_location();

  (void)fprintf(file, ".text # 0x%x .. 0x%x\n.word ", dump_start, dump_end);
  for (memory_address address = dump_start; address < dump_end;
       address += BYTES_PER_WORD) {
    const int32_t code = instruction_encode(memory_read_instruction(address));
    /* ", " goes before each word but the first: the segment's end need not
       fall on a word, so "not the last word" can't be tested by address. */
    (void)fprintf(file, "%s0x%x", address != dump_start ? ", " : "", code);
  }
  (void)fprintf(file, "\n");

  /* dump data segment */
  user_kernel_data_segment(false);
  if (bare_machine) {
    dump_start = 0;
  } else {
    dump_start = DATA_BOTTOM;
  }
  dump_end = current_data_location();

  if (dump_end > dump_start) {
    (void)fprintf(file, ".data # 0x%x .. 0x%x\n.word ", dump_start, dump_end);
    for (memory_address address = dump_start; address < dump_end;
         address += BYTES_PER_WORD) {
      const int32_t code = memory_read_word(address);
      (void)fprintf(file, "%s0x%x", address != dump_start ? ", " : "", code);
    }
    (void)fprintf(file, "\n");
  }

  fclose(file);
  return (false);
}

/* Print an error message. */

void error(const char* format, ...) {
  va_list arguments;

  va_start(arguments, format);
  vfprintf(stderr, format, arguments);
  va_end(arguments);
}

/* Print the error message then exit. */

void fatal_error(const char* format, ...) {
  va_list arguments;
  va_start(arguments, format);
  vfprintf(stderr, format, arguments);
  va_end(arguments);
  exit(-1);
}

/* Print an error message and return to top level. */

[[noreturn]] void run_error(const char* format, ...) {
  va_list arguments;

  va_start(arguments, format);

  console_to_spim();

  vfprintf(stderr, format, arguments);
  va_end(arguments);
  if (!top_level_environment_ready) exit(1);
  longjmp(spim_top_level_environment, 1);
}

/* IO facilities: */

void write_output(port file, const char* format, ...) {
  va_list arguments;
  FILE* const f = file.file != nullptr ? file.file : stdout;
  bool restore_console_to_program = false;

  va_start(arguments, format);

  if (console_state_saved) {
    restore_console_to_program = true;
    console_to_spim();
  }

  vfprintf(f, format, arguments);
  fflush(f);
  va_end(arguments);

  if (restore_console_to_program) console_to_program();
}

/* Simulate the semantics of fgets (not gets) on Unix file.
 *
 * Returns the number of bytes consumed from the host input (NOT
 * including the NUL terminator written into `str`).  A return of
 * 0 means the host's read(2) signaled EOF before any byte was
 * read — callers use this to set $a3 / return -1 to user code.
 */

int read_input(char* string, int string_size) {
  bool restore_console_to_program = false;
  int count = 0;

  if (console_state_saved) {
    restore_console_to_program = true;
    console_to_spim();
  }

  char* pointer = string;

  while (1 < string_size) /* Reserve space for null */
  {
    char buffer[1];
    if (read((int)console_input.descriptor, buffer, 1) <=
        0) /* Not in raw mode! */
      break;

    *pointer++ = buffer[0];
    string_size -= 1;
    count += 1;

    if (buffer[0] == '\n') break;
  }

  if (0 < string_size) *pointer = '\0'; /* Null terminate input */

  if (restore_console_to_program) console_to_program();
  return count;
}

/* Scanf-style integer read for syscall 5 (read_int): skip leading
 * whitespace (spaces, tabs, CR, newlines), then parse an optional
 * sign and a run of decimal digits.  Only the token plus the single
 * byte that ends it are consumed — anything after stays in the
 * kernel's stdin buffer for the next input syscall, so piped
 * space-separated input (`echo 43 3 12 | spimulator ...`) yields one
 * int per call instead of discarding the rest of the line.
 *
 * Returns 1 and stores the value on success.  Returns 0 — the
 * caller's $a3 = 1 failure signal — on EOF, or when the next token
 * does not begin a number (non-digit garbage), so read-until-$a3
 * loops always terminate.
 *
 * The fd-level read has no pushback, so the delimiter byte after the
 * digits is consumed with the token.  For whitespace-separated input
 * that is exactly what a scanf user expects.
 */

int read_integer_input(long* value) {
  bool restore_console_to_program = false;

  if (console_state_saved) {
    restore_console_to_program = true;
    console_to_spim();
  }

  char c = '\0';
  ssize_t n;
  do {
    n = read((int)console_input.descriptor, &c, 1);
  } while (n > 0 && (c == ' ' || c == '\t' || c == '\n' || c == '\r'));

  long sign = 1;
  if (n > 0 && (c == '-' || c == '+')) {
    if (c == '-') sign = -1;
    n = read((int)console_input.descriptor, &c, 1);
  }

  bool got_digit = false;
  long v = 0;
  while (n > 0 && '0' <= c && c <= '9') {
    got_digit = true;
    v = v * 10 + (c - '0');
    n = read((int)console_input.descriptor, &c, 1);
  }

  if (restore_console_to_program) console_to_program();
  *value = got_digit ? sign * v : 0;
  return got_digit ? 1 : 0;
}

/* Give the console to the program for IO. */

static void console_to_program(void) {
  if (mapped_io && !console_state_saved) {
    tcgetattr(console_input.descriptor, &saved_console_state);
    struct termios parameters = saved_console_state;
    parameters.c_iflag &= (tcflag_t) ~(ISTRIP | INLCR | ICRNL | IGNCR | IXON |
                                       IXOFF | INPCK | BRKINT | PARMRK);

    /* Translate CR -> NL to canonicalize input. */
    parameters.c_iflag |= IGNBRK | IGNPAR | ICRNL;
    parameters.c_oflag = OPOST | ONLCR;
    parameters.c_cflag &= (tcflag_t)~PARENB;
    parameters.c_cflag |= CREAD | CS8;
    parameters.c_lflag = 0;
    parameters.c_cc[VMIN] = 1;
    parameters.c_cc[VTIME] = 1;

    tcsetattr(console_input.descriptor, TCSANOW, &parameters);
    console_state_saved = true;
  }
}

/* Return the console to SPIM. */

static void console_to_spim(void) {
  if (mapped_io && console_state_saved)
    tcsetattr(console_input.descriptor, TCSANOW, &saved_console_state);
  console_state_saved = false;
}

int console_input_available(void) {
  if (mapped_io) {
    fd_set fdset;
    struct timeval timeout = {}; /* zero timeout: poll, don't block */
    FD_ZERO(&fdset);
    FD_SET((int)console_input.descriptor, &fdset);
    return (select(sizeof(fdset) * 8, &fdset, nullptr, nullptr, &timeout));
  } else
    return (0);
}

char get_console_char(void) {
  char buffer;

  read((int)console_input.descriptor, &buffer, 1);

  if (buffer == 3) /* ^C */
    control_c_seen(0);
  return (buffer);
}

void put_console_char(char character) {
  putc(character, console_out.file);
  fflush(console_out.file);
}

static int read_token(void) {
  const int token = scanner_advance();

  if (token == TOKEN_EOF) {
    console_to_spim();
    exit(0);
  } else {
    return (token);
  }
}

/*
 * Writes the contents of the (user and optionally kernel) data segment into
 * data.asm file. If data.asm already exists, it's replaced.
 */

static void dump_data_segment(bool kernel_also) {
  static string_stream stream;
  stream_clear(&stream);

  if (kernel_also) {
    format_data_segments(&stream);
  } else {
    stream_printf(&stream, "\tDATA\n");
    format_memory(&stream, DATA_BOTTOM, data_top);
  }

  {
    FILE* const file = fopen("data.asm", "w");
    fprintf(file, "%s", stream_to_string(&stream));
    fclose(file);
  }
}

/*
 * Writes the contents of the (user and optionally kernel) text segment in
 * text.asm file. If data.asm already exists, it's replaced.
 */

static void dump_text_segment(bool kernel_also) {
  static string_stream stream;
  stream_clear(&stream);

  if (kernel_also) {
    format_instructions(&stream, TEXT_BOTTOM, text_top);
    stream_printf(&stream, "\n\tKERNEL\n");
    format_instructions(&stream, KERNEL_TEXT_BOTTOM, kernel_text_top);
  } else {
    stream_printf(&stream, "\n\tUSER TEXT SEGMENT\n");
    format_instructions(&stream, TEXT_BOTTOM, text_top);
  }

  FILE* const file = fopen("text.asm", "w");
  fprintf(file, "%s", stream_to_string(&stream));
  fclose(file);
}
