/* The graphical teaching mode on the C engine: step a MIPS program and look
   inside the machine.

   The window shows little text at a time.  What a word or a number means is
   behind its link: a click explains it in the explanation window, and
   Ctrl-click opens another one.  A register or an address leads to where it
   is in the Registers or the Memory window.

   The work is done by the session (session.h); this file draws it, with
   Dear ImGui through imgui-wrapper.h.  The programs in
   port/python/spimulator_gui and port/rust/tauri are the same thing on
   those ports.  Nothing here waits, so that the same code runs in a
   browser: frame() draws one picture and returns.

       spimulator-c-gui [PROGRAM.asm ... [-- ARGUMENT ...]]

   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#include <ctype.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "compiler.h"
#include "imgui-wrapper.h"
#include "page-text.h"
#include "pages.h"
#include "programs.h"
#include "session.h"
#include "explain-source.h"
#include "spim-utils.h"
#include "text-buffer.h"

/* The program loaded when none is named. */
static const char FIRST_DEMO[] = "print1through10";

/* While a program runs, the seconds of each frame spent running it, and the
   instructions between looks at the clock. */
constexpr double RUN_SECONDS = 0.012;
constexpr int RUN_STEPS = 100;

constexpr float FONT_SIZE = 17.0F;
#ifdef __EMSCRIPTEN__
static const char FONT[] = "/fonts/DejaVuSansMono.ttf"; /* gui/web/build.sh */
#else
static const char FONT[] =
    "/usr/share/fonts/dejavu-sans-mono-fonts/DejaVuSansMono.ttf";
#endif

constexpr gui_color PLAIN = {.red = 1.0F, .green = 1.0F, .blue = 1.0F};
constexpr gui_color LINK = {.red = 0.45F, .green = 0.70F, .blue = 1.0F};
constexpr gui_color STRONG = {.red = 1.0F, .green = 0.85F, .blue = 0.55F};
constexpr gui_color CHANGED = {.red = 1.0F, .green = 0.75F, .blue = 0.30F};
constexpr gui_color QUIET = {.red = 0.62F, .green = 0.62F, .blue = 0.66F};
constexpr gui_color PROBLEM = {.red = 1.0F, .green = 0.50F, .blue = 0.45F};
constexpr gui_color NEXT_ROW = {.red = 0.20F, .green = 0.36F, .blue = 0.22F};
constexpr gui_color SHOWN_ROW = {.red = 0.36F, .green = 0.30F, .blue = 0.14F};
constexpr gui_color MARKED = {.red = 0.42F, .green = 0.16F, .blue = 0.46F};

constexpr int PATH_SIZE = 4096;
constexpr int LINE_SIZE = 1024;

/* One explanation window: the pages looked at, and which one is shown. */
constexpr int TRAIL_MAX = 100;
typedef struct {
  int id; /* 0 for a place in the table that is not in use */
  const explanation_page* trail[TRAIL_MAX];
  int count;
  int at;
} explanation;

/* What is chosen in the windows. */
constexpr int EXPLANATION_MAX = 16;
static explanation explanations[EXPLANATION_MAX]; /* plain clicks reuse [0] */
static int explanations_made = 0;
static const explanation* explanation_to_focus = nullptr;

static bool running = false;
static const char* notice = "";
static source_place scroll_to = {};
static bool scroll_stack = true;
static bool practice = false;
static int revealed = 0; /* the step whose changes practice has shown */
static bool show_addresses = false;
static bool show_assembler = false;
static bool show_open = false;
static char open_path[PATH_SIZE] = "";
static char open_arguments[LINE_SIZE] = "";
static char typed[LINE_SIZE] = "";
static value_form register_form = FORM_DECIMAL;
static value_form memory_form = FORM_DECIMAL;

static const char* const region_names[] = {"stack",
                                           "data",
                                           "program",
                                           "an address"};
constexpr int REGION_COUNT = 4;
constexpr int REGION_STACK = 0;
constexpr int REGION_ADDRESS = 3;
static int region = REGION_STACK;
static char address_typed[9] = "10010000";

/* Where a link led: the window it brings to the front, and what lights up
   there for a moment. */
constexpr double MARKED_SECONDS = 1.2;
static double marked_until = 0.0;
static const char* window_to_raise = nullptr;
static bool raises_program = false; /* and Program before it */
static int marked_register = -1;
static bool scroll_to_register = false;
static memory_address marked_address = 0;
static bool scroll_to_address = false;
static source_place marked_line = {};

/* How the Memory window is scrolled.  With margins, half a window is free over
   and under the words, so that the first and last can be in the middle. */
static float memory_scrolled = 0.0F;
static bool memory_has_margins = false;
static bool scroll_memory_back = false; /* to memory_scrolled */

/* What it showed before each link to it, for its Back button. */
constexpr int VIEWS_BEHIND_MAX = 50;
typedef struct {
  int region;
  char address[sizeof address_typed];
  bool has_margins;
  float scrolled;
} memory_view;
static memory_view views_behind[VIEWS_BEHIND_MAX];
static int views_behind_count = 0;

/* The program in the source window, as it is being written. */
constexpr int SOURCE_SIZE = 256 * 1024;
constexpr int NAME_SIZE = 128;
static bool show_source = false;
static bool is_editing = true; /* or its lines are shown, while stepping */
static char source_text[SOURCE_SIZE] = "";
static char source_name[NAME_SIZE] = "";
static char source_arguments[LINE_SIZE] = "";
/* Where it runs, so that it finds the files its demo reads; "" for the
   user's own directory. */
static char source_folder[PATH_SIZE] = "";
static char source_problem[LINE_SIZE] = "";
static int problem_line = 0;
/* What was compiled: each line of the C, and find_c_lines's answer.  Null
   until then, and when another program is loaded. */
static char* compiled_text = nullptr;
static int* c_lines = nullptr;
static int c_line_to_scroll_to = 0;

static const char NEW_C_PROGRAM[] =
    "#include \"io.h\"\n"
    "\n"
    "__attribute__((noreturn)) void _start(void) {\n"
    "  print_string(\"Hello\\n\");\n"
    "  os_exit(0);\n"
    "}\n";
static const char NEW_ASSEMBLY_PROGRAM[] =
    "        .data\n"
    "hello:  .asciiz \"Hello\\n\"\n"
    "        .text\n"
    "        .globl main\n"
    "main:\n"
    "        li $v0, 4            # print_string(hello);\n"
    "        la $a0, hello\n"
    "        syscall\n"
    "        li $v0, 10           # os_exit(0);\n"
    "        syscall\n";

/* Text put together for one call.  It is overwritten after a few more. */
[[gnu::format(printf, 1, 2)]] static const char* formatted(const char* format,
                                                           ...) {
  constexpr int KEPT = 8;
  static char kept[KEPT][LINE_SIZE];
  static int turn = 0;
  turn = (turn + 1) % KEPT;
  va_list arguments;
  va_start(arguments, format);
  vsnprintf(kept[turn], LINE_SIZE, format, arguments);
  va_end(arguments);
  return kept[turn];
}

/* ------------ what the controls do ------------ */

/* The line of the C that PLACE, in the compiled assembly, comes from; 0 for
   none. */
static int c_line_of(source_place place) {
  int count = 0;
  const session_file* const files = session_program(&count);
  if (c_lines == nullptr || count == 0 || place.line == 0 ||
      files[count - 1].file != place.file)
    return 0;
  int first_line = place.line;
  if (explain_source_statement(place.file, place.line, &first_line) == nullptr)
    first_line = place.line;
  return c_lines[first_line - 1];
}

/* Show the state after a command, scrolling the program to its place. */
static void take_state(void) {
  const session_state* const state = session_get_state();
  const bool reviewing =
      state->step != nullptr && state->viewing < state->step_count;
  scroll_to = reviewing ? (source_place){.file = state->step->facts.file,
                                         .line = state->step->facts.line}
                        : state->next;
  scroll_stack = true;
  c_line_to_scroll_to = c_line_of(scroll_to);
  switch (state->stopped_at) {
    case SESSION_STOPPED_AT_BREAKPOINT:
      notice = "Stopped at a breakpoint.";
      break;
    case SESSION_STOPPED_AT_LIMIT:
      notice = "Still going; ask again to go on.";
      break;
    case SESSION_STOPPED_ITSELF:
    case SESSION_STOPPED_AT_PLACE:
    default:
      notice = "";
      break;
  }
}

/* Show the program just loaded, or loaded again. */
static void take_program(void) {
  running = false;
  revealed = 0;
  views_behind_count = 0;
  take_state();
}

