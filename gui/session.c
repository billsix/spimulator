/* One program being stepped, as a graphical front end needs it.  See
   session.h.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#include "session.h"

#include <ctype.h>
#include <errno.h>
#include <setjmp.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "assembler-event.h"
#include "data.h"
#include "explain.h"
#include "explain-source.h"
#include "instruction.h"
#include "memory.h"
#include "parser.h"
#include "run.h"
#include "spim-syscall.h"
#include "spim-utils.h"
#include "symbol-table.h"
#include "text-buffer.h"
#include "tokens.h"

/* The most instructions of startup or handler code run without showing
   them. */
constexpr int HIDDEN_STEPS_MAX = 100000;

constexpr memory_address STACK_WORDS_MAX = 96;
constexpr memory_address DATA_WORDS_MAX = 256;
constexpr memory_address WORDS_AT_AN_ADDRESS = 64;

/* The status fatal_error gives a process, C's exit(-1). */
constexpr int FATAL_STATUS = 255;

/* ------------ the state ------------ */

static bool load_handler = true;
static bool show_startup = false;
static char* handler_file = nullptr; /* null for the built-in handler */

const session_setting session_settings[SESSION_SETTING_COUNT] = {
    {.name = "bare", .value = &bare_machine},
    {.name = "delayed_branches", .value = &delayed_branches},
    {.name = "delayed_loads", .value = &delayed_loads},
    {.name = "pseudo", .value = &accept_pseudo_instructions},
    {.name = "mapped_io", .value = &mapped_io},
    {.name = "quiet", .value = &quiet},
    {.name = "handler", .value = &load_handler},
    {.name = "startup", .value = &show_startup},
};

/* What to load: the files, then the program's arguments. */
static char** loaded_files = nullptr;
static int loaded_file_count = 0;
static char** program_arguments = nullptr;
static int program_argument_count = 0;

static session_status status = SESSION_EMPTY;
static int exit_status = 0;
static session_stop stopped_at = SESSION_STOPPED_ITSELF;

static text_buffer output;
static size_t output_characters = 0;
static text_buffer messages;
static text_buffer tree;
static text_buffer listing;
/* Is the listing whole?  An error that stops the assembler leaves part of one.
 */
static bool listing_complete;

static session_step* history[SESSION_HISTORY_MAX];
static int history_count = 0;
static int viewed = -1; /* the step shown, or -1 */
static int step_number = 0;

/* The steps the last instruction recorded: more than one when a branch runs
   its delay slot. */
static session_step** recorded = nullptr;
static int recorded_count = 0;
static int recorded_capacity = 0;

static source_place* breakpoints = nullptr;
static int breakpoint_count = 0;

static session_file* program_files = nullptr;
static int program_file_count = 0;

/* A label the assembler defined, for naming the words of memory. */
typedef struct {
  memory_address address;
  int order; /* its place among the definitions */
  char* name;
  source_place place; /* the line that defines it */
} defined_label;
static defined_label* labels = nullptr;
static size_t label_count = 0;
static size_t label_capacity = 0;

/* What the program has been given to read. */
static text_buffer input;
static size_t input_read = 0;
static bool input_ended = false;

static size_t input_waiting(void) { return input.length - input_read; }

/* ------------ what the engine asks of the program over it ------------ */

/* The engine prints to these: what one action printed is taken from them
   when it is done (see guard). */
typedef struct {
  FILE* stream;
  char* bytes;
  size_t size;
} captured;
static captured captured_output;
static captured captured_messages;

/* Where run_error and fatal_error go: they do not return to the engine. */
static jmp_buf failure;

void error(const char* format, ...) {
  va_list arguments;
  va_start(arguments, format);
  vfprintf(captured_messages.stream, format, arguments);
  va_end(arguments);
}

/* setjmp's values for the two kinds of failure. */
constexpr int RUN_ERROR = 1;
constexpr int FATAL_ERROR = 2;

void fatal_error(const char* format, ...) {
  va_list arguments;
  va_start(arguments, format);
  vfprintf(captured_messages.stream, format, arguments);
  va_end(arguments);
  longjmp(failure, FATAL_ERROR);
}

void run_error(const char* format, ...) {
  va_list arguments;
  va_start(arguments, format);
  vfprintf(captured_messages.stream, format, arguments);
  va_end(arguments);
  longjmp(failure, RUN_ERROR);
}

void write_output(port file, const char* format, ...) {
  va_list arguments;
  va_start(arguments, format);
  vfprintf(file.file, format, arguments);
  va_end(arguments);
}

/* The next byte of the input, or -1 at its end. */
static int next_input_byte(void) {
  return input_waiting() > 0 ? (unsigned char)input.text[input_read++] : -1;
}

int read_input(char* string, int size) {
  int count = 0;
  while (count + 1 < size) {
    const int byte = next_input_byte();
    if (byte < 0) break;
    string[count++] = (char)byte;
    if (byte == '\n') break;
  }
  if (size > 0) string[count] = '\0';
  return count;
}

int read_integer_input(long* value) {
  int byte = next_input_byte();
  while (byte == ' ' || byte == '\t' || byte == '\n' || byte == '\r')
    byte = next_input_byte();
  const bool negative = byte == '-';
  if (byte == '-' || byte == '+') byte = next_input_byte();
  bool got_digit = false;
  unsigned long number = 0; /* unsigned: too long a number wraps */
  while (byte >= '0' && byte <= '9') {
    got_digit = true;
    number = number * 10 + (unsigned long)(byte - '0');
    byte = next_input_byte();
  }
  *value = (long)(negative ? 0 - number : number);
  return got_digit ? 1 : 0;
}

int console_input_available(void) {
  return mapped_io && (input_ended || input_waiting() > 0) ? 1 : 0;
}

char get_console_char(void) {
  const int byte = next_input_byte();
  return byte < 0 ? '\0' : (char)byte;
}

void put_console_char(char character) {
  putc(character, captured_output.stream);
}

