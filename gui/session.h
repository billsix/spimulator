/* One program being stepped, as a graphical front end needs it.

   A session loads a program into the engine, runs it one instruction at a
   time, and describes each step as data.  It draws nothing.  The window
   (gui/window.c) calls these functions and reads the data;
   gui/session-json.c writes the data as JSON, which
   port/harness/compare_sessions.py checks against the Python and Rust
   ports' sessions (port/python/spimulator_gui/session.py,
   port/rust/src/session.rs).

   This file supplies what the engine asks of the program over it (error,
   write_output, read_input and the rest of include/spim.h's list), so the
   simulated program reads what session_input was given and prints into
   the session's output, never the real stdin and stdout.  A program that
   is about to read more than it has been given stops first, with the
   status SESSION_NEEDS_INPUT.

   The engine's state is global, so there is one session, and its state is
   global too.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#ifndef GUI_SESSION_H
#define GUI_SESSION_H

#include <stddef.h>
#include <stdint.h>

#include "spim.h"
#include "explain-internal.h"
#include "registers.h"

/* How many steps Back can go back over. */
constexpr int SESSION_HISTORY_MAX = 1000;

/* The most instructions session_statement and session_run_to run before
   they give the window back; stopped_at is then "limit", and the command
   can be given again. */
constexpr int SESSION_RUN_LIMIT = 20000;

/* $0 to $31, then PC, HI and LO. */
constexpr int SESSION_REGISTER_COUNT = GENERAL_PURPOSE_REGISTER_COUNT + 3;

typedef enum {
  SESSION_EMPTY,       /* no program */
  SESSION_READY,       /* the next instruction can run */
  SESSION_NEEDS_INPUT, /* it reads more than there is to read */
  SESSION_EXITED,      /* the program ended */
  SESSION_ERROR        /* it did not assemble, or could not go on */
} session_status;

/* What stopped a command that runs many instructions. */
typedef enum {
  SESSION_STOPPED_ITSELF, /* the program did, or the command was done */
  SESSION_STOPPED_AT_BREAKPOINT,
  SESSION_STOPPED_AT_PLACE, /* the line run_to named */
  SESSION_STOPPED_AT_LIMIT
} session_stop;

/* A line of a source file; {0, 0} for none. */
typedef struct {
  int file;
  int line;
} source_place;

/* One step the program made.  The strings live until the next open or
   restart. */
typedef struct {
  int number;                /* from 1, over the whole run */
  step_facts facts;          /* its `instruction` is not to be followed */
  const char* statement;     /* the C statement it is part of, or "" */
  const char* heading;       /* its group's comment, or "" */
  const char* routine;       /* or "" */
  const char* memory_name;   /* the C variable it read or wrote, or "" */
  const statement* operands; /* the source's, or the real instruction's */
  const char* operand_names[OPERAND_MAX]; /* their C variables, or "" */
  uint32_t encoding;
  explain_format format;
  char roles[256];                            /* what each field does, or "" */
  char* detail;                               /* the machine's rules */
  uint32_t registers[SESSION_REGISTER_COUNT]; /* after the step */
  size_t output_length; /* the characters printed when it had run */
} session_step;

typedef struct {
  session_status status;
  int exit_status;
  session_stop stopped_at;
  memory_address next_address; /* the next instruction; 0 for none */
  source_place next;
  const session_step* step; /* the step shown, or null */
  int viewing;              /* its place among those kept, from 1 */
  int step_count;           /* how many are kept */
  const char* output;       /* what the program printed, valid UTF-8 */
  const char* messages;     /* what the simulator said, valid UTF-8 */
  uint32_t registers[SESSION_REGISTER_COUNT];
  const source_place* breakpoints; /* in order */
  int breakpoint_count;
} session_state;

/* One line of a source file. */
typedef struct {
  const char* text;
  const char* statement;  /* the C statement that starts here, or "" */
  const char* label;      /* or "" */
  memory_address address; /* its first instruction's; 0 for none */
} session_line;

typedef struct {
  int file; /* its number in a source_place */
  const char* name;
  bool startup; /* the exception handler's */
  session_line* lines;
  int line_count; /* lines[0] is line 1 */
} session_file;

/* One word of memory. */
typedef struct {
  memory_address address;
  uint32_t value;
  const char* name; /* a C variable, a label, or "" */
  char* text;       /* in the program, the instruction; else null */
} session_word;

typedef struct {
  session_word* words; /* the lowest address first */
  size_t count;
} session_words;

/* Addresses from LOW up to HIGH, which is not one of them. */
typedef struct {
  memory_address low;
  memory_address high;
} session_range;

/* Where a front end shows an address. */
typedef struct {
  const char* region; /* "stack", "data", "program" or "an address" */
  session_word word;  /* the word it is in; the caller frees its text */
  source_place place; /* its instruction's line, if a front end shows it */
} session_location;