/* Forget which C the program came from. */
static void forget_compiled(void) {
  free(compiled_text);
  free(c_lines);
  compiled_text = nullptr;
  c_lines = nullptr;
}

/* Load a program; the files it opens are found beside its last source. */
static void load(int file_count,
                 const char* const* files,
                 int argument_count,
                 const char* const* arguments) {
  const char* const last = files[file_count - 1];
  const char* const slash = strrchr(last, '/');
  if (slash != nullptr) {
    char directory[PATH_SIZE];
    snprintf(directory, sizeof directory, "%.*s", (int)(slash - last), last);
    /* A program that opens no file does not mind where it is. */
    if (chdir(directory) != 0) perror(directory);
  }
  forget_compiled();
  session_open(file_count, files, argument_count, arguments);
  take_program();
}

/* Load a demo with the arguments its header gives. */
static void load_demo(const demo_program* demo) {
  char** const files =
      allocate_or_exit((size_t)demo->file_count * sizeof(*files));
  for (int i = 0; i < demo->file_count; i++) {
    files[i] = allocate_or_exit(PATH_SIZE);
    snprintf(files[i], PATH_SIZE, "%s/%s", EXAMPLES_DIRECTORY, demo->files[i]);
  }
  load(demo->file_count,
       (const char* const*)files,
       demo->argument_count,
       demo->arguments);
  for (int i = 0; i < demo->file_count; i++) free(files[i]);
  free(files);
}

/* Run one instruction, or show the next step when looking back. */
static void do_step(void) {
  const session_state* const state = session_get_state();
  if (state->viewing < state->step_count)
    session_forward();
  else
    session_step_once();
  take_state();
}

static void do_statement(void) {
  session_run_statement();
  take_state();
}

/* Start running, or stop. */
static void do_run(void) {
  running = !running && session_get_state()->status == SESSION_READY;
}

static void do_back(void) {
  session_back();
  take_state();
}

static void do_latest(void) {
  session_latest();
  take_state();
}

static void do_restart(void) {
  if (session_get_state()->status == SESSION_EMPTY) return;
  session_restart();
  take_program();
}

/* Run the program for this frame's share of the time. */
static void run_a_while(void) {
  const double end = gui_time() + RUN_SECONDS;
  while (running && gui_time() < end) {
    session_run(RUN_STEPS);
    const session_state* const state = session_get_state();
    running = state->status == SESSION_READY &&
              state->stopped_at == SESSION_STOPPED_ITSELF;
    take_state();
  }
}

/* Show the page ID in the explanation window, or with Ctrl held in another. */
static void explain_page(const char* id) {
  const explanation_page* const page = find_page(id);
  if (page == nullptr) return;
  int chosen = 0;
  if (gui_is_control_held()) {
    while (chosen < EXPLANATION_MAX - 1 && explanations[chosen].id != 0)
      chosen++;
  }
  explanation* const shown = &explanations[chosen];
  if (shown->id == 0) {
    *shown = (explanation){.id = ++explanations_made, .at = -1};
  } else if (shown->at == TRAIL_MAX - 1) {
    /* Forget the oldest. */
    memmove(shown->trail,
            shown->trail + 1,
            (TRAIL_MAX - 1) * sizeof(shown->trail[0]));
    shown->at--;
  } else {
    /* There is room. */
  }
  shown->trail[++shown->at] = page;
  shown->count = shown->at + 1;
  explanation_to_focus = shown;
}

/* ------------ drawing text ------------ */

/* Text that explains itself when it is clicked. */
static void link_to(const char* text, const char* page) {
  if (gui_link(LINK, text)) explain_page(page);
  const explanation_page* const found = find_page(page);
  if (found != nullptr) gui_set_tooltip(found->title);
}

/* A paragraph of a page, wrapped, with its links.  ID tells its links apart
   from the caller's others; so it does in the functions below. */
static void draw_paragraph(const char* id, const char* text) {
  constexpr char FENCE[] = "```";
  if (strncmp(text, FENCE, strlen(FENCE)) == 0) {
    const char* start = text + strspn(text, "`\n");
    size_t length = strlen(start);
    while (length > 0 && strchr("`\n", start[length - 1]) != nullptr) length--;
    char* const inside = strndup(start, length);
    if (inside != nullptr) gui_text(inside);
    free(inside);
    return;
  }
  gui_push_id(id);
  const float right = gui_cursor_screen_x() + gui_available_width();
  const float space = gui_text_width(" ");
  bool first = true;
  bool gap = false; /* a space goes before the next word */
  int number = 0;
  text_piece piece;
  while (next_piece(&text, &piece)) {
    size_t at = 0;
    while (at < piece.length) {
      /* A link keeps its words together; the rest wraps between words. */
      size_t length = piece.length - at;
      if (piece.page == nullptr) {
        const char* const blank = memchr(piece.text + at, ' ', length);
        if (blank != nullptr) length = (size_t)(blank - (piece.text + at));
      }
      if (length > 0) {
        const char* const word =
            formatted("%.*s", (int)length, piece.text + at);
        const float before = gap ? space : 0.0F;
        if (!first && gui_item_right() + before + gui_text_width(word) <= right)
          gui_same_line(before);
        gui_push_id_number(number++);
        if (piece.page != nullptr)
          link_to(word, formatted("%.*s", (int)piece.page_length, piece.page));
        else if (piece.strong)
          gui_text_colored(STRONG, word);
        else
          gui_text(word);
        gui_pop_id();
        first = false;
        gap = false;
      }
      at += length;
      if (at < piece.length) {
        gap = true;
        at++;
      }
    }
  }
  gui_pop_id();
}

/* A list to choose from: the index of the one chosen. */
static int choose(const char* id,
                  int chosen,
                  const char* const* choices,
                  int count) {
  gui_set_next_item_width(gui_length(130.0F));
  if (gui_begin_combo(id, choices[chosen])) {
    for (int i = 0; i < count; i++) {
      if (gui_combo_item(choices[i], i == chosen)) chosen = i;
    }
    gui_end_combo();
  }
  return chosen;
}

/* ------------ links to the other windows ------------ */

/* Light up one thing for a moment, which the caller then names, and nothing
   that an earlier link led to. */
static void mark_afresh(void) {
  marked_register = -1;
  marked_address = 0;
  marked_line = (source_place){};
  marked_until = gui_time() + MARKED_SECONDS;
}

/* Bring the Registers window to the front, with register NUMBER in sight. */
static void show_register(int number) {
  mark_afresh();
  marked_register = number;
  scroll_to_register = true;
  window_to_raise = "Registers";
}

/* Mark ADDRESS in the Memory window and put it in the middle, whether or not
   it is near the end of its region. */
static void mark_address(memory_address address) {
  mark_afresh();
  marked_address = address & ~3U;
  scroll_to_address = true;
  memory_has_margins = true;
  scroll_stack = false;
}

/* True when the Program window has PLACE. */
static bool has_line(source_place place) {
  int count = 0;
  const session_file* const files = session_program(&count);
  for (int i = 0; i < count; i++) {
    if (files[i].file == place.file)
      return place.line != 0 && session_shows_file(&files[i]);
  }
  return false;
}

/* Bring the Memory window to the front, with ADDRESS in the middle. */
static void show_address(memory_address address) {
  const session_location location = session_locate(address);
  free(location.word.text);
  if (views_behind_count == VIEWS_BEHIND_MAX) {
    /* Forget the oldest. */
    memmove(views_behind,
            views_behind + 1,
            (VIEWS_BEHIND_MAX - 1) * sizeof(views_behind[0]));
    views_behind_count--;
  }
  memory_view* const behind = &views_behind[views_behind_count++];
  *behind = (memory_view){.region = region,
                          .has_margins = memory_has_margins,
                          .scrolled = memory_scrolled};
  memcpy(behind->address, address_typed, sizeof address_typed);
  region = 0;
  while (region < REGION_COUNT - 1 &&
         strcmp(region_names[region], location.region) != 0)
    region++;
  if (region == REGION_ADDRESS)
    snprintf(address_typed,
             sizeof address_typed,
             "%08x",
             location.word.address);
  mark_address(address);
  window_to_raise = "Memory";
  if (has_line(location.place)) {
    scroll_to = location.place;
    marked_line = location.place;
    raises_program = true;
  }
}

/* Show what the Memory window showed before the last link to it. */
static void show_memory_behind(void) {
  const memory_view* const behind = &views_behind[--views_behind_count];
  region = behind->region;
  memcpy(address_typed, behind->address, sizeof address_typed);
  memory_has_margins = behind->has_margins;
  memory_scrolled = behind->scrolled;
  scroll_memory_back = true;
  scroll_to_address = false;
  scroll_stack = false;
}