ssize_t program_read(int descriptor, void* buffer, size_t size) {
  if (descriptor != STDIN_FILENO) return read(descriptor, buffer, size);
  const size_t count = size < input_waiting() ? size : input_waiting();
  if (count > 0) memcpy(buffer, input.text + input_read, count);
  input_read += count;
  return (ssize_t)count;
}

ssize_t program_write(int descriptor, const void* buffer, size_t size) {
  switch (descriptor) {
    case STDOUT_FILENO:
      return (ssize_t)fwrite(buffer, 1, size, captured_output.stream);
    case STDERR_FILENO:
      return (ssize_t)fwrite(buffer, 1, size, captured_messages.stream);
    default:
      return write(descriptor, buffer, size);
  }
}

int program_close(int descriptor) {
  /* The first three are the session's, not the process's. */
  const bool is_session_port =
      descriptor >= STDIN_FILENO && descriptor <= STDERR_FILENO;
  return is_session_port ? 0 : close(descriptor);
}

/* Start CAPTURE's stream. */
static void open_capture(captured* capture) {
  capture->stream = open_memstream(&capture->bytes, &capture->size);
  if (capture->stream == nullptr) {
    perror("open_memstream");
    exit(1);
  }
}

/* Move what was printed to CAPTURE to the end of BUFFER, as UTF-8.  Returns
   how many characters that was. */
static size_t take_captured(captured* capture, text_buffer* buffer) {
  /* The bytes are complete, and size is set, once the stream is closed. */
  fclose(capture->stream);
  const size_t characters =
      text_append_utf8(buffer, capture->bytes, capture->size);
  free(capture->bytes);
  open_capture(capture);
  console_out.file = captured_output.stream;
  message_out.file = captured_messages.stream;
  return characters;
}

/* Do ACTION, keep what it printed, and turn a failure in the engine into
   the state SESSION_ERROR. */
static void guard(void (*action)(void)) {
  /* Nothing here changes between setjmp and longjmp, so no local needs to
     be volatile. */
  switch (setjmp(failure)) {
    case 0:
      action();
      break;
    case RUN_ERROR:
      status = SESSION_ERROR;
      exit_status = spim_return_value != 0 ? spim_return_value : 1;
      break;
    default: /* FATAL_ERROR */
      status = SESSION_ERROR;
      exit_status = FATAL_STATUS;
      break;
  }
  /* A failure while loading leaves these set. */
  parser_set_print_ast(false, nullptr);
  parser_set_print_ast_only(false);
  assembler_set_observer(nullptr);
  output_characters += take_captured(&captured_output, &output);
  take_captured(&captured_messages, &messages);
}

/* ------------ loading ------------ */

static void free_step(session_step* step) {
  free(step->detail);
  free(step);
}

/* Forget the run. */
static void clear_run(void) {
  status = SESSION_EMPTY;
  exit_status = 0;
  text_clear(&output);
  output_characters = 0;
  text_clear(&messages);
  for (int i = 0; i < history_count; i++) free_step(history[i]);
  history_count = 0;
  viewed = -1;
  step_number = 0;
  for (int i = 0; i < program_file_count; i++) {
    for (int line = 0; line < program_files[i].line_count; line++)
      free((char*)program_files[i].lines[line].text);
    free(program_files[i].lines);
  }
  program_file_count = 0;
  text_clear(&input);
  input_read = 0;
  input_ended = false;
}

/* Name the file the assembler reads next. */
static void add_file(int file, const char* name) {
  program_files = reallocate_or_exit(
      program_files,
      (size_t)(program_file_count + 1) * sizeof(*program_files));
  program_files[program_file_count++] =
      (session_file){.file = file,
                     .name = name,
                     .startup = explain_source_is_startup(file)};
}

/* Clear the machine and assemble the files into it.  OBSERVER, when it is
   not null, hears of what the assembler does with them (and not with the
   exception handler). */
static void assemble(assembler_event_observer observer) {
  parse_errors_seen = 0;
  first_bad_exception = -1;
  exception_occurred = false;
  spim_return_value = 0;
  initialize_world(!load_handler             ? nullptr
                   : handler_file != nullptr ? handler_file
                                             : SPIM_DEFAULT_EXCEPTIONS_SENTINEL,
                   false);
  program_file_count = 0;
  for (int file = 1; file <= explain_source_current(); file++)
    add_file(file, "the exception handler");
  assembler_set_observer(observer);
  for (int i = 0; i < loaded_file_count; i++) {
    if (!read_assembly_file(loaded_files[i])) {
      parse_errors_seen++;
      return;
    }
    add_file(program_file_count + 1, loaded_files[i]);
  }
}

/* The files' lines, and the address each line's first instruction has. */
static void read_program_text(void) {
  for (int i = 0; i < program_file_count; i++) {
    session_file* const file = &program_files[i];
    int capacity = 0;
    char text[1024];
    while (explain_source_line_text(file->file,
                                    file->line_count + 1,
                                    text,
                                    sizeof text)) {
      if (file->line_count == capacity) {
        capacity = capacity == 0 ? 64 : 2 * capacity;
        file->lines =
            reallocate_or_exit(file->lines,
                               (size_t)capacity * sizeof(session_line));
      }
      const int line = file->line_count + 1;
      int first_line = 0;
      const char* const statement_text =
          explain_source_statement(file->file, line, &first_line);
      const char* const label_text = explain_source_label(file->file, line);
      char* const copy = strdup(text);
      if (copy == nullptr) fatal_error("Insufficient memory\n");
      file->lines[file->line_count++] = (session_line){
          .text = copy,
          .statement = statement_text != nullptr && first_line == line
                           ? statement_text
                           : "",
          .label = label_text != nullptr ? label_text : ""};
    }
  }
  const struct {
    memory_address bottom;
    memory_address top;
  } segments[] = {
      {.bottom = TEXT_BOTTOM, .top = text_top},
      {.bottom = KERNEL_TEXT_BOTTOM, .top = kernel_text_top},
  };
  for (size_t i = 0; i < sizeof segments / sizeof segments[0]; i++) {
    for (memory_address at = segments[i].bottom; at < segments[i].top;
         at += BYTES_PER_WORD) {
      mips_instruction* assembled = nullptr;
      if (!memory_peek_instruction(at, &assembled) || assembled == nullptr)
        continue;
      const int file = assembled->source_file;
      const int line = assembled->source_line_number;
      if (file < 1 || file > program_file_count || line < 1 ||
          line > program_files[file - 1].line_count)
        continue;
      session_line* const source = &program_files[file - 1].lines[line - 1];
      if (source->address == 0) source->address = at;
    }
  }
}

