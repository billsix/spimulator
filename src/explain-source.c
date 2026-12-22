/* Teaching mode: what the narration reads from an assembly file's text.
   See include/explain-source.h.

   Each registered file is scanned once, line by line.  A line is blank, a
   full-line comment, or code; code may define labels and may hold an
   instruction (anything that is not a directive).  The scan keeps, for
   each line, the heading, bracket statement, label and routine an
   instruction on that line would have, and it collects the rows of every
   SYMBOL TABLE block: a routine's (`SYMBOL TABLE (routine: NAME`) and the
   file-scope data's (`SYMBOL TABLE (global)`).
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "spim.h"
#include "spim-utils.h"
#include "explain-source.h"

/* What an instruction on one source line belongs to.  The strings are
   owned by the file record; null means none. */
typedef struct {
  const char* heading;
  int heading_line;
  /* The bracket the instruction is in: the line of its `-.`, 0 for none.
     That line's record holds the statement. */
  int statement_line;
  const char* statement;
  const char* label;
  const char* routine;
  const char* text; /* the line, in the file record's copy; not terminated */
  size_t text_length;
} line_record;

/* One row of a SYMBOL TABLE block: in ROUTINE, the storage written
   LOCATION (spaces removed) holds the C variable NAME. */
typedef struct symbol_row {
  char* routine;
  char* location;
  char* name;
  struct symbol_row* next;
} symbol_row;

/* A string the file record owns, linked so the record can free it. */
typedef struct owned_string {
  struct owned_string* next;
  char text[];
} owned_string;

typedef struct {
  bool startup;
  int line_count;
  line_record* lines; /* indexed by line number - 1 */
  symbol_row* rows;
  owned_string* strings;
} source_file;

/* The routine the rows of a `SYMBOL TABLE (global)` block belong to: the
   file-scope data, named in every routine.  No label has parentheses, so
   it is never a routine's name. */
static const char GLOBAL_TABLE[] = "(global)";

static source_file* files = nullptr;
static int file_count = 0;
static bool registering_startup = false;

static void free_file(source_file* file) {
  free(file->lines);
  while (file->rows != nullptr) {
    symbol_row* const row = file->rows;
    file->rows = row->next;
    free(row);
  }
  while (file->strings != nullptr) {
    owned_string* const string = file->strings;
    file->strings = string->next;
    free(string);
  }
}

void explain_source_reset(void) {
  for (int i = 0; i < file_count; i++) free_file(&files[i]);
  free(files);
  files = nullptr;
  file_count = 0;
}

void explain_source_set_startup(bool startup) { registering_startup = startup; }

int explain_source_current(void) { return file_count; }

/* A copy of the LENGTH bytes at TEXT that FILE owns. */
static char* keep_string(source_file* file, const char* text, size_t length) {
  owned_string* const string =
      allocate_or_exit(sizeof(owned_string) + length + 1);
  memcpy(string->text, text, length);
  string->text[length] = '\0';
  string->next = file->strings;
  file->strings = string;
  return string->text;
}

/* A copy FILE owns of the FIRST_LENGTH bytes at FIRST, a space, and the
   SECOND_LENGTH bytes at SECOND. */
static char* keep_joined(source_file* file,
                         const char* first,
                         size_t first_length,
                         const char* second,
                         size_t second_length) {
  const size_t length = first_length + 1 + second_length;
  owned_string* const string =
      allocate_or_exit(sizeof(owned_string) + length + 1);
  memcpy(string->text, first, first_length);
  string->text[first_length] = ' ';
  memcpy(string->text + first_length + 1, second, second_length);
  string->text[length] = '\0';
  string->next = file->strings;
  file->strings = string;
  return string->text;
}

static const char* skip_spaces(const char* text, const char* end) {
  while (text < end && (*text == ' ' || *text == '\t' || *text == '\r')) text++;
  return text;
}

static bool is_name_character(char c) {
  return isalnum((unsigned char)c) || c == '_' || c == '.' || c == '$';
}

/* The end of the name that starts at TEXT. */
static const char* name_end(const char* text, const char* end) {
  while (text < end && is_name_character(*text)) text++;
  return text;
}

/* True when the names kept in NAMES (COUNT of them) include the LENGTH
   bytes at NAME. */
static bool names_include(char* const* names,
                          int count,
                          const char* name,
                          size_t length) {
  for (int i = 0; i < count; i++) {
    if (strlen(names[i]) == length && strncmp(names[i], name, length) == 0)
      return true;
  }
  return false;
}