/* Bring the Program window to the front, with the line PLACE in the middle. */
static void show_line(source_place place) {
  mark_afresh();
  scroll_to = place;
  marked_line = place;
  window_to_raise = "Program";
}

static bool is_marked(void) { return gui_time() < marked_until; }

/* The name of register NUMBER as a state has it: $0 to $31, PC, HI, LO. */
static const char* register_name(int number) {
  switch (number) {
    case GENERAL_PURPOSE_REGISTER_COUNT:
      return "pc";
    case GENERAL_PURPOSE_REGISTER_COUNT + 1:
      return "hi";
    case GENERAL_PURPOSE_REGISTER_COUNT + 2:
      return "lo";
    default:
      return explain_register_name(number);
  }
}

/* The same as assembly writes it. */
static const char* register_written_name(int number) {
  return formatted("%s%s",
                   number < GENERAL_PURPOSE_REGISTER_COUNT ? "$" : "",
                   register_name(number));
}

/* The registers after the shown step. */
static const uint32_t* shown_registers(void) {
  const session_state* const state = session_get_state();
  return state->step != nullptr && state->viewing < state->step_count
             ? state->step->registers
             : state->registers;
}

/* TEXT as a link to register NUMBER, whose value is seen by pointing at it. */
static void link_register(const char* text, int number) {
  if (gui_link(LINK, text)) show_register(number);
  if (!gui_is_item_hovered()) return;
  const uint32_t value = shown_registers()[number];
  gui_set_tooltip(formatted("%s = %d (0x%08x)",
                            register_written_name(number),
                            (int32_t)value,
                            value));
}

/* The length of an instruction's TEXT without its line's end. */
static int length_of_line(const char* text) { return (int)strcspn(text, "\n"); }

/* TEXT as a link to ADDRESS, whose word is seen by pointing at it. */
static void link_address(gui_color color,
                         const char* text,
                         memory_address address) {
  if (gui_link(color, text)) show_address(address);
  if (!gui_is_item_hovered()) return;
  const session_location location = session_locate(address);
  const session_word* const word = &location.word;
  const char* const name =
      word->name[0] != '\0' ? formatted("%s: ", word->name) : "";
  if (word->text != nullptr)
    gui_set_tooltip(
        formatted("%s%.*s", name, length_of_line(word->text), word->text));
  else
    gui_set_tooltip(formatted("%08x  %s%d (0x%08x)",
                              word->address,
                              name,
                              (int32_t)word->value,
                              word->value));
  free(word->text);
}

/* VALUE in FORM, a link if it is an address in the program's memory. */
static void draw_value(gui_color color, uint32_t value, value_form form) {
  char text[VALUE_TEXT_SIZE];
  write_value(value, form, text);
  if (session_is_address(value))
    link_address(
        color.red == PLAIN.red && color.blue == PLAIN.blue ? LINK : color,
        text,
        value);
  else
    gui_text_colored(color, text);
}

/* One line, its registers and addresses linked.  When it WRAPS, it goes on
   under itself at the window's edge. */
static void draw_linked_line(const char* id,
                             gui_color color,
                             const char* line,
                             session_text_kind kind,
                             bool wraps) {
  gui_push_id(id);
  const float right = gui_cursor_screen_x() + gui_available_width();
  const char* rest = line;
  session_piece piece;
  int number = 0;
  if (line[0] == '\0') gui_text("");
  while (session_next_piece(line, &rest, kind, &piece)) {
    const bool is_link = piece.register_number >= 0 || piece.address != 0;
    size_t at = 0;
    while (at < piece.length) {
      /* A part that stays together: a link, or a word and the blanks after
         it. */
      const char* const start = piece.text + at;
      size_t length = piece.length - at;
      size_t word_length = length;
      if (!is_link && wraps) {
        word_length = strcspn(start, " ");
        if (word_length > length) word_length = length;
        const size_t whole = word_length + strspn(start + word_length, " ");
        if (whole < length) length = whole;
      }
      char* const part = strndup(start, length);
      if (part == nullptr) fatal_error("Insufficient memory\n");
      part[word_length] = '\0';
      const bool fits = gui_item_right() + gui_text_width(part) <= right;
      if (word_length < length) part[word_length] = start[word_length];
      if (number > 0 && (!wraps || fits)) gui_same_line(0.0F);
      gui_push_id_number(number++);
      if (piece.register_number >= 0)
        link_register(part, piece.register_number);
      else if (piece.address != 0)
        link_address(LINK, part, piece.address);
      else
        gui_text_colored(color, part);
      gui_pop_id();
      free(part);
      at += length;
    }
  }
  gui_pop_id();
}

/* The same for every line of TEXT.  One out of sight is not looked at: the
   listing has thousands. */
static void draw_linked_text(const char* id,
                             gui_color color,
                             const char* text,
                             session_text_kind kind,
                             bool wraps) {
  gui_push_id(id);
  int number = 0;
  for (const char* line = text; line != nullptr; number++) {
    const size_t length = strcspn(line, "\n");
    char* const copy = strndup(line, length);
    if (copy == nullptr) fatal_error("Insufficient memory\n");
    gui_push_id_number(number);
    if (wraps || gui_is_next_line_visible())
      draw_linked_line("line", color, copy, kind, wraps);
    else
      gui_text(copy);
    gui_pop_id();
    free(copy);
    line = line[length] == '\n' && line[length + 1] != '\0' ? line + length + 1
                                                            : nullptr;
  }
  gui_pop_id();
}

/* ------------ the menu bar ------------ */

/* ------------ the source window ------------ */

/* TEXT with spaces for its tabs, eight columns apart. */
static const char* without_tabs(const char* text) {
  static char out[LINE_SIZE];
  size_t length = 0;
  for (; *text != '\0' && length + 8 < sizeof out; text++) {
    if (*text == '\t') {
      do out[length++] = ' ';
      while (length % 8 != 0);
    } else {
      out[length++] = *text;
    }
  }
  out[length] = '\0';
  return out;
}

/* The part of PATH after its last slash. */
static const char* file_name(const char* path) {
  const char* const slash = strrchr(path, '/');
  return slash != nullptr ? slash + 1 : path;
}

static bool ends_with(const char* text, const char* end) {
  const size_t length = strlen(text);
  const size_t end_length = strlen(end);
  return length >= end_length && strcmp(text + length - end_length, end) == 0;
}

/* Put TEXT in the source window as NAME.  When the user has a program of
   that name already, a number is added, so that saving this one does not
   write over it. */
static void edit_text(const char* text,
                      const char* name,
                      const char* arguments,
                      const char* folder,
                      bool is_theirs) {
  snprintf(source_text, sizeof source_text, "%s", text);
  snprintf(source_name, sizeof source_name, "%s", name);
  snprintf(source_arguments, sizeof source_arguments, "%s", arguments);
  snprintf(source_folder, sizeof source_folder, "%s", folder);
  const char* const dot = strrchr(name, '.');
  const int stem = dot != nullptr ? (int)(dot - name) : (int)strlen(name);
  for (int i = 2; !is_theirs && has_program(source_name) && i < 1000; i++)
    snprintf(source_name,
             sizeof source_name,
             "%.*s-%d%s",
             stem,
             name,
             i,
             dot != nullptr ? dot : "");
  source_problem[0] = '\0';
  problem_line = 0;
  is_editing = true;
  show_source = true;
}

/* Put the file PATH in the source window. */
static void edit_file(const char* path,
                      const char* arguments,
                      const char* folder,
                      bool is_theirs) {
  text_buffer text = {};
  const char* const slash = strrchr(path, '/');
  const char* const name = slash != nullptr ? slash + 1 : path;
  if (!read_file(path, &text)) {
    edit_text("", name, arguments, folder, is_theirs);
    snprintf(source_problem, sizeof source_problem, "It could not be read.");
  } else {
    edit_text(text_of(&text), name, arguments, folder, is_theirs);
    if (text.length >= sizeof source_text)
      snprintf(source_problem,
               sizeof source_problem,
               "Only its beginning fits here.");
  }
  free(text.text);
}

/* Save the source window's program in the user's directory. */
static bool save_source(void) {
  source_problem[0] = '\0';
  problem_line = 0;
  if (source_name[0] == '\0' || strchr(source_name, '/') != nullptr ||
      (!ends_with(source_name, ".c") && !ends_with(source_name, ".asm"))) {
    snprintf(source_problem,
             sizeof source_problem,
             "Give it a name that ends in .c or .asm.");
    return false;
  } else if (!save_program(source_name, source_text)) {
    snprintf(source_problem,
             sizeof source_problem,
             "It could not be saved in %s.",
             PROGRAMS_DIRECTORY);
    return false;
  } else {
    return true;
  }
}

