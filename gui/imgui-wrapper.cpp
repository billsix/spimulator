/* Dear ImGui for C.  See imgui-wrapper.h.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#include "imgui-wrapper.h"

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <map>
#include <set>
#include <string>

#include <SDL.h>

#ifdef __EMSCRIPTEN__
#include <GLES3/gl3.h>
#include <emscripten.h>
#include <emscripten/html5.h>
#else
#include <SDL_opengl.h>
#endif

#include "imgui.h"
#include "imgui_impl_opengl3.h"
#include "imgui_impl_sdl2.h"

namespace {

/* What gui_run needs from one frame to the next. */
struct Program {
  SDL_Window* window = nullptr;
  void (*frame)() = nullptr;
  bool done = false;
};
Program program;

/* Dear ImGui tells widgets apart by ID, and a click on the second of two with
   the same ID is lost.  It warns only about the one under the pointer.  With
   SPIMULATOR_GUI_CHECK_IDS set, every widget of a frame is looked at, each
   pair is reported once on stderr, and collapsed parts are drawn open. */
class IdCheck {
 public:
  [[nodiscard]] bool is_on() const { return on_; }
  void start_frame() { labels_.clear(); }
  /* Look at the widget drawn last. */
  void see_item(const char* label) {
    if (!on_) return;
    const ImGuiID id = ImGui::GetItemID();
    const auto [earlier, is_new] = labels_.try_emplace(id, label);
    if (!is_new && reported_.insert(id).second) {
      std::fprintf(stderr,
                   "Two widgets have the same ID: \"%s\" and \"%s\"\n",
                   earlier->second.c_str(),
                   label);
    }
  }

 private:
  bool on_ = std::getenv("SPIMULATOR_GUI_CHECK_IDS") != nullptr;
  std::map<ImGuiID, std::string> labels_;
  std::set<ImGuiID> reported_;
};
IdCheck id_check;

ImVec4 opaque(gui_color color) {
  return ImVec4(color.red, color.green, color.blue, 1.0F);
}

/* How many of the window's units one of the program's is.  Under Wayland and
   in a browser it is 1: a unit there is already as large as the desktop's
   settings ask for, and holds more than one pixel on a fine display.  Under
   X11 a unit is a pixel, and the settings are only reported. */
float window_scale() {
  return std::clamp(ImGui_ImplSDL2_GetContentScaleForWindow(program.window),
                    1.0F,
                    4.0F);
}

/* Draw one picture. */
void draw_frame() {
#ifdef __EMSCRIPTEN__
  /* The canvas fills the page; keep the window the same size, so that the
     mouse is where it looks. */
  double width = 0.0;
  double height = 0.0;
  if (emscripten_get_element_css_size("#canvas", &width, &height) ==
          EMSCRIPTEN_RESULT_SUCCESS &&
      width > 0.0 && height > 0.0) {
    SDL_SetWindowSize(program.window,
                      static_cast<int>(width),
                      static_cast<int>(height));
  }
#endif
  SDL_Event event;
  while (SDL_PollEvent(&event) != 0) {
    ImGui_ImplSDL2_ProcessEvent(&event);
    if (event.type == SDL_QUIT) {
      program.done = true;
    }
  }
  ImGui_ImplOpenGL3_NewFrame();
  ImGui_ImplSDL2_NewFrame();
  ImGui::NewFrame();
  id_check.start_frame();
  program.frame();
  ImGui::Render();
  const ImGuiIO& io = ImGui::GetIO();
  glViewport(0,
             0,
             static_cast<int>(io.DisplaySize.x * io.DisplayFramebufferScale.x),
             static_cast<int>(io.DisplaySize.y * io.DisplayFramebufferScale.y));
  glClearColor(0.08F, 0.08F, 0.09F, 1.0F);
  glClear(GL_COLOR_BUFFER_BIT);
  ImGui_ImplOpenGL3_RenderDrawData(ImGui::GetDrawData());
  SDL_GL_SwapWindow(program.window);
}

}  // namespace

