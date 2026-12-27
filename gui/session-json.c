/* The session's commands as text, and its data as JSON.  See
   session-json.h.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#include "session-json.h"

#include <errno.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>

#include "compiler.h"
#include "session.h"
#include "spim-utils.h"

/* ------------ writing ------------ */

static void put(text_buffer* out, const char* text) {
  text_append(out, text, strlen(text));
}

void json_append_string(text_buffer* buffer, const char* text) {
  /* The engine's text is bytes; JSON's is UTF-8. */
  text_buffer valid = {};
  text_append_utf8(&valid, text, strlen(text));
  put(buffer, "\"");
  for (size_t i = 0; i < valid.length; i++) {
    const char c = valid.text[i];
    switch (c) {
      case '"':
        put(buffer, "\\\"");
        break;
      case '\\':
        put(buffer, "\\\\");
        break;
      case '\n':
        put(buffer, "\\n");
        break;
      case '\r':
        put(buffer, "\\r");
        break;
      case '\t':
        put(buffer, "\\t");
        break;
      case '\b':
        put(buffer, "\\b");
        break;
      case '\f':
        put(buffer, "\\f");
        break;
      default:
        if ((unsigned char)c < 0x20)
          text_append_format(buffer, "\\u%04x", (unsigned int)c);
        else
          text_append(buffer, &c, 1);
        break;
    }
  }
  put(buffer, "\"");
  free(valid.text);
}

/* The start of a member: NAME, after a comma unless it is the object's
   first. */
static void put_name(text_buffer* out, const char* name) {
  if (out->length > 0 && out->text[out->length - 1] != '{') put(out, ",");
  text_append_format(out, "\"%s\":", name);
}

static void put_string(text_buffer* out, const char* name, const char* value) {
  put_name(out, name);
  json_append_string(out, value);
}

static void put_integer(text_buffer* out, const char* name, int64_t value) {
  put_name(out, name);
  text_append_format(out, "%lld", (long long)value);
}

static void put_boolean(text_buffer* out, const char* name, bool value) {
  put_name(out, name);
  put(out, value ? "true" : "false");
}

/* A comma before every element of an array but the first. */
static void put_separator(text_buffer* out, size_t index) {
  if (index > 0) put(out, ",");
}

static void put_registers(text_buffer* out, const uint32_t* registers) {
  put_name(out, "registers");
  put(out, "[");
  for (size_t i = 0; i < SESSION_REGISTER_COUNT; i++) {
    put_separator(out, i);
    text_append_format(out, "%u", registers[i]);
  }
  put(out, "]");
}

static void put_memory_access(text_buffer* out, const session_step* step) {
  const step_facts* const facts = &step->facts;
  put_name(out, "memory");
  if (!facts->reads_memory && !facts->writes_memory) {
    put(out, "null");
    return;
  }
  put(out, "{");
  put_integer(out, "address", facts->memory_address);
  put_integer(out, "width", facts->memory_width);
  put_boolean(out, "wrote", facts->writes_memory);
  put_integer(out, "before", (uint32_t)facts->memory_before);
  put_integer(out, "after", (uint32_t)facts->memory_after);
  put_string(out, "name", step->memory_name);
  put(out, "}");
}

static void put_operands(text_buffer* out, const session_step* step) {
  put_name(out, "operands");
  put(out, "[");
  for (int i = 0; i < step->operands->count; i++) {
    const operand* const the_operand = &step->operands->operands[i];
    const bool is_memory = the_operand->kind == OPERAND_MEMORY;
    char page[SESSION_PAGE_SIZE];
    put_separator(out, (size_t)i);
    put(out, "{");
    put_string(out, "text", the_operand->text);
    put_string(out, "page", session_operand_page(the_operand, page));
    put_string(out, "name", step->operand_names[i]);
    put_integer(out,
                "register",
                is_memory || the_operand->kind == OPERAND_REGISTER
                    ? the_operand->register_number
                    : -1);
    put_integer(out, "offset", is_memory ? the_operand->number : 0);
    put_integer(out, "address", session_operand_address(step, i));
    put(out, "}");
  }
  put(out, "]");
}

