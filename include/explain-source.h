/* Teaching mode: what the narration reads from an assembly file's text
   that the assembler does not keep: the comment that heads each group of
   instructions, the C statement of each bracket, the labels, the routines, and
   the SYMBOL TABLE comment blocks that name each routine's variables.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#ifndef EXPLAIN_SOURCE_H
#define EXPLAIN_SOURCE_H

#include <stddef.h>

/* Forget every registered file (the machine is being reinitialized). */
void explain_source_reset(void);

/* Files registered from now on are startup files (the exception handler
   and the code that calls main), or the user's own. */
void explain_source_set_startup(bool startup);

/* Register the LENGTH bytes at TEXT as the file the assembler reads next.
   The text is copied.  Instructions stored from now on belong to it. */
void explain_source_register(const char* text, size_t length);

/* Register the file NAME by reading it; a file that cannot be read
   registers as empty (the assembler reports the error). */
void explain_source_register_file(const char* name);

/* The index of the file being assembled, for mips_instruction's
   source_file; 0 before any file is registered. */
int explain_source_current(void);

/* True when FILE is a startup file.  False for file 0. */
bool explain_source_is_startup(int file);

/* Copy line LINE of file FILE, without its newline, to OUT.  Returns
   false when there is no such line. */
bool explain_source_line_text(int file, int line, char* out, size_t out_size);

/* The heading of the group LINE of FILE belongs to: the first line of the
   run of full-line comments directly above the group's first instruction,
   without its comment marker.  Sets *HEADING_LINE to that comment's line
   number.  Null (and 0) when the line has no heading. */
const char* explain_source_heading(int file, int line, int* heading_line);

/* The C statement of the bracket LINE of FILE is in: the text after the
   `-.` that opens it in the comment column, joined with the text after
   the later marks while it has an unclosed parenthesis.  Sets
   *STATEMENT_LINE to the `-.` line.  Null (and 0) when the line is in no
   bracket.  A bracket is a run of instruction lines marked `-.`, then
   `|`, then `-'`; a blank line, a full-line comment, a label or a
   directive ends it. */
const char* explain_source_statement(int file, int line, int* statement_line);

/* The label defined on LINE of FILE or on the label-only lines directly
   above it; null when there is none. */
const char* explain_source_label(int file, int line);

/* The routine LINE of FILE belongs to: the nearest label at or above it
   that the file declares .globl or calls with jal.  Null when the line
   comes before every such label. */
const char* explain_source_routine(int file, int line);

/* The C variable the SYMBOL TABLE of LINE's routine gives for OPERAND
   (`-8($fp)`, a data label), compared without spaces, else the one the
   file's `SYMBOL TABLE (global)` gives; null when neither has a row for
   it. */
const char* explain_source_variable(int file, int line, const char* operand);

#endif