int gui_run(const char* title,
            gui_size size,
            const char* font_file,
            float font_size,
            void (*frame)(void)) {
  /* sdl2-compat, which is SDL2 on Fedora, otherwise makes a Wayland window's
     unit one pixel, and SDL_WINDOW_ALLOW_HIGHDPI has no effect: everything is
     tiny on a fine display.  Older SDL2 headers have no name for this. */
  SDL_SetHint("SDL_VIDEO_WAYLAND_SCALE_TO_DISPLAY", "0");
  if (SDL_Init(SDL_INIT_VIDEO | SDL_INIT_TIMER) != 0) {
    std::fprintf(stderr, "could not open a display: %s\n", SDL_GetError());
    return 1;
  }
#ifdef __EMSCRIPTEN__
  /* WebGL 2 is OpenGL ES 3; the page is built with IMGUI_IMPL_OPENGL_ES3. */
  const char* const glsl_version = "#version 300 es";
  SDL_GL_SetAttribute(SDL_GL_CONTEXT_PROFILE_MASK, SDL_GL_CONTEXT_PROFILE_ES);
#else
  const char* const glsl_version = "#version 130";
#endif
  SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 3);
  SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 0);
  SDL_GL_SetAttribute(SDL_GL_DOUBLEBUFFER, 1);
  program.window = SDL_CreateWindow(
      title,
      SDL_WINDOWPOS_CENTERED,
      SDL_WINDOWPOS_CENTERED,
      static_cast<int>(size.x),
      static_cast<int>(size.y),
      SDL_WINDOW_OPENGL | SDL_WINDOW_RESIZABLE | SDL_WINDOW_ALLOW_HIGHDPI);
  SDL_GLContext context = nullptr;
  if (program.window != nullptr) {
    context = SDL_GL_CreateContext(program.window);
  }
  if (context == nullptr) {
    std::fprintf(stderr,
                 "could not open an OpenGL 3 window: %s\n",
                 SDL_GetError());
    SDL_Quit();
    return 1;
  }
  SDL_GL_SetSwapInterval(1);

  const float scale = window_scale();
  if (scale > 1.0F) {
    SDL_SetWindowSize(program.window,
                      static_cast<int>(SDL_lroundf(size.x * scale)),
                      static_cast<int>(SDL_lroundf(size.y * scale)));
    SDL_SetWindowPosition(program.window,
                          SDL_WINDOWPOS_CENTERED,
                          SDL_WINDOWPOS_CENTERED);
  }

  ImGui::CreateContext();
  ImGui::GetStyle().ScaleAllSizes(scale);
  ImGui::GetStyle().FontScaleDpi = scale;
  ImGuiIO& io = ImGui::GetIO();
  io.IniFilename = nullptr; /* keep the layout out of the user's files */
  if (SDL_RWops* const file = SDL_RWFromFile(font_file, "rb");
      file != nullptr) {
    SDL_RWclose(file);
    io.Fonts->AddFontFromFileTTF(font_file, font_size);
  }
  ImGui_ImplSDL2_InitForOpenGL(program.window, context);
  ImGui_ImplOpenGL3_Init(glsl_version);

  program.frame = frame;
#ifdef __EMSCRIPTEN__
  /* The browser calls draw_frame when it wants a picture.  This does not
     return, so what the program has set up stays. */
  emscripten_set_main_loop(draw_frame, 0, true);
#else
  while (!program.done) {
    draw_frame();
  }
#endif
  ImGui_ImplOpenGL3_Shutdown();
  ImGui_ImplSDL2_Shutdown();
  ImGui::DestroyContext();
  SDL_GL_DeleteContext(context);
  SDL_DestroyWindow(program.window);
  SDL_Quit();
  return 0;
}

void gui_quit(void) { program.done = true; }

gui_size gui_display_size(void) {
  const ImVec2 size = ImGui::GetMainViewport()->Size;
  return {size.x, size.y};
}

float gui_length(float length) {
  return length * ImGui::GetStyle().FontScaleDpi;
}

double gui_time(void) {
  return static_cast<double>(SDL_GetPerformanceCounter()) /
         static_cast<double>(SDL_GetPerformanceFrequency());
}

/* ------------ windows and what holds things ------------ */

void gui_place_next_window(gui_size position, gui_size size) {
  ImGui::SetNextWindowPos(ImVec2(position.x, position.y),
                          ImGuiCond_FirstUseEver);
  ImGui::SetNextWindowSize(ImVec2(size.x, size.y), ImGuiCond_FirstUseEver);
}

void gui_focus_next_window(void) { ImGui::SetNextWindowFocus(); }

void gui_raise_next_window(void) {
  ImGui::SetNextWindowFocus();
  ImGui::SetNextWindowCollapsed(false);
}

bool gui_begin(const char* title, bool* open) {
  return ImGui::Begin(title, open);
}

