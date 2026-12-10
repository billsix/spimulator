/* SPIM S20 MIPS simulator.
   Interface to lexical scanner.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#ifndef SCANNER_H
#define SCANNER_H

#include "spim.h"

/* Exported functions. */

void scanner_initialize(FILE* input_stream);
char* erroneous_line(void);
void scanner_start_line(void);
/* Mark the next token as the start of a statement: after a label definition,
   so the instruction that follows it on the line gets its own columns. */
void scanner_start_statement(void);
/* The 1-based column of the first token of the statement being parsed. */
int scanner_statement_column_begin(void);
/* The 1-based column just past the last token consumed. */
int scanner_last_token_column_end(void);
int scanner_peek(void);
int scanner_peek2(void);
int scanner_advance(void);
void scanner_force_identifier(void);
void scanner_push_source(FILE* input_stream);
void scanner_pop_source(void);
int register_name_to_number(const char* name);
char* source_line(void);

/* Exported Variables: */

typedef integer_or_pointer_union scan_value_t;
/* The line the statement being parsed starts on: scanner_start_line() sets it
   before the statement's first token is consumed.  AST nodes take their line
   from it, because line_no has already moved on once the scanner has read
   the newline that ends the statement's last operand. */
extern int statement_line_no;

extern scan_value_t
    scan_value; /* Value of the last token returned by the scanner. */

extern int line_no; /* Line number in input file*/

#endif
