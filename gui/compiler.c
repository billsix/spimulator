/* Compile SpimC, and load what comes of it.  See compiler.h.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#include "compiler.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#ifdef __EMSCRIPTEN__
#include <emscripten.h>
#else
#include <fcntl.h>
#include <spawn.h>
#include <sys/wait.h>
#endif

#include "spim-utils.h"

bool read_file(const char* path, text_buffer* text) {
  FILE* const file = fopen(path, "r");
  if (file == nullptr) return false;
  char chunk[4096];
  size_t length = 0;
  while ((length = fread(chunk, 1, sizeof chunk, file)) > 0)
    text_append(text, chunk, length);
  fclose(file);
  return true;
}

/* ------------ running the compiler ------------ */

/* Run spimcc with SOURCE_FILE as its input and OUTPUT_FILE as its output, and
   return its exit status, or -1 when it cannot be run.  spimcc never puts
   its variables back, so each compile needs a fresh start of it. */
#ifdef __EMSCRIPTEN__
/* A page cannot start programs.  createSpimcc makes a fresh copy of the
   compiler (gui/web/page.mk, gui/web/spimcc-os.js). */
/* clang-format off */
EM_JS(int, run_spimcc, (const char* source_file, const char* output_file), {
  const parts = [];
  const compiler = createSpimcc({
    source: FS.readFile(UTF8ToString(source_file)),
    write: (bytes) => parts.push(...bytes),
  });
  let status = -1;
  try {
    compiler._spimcc_main();
  } catch (stopped) {
    if (stopped.spimccStatus === undefined) throw stopped;
    status = stopped.spimccStatus;
  }
  FS.writeFile(UTF8ToString(output_file), new Uint8Array(parts));
  return status;
})
/* clang-format on */
#else
extern char** environ;

static int run_spimcc(const char* source_file, const char* output_file) {
  char* const arguments[] = {strdup(SPIMCC_PROGRAM), nullptr};
  posix_spawn_file_actions_t files;
  posix_spawn_file_actions_init(&files);
  posix_spawn_file_actions_addopen(&files,
                                   STDIN_FILENO,
                                   source_file,
                                   O_RDONLY,
                                   0);
  posix_spawn_file_actions_addopen(&files,
                                   STDOUT_FILENO,
                                   output_file,
                                   O_WRONLY | O_CREAT | O_TRUNC,
                                   0666);
  pid_t process = 0;
  int status = -1;
  if (posix_spawn(&process,
                  SPIMCC_PROGRAM,
                  &files,
                  nullptr,
                  arguments,
                  environ) != 0 ||
      waitpid(process, &status, 0) != process || !WIFEXITED(status))
    status = -1;
  else
    status = WEXITSTATUS(status);
  posix_spawn_file_actions_destroy(&files);
  free(arguments[0]);
  return status;
}
#endif

bool compile_spimc(const char* source_file,
                   const char* assembly_file,
                   text_buffer* message,
                   int* line) {
  *line = 0;
  const int status = run_spimcc(source_file, assembly_file);
  if (status == 0) return true;
  /* It writes "spimcc: line 3: undeclared name b" in place of the
     assembly. */
  text_buffer said = {};
  int start = 0;
  if (status < 0 || !read_file(assembly_file, &said)) {
    text_append_format(message, "The compiler could not be run.");
  } else if (sscanf(text_of(&said), "spimcc: line %d: %n", line, &start) == 1 &&
             start > 0) {
    const char* const what = said.text + start;
    text_append(message, what, strcspn(what, "\n"));
  } else {
    text_append(message, text_of(&said), said.length);
  }
  free(said.text);
  remove(assembly_file);
  return false;
}

/* ------------ the shared assembly ------------ */

/* The shared files a program may call into, in the order they are loaded:
   SHARED in examples/src/lang/spimcc/test_spimcc.py. */
static const char* const shared_files[] = {
    "string-to-int.asm",
    "print-uint.asm",
    "lib/libstr/libstr.asm",
    "lib/libctype/libctype.asm",
    "lib/libstdlib/libstdlib.asm",
};
constexpr int SHARED_COUNT = sizeof shared_files / sizeof shared_files[0];

static bool is_name_character(char c) {
  return isalnum((unsigned char)c) || c == '_';
}

static size_t name_length(const char* text) {
  size_t length = 0;
  while (is_name_character(text[length])) length++;
  return length;
}

/* True when a line of the assembly TEXT starts with the label NAME. */
static bool defines_label(const char* text, const char* name, size_t length) {
  const char* line = text;
  while (line != nullptr) {
    if (name_length(line) == length && line[length] == ':' &&
        memcmp(line, name, length) == 0)
      return true;
    line = strchr(line, '\n');
    if (line != nullptr) line++;
  }
  return false;
}

/* The next routine that a `jal` calls in *TEXT, which moves past it; null
   when there are no more.  Sets *LENGTH to the length of its name. */