/* Keep the listing's line for EVENT, and the label it defines. */
static void observe_assembler(const assembler_event* event) {
  char* line = nullptr;
  size_t size = 0;
  FILE* const stream = open_memstream(&line, &size);
  if (stream == nullptr) fatal_error("Insufficient memory\n");
  assembler_write_event(stream, event);
  fclose(stream);
  text_append_utf8(&listing, line, size);
  free(line);
  if (event->kind != ASSEMBLER_EVENT_LABEL_DEFINITION) return;
  if (label_count == label_capacity) {
    label_capacity = label_capacity == 0 ? 64 : 2 * label_capacity;
    labels = reallocate_or_exit(labels, label_capacity * sizeof(*labels));
  }
  char* const name = strdup(event->payload.label_definition.name);
  if (name == nullptr) fatal_error("Insufficient memory\n");
  labels[label_count] = (defined_label){
      .address = event->address,
      .order = (int)label_count,
      .name = name,
      .place = {.file = explain_source_current(), .line = event->source_line}};
  label_count++;
}

/* Labels in the order of their addresses, then of their definitions. */
static int compare_labels(const void* left, const void* right) {
  const defined_label* const a = left;
  const defined_label* const b = right;
  if (a->address != b->address)
    return a->address < b->address ? -1 : 1;
  else
    return a->order - b->order;
}

/* The first label defined at ADDRESS, or null. */
static const defined_label* label_defined_at(memory_address address) {
  size_t low = 0;
  size_t high = label_count;
  while (low < high) {
    const size_t middle = low + (high - low) / 2;
    if (labels[middle].address < address)
      low = middle + 1;
    else
      high = middle;
  }
  return low < label_count && labels[low].address == address ? &labels[low]
                                                             : nullptr;
}

/* Its name, or "". */
static const char* label_at(memory_address address) {
  const defined_label* const the_label = label_defined_at(address);
  return the_label != nullptr ? the_label->name : "";
}

/* The address of the first LENGTH bytes of NAME as a label (the lowest, when
   files define their own), or 0. */
static memory_address address_of_label(const char* name, size_t length) {
  for (size_t i = 0; i < label_count; i++) {
    if (strncmp(labels[i].name, name, length) == 0 &&
        labels[i].name[length] == '\0')
      return labels[i].address;
  }
  return 0;
}

static void record_step(const step_facts* facts, void* context);

/* Assemble the files twice: for the syntax tree, then to run. */
static void load(void) {
  explain_level = 0;
  explain_record_steps(nullptr, nullptr);
  parser_set_print_ast(true, captured_messages.stream);
  parser_set_print_ast_only(true);
  assemble(nullptr);
  parser_set_print_ast(false, nullptr);
  parser_set_print_ast_only(false);
  take_captured(&captured_messages, &tree);

  assemble(observe_assembler);
  assembler_set_observer(nullptr);
  listing_complete = true;
  if (label_count > 0)
    qsort(labels, label_count, sizeof(*labels), compare_labels);
  read_program_text();

  char** const words =
      allocate_or_exit((size_t)(program_argument_count + 1) * sizeof(*words));
  words[0] = loaded_files[0];
  for (int i = 0; i < program_argument_count; i++)
    words[i + 1] = program_arguments[i];
  initialize_run_stack(program_argument_count + 1, words);
  free(words);

  char* const undefined = undefined_symbol_string();
  if (undefined != nullptr) {
    write_output(message_out,
                 "The following symbols are undefined:\n%s\n",
                 undefined);
    free(undefined);
    status = SESSION_ERROR;
    exit_status = 1;
  } else if (parse_errors_seen > 0) {
    /* The parser has printed its errors. */
    status = SESSION_ERROR;
    exit_status = 2;
  } else {
    PROGRAM_COUNTER = find_symbol_address(DEFAULT_RUN_LOCATION);
    status = SESSION_READY;
    explain_level = 1;
    explain_record_steps(record_step, nullptr);
  }
}

/* Replace the *COUNT strings in *COPIES by copies of the NEW_COUNT in
   STRINGS. */
static void copy_strings(char*** copies,
                         int* count,
                         const char* const* strings,
                         int new_count) {
  char** const kept = allocate_or_exit((size_t)(new_count + 1) * sizeof(*kept));
  for (int i = 0; i < new_count; i++) {
    const size_t size = strlen(strings[i]) + 1;
    kept[i] = memcpy(allocate_or_exit(size), strings[i], size);
  }
  kept[new_count] = nullptr;
  for (int i = 0; i < *count; i++) free((*copies)[i]);
  free(*copies);
  *copies = kept;
  *count = new_count;
}

void session_open(int file_count,
                  const char* const* files,
                  int argument_count,
                  const char* const* arguments) {
  copy_strings(&loaded_files, &loaded_file_count, files, file_count);
  copy_strings(&program_arguments,
               &program_argument_count,
               arguments,
               argument_count);
  breakpoint_count = 0;
  session_restart();
}

bool session_set(const char* name, const char* value) {
  stopped_at = SESSION_STOPPED_ITSELF;
  if (strcmp(name, "handler_file") == 0) {
    free(handler_file);
    handler_file = nullptr;
    if (value[0] != '\0') {
      const size_t size = strlen(value) + 1;
      handler_file = memcpy(allocate_or_exit(size), value, size);
    }
    return true;
  }
  for (int i = 0; i < SESSION_SETTING_COUNT; i++) {
    if (strcmp(name, session_settings[i].name) == 0) {
      *session_settings[i].value = strcmp(value, "1") == 0;
      return true;
    }
  }
  return false;
}

const char* session_handler_file(void) {
  return handler_file != nullptr ? handler_file : "";
}