/* The text of a full-line comment without its marker and decoration: the
   leading `#`s, spaces and dashes, and the trailing spaces and dashes.
   Sets *LENGTH; the result points into the line. */
static const char* comment_body(const char* line,
                                const char* end,
                                size_t* length) {
  const char* start = line;
  while (start < end && (*start == '#' || *start == ' ' || *start == '\t' ||
                         *start == '-' || *start == '\r'))
    start++;
  while (end > start && (end[-1] == ' ' || end[-1] == '\t' || end[-1] == '-' ||
                         end[-1] == '\r'))
    end--;
  *length = (size_t)(end - start);
  return start;
}

/* One `|`-separated field of a table row, trimmed.  FIELD counts from 0.
   Sets *LENGTH to 0 when the row has no such field. */
static const char* table_field(const char* line,
                               const char* end,
                               int field,
                               size_t* length) {
  const char* start = line;
  for (int i = 0; i < field; i++) {
    const char* const bar = memchr(start, '|', (size_t)(end - start));
    if (bar == nullptr) {
      *length = 0;
      return end;
    }
    start = bar + 1;
  }
  const char* stop = memchr(start, '|', (size_t)(end - start));
  if (stop == nullptr) stop = end;
  while (start < stop && (*start == ' ' || *start == '\t' || *start == '#'))
    start++;
  while (stop > start &&
         (stop[-1] == ' ' || stop[-1] == '\t' || stop[-1] == '\r'))
    stop--;
  *length = (size_t)(stop - start);
  return start;
}

/* Add the SYMBOL TABLE row on the comment line [LINE, END) to FILE, for
   the routine ROUTINE.  A header row, a rule, and a row whose variable
   lives only in a register (its location is a dash) add nothing. */
static void add_symbol_row(source_file* file,
                           const char* routine,
                           const char* line,
                           const char* end) {
  size_t name_length = 0;
  const char* const name = table_field(line, end, 0, &name_length);
  size_t location_length = 0;
  const char* const location = table_field(line, end, 1, &location_length);
  const bool is_header = name_length == strlen("C variable") &&
                         strncmp(name, "C variable", name_length) == 0;
  /* A location that starts with a digit, a sign, a parenthesis or a name
     character is storage; an em dash or a hyphen alone is "none". */
  const bool has_location =
      location_length > 0 &&
      (is_name_character(location[0]) || location[0] == '(' ||
       (location[0] == '-' && location_length > 1));
  if (name_length == 0 || is_header || !has_location) return;

  symbol_row* const row = allocate_or_exit(sizeof(symbol_row));
  row->routine = keep_string(file, routine, strlen(routine));
  row->name = keep_string(file, name, name_length);
  char* const compact = keep_string(file, location, location_length);
  size_t kept = 0;
  for (size_t i = 0; i < location_length; i++) {
    if (location[i] != ' ' && location[i] != '\t')
      compact[kept++] = location[i];
  }
  /* `buf (.data)` is the label buf, the operand a load or store writes. */
  static constexpr char DATA_SUFFIX[] = "(.data)";
  const size_t suffix_length = sizeof(DATA_SUFFIX) - 1;
  if (kept > suffix_length &&
      memcmp(compact + kept - suffix_length, DATA_SUFFIX, suffix_length) == 0)
    kept -= suffix_length;
  compact[kept] = '\0';
  row->location = compact;
  row->next = file->rows;
  file->rows = row;
}

/* Where the `#` comment that follows the code at [TEXT, END) starts,
   just past the `#`; null when the line has none.  A `#` inside a quoted
   character or string is not a comment. */
static const char* trailing_comment(const char* text, const char* end) {
  char quote = 0;
  for (const char* c = text; c < end; c++) {
    if (quote != 0) {
      if (*c == '\\' && c + 1 < end)
        c++;
      else if (*c == quote)
        quote = 0;
      else {
        /* Inside the quotes. */
      }
    } else if (*c == '\'' || *c == '"') {
      quote = *c;
    } else if (*c == '#') {
      return c + 1;
    } else {
      /* Code. */
    }
  }
  return nullptr;
}

/* How many more `(` than `)` the LENGTH bytes at TEXT hold, outside
   quotes. */