static const char* next_call(const char** text, size_t* length) {
  const char* line = *text;
  while (*line != '\0') {
    const char* const start = line + strspn(line, " \t");
    const char* const end = line + strcspn(line, "\n");
    *text = *end == '\0' ? end : end + 1;
    if (start != line && strncmp(start, "jal", 3) == 0 &&
        isblank((unsigned char)start[3])) {
      const char* const name = start + 3 + strspn(start + 3, " \t");
      *length = name_length(name);
      return name;
    }
    line = *text;
  }
  return nullptr;
}

/* True when one of the COUNT TEXTS that are LOADED calls a routine that
   none of them defines and CANDIDATE does. */
static bool is_needed(const text_buffer* texts,
                      const bool* loaded,
                      int count,
                      const char* candidate) {
  for (int i = 0; i < count; i++) {
    if (!loaded[i]) continue;
    const char* rest = text_of(&texts[i]);
    size_t length = 0;
    for (const char* name = next_call(&rest, &length); name != nullptr;
         name = next_call(&rest, &length)) {
      bool known = false;
      for (int j = 0; j < count && !known; j++)
        known = loaded[j] && defines_label(text_of(&texts[j]), name, length);
      if (!known && defines_label(candidate, name, length)) return true;
    }
  }
  return false;
}

void open_with_shared_files(const char* assembly_file,
                            int argument_count,
                            const char* const* arguments) {
  /* The shared files, then the program. */
  char paths[SHARED_COUNT + 1][4096];
  text_buffer texts[SHARED_COUNT + 1] = {};
  bool loaded[SHARED_COUNT + 1] = {};
  for (int i = 0; i < SHARED_COUNT; i++) {
    snprintf(paths[i],
             sizeof paths[i],
             "%s/%s",
             EXAMPLES_DIRECTORY,
             shared_files[i]);
    /* A file that is not there defines nothing. */
    (void)read_file(paths[i], &texts[i]);
  }
  snprintf(paths[SHARED_COUNT], sizeof paths[0], "%s", assembly_file);
  (void)read_file(assembly_file, &texts[SHARED_COUNT]);
  loaded[SHARED_COUNT] = true;
  bool added = true;
  while (added) {
    added = false;
    for (int i = 0; i < SHARED_COUNT && !added; i++) {
      if (!loaded[i] &&
          is_needed(texts, loaded, SHARED_COUNT + 1, text_of(&texts[i]))) {
        loaded[i] = true;
        added = true;
      }
    }
  }
  const char* files[SHARED_COUNT + 1];
  int count = 0;
  for (int i = 0; i <= SHARED_COUNT; i++) {
    if (loaded[i]) files[count++] = paths[i];
    free(texts[i].text);
  }
  session_open(count, files, argument_count, arguments);
}

/* ------------ from the assembly back to the C ------------ */

/* C without its comments and its white space, so that a statement is found
   however it is laid out. */
typedef struct {
  char character;
  bool apart; /* white space or a comment comes before it */
  int line;
  int depth; /* the braces open around it */
} c_character;

typedef struct {
  c_character* characters;
  int count;
} c_text;

static c_text squeeze(const char* source) {
  c_text out = {.characters = allocate_or_exit((strlen(source) + 1) *
                                               sizeof(c_character))};
  int line = 1;
  int depth = 0;
  bool apart = true;
  char quote = '\0';
  for (const char* at = source; *at != '\0'; at++) {
    if (quote == '\0' && strncmp(at, "/*", 2) == 0) {
      const char* const end = strstr(at + 2, "*/");
      const char* const last = end != nullptr ? end + 1 : strchr(at, '\0') - 1;
      for (; at < last; at++) line += *at == '\n';
      apart = true;
    } else if (quote == '\0' && strncmp(at, "//", 2) == 0) {
      at += strcspn(at, "\n") - 1; /* the newline comes next */
      apart = true;
    } else if (isspace((unsigned char)*at)) {
      line += *at == '\n';
      apart = true;
    } else {
      const bool escaped = quote != '\0' && *at == '\\' && at[1] != '\0';
      if (quote == '\0' && (*at == '"' || *at == '\'')) {
        quote = *at;
      } else if (quote == *at) {
        quote = '\0';
      } else if (quote == '\0' && *at == '}') {
        depth--;
      } else {
        /* Nothing opens or closes here. */
      }
      out.characters[out.count++] = (c_character){.character = *at,
                                                  .apart = apart,
                                                  .line = line,
                                                  .depth = depth};
      if (quote == '\0' && *at == '{') depth++;
      apart = false;
      if (escaped)
        out.characters[out.count++] =
            (c_character){.character = *++at, .line = line, .depth = depth};
    }
  }
  return out;
}

/* True when WANTED is at INDEX of TEXT, and does not start in the middle of
   a name. */