static void put_bits(text_buffer* out, const session_step* step) {
  int count = 0;
  const session_field* const fields =
      session_format_fields(step->format, &count);
  put_name(out, "bits");
  put(out, "{");
  put_integer(out, "encoding", step->encoding);
  put_string(out, "format", session_format_name(step->format));
  put_string(out, "roles", step->roles);
  put_name(out, "fields");
  put(out, "[");
  for (int i = 0; i < count; i++) {
    put_separator(out, (size_t)i);
    put(out, "{");
    put_string(out, "name", fields[i].name);
    put_integer(out, "high", fields[i].high);
    put_integer(out, "low", fields[i].low);
    put_integer(out, "value", session_field_value(&fields[i], step->encoding));
    put(out, "}");
  }
  put(out, "]}");
}

static void put_step(text_buffer* out, const session_step* step) {
  const step_facts* const facts = &step->facts;
  put(out, "{");
  put_integer(out, "number", step->number);
  put_integer(out, "address", facts->program_counter);
  put_integer(out, "file", facts->file);
  put_integer(out, "line", facts->line);
  put_string(out, "text", session_step_text(step));
  put_string(out, "real", facts->real_text);
  put_string(out, "mnemonic", step->operands->mnemonic);
  put_integer(out, "part", facts->part);
  put_integer(out, "parts", facts->part_count);
  put_boolean(out, "pseudo", facts->from_pseudo);
  put_integer(out, "runs", facts->execution_count);
  put_string(out, "statement", step->statement);
  put_string(out, "heading", step->heading);
  put_string(out, "routine", step->routine);
  put_string(out, "c", session_step_c(step));
  put_string(out, "changed", session_step_changed(step));
  put_string(out, "real_c", facts->real_c);
  put_string(out, "real_changed", facts->real_outcome);
  put_name(out, "reads");
  put(out, "[");
  for (int i = 0; i < facts->read_count; i++) {
    put_separator(out, (size_t)i);
    text_append_format(out,
                       "{\"register\":%d,\"value\":%u}",
                       facts->reads[i].number,
                       (uint32_t)facts->reads[i].before);
  }
  put(out, "]");
  put_name(out, "writes");
  put(out, "[");
  for (int i = 0; i < facts->write_count; i++) {
    put_separator(out, (size_t)i);
    text_append_format(out,
                       "{\"register\":%d,\"before\":%u,\"after\":%u}",
                       facts->writes[i].number,
                       (uint32_t)facts->writes[i].before,
                       (uint32_t)facts->writes[i].after);
  }
  put(out, "]");
  put_memory_access(out, step);
  put_operands(out, step);
  put_integer(out, "syscall", facts->is_syscall ? facts->syscall_number : -1);
  put_integer(out,
              "exception",
              facts->raised_exception ? facts->exception_code : -1);
  put_boolean(out, "delay_slot", facts->in_delay_slot);
  put_boolean(out, "jumped", facts->transfers);
  put_bits(out, step);
  put_string(out, "detail", step->detail);
  put_registers(out, step->registers);
  put_integer(out, "output_length", (int64_t)step->output_length);
  put(out, "}");
}