static int open_parentheses(const char* text, size_t length) {
  int depth = 0;
  char quote = 0;
  const char* const end = text + length;
  for (const char* c = text; c < end; c++) {
    if (quote != 0) {
      if (*c == '\\' && c + 1 < end)
        c++;
      else if (*c == quote)
        quote = 0;
      else {
        /* Inside the quotes. */
      }
    } else if (*c == '\'' || *c == '"') {
      quote = *c;
    } else if (*c == '(') {
      depth++;
    } else if (*c == ')') {
      depth--;
    } else {
      /* Another character. */
    }
  }
  return depth;
}

/* The text after a bracket mark at [MARK, END), trimmed.  Sets *LENGTH. */
static const char* mark_text(const char* mark,
                             const char* end,
                             size_t* length) {
  const char* const start = skip_spaces(mark, end);
  while (end > start && (end[-1] == ' ' || end[-1] == '\t' || end[-1] == '\r'))
    end--;
  *length = (size_t)(end - start);
  return start;
}

/* The first pass over the text: the names the file declares `.globl` or
   calls with `jal`, which are where its routines start.  Returns an
   array of *COUNT strings FILE owns; the caller frees the array. */
static char** routine_names(source_file* file,
                            const char* text,
                            size_t length,
                            int* count) {
  char** names = nullptr;
  int capacity = 0;
  *count = 0;
  const char* const text_end = text + length;
  for (const char* line = text; line < text_end;) {
    const char* newline = memchr(line, '\n', (size_t)(text_end - line));
    const char* const end = newline != nullptr ? newline : text_end;
    const char* word = skip_spaces(line, end);
    /* Step over labels defined on the line. */
    while (true) {
      const char* const stop = name_end(word, end);
      if (stop > word && stop < end && *stop == ':')
        word = skip_spaces(stop + 1, end);
      else
        break;
    }
    const char* const word_end = name_end(word, end);
    const size_t word_length = (size_t)(word_end - word);
    const bool names_a_routine =
        (word_length == 6 && strncmp(word, ".globl", 6) == 0) ||
        (word_length == 3 && strncmp(word, "jal", 3) == 0);
    if (names_a_routine) {
      const char* const name = skip_spaces(word_end, end);
      const char* const stop = name_end(name, end);
      const size_t name_length = (size_t)(stop - name);
      if (name_length > 0 && name[0] != '$' &&
          !names_include(names, *count, name, name_length)) {
        if (*count == capacity) {
          capacity = capacity == 0 ? 8 : capacity * 2;
          names = realloc(names, (size_t)capacity * sizeof(char*));
          if (names == nullptr) fatal_error("Insufficient memory\n");
        }
        names[(*count)++] = keep_string(file, name, name_length);
      }
    }
    line = end < text_end ? end + 1 : text_end;
  }
  return names;
}