/* Cut TEXT at its blanks into *WORDS, which the caller frees, and return how
   many there are.  TEXT is overwritten. */
static int split_words(char* text, const char*** words) {
  *words = allocate_or_exit((strlen(text) / 2 + 1) * sizeof(**words));
  int count = 0;
  for (char* word = strtok(text, " \t"); word != nullptr;
       word = strtok(nullptr, " \t"))
    (*words)[count++] = word;
  return count;
}

/* Save the source window's program, compile it if it is C, and load it.  A
   program that does not compile leaves the loaded one alone. */
static void load_source(void) {
  if (!save_source()) return;
  char source_file[PATH_SIZE];
  char assembly_file[PATH_SIZE + 16];
  snprintf(source_file,
           sizeof source_file,
           "%s/%s",
           PROGRAMS_DIRECTORY,
           source_name);
  const bool is_c = ends_with(source_name, ".c");
  if (is_c) {
    snprintf(assembly_file,
             sizeof assembly_file,
             "%.*s.spimcc.asm",
             (int)(strlen(source_file) - strlen(".c")),
             source_file);
    text_buffer message = {};
    const bool compiled =
        compile_spimc(source_file, assembly_file, &message, &problem_line);
    snprintf(source_problem, sizeof source_problem, "%s", text_of(&message));
    free(message.text);
    forget_compiled();
    compiled_text = strdup(source_text);
    is_editing = false;
    c_line_to_scroll_to = problem_line;
    if (!compiled) return;
  } else {
    forget_compiled();
    snprintf(assembly_file, sizeof assembly_file, "%s", source_file);
  }
  const char* const folder =
      source_folder[0] != '\0' ? source_folder : PROGRAMS_DIRECTORY;
  if (chdir(folder) != 0) perror(folder);
  char words[LINE_SIZE];
  memcpy(words, source_arguments, sizeof words);
  const char** arguments = nullptr;
  const int argument_count = split_words(words, &arguments);
  open_with_shared_files(assembly_file, argument_count, arguments);
  free(arguments);
  int count = 0;
  const session_file* const files = session_program(&count);
  if (is_c && count > 0 && compiled_text != nullptr)
    c_lines = find_c_lines(compiled_text, &files[count - 1]);
  take_program();
}

/* The lines of the C that was compiled, those of the next instruction and of
   the step shown marked, or that of the error. */
static void draw_compiled_lines(void) {
  const session_state* const state = session_get_state();
  const int next = c_line_of(state->next);
  const int shown =
      state->step != nullptr
          ? c_line_of((source_place){.file = state->step->facts.file,
                                     .line = state->step->facts.line})
          : 0;
  if (!gui_begin_table("lines", 2, GUI_TABLE_FIT)) return;
  int number = 1;
  for (const char* line = compiled_text; line != nullptr; number++) {
    const size_t length = strcspn(line, "\n");
    gui_table_next_row();
    if (number == next) {
      gui_table_color_row(NEXT_ROW);
    } else if (number == shown) {
      gui_table_color_row(SHOWN_ROW);
    } else {
      /* An ordinary line. */
    }
    if (number == c_line_to_scroll_to) {
      gui_scroll_here(0.4F);
      c_line_to_scroll_to = 0;
    }
    gui_table_next_column();
    gui_text_colored(number == problem_line ? PROBLEM : QUIET,
                     formatted("%4d ", number));
    gui_table_next_column();
    gui_text_colored(number == problem_line ? PROBLEM : PLAIN,
                     without_tabs(formatted("%.*s", (int)length, line)));
    line = line[length] == '\n' ? line + length + 1 : nullptr;
  }
  gui_end_table();
}

/* Write a program, compile it, and follow it while it is stepped. */
static void draw_source(void) {
  const bool is_c = ends_with(source_name, ".c");
  if (gui_button(is_c ? "Compile and load" : "Load")) load_source();
  gui_same_line(-1.0F);
  if (gui_button("Save") && save_source())
    snprintf(source_problem,
             sizeof source_problem,
             "Saved in %s.",
             PROGRAMS_DIRECTORY);
#ifdef __EMSCRIPTEN__
  gui_same_line(-1.0F);
  if (gui_button("Download") && save_source()) download_program(source_name);
#endif
  if (compiled_text != nullptr) {
    gui_same_line(-1.0F);
    if (gui_button(is_editing ? "Show the lines" : "Edit"))
      is_editing = !is_editing;
  }
  gui_set_next_item_width(gui_available_width() * 0.4F);
  gui_input_text("Name", source_name, sizeof source_name);
  gui_same_line(-1.0F);
  gui_set_next_item_width(gui_available_width() * 0.6F);
  gui_input_text("Arguments", source_arguments, sizeof source_arguments);
  if (source_problem[0] != '\0')
    gui_text_colored(
        PROBLEM,
        problem_line > 0
            ? formatted("Line %d: %s", problem_line, source_problem)
            : source_problem);
  if (is_editing || compiled_text == nullptr) {
    gui_input_source("##source", source_text, sizeof source_text, -1.0F);
  } else {
    if (gui_begin_child("compiled", 0.0F)) draw_compiled_lines();
    gui_end_child();
  }
}

/* ------------ the menus ------------ */

/* A menu for each topic of the examples that spimcc can compile. */
static void draw_c_menu(void) {
  int next = 0;
  while (next < c_program_count) {
    const char* const topic = c_programs[next].topic;
    const bool open = gui_begin_menu(topic);
    while (next < c_program_count &&
           strcmp(c_programs[next].topic, topic) == 0) {
      const c_program* const program = &c_programs[next];
      gui_push_id_number(next);
      if (open && gui_menu_item(file_name(program->file), false)) {
        text_buffer arguments = {};
        for (int i = 0; i < program->argument_count; i++)
          text_append_format(&arguments,
                             "%s%s",
                             i > 0 ? " " : "",
                             program->arguments[i]);
        char path[PATH_SIZE];
        char folder[PATH_SIZE];
        snprintf(path, sizeof path, "%s/%s", EXAMPLES_DIRECTORY, program->file);
        snprintf(folder,
                 sizeof folder,
                 "%.*s",
                 (int)(strrchr(path, '/') - path),
                 path);
        edit_file(path, text_of(&arguments), folder, false);
        free(arguments.text);
      }
      gui_pop_id();
      next++;
    }
    if (open) gui_end_menu();
  }
}

/* The user's own programs, to edit. */
static void draw_programs_menu(void) {
  int count = 0;
  const char* const* const names = list_programs(&count);
  int shown = 0;
  for (int i = 0; i < count; i++) {
    /* What was compiled is made again from its C. */
    if (ends_with(names[i], ".spimcc.asm") ||
        (!ends_with(names[i], ".c") && !ends_with(names[i], ".asm")))
      continue;
    shown++;
    if (gui_menu_item(names[i], false))
      edit_file(formatted("%s/%s", PROGRAMS_DIRECTORY, names[i]), "", "", true);
  }
  if (shown == 0) gui_text_colored(QUIET, "None yet.");
}

/* A menu for each topic of the examples. */
static void draw_demo_menu(void) {
  int next = 0;
  while (next < demo_program_count) {
    /* The demos of a topic are together. */
    const char* const topic = demo_programs[next].topic;
    const bool open = gui_begin_menu(topic);
    while (next < demo_program_count &&
           strcmp(demo_programs[next].topic, topic) == 0) {
      const demo_program* const demo = &demo_programs[next];
      if (open) {
        text_buffer label = {};
        text_append_format(&label, "%s", demo->name);
        for (int i = 0; i < demo->argument_count; i++)
          text_append_format(&label, " %s", demo->arguments[i]);
        gui_push_id_number(next);
        if (gui_menu_item(text_of(&label), false)) load_demo(demo);
        gui_pop_id();
        free(label.text);
      }
      next++;
    }
    if (open) gui_end_menu();
  }
}

/* The settings in the menu's order.  `quiet` changes nothing a window
   shows, so it is not among them. */
static const struct {
  const char* name;
  const char* label;
} setting_labels[] = {
    {.name = "delayed_branches", .label = "Delayed branches"},
    {.name = "delayed_loads", .label = "Delayed loads"},
    {.name = "pseudo", .label = "Accept pseudo-instructions"},
    {.name = "bare", .label = "Bare machine (as the hardware is)"},
    {.name = "mapped_io", .label = "Memory-mapped input and output"},
    {.name = "handler", .label = "Load the exception handler"},
    {.name = "startup", .label = "Show the startup code"},
};