static void put_state(text_buffer* out) {
  static const char* const status_names[] = {
      [SESSION_EMPTY] = "empty",
      [SESSION_READY] = "ready",
      [SESSION_NEEDS_INPUT] = "needs_input",
      [SESSION_EXITED] = "exited",
      [SESSION_ERROR] = "error",
  };
  static const char* const stop_names[] = {
      [SESSION_STOPPED_ITSELF] = "",
      [SESSION_STOPPED_AT_BREAKPOINT] = "breakpoint",
      [SESSION_STOPPED_AT_PLACE] = "place",
      [SESSION_STOPPED_AT_LIMIT] = "limit",
  };
  const session_state* const state = session_get_state();
  put(out, "{");
  put_string(out, "status", status_names[state->status]);
  put_integer(out, "exit_status", state->exit_status);
  put_name(out, "next");
  put(out, "{");
  put_integer(out, "address", state->next_address);
  put_integer(out, "file", state->next.file);
  put_integer(out, "line", state->next.line);
  put(out, "}");
  put_name(out, "step");
  if (state->step != nullptr)
    put_step(out, state->step);
  else
    put(out, "null");
  put_integer(out, "viewing", state->viewing);
  put_integer(out, "steps", state->step_count);
  put_string(out, "output", state->output);
  put_string(out, "messages", state->messages);
  put_registers(out, state->registers);
  put_name(out, "breakpoints");
  put(out, "[");
  for (int i = 0; i < state->breakpoint_count; i++) {
    put_separator(out, (size_t)i);
    text_append_format(out,
                       "[%d,%d]",
                       state->breakpoints[i].file,
                       state->breakpoints[i].line);
  }
  put(out, "]");
  put_string(out, "stopped_at", stop_names[state->stopped_at]);
  int segment_count = 0;
  const session_range* const segments = session_segments(&segment_count);
  put_name(out, "segments");
  put(out, "[");
  for (int i = 0; i < segment_count; i++) {
    put_separator(out, (size_t)i);
    text_append_format(out, "[%u,%u]", segments[i].low, segments[i].high);
  }
  put(out, "]");
  put(out, "}");
}

static void put_settings(text_buffer* out) {
  put(out, "{");
  for (int i = 0; i < SESSION_SETTING_COUNT; i++)
    put_boolean(out, session_settings[i].name, *session_settings[i].value);
  put_string(out, "handler_file", session_handler_file());
  put(out, "}");
}

static void put_program(text_buffer* out) {
  int count = 0;
  const session_file* const files = session_program(&count);
  put(out, "{\"files\":[");
  size_t shown = 0;
  for (int i = 0; i < count; i++) {
    const session_file* const file = &files[i];
    if (!session_shows_file(file)) continue;
    put_separator(out, shown++);
    put(out, "{");
    put_integer(out, "file", file->file);
    put_string(out, "name", file->name);
    put_boolean(out, "startup", file->startup);
    put_name(out, "lines");
    put(out, "[");
    for (int line = 0; line < file->line_count; line++) {
      put_separator(out, (size_t)line);
      put(out, "{");
      put_integer(out, "line", line + 1);
      put_string(out, "text", file->lines[line].text);
      put_integer(out, "address", file->lines[line].address);
      put_string(out, "statement", file->lines[line].statement);
      put_string(out, "label", file->lines[line].label);
      put(out, "}");
    }
    put(out, "]}");
  }
  put(out, "]}");
}

static bool put_memory(text_buffer* out, const char* region) {
  session_words words;
  if (!session_memory(region, &words)) return false;
  put(out, "{");
  put_string(out, "region", region);
  put_name(out, "rows");
  put(out, "[");
  for (size_t i = 0; i < words.count; i++) {
    const session_word* const word = &words.words[i];
    put_separator(out, i);
    put(out, "{");
    put_integer(out, "address", word->address);
    put_integer(out, "value", word->value);
    put_string(out, "name", word->name);
    put_string(out, "text", word->text != nullptr ? word->text : "");
    put(out, "}");
  }
  put(out, "]}");
  session_free_words(&words);
  return true;
}

static bool put_location(text_buffer* out, const char* typed) {
  char* end = nullptr;
  errno = 0;
  const unsigned long long address = strtoull(typed, &end, 16);
  if (end == typed || *end != '\0' || errno != 0) return false;
  const session_location location = session_locate((memory_address)address);
  put(out, "{");
  put_integer(out, "address", location.word.address);
  put_string(out, "region", location.region);
  put_integer(out, "value", location.word.value);
  put_string(out, "name", location.word.name);
  put_string(out,
             "text",
             location.word.text != nullptr ? location.word.text : "");
  put_integer(out, "file", location.place.file);
  put_integer(out, "line", location.place.line);
  put(out, "}");
  free(location.word.text);
  return true;
}

