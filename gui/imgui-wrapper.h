/* Dear ImGui for C: the part of it that this program uses.

   Dear ImGui is C++ (deps/imgui).  imgui-wrapper.cpp is the only C++ of
   ours; it gives each function here a body of a line or two.  When the
   window needs another widget, add it here and there.  Names follow Dear
   ImGui's, with the prefix gui_, so its documentation applies.

   gui_run opens the window, with SDL2 and OpenGL 3, on a desktop or in a
   browser (Emscripten).
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#ifndef GUI_IMGUI_WRAPPER_H
#define GUI_IMGUI_WRAPPER_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
  float x;
  float y;
} gui_size;

typedef struct {
  float red;
  float green;
  float blue;
} gui_color;

/* ------------ the program's window ------------ */

/* Open a window and call FRAME for each picture until gui_quit is called or
   the window is closed.  FRAME draws with the functions below and returns;
   it must not wait for anything.  FONT_FILE is a TrueType font; the
   built-in one is used when it cannot be read.  Returns the exit status.
   In a browser it does not return. */
int gui_run(const char* title,
            gui_size size,
            const char* font_file,
            float font_size,
            void (*frame)(void));
void gui_quit(void);
/* The room for windows, and the seconds since the program started. */
gui_size gui_display_size(void);
/* LENGTH, made larger if the desktop's settings ask for it.  Every length that
   is a number goes through this; one worked out from another does not. */
float gui_length(float length);
double gui_time(void);

/* ------------ windows and what holds things ------------ */

/* Where the next window goes and how large it is, until it is moved. */
void gui_place_next_window(gui_size position, gui_size size);
void gui_focus_next_window(void);
/* The same, and open it if it is only a title. */
void gui_raise_next_window(void);
/* Always call gui_end.  OPEN is null, or set to false by the window's close
   button. */
bool gui_begin(const char* title, bool* open);
void gui_end(void);
/* Always call gui_end_child.  A HEIGHT below 0 leaves that much free under
   it; 0 takes the rest. */
bool gui_begin_child(const char* id, float height);
void gui_end_child(void);

bool gui_begin_main_menu_bar(void);
void gui_end_main_menu_bar(void);
bool gui_begin_menu(const char* label);
void gui_end_menu(void);
bool gui_menu_item(const char* label, bool selected);

typedef enum {
  GUI_TABLE_PLAIN,    /* columns share the width */
  GUI_TABLE_FIT,      /* each column as wide as what is in it */
  GUI_TABLE_FIT_ROWS, /* the same, every other row shaded */
  GUI_TABLE_FIT_GRID  /* the same, with lines */
} gui_table_style;
bool gui_begin_table(const char* id, int columns, gui_table_style style);
void gui_end_table(void);
void gui_table_next_row(void);
void gui_table_next_column(void);
void gui_table_color_row(gui_color color);
void gui_table_color_cell(gui_color color);
void gui_table_set_up_column(const char* heading);
void gui_table_headings(void);

bool gui_begin_tab_bar(const char* id);
void gui_end_tab_bar(void);
bool gui_begin_tab_item(const char* label);
void gui_end_tab_item(void);

/* ------------ text ------------ */

void gui_text(const char* text);
void gui_text_colored(gui_color color, const char* text);
void gui_text_wrapped(const char* text);
/* Between these, text wraps at the window's edge. */
void gui_push_text_wrap(void);
void gui_pop_text_wrap(void);
float gui_text_width(const char* text);
void gui_separator(void);
void gui_separator_text(const char* text);
void gui_spacing(void);

/* ------------ controls ------------ */

/* What is drawn between these is told apart from the same label elsewhere. */
void gui_push_id(const char* id);
void gui_push_id_number(int id);
void gui_pop_id(void);
void gui_begin_disabled(bool disabled);
void gui_end_disabled(void);

bool gui_button(const char* label);
bool gui_link(gui_color color, const char* text);
bool gui_selectable(gui_color color, const char* text);
bool gui_collapsing_header(const char* label);
bool gui_begin_combo(const char* label, const char* shown);
void gui_end_combo(void);
bool gui_combo_item(const char* text, bool selected);

/* Edit TEXT, which has room for SIZE bytes.  Return true when it changed;
   gui_input_line, when Enter was pressed. */
bool gui_input_text(const char* label, char* text, size_t size);
bool gui_input_hexadecimal(const char* label, char* text, size_t size);
bool gui_input_line(const char* id, const char* hint, char* text, size_t size);
/* Several lines, as tall as gui_begin_child's HEIGHT says. */
bool gui_input_source(const char* id, char* text, size_t size, float height);

/* ------------ the thing drawn last ------------ */

bool gui_is_item_hovered(void);
bool gui_is_item_right_clicked(void);
void gui_set_tooltip(const char* text); /* while it is hovered */
float gui_item_right(void);             /* its right edge on the screen */
/* Give the keyboard back to the box it was typed in. */
void gui_keep_focus(void);

/* ------------ layout ------------ */

/* Put the next thing beside the last, SPACING after it (below 0: as usual). */
void gui_same_line(float spacing);
/* Put it beside the last, at X in the window. */
void gui_same_line_at(float x);
void gui_set_next_item_width(float width);
float gui_available_width(void);
float gui_cursor_screen_x(void);
float gui_line_height(void); /* of a control, with the space under it */
float gui_menu_height(void);
/* Scroll so that the next thing is at PART of the height, 0 the top. */
void gui_scroll_here(float part);
bool gui_is_scrolled_to_end(void);
/* How far the window is scrolled, to scroll back to later. */
float gui_scrolled(void);
void gui_scroll_to(float scrolled);
/* The height of what the window shows at once. */
float gui_view_height(void);
/* Leave HEIGHT free. */
void gui_leave_space(float height);
/* False when a line of text drawn next would be scrolled out of sight. */
bool gui_is_next_line_visible(void);

/* ------------ the keyboard ------------ */

typedef enum {
  GUI_KEY_F2,
  GUI_KEY_F5,
  GUI_KEY_F9,
  GUI_KEY_F10,
  GUI_KEY_F11
} gui_key;
bool gui_is_key_pressed(gui_key key);
bool gui_is_control_held(void);
bool gui_is_typing(void); /* in a box */

#ifdef __cplusplus
}
#endif

#endif