void session_initialize(void) {
  open_capture(&captured_output);
  open_capture(&captured_messages);
  console_out.file = captured_output.stream;
  message_out.file = captured_messages.stream;
}

/* ------------ where the program is ------------ */

/* The instruction the program counter is at, or null. */
static const mips_instruction* next_instruction(void) {
  mips_instruction* found = nullptr;
  return memory_peek_instruction(PROGRAM_COUNTER, &found) ? found : nullptr;
}

/* The file and line INSTRUCTION came from; {0, 0} for none. */
static source_place place_of(const mips_instruction* instruction) {
  if (instruction == nullptr || instruction->source_file == 0)
    return (source_place){};
  return (source_place){.file = instruction->source_file,
                        .line = instruction->source_line_number};
}

static bool same_place(source_place a, source_place b) {
  return a.file == b.file && a.line == b.line;
}

/* The file, and the first line of the C statement that runs next. */
static source_place statement_place(void) {
  source_place place = place_of(next_instruction());
  int first_line = 0;
  (void)explain_source_statement(place.file, place.line, &first_line);
  if (first_line != 0) place.line = first_line;
  return place;
}

/* True when the next instruction is the first one of PLACE. */
static bool starts_line(source_place place) {
  mips_instruction* before = nullptr;
  if (!same_place(place_of(next_instruction()), place))
    return false;
  else if (!memory_peek_instruction(PROGRAM_COUNTER - BYTES_PER_WORD,
                                    &before) ||
           before == nullptr)
    return true;
  else
    return before->source_file != place.file ||
           before->source_line_number != place.line;
}

/* True when a breakpoint is on the line about to start. */
static bool at_breakpoint(void) {
  for (int i = 0; i < breakpoint_count; i++) {
    if (starts_line(breakpoints[i])) return true;
  }
  return false;
}

/* True when the next instruction is startup or handler code. */
static bool is_hidden(void) {
  const mips_instruction* const following = next_instruction();
  return following != nullptr &&
         explain_source_is_startup(following->source_file);
}

/* False when the next instruction reads more than there is to read. */
static bool has_input(void) {
  const mips_instruction* const following = next_instruction();
  if (input_ended || following == nullptr ||
      OPCODE(following) != TOKEN_SYSCALL_OPCODE)
    return true;
  size_t at = input_read;
  switch (general_purpose_registers[VALUE_REGISTER_0]) {
    case READ_INT_SYSCALL:
      /* The number is read after any white space, with the byte after it. */
      while (at < input.length && isspace((unsigned char)input.text[at])) at++;
      return at < input.length &&
             memchr(input.text + at, '\n', input.length - at) != nullptr;
    case READ_STRING_SYSCALL:
      if ((int64_t)input_waiting() >=
          (int64_t)general_purpose_registers[ARGUMENT_REGISTER_1] - 1)
        return true;
      [[fallthrough]];
    case READ_FLOAT_SYSCALL:
    case READ_DOUBLE_SYSCALL:
      return input_waiting() > 0 &&
             memchr(input.text + at, '\n', input_waiting()) != nullptr;
    case READ_CHARACTER_SYSCALL:
      return input_waiting() > 0;
    case READ_SYSCALL:
      return general_purpose_registers[ARGUMENT_REGISTER_0] != STDIN_FILENO ||
             input_waiting() > 0;
    default:
      return true;
  }
}

/* ------------ running ------------ */

/* True when the program can run its next instruction now. */
static bool can_run(void) {
  if (status == SESSION_NEEDS_INPUT && has_input()) {
    status = SESSION_READY;
  } else if (status == SESSION_READY && !has_input()) {
    status = SESSION_NEEDS_INPUT;
  } else {
    /* It stays as it is. */
  }
  return status == SESSION_READY;
}

/* Run one instruction, and note the status if the program ended. */
static void run_one(void) {
  if (!run_spim(PROGRAM_COUNTER, 1, false)) {
    status = SESSION_EXITED;
    exit_status = program_exit_status();
  }
}

/* Run through startup and handler code, unless it is to be shown. */
static void run_hidden(void) {
  explain_level = 0;
  for (int i = 0; i < HIDDEN_STEPS_MAX; i++) {
    if (show_startup || !is_hidden() || !can_run()) break;
    guard(run_one);
  }
  explain_level = 1;
  (void)can_run();
}

/* Run the next instruction, keep its record, and skip hidden code. */
static void advance(void) {
  recorded_count = 0;
  guard(run_one);
  for (int i = 0; i < recorded_count; i++) {
    recorded[i]->number = ++step_number;
    recorded[i]->output_length = output_characters;
    if (history_count == SESSION_HISTORY_MAX) {
      free_step(history[0]);
      memmove(history,
              history + 1,
              (SESSION_HISTORY_MAX - 1) * sizeof(history[0]));
      history_count--;
    }
    history[history_count++] = recorded[i];
  }
  viewed = history_count - 1;
  run_hidden();
}

/* Run up to STEPS instructions, until ARRIVED(START) says the program is
   where it was to stop (never, when it is null), and set stopped_at. */
static void run_until(int steps,
                      bool (*arrived)(source_place),
                      source_place start) {
  stopped_at = SESSION_STOPPED_ITSELF;
  while (stopped_at == SESSION_STOPPED_ITSELF && can_run()) {
    advance();
    steps--;
    if (at_breakpoint()) {
      stopped_at = SESSION_STOPPED_AT_BREAKPOINT;
    } else if (arrived != nullptr && arrived(start)) {
      stopped_at = SESSION_STOPPED_AT_PLACE;
    } else if (steps <= 0) {
      stopped_at = SESSION_STOPPED_AT_LIMIT;
    } else {
      /* Go on. */
    }
  }
  viewed = history_count - 1;
}

void session_step_once(void) {
  stopped_at = SESSION_STOPPED_ITSELF;
  viewed = history_count - 1;
  if (can_run()) advance();
}

static bool left_statement(source_place start) {
  return !same_place(statement_place(), start);
}

void session_run_statement(void) {
  run_until(SESSION_RUN_LIMIT, left_statement, statement_place());
  if (stopped_at == SESSION_STOPPED_AT_PLACE)
    stopped_at = SESSION_STOPPED_ITSELF;
}