/* What a text is, which decides the words of it that are links. */
typedef enum {
  SESSION_TEXT_STEP,    /* the shown step's C and what it changed */
  SESSION_TEXT_PROGRAM, /* instructions, the syntax tree, the listing */
  SESSION_TEXT_MESSAGE  /* what the simulator said */
} session_text_kind;

/* A piece of a text: a register, an address, or neither. */
typedef struct {
  const char* text;
  size_t length;
  int register_number;    /* as in session_state's registers; -1 for none */
  memory_address address; /* 0 for none */
} session_piece;

/* What a front end can change; it takes effect at the next open or
   restart. */
typedef struct {
  const char* name;
  bool* value;
} session_setting;

constexpr int SESSION_SETTING_COUNT = 8;
extern const session_setting session_settings[SESSION_SETTING_COUNT];

/* Get ready; the state is SESSION_EMPTY. */
void session_initialize(void);

/* A field of an instruction's 32 bits. */
typedef struct {
  const char* name;
  int high;
  int low;
} session_field;

/* The fields of FORMAT, the highest first; sets *COUNT. */
const session_field* session_format_fields(explain_format format, int* count);
uint32_t session_field_value(const session_field* field, uint32_t encoding);
/* "R", "I", "J" or "NONE". */
const char* session_format_name(explain_format format);

/* The explanation page (gui/pages.h) for OPERAND, written to PAGE when it
   is a register's. */
constexpr int SESSION_PAGE_SIZE = 16;
const char* session_operand_page(const operand* the_operand,
                                 char page[static SESSION_PAGE_SIZE]);

/* STEP's instruction as the source has it, the C it means, and what
   changed ("" until the last instruction of its line). */
const char* session_step_text(const session_step* step);
const char* session_step_c(const session_step* step);
const char* session_step_changed(const session_step* step);

/* The state after the last command.  It is valid until the next one. */
const session_state* session_get_state(void);
/* Forget what stopped the last run. */
void session_clear_stop(void);

/* Change the setting NAME ("handler_file" too, whose value is the
   handler's files, or "" for the built-in one; the others are "1" or
   "0").  Returns false when there is no such setting. */
bool session_set(const char* name, const char* value);
const char* session_handler_file(void);

/* Load the FILE_COUNT files in FILES, in the order `-f` would load them,
   and stop before the first instruction.  The program finds the
   ARGUMENT_COUNT strings in ARGUMENTS in argv after its own name.  The
   strings are copied. */
void session_open(int file_count,
                  const char* const* files,
                  int argument_count,
                  const char* const* arguments);
/* Load the same program again. */
void session_restart(void);

/* Run one instruction. */
void session_step_once(void);
/* Run to the end of the C statement (or, without one, of the line). */
void session_run_statement(void);
/* Run until PLACE is next, or anything else stops the program. */
void session_run_to(source_place place);
/* Run up to STEPS instructions, to a breakpoint or the end.  A window
   calls this again and again, so that it stays alive. */
void session_run(int steps);
/* Put a breakpoint on PLACE, or take it off. */
void session_toggle_breakpoint(source_place place);

/* Show the step before the one shown, the one after it, or the last; the
   program does not move. */
void session_back(void);
void session_forward(void);
void session_latest(void);

/* Give the program LENGTH bytes to read (with their newline, if they have
   one). */
void session_input(const char* text, size_t length);
/* Let the program meet the end of its input, as Ctrl-D does. */
void session_end_input(void);

/* The loaded program's files, the startup ones too; sets *COUNT.  They
   are valid until the next open or restart. */
const session_file* session_program(int* count);
/* True when a front end shows FILE: startup files only when the setting
   "startup" is on. */
bool session_shows_file(const session_file* file);

/* What the assembler did: its syntax tree, and what it stored where. */
const char* session_tree(void);
const char* session_listing(void);

/* The words of REGION: "stack", "data", "program", or an address in hex,
   for the 64 words around it.  Free them with session_free_words.
   Returns false when REGION is none of these. */
[[nodiscard]] bool session_memory(const char* region, session_words* words);
void session_free_words(session_words* words);

/* The memory the program has; sets *COUNT. */
const session_range* session_segments(int* count);
/* True when VALUE lies in it, so that a front end makes it a link. */
bool session_is_address(uint32_t value);
/* Where a front end shows ADDRESS. */
session_location session_locate(memory_address address);
/* The address of operand INDEX of STEP: what it read or wrote, or its label's;
   0 for none. */
memory_address session_operand_address(const session_step* step, int index);
/* Take the next piece of *TEXT into *PIECE and move *TEXT past it.  Returns
   false at the end.  START is the whole text. */
bool session_next_piece(const char* start,
                        const char** text,
                        session_text_kind kind,
                        session_piece* piece);

#endif