/* The pieces of TEXT, which KIND_NAME says the kind of. */
static bool put_pieces(text_buffer* out,
                       const char* kind_name,
                       const char* text) {
  static const char* const kind_names[] = {
      [SESSION_TEXT_STEP] = "step",
      [SESSION_TEXT_PROGRAM] = "program",
      [SESSION_TEXT_MESSAGE] = "message",
  };
  constexpr size_t KIND_COUNT = sizeof kind_names / sizeof kind_names[0];
  size_t kind = 0;
  while (kind < KIND_COUNT && strcmp(kind_name, kind_names[kind]) != 0) kind++;
  if (kind == KIND_COUNT) return false;
  put(out, "{\"pieces\":[");
  const char* rest = text;
  session_piece piece;
  for (size_t i = 0;
       session_next_piece(text, &rest, (session_text_kind)kind, &piece);
       i++) {
    char* const copy = strndup(piece.text, piece.length);
    if (copy == nullptr) fatal_error("Insufficient memory\n");
    put_separator(out, i);
    put(out, "{");
    put_string(out, "text", copy);
    put_integer(out, "register", piece.register_number);
    put_integer(out, "address", piece.address);
    put(out, "}");
    free(copy);
  }
  put(out, "]}");
  return true;
}

/* ------------ reading ------------ */

/* Set *VALUE to the decimal number TEXT is; false when it is none. */
static bool read_number(const char* text, int* value) {
  char* end = nullptr;
  errno = 0;
  const long number = strtol(text, &end, 10);
  if (end == text || *end != '\0' || errno != 0 || number < INT_MIN ||
      number > INT_MAX)
    return false;
  *value = (int)number;
  return true;
}

/* The place two words name; false when they are not numbers. */
static bool read_place(char* const* words, source_place* place) {
  return read_number(words[0], &place->file) &&
         read_number(words[1], &place->line);
}

/* A command that is one word, and what it does. */
typedef struct {
  const char* name;
  void (*action)(void);
} plain_command;

static const plain_command plain_commands[] = {
    {.name = "restart", .action = session_restart},
    {.name = "step", .action = session_step_once},
    {.name = "statement", .action = session_run_statement},
    {.name = "back", .action = session_back},
    {.name = "forward", .action = session_forward},
    {.name = "latest", .action = session_latest},
    {.name = "end_input", .action = session_end_input},
};

/* The C that `compile` compiled last, for `c_lines`. */
static text_buffer compiled_source;

/* compile FILE.c OUT.asm [-- ARGUMENT ...] */
static bool compile(char* const* words, int count, text_buffer* answer) {
  if (count < 3) return false;
  text_clear(&compiled_source);
  if (!read_file(words[1], &compiled_source)) return false;
  text_buffer message = {};
  int line = 0;
  if (compile_spimc(words[1], words[2], &message, &line)) {
    const int before = count > 3 && strcmp(words[3], "--") == 0 ? 4 : 3;
    open_with_shared_files(words[2],
                           count - before,
                           (const char* const*)words + before);
    put_state(answer);
  } else {
    put(answer, "{");
    put_integer(answer, "line", line);
    put_string(answer, "message", text_of(&message));
    put(answer, "}");
  }
  free(message.text);
  return true;
}

/* The statements of the program's last file, which is the compiled one. */
static void put_c_lines(text_buffer* answer) {
  int count = 0;
  const session_file* const files = session_program(&count);
  put(answer, "[");
  if (count > 0) {
    const session_file* const file = &files[count - 1];
    int* const c_lines = find_c_lines(text_of(&compiled_source), file);
    size_t written = 0;
    for (int i = 0; i < file->line_count; i++) {
      if (file->lines[i].statement[0] == '\0') continue;
      put_separator(answer, written++);
      text_append_format(answer, "[%d,%d,", i + 1, c_lines[i]);
      json_append_string(answer, file->lines[i].statement);
      put(answer, "]");
    }
    free(c_lines);
  }
  put(answer, "]");
}