void explain_source_register(const char* bytes, size_t length) {
  files = realloc(files, (size_t)(file_count + 1) * sizeof(source_file));
  if (files == nullptr) fatal_error("Insufficient memory\n");
  source_file* const file = &files[file_count++];
  *file = (source_file){.startup = registering_startup};
  /* The scan searches lines with the string functions, so it works on a
     terminated copy. */
  const char* const text = keep_string(file, bytes, length);

  int line_count = 1;
  for (size_t i = 0; i < length; i++) {
    if (text[i] == '\n') line_count++;
  }
  file->line_count = line_count;
  file->lines = allocate_or_exit((size_t)line_count * sizeof(line_record));
  for (int i = 0; i < line_count; i++) file->lines[i] = (line_record){};

  int routine_count = 0;
  char** const routines = routine_names(file, text, length, &routine_count);

  /* The state the scan carries from line to line. */
  const char* heading = nullptr; /* of the group being scanned */
  int heading_line = 0;
  const char* run_first = nullptr; /* first comment of the run just above */
  int run_first_line = 0;
  bool run_is_above_label = false;     /* a label line came after the run */
  const char* pending_label = nullptr; /* defined, not yet attached */
  const char* routine = nullptr;
  const char* table_routine = nullptr; /* inside a SYMBOL TABLE block */
  int bracket_line = 0;  /* the `-.` line of the open bracket; 0 for none */
  int bracket_depth = 0; /* its statement's unclosed parentheses */

  const char* const text_end = text + length;
  int line_number = 0;
  for (const char* line = text; line < text_end;) {
    line_number++;
    const char* newline = memchr(line, '\n', (size_t)(text_end - line));
    const char* const end = newline != nullptr ? newline : text_end;
    const char* start = skip_spaces(line, end);
    file->lines[line_number - 1].text = line;
    file->lines[line_number - 1].text_length = (size_t)(end - line);

    if (start == end) {
      /* A blank line separates a comment from the code below it, and
         ends a bracket. */
      run_first = nullptr;
      table_routine = nullptr;
      bracket_line = 0;
    } else if (*start == '#') {
      /* A full-line comment ends a bracket. */
      bracket_line = 0;
      size_t body_length = 0;
      const char* const body = comment_body(start, end, &body_length);
      static constexpr char TABLE_MARK[] = "SYMBOL TABLE (routine:";
      static constexpr char GLOBAL_MARK[] = "SYMBOL TABLE (global)";
      const char* const mark = body_length >= sizeof(TABLE_MARK) - 1
                                   ? strstr(body, TABLE_MARK)
                                   : nullptr;
      const char* const global_mark = body_length >= sizeof(GLOBAL_MARK) - 1
                                          ? strstr(body, GLOBAL_MARK)
                                          : nullptr;
      if (mark != nullptr && mark < end) {
        const char* const name =
            skip_spaces(mark + sizeof(TABLE_MARK) - 1, end);
        const char* const stop = name_end(name, end);
        table_routine = keep_string(file, name, (size_t)(stop - name));
      } else if (global_mark != nullptr && global_mark < end) {
        table_routine = GLOBAL_TABLE;
      } else if (table_routine != nullptr &&
                 memchr(start, '|', (size_t)(end - start)) != nullptr) {
        add_symbol_row(file, table_routine, start, end);
      } else if (table_routine != nullptr && body_length == 0 &&
                 end - start > 20) {
        /* A full-width rule closes the table. */
        table_routine = nullptr;
      } else {
        /* An ordinary comment, or a short blank one inside a table. */
      }
      /* A statement comment heads the code below it; a SYMBOL TABLE
         block does not, and a comment after a label replaces one above
         the label. */
      static constexpr char MARKER[] = "doc-region-";
      const bool is_marker = body_length >= sizeof(MARKER) - 1 &&
                             strncmp(body, MARKER, sizeof(MARKER) - 1) == 0;
      if (table_routine != nullptr) {
        run_first = nullptr;
      } else if (is_marker) {
        /* A marker the book's build reads, not a statement comment. */
      } else if ((run_first == nullptr || run_is_above_label) &&
                 body_length > 0) {
        run_first = keep_string(file, body, body_length);
        run_first_line = line_number;
        run_is_above_label = false;
      } else {
        /* A later line of the run already kept. */
      }
    } else {
      table_routine = nullptr;
      /* Labels defined on the line. */
      while (true) {
        const char* const stop = name_end(start, end);
        if (stop > start && stop < end && *stop == ':') {
          const size_t label_length = (size_t)(stop - start);
          const char* const label = keep_string(file, start, label_length);
          if (pending_label == nullptr) pending_label = label;
          if (names_include(routines, routine_count, start, label_length))
            routine = label;
          /* A label starts a new group, and ends a bracket. */
          heading = nullptr;
          heading_line = 0;
          bracket_line = 0;
          start = skip_spaces(stop + 1, end);
        } else {
          break;
        }
      }
      const bool is_instruction = start < end && *start != '#' && *start != '.';
      if (is_instruction) {
        if (run_first != nullptr) {
          heading = run_first;
          heading_line = run_first_line;
        }
        file->lines[line_number - 1] =
            (line_record){.heading = heading,
                          .heading_line = heading_line,
                          .label = pending_label,
                          .routine = routine,
                          .text = line,
                          .text_length = (size_t)(end - line)};
        pending_label = nullptr;
        run_first = nullptr;
        /* A bracket in the comment column: `-.  STATEMENT` on its first
           instruction, `|` on each middle one, `-'` on the last.  While
           the statement has an unclosed parenthesis, the text after a
           later mark continues it. */
        const char* const comment = trailing_comment(start, end);
        const char* const mark =
            comment != nullptr ? skip_spaces(comment, end) : end;
        const bool opens = end - mark >= 2 && mark[0] == '-' && mark[1] == '.';
        const bool closes =
            end - mark >= 2 && mark[0] == '-' && mark[1] == '\'';
        const bool continues = mark < end && mark[0] == '|';
        size_t text_length = 0;
        if (opens) {
          const char* const text_start = mark_text(mark + 2, end, &text_length);
          bracket_line = text_length > 0 ? line_number : 0;
          if (bracket_line != 0) {
            file->lines[line_number - 1].statement =
                keep_string(file, text_start, text_length);
            bracket_depth = open_parentheses(text_start, text_length);
          }
        } else if ((closes || continues) && bracket_line != 0) {
          const char* const text_start =
              mark_text(mark + (closes ? 2 : 1), end, &text_length);
          line_record* const first = &file->lines[bracket_line - 1];
          if (bracket_depth > 0 && text_length > 0) {
            first->statement = keep_joined(file,
                                           first->statement,
                                           strlen(first->statement),
                                           text_start,
                                           text_length);
            bracket_depth += open_parentheses(text_start, text_length);
          }
        } else {
          /* An instruction outside a bracket ends any bracket. */
          bracket_line = 0;
        }
        file->lines[line_number - 1].statement_line = bracket_line;
        if (closes) bracket_line = 0;
      } else if (start < end && *start == '.') {
        /* A directive (data, or a segment switch) ends the comment run
           above it and takes any label for itself, and ends a bracket. */
        pending_label = nullptr;
        run_first = nullptr;
        bracket_line = 0;
      } else {
        /* A label alone on its line: the comment run above it, if any,
           still heads the code below, unless another follows the label. */
        run_is_above_label = run_first != nullptr;
      }
    }
    line = end < text_end ? end + 1 : text_end;
  }
  free(routines);
}