static bool is_text_at(const c_text* text, const c_text* wanted, int index) {
  if (index + wanted->count > text->count) return false;
  for (int i = 0; i < wanted->count; i++) {
    if (text->characters[index + i].character !=
        wanted->characters[i].character)
      return false;
  }
  return index == 0 || text->characters[index].apart ||
         !is_name_character(text->characters[index].character) ||
         !is_name_character(text->characters[index - 1].character);
}

/* Set *START and *END to the body of the function NAME, a string that ends
   with its opening parenthesis.  Returns false when TEXT does not define
   it. */
static bool find_function(const c_text* text,
                          const char* name,
                          int* start,
                          int* end) {
  c_text wanted = squeeze(name);
  bool found = false;
  for (int i = 0; i < text->count && !found; i++) {
    if (text->characters[i].depth != 0 || !is_text_at(text, &wanted, i))
      continue;
    int after = i;
    while (after < text->count && text->characters[after].character != ')')
      after++;
    if (after + 1 < text->count &&
        text->characters[after + 1].character == '{') {
      found = true;
      *start = after + 1;
      *end = *start + 1;
      while (*end < text->count && text->characters[*end].depth > 0) ++*end;
    }
  }
  free(wanted.characters);
  return found;
}

/* True when LINE is the label of a `for` loop's step, "for_12_step:". */
static bool is_step_label(const char* line) {
  const size_t length = name_length(line);
  constexpr char STEP[] = "_step";
  constexpr size_t STEP_LENGTH = sizeof(STEP) - 1;
  return length > STEP_LENGTH && strncmp(line, "for_", 4) == 0 &&
         strncmp(line + length - STEP_LENGTH, STEP, STEP_LENGTH) == 0;
}

/* The C that a compiled LINE carries: its bracket's, or, on a statement of
   one instruction ("break;"), which has no bracket, the comment after it.
   "" when there is none. */
static const char* carried_text(const session_line* line) {
  if (line->statement[0] != '\0') return line->statement;
  const char* const mark = strstr(line->text, "# ");
  /* The compiler's own notes on an instruction have no semicolon. */
  return mark != nullptr && strchr(mark, ';') != nullptr ? mark + 2 : "";
}

/* Set *START and *END to the body of the C function that the assembly's
   routine LABEL, LENGTH characters long, was compiled from.  Returns false
   when it is not a function's label. */
static bool find_routine(const c_text* text,
                         const char* label,
                         size_t length,
                         int* start,
                         int* end) {
  char name[256];
  snprintf(name, sizeof name, "%.*s(", (int)length, label);
  if (find_function(text, name, start, end)) return true;
  /* The program's own entry points, which spimcc calls main. */
  return strcmp(name, "main(") == 0 &&
         (find_function(text, "my_main(", start, end) ||
          find_function(text, "_start(", start, end));
}

int* find_c_lines(const char* source, const session_file* file) {
  int* const c_lines =
      allocate_or_exit((size_t)(file->line_count + 1) * sizeof(*c_lines));
  memset(c_lines, 0, (size_t)(file->line_count + 1) * sizeof(*c_lines));
  c_text text = squeeze(source);
  /* The compiler writes the statements in the order the C has them, so each
     is looked for after the one before.  Only a `for` loop's step is not:
     it comes after the body, so it is looked for backwards. */
  int start = 0;
  int end = 0;
  int at = 0;
  int last_line = 0; /* the C line of the statement before */
  bool is_step = false;
  for (int i = 0; i < file->line_count; i++) {
    const session_line* const line = &file->lines[i];
    const size_t label = name_length(line->text);
    if (label > 0 && line->text[label] == ':') {
      is_step = is_step_label(line->text);
      if (find_routine(&text, line->text, label, &start, &end)) {
        at = start;
        last_line = 0;
      }
    }
    c_text wanted = squeeze(carried_text(line));
    int found = -1;
    if (wanted.count == 0) {
      /* No statement starts here. */
    } else if (is_step) {
      for (int j = at - 1; j >= start && found < 0; j--) {
        if (is_text_at(&text, &wanted, j)) found = j;
      }
    } else {
      for (int j = at; j < end && found < 0; j++) {
        if (is_text_at(&text, &wanted, j)) found = j;
      }
      if (found >= 0) at = found + wanted.count;
    }
    if (found >= 0) {
      last_line = text.characters[found].line;
      c_lines[i] = last_line;
    } else if (line->statement[0] != '\0' &&
               strncmp(line->statement, "prologue: ", 10) != 0 &&
               strncmp(line->statement, "epilogue: ", 10) != 0) {
      /* A label cuts a statement in two; the second bracket is headed by a
         note about its first instruction. */
      c_lines[i] = last_line;
    } else {
      /* It stands for no statement. */
    }
    free(wanted.characters);
  }
  free(text.characters);
  return c_lines;
}