void gui_end(void) { ImGui::End(); }

bool gui_begin_child(const char* id, float height) {
  return ImGui::BeginChild(id, ImVec2(0.0F, height));
}

void gui_end_child(void) { ImGui::EndChild(); }

bool gui_begin_main_menu_bar(void) { return ImGui::BeginMainMenuBar(); }

void gui_end_main_menu_bar(void) { ImGui::EndMainMenuBar(); }

bool gui_begin_menu(const char* label) { return ImGui::BeginMenu(label); }

void gui_end_menu(void) { ImGui::EndMenu(); }

bool gui_menu_item(const char* label, bool selected) {
  return ImGui::MenuItem(label, nullptr, selected);
}

bool gui_begin_table(const char* id, int columns, gui_table_style style) {
  ImGuiTableFlags flags = ImGuiTableFlags_None;
  switch (style) {
    case GUI_TABLE_FIT:
      flags = ImGuiTableFlags_SizingFixedFit | ImGuiTableFlags_NoPadInnerX;
      break;
    case GUI_TABLE_FIT_ROWS:
      flags = ImGuiTableFlags_SizingFixedFit | ImGuiTableFlags_RowBg;
      break;
    case GUI_TABLE_FIT_GRID:
      flags = ImGuiTableFlags_SizingFixedFit | ImGuiTableFlags_Borders;
      break;
    case GUI_TABLE_PLAIN:
    default:
      break;
  }
  return ImGui::BeginTable(id, columns, flags);
}

void gui_end_table(void) { ImGui::EndTable(); }

void gui_table_next_row(void) { ImGui::TableNextRow(); }

void gui_table_next_column(void) { ImGui::TableNextColumn(); }

void gui_table_color_row(gui_color color) {
  ImGui::TableSetBgColor(ImGuiTableBgTarget_RowBg0,
                         ImGui::GetColorU32(opaque(color)));
}

void gui_table_color_cell(gui_color color) {
  ImGui::TableSetBgColor(ImGuiTableBgTarget_CellBg,
                         ImGui::GetColorU32(opaque(color)));
}

void gui_table_set_up_column(const char* heading) {
  ImGui::TableSetupColumn(heading);
}

void gui_table_headings(void) { ImGui::TableHeadersRow(); }

bool gui_begin_tab_bar(const char* id) { return ImGui::BeginTabBar(id); }

void gui_end_tab_bar(void) { ImGui::EndTabBar(); }

bool gui_begin_tab_item(const char* label) {
  return ImGui::BeginTabItem(label);
}

void gui_end_tab_item(void) { ImGui::EndTabItem(); }

/* ------------ text ------------ */

void gui_text(const char* text) { ImGui::TextUnformatted(text); }

void gui_text_colored(gui_color color, const char* text) {
  ImGui::PushStyleColor(ImGuiCol_Text, opaque(color));
  ImGui::TextUnformatted(text);
  ImGui::PopStyleColor();
}

void gui_text_wrapped(const char* text) {
  gui_push_text_wrap();
  ImGui::TextUnformatted(text);
  gui_pop_text_wrap();
}

void gui_push_text_wrap(void) { ImGui::PushTextWrapPos(0.0F); }

void gui_pop_text_wrap(void) { ImGui::PopTextWrapPos(); }

float gui_text_width(const char* text) { return ImGui::CalcTextSize(text).x; }

void gui_separator(void) { ImGui::Separator(); }

void gui_separator_text(const char* text) { ImGui::SeparatorText(text); }

void gui_spacing(void) { ImGui::Spacing(); }

/* ------------ controls ------------ */

void gui_push_id(const char* id) { ImGui::PushID(id); }

void gui_push_id_number(int id) { ImGui::PushID(id); }

void gui_pop_id(void) { ImGui::PopID(); }

void gui_begin_disabled(bool disabled) { ImGui::BeginDisabled(disabled); }

void gui_end_disabled(void) { ImGui::EndDisabled(); }

bool gui_button(const char* label) {
  const bool clicked = ImGui::Button(label);
  id_check.see_item(label);
  return clicked;
}

bool gui_link(gui_color color, const char* text) {
  ImGui::PushStyleColor(ImGuiCol_TextLink, opaque(color));
  const bool clicked = ImGui::TextLink(text);
  id_check.see_item(text);
  ImGui::PopStyleColor();
  return clicked;
}

