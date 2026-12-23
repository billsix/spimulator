/* Teaching mode: what its source files share with each other and with
   nothing else.  explain.c holds the per-opcode prose and the encoding
   diagrams, explain-c.c writes an instruction as C, explain-views.c
   gathers a step's facts and renders the views.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#ifndef EXPLAIN_INTERNAL_H
#define EXPLAIN_INTERNAL_H

#include <stddef.h>
#include <stdint.h>

#include "spim.h"
#include "instruction.h"
#include "registers.h"

/* ---- explain.c ---- */

/* Memory as the narration reads it: WIDTH is 1, 2 or 4 bytes.  Raises no
   exception and grows no segment; a location outside every segment
   reads as 0. */
register_word explain_peek(memory_address address, int width);

/* The per-opcode prose for the instruction just run ("What it did:" and
   the sentences under it), written to message_out. */
void explain_write_machine_prose(const mips_instruction* instruction);

/* The field box, and the step-by-step decode, written to message_out. */
void explain_write_bit_layout(const mips_instruction* instruction);
void explain_write_decoding_steps(const mips_instruction* instruction);

/* The layout an instruction's encoding has; NONE for a nop, which has no
   drawing. */
typedef enum {
  EXPLAIN_FORMAT_R,
  EXPLAIN_FORMAT_I,
  EXPLAIN_FORMAT_J,
  EXPLAIN_FORMAT_NONE
} explain_format;

/* Write to ROLES (of ROLES_SIZE bytes) what each register field does in
   INSTRUCTION, "" when there is nothing to say, and return its format. */
explain_format explain_field_roles(const mips_instruction* instruction,
                                   char* roles,
                                   size_t roles_size);

/* The instruction's category (Arithmetic, Data transfer, ...) and its
   one-paragraph description; both null for an opcode with no category. */
void explain_category(const mips_instruction* instruction,
                      const char** name,
                      const char** description);

/* The mnemonic's letter modifiers (`u`, `i`, ...): fills LETTERS and
   DESCRIPTIONS and returns how many, at most EXPLAIN_MODIFIER_MAX. */
constexpr int EXPLAIN_MODIFIER_MAX = 3;
int explain_modifiers(const mips_instruction* instruction,
                      const char* letters[EXPLAIN_MODIFIER_MAX],
                      const char* descriptions[EXPLAIN_MODIFIER_MAX]);

/* The description of the pseudo-instruction NAME, or null. */
const char* explain_pseudo_description(const char* name);

/* Offer COMMAND to the REPL's tab completion for the step just shown. */
void explain_add_suggestion(const char* command);

/* ---- explain-c.c ---- */

typedef enum {
  OPERAND_REGISTER, /* $t0 */
  OPERAND_NUMBER,   /* 10, 0x1f, 'a' */
  OPERAND_MEMORY,   /* -8($fp), ($t0), label($t0) */
  OPERAND_LABEL     /* a name, or name+constant; also anything else */
} operand_kind;

constexpr int OPERAND_TEXT_SIZE = 64;

typedef struct {
  operand_kind kind;
  char text[OPERAND_TEXT_SIZE]; /* as written, without spaces */
  int register_number; /* REGISTER: the register; MEMORY: the base, or -1 */
  int32_t number;      /* NUMBER: its value; MEMORY: the offset */
  char label[OPERAND_TEXT_SIZE]; /* MEMORY: the label before `(`, or "" */
} operand;

constexpr int OPERAND_MAX = 4;
constexpr int MNEMONIC_SIZE = 16;

/* One instruction as its mnemonic and operands: the line the student
   wrote, or a real instruction rebuilt from its fields. */
typedef struct {
  char mnemonic[MNEMONIC_SIZE];
  operand operands[OPERAND_MAX];
  int count;
} statement;

/* What kind of step a statement is, for the outcome sentence. */
typedef enum {
  STATEMENT_PLAIN,   /* computes or copies; falls through */
  STATEMENT_STORE,   /* writes memory */
  STATEMENT_BRANCH,  /* a conditional branch */
  STATEMENT_GOTO,    /* an unconditional branch or jump to a label */
  STATEMENT_CALL,    /* jal, bal, jalr */
  STATEMENT_RETURN,  /* jr */
  STATEMENT_SYSCALL, /* syscall */
  STATEMENT_UNKNOWN  /* no C rendering */
} statement_kind;

/* The `$`-less name of integer register NUMBER ("zero" for register 0). */
const char* explain_register_name(int number);

/* Parse the instruction on a source line (TEXT, without its "N: " line
   number prefix): labels and the trailing comment are dropped.  Fills
   STATEMENT and writes the instruction as written, single-spaced, to
   SHOWN.  Returns false for a line with no instruction. */
bool explain_parse_statement(const char* text,
                             statement* statement,
                             char* shown,
                             size_t shown_size);

/* The kind of STATEMENT, by its mnemonic and operand count. */
statement_kind explain_statement_kind(const statement* statement);

/* Write STATEMENT as a C statement to OUT.  FILE and LINE locate it, for
   the SYMBOL TABLE's variable names.  Returns false, and writes "", when
   the mnemonic has no C rendering. */
bool explain_render_c(const statement* statement,
                      int file,
                      int line,
                      char* out,
                      size_t out_size);

/* Write OPERAND, a memory operand of a load or store named MNEMONIC, as
   a C lvalue to OUT: the SYMBOL TABLE's variable when it has one, else a
   pointer expression. */
void explain_render_memory(const char* mnemonic,
                           const operand* operand,
                           int file,
                           int line,
                           char* out,
                           size_t out_size);

/* For a branch STATEMENT, write its condition with values in place of
   names to OUT ("3 > 10", or "t0 (3) > 10" when NAMED), reading the
   registers from REGISTERS, and set *HOLDS to whether it is true.
   Returns false when the statement is not a conditional branch or an
   operand's value is unknown. */
bool explain_branch_condition(const statement* statement,
                              const register_word* registers,
                              bool named,
                              char* out,
                              size_t out_size,
                              bool* holds);

/* The label a branch, goto or call STATEMENT names, or null. */
const char* explain_statement_target(const statement* statement);

#endif