void session_run_to(source_place place) {
  run_until(SESSION_RUN_LIMIT, starts_line, place);
}

void session_run(int steps) {
  run_until(steps, nullptr, (source_place){});
  if (stopped_at == SESSION_STOPPED_AT_LIMIT)
    stopped_at = SESSION_STOPPED_ITSELF;
}

/* Forget the listing and the labels it defined. */
static void clear_listing(void) {
  text_clear(&listing);
  for (size_t i = 0; i < label_count; i++) free(labels[i].name);
  label_count = 0;
}

void session_restart(void) {
  stopped_at = SESSION_STOPPED_ITSELF;
  clear_run();
  text_clear(&tree);
  clear_listing();
  if (loaded_file_count == 0) return;
  listing_complete = false;
  guard(load);
  if (!listing_complete) clear_listing();
  if (status == SESSION_READY) run_hidden();
}

void session_toggle_breakpoint(source_place place) {
  stopped_at = SESSION_STOPPED_ITSELF;
  int at = 0;
  while (at < breakpoint_count && (breakpoints[at].file < place.file ||
                                   (breakpoints[at].file == place.file &&
                                    breakpoints[at].line < place.line)))
    at++;
  source_place* const rest = breakpoints + at;
  const size_t rest_size = (size_t)(breakpoint_count - at) * sizeof(place);
  if (at < breakpoint_count && same_place(*rest, place)) {
    memmove(rest, rest + 1, rest_size - sizeof(place));
    breakpoint_count--;
  } else {
    breakpoints =
        reallocate_or_exit(breakpoints,
                           (size_t)(breakpoint_count + 1) * sizeof(place));
    if (rest_size > 0)
      memmove(breakpoints + at + 1, breakpoints + at, rest_size);
    breakpoints[at] = place;
    breakpoint_count++;
  }
}

void session_input(const char* text, size_t length) {
  stopped_at = SESSION_STOPPED_ITSELF;
  if (!input_ended) text_append(&input, text, length);
  (void)can_run();
}

void session_end_input(void) {
  stopped_at = SESSION_STOPPED_ITSELF;
  input_ended = true;
  (void)can_run();
}

/* ------------ the step records ------------ */

void session_back(void) {
  stopped_at = SESSION_STOPPED_ITSELF;
  if (viewed > 0) viewed--;
}

void session_forward(void) {
  stopped_at = SESSION_STOPPED_ITSELF;
  if (viewed < history_count - 1) viewed++;
}

void session_latest(void) {
  stopped_at = SESSION_STOPPED_ITSELF;
  viewed = history_count - 1;
}

static void copy_registers(uint32_t* registers) {
  for (int i = 0; i < GENERAL_PURPOSE_REGISTER_COUNT; i++)
    registers[i] = (uint32_t)general_purpose_registers[i];
  registers[GENERAL_PURPOSE_REGISTER_COUNT] = PROGRAM_COUNTER;
  registers[GENERAL_PURPOSE_REGISTER_COUNT + 1] =
      (uint32_t)MULTIPLY_DIVIDE_HIGH;
  registers[GENERAL_PURPOSE_REGISTER_COUNT + 2] = (uint32_t)MULTIPLY_DIVIDE_LOW;
}

static const char* text_or_empty(const char* text) {
  return text != nullptr ? text : "";
}

/* Describe the step the engine has just made. */
static void record_step(const step_facts* facts,
                        [[maybe_unused]] void* context) {
  session_step* const step = allocate_zeroed_or_exit(sizeof(session_step));
  step->facts = *facts;
  int line = 0;
  step->statement =
      text_or_empty(explain_source_statement(facts->file, facts->line, &line));
  step->heading =
      text_or_empty(explain_source_heading(facts->file, facts->line, &line));
  step->routine =
      text_or_empty(explain_source_routine(facts->file, facts->line));
  step->operands = facts->has_source ? &step->facts.source : &step->facts.real;
  step->memory_name = "";
  for (int i = 0; i < step->operands->count; i++) {
    const operand* const the_operand = &step->operands->operands[i];
    step->operand_names[i] =
        the_operand->kind == OPERAND_NUMBER
            ? ""
            : text_or_empty(explain_source_variable(facts->file,
                                                    facts->line,
                                                    the_operand->text));
    if (facts->has_source && step->memory_name[0] == '\0' &&
        (the_operand->kind == OPERAND_MEMORY ||
         the_operand->kind == OPERAND_LABEL))
      step->memory_name = step->operand_names[i];
  }
  step->encoding = (uint32_t)instruction_encode(facts->instruction);
  step->format =
      explain_field_roles(facts->instruction, step->roles, sizeof step->roles);
  step->detail =
      explain_capture(explain_write_machine_prose, facts->instruction);
  copy_registers(step->registers);

  if (recorded_count == recorded_capacity) {
    recorded_capacity = recorded_capacity == 0 ? 4 : 2 * recorded_capacity;
    recorded =
        reallocate_or_exit(recorded,
                           (size_t)recorded_capacity * sizeof(*recorded));
  }
  recorded[recorded_count++] = step;
}

const session_field* session_format_fields(explain_format format, int* count) {
  static const session_field r_fields[] = {
      {.name = "opcode", .high = 31, .low = 26},
      {.name = "rs", .high = 25, .low = 21},
      {.name = "rt", .high = 20, .low = 16},
      {.name = "rd", .high = 15, .low = 11},
      {.name = "shamt", .high = 10, .low = 6},
      {.name = "funct", .high = 5, .low = 0},
  };
  static const session_field i_fields[] = {
      {.name = "opcode", .high = 31, .low = 26},
      {.name = "rs", .high = 25, .low = 21},
      {.name = "rt", .high = 20, .low = 16},
      {.name = "immediate", .high = 15, .low = 0},
  };
  static const session_field j_fields[] = {
      {.name = "opcode", .high = 31, .low = 26},
      {.name = "target", .high = 25, .low = 0},
  };
  switch (format) {
    case EXPLAIN_FORMAT_R:
      *count = (int)(sizeof r_fields / sizeof r_fields[0]);
      return r_fields;
    case EXPLAIN_FORMAT_I:
      *count = (int)(sizeof i_fields / sizeof i_fields[0]);
      return i_fields;
    case EXPLAIN_FORMAT_J:
      *count = (int)(sizeof j_fields / sizeof j_fields[0]);
      return j_fields;
    case EXPLAIN_FORMAT_NONE:
    default:
      *count = 0;
      return nullptr;
  }
}

