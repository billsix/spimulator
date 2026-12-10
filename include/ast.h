/* SPIM S20 MIPS simulator.
   Abstract Syntax Tree node definitions.

   The parser produces a tree of these nodes rather than calling the
   action helpers directly.  `emit_ast` in parser.c walks the tree in
   source order and calls the action helpers (r_type, store_word,
   record_label, ...) that commit each node's effect to the simulator's
   memory and symbol table.

   Three teaching surfaces consume the tree:
     -print-ast      indented text dump of every node
     -print-ast-json same as JSON for external tooling
     -show-expansion just the AST_PSEUDO wrappers and their children,
                     showing what each pseudo-op rewrites into

   Layout: tagged union (one ast_node struct with a discriminant +
   per-kind payload).  Trades a little wasted space per node for a
   uniform tree-walk shape.  At ~50-100 bytes/node and O(10k) nodes
   for a typical file, the overhead is irrelevant.

   Ownership: each ast_node owns
     - its own malloc'd struct
     - any "name" fields (free'd by ast_free)
     - any immediate_expression* / address_expression* it holds
     - the .next chain (recursively)
     - the .child chain (for AST_FILE and AST_PSEUDO)

   SPDX-License-Identifier: BSD-3-Clause */

#ifndef AST_H
#define AST_H

#include <stdio.h>

#include "spim.h"
#include "instruction.h" /* for immediate_expression, address_expression */

/* ------------------------------------------------------------------ */
/* Node kinds                                                          */
/* ------------------------------------------------------------------ */

typedef enum : uint8_t {
  /* Instructions */
  AST_INSTRUCTION_R,                /* op rd, rs, rt                     */
  AST_INSTRUCTION_R_SHIFT,          /* op rd, rt, shamt                  */
  AST_INSTRUCTION_I,                /* op rt, rs, imm                    */
  AST_INSTRUCTION_J,                /* op target                         */
  AST_INSTRUCTION_FLOATING_POINT_R, /* op fd, fs, ft                     */
  AST_INSTRUCTION_FLOATING_POINT_COMPARE, /* op fs, ft, cc */
  AST_PSEUDO, /* wrapper for a parser-level pseudo-op
                 rewrite (la, li, move, neg, bge, ...).
                 Children are the real instructions the
                 parser emits for that pseudo-op. */

  /* Data directives */
  AST_DATA_BYTE,   /* .byte  EXPRESSION[, EXPRESSION]*              */
  AST_DATA_HALF,   /* .half  EXPRESSION[, EXPRESSION]*              */
  AST_DATA_WORD,   /* .word  EXPRESSION[, EXPRESSION]*              */
  AST_DATA_FLOAT,  /* .float FP[, FP]*                  */
  AST_DATA_DOUBLE, /* .double FP[, FP]*                 */
  AST_DATA_STRING, /* .ascii STR  or  .asciiz STR       */

  /* Segment / layout directives */
  AST_DIRECTIVE_TEXT,   /* .text [ADDR]                      */
  AST_DIRECTIVE_DATA,   /* .data [ADDR]                      */
  AST_DIRECTIVE_KTEXT,  /* .ktext [ADDR]                     */
  AST_DIRECTIVE_KDATA,  /* .kdata [ADDR]                     */
  AST_DIRECTIVE_ALIGN,  /* .align N                          */
  AST_DIRECTIVE_SPACE,  /* .space N                          */
  AST_DIRECTIVE_GLOBL,  /* .globl NAME                       */
  AST_DIRECTIVE_EXTERN, /* .extern NAME SIZE                 */
  AST_DIRECTIVE_COMM,   /* .comm NAME SIZE                   */

  /* Labels */
  AST_LABEL_DEFINITION, /* NAME:    or    NAME = EXPRESSION        */

  /* Structural */
  AST_FILE, /* root — owns the .child chain      */

  /* Sentinel for error recovery */
  AST_ERROR, /* held position of a sync'd line    */
} ast_kind;

