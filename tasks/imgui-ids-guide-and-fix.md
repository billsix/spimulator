# Dear ImGui's IDs: study them, write down how to choose them, fix the clashes here

**Status:** in progress (go-ahead: William Emerison Six <billsix@gmail.com>, 2026-12-24)

**Priority:** 2

**Difficulty:** 4

**Created:** 2026-12-24 (William Emerison Six <billsix@gmail.com>)

## BLUF

Dear ImGui knows a widget by an ID made from its label and from where it is defined. Two
widgets with the same text in the same place get the same ID, and a click may go to the
wrong one. That happens in the C window. Done means: the shared Dear ImGui guide explains
the IDs and when to push one of your own, no two widgets in the C and Python windows
share an ID, and a check fails if that comes back.

## Context (read first)

- **The clash, reproduced 2026-12-24:** `make gui-c`, press Step once (the instruction is
  `addiu $sp, $sp, -8`), open "In detail", and rest the pointer on the `$sp` after
  "wrote". Dear ImGui frames two `$sp` links in red and says "2 visible items with
  conflicting ID!".
- **Its cause:** in `gui/window.c`, `draw_detail` pushes 0, 1, 2 for the registers read
  and written. Just before that, in the same scope, `draw_linked_line` pushes 0, 1, 2 for
  the parts of the instruction. The first `$sp` of the instruction is part 1, and the
  first register written is 1 too: same scope, same number, same text.
- **Read from the code, not yet seen:** `draw_instruction` numbers the operands 0, 1, 2
  and then calls `draw_linked_line` for "part 1 of 2" of a pseudo-instruction in the same
  scope.
- The Python window did not clash on the same step: it pushes `read0`, `write0`. Its
  other scopes are not checked.
- The Rust window is a web page and has no such IDs.
- The guide is `tasks/reference/imgui-native-and-webassembly.md` in
  github.com/billsix/runClaudeInContainer, with the same file in
  github.com/billsix/runCrushInContainer (`tasks/reference/`, and the copy baked into its
  client, `client/entrypoint/dotfiles/.config/crush/reference/`). It says nothing about
  IDs today.

## Plan

1. **Study.** The FAQ's "About the ID Stack system"
   (https://www.dearimgui.com/faq), the comments on the ID stack in `deps/imgui/imgui.h`,
   and in the source `ImGuiWindow::GetID`, `ImHashStr` (for `##` and `###`),
   `PushID`, `ImGuiItemFlags_AllowDuplicateId`, `ConfigDebugHighlightIdConflicts` and
   `ShowIDStackToolWindow`. Settle by reading: which widgets have an ID and which do not
   (plain text), which calls open a scope of their own (a window, a child, a table, a
   tree node), and what a clash does to a click, to hovering and to a text field.
2. **Write it in the guide**, in both repositories: how an ID is made; `Label##more` and
   `Label###identity`; and a way of thinking about it. A first version, to correct from
   the study:
   - A widget in a loop, or drawn by a function that may be called twice in one scope,
     needs a pushed ID.
   - **A function that draws widgets opens a scope of its own**, so that its numbers
     cannot meet its caller's. The clash above is this rule broken.
   - Push what the thing **is** (a register's number, an address) rather than its place
     in a list when the list can change, or an open or active widget moves to another
     thing.
   - Name a scope with a word when two loops are side by side.
   - Never hide a clash by switching the warning off.
3. **Fix the C and Python windows** by those rules, every scope, not only the one above.
4. **A check that finds every clash**, not only one under the pointer, which is all that
   Dear ImGui's own warning sees: in a checking mode, collect `GetItemID()` after each
   link, button and selectable of a frame, and report an ID that comes twice. In C that
   is one place, `gui/imgui-wrapper.cpp`. Run it from `port/gui/check.sh` over many steps
   of several demos, with "In detail" and the assembler's window open. Show first that it
   finds the clash above.
5. Point to the guide's section from `tasks/reference/explain-gui-design.md`.

## Decisions (William Emerison Six <billsix@gmail.com>, 2026-12-24)

1. The maintainer's other projects that draw with Dear ImGui (towersofhanoi,
   geometricalgebra, Programming3DComputerGraphics) are looked at for clashes, and each
   gets a task of its own.
2. The guide's part is a task in github.com/billsix/runClaudeInContainer and one in
   github.com/billsix/runCrushInContainer, both `tasks/imgui-ids-in-the-guide.md`.