uint32_t session_field_value(const session_field* field, uint32_t encoding) {
  return encoding >> field->low & ((1U << (field->high - field->low + 1)) - 1);
}

const char* session_format_name(explain_format format) {
  switch (format) {
    case EXPLAIN_FORMAT_R:
      return "R";
    case EXPLAIN_FORMAT_I:
      return "I";
    case EXPLAIN_FORMAT_J:
      return "J";
    case EXPLAIN_FORMAT_NONE:
    default:
      return "NONE";
  }
}

const char* session_operand_page(const operand* the_operand,
                                 char page[static SESSION_PAGE_SIZE]) {
  switch (the_operand->kind) {
    case OPERAND_REGISTER:
      if (the_operand->register_number < 0 ||
          the_operand->register_number >= GENERAL_PURPOSE_REGISTER_COUNT)
        return "term:immediate";
      /* Programs write $zero; the engine's name for it, and the page's, is
         r0. */
      snprintf(page,
               SESSION_PAGE_SIZE,
               "reg:%s",
               the_operand->register_number == 0
                   ? "r0"
                   : explain_register_name(the_operand->register_number));
      return page;
    case OPERAND_MEMORY:
      return "term:base-offset";
    case OPERAND_LABEL:
      return "term:label";
    case OPERAND_NUMBER:
    default:
      return "term:immediate";
  }
}

const char* session_step_text(const session_step* step) {
  return step->facts.source_text[0] != '\0' ? step->facts.source_text
                                            : step->facts.real_text;
}

const char* session_step_c(const session_step* step) {
  return step->facts.source_c[0] != '\0' ? step->facts.source_c
                                         : step->facts.real_c;
}

const char* session_step_changed(const session_step* step) {
  return step->facts.ends_line ? step->facts.line_outcome : "";
}

/* ------------ what a front end shows ------------ */

void session_clear_stop(void) { stopped_at = SESSION_STOPPED_ITSELF; }

const session_state* session_get_state(void) {
  static session_state state;
  const mips_instruction* const following =
      status == SESSION_READY || status == SESSION_NEEDS_INPUT
          ? next_instruction()
          : nullptr;
  state = (session_state){
      .status = status,
      .exit_status = exit_status,
      .stopped_at = stopped_at,
      .next_address = following != nullptr ? PROGRAM_COUNTER : 0,
      .next = place_of(following),
      .step = viewed >= 0 ? history[viewed] : nullptr,
      .viewing = viewed + 1,
      .step_count = history_count,
      .output = text_of(&output),
      .messages = text_of(&messages),
      .breakpoints = breakpoints,
      .breakpoint_count = breakpoint_count,
  };
  copy_registers(state.registers);
  return &state;
}

const session_file* session_program(int* count) {
  *count = program_file_count;
  return program_files;
}

bool session_shows_file(const session_file* file) {
  return show_startup || !file->startup;
}

const char* session_tree(void) { return text_of(&tree); }

const char* session_listing(void) { return text_of(&listing); }

/* Add COUNT words from START, each named by the label defined there. */
static void add_words(session_words* words,
                      memory_address start,
                      memory_address count) {
  /* The words from START to the top of memory, where addresses end. */
  const memory_address left = (0U - start) / BYTES_PER_WORD;
  if (start != 0 && count > left) count = left;
  words->words = allocate_or_exit(((size_t)count + 1) * sizeof(*words->words));
  for (memory_address i = 0; i < count; i++) {
    const memory_address address = start + i * BYTES_PER_WORD;
    words->words[words->count++] =
        (session_word){.address = address,
                       .value = (uint32_t)explain_peek(address, BYTES_PER_WORD),
                       .name = label_at(address)};
  }
}

/* The stack: a little below $sp, up to the program's arguments. */
static void add_stack_words(session_words* words) {
  const memory_address stack =
      (memory_address)general_purpose_registers[STACK_POINTER_REGISTER] & ~3U;
  const memory_address frame =
      (memory_address)general_purpose_registers[FRAME_POINTER_REGISTER];
  if (stack < stack_bottom || stack >= STACK_TOP) return;
  const memory_address below = stack - 4 * BYTES_PER_WORD;
  const memory_address start = below > stack_bottom ? below : stack_bottom;
  const memory_address count = (STACK_TOP - start) / BYTES_PER_WORD;
  add_words(words, start, count < STACK_WORDS_MAX ? count : STACK_WORDS_MAX);
  const source_place place = place_of(next_instruction());
  const struct {
    memory_address base;
    const char* name;
  } bases[] = {{.base = frame, .name = "$fp"}, {.base = stack, .name = "$sp"}};
  for (size_t i = 0; i < words->count; i++) {
    for (size_t j = 0; j < sizeof bases / sizeof bases[0]; j++) {
      char operand_text[32];
      snprintf(operand_text,
               sizeof operand_text,
               "%d(%s)",
               (int32_t)(words->words[i].address - bases[j].base),
               bases[j].name);
      const char* const name =
          explain_source_variable(place.file, place.line, operand_text);
      if (name != nullptr) {
        words->words[i].name = name;
        break;
      }
    }
  }
}

/* The program's instructions. */
static void add_program_words(session_words* words) {
  words->words = allocate_or_exit(
      ((text_top - TEXT_BOTTOM) / BYTES_PER_WORD + 1) * sizeof(*words->words));
  for (memory_address at = TEXT_BOTTOM; at < text_top; at += BYTES_PER_WORD) {
    mips_instruction* assembled = nullptr;
    if (!memory_peek_instruction(at, &assembled) || assembled == nullptr ||
        (!show_startup && explain_source_is_startup(assembled->source_file)))
      continue;
    words->words[words->count++] =
        (session_word){.address = at,
                       .value = (uint32_t)ENCODING(assembled),
                       .name = label_at(at),
                       .text = instruction_to_string(at)};
  }
}