static void draw_settings_menu(void) {
  gui_text_colored(QUIET, "A change restarts the program.");
  for (size_t i = 0; i < sizeof setting_labels / sizeof setting_labels[0];
       i++) {
    for (int j = 0; j < SESSION_SETTING_COUNT; j++) {
      const session_setting* const setting = &session_settings[j];
      if (strcmp(setting->name, setting_labels[i].name) == 0 &&
          gui_menu_item(setting_labels[i].label, *setting->value)) {
        *setting->value = !*setting->value;
        do_restart();
      }
    }
  }
}

/* A menu item that turns *VALUE on and off. */
static void draw_switch(const char* label, bool* value) {
  if (gui_menu_item(label, *value)) *value = !*value;
}

static void draw_menu(void) {
  if (!gui_begin_main_menu_bar()) return;
  if (gui_begin_menu("File")) {
    if (gui_begin_menu("Demos")) {
      draw_demo_menu();
      gui_end_menu();
    }
    if (gui_begin_menu("C demos")) {
      draw_c_menu();
      gui_end_menu();
    }
    if (gui_begin_menu("My programs")) {
      draw_programs_menu();
      gui_end_menu();
    }
    if (gui_menu_item("New C program", false))
      edit_text(NEW_C_PROGRAM, "program.c", "", "", false);
    if (gui_menu_item("New assembly program", false))
      edit_text(NEW_ASSEMBLY_PROGRAM, "program.asm", "", "", false);
#ifdef __EMSCRIPTEN__
    if (gui_menu_item("Upload to My programs...", false)) upload_programs();
#endif
    if (gui_menu_item("Open...", false)) show_open = true;
#ifndef __EMSCRIPTEN__
    if (gui_menu_item("Quit", false)) gui_quit();
#endif
    gui_end_menu();
  }
  if (gui_begin_menu("Settings")) {
    draw_settings_menu();
    gui_end_menu();
  }
  if (gui_begin_menu("View")) {
    draw_switch("Practice: hide what each step did", &practice);
    draw_switch("Addresses in the program", &show_addresses);
    draw_switch("What the assembler did", &show_assembler);
    draw_switch("Source: write a program", &show_source);
    gui_end_menu();
  }
  if (gui_begin_menu("Help")) {
    if (gui_menu_item("All explanations", false)) explain_page("table:start");
    static const char* const ids[] = {"term:stack",
                                      "term:segments",
                                      "table:instructions"};
    for (size_t i = 0; i < sizeof ids / sizeof ids[0]; i++) {
      const explanation_page* const page = find_page(ids[i]);
      if (page != nullptr && gui_menu_item(page->title, false))
        explain_page(ids[i]);
    }
    gui_end_menu();
  }
  gui_end_main_menu_bar();
}

/* Name a program and its arguments. */
static void draw_open(void) {
  gui_input_text("Program", open_path, sizeof open_path);
  gui_input_text("Arguments", open_arguments, sizeof open_arguments);
  gui_text_colored(QUIET, "Several files are loaded in the order given.");
  char path_copy[PATH_SIZE];
  char arguments_copy[LINE_SIZE];
  memcpy(path_copy, open_path, sizeof path_copy);
  memcpy(arguments_copy, open_arguments, sizeof arguments_copy);
  const char** files = nullptr;
  const char** arguments = nullptr;
  const int file_count = split_words(path_copy, &files);
  const int argument_count = split_words(arguments_copy, &arguments);
  const char* absent = nullptr;
  for (int i = 0; i < file_count && absent == nullptr; i++) {
    if (access(files[i], R_OK) != 0) absent = files[i];
  }
  if (absent != nullptr) {
    gui_text_colored(PROBLEM, formatted("No such file: %s", absent));
  } else if (file_count > 0 && gui_button("Load")) {
    /* load changes the directory, so the names must not depend on it. */
    char** const full = allocate_or_exit((size_t)file_count * sizeof(*full));
    for (int i = 0; i < file_count; i++) {
      full[i] = realpath(files[i], nullptr);
      if (full[i] == nullptr) full[i] = strdup(files[i]);
    }
    show_open = false;
    load(file_count, (const char* const*)full, argument_count, arguments);
    for (int i = 0; i < file_count; i++) free(full[i]);
    free(full);
  } else {
    /* Nothing named yet, or not asked to load. */
  }
  free(files);
  free(arguments);
}

/* ------------ the program ------------ */

/* One line on what the program is doing. */
static const char* where_it_is(const session_state* state) {
  if (state->viewing < state->step_count)
    return formatted("Looking back: step %d of %d",
                     state->viewing,
                     state->step_count);
  else if (notice[0] != '\0')
    return notice;
  switch (state->status) {
    case SESSION_EMPTY:
      return "Choose a demo in the File menu.";
    case SESSION_NEEDS_INPUT:
      return "The program is waiting for you to type.";
    case SESSION_EXITED:
      return formatted("Finished, with exit status %d.", state->exit_status);
    case SESSION_ERROR:
      return "The program could not go on; see Output.";
    case SESSION_READY:
    default:
      return "";
  }
}

/* The buttons over the program. */
static void draw_controls(void) {
  const session_state* const state = session_get_state();
  const bool ready = state->status == SESSION_READY;
  const bool looking_back = state->viewing < state->step_count;
  const struct {
    const char* label;
    const char* tip;
    bool enabled;
    void (*action)(void);
  } buttons[] = {
      {.label = "Step",
       .tip = "F10",
       .enabled = ready || looking_back,
       .action = do_step},
      {.label = "Statement",
       .tip = "F11: to the next line of C",
       .enabled = ready,
       .action = do_statement},
      {.label = running ? "Stop" : "Run",
       .tip = "F5",
       .enabled = ready,
       .action = do_run},
      {.label = "Back",
       .tip = "F9: look at the step before",
       .enabled = state->viewing > 1,
       .action = do_back},
      {.label = "Latest",
       .tip = "Stop looking back",
       .enabled = looking_back,
       .action = do_latest},
      {.label = "Restart",
       .tip = "F2",
       .enabled = state->status != SESSION_EMPTY,
       .action = do_restart},
  };
  for (size_t i = 0; i < sizeof buttons / sizeof buttons[0]; i++) {
    gui_begin_disabled(!buttons[i].enabled);
    if (gui_button(buttons[i].label)) buttons[i].action();
    gui_end_disabled();
    gui_set_tooltip(buttons[i].tip);
    gui_same_line(-1.0F);
  }
  gui_text_colored(QUIET, where_it_is(session_get_state()));
}

static bool is_at(source_place place, int file, int line) {
  return place.file == file && place.line == line;
}

static bool has_breakpoint(const session_state* state, source_place place) {
  for (int i = 0; i < state->breakpoint_count; i++) {
    if (is_at(state->breakpoints[i], place.file, place.line)) return true;
  }
  return false;
}

/* Line NUMBER of FILE; a click on its number sets a breakpoint. */
static void draw_source_line(const session_file* file, int number) {
  const session_line* const line = &file->lines[number - 1];
  const session_state* const state = session_get_state();
  const source_place place = {.file = file->file, .line = number};
  gui_table_next_row();
  if (is_at(state->next, place.file, place.line)) {
    gui_table_color_row(NEXT_ROW);
  } else if (state->step != nullptr && state->step->facts.file == place.file &&
             state->step->facts.line == place.line) {
    gui_table_color_row(SHOWN_ROW);
  } else {
    /* An ordinary line. */
  }
  if (is_marked() && is_at(marked_line, place.file, place.line))
    gui_table_color_row(MARKED);
  if (is_at(scroll_to, place.file, place.line)) {
    gui_scroll_here(0.5F);
    scroll_to = (source_place){};
  }
  gui_table_next_column();
  gui_push_id_number(number);
  if (line->address != 0) {
    const bool stops = has_breakpoint(state, place);
    if (gui_selectable(stops ? PROBLEM : QUIET,
                       formatted("%c%4d ", stops ? '*' : ' ', number)))
      session_toggle_breakpoint(place);
    gui_set_tooltip("Click: breakpoint.  Right-click: run to here.");
    if (gui_is_item_right_clicked()) {
      session_run_to(place);
      take_state();
    }
  } else {
    gui_text_colored(QUIET, formatted(" %4d ", number));
  }
  if (show_addresses) {
    gui_table_next_column();
    if (line->address != 0)
      link_address(QUIET, formatted("%08x", line->address), line->address);
  }
  gui_table_next_column();
  const char* const text = without_tabs(line->text);
  gui_text_colored(text[strspn(text, " ")] == '#' ? QUIET : PLAIN, text);
  gui_pop_id();
}