void explain_source_register_file(const char* name) {
  FILE* const stream = fopen(name, "rb");
  char* text = nullptr;
  size_t length = 0;
  if (stream != nullptr) {
    size_t capacity = 0;
    while (true) {
      if (length + 4096 > capacity) {
        capacity = capacity == 0 ? 16384 : capacity * 2;
        text = realloc(text, capacity);
        if (text == nullptr) fatal_error("Insufficient memory\n");
      }
      const size_t got = fread(text + length, 1, 4096, stream);
      length += got;
      if (got < 4096) break;
    }
    fclose(stream);
  }
  explain_source_register(text != nullptr ? text : "", length);
  free(text);
}

/* The record of LINE of FILE, or null when there is no such line. */
static const line_record* record_of(int file, int line) {
  if (file < 1 || file > file_count) return nullptr;
  const source_file* const source = &files[file - 1];
  if (line < 1 || line > source->line_count) return nullptr;
  return &source->lines[line - 1];
}

bool explain_source_line_text(int file, int line, char* out, size_t out_size) {
  const line_record* const record = record_of(file, line);
  if (record == nullptr || record->text == nullptr) return false;
  snprintf(out, out_size, "%.*s", (int)record->text_length, record->text);
  return true;
}

bool explain_source_is_startup(int file) {
  return file >= 1 && file <= file_count && files[file - 1].startup;
}

const char* explain_source_heading(int file, int line, int* heading_line) {
  const line_record* const record = record_of(file, line);
  *heading_line = record != nullptr ? record->heading_line : 0;
  return record != nullptr ? record->heading : nullptr;
}

const char* explain_source_statement(int file, int line, int* statement_line) {
  const line_record* const record = record_of(file, line);
  *statement_line = record != nullptr ? record->statement_line : 0;
  if (*statement_line == 0) return nullptr;
  return record_of(file, *statement_line)->statement;
}

const char* explain_source_label(int file, int line) {
  const line_record* const record = record_of(file, line);
  return record != nullptr ? record->label : nullptr;
}

const char* explain_source_routine(int file, int line) {
  const line_record* const record = record_of(file, line);
  return record != nullptr ? record->routine : nullptr;
}

const char* explain_source_variable(int file, int line, const char* operand) {
  if (record_of(file, line) == nullptr) return nullptr;
  const char* const routine = explain_source_routine(file, line);
  char compact[64];
  size_t kept = 0;
  for (const char* c = operand; *c != '\0' && kept + 1 < sizeof compact; c++) {
    if (*c != ' ' && *c != '\t') compact[kept++] = *c;
  }
  compact[kept] = '\0';
  /* A row of the routine's own table wins over a row of the global one. */
  const char* global_name = nullptr;
  for (const symbol_row* row = files[file - 1].rows; row != nullptr;
       row = row->next) {
    if (strcmp(row->location, compact) != 0) {
      /* Another variable's storage. */
    } else if (routine != nullptr && strcmp(row->routine, routine) == 0) {
      return row->name;
    } else if (global_name == nullptr &&
               strcmp(row->routine, GLOBAL_TABLE) == 0) {
      global_name = row->name;
    } else {
      /* Another routine's variable at the same place. */
    }
  }
  return global_name;
}