bool session_memory(const char* region, session_words* words) {
  *words = (session_words){};
  if (status == SESSION_EMPTY) {
    return true;
  } else if (strcmp(region, "stack") == 0) {
    add_stack_words(words);
    return true;
  } else if (strcmp(region, "data") == 0) {
    const memory_address start = DATA_BOTTOM + 0x10000;
    const memory_address end = current_data_location();
    const memory_address count =
        end > start ? (end - start + BYTES_PER_WORD - 1) / BYTES_PER_WORD : 0;
    add_words(words, start, count < DATA_WORDS_MAX ? count : DATA_WORDS_MAX);
    return true;
  } else if (strcmp(region, "program") == 0) {
    add_program_words(words);
    return true;
  } else {
    char* end = nullptr;
    errno = 0;
    const unsigned long long address = strtoull(region, &end, 16);
    if (end == region || *end != '\0' || errno != 0) return false;
    constexpr memory_address BEFORE = WORDS_AT_AN_ADDRESS / 2 * BYTES_PER_WORD;
    const memory_address middle = (memory_address)address & ~3U;
    add_words(words,
              middle > BEFORE ? middle - BEFORE : 0,
              WORDS_AT_AN_ADDRESS);
    return true;
  }
}

void session_free_words(session_words* words) {
  for (size_t i = 0; i < words->count; i++) free(words->words[i].text);
  free(words->words);
  *words = (session_words){};
}

/* ------------ where a link goes ------------ */

const session_range* session_segments(int* count) {
  /* The exception handler starts here; no program has instructions under it,
     and its bottom, the least int32_t, is nearly always a number. */
  constexpr memory_address HANDLER = KERNEL_TEXT_BOTTOM + 0x180;
  static session_range segments[5];
  segments[0] = (session_range){.low = TEXT_BOTTOM, .high = text_top};
  segments[1] = (session_range){.low = DATA_BOTTOM, .high = data_top};
  /* The same goes for the stack's last byte, the largest int32_t. */
  segments[2] =
      (session_range){.low = stack_bottom, .high = STACK_TOP - BYTES_PER_WORD};
  segments[3] = (session_range){.low = HANDLER, .high = kernel_text_top};
  segments[4] =
      (session_range){.low = KERNEL_DATA_BOTTOM, .high = kernel_data_top};
  *count = status == SESSION_EMPTY ? 0 : 5;
  return segments;
}

bool session_is_address(uint32_t value) {
  int count = 0;
  const session_range* const segments = session_segments(&count);
  for (int i = 0; i < count; i++) {
    if (value >= segments[i].low && value < segments[i].high) return true;
  }
  return false;
}

/* Take the word at ADDRESS out of REGION's words into *WORD; false when it is
   not among them. */
static bool take_word(const char* region,
                      memory_address address,
                      session_word* word) {
  session_words words;
  bool found = false;
  if (session_memory(region, &words)) {
    for (size_t i = 0; i < words.count && !found; i++) {
      if (words.words[i].address != address) continue;
      found = true;
      *word = words.words[i];
      words.words[i].text = nullptr;
    }
  }
  session_free_words(&words);
  return found;
}

session_location session_locate(memory_address address) {
  static const char* const regions[] = {"stack", "data", "program"};
  const memory_address whole = address & ~3U;
  session_location found = {.region = "an address", .word.address = whole};
  mips_instruction* instruction = nullptr;
  if (status != SESSION_EMPTY && memory_peek_instruction(whole, &instruction) &&
      instruction != nullptr &&
      (show_startup || !explain_source_is_startup(instruction->source_file)))
    found.place = place_of(instruction);
  if (found.place.file == 0 && status != SESSION_EMPTY) {
    /* No instruction: the line that defines a label of data. */
    const defined_label* const the_label = label_defined_at(address);
    if (the_label != nullptr &&
        (show_startup || !explain_source_is_startup(the_label->place.file)))
      found.place = the_label->place;
  }
  for (size_t i = 0; i < sizeof regions / sizeof regions[0]; i++) {
    if (take_word(regions[i], whole, &found.word)) {
      found.region = regions[i];
      return found;
    }
  }
  char typed[9];
  snprintf(typed, sizeof typed, "%08x", whole);
  if (!take_word(typed, whole, &found.word)) found.word.name = "";
  return found;
}

memory_address session_operand_address(const session_step* step, int index) {
  const operand* const the_operand = &step->operands->operands[index];
  switch (the_operand->kind) {
    case OPERAND_MEMORY:
      return step->facts.reads_memory || step->facts.writes_memory
                 ? step->facts.memory_address
                 : 0;
    case OPERAND_LABEL:
      return address_of_label(the_operand->text, strlen(the_operand->text));
    case OPERAND_REGISTER:
    case OPERAND_NUMBER:
    default:
      return 0;
  }
}

static bool is_word_character(char c) {
  return isalnum((unsigned char)c) || c == '_' || c == '.' || c == '$';
}

/* The register whose name, without its $, is the LENGTH bytes at NAME, or
   -1. */
static int register_named(const char* name, size_t length) {
  static const char* const others[] = {"pc", "hi", "lo"};
  for (int i = 1; i < GENERAL_PURPOSE_REGISTER_COUNT; i++) {
    const char* const known = explain_register_name(i);
    if (strlen(known) == length && strncmp(name, known, length) == 0) return i;
  }
  for (int i = 0; i < 3; i++) {
    if (length == 2 && strncmp(name, others[i], length) == 0)
      return GENERAL_PURPOSE_REGISTER_COUNT + i;
  }
  return -1;
}