bool gui_selectable(gui_color color, const char* text) {
  ImGui::PushStyleColor(ImGuiCol_Text, opaque(color));
  const bool clicked = ImGui::Selectable(text);
  id_check.see_item(text);
  ImGui::PopStyleColor();
  return clicked;
}

bool gui_collapsing_header(const char* label) {
  if (id_check.is_on()) ImGui::SetNextItemOpen(true);
  const bool open = ImGui::CollapsingHeader(label);
  id_check.see_item(label);
  return open;
}

bool gui_begin_combo(const char* label, const char* shown) {
  const bool open = ImGui::BeginCombo(label, shown);
  if (!open) id_check.see_item(label);
  return open;
}

void gui_end_combo(void) { ImGui::EndCombo(); }

bool gui_combo_item(const char* text, bool selected) {
  const bool clicked = ImGui::Selectable(text, selected);
  id_check.see_item(text);
  return clicked;
}

bool gui_input_text(const char* label, char* text, size_t size) {
  return ImGui::InputText(label, text, size);
}

bool gui_input_hexadecimal(const char* label, char* text, size_t size) {
  return ImGui::InputText(label,
                          text,
                          size,
                          ImGuiInputTextFlags_CharsHexadecimal);
}

bool gui_input_line(const char* id, const char* hint, char* text, size_t size) {
  return ImGui::InputTextWithHint(id,
                                  hint,
                                  text,
                                  size,
                                  ImGuiInputTextFlags_EnterReturnsTrue);
}

bool gui_input_source(const char* id, char* text, size_t size, float height) {
  return ImGui::InputTextMultiline(id,
                                   text,
                                   size,
                                   ImVec2(-1.0F, height),
                                   ImGuiInputTextFlags_AllowTabInput);
}

/* ------------ the thing drawn last ------------ */

bool gui_is_item_hovered(void) { return ImGui::IsItemHovered(); }

bool gui_is_item_right_clicked(void) {
  return ImGui::IsItemClicked(ImGuiMouseButton_Right);
}

void gui_set_tooltip(const char* text) { ImGui::SetItemTooltip("%s", text); }

float gui_item_right(void) { return ImGui::GetItemRectMax().x; }

void gui_keep_focus(void) { ImGui::SetKeyboardFocusHere(-1); }

/* ------------ layout ------------ */

void gui_same_line(float spacing) { ImGui::SameLine(0.0F, spacing); }

void gui_same_line_at(float x) { ImGui::SameLine(x); }

void gui_set_next_item_width(float width) { ImGui::SetNextItemWidth(width); }

float gui_available_width(void) { return ImGui::GetContentRegionAvail().x; }

float gui_cursor_screen_x(void) { return ImGui::GetCursorScreenPos().x; }

float gui_line_height(void) { return ImGui::GetFrameHeightWithSpacing(); }

float gui_menu_height(void) { return ImGui::GetFrameHeight(); }

void gui_scroll_here(float part) { ImGui::SetScrollHereY(part); }

bool gui_is_scrolled_to_end(void) {
  return ImGui::GetScrollY() >= ImGui::GetScrollMaxY();
}

float gui_scrolled(void) { return ImGui::GetScrollY(); }

void gui_scroll_to(float scrolled) { ImGui::SetScrollY(scrolled); }

float gui_view_height(void) { return ImGui::GetWindowHeight(); }

void gui_leave_space(float height) { ImGui::Dummy(ImVec2(0.0F, height)); }

bool gui_is_next_line_visible(void) {
  return ImGui::IsRectVisible(ImVec2(1.0F, ImGui::GetTextLineHeight()));
}

/* ------------ the keyboard ------------ */

bool gui_is_key_pressed(gui_key key) {
  switch (key) {
    case GUI_KEY_F2:
      return ImGui::IsKeyPressed(ImGuiKey_F2);
    case GUI_KEY_F5:
      return ImGui::IsKeyPressed(ImGuiKey_F5);
    case GUI_KEY_F9:
      return ImGui::IsKeyPressed(ImGuiKey_F9);
    case GUI_KEY_F10:
      return ImGui::IsKeyPressed(ImGuiKey_F10);
    case GUI_KEY_F11:
      return ImGui::IsKeyPressed(ImGuiKey_F11);
    default:
      return false;
  }
}

bool gui_is_control_held(void) { return ImGui::GetIO().KeyCtrl; }

bool gui_is_typing(void) { return ImGui::GetIO().WantTextInput; }