/* Do the command in the COUNT words WORDS, or return false. */
static bool run_command(char* const* words, int count, text_buffer* answer) {
  const char* const name = words[0];
  source_place place = {};
  int steps = 0;
  if (count == 1) {
    for (size_t i = 0; i < sizeof plain_commands / sizeof plain_commands[0];
         i++) {
      if (strcmp(name, plain_commands[i].name) == 0) {
        plain_commands[i].action();
        put_state(answer);
        return true;
      }
    }
  }
  if (strcmp(name, "compile") == 0) {
    return compile(words, count, answer);
  } else if (count == 1 && strcmp(name, "c_lines") == 0) {
    put_c_lines(answer);
    return true;
  } else if (strcmp(name, "open") == 0) {
    int files = 0;
    while (files < count - 1 && strcmp(words[1 + files], "--") != 0) files++;
    const int arguments = files < count - 1 ? count - 2 - files : 0;
    session_open(files,
                 (const char* const*)words + 1,
                 arguments,
                 (const char* const*)words + 2 + files);
    put_state(answer);
    return true;
  } else if (count == 3 && strcmp(name, "set") == 0) {
    if (!session_set(words[1], words[2])) return false;
    put_state(answer);
    return true;
  } else if (count == 2 && strcmp(name, "run") == 0) {
    if (!read_number(words[1], &steps)) return false;
    session_run(steps);
    put_state(answer);
    return true;
  } else if (count == 3 && strcmp(name, "run_to") == 0) {
    if (!read_place(words + 1, &place)) return false;
    session_run_to(place);
    put_state(answer);
    return true;
  } else if (count == 3 && strcmp(name, "break") == 0) {
    if (!read_place(words + 1, &place)) return false;
    session_toggle_breakpoint(place);
    put_state(answer);
    return true;
  } else if (count == 2 && strcmp(name, "memory") == 0) {
    return put_memory(answer, words[1]);
  } else if (count == 2 && strcmp(name, "locate") == 0) {
    return put_location(answer, words[1]);
  } else if (count == 1 && strcmp(name, "program") == 0) {
    put_program(answer);
    return true;
  } else if (count == 1 && strcmp(name, "assembly") == 0) {
    put(answer, "{");
    put_string(answer, "tree", session_tree());
    put_string(answer, "listing", session_listing());
    put(answer, "}");
    return true;
  } else if (count == 1 && strcmp(name, "state") == 0) {
    session_clear_stop();
    put_state(answer);
    return true;
  } else if (count == 1 && strcmp(name, "settings") == 0) {
    put_settings(answer);
    return true;
  } else {
    return false;
  }
}

bool session_command(const char* line, text_buffer* answer) {
  constexpr char INPUT[] = "input";
  constexpr size_t INPUT_LENGTH = sizeof(INPUT) - 1;
  /* The text to type may have tabs in it, so it is not cut into words. */
  if (strncmp(line, INPUT, INPUT_LENGTH) == 0 &&
      (line[INPUT_LENGTH] == '\t' || line[INPUT_LENGTH] == '\0')) {
    const char* const text =
        line + INPUT_LENGTH + (line[INPUT_LENGTH] == '\t' ? 1 : 0);
    text_buffer typed = {};
    text_append(&typed, text, strlen(text));
    text_append(&typed, "\n", 1);
    session_input(typed.text, typed.length);
    free(typed.text);
    put_state(answer);
    return true;
  }
  /* Nor is the text to find links in: links KIND TEXT. */
  constexpr char LINKS[] = "links\t";
  if (strncmp(line, LINKS, strlen(LINKS)) == 0) {
    const char* const kind = line + strlen(LINKS);
    const size_t length = strcspn(kind, "\t");
    char name[16] = "";
    if (kind[length] == '\0' || length >= sizeof name) return false;
    memcpy(name, kind, length);
    return put_pieces(answer, name, kind + length + 1);
  }
  const size_t size = strlen(line) + 1;
  char* const copy = memcpy(allocate_or_exit(size), line, size);
  char** words = nullptr;
  int count = 0;
  char* rest = copy;
  while (rest != nullptr) {
    words = reallocate_or_exit(words, (size_t)(count + 1) * sizeof(*words));
    words[count++] = strsep(&rest, "\t");
  }
  const bool done = run_command(words, count, answer);
  free(words);
  free(copy);
  return done;
}