/* The register that $ and the LENGTH bytes at NAME write, or -1. */
static int register_written(const char* name, size_t length) {
  if (length == 4 && strncmp(name, "zero", length) == 0) {
    return 0;
  } else if (length == 2 && strncmp(name, "r0", length) == 0) {
    return 0;
  } else if (length == 2 && strncmp(name, "s8", length) == 0) {
    return FRAME_POINTER_REGISTER; /* its other name */
  } else if (length >= 1 && length <= 2 && isdigit((unsigned char)name[0]) &&
             isdigit((unsigned char)name[length - 1])) {
    const int number =
        length == 1 ? name[0] - '0' : (name[0] - '0') * 10 + name[1] - '0';
    return number < GENERAL_PURPOSE_REGISTER_COUNT ? number : -1;
  } else {
    const int number = register_named(name, length);
    return number < GENERAL_PURPOSE_REGISTER_COUNT ? number : -1;
  }
}

/* The address that the LENGTH bytes at TEXT write in BASE, or 0 when they write
   none in the program's memory. */
static memory_address address_written(const char* text,
                                      size_t length,
                                      int base) {
  constexpr size_t DIGITS_MAX = 10;
  if (length == 0 || length > DIGITS_MAX) return 0;
  for (size_t i = 0; i < length; i++) {
    const unsigned char c = (unsigned char)text[i];
    if (base == 16 ? !isxdigit(c) : !isdigit(c)) return 0;
  }
  char digits[DIGITS_MAX + 1] = "";
  memcpy(digits, text, length);
  const unsigned long long value = strtoull(digits, nullptr, base);
  return value <= UINT32_MAX && session_is_address((uint32_t)value)
             ? (memory_address)value
             : 0;
}

/* The address that "an address" stands for in what the shown step changed:
   the value before an arrow or the one after it.  0 for none. */
static memory_address address_unwritten(const char* after_words) {
  constexpr char ARROW[] = " -> ";
  const session_step* const step = session_get_state()->step;
  if (step == nullptr) return 0;
  const step_facts* const facts = &step->facts;
  const bool is_before = strncmp(after_words, ARROW, strlen(ARROW)) == 0;
  uint32_t value = 0;
  if (facts->writes_memory)
    value = (uint32_t)(is_before ? facts->memory_before : facts->memory_after);
  else if (facts->write_count == 1)
    value = (uint32_t)(is_before ? facts->writes[0].before
                                 : facts->writes[0].after);
  else
    return 0;
  return session_is_address(value) ? value : 0;
}

/* Find the C variable named by PIECE among the shown step's operands: its
   register or its address. */
static bool find_variable(session_piece* piece) {
  const session_step* const step = session_get_state()->step;
  for (int i = 0; step != nullptr && i < step->operands->count; i++) {
    const operand* const the_operand = &step->operands->operands[i];
    const char* const name = step->operand_names[i];
    if (strlen(name) != piece->length ||
        strncmp(name, piece->text, piece->length) != 0)
      continue;
    if (the_operand->kind == OPERAND_REGISTER)
      piece->register_number = the_operand->register_number;
    else
      piece->address = session_operand_address(step, i);
    if (piece->register_number >= 0 || piece->address != 0) return true;
  }
  return false;
}

/* Say what the word PIECE is, in a text of KIND that begins at START. */
static void classify(const char* start,
                     session_text_kind kind,
                     session_piece* piece) {
  const char* const word = piece->text;
  const size_t length = piece->length;
  if (word[0] == '$') {
    piece->register_number = register_written(word + 1, length - 1);
    return;
  } else if (length > 2 && word[0] == '0' && word[1] == 'x') {
    /* In the listing an instruction's encoding is after a tab, or alone on a
       line; it may look like an address. */
    const bool is_encoding =
        kind == SESSION_TEXT_PROGRAM && word >= start + 2 &&
        (word[-1] == '\t' || strncmp(word - 2, "  ", 2) == 0) &&
        (word[-1] == '\t' || word == start + 2 || word[-3] == '\n');
    if (!is_encoding && length <= 10)
      piece->address = address_written(word + 2, length - 2, 16);
    return;
  } else if (isdigit((unsigned char)word[0])) {
    if (kind == SESSION_TEXT_STEP && (word == start || word[-1] != '-'))
      piece->address = address_written(word, length, 10);
    else if (kind == SESSION_TEXT_MESSAGE && length == 8)
      piece->address = address_written(word, length, 16);
    else
      return;
    return;
  } else if (kind == SESSION_TEXT_MESSAGE) {
    return; /* a name there may be an English word */
  } else {
    /* It is a name. */
  }
  if (kind == SESSION_TEXT_STEP) {
    if (find_variable(piece)) return;
    /* "at" is an English word more often than it is $at. */
    piece->register_number = length == 2 && strncmp(word, "at", length) == 0
                                 ? -1
                                 : register_named(word, length);
    if (piece->register_number >= 0) return;
  }
  piece->address = address_of_label(word, length);
}

bool session_next_piece(const char* start,
                        const char** text,
                        session_text_kind kind,
                        session_piece* piece) {
  constexpr char UNWRITTEN[] = "an address";
  constexpr size_t UNWRITTEN_LENGTH = sizeof UNWRITTEN - 1;
  const char* const first = *text;
  *piece = (session_piece){.text = first, .register_number = -1};
  if (*first == '\0') return false;
  const char* at = first;
  while (*at != '\0') {
    /* A word, and whether it is a link. */
    session_piece word = {.text = at, .register_number = -1};
    if (kind == SESSION_TEXT_STEP &&
        strncmp(at, UNWRITTEN, UNWRITTEN_LENGTH) == 0 &&
        !is_word_character(at[UNWRITTEN_LENGTH])) {
      word.length = UNWRITTEN_LENGTH;
      word.address = address_unwritten(at + UNWRITTEN_LENGTH);
    } else {
      while (is_word_character(at[word.length])) word.length++;
      /* A full stop ends a sentence, not a name. */
      while (word.length > 0 && at[word.length - 1] == '.') word.length--;
      if (word.length > 0) classify(start, kind, &word);
    }
    if (word.register_number >= 0 || word.address != 0) {
      if (at == first) {
        *piece = word;
        *text = at + word.length;
        return true;
      }
      break; /* it is the next piece */
    }
    at += word.length > 0 ? word.length : 1;
  }
  piece->length = (size_t)(at - first);
  *text = at;
  return true;
}
