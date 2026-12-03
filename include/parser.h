/* SPIM S20 MIPS simulator.
   Interface to parser for instructions and assembler directives.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#ifndef PARSER_H
#define PARSER_H

#include "spim.h"
#include "instruction.h" /* for immediate_expression in the emit_* signatures */

/* Exported functions. */

#include <stdio.h>

/* Parser execution model: the parser builds an abstract syntax tree,
   then emit_ast() walks it in source order calling the action helpers
   (r_type / store_word / ...) that commit each statement to memory.
   The older inline "syntax-directed translation" path was removed
   2026-08-03; the AST is now the sole driver.  The -print-ast /
   -show-expansion / -print-ast-json flags dump the tree and skip the
   emit phase. */

/* If true, after a successful parse_file, dump the AST to ast_print_out
   (or stderr if null) BEFORE emitting any code.  Used by -print-ast. */
void parser_set_print_ast(bool enabled, FILE* output);

/* If true, after printing the AST (if -print-ast was set), skip the
   emit phase entirely.  Lets students see the tree without spim
   committing anything to memory.  Used by -print-ast. */
void parser_set_print_ast_only(bool enabled);
bool parser_get_print_ast_only(void);

/* If true, after the parse completes, dump just the pseudo-op wrappers
   (each AST_PSEUDO plus its expanded children) to ast_print_out.  Skips
   the rest of the tree.  Used by -show-expansion to give a focused view
   of what each pseudo-op actually becomes in the parser. */
void parser_set_show_expansion(bool enabled, FILE* output);

/* If true, after parse_file completes, dump the AST as JSON to `output`
   (default stderr).  Output is one line per file.  Drives external
   tooling — GUI scrubber, listing-to-html converter, static-analysis
   exercise framework. */
void parser_set_print_ast_json(bool enabled, FILE* output);

/* Parse the file currently bound to the scanner.  Returns the number
   of parse errors encountered (0 on success).  Drives the scanner
   until EOF.  Sets parse_errors_seen as a side effect.  Also emits the
   resulting AST unless -print-ast-only is set. */
[[nodiscard]] int parse_file(void);
void set_input_file_name(char* name);

/* Initialize scanner + parser state for a fresh assembly file.
   Call before parse_file(). */
void parser_initialize(FILE* input, char* file_name);

void fix_current_label_address(memory_address new_address);
int immediate_opcode_to_opcode(int opcode);
void parse_error(const char* message);

/* Name of the current input file (set by parser_initialize).  May be null
   when assembling from a non-file stream. */
char* input_file_name_get(void);

/* Emit-action dispatch helpers.  Every instruction-emitting call in
   parser.c and pseudo_op.c routes through these to append the
   corresponding node to the AST under construction.  Signatures mirror
   the underlying action helpers:
     - emit_i: caller retains ownership of `imm` (mirrors i_type).
     - emit_i_free: caller transfers ownership (mirrors i_type_free).
     - emit_j: caller retains ownership. */
void emit_r(int opcode,
            int destination_register,
            int source_register,
            int target_register);
void emit_r_shift(int opcode,
                  int destination_register,
                  int target_register,
                  int shift_amount);
void emit_i(int opcode,
            int target_register,
            int source_register,
            const immediate_expression* immediate);
void emit_i_free(int opcode,
                 int target_register,
                 int source_register,
                 immediate_expression* immediate);
void emit_j(int opcode, const immediate_expression* target);
void emit_floating_point_r(int opcode,
                           int floating_point_destination,
                           int floating_point_source,
                           int floating_point_target);
void emit_floating_point_compare(int opcode,
                                 int floating_point_source,
                                 int floating_point_target,
                                 int condition_code);

/* Exported Variables: */

extern bool data_directive; /* => item in data segment */

extern bool text_directive; /* => item in text segment */

extern bool parse_error_occurred; /* => parse resulted in error */

extern int parse_errors_seen; /* cumulative parser errors across the file */

#endif
