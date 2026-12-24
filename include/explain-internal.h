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

/* What FUNCTION writes to message_out for INSTRUCTION.  The caller frees
   it. */
char* explain_capture(void (*function)(const mips_instruction*),
                      const mips_instruction* instruction);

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

/* ---- explain-views.c ---- */

/* The size of each text in a step's facts. */
constexpr int NARRATION_TEXT_SIZE = 160;

typedef struct {
  int number;
  register_word before;
  register_word after;
} register_fact;

constexpr int READ_MAX = 3;

/* What one instruction did: what it read and wrote, its C rendering, and
   its outcome in the student's terms. */
typedef struct {
  const mips_instruction* instruction;
  memory_address program_counter;
  memory_address next_program_counter;
  int execution_count; /* how many times this instruction has now run */

  /* Where the instruction came from. */
  int file;
  int line;                              /* 0 when it has no source line */
  bool has_source;                       /* the source line parsed */
  char source_text[NARRATION_TEXT_SIZE]; /* the instruction as the student wrote
                                            it */
  statement source;
  bool ends_line;   /* the last real instruction its source line became */
  int part;         /* its 1-based place among them */
  int part_count;   /* how many real instructions the line became */
  bool from_pseudo; /* the source line is a pseudo-instruction */

  /* The real instruction. */
  char real_text[NARRATION_TEXT_SIZE];
  statement real;
  bool has_real; /* its operands could be rebuilt */

  /* What it read. */
  int read_count;
  register_fact reads[READ_MAX];
  bool reads_memory;
  /* What it wrote: every register that changed, plus its destination
     when that kept its value. */
  int write_count;
  register_fact writes[GENERAL_PURPOSE_REGISTER_COUNT];
  bool writes_memory;
  /* The memory it read or wrote. */
  memory_address memory_address;
  int memory_width;
  int memory_base; /* the base register */
  int memory_offset;
  register_word memory_before;
  register_word memory_after;
  bool high_changed;
  bool low_changed;
  register_word high_before;
  register_word low_before;

  /* The registers when its source line began, for the line's outcome. */
  register_word line_registers[GENERAL_PURPOSE_REGISTER_COUNT];

  bool transfers;     /* control did not fall through to the next instruction */
  bool in_delay_slot; /* it ran between a branch and the branch's effect */
  bool is_syscall;
  int syscall_number;
  bool raised_exception;
  int exception_code;

  /* The C renderings and outcomes; "" when there is none. */
  char real_c[NARRATION_TEXT_SIZE];
  char source_c[NARRATION_TEXT_SIZE];
  char real_outcome[NARRATION_TEXT_SIZE];
  char line_outcome[NARRATION_TEXT_SIZE];
} step_facts;

/* Hand every step's facts to RECORDER, with CONTEXT, instead of printing
   the narration; null prints it again.  The facts are the caller's only
   until RECORDER returns.  The count of each instruction's runs starts
   again.  explain_level must be above 0 for a step to be recorded. */
typedef void (*explain_step_recorder)(const step_facts* facts, void* context);
void explain_record_steps(explain_step_recorder recorder, void* context);

#endif