/* The source, with the next line and the shown step's line marked. */
static void draw_program(void) {
  draw_controls();
  gui_separator();
  if (gui_begin_child("source", 0.0F)) {
    int count = 0;
    const session_file* const files = session_program(&count);
    int shown = 0;
    for (int i = 0; i < count; i++) {
      if (session_shows_file(&files[i])) shown++;
    }
    for (int i = 0; i < count; i++) {
      if (!session_shows_file(&files[i])) continue;
      if (shown > 1) gui_separator_text(file_name(files[i].name));
      if (gui_begin_table(formatted("lines%d", files[i].file),
                          show_addresses ? 3 : 2,
                          GUI_TABLE_FIT)) {
        for (int line = 1; line <= files[i].line_count; line++)
          draw_source_line(&files[i], line);
        gui_end_table();
      }
    }
  }
  gui_end_child();
}

/* ------------ this step ------------ */

/* The instruction as written, its name and operands linked. */
static void draw_instruction(const session_step* step) {
  /* The operation as the source has it, which may be a
     pseudo-instruction. */
  const char* const mnemonic = step->operands->mnemonic;
  gui_push_id("instruction");
  link_to(mnemonic, formatted("instr:%s", mnemonic));
  for (int i = 0; i < step->operands->count; i++) {
    const operand* const the_operand = &step->operands->operands[i];
    const char* const texts[] = {the_operand->text,
                                 step->operand_names[i][0] != '\0'
                                     ? formatted("(%s)", step->operand_names[i])
                                     : ""};
    char page[SESSION_PAGE_SIZE];
    const char* const page_id = session_operand_page(the_operand, page);
    const memory_address address = session_operand_address(step, i);
    gui_push_id_number(i);
    for (size_t j = 0; j < 2 && texts[j][0] != '\0'; j++) {
      gui_same_line(-1.0F);
      if (page_id == page) /* it is a register's */
        link_register(texts[j], the_operand->register_number);
      else if (address != 0)
        link_address(LINK, texts[j], address);
      else if (j == 0)
        link_to(texts[j], page_id);
      else
        gui_text_colored(QUIET, texts[j]);
    }
    gui_pop_id();
  }
  if (step->facts.part_count > 1) {
    gui_same_line(-1.0F);
    gui_text_colored(QUIET,
                     formatted("  part %d of %d:",
                               step->facts.part,
                               step->facts.part_count));
    gui_same_line(-1.0F);
    draw_linked_line("real",
                     PLAIN,
                     step->facts.real_text,
                     SESSION_TEXT_PROGRAM,
                     false);
    gui_same_line(-1.0F);
    link_to("why?", "term:pseudo-instruction");
  }
  const source_place place = {.file = step->facts.file,
                              .line = step->facts.line};
  if (has_line(place)) {
    gui_same_line(-1.0F);
    if (gui_link(QUIET, formatted("line %d", place.line))) show_line(place);
    gui_set_tooltip("Show it in the program");
  }
  gui_pop_id();
}

/* The low WIDTH bits of VALUE as digits. */
static const char* binary_digits(uint32_t value, int width) {
  static char digits[33];
  for (int i = 0; i < width; i++)
    digits[i] = (value >> (width - 1 - i) & 1) != 0 ? '1' : '0';
  digits[width] = '\0';
  return digits;
}

/* The instruction's 32 bits, a column for each field. */
static void draw_bits(const session_step* step) {
  int count = 0;
  const session_field* const fields =
      session_format_fields(step->format, &count);
  if (count == 0) {
    gui_text(formatted("bits  %s", binary_digits(step->encoding, 32)));
    return;
  }
  if (gui_begin_table("bits", count, GUI_TABLE_FIT_GRID)) {
    for (int i = 0; i < count; i++) {
      gui_table_next_column();
      link_to(fields[i].name, formatted("field:%s", fields[i].name));
    }
    for (int i = 0; i < count; i++) {
      gui_table_next_column();
      gui_text(binary_digits(session_field_value(&fields[i], step->encoding),
                             fields[i].high - fields[i].low + 1));
    }
    for (int i = 0; i < count; i++) {
      gui_table_next_column();
      gui_text(
          formatted("%u", session_field_value(&fields[i], step->encoding)));
    }
    gui_end_table();
  }
  const char* const format = session_format_name(step->format);
  link_to(formatted("%s-type", format), formatted("format:%s", format));
}

/* The machine's side of the step. */
static void draw_detail(const session_step* step) {
  const step_facts* const facts = &step->facts;
  link_address(LINK,
               formatted("%08x", facts->program_counter),
               facts->program_counter);
  gui_same_line(-1.0F);
  draw_linked_line("real",
                   PLAIN,
                   facts->real_text,
                   SESSION_TEXT_PROGRAM,
                   false);
  for (int i = 0; i < facts->read_count; i++) {
    const register_fact* const read = &facts->reads[i];
    gui_push_id(formatted("read%d", i));
    gui_text("read   ");
    gui_same_line(0.0F);
    link_register(register_written_name(read->number), read->number);
    gui_same_line(0.0F);
    gui_text(" = ");
    gui_same_line(0.0F);
    draw_value(PLAIN, (uint32_t)read->before, register_form);
    gui_pop_id();
  }
  for (int i = 0; i < facts->write_count; i++) {
    const register_fact* const written = &facts->writes[i];
    gui_push_id(formatted("wrote%d", i));
    gui_text("wrote  ");
    gui_same_line(0.0F);
    link_register(register_written_name(written->number), written->number);
    gui_same_line(0.0F);
    gui_text(": ");
    gui_same_line(0.0F);
    gui_push_id("before");
    draw_value(PLAIN, (uint32_t)written->before, register_form);
    gui_pop_id();
    gui_same_line(0.0F);
    gui_text(" -> ");
    gui_same_line(0.0F);
    draw_value(PLAIN, (uint32_t)written->after, register_form);
    gui_pop_id();
  }
  if (facts->reads_memory || facts->writes_memory) {
    gui_text(formatted("%s  %d bytes at ",
                       facts->writes_memory ? "wrote" : "read ",
                       facts->memory_width));
    gui_same_line(0.0F);
    gui_push_id("memory");
    link_address(LINK,
                 formatted("%08x%s",
                           facts->memory_address,
                           step->memory_name[0] != '\0'
                               ? formatted(" (%s)", step->memory_name)
                               : ""),
                 facts->memory_address);
    gui_pop_id();
  }
  draw_bits(step);
  gui_text_wrapped(step->detail + strspn(step->detail, " \n"));
}

/* What the shown step did: the C, the change, and one sentence. */
static void draw_step(void) {
  const session_step* const step = session_get_state()->step;
  if (step == nullptr) {
    gui_text_wrapped("Press Step to run the first instruction.");
    return;
  } else if (practice && revealed != step->number) {
    gui_text(session_step_text(step));
    gui_text_wrapped("What did it change? Look at the registers and memory.");
    if (gui_button("Show me")) revealed = step->number;
    return;
  } else {
    /* It is shown in full, below. */
  }
  if (step->statement[0] != '\0') {
    gui_text_colored(QUIET, "C statement");
    gui_same_line(-1.0F);
    gui_text_wrapped(step->statement);
  }
  draw_instruction(step);
  if (session_step_c(step)[0] != '\0') {
    draw_linked_line("c",
                     STRONG,
                     session_step_c(step),
                     SESSION_TEXT_STEP,
                     true);
  }
  if (session_step_changed(step)[0] != '\0') {
    gui_text_colored(CHANGED, "=> ");
    gui_same_line(0.0F);
    draw_linked_text("changed",
                     CHANGED,
                     session_step_changed(step),
                     SESSION_TEXT_STEP,
                     false);
  }
  const int call = step->facts.is_syscall ? step->facts.syscall_number : -1;
  const char* const call_id = formatted("syscall:%d", call);
  const explanation_page* const call_page = find_page(call_id);
  const explanation_page* const page =
      call_page != nullptr
          ? call_page
          : find_page(formatted("instr:%s", step->operands->mnemonic));
  if (page != nullptr) draw_paragraph("summary", page->summary);
  if (call_page != nullptr)
    link_to(formatted("system call %d", call), call_page->id);
  if (step->facts.raised_exception)
    gui_text_colored(PROBLEM, "It raised an exception; see Output.");
  if (step->facts.in_delay_slot)
    link_to("It ran in a delay slot.", "term:delay-slot");
  if (gui_collapsing_header("In detail")) {
    gui_push_id("detail");
    draw_detail(step);
    gui_pop_id();
  }
}