typedef enum : uint8_t {
  AST_LABEL_NORMAL,   /* NAME : (placement at current PC)     */
  AST_LABEL_CONSTANT, /* NAME = EXPRESSION (compile-time constant)  */
} ast_label_kind;

/* ------------------------------------------------------------------ */
/* Node                                                                */
/* ------------------------------------------------------------------ */

typedef struct ast_node ast_node;

struct ast_node {
  ast_kind kind;
  int source_line; /* 1-based, 0 if unknown */
  /* The columns of the statement on source_line, 1-based: column_begin is its
     first character, column_end just past its last (0 and 0 if unknown).  The
     instructions a pseudo-op expands into carry the pseudo-op's range, since
     they have no source text of their own. */
  int column_begin;
  int column_end;
  /* Heap copy of the originating source line, in "NNN: text" form (as
     produced by scanner.c's source_line()), captured at parse time when
     the scanner is still on this node's line.  emit_ast restores it so
     an assembled instruction's listing annotation shows the right
     source even though emission is deferred past the parse.  May be
     null (e.g. nodes built off a blank line).  Owned by the node. */
  char* source_text;
  ast_node* next; /* sibling chain inside a parent's child list */

  union {
    /* ---------- instructions ---------- */

    struct {
      int opcode;
      int destination_register, source_register, target_register;
    } instruction_r;

    struct {
      int opcode;
      int destination_register, target_register, shift_amount;
    } instruction_r_shift;

    struct {
      int opcode;
      int target_register, source_register;
      immediate_expression* immediate; /* owned */
    } instruction_i;

    struct {
      int opcode;
      immediate_expression* target; /* owned */
    } instruction_j;

    struct {
      int opcode;
      int floating_point_destination, floating_point_source,
          floating_point_target;
    } instruction_floating_point_r;

    struct {
      int opcode;
      int floating_point_source, floating_point_target;
      int condition_code;
    } instruction_floating_point_compare;

    struct {
      char* mnemonic;  /* owned — e.g., "la", "li", "rol"        */
      ast_node* child; /* chain of expanded AST_INST_* children   */
    } pseudo;

    /* ---------- data (lists of values) ---------- */

    struct {
      int count;
      immediate_expression**
          expressions; /* array of count immediate_expression*, each owned */
    } data_integer;    /* used by BYTE / HALF / WORD */

    struct {
      int count;
      double* values;      /* malloc'd array */
    } data_floating_point; /* used by FLOAT / DOUBLE */

    struct {
      char* bytes; /* not necessarily NUL-terminated; len fields below */
      int length;
      bool null_terminate;
    } data_string;

    /* ---------- directives ---------- */

    struct {
      bool has_start_address;
      memory_address start_address;
    } directive_segment; /* covers TEXT / DATA / KTEXT / KDATA */

    struct {
      int alignment_power; /* alignment power */
    } directive_align;

    struct {
      int size; /* bytes */
    } directive_space;

    struct {
      char* name; /* owned */
    } directive_globl;

    struct {
      char* name; /* owned */
      int size;
    } directive_named_size; /* covers EXTERN and COMM */

    /* ---------- labels ---------- */

    struct {
      char* name; /* owned */
      ast_label_kind kind;
      int32_t value; /* for AST_LABEL_CONSTANT; ignored otherwise */
    } label_definition;

    /* ---------- file ---------- */

    struct {
      ast_node* child;   /* head of the statement chain */
      char* source_file; /* owned; may be null */
    } file;

    /* ---------- error ---------- */

    struct {
      char* message; /* owned; may be null */
    } error;
  } payload;
};

/* ------------------------------------------------------------------ */
/* Constructors                                                        */
/* ------------------------------------------------------------------ */
/* Each one allocates an ast_node, fills it, and returns the pointer. */
/* source_line is captured from the scanner's global at call time.    */

/* Instructions */
[[nodiscard]] ast_node* ast_make_instruction_r(int opcode,
                                               int destination_register,
                                               int source_register,
                                               int target_register);