/* ------------ output ------------ */

/* What the program printed, what the simulator said, and the input line. */
static void draw_output(void) {
  const session_state* const state = session_get_state();
  if (gui_begin_child("printed", -gui_line_height())) {
    gui_push_text_wrap();
    gui_text(state->output);
    gui_pop_text_wrap();
    if (state->messages[0] != '\0')
      draw_linked_text("messages",
                       PROBLEM,
                       state->messages,
                       SESSION_TEXT_MESSAGE,
                       true);
    if (gui_is_scrolled_to_end()) gui_scroll_here(1.0F);
  }
  gui_end_child();
  gui_set_next_item_width(gui_available_width() * 0.6F);
  if (gui_input_line("##input",
                     state->status == SESSION_NEEDS_INPUT
                         ? "The program is waiting: type here, then Enter"
                         : "Input",
                     typed,
                     sizeof typed)) {
    session_input(typed, strlen(typed));
    session_input("\n", 1);
    typed[0] = '\0';
    take_state();
    gui_keep_focus();
  }
  gui_same_line(-1.0F);
  if (gui_button("End of input")) {
    session_end_input();
    take_state();
  }
  gui_set_tooltip("Ctrl-D in a terminal: there is nothing more to read.");
}

/* ------------ registers and memory ------------ */

/* True when the shown step wrote register NUMBER. */
static bool step_wrote(const session_step* step, int number) {
  for (int i = 0; step != nullptr && i < step->facts.write_count; i++) {
    if (step->facts.writes[i].number == number) return true;
  }
  return false;
}

/* The explanation page of register NUMBER. */
static const char* register_page(int number) {
  switch (number) {
    case 0:
      return "reg:r0";
    case GENERAL_PURPOSE_REGISTER_COUNT:
      return "term:program-counter";
    case GENERAL_PURPOSE_REGISTER_COUNT + 1:
    case GENERAL_PURPOSE_REGISTER_COUNT + 2:
      return "term:hi-lo";
    default:
      return formatted("reg:%s", register_name(number));
  }
}

constexpr int RETURN_ADDRESS_REGISTER = 31; /* $ra */

/* True for a register that holds an address, which is no use in decimal. */
static bool holds_address(int number) {
  switch (number) {
    case GLOBAL_POINTER_REGISTER:
    case STACK_POINTER_REGISTER:
    case FRAME_POINTER_REGISTER:
    case RETURN_ADDRESS_REGISTER:
    case GENERAL_PURPOSE_REGISTER_COUNT:
      return true;
    default:
      return false;
  }
}

/* Every register; the ones the shown step wrote stand out. */
static void draw_registers(void) {
  register_form =
      (value_form)choose("##form", (int)register_form, form_names, FORM_COUNT);
  const session_step* const step = session_get_state()->step;
  const uint32_t* const values = shown_registers();
  /* In binary a value needs the whole width. */
  const int across = register_form == FORM_BINARY ? 1 : 2;
  if (gui_begin_child("all", 0.0F) &&
      gui_begin_table("registers", across, GUI_TABLE_PLAIN)) {
    const int rows = (SESSION_REGISTER_COUNT + across - 1) / across;
    for (int i = 0; i < rows * across; i++) {
      gui_table_next_column();
      const int number = i / across + i % across * rows;
      if (number >= SESSION_REGISTER_COUNT) continue;
      gui_push_id_number(number);
      if (number == marked_register && is_marked())
        gui_table_color_cell(MARKED);
      link_to(register_written_name(number), register_page(number));
      if (number == marked_register && scroll_to_register) {
        gui_scroll_here(0.5F);
        scroll_to_register = false;
      }
      gui_same_line_at(gui_length(60.0F));
      const value_form form =
          register_form == FORM_DECIMAL && holds_address(number)
              ? FORM_HEX
              : register_form;
      draw_value(step_wrote(step, number) ? CHANGED : PLAIN,
                 values[number],
                 form);
      gui_pop_id();
    }
    gui_end_table();
  }
  gui_end_child();
}

/* A table of the words of memory. */
static void draw_words(const session_words* words) {
  const session_state* const state = session_get_state();
  const step_facts* const facts =
      state->step != nullptr ? &state->step->facts : nullptr;
  const bool touches =
      facts != nullptr && (facts->reads_memory || facts->writes_memory);
  if (words->count == 0) {
    gui_text_colored(QUIET, "Nothing there.");
    return;
  } else if (!gui_begin_table("words", 3, GUI_TABLE_FIT_ROWS)) {
    return; /* scrolled out of sight */
  } else {
    /* It is drawn below. */
  }
  for (size_t i = 0; i < words->count; i++) {
    /* The stack has its highest address on top. */
    const session_word* const word =
        &words->words[region == REGION_STACK ? words->count - 1 - i : i];
    gui_push_id_number((int)i);
    gui_table_next_column();
    gui_text_colored(QUIET, formatted("%08x", word->address));
    if (word->address == marked_address && is_marked())
      gui_table_color_row(MARKED);
    if (word->address == marked_address && scroll_to_address) {
      gui_scroll_here(0.5F);
      scroll_to_address = false;
    }
    gui_table_next_column();
    if (word->text != nullptr) {
      if (gui_link(LINK,
                   formatted("%.*s", length_of_line(word->text), word->text))) {
        const session_location location = session_locate(word->address);
        free(location.word.text);
        show_line(location.place);
      }
      gui_set_tooltip("Show its line in the program");
    } else {
      draw_value(touches && word->address == (facts->memory_address & ~3U)
                     ? CHANGED
                     : PLAIN,
                 word->value,
                 memory_form);
    }
    gui_table_next_column();
    const bool is_stack_top =
        state->registers[STACK_POINTER_REGISTER] == word->address;
    const bool is_frame =
        state->registers[FRAME_POINTER_REGISTER] == word->address;
    if (scroll_stack && is_stack_top) {
      gui_scroll_here(0.7F);
      scroll_stack = false;
    }
    gui_text(word->name);
    if (region == REGION_STACK && is_stack_top) {
      gui_same_line(-1.0F);
      link_register("<- $sp", STACK_POINTER_REGISTER);
    }
    if (region == REGION_STACK && is_frame) {
      gui_same_line(-1.0F);
      link_register("<- $fp", FRAME_POINTER_REGISTER);
    }
    gui_pop_id();
  }
  gui_end_table();
}

/* One region of memory. */
static void draw_memory(void) {
  gui_begin_disabled(views_behind_count == 0);
  if (gui_button("Back")) show_memory_behind();
  gui_end_disabled();
  gui_set_tooltip("What was here before the last link");
  gui_same_line(-1.0F);
  const int before = region;
  region = choose("##region", region, region_names, REGION_COUNT);
  if (region != before) {
    memory_has_margins = false;
    scroll_stack = true;
  }
  gui_same_line(-1.0F);
  memory_form =
      (value_form)choose("##form", (int)memory_form, form_names, FORM_COUNT);
  const char* name = region_names[region];
  if (region == REGION_ADDRESS) {
    gui_set_next_item_width(gui_length(130.0F));
    if (gui_input_hexadecimal("hex", address_typed, sizeof address_typed) ||
        region != before)
      mark_address((memory_address)strtoul(address_typed, nullptr, 16));
    name = address_typed[0] != '\0' ? address_typed : "0";
  }
  if (region == REGION_STACK) link_to("It grows downward", "term:stack");
  const session_state* const state = session_get_state();
  if (state->viewing < state->step_count)
    gui_text_colored(QUIET, "Memory as it is now, not at the step shown.");
  if (gui_begin_child("words", 0.0F)) {
    const float margin = memory_has_margins ? gui_view_height() / 2.0F : 0.0F;
    session_words words;
    if (scroll_memory_back)
      gui_scroll_to(memory_scrolled);
    else
      memory_scrolled = gui_scrolled();
    scroll_memory_back = false;
    if (margin > 0.0F) gui_leave_space(margin);
    if (session_memory(name, &words))
      draw_words(&words);
    else
      gui_text_colored(PROBLEM, "Not an address.");
    if (margin > 0.0F) gui_leave_space(margin);
    session_free_words(&words);
  }
  gui_end_child();
}

/* ------------ the other windows ------------ */

/* The syntax tree the assembler built, and what it put where. */
static void draw_assembler(void) {
  if (!gui_begin_tab_bar("views")) return;
  const struct {
    const char* title;
    const char* text;
  } views[] = {{.title = "Syntax tree", .text = session_tree()},
               {.title = "Listing", .text = session_listing()}};
  for (size_t i = 0; i < sizeof views / sizeof views[0]; i++) {
    if (gui_begin_tab_item(views[i].title)) {
      if (gui_begin_child(views[i].title, 0.0F))
        draw_linked_text("text",
                         PLAIN,
                         views[i].text,
                         SESSION_TEXT_PROGRAM,
                         false);
      gui_end_child();
      gui_end_tab_item();
    }
  }
  gui_end_tab_bar();
}

/* What is in the explanation window SHOWN. */
static void draw_page(explanation* shown) {
  gui_begin_disabled(shown->at == 0);
  if (gui_button("Back")) shown->at--;
  gui_end_disabled();
  gui_same_line(-1.0F);
  link_to("All explanations", "table:start");
  gui_same_line(-1.0F);
  gui_text_colored(QUIET, "Ctrl-click opens a link in a new window");
  gui_separator();
  const explanation_page* const page = shown->trail[shown->at];
  if (gui_begin_child(formatted("text%s", page->id), 0.0F)) {
    draw_paragraph("summary", page->summary);
    for (int i = 0; page->paragraphs[i] != nullptr; i++) {
      gui_spacing();
      draw_paragraph(formatted("paragraph%d", i), page->paragraphs[i]);
    }
    if (page->row_count > 0 &&
        gui_begin_table("table", page->column_count, GUI_TABLE_PLAIN)) {
      for (int i = 0; i < page->column_count; i++)
        gui_table_set_up_column(page->cells[i]);
      gui_table_headings();
      for (int i = page->column_count; i < page->row_count * page->column_count;
           i++) {
        gui_table_next_column();
        draw_paragraph(formatted("cell%d", i), page->cells[i]);
      }
      gui_end_table();
    }
    if (page->see[0] != nullptr) {
      gui_spacing();
      text_buffer links = {};
      text_append_format(&links, "See also: ");
      for (int i = 0; page->see[i] != nullptr; i++) {
        const explanation_page* const other = find_page(page->see[i]);
        if (other == nullptr) continue;
        /* The title up to its colon. */
        text_append_format(&links,
                           "%s[[%s|%.*s]]",
                           i > 0 ? ", " : "",
                           other->id,
                           (int)strcspn(other->title, ":"),
                           other->title);
      }
      draw_paragraph("see", text_of(&links));
      free(links.text);
    }
  }
  gui_end_child();
}

/* The explanation windows; closing one forgets its trail. */
static void draw_explanations(gui_size area) {
  for (int i = 0; i < EXPLANATION_MAX; i++) {
    explanation* const shown = &explanations[i];
    if (shown->id == 0) continue;
    const float shift = gui_length(30.0F * (float)i);
    gui_place_next_window(
        (gui_size){.x = area.x * 0.30F + shift, .y = gui_length(90.0F) + shift},
        (gui_size){.x = area.x * 0.42F, .y = area.y * 0.5F});
    if (explanation_to_focus == shown) {
      gui_focus_next_window();
      explanation_to_focus = nullptr;
    }
    bool open = true;
    /* What follows ### is the window's identity, so it stays put as its
       pages change. */
    if (gui_begin(formatted("%s###explain%d",
                            shown->trail[shown->at]->title,
                            shown->id),
                  &open))
      draw_page(shown);
    gui_end();
    if (!open) shown->id = 0;
  }
}

/* Draw one window.  OPEN is null, or set to false by its close button. */
static void draw_window(const char* title,
                        gui_size position,
                        gui_size size,
                        void (*draw)(void),
                        bool* open) {
  gui_place_next_window(position, size);
  if (window_to_raise != nullptr && strcmp(title, window_to_raise) == 0) {
    gui_raise_next_window();
    window_to_raise = nullptr;
  } else if (raises_program && strcmp(title, "Program") == 0) {
    gui_raise_next_window();
    raises_program = false;
  } else {
    /* It stays where it is. */
  }
  if (gui_begin(title, open)) draw();
  gui_end();
}

/* The keyboard shortcuts, except while something is being typed. */
static void do_keys(void) {
  static const struct {
    gui_key key;
    void (*action)(void);
  } shortcuts[] = {
      {.key = GUI_KEY_F10, .action = do_step},
      {.key = GUI_KEY_F11, .action = do_statement},
      {.key = GUI_KEY_F5, .action = do_run},
      {.key = GUI_KEY_F9, .action = do_back},
      {.key = GUI_KEY_F2, .action = do_restart},
  };
  if (gui_is_typing()) return;
  for (size_t i = 0; i < sizeof shortcuts / sizeof shortcuts[0]; i++) {
    if (gui_is_key_pressed(shortcuts[i].key)) shortcuts[i].action();
  }
}

/* Run the program if it is running, and draw everything. */
static void frame(void) {
  run_a_while();
  do_keys();
  draw_menu();
  const float top = gui_menu_height();
  const gui_size display = gui_display_size();
  const gui_size area = {.x = display.x, .y = display.y - top};
  const float left = area.x * 0.46F;
  const float middle = area.x * 0.27F;
  const float lower = top + area.y * 0.40F;
  draw_window("Program",
              (gui_size){.x = 0.0F, .y = top},
              (gui_size){.x = left, .y = area.y * 0.72F},
              draw_program,
              nullptr);
  draw_window("Output",
              (gui_size){.x = 0.0F, .y = top + area.y * 0.72F},
              (gui_size){.x = left, .y = area.y * 0.28F},
              draw_output,
              nullptr);
  draw_window("This step",
              (gui_size){.x = left, .y = top},
              (gui_size){.x = area.x - left, .y = area.y * 0.40F},
              draw_step,
              nullptr);
  draw_window("Registers",
              (gui_size){.x = left, .y = lower},
              (gui_size){.x = middle, .y = area.y * 0.60F},
              draw_registers,
              nullptr);
  draw_window("Memory",
              (gui_size){.x = left + middle, .y = lower},
              (gui_size){.x = area.x - left - middle, .y = area.y * 0.60F},
              draw_memory,
              nullptr);
  if (show_assembler)
    draw_window("What the assembler did",
                (gui_size){.x = area.x * 0.15F, .y = top + gui_length(60.0F)},
                (gui_size){.x = area.x * 0.6F, .y = area.y * 0.7F},
                draw_assembler,
                &show_assembler);
  if (show_open)
    draw_window("Open a program",
                (gui_size){.x = area.x * 0.25F, .y = top + gui_length(120.0F)},
                (gui_size){.x = area.x * 0.5F, .y = gui_length(190.0F)},
                draw_open,
                &show_open);
  if (show_source)
    draw_window("Source",
                (gui_size){.x = left, .y = lower},
                (gui_size){.x = area.x - left, .y = area.y * 0.60F},
                draw_source,
                &show_source);
  draw_explanations(area);
}

int main(int argc, char** argv) {
  int file_count = 0;
  while (file_count < argc - 1 && strcmp(argv[1 + file_count], "--") != 0) {
    const char* const name = argv[1 + file_count];
    if (name[0] == '-') {
      fprintf(stderr,
              "usage: spimulator-c-gui [PROGRAM.asm ... [-- ARGUMENT ...]]\n");
      return 2;
    } else if (access(name, R_OK) != 0) {
      perror(name);
      return 2;
    } else {
      file_count++;
    }
  }
  session_initialize();
  if (file_count > 0) {
    char** const files = allocate_or_exit((size_t)file_count * sizeof(*files));
    for (int i = 0; i < file_count; i++) {
      files[i] = realpath(argv[1 + i], nullptr);
      if (files[i] == nullptr) {
        perror(argv[1 + i]);
        return 2;
      }
    }
    const int argument_count =
        argc > file_count + 1 ? argc - file_count - 2 : 0;
    load(file_count,
         (const char* const*)files,
         argument_count,
         (const char* const*)argv + file_count + 2);
    for (int i = 0; i < file_count; i++) free(files[i]);
    free(files);
  } else {
    for (int i = 0; i < demo_program_count; i++) {
      if (strcmp(demo_programs[i].name, FIRST_DEMO) == 0) {
        load_demo(&demo_programs[i]);
        break;
      }
    }
  }
  return gui_run("spimulator (C)",
                 (gui_size){.x = 1440.0F, .y = 900.0F},
                 FONT,
                 FONT_SIZE,
                 frame);
}