[[nodiscard]] ast_node* ast_make_instruction_r_shift(int opcode,
                                                     int destination_register,
                                                     int target_register,
                                                     int shift_amount);
[[nodiscard]] ast_node* ast_make_instruction_i(int opcode,
                                               int target_register,
                                               int source_register,
                                               immediate_expression* immediate);
[[nodiscard]] ast_node* ast_make_instruction_j(int opcode,
                                               immediate_expression* target);
[[nodiscard]] ast_node* ast_make_instruction_floating_point_r(
    int opcode,
    int floating_point_destination,
    int floating_point_source,
    int floating_point_target);
[[nodiscard]] ast_node* ast_make_instruction_floating_point_compare(
    int opcode,
    int floating_point_source,
    int floating_point_target,
    int condition_code);
[[nodiscard]] ast_node* ast_make_pseudo(
    const char* mnemonic); /* mnemonic dup'd */

/* Data */
[[nodiscard]] ast_node* ast_make_data_byte(
    int count,
    immediate_expression** expressions); /* takes ownership */
[[nodiscard]] ast_node* ast_make_data_half(int count,
                                           immediate_expression** expressions);
[[nodiscard]] ast_node* ast_make_data_word(int count,
                                           immediate_expression** expressions);
[[nodiscard]] ast_node* ast_make_data_float(
    int count,
    double* values); /* takes ownership */
[[nodiscard]] ast_node* ast_make_data_double(int count, double* values);
[[nodiscard]] ast_node* ast_make_data_string(const char* bytes,
                                             int length,
                                             bool null_term);

/* Segment + layout */
[[nodiscard]] ast_node* ast_make_directive_text(bool has_start_address,
                                                memory_address start_address);
[[nodiscard]] ast_node* ast_make_directive_data(bool has_start_address,
                                                memory_address start_address);
[[nodiscard]] ast_node* ast_make_directive_ktext(bool has_start_address,
                                                 memory_address start_address);
[[nodiscard]] ast_node* ast_make_directive_kdata(bool has_start_address,
                                                 memory_address start_address);
[[nodiscard]] ast_node* ast_make_directive_align(int n);
[[nodiscard]] ast_node* ast_make_directive_space(int size);
[[nodiscard]] ast_node* ast_make_directive_globl(
    const char* name); /* name dup'd */
[[nodiscard]] ast_node* ast_make_directive_extern(const char* name, int size);
[[nodiscard]] ast_node* ast_make_directive_comm(const char* name, int size);

/* Labels */
[[nodiscard]] ast_node* ast_make_label_normal(const char* name);
[[nodiscard]] ast_node* ast_make_label_constant(const char* name,
                                                int32_t value);

/* File root */
[[nodiscard]] ast_node* ast_make_file(const char* source_file);

/* ------------------------------------------------------------------ */
/* Tree manipulation                                                   */
/* ------------------------------------------------------------------ */

/* Append `stmt` to the end of `file`'s child chain.  O(N) per append;
   if this turns into a hotspot the parser can maintain its own tail
   pointer.  Returns `file` for chaining. */
ast_node* ast_file_append(ast_node* file, ast_node* statement);

/* Append `child` to the end of a pseudo wrapper's child chain. */
ast_node* ast_pseudo_append(ast_node* pseudo, ast_node* child);

/* Recursively free a node and any owned strings, expressions, child
   chains, and sibling chains reachable from it.  Passing NULL is a
   no-op. */
void ast_free(ast_node* node);

/* ------------------------------------------------------------------ */
/* Debug printer                                                       */
/* ------------------------------------------------------------------ */

/* Dump the tree rooted at `node` to `output` as indented text.  Used by
   the -print-ast flag.  Does not free anything. */
void ast_print(const ast_node* node, FILE* output);

/* Dump the tree as JSON, one node per object.  Used by -print-ast-json
   as the data surface for external tooling (GUI scrubber, listing
   converter, static-analysis pass runners). */
void ast_print_json(const ast_node* node, FILE* output);

#endif
