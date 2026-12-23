/* Teaching mode: a step's facts, and the views that render them.

   explain_after gathers what one instruction did into a step_facts (what
   it read and wrote, its C rendering, its outcome in the student's
   terms), then prints it in the view that is on:

     level 1   the C view: instructions grouped under the source's
               statement comments, one line each
     level 2   the instruction view: an outcome line, then fixed sections
     level 3   the machine view: level 2 plus the machine's rules
     encoding  the field box or the decode frames, after a step
     practice  a debugger's display, in place of the narration

   The views say a thing once: a term is explained the first time it
   appears, a repeated instruction prints its outcome line only, and
   startup code is summarized in one line.  The design is
   tasks/reference/teaching-mode-learner-model.md.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#include <ctype.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "spim.h"
#include "spim-utils.h"
#include "instruction.h"
#include "registers.h"
#include "memory.h"
#include "tokens.h"
#include "opcode-types.h"
#include "opcode-tables.h"
#include "spim-syscall.h"
#include "explain.h"
#include "explain-internal.h"
#include "explain-source.h"

int explain_level = 0;
explain_encoding_choice explain_encoding = EXPLAIN_ENCODING_BY_LEVEL;
explain_practice_choice explain_practice = EXPLAIN_PRACTICE_OFF;

bool explain_active(void) {
  return explain_level > 0 || explain_practice != EXPLAIN_PRACTICE_OFF ||
         explain_encoding == EXPLAIN_ENCODING_BOX ||
         explain_encoding == EXPLAIN_ENCODING_DECODE;
}

constexpr int WRAP_WIDTH = 80;
constexpr int NARRATION_TEXT_SIZE = 160;

/* ------------ a step's facts ------------ */

typedef struct {
  int number;
  register_word before;
  register_word after;
} register_fact;

constexpr int READ_MAX = 3;

/* How far `more` has shown a step: the three narration levels, then the
   two encoding views. */
typedef enum {
  DEPTH_C = 1,
  DEPTH_INSTRUCTION = 2,
  DEPTH_MACHINE = 3,
  DEPTH_BOX = 4,
  DEPTH_DECODE = 5
} view_depth;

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

/* ------------ session state ------------ */

static step_facts last_step;
static bool have_last_step = false;
static view_depth last_depth = DEPTH_C;

/* The registers when the current source line's first instruction began. */
static register_word line_start_registers[GENERAL_PURPOSE_REGISTER_COUNT];

/* How many times each instruction has run: an open-addressed table keyed
   by address. */
typedef struct {
  memory_address address; /* 0 marks an empty slot */
  int count;
} run_count;
static run_count* run_counts = nullptr;
static size_t run_count_capacity = 0;
static size_t run_count_used = 0;

/* The steps not narrated since the last narrated one. */
static int skipped_count = 0;
static bool skipped_startup = false;
static bool skipped_kernel = false;
static const char* skipped_routine = nullptr;
static bool user_code_has_run = false;

/* What the C view printed last, to know when a heading is due. */
static int shown_file = 0;
static int shown_heading_line = -1;
static int shown_statement_line = -1;
static const char* shown_routine = nullptr;
static bool pass_announced = false;

static bool preamble_shown[4];

/* `watch`: the register (WATCH_NONE for none) or the C variable whose
   steps alone are narrated; "" for none. */
constexpr int WATCH_NONE = -1;
static int watch_register = WATCH_NONE;
static char watch_variable[OPERAND_TEXT_SIZE] = "";

/* -explain-only: the routines to narrate; none means every routine of the
   user's files. */
constexpr int ONLY_MAX = 16;
static char* only_routines[ONLY_MAX];
static int only_count = 0;

void explain_only(const char* labels) {
  char* const copy = strdup(labels);
  if (copy == nullptr) fatal_error("Insufficient memory\n");
  for (char* name = strtok(copy, ","); name != nullptr && only_count < ONLY_MAX;
       name = strtok(nullptr, ",")) {
    only_routines[only_count] = strdup(name);
    if (only_routines[only_count] == nullptr)
      fatal_error("Insufficient memory\n");
    only_count++;
  }
  free(copy);
}

/* ------------ output helpers ------------ */

[[gnu::format(printf, 1, 2)]] static void say(const char* format, ...) {
  char buffer[1024];
  va_list arguments;
  va_start(arguments, format);
  vsnprintf(buffer, sizeof buffer, format, arguments);
  va_end(arguments);
  write_output(message_out, "%s", buffer);
}

/* Print TEXT wrapped to WRAP_WIDTH columns: FIRST before its first line,
   REST (spaces, as wide) before the others.  A newline in TEXT is a
   space. */
static void say_wrapped(const char* first, const char* rest, const char* text) {
  const int width = WRAP_WIDTH - (int)strlen(first);
  const char* prefix = first;
  const char* at = text;
  while (true) {
    while (*at == ' ' || *at == '\n') at++;
    if (*at == '\0') break;
    /* Take words while they fit. */
    char line[WRAP_WIDTH + 1];
    int length = 0;
    while (*at != '\0') {
      const char* word_end = at;
      while (*word_end != '\0' && *word_end != ' ' && *word_end != '\n')
        word_end++;
      const int word_length = (int)(word_end - at);
      const int needed = length == 0 ? word_length : length + 1 + word_length;
      if (needed > width && length > 0) break;
      if (length > 0) line[length++] = ' ';
      const int copied = word_length <= WRAP_WIDTH - length
                             ? word_length
                             : WRAP_WIDTH - length;
      memcpy(line + length, at, (size_t)copied);
      length += copied;
      at = word_end;
      while (*at == ' ' || *at == '\n') at++;
    }
    line[length] = '\0';
    say("%s%s\n", prefix, line);
    prefix = rest;
  }
}

/* The text FUNCTION writes to message_out for INSTRUCTION, captured.
   The caller frees it. */
static char* capture(void (*function)(const mips_instruction*),
                     const mips_instruction* instruction) {
  char* buffer = nullptr;
  size_t size = 0;
  FILE* const stream = open_memstream(&buffer, &size);
  if (stream == nullptr) fatal_error("Insufficient memory\n");
  const port saved = message_out;
  message_out.file = stream;
  function(instruction);
  message_out = saved;
  fclose(stream);
  return buffer;
}

/* True when VALUE reads as an address: it lies in a part of the text,
   data or stack segments that is in use, or in the kernel's. */
static bool looks_like_address(register_word value) {
  const memory_address address = (memory_address)value;
  return (address >= TEXT_BOTTOM && address <= text_top) ||
         (address >= DATA_BOTTOM && address <= data_top) ||
         (address >= stack_bottom && address <= STACK_TOP) ||
         (address >= KERNEL_TEXT_BOTTOM && address <= kernel_text_top) ||
         (address >= KERNEL_DATA_BOTTOM && address <= kernel_data_top);
}

/* True when VALUE is better read in hex: too large to be a count. */
static bool reads_as_bits(register_word value) {
  return value < -32768 || value > 65535;
}

/* VALUE as the view at DEPTH shows it: an address in hex (or, in the C
   view, by the word "an address"), a number in decimal, with its hex
   beside it when WITH_HEX. */
static void value_text(register_word value,
                       view_depth depth,
                       bool with_hex,
                       char* out,
                       size_t out_size) {
  if (looks_like_address(value)) {
    if (depth == DEPTH_C)
      snprintf(out, out_size, "an address");
    else
      snprintf(out, out_size, "0x%08x", (uint32_t)value);
  } else if (reads_as_bits(value)) {
    snprintf(out, out_size, "0x%08x", (uint32_t)value);
  } else if (with_hex && depth >= DEPTH_MACHINE) {
    snprintf(out, out_size, "%d (0x%08x)", value, (uint32_t)value);
  } else {
    snprintf(out, out_size, "%d", value);
  }
}

/* ------------ where an instruction came from ------------ */

/* The line of its source file INSTRUCTION came from, or 0. */
static int source_line_number(const mips_instruction* instruction) {
  return instruction->source_file != 0 ? instruction->source_line_number : 0;
}

/* The file and line of the instruction at ADDRESS; false when there is
   no instruction there or it has no source line. */
static bool locate(memory_address address, int* file, int* line) {
  mips_instruction* instruction = nullptr;
  if (!memory_peek_instruction(address, &instruction) || instruction == nullptr)
    return false;
  *file = instruction->source_file;
  *line = source_line_number(instruction);
  return *line != 0;
}

/* A name for ADDRESS in an instruction's operand: the label defined
   there, else the address in hex. */
static void address_name(memory_address address, char* out, size_t out_size) {
  int file = 0;
  int line = 0;
  const char* const label = locate(address, &file, &line)
                                ? explain_source_label(file, line)
                                : nullptr;
  if (label != nullptr)
    snprintf(out, out_size, "%s", label);
  else
    snprintf(out, out_size, "0x%08x", address);
}

/* "line N", or what else to call the instruction at ADDRESS. */
static void place_name(memory_address address, char* out, size_t out_size) {
  int file = 0;
  int line = 0;
  mips_instruction* instruction = nullptr;
  if (memory_peek_instruction(address, &instruction) &&
      instruction != nullptr && instruction->source_file != 0 &&
      explain_source_is_startup(instruction->source_file))
    snprintf(out, out_size, "the startup code");
  else if (!locate(address, &file, &line))
    snprintf(out, out_size, "0x%08x", address);
  else if (explain_source_is_startup(file))
    snprintf(out, out_size, "the startup code");
  else
    snprintf(out, out_size, "line %d", line);
}

static int count_run(memory_address address) {
  if ((run_count_used + 1) * 2 > run_count_capacity) {
    const size_t old_capacity = run_count_capacity;
    run_count* const old = run_counts;
    run_count_capacity = old_capacity == 0 ? 256 : old_capacity * 2;
    run_counts =
        allocate_zeroed_or_exit(run_count_capacity * sizeof(run_count));
    for (size_t i = 0; i < old_capacity; i++) {
      if (old[i].address != 0) {
        size_t slot = (old[i].address >> 2) % run_count_capacity;
        while (run_counts[slot].address != 0)
          slot = (slot + 1) % run_count_capacity;
        run_counts[slot] = old[i];
      }
    }
    free(old);
  }
  size_t slot = (address >> 2) % run_count_capacity;
  while (run_counts[slot].address != 0 && run_counts[slot].address != address)
    slot = (slot + 1) % run_count_capacity;
  if (run_counts[slot].address == 0) {
    run_counts[slot].address = address;
    run_count_used++;
  }
  return ++run_counts[slot].count;
}

/* ------------ the real instruction as a statement ------------ */

static void set_register(operand* out, int number) {
  *out = (operand){.kind = OPERAND_REGISTER, .register_number = number};
  snprintf(out->text, sizeof out->text, "$%s", explain_register_name(number));
}

static void set_number(operand* out, int32_t number) {
  *out = (operand){.kind = OPERAND_NUMBER,
                   .register_number = -1,
                   .number = number};
  snprintf(out->text, sizeof out->text, "%d", number);
}

static void set_label(operand* out, memory_address address) {
  *out = (operand){.kind = OPERAND_LABEL, .register_number = -1};
  address_name(address, out->text, sizeof out->text);
}

/* True for the instructions whose 16-bit immediate the machine
   zero-extends. */
static bool zero_extends_immediate(int opcode) {
  return opcode == TOKEN_ANDI_OPCODE || opcode == TOKEN_ORI_OPCODE ||
         opcode == TOKEN_XORI_OPCODE || opcode == TOKEN_LUI_OPCODE;
}

/* Rebuild FACTS->real from the instruction's fields, and note the
   registers it reads.  Leaves has_real false for an operand shape the
   narration does not render (floating point, coprocessor). */
static void describe_real(step_facts* facts, const explain_snapshot* before) {
  const mips_instruction* const instruction = facts->instruction;
  const name_value_value* const entry =
      map_integer_to_name_value_value(opcode_table,
                                      OPCODE_COUNT,
                                      OPCODE(instruction));
  statement* const real = &facts->real;
  real->count = 0;
  snprintf(real->mnemonic,
           sizeof real->mnemonic,
           "%s",
           entry != nullptr ? entry->name : "?");
  facts->has_real = entry != nullptr;
  if (entry == nullptr) return;

  const int source_register = SOURCE_REGISTER(instruction);
  const int target_register = TARGET_REGISTER(instruction);
  const int destination_register = DESTINATION_REGISTER(instruction);
  const int32_t immediate = zero_extends_immediate(OPCODE(instruction))
                                ? (int32_t)(uint16_t)IMMEDIATE(instruction)
                                : (int32_t)IMMEDIATE(instruction);
  /* The registers the instruction reads, in operand order; -1 for none. */
  int reads[READ_MAX] = {-1, -1, -1};
  /* The address a branch goes to when taken, as run.c computes it. */
  const memory_address branch_target =
      before->program_counter + (memory_address)BRANCH_OFFSET(instruction) +
      (delayed_branches ? BYTES_PER_WORD : 0);

  switch (entry->value2) {
    case DESTINATION_REGISTER_SOURCE_REGISTER_TARGET_REGISTER_INSTRUCTION:
      set_register(&real->operands[0], destination_register);
      set_register(&real->operands[1], source_register);
      set_register(&real->operands[2], target_register);
      real->count = 3;
      reads[0] = source_register;
      reads[1] = target_register;
      break;
    case DESTINATION_REGISTER_TARGET_REGISTER_SOURCE_REGISTER_INSTRUCTION:
      set_register(&real->operands[0], destination_register);
      set_register(&real->operands[1], target_register);
      set_register(&real->operands[2], source_register);
      real->count = 3;
      reads[0] = target_register;
      reads[1] = source_register;
      break;
    case DESTINATION_REGISTER_TARGET_REGISTER_SHIFT_AMOUNT_INSTRUCTION:
      set_register(&real->operands[0], destination_register);
      set_register(&real->operands[1], target_register);
      set_number(&real->operands[2], SHIFT_AMOUNT(instruction));
      real->count = 3;
      reads[0] = target_register;
      break;
    case TARGET_REGISTER_SOURCE_REGISTER_IMMEDIATE_INSTRUCTION:
      set_register(&real->operands[0], target_register);
      set_register(&real->operands[1], source_register);
      set_number(&real->operands[2], immediate);
      real->count = 3;
      reads[0] = source_register;
      break;
    case TARGET_REGISTER_IMMEDIATE_INSTRUCTION:
      set_register(&real->operands[0], target_register);
      set_number(&real->operands[1], immediate);
      /* lui's operand is half of an address or a bit pattern. */
      snprintf(real->operands[1].text,
               sizeof real->operands[1].text,
               "0x%x",
               (uint32_t)immediate);
      real->count = 2;
      break;
    case TARGET_REGISTER_ADDRESS_INSTRUCTION: {
      set_register(&real->operands[0], target_register);
      operand* const memory = &real->operands[1];
      *memory = (operand){.kind = OPERAND_MEMORY,
                          .register_number = source_register,
                          .number = IMMEDIATE_OFFSET(instruction)};
      snprintf(memory->text,
               sizeof memory->text,
               "%d($%s)",
               IMMEDIATE_OFFSET(instruction),
               explain_register_name(source_register));
      real->count = 2;
      reads[0] = source_register;
      break;
    }
    case SOURCE_REGISTER_TARGET_REGISTER_INSTRUCTION:
      set_register(&real->operands[0], source_register);
      set_register(&real->operands[1], target_register);
      real->count = 2;
      reads[0] = source_register;
      reads[1] = target_register;
      break;
    case DESTINATION_REGISTER_INSTRUCTION:
      set_register(&real->operands[0], destination_register);
      real->count = 1;
      break;
    case SOURCE_REGISTER_INSTRUCTION:
      set_register(&real->operands[0], source_register);
      real->count = 1;
      reads[0] = source_register;
      break;
    case DESTINATION_REGISTER_SOURCE_REGISTER_INSTRUCTION:
      set_register(&real->operands[0], destination_register);
      set_register(&real->operands[1], source_register);
      real->count = 2;
      reads[0] = source_register;
      break;
    case BRANCH_SOURCE_REGISTER_LABEL_INSTRUCTION:
      set_register(&real->operands[0], source_register);
      set_label(&real->operands[1], branch_target);
      real->count = 2;
      reads[0] = source_register;
      break;
    case BRANCH_SOURCE_REGISTER_TARGET_REGISTER_LABEL_INSTRUCTION:
      set_register(&real->operands[0], source_register);
      set_register(&real->operands[1], target_register);
      set_label(&real->operands[2], branch_target);
      real->count = 3;
      reads[0] = source_register;
      reads[1] = target_register;
      break;
    case J_TYPE_INSTRUCTION:
      /* The top four bits of the PC above the 26-bit word index. */
      set_label(&real->operands[0],
                (before->program_counter & 0xf0000000u) |
                    ((memory_address)TARGET(instruction) << 2));
      real->count = 1;
      break;
    case NO_ARGUMENT_TYPE_INSTRUCTION:
      break;
    default:
      /* Floating-point and coprocessor operands: the step is narrated
         without a C rendering or a read list. */
      facts->has_real = false;
      break;
  }

  /* A store reads the register it stores. */
  switch (OPCODE(instruction)) {
    case TOKEN_SW_OPCODE:
    case TOKEN_SH_OPCODE:
    case TOKEN_SB_OPCODE:
      reads[1] = target_register;
      break;
    default:
      /* Every other instruction reads what its operand shape says. */
      break;
  }

  for (int i = 0; i < READ_MAX; i++) {
    bool listed = reads[i] <= 0; /* $zero is not worth listing */
    for (int j = 0; j < facts->read_count; j++) {
      if (facts->reads[j].number == reads[i]) listed = true;
    }
    if (!listed) {
      facts->reads[facts->read_count++] =
          (register_fact){.number = reads[i],
                          .before = before->registers[reads[i]],
                          .after = before->registers[reads[i]]};
    }
  }

  size_t length = (size_t)
      snprintf(facts->real_text, sizeof facts->real_text, "%s", real->mnemonic);
  for (int i = 0; i < real->count && length < sizeof facts->real_text; i++) {
    length += (size_t)snprintf(facts->real_text + length,
                               sizeof facts->real_text - length,
                               "%s%s",
                               i == 0 ? " " : ", ",
                               real->operands[i].text);
  }
}

/* The register an instruction of FACTS' operand shape writes even when
   the value it writes equals the old one; -1 when it has none. */
static int nominal_destination(const step_facts* facts) {
  if (!facts->has_real || facts->real.count == 0 ||
      facts->real.operands[0].kind != OPERAND_REGISTER)
    return -1;
  switch (explain_statement_kind(&facts->real)) {
    case STATEMENT_PLAIN: {
      /* mult, div and mthi/mtlo write HI/LO, not their first operand. */
      const int opcode = OPCODE(facts->instruction);
      const bool writes_high_low =
          opcode == TOKEN_MULT_OPCODE || opcode == TOKEN_MULTU_OPCODE ||
          opcode == TOKEN_DIV_OPCODE || opcode == TOKEN_DIVU_OPCODE ||
          opcode == TOKEN_MTHI_OPCODE || opcode == TOKEN_MTLO_OPCODE;
      return writes_high_low || strcmp(facts->real.mnemonic, "nop") == 0
                 ? -1
                 : facts->real.operands[0].register_number;
    }
    case STATEMENT_STORE:
    case STATEMENT_BRANCH:
    case STATEMENT_GOTO:
    case STATEMENT_CALL:
    case STATEMENT_RETURN:
    case STATEMENT_SYSCALL:
    case STATEMENT_UNKNOWN:
      return -1;
    default:
      fatal_error("nominal_destination: unknown statement kind\n");
      return -1;
  }
}

/* ------------ outcomes ------------ */

/* Append to OUT (", "-separated) how register NUMBER changed, as the
   view at DEPTH writes it.  SELF says the instruction also read it, so
   the old value matters. */
static void append_register_change(char* out,
                                   size_t out_size,
                                   int number,
                                   register_word before,
                                   register_word after,
                                   bool self,
                                   view_depth depth) {
  char old_text[32];
  char new_text[32];
  value_text(before, depth, false, old_text, sizeof old_text);
  value_text(after, depth, false, new_text, sizeof new_text);
  const size_t length = strlen(out);
  const char* const separator = length > 0 ? ", " : "";
  if (self && before != after && strcmp(old_text, new_text) != 0)
    snprintf(out + length,
             out_size - length,
             "%s%s: %s -> %s",
             separator,
             integer_register_names[number],
             old_text,
             new_text);
  else
    snprintf(out + length,
             out_size - length,
             "%s%s = %s",
             separator,
             integer_register_names[number],
             new_text);
}

/* True when STATEMENT names register NUMBER among its operands, from
   operand FROM on (a memory operand's base counts). */
static bool statement_uses(const statement* statement, int number, int from) {
  for (int i = from; i < statement->count; i++) {
    const operand* const operand = &statement->operands[i];
    if ((operand->kind == OPERAND_REGISTER ||
         operand->kind == OPERAND_MEMORY) &&
        operand->register_number == number)
      return true;
  }
  return false;
}

/* The memory operand of STATEMENT (its second operand, for a load or
   store), or null. */
static const operand* memory_operand(const statement* statement) {
  return statement->count == 2 &&
                 (statement->operands[1].kind == OPERAND_MEMORY ||
                  statement->operands[1].kind == OPERAND_LABEL)
             ? &statement->operands[1]
             : nullptr;
}

/* What the system call in FACTS did, in a few words. */
static void syscall_outcome(const step_facts* facts,
                            const explain_snapshot* before,
                            char* out,
                            size_t out_size) {
  const register_word argument = before->registers[ARGUMENT_REGISTER_0];
  const register_word result = general_purpose_registers[VALUE_REGISTER_0];
  switch (facts->syscall_number) {
    case PRINT_INT_SYSCALL:
      snprintf(out, out_size, "printed \"%d\"", argument);
      break;
    case PRINT_STRING_SYSCALL: {
      /* The string, with what cannot be shown escaped, up to a length
         that keeps the outcome on its line. */
      constexpr int SHOWN_MAX = 32;
      size_t length = (size_t)snprintf(out, out_size, "printed \"");
      for (int i = 0; i < SHOWN_MAX && length + 8 < out_size; i++) {
        const int byte =
            explain_peek((memory_address)argument + (memory_address)i, 1);
        if (byte == 0) break;
        if (byte == '\n')
          length += (size_t)snprintf(out + length, out_size - length, "\\n");
        else if (byte == '\t')
          length += (size_t)snprintf(out + length, out_size - length, "\\t");
        else if (isprint(byte))
          length +=
              (size_t)snprintf(out + length, out_size - length, "%c", byte);
        else
          length += (size_t)
              snprintf(out + length, out_size - length, "\\x%02x", byte);
        if (i == SHOWN_MAX - 1)
          length += (size_t)snprintf(out + length, out_size - length, "...");
      }
      snprintf(out + length, out_size - length, "\"");
      break;
    }
    case PRINT_CHARACTER_SYSCALL:
      if (isprint(argument & 0xff))
        snprintf(out, out_size, "printed '%c'", argument & 0xff);
      else
        snprintf(out, out_size, "printed the character %d", argument & 0xff);
      break;
    case READ_INT_SYSCALL:
      snprintf(out, out_size, "read the number %d into v0", result);
      break;
    case READ_CHARACTER_SYSCALL:
      snprintf(out, out_size, "read a character into v0 (%d)", result);
      break;
    case READ_STRING_SYSCALL:
      snprintf(out, out_size, "read a line into the buffer a0 points to");
      break;
    case EXIT_SYSCALL:
    case EXIT2_SYSCALL:
      snprintf(out, out_size, "the program ended");
      break;
    default:
      snprintf(out,
               out_size,
               "ran system call %d; v0 = %d",
               facts->syscall_number,
               result);
      break;
  }
}

/* The system call in FACTS as a C call, using the names of the demos'
   examples/src/io.h and os.h. */
static void syscall_c(const step_facts* facts, char* out, size_t out_size) {
  switch (facts->syscall_number) {
    case PRINT_INT_SYSCALL:
      snprintf(out, out_size, "print_int(a0);");
      break;
    case PRINT_STRING_SYSCALL:
      snprintf(out, out_size, "print_string(a0);");
      break;
    case PRINT_CHARACTER_SYSCALL:
      snprintf(out, out_size, "print_char(a0);");
      break;
    case READ_INT_SYSCALL:
      snprintf(out, out_size, "v0 = read_int();");
      break;
    case READ_CHARACTER_SYSCALL:
      snprintf(out, out_size, "v0 = read_char();");
      break;
    case READ_STRING_SYSCALL:
      snprintf(out, out_size, "read_string(a0, a1);");
      break;
    case EXIT_SYSCALL:
      snprintf(out, out_size, "os_exit(0);");
      break;
    case EXIT2_SYSCALL:
      snprintf(out, out_size, "os_exit(a0);");
      break;
    case OPEN_SYSCALL:
      snprintf(out, out_size, "v0 = open(a0, a1, a2);");
      break;
    case READ_SYSCALL:
      snprintf(out, out_size, "v0 = read(a0, a1, a2);");
      break;
    case WRITE_SYSCALL:
      snprintf(out, out_size, "v0 = write(a0, a1, a2);");
      break;
    case CLOSE_SYSCALL:
      snprintf(out, out_size, "close(a0);");
      break;
    case SBRK_SYSCALL:
      snprintf(out, out_size, "v0 = sbrk(a0);");
      break;
    default:
      /* No C name: the step shows the call number in its outcome. */
      out[0] = '\0';
      break;
  }
}

/* The outcome of STATEMENT, one of the two a step has: the real
   instruction's, with REGISTERS the registers before it, or its source
   line's, with REGISTERS the registers when the line began.  Written for
   the view at DEPTH. */
static void describe_outcome(const step_facts* facts,
                             const statement* statement,
                             const register_word* registers,
                             const explain_snapshot* before,
                             view_depth depth,
                             char* out,
                             size_t out_size) {
  out[0] = '\0';
  char next[48];
  place_name(facts->next_program_counter, next, sizeof next);
  const statement_kind kind =
      facts->is_syscall ? STATEMENT_SYSCALL : explain_statement_kind(statement);
  switch (kind) {
    case STATEMENT_BRANCH: {
      char condition[NARRATION_TEXT_SIZE];
      bool holds = false;
      const char* const target = explain_statement_target(statement);
      if (!explain_branch_condition(statement,
                                    registers,
                                    depth != DEPTH_C,
                                    condition,
                                    sizeof condition,
                                    &holds)) {
        holds = facts->transfers;
        snprintf(condition, sizeof condition, "the condition");
      }
      if (depth == DEPTH_C)
        snprintf(out,
                 out_size,
                 holds ? "%s is true: go to %s" : "%s is false: go on",
                 condition,
                 target);
      else
        snprintf(out,
                 out_size,
                 holds ? "taken: %s is true, so %s runs next"
                       : "not taken: %s is false, so %s runs next",
                 condition,
                 next);
      break;
    }
    case STATEMENT_GOTO:
      snprintf(out,
               out_size,
               "go to %s (%s)",
               explain_statement_target(statement),
               next);
      break;
    case STATEMENT_CALL: {
      const char* const target = explain_statement_target(statement);
      if (target != nullptr)
        snprintf(out, out_size, "call %s (%s)", target, next);
      else
        snprintf(out, out_size, "call the routine at %s", next);
      break;
    }
    case STATEMENT_RETURN:
      snprintf(out,
               out_size,
               statement->operands[0].register_number == 31 ? "return to %s"
                                                            : "go to %s",
               next);
      break;
    case STATEMENT_SYSCALL:
      syscall_outcome(facts, before, out, out_size);
      break;
    case STATEMENT_STORE:
    case STATEMENT_PLAIN:
    case STATEMENT_UNKNOWN: {
      /* The registers the statement names that changed, and its
         destination even when that kept its value. */
      const int destination =
          kind == STATEMENT_PLAIN && statement->count > 0 &&
                  statement->operands[0].kind == OPERAND_REGISTER
              ? statement->operands[0].register_number
              : -1;
      for (int i = 1; i < GENERAL_PURPOSE_REGISTER_COUNT; i++) {
        const bool changed = general_purpose_registers[i] != registers[i];
        const bool named = statement_uses(statement, i, 0);
        const bool is_destination = i == destination && facts->write_count > 0;
        if ((changed && (named || kind == STATEMENT_UNKNOWN)) ||
            (is_destination && nominal_destination(facts) >= 0))
          append_register_change(out,
                                 out_size,
                                 i,
                                 registers[i],
                                 general_purpose_registers[i],
                                 statement_uses(statement, i, 1),
                                 depth);
      }
      if (facts->writes_memory) {
        char place[NARRATION_TEXT_SIZE];
        const operand* const memory = memory_operand(statement);
        if (memory != nullptr)
          explain_render_memory(statement->mnemonic,
                                memory,
                                facts->file,
                                facts->line,
                                place,
                                sizeof place);
        else
          snprintf(place, sizeof place, "memory");
        char old_text[32];
        char new_text[32];
        value_text(facts->memory_before,
                   depth,
                   false,
                   old_text,
                   sizeof old_text);
        value_text(facts->memory_after,
                   depth,
                   false,
                   new_text,
                   sizeof new_text);
        const size_t length = strlen(out);
        if (facts->memory_before != facts->memory_after &&
            strcmp(old_text, new_text) != 0)
          snprintf(out + length,
                   out_size - length,
                   "%s%s: %s -> %s",
                   length > 0 ? ", " : "",
                   place,
                   old_text,
                   new_text);
        else
          snprintf(out + length,
                   out_size - length,
                   "%s%s = %s",
                   length > 0 ? ", " : "",
                   place,
                   new_text);
      }
      /* A multiply or divide is for its HI and LO, changed or not. */
      const bool sets_high_low =
          statement->count == 2 &&
          (strncmp(statement->mnemonic, "mult", 4) == 0 ||
           strncmp(statement->mnemonic, "div", 3) == 0);
      if (facts->low_changed || facts->high_changed || sets_high_low) {
        const size_t length = strlen(out);
        snprintf(out + length,
                 out_size - length,
                 "%slo = %d, hi = %d",
                 length > 0 ? ", " : "",
                 MULTIPLY_DIVIDE_LOW,
                 MULTIPLY_DIVIDE_HIGH);
      }
      if (out[0] == '\0')
        snprintf(out,
                 out_size,
                 kind == STATEMENT_UNKNOWN ? "(no register changed)"
                                           : "nothing changed");
      break;
    }
    default:
      fatal_error("describe_outcome: unknown statement kind %d\n", (int)kind);
      break;
  }
  if (facts->raised_exception) {
    static const char* const exception_names[] = {
        [EXCEPTION_CODE_ADDRESS_ERROR_LOAD] = "an address error on a load",
        [EXCEPTION_CODE_ADDRESS_ERROR_STORE] = "an address error on a store",
        [EXCEPTION_CODE_INSTRUCTION_BUS_ERROR] = "a bad instruction address",
        [EXCEPTION_CODE_DATA_BUS_ERROR] = "a bad data address",
        [EXCEPTION_CODE_BREAKPOINT] = "a breakpoint",
        [EXCEPTION_CODE_RESERVED_INSTRUCTION] = "a reserved instruction",
        [EXCEPTION_CODE_ARITHMETIC_OVERFLOW] = "an arithmetic overflow",
        [EXCEPTION_CODE_TRAP] = "a trap",
    };
    const int code = facts->exception_code;
    const char* const name =
        code >= 0 &&
                (size_t)code <
                    sizeof exception_names / sizeof exception_names[0] &&
                exception_names[code] != nullptr
            ? exception_names[code]
            : "an exception";
    snprintf(out,
             out_size,
             "exception %d (%s): the instruction did not finish",
             code,
             name);
  }
}

/* ------------ gathering ------------ */

static void gather(const mips_instruction* instruction, step_facts* facts) {
  const explain_snapshot before = explain_save_snapshot();
  *facts = (step_facts){.instruction = instruction,
                        .program_counter = before.program_counter,
                        .next_program_counter = PROGRAM_COUNTER,
                        .file = instruction->source_file,
                        .line = source_line_number(instruction),
                        .part = 1,
                        .part_count = 1,
                        .ends_line = true};
  facts->execution_count = count_run(facts->program_counter);
  facts->transfers =
      facts->next_program_counter != facts->program_counter + BYTES_PER_WORD;
  facts->raised_exception = exception_occurred;
  /* With delayed branches the instruction after a branch or jump runs,
     and is narrated, before the branch is. */
  mips_instruction* previous = nullptr;
  if (delayed_branches &&
      memory_peek_instruction(facts->program_counter - BYTES_PER_WORD,
                              &previous) &&
      previous != nullptr) {
    const name_value_value* const entry =
        map_integer_to_name_value_value(opcode_table,
                                        OPCODE_COUNT,
                                        OPCODE(previous));
    const int opcode = OPCODE(previous);
    facts->in_delay_slot =
        opcode == TOKEN_JR_OPCODE || opcode == TOKEN_JALR_OPCODE ||
        (entry != nullptr &&
         (entry->value2 == BRANCH_SOURCE_REGISTER_LABEL_INSTRUCTION ||
          entry->value2 ==
              BRANCH_SOURCE_REGISTER_TARGET_REGISTER_LABEL_INSTRUCTION ||
          entry->value2 == J_TYPE_INSTRUCTION));
  }
  facts->exception_code = (int)coprocessor_0_exception_code;

  /* The real instructions one source line became sit next to each
     other, so the instruction's place among them is counted from its
     neighbors (the assembler records an expansion only for some). */
  if (facts->line != 0) {
    int file = 0;
    int line = 0;
    memory_address at = facts->program_counter;
    while (locate(at - BYTES_PER_WORD, &file, &line) && file == facts->file &&
           line == facts->line) {
      at -= BYTES_PER_WORD;
      facts->part++;
    }
    facts->part_count = facts->part;
    at = facts->program_counter;
    while (locate(at + BYTES_PER_WORD, &file, &line) && file == facts->file &&
           line == facts->line) {
      at += BYTES_PER_WORD;
      facts->part_count++;
    }
    facts->ends_line = facts->part == facts->part_count;
  }
  facts->from_pseudo =
      instruction->expansion_of != nullptr && instruction->expansion_of_pseudo;
  if (facts->part <= 1)
    memcpy(line_start_registers, before.registers, sizeof line_start_registers);
  memcpy(facts->line_registers,
         line_start_registers,
         sizeof facts->line_registers);

  char line_text[512];
  facts->has_source = explain_source_line_text(facts->file,
                                               facts->line,
                                               line_text,
                                               sizeof line_text) &&
                      explain_parse_statement(line_text,
                                              &facts->source,
                                              facts->source_text,
                                              sizeof facts->source_text);

  describe_real(facts, &before);

  /* Memory: a load reads it, a store writes it. */
  int width = 0;
  bool is_store = false;
  switch (OPCODE(instruction)) {
    case TOKEN_LW_OPCODE:
      width = 4;
      break;
    case TOKEN_LH_OPCODE:
    case TOKEN_LHU_OPCODE:
      width = 2;
      break;
    case TOKEN_LB_OPCODE:
    case TOKEN_LBU_OPCODE:
      width = 1;
      break;
    case TOKEN_SW_OPCODE:
      width = 4;
      is_store = true;
      break;
    case TOKEN_SH_OPCODE:
      width = 2;
      is_store = true;
      break;
    case TOKEN_SB_OPCODE:
      width = 1;
      is_store = true;
      break;
    default:
      /* The other loads and stores (unaligned, linked, floating point)
         are narrated by their machine prose only. */
      break;
  }
  if (width != 0) {
    facts->memory_width = width;
    facts->memory_base = BASE(instruction);
    facts->memory_offset = IMMEDIATE_OFFSET(instruction);
    facts->memory_address =
        (memory_address)(before.registers[facts->memory_base] +
                         facts->memory_offset);
    facts->memory_after = explain_peek(facts->memory_address, width);
    facts->memory_before = is_store ? before.memory_value : facts->memory_after;
    facts->reads_memory = !is_store;
    facts->writes_memory = is_store && !facts->raised_exception;
  }

  /* Writes: every register that changed, and the destination. */
  const int destination = nominal_destination(facts);
  for (int i = 1; i < GENERAL_PURPOSE_REGISTER_COUNT; i++) {
    if (general_purpose_registers[i] != before.registers[i] ||
        (i == destination && !facts->raised_exception))
      facts->writes[facts->write_count++] =
          (register_fact){.number = i,
                          .before = before.registers[i],
                          .after = general_purpose_registers[i]};
  }
  facts->high_before = before.multiply_divide_high;
  facts->low_before = before.multiply_divide_low;
  facts->high_changed = MULTIPLY_DIVIDE_HIGH != before.multiply_divide_high;
  facts->low_changed = MULTIPLY_DIVIDE_LOW != before.multiply_divide_low;

  facts->is_syscall = OPCODE(instruction) == TOKEN_SYSCALL_OPCODE;
  facts->syscall_number = before.registers[VALUE_REGISTER_0];

  /* The C renderings. */
  if (facts->is_syscall) {
    syscall_c(facts, facts->real_c, sizeof facts->real_c);
    snprintf(facts->source_c, sizeof facts->source_c, "%s", facts->real_c);
  } else {
    if (facts->has_real)
      (void)explain_render_c(&facts->real,
                             facts->file,
                             facts->line,
                             facts->real_c,
                             sizeof facts->real_c);
    if (facts->has_source)
      (void)explain_render_c(&facts->source,
                             facts->file,
                             facts->line,
                             facts->source_c,
                             sizeof facts->source_c);
  }
}

/* Fill FACTS' two outcomes for the view at DEPTH.  A line the narration
   cannot read as C takes the real instruction's outcome. */
static void describe_outcomes(step_facts* facts, view_depth depth) {
  const explain_snapshot before = explain_save_snapshot();
  describe_outcome(facts,
                   &facts->real,
                   before.registers,
                   &before,
                   depth,
                   facts->real_outcome,
                   sizeof facts->real_outcome);
  if (facts->has_source &&
      (facts->is_syscall ||
       explain_statement_kind(&facts->source) != STATEMENT_UNKNOWN))
    describe_outcome(facts,
                     &facts->source,
                     facts->line_registers,
                     &before,
                     depth,
                     facts->line_outcome,
                     sizeof facts->line_outcome);
  else
    snprintf(facts->line_outcome,
             sizeof facts->line_outcome,
             "%s",
             facts->real_outcome);
}

/* ------------ what is narrated ------------ */

/* The routine FACTS' instruction belongs to, or null. */
static const char* routine_of(const step_facts* facts) {
  return facts->line != 0 ? explain_source_routine(facts->file, facts->line)
                          : nullptr;
}

/* True when the step touches what `watch` names (or nothing is watched):
   it reads or writes the register, or its load or store names the
   variable, as the SYMBOL TABLE or a data label gives it. */
static bool touches_watch(const step_facts* facts) {
  if (watch_register != WATCH_NONE) {
    for (int i = 0; i < facts->read_count; i++) {
      if (facts->reads[i].number == watch_register) return true;
    }
    for (int i = 0; i < facts->write_count; i++) {
      if (facts->writes[i].number == watch_register) return true;
    }
    return false;
  } else if (watch_variable[0] != '\0') {
    if (facts->memory_width == 0) return false;
    const char* name =
        facts->has_real ? explain_source_variable(facts->file,
                                                  facts->line,
                                                  facts->real.operands[1].text)
                        : nullptr;
    const operand* const memory =
        facts->has_source ? memory_operand(&facts->source) : nullptr;
    if (name == nullptr && memory != nullptr) {
      name = explain_source_variable(facts->file, facts->line, memory->text);
      if (name == nullptr && memory->kind == OPERAND_LABEL) name = memory->text;
    }
    return name != nullptr && strcmp(name, watch_variable) == 0;
  } else {
    return true;
  }
}

/* True when the step is narrated in full: it touches what `watch` names,
   and it is in a routine -explain-only names, or with no such list,
   anywhere outside the startup files. */
static bool is_narrated(const step_facts* facts) {
  if (!touches_watch(facts)) {
    return false;
  } else if (only_count == 0) {
    return !explain_source_is_startup(facts->file);
  } else {
    const char* const routine = routine_of(facts);
    for (int i = 0; i < only_count; i++) {
      if (routine != nullptr && strcmp(routine, only_routines[i]) == 0)
        return true;
    }
    return false;
  }
}

/* True when FACTS' step, not narrated, is another kind of code than the
   run of skipped steps before it (the startup code, the exception
   handler, or one routine), so that run is to be summarized first. */
static bool ends_skipped_run(const step_facts* facts) {
  return skipped_count > 0 &&
         (explain_source_is_startup(facts->file) != skipped_startup ||
          (facts->program_counter >= KERNEL_TEXT_BOTTOM) != skipped_kernel ||
          routine_of(facts) != skipped_routine);
}

/* Count a step that is not narrated. */
static void note_skipped(const step_facts* facts) {
  if (skipped_count == 0) {
    skipped_startup = explain_source_is_startup(facts->file);
    skipped_kernel = facts->program_counter >= KERNEL_TEXT_BOTTOM;
    skipped_routine = routine_of(facts);
  }
  skipped_count++;
  if (!skipped_startup && !skipped_kernel) user_code_has_run = true;
}

/* Say in one line what ran without narration.  AT_EXIT says the program
   is ending. */
static void flush_skipped(bool at_exit) {
  if (skipped_count == 0) return;
  const char* const plural = skipped_count == 1 ? "" : "s";
  if (skipped_kernel)
    say("[the exception handler ran %d instruction%s]\n",
        skipped_count,
        plural);
  else if (skipped_startup && !user_code_has_run)
    say("[startup code: %d instruction%s set up argc and argv, then called "
        "main]\n",
        skipped_count,
        plural);
  else if (skipped_startup && at_exit)
    say("[exit code: %d instruction%s passed main's return value to the exit "
        "system call]\n",
        skipped_count,
        plural);
  else if (skipped_routine != nullptr)
    say("[%s ran %d instruction%s, not narrated]\n",
        skipped_routine,
        skipped_count,
        plural);
  else
    say("[%d instruction%s ran, not narrated]\n", skipped_count, plural);
  skipped_count = 0;
  /* A heading is due again after the interruption. */
  shown_heading_line = -1;
}

/* ------------ the glossary ------------ */

/* The terms the narration explains the first time each appears.  LEVEL
   is the lowest level that may use the term; tests/explain-glossary.tsv
   lists the same terms for the test that checks no view uses one above
   its level. */
typedef enum {
  TERM_PROGRAM_COUNTER,
  TERM_ZERO,
  TERM_ASSEMBLER_TEMPORARY,
  TERM_VALUE_REGISTER,
  TERM_ARGUMENT_REGISTER,
  TERM_RETURN_ADDRESS,
  TERM_STACK_POINTER,
  TERM_FRAME_POINTER,
  TERM_PSEUDO_INSTRUCTION,
  TERM_EXPANDED,
  TERM_LABEL,
  TERM_BASE_OFFSET,
  TERM_SYSCALL,
  TERM_HIGH_LOW,
  TERM_SIGN_EXTENSION,
  TERM_OVERFLOW_TRAP,
  TERM_ALIGNMENT,
  TERM_DELAY_SLOT,
  TERM_OPERAND_NAMES,
  TERM_TEXTBOOK,
  TERM_COUNT
} glossary_term;

typedef struct {
  int level;
  const char* name;
  const char* text;
} glossary_entry;

static const glossary_entry glossary[TERM_COUNT] = {
    [TERM_PROGRAM_COUNTER] =
        {.level = 2,
         .name = "PC",
         .text = "the program counter, the address of the instruction that "
                 "runs next. Addresses are written in hex (0x...)."},
    [TERM_ZERO] = {.level = 2,
                   .name = "$zero",
                   .text = "a register that always holds 0; writing to it "
                           "changes nothing."},
    [TERM_ASSEMBLER_TEMPORARY] =
        {.level = 2,
         .name = "$at",
         .text = "the assembler's scratch register. It appears in the "
                 "instructions the assembler writes for you; you never write "
                 "to it."},
    [TERM_VALUE_REGISTER] =
        {.level = 2,
         .name = "$v0",
         .text = "holds a function's return value, and the number of the "
                 "system call a `syscall` asks for."},
    [TERM_ARGUMENT_REGISTER] =
        {.level = 2,
         .name = "$a0",
         .text = "$a0 to $a3 carry the arguments of a function call or a "
                 "system call."},
    [TERM_RETURN_ADDRESS] =
        {.level = 2,
         .name = "$ra",
         .text = "the return address: `jal` puts the address of the "
                 "instruction after the call here, and `jr $ra` goes back to "
                 "it."},
    [TERM_STACK_POINTER] =
        {.level = 2,
         .name = "$sp",
         .text = "the stack pointer: the address of the lowest word of the "
                 "stack, which is the newest one. The stack grows downward, "
                 "toward lower addresses: a function makes room for its "
                 "variables by subtracting from $sp, and gives the room back "
                 "by adding."},
    [TERM_FRAME_POINTER] =
        {.level = 2,
         .name = "$fp",
         .text = "the frame pointer: a fixed address inside the current "
                 "function's part of the stack, which its variables are "
                 "found from (-8($fp) is the word 8 bytes below it)."},
    [TERM_PSEUDO_INSTRUCTION] =
        {.level = 2,
         .name = "pseudo-instruction",
         .text = "shorthand the assembler accepts and rewrites as one or "
                 "more real instructions; \"2 of 2\" is the second real "
                 "instruction the line became."},
    [TERM_EXPANDED] =
        {.level = 2,
         .name = "expanded instruction",
         .text = "an operand that does not fit in one instruction (a label's "
                 "address, a large constant) makes the assembler write more "
                 "than one."},
    [TERM_LABEL] = {.level = 2,
                    .name = "label",
                    .text = "a name for an address: a place in the program "
                            "to go to, or a piece of data."},
    [TERM_BASE_OFFSET] =
        {.level = 2,
         .name = "N($reg)",
         .text = "base + offset addressing: the memory at the address in "
                 "the register plus N bytes."},
    [TERM_SYSCALL] =
        {.level = 2,
         .name = "syscall",
         .text = "asks the operating system for a service (print, read, "
                 "exit); $v0 says which one."},
    [TERM_HIGH_LOW] =
        {.level = 2,
         .name = "HI and LO",
         .text = "two registers that multiply and divide write: the product "
                 "(or quotient) in LO, its upper half (or the remainder) in "
                 "HI. `mflo` and `mfhi` copy them out."},
    [TERM_SIGN_EXTENSION] =
        {.level = 3,
         .name = "sign extension",
         .text = "a 16-bit immediate or an 8- or 16-bit load is widened to "
                 "32 bits by copying its top bit, so a negative number stays "
                 "negative; zero extension fills with 0 instead."},
    [TERM_OVERFLOW_TRAP] =
        {.level = 3,
         .name = "overflow trap",
         .text = "add, addi and sub raise an exception when the signed "
                 "result does not fit in 32 bits; the `u` forms wrap around "
                 "instead."},
    [TERM_ALIGNMENT] =
        {.level = 3,
         .name = "alignment",
         .text = "a word's address must be a multiple of 4 and a half's a "
                 "multiple of 2, or the load or store raises an address "
                 "error."},
    [TERM_DELAY_SLOT] =
        {.level = 3,
         .name = "delay slot",
         .text = "with -delayed_branches the instruction after a branch or "
                 "jump runs before control transfers."},
    [TERM_OPERAND_NAMES] =
        {.level = 3,
         .name = "$rd, $rs, $rt",
         .text = "how the description of a pseudo-instruction names its "
                 "operands, whichever registers you wrote: $rd is the "
                 "register it writes, $rs and $rt are the ones it reads. "
                 "`imm` is a constant."},
    [TERM_TEXTBOOK] =
        {.level = 3,
         .name = "COD",
         .text = "the textbook \"Computer Organization and Design\" by "
                 "Patterson and Hennessy; \"COD §2.8\" is its section 2.8."},
};

static bool term_seen[TERM_COUNT];

/* The categories and letter modifiers already explained, by the address
   of their name (the strings are explain.c's static tables). */
constexpr int SEEN_NAMES_MAX = 32;
static const char* seen_names[SEEN_NAMES_MAX];
static int seen_name_count = 0;

static bool name_was_seen(const char* name, bool mark) {
  for (int i = 0; i < seen_name_count; i++) {
    if (seen_names[i] == name) return true;
  }
  if (mark && seen_name_count < SEEN_NAMES_MAX)
    seen_names[seen_name_count++] = name;
  return false;
}

static void say_section(const char* label, const char* text) {
  char first[32];
  snprintf(first, sizeof first, "     %-9s ", label);
  say_wrapped(first, "               ", text);
}

/* Print the `new here` lines for the terms FACTS uses that the session
   has not explained (or all of them, when FORCE), up to LEVEL. */
static void say_new_terms(const step_facts* facts, int level, bool force) {
  bool uses[TERM_COUNT] = {};
  const int opcode = OPCODE(facts->instruction);
  uses[TERM_PROGRAM_COUNTER] = true;
  for (int i = 0; i < facts->real.count && facts->has_real; i++) {
    const operand* const operand = &facts->real.operands[i];
    if (operand->kind == OPERAND_REGISTER || operand->kind == OPERAND_MEMORY) {
      switch (operand->register_number) {
        case 0:
          uses[TERM_ZERO] = true;
          break;
        case 1:
          uses[TERM_ASSEMBLER_TEMPORARY] = true;
          break;
        case 2:
          uses[TERM_VALUE_REGISTER] = true;
          break;
        case 4:
          uses[TERM_ARGUMENT_REGISTER] = true;
          break;
        case 29:
          uses[TERM_STACK_POINTER] = true;
          break;
        case 30:
          uses[TERM_FRAME_POINTER] = true;
          break;
        case 31:
          uses[TERM_RETURN_ADDRESS] = true;
          break;
        default:
          /* The other registers have no role to explain. */
          break;
      }
    }
    if (operand->kind == OPERAND_MEMORY) uses[TERM_BASE_OFFSET] = true;
  }
  const statement_kind kind = facts->has_real
                                  ? explain_statement_kind(&facts->real)
                                  : STATEMENT_UNKNOWN;
  uses[TERM_PSEUDO_INSTRUCTION] = facts->from_pseudo;
  uses[TERM_EXPANDED] = facts->part_count > 1 && !facts->from_pseudo;
  uses[TERM_LABEL] = kind == STATEMENT_BRANCH || kind == STATEMENT_GOTO ||
                     kind == STATEMENT_CALL;
  uses[TERM_RETURN_ADDRESS] =
      uses[TERM_RETURN_ADDRESS] || opcode == TOKEN_JAL_OPCODE;
  uses[TERM_SYSCALL] = facts->is_syscall;
  uses[TERM_VALUE_REGISTER] = uses[TERM_VALUE_REGISTER] || facts->is_syscall;
  uses[TERM_HIGH_LOW] = facts->high_changed || facts->low_changed ||
                        opcode == TOKEN_MFHI_OPCODE ||
                        opcode == TOKEN_MFLO_OPCODE;
  uses[TERM_SIGN_EXTENSION] =
      opcode == TOKEN_ADDI_OPCODE || opcode == TOKEN_ADDIU_OPCODE ||
      opcode == TOKEN_SLTI_OPCODE || opcode == TOKEN_SLTIU_OPCODE ||
      opcode == TOKEN_LB_OPCODE || opcode == TOKEN_LH_OPCODE ||
      opcode == TOKEN_LBU_OPCODE || opcode == TOKEN_LHU_OPCODE;
  uses[TERM_OVERFLOW_TRAP] =
      opcode == TOKEN_ADD_OPCODE || opcode == TOKEN_ADDI_OPCODE ||
      opcode == TOKEN_SUB_OPCODE || opcode == TOKEN_ADDU_OPCODE ||
      opcode == TOKEN_ADDIU_OPCODE || opcode == TOKEN_SUBU_OPCODE;
  uses[TERM_ALIGNMENT] = facts->memory_width > 1;
  uses[TERM_DELAY_SLOT] =
      delayed_branches && (kind == STATEMENT_BRANCH || kind == STATEMENT_GOTO ||
                           kind == STATEMENT_CALL || kind == STATEMENT_RETURN);
  const char* category = nullptr;
  const char* description = nullptr;
  explain_category(facts->instruction, &category, &description);
  uses[TERM_OPERAND_NAMES] = facts->from_pseudo && facts->part == 1;
  uses[TERM_TEXTBOOK] =
      description != nullptr && strstr(description, "(COD") != nullptr;

  const char* label = "new here";
  for (int term = 0; term < TERM_COUNT; term++) {
    if (uses[term] && glossary[term].level <= level &&
        (force || !term_seen[term])) {
      char text[512];
      snprintf(text,
               sizeof text,
               "%s: %s",
               glossary[term].name,
               glossary[term].text);
      say_section(label, text);
      label = "";
      term_seen[term] = true;
    }
  }

  /* The instruction's category, and at the machine level the letters of
     its mnemonic. */
  if (category != nullptr && (!name_was_seen(category, true) || force)) {
    char text[512];
    snprintf(text, sizeof text, "%s instructions: %s", category, description);
    /* The textbook citation that ends a description belongs to the
       machine level. */
    char* const citation = strstr(text, " (COD");
    if (level < 3 && citation != nullptr) *citation = '\0';
    say_section(label, text);
    label = "";
  }
  if (level >= 3) {
    const char* letters[EXPLAIN_MODIFIER_MAX];
    const char* descriptions[EXPLAIN_MODIFIER_MAX];
    const int count =
        explain_modifiers(facts->instruction, letters, descriptions);
    for (int i = 0; i < count; i++) {
      if (!name_was_seen(letters[i], true) || force) {
        char text[512];
        snprintf(text,
                 sizeof text,
                 "%s in `%s`: %s",
                 letters[i],
                 facts->real.mnemonic,
                 descriptions[i]);
        say_section(label, text);
        label = "";
      }
    }
  }
}

/* ------------ the instruction's fields ------------ */

/* The names the encoding views print: the formats, in explain_format's
   order, then the fields. */
typedef enum {
  FIELD_R_TYPE = EXPLAIN_FORMAT_R,
  FIELD_I_TYPE = EXPLAIN_FORMAT_I,
  FIELD_J_TYPE = EXPLAIN_FORMAT_J,
  FIELD_OPCODE,
  FIELD_RS,
  FIELD_RT,
  FIELD_RD,
  FIELD_SHAMT,
  FIELD_FUNCT,
  FIELD_IMMEDIATE,
  FIELD_TARGET,
  FIELD_COUNT
} field_term;

static const char* const field_texts[FIELD_COUNT] = {
    [FIELD_R_TYPE] =
        "R-type: the layout of an instruction whose operands are "
        "all registers.",
    [FIELD_I_TYPE] =
        "I-type: the layout of an instruction that holds a "
        "16-bit constant.",
    [FIELD_J_TYPE] =
        "J-type: the layout of `j` and `jal`, which hold the "
        "place to jump to.",
    [FIELD_OPCODE] =
        "opcode: operation code, the first 6 of the "
        "instruction's 32 bits: which instruction this is, or "
        "which group of instructions it belongs to.",
    [FIELD_RS] =
        "rs: register source, the number of a register the "
        "instruction reads.",
    [FIELD_RT] =
        "rt: register target. In an R-type instruction it is a "
        "second register to read; in a load, or arithmetic with a "
        "constant, it is the destination. The `here` line under the "
        "fields says which.",
    [FIELD_RD] =
        "rd: register destination, the register an R-type "
        "instruction writes.",
    [FIELD_SHAMT] =
        "shamt: shift amount, how many places a shift moves the "
        "bits; 0 in other instructions.",
    [FIELD_FUNCT] =
        "funct: function, which instruction of the opcode's group "
        "this is.",
    [FIELD_IMMEDIATE] =
        "immediate (or imm): a constant stored in the "
        "instruction itself.",
    [FIELD_TARGET] = "target: the address to jump to, divided by 4.",
};

static bool field_seen[FIELD_COUNT];

/* Explain the names FORMAT's fields have, each once in the session (or
   all of them, when FORCE). */
static void say_field_names(explain_format format, bool force) {
  bool uses[FIELD_COUNT] = {};
  uses[format] = true;
  uses[FIELD_OPCODE] = true;
  uses[FIELD_RS] = uses[FIELD_RT] = format != EXPLAIN_FORMAT_J;
  uses[FIELD_RD] = uses[FIELD_SHAMT] = uses[FIELD_FUNCT] =
      format == EXPLAIN_FORMAT_R;
  uses[FIELD_IMMEDIATE] = format == EXPLAIN_FORMAT_I;
  uses[FIELD_TARGET] = format == EXPLAIN_FORMAT_J;
  const char* label = "fields";
  for (int field = FIELD_R_TYPE; field < FIELD_COUNT; field++) {
    if (uses[field] && (force || !field_seen[field])) {
      say_section(label, field_texts[field]);
      label = "";
      field_seen[field] = true;
    }
  }
  if (label[0] == '\0') say("\n");
}

/* INSTRUCTION's encoding, as the field box or (DECODE) the decode frames:
   the field names not yet explained, the drawing WRITE makes, then what
   each register field does in this instruction. */
static void say_encoding(const mips_instruction* instruction,
                         void (*write)(const mips_instruction*),
                         bool force) {
  char roles[256];
  const explain_format format =
      explain_field_roles(instruction, roles, sizeof roles);
  if (format != EXPLAIN_FORMAT_NONE) say_field_names(format, force);
  write(instruction);
  if (roles[0] != '\0') say_section("here", roles);
}

/* ------------ the stack's picture ------------ */

/* The pictures drawn so far; each is drawn once, then only for `more`. */
static bool growth_shown = false;
static bool release_shown = false;
static bool frame_shown = false;

/* A picture lists at most this many words before it leaves some out. */
constexpr int PICTURE_WORDS_MAX = 6;
/* The largest change of $sp, in bytes, that is taken for a frame. */
constexpr uint32_t FRAME_BYTES_MAX = 0x10000;

static void say_higher(void) { say("               higher addresses\n"); }
static void say_lower(void) { say("               lower addresses\n"); }

/* The words between HIGH and LOW, the two values of $sp, each with WHAT
   happened to it; $sp now holds LOW when GREW. */
static void say_stack_change(memory_address high,
                             memory_address low,
                             bool grew) {
  const int words = (int)((high - low) / 4);
  say_section("stack",
              grew ? "the stack grows downward: the new words have lower "
                     "addresses."
                   : "the function gives its words back; the next call will "
                     "use them again.");
  say_higher();
  say("                 0x%08x  <- $sp %s\n",
      high,
      grew ? "was here" : "is here now");
  for (int word = 1; word <= words; word++) {
    if (words > PICTURE_WORDS_MAX && word > 2 && word < words) {
      if (word == 3)
        say("                 ...         (%d more words)\n", words - 3);
    } else {
      say("                 0x%08x  %s%s\n",
          high - 4 * (memory_address)word,
          grew ? "new word" : "given back",
          word < words ? ""
          : grew       ? "  <- $sp is here now"
                       : "  <- $sp was here");
    }
  }
  say_lower();
}

/* The frame of the routine FACTS is in, from FRAME ($fp) down to STACK
   ($sp), each word with its name in the routine's SYMBOL TABLE. */
static void say_frame(const step_facts* facts,
                      memory_address frame,
                      memory_address stack) {
  const char* const routine =
      facts->has_source ? explain_source_routine(facts->file, facts->line)
                        : nullptr;
  char text[NARRATION_TEXT_SIZE];
  snprintf(text,
           sizeof text,
           "%.64s's part of the stack, called its frame. $fp stays at one end "
           "of it while the function runs.",
           routine != nullptr ? routine : "this function");
  say_section("stack", text);
  say_higher();
  say("                 0x%08x  <- $fp\n", frame);
  const int words = (int)((frame - stack) / 4);
  int unnamed = 0; /* the words just passed that have no name */
  for (int word = 1; word <= words; word++) {
    char slot[32];
    snprintf(slot, sizeof slot, "%d($fp)", -4 * word);
    const char* const name =
        facts->has_source
            ? explain_source_variable(facts->file, facts->line, slot)
            : nullptr;
    if (name == nullptr && word < words) {
      unnamed++;
    } else {
      if (unnamed > 0)
        say("                 ...         (%d word%s with no name)\n",
            unnamed,
            unnamed == 1 ? "" : "s");
      unnamed = 0;
      say("                 0x%08x  %-9s%s%.30s%s\n",
          frame - 4 * (memory_address)word,
          slot,
          name != nullptr ? " " : "",
          name != nullptr ? name : "",
          word == words ? "  <- $sp" : "");
    }
  }
  say_lower();
}

/* Draw the stack when the step moved $sp or set up $fp, the first time
   each happens (or whenever FORCE). */
static void say_stack_picture(const step_facts* facts, bool force) {
  const memory_address stack =
      (memory_address)general_purpose_registers[STACK_POINTER_REGISTER];
  for (int i = 0; i < facts->write_count; i++) {
    const register_fact* const write = &facts->writes[i];
    const memory_address before = (memory_address)write->before;
    const memory_address after = (memory_address)write->after;
    if (write->number == STACK_POINTER_REGISTER) {
      const bool grew = after < before;
      const uint32_t bytes = grew ? before - after : after - before;
      bool* const shown = grew ? &growth_shown : &release_shown;
      if (bytes != 0 && bytes <= FRAME_BYTES_MAX && bytes % 4 == 0 &&
          (force || !*shown)) {
        say_stack_change(grew ? before : after, grew ? after : before, grew);
        *shown = true;
      }
    } else if (write->number == FRAME_POINTER_REGISTER) {
      /* A load of $fp puts the caller's back: not this routine's frame. */
      if (!facts->reads_memory && after > stack &&
          after - stack <= FRAME_BYTES_MAX && (after - stack) % 4 == 0 &&
          (force || !frame_shown)) {
        say_frame(facts, after, stack);
        frame_shown = true;
      }
    } else {
      /* Another register: the stack did not change. */
    }
  }
}

/* ------------ the instruction and machine views ------------ */

static void say_preamble(view_depth depth) {
  if (preamble_shown[depth]) return;
  preamble_shown[depth] = true;
  switch (depth) {
    case DEPTH_C:
      say_wrapped("",
                  "",
                  "Teaching mode, level 1. Each group is one statement of the "
                  "C program (the comment that heads it in the assembly "
                  "file), then the instructions that carry it out: the line "
                  "number, the instruction as written, the same thing in C, "
                  "and what changed. A C statement that takes several "
                  "instructions is shown, indented, above them. A register "
                  "($t0, $a0, ...) is a variable the machine provides; the C "
                  "drops its `$`.");
      break;
    case DEPTH_INSTRUCTION:
    case DEPTH_MACHINE:
      say_wrapped("",
                  "",
                  "Teaching mode: one block for each instruction. Read the "
                  "`=>` line first; it says what the instruction did. The "
                  "sections under it are always in the same order, so you "
                  "can skip to the one you want. `new here` explains a term "
                  "the first time it appears. An instruction that runs again "
                  "prints its `=>` line only; type `more` at the (spim) "
                  "prompt to see a step in more detail.");
      break;
    case DEPTH_BOX:
    case DEPTH_DECODE:
      /* The encoding views are shown under a step, with no preamble. */
      break;
    default:
      fatal_error("say_preamble: unknown depth %d\n", (int)depth);
      break;
  }
  say("\n");
}

/* The step's header: where it is in the source, the instruction as
   written, and the real instruction when the line became others. */
static void header_text(const step_facts* facts, char* out, size_t out_size) {
  char left[NARRATION_TEXT_SIZE + 16];
  if (facts->has_source)
    snprintf(left,
             sizeof left,
             "line %-4d %s",
             facts->line,
             facts->source_text);
  else
    snprintf(left,
             sizeof left,
             "0x%08x %s",
             facts->program_counter,
             facts->real_text);
  if (facts->has_source && facts->part_count == 1 &&
      strcmp(facts->source.mnemonic, facts->real.mnemonic) != 0)
    snprintf(out, out_size, "%-38s (assembled as: %s)", left, facts->real_text);
  else if (facts->has_source && facts->part_count > 1)
    snprintf(out,
             out_size,
             "%-38s (%d of %d: %s)",
             left,
             facts->part,
             facts->part_count,
             facts->real_text);
  else
    snprintf(out, out_size, "%s", left);
}

/* The outcome a step leads with: its source line's when the step ends
   the line, else the real instruction's. */
static const char* leading_outcome(const step_facts* facts) {
  return facts->ends_line ? facts->line_outcome : facts->real_outcome;
}

static void say_machine_prose(const step_facts* facts) {
  const bool describes_pseudo = facts->part == 1 && facts->from_pseudo;
  if (describes_pseudo) {
    const char* const description =
        explain_pseudo_description(facts->instruction->expansion_of);
    if (description != nullptr) {
      char text[640];
      snprintf(text,
               sizeof text,
               "`%s`: %s",
               facts->instruction->expansion_of,
               description);
      say_section("machine", text);
    }
  }
  char* const prose = capture(explain_write_machine_prose, facts->instruction);
  /* Drop the "What it did:" heading, and spell the registers one way. */
  char text[2048];
  size_t length = 0;
  const char* at = prose;
  static constexpr char HEADING[] = "What it did:";
  const char* const heading = strstr(prose, HEADING);
  if (heading != nullptr) at = heading + sizeof(HEADING) - 1;
  while (*at != '\0' && length + 8 < sizeof text) {
    if (strncmp(at, "$r0", 3) == 0) {
      length += (size_t)snprintf(text + length, sizeof text - length, "$zero");
      at += 3;
    } else {
      text[length++] = *at++;
    }
  }
  text[length] = '\0';
  say_section(describes_pseudo ? "" : "machine", text);
  free(prose);
}

/* One line for an instruction that has run before. */
static void say_repeat(const step_facts* facts) {
  /* A line that became several instructions repeats as one line, when
     its last instruction has run. */
  if (!facts->ends_line && !facts->raised_exception) return;
  char place[24];
  if (facts->has_source)
    snprintf(place, sizeof place, "line %d", facts->line);
  else
    snprintf(place, sizeof place, "0x%08x", facts->program_counter);
  say("%-9s %-28s => %s   (pass %d)\n",
      place,
      facts->has_source ? facts->source_text : facts->real_text,
      leading_outcome(facts),
      facts->execution_count);
}

/* The full block for a step, at level 2 or 3. */
static void say_block(const step_facts* facts, view_depth depth, bool force) {
  char header[2 * NARRATION_TEXT_SIZE];
  header_text(facts, header, sizeof header);
  say("%s\n", header);
  say("  => %s\n", leading_outcome(facts));

  const char* const c_text = facts->part_count > 1 || facts->source_c[0] == '\0'
                                 ? facts->real_c
                                 : facts->source_c;
  if (c_text[0] != '\0') say_section("in C", c_text);

  const char* label = "read";
  for (int i = 0; i < facts->read_count; i++) {
    char value[48];
    char text[96];
    value_text(facts->reads[i].before, depth, true, value, sizeof value);
    snprintf(text,
             sizeof text,
             "$%s = %s",
             explain_register_name(facts->reads[i].number),
             value);
    say_section(label, text);
    label = "";
  }
  /* The memory a load read or a store wrote, with the sum that gives its
     address. */
  char memory[2 * NARRATION_TEXT_SIZE] = "";
  if (facts->memory_width != 0) {
    const char* const variable =
        facts->has_real ? explain_source_variable(facts->file,
                                                  facts->line,
                                                  facts->real.operands[1].text)
                        : nullptr;
    snprintf(memory,
             sizeof memory,
             "%s%sthe %s at 0x%08x ($%s %c %d)",
             variable != nullptr ? variable : "",
             variable != nullptr ? ", " : "",
             facts->memory_width == 4   ? "word"
             : facts->memory_width == 2 ? "half"
                                        : "byte",
             facts->memory_address,
             explain_register_name(facts->memory_base),
             facts->memory_offset < 0 ? '-' : '+',
             abs(facts->memory_offset));
  }
  if (facts->reads_memory && !facts->raised_exception) {
    char value[48];
    char text[2 * NARRATION_TEXT_SIZE + 64];
    value_text(facts->memory_after, depth, true, value, sizeof value);
    snprintf(text, sizeof text, "%s: %s", memory, value);
    say_section(label, text);
  }

  label = "wrote";
  for (int i = 0; i < facts->write_count; i++) {
    char old_value[48];
    char new_value[48];
    char text[128];
    value_text(facts->writes[i].before,
               depth,
               false,
               old_value,
               sizeof old_value);
    value_text(facts->writes[i].after,
               depth,
               true,
               new_value,
               sizeof new_value);
    if (facts->writes[i].before != facts->writes[i].after)
      snprintf(text,
               sizeof text,
               "$%s: %s -> %s",
               explain_register_name(facts->writes[i].number),
               old_value,
               new_value);
    else
      snprintf(text,
               sizeof text,
               "$%s = %s (the value it already held)",
               explain_register_name(facts->writes[i].number),
               new_value);
    say_section(label, text);
    label = "";
  }
  if (facts->writes_memory) {
    char old_value[48];
    char new_value[48];
    char text[2 * NARRATION_TEXT_SIZE + 128];
    value_text(facts->memory_before, depth, false, old_value, sizeof old_value);
    value_text(facts->memory_after, depth, true, new_value, sizeof new_value);
    if (facts->memory_before != facts->memory_after)
      snprintf(text, sizeof text, "%s: %s -> %s", memory, old_value, new_value);
    else
      snprintf(text,
               sizeof text,
               "%s: %s (the value it already held)",
               memory,
               new_value);
    say_section(label, text);
    label = "";
  }
  if (facts->high_changed || facts->low_changed) {
    char text[96];
    snprintf(text,
             sizeof text,
             "LO = %d, HI = %d",
             MULTIPLY_DIVIDE_LOW,
             MULTIPLY_DIVIDE_HIGH);
    say_section(label, text);
    label = "";
  }
  if (label[0] != '\0') say_section(label, "nothing");

  char place[48];
  char next[96];
  place_name(facts->next_program_counter, place, sizeof place);
  const bool exits =
      facts->is_syscall && (facts->syscall_number == EXIT_SYSCALL ||
                            facts->syscall_number == EXIT2_SYSCALL);
  if (exits)
    snprintf(next, sizeof next, "nothing: the program has ended");
  else if (facts->raised_exception)
    snprintf(next, sizeof next, "the exception handler");
  else if (facts->in_delay_slot)
    snprintf(next,
             sizeof next,
             "decided by the branch or jump just before this line: this is "
             "its delay slot");
  else
    snprintf(next,
             sizeof next,
             "%s   (PC 0x%08x)",
             place,
             facts->next_program_counter);
  say_section("next", next);

  say_new_terms(facts, depth == DEPTH_MACHINE ? 3 : 2, force);
  say_stack_picture(facts, force);
  if (depth == DEPTH_MACHINE) say_machine_prose(facts);

  /* A command to try, when the step touched memory the REPL can show. */
  if (facts->memory_width != 0 && facts->has_real) {
    char command[OPERAND_TEXT_SIZE + 8];
    snprintf(command, sizeof command, "print %s", facts->real.operands[1].text);
    explain_add_suggestion(command);
    say_section("try", command);
  }
  say("\n");
}

/* The encoding view the session shows after a step at LEVEL. */
static explain_encoding_choice encoding_for(int level) {
  if (explain_encoding != EXPLAIN_ENCODING_BY_LEVEL)
    return explain_encoding;
  else if (level == 3)
    return EXPLAIN_ENCODING_BOX;
  else if (level >= 4)
    return EXPLAIN_ENCODING_DECODE;
  else
    return EXPLAIN_ENCODING_OFF;
}

static void say_instruction_view(const step_facts* facts, view_depth depth) {
  say_preamble(depth);
  if (facts->execution_count > 1) {
    say_repeat(facts);
    last_depth = depth;
    return;
  }
  say_block(facts, depth, false);
  last_depth = depth;
  switch (encoding_for(explain_level)) { /* by level, unless a flag chose */
    case EXPLAIN_ENCODING_BOX:
      say_encoding(facts->instruction, explain_write_bit_layout, false);
      say("\n");
      last_depth = DEPTH_BOX;
      break;
    case EXPLAIN_ENCODING_DECODE:
      say_encoding(facts->instruction, explain_write_decoding_steps, false);
      say("\n");
      last_depth = DEPTH_DECODE;
      break;
    case EXPLAIN_ENCODING_OFF:
    case EXPLAIN_ENCODING_BY_LEVEL:
      break;
    default:
      fatal_error("say_instruction_view: unknown encoding choice\n");
      break;
  }
}

/* ------------ the C view ------------ */

/* The loops whose passes the C view counts: the address a backward
   transfer went to, and how many times. */
static int count_pass(memory_address target) {
  /* A loop's top is an instruction, so the run counts' table serves: its
     address with the low bit set cannot collide with an instruction's. */
  return count_run(target | 1);
}

static void say_c_view(const step_facts* facts) {
  say_preamble(DEPTH_C);
  last_depth = DEPTH_C;
  if (!facts->ends_line && !facts->raised_exception) return;

  const char* const routine = routine_of(facts);
  if (routine != nullptr && routine != shown_routine) {
    say("in %s:\n", routine);
    shown_routine = routine;
    shown_heading_line = -1;
  }
  int heading_line = 0;
  const char* const heading =
      explain_source_heading(facts->file, facts->line, &heading_line);
  /* A label names the place a `goto` comes to. */
  const char* const here = explain_source_label(facts->file, facts->line);
  if (here != nullptr && (routine == nullptr || strcmp(here, routine) != 0))
    say("%s:\n", here);
  if (heading_line != shown_heading_line || facts->file != shown_file ||
      pass_announced) {
    if (heading != nullptr) say("%s\n", heading);
    shown_heading_line = heading_line;
    shown_file = facts->file;
    pass_announced = false;
    shown_statement_line = -1;
  }
  /* A bracket's C statement heads its instructions, indented under the
     group's heading, unless it says the same as the heading. */
  int statement_line = 0;
  const char* const statement =
      explain_source_statement(facts->file, facts->line, &statement_line);
  if (statement != nullptr && statement_line != shown_statement_line) {
    if (heading == nullptr || strcmp(heading, statement) != 0)
      say("  %s\n", statement);
    shown_statement_line = statement_line;
  }

  char number[16] = "";
  if (facts->line != 0) snprintf(number, sizeof number, "%d", facts->line);
  say("%5s  %-26s %-30s %s\n",
      number,
      facts->has_source ? facts->source_text : facts->real_text,
      facts->has_source ? facts->source_c : facts->real_c,
      facts->line_outcome);

  /* A transfer backward to a label starts another pass of a loop. */
  if (facts->transfers && !facts->raised_exception &&
      facts->next_program_counter <= facts->program_counter) {
    int file = 0;
    int line = 0;
    const char* const label = locate(facts->next_program_counter, &file, &line)
                                  ? explain_source_label(file, line)
                                  : nullptr;
    const statement_kind kind = facts->has_source
                                    ? explain_statement_kind(&facts->source)
                                    : STATEMENT_UNKNOWN;
    if (label != nullptr &&
        (kind == STATEMENT_BRANCH || kind == STATEMENT_GOTO)) {
      say("pass %d of the loop at %s\n",
          count_pass(facts->next_program_counter) + 1,
          label);
      pass_announced = true;
    }
  }
}

/* ------------ the practice view ------------ */

static void say_practice(const step_facts* facts) {
  const bool marked = explain_practice == EXPLAIN_PRACTICE_MARKED;
  char header[2 * NARRATION_TEXT_SIZE];
  header_text(facts, header, sizeof header);
  say("\n%s\n", header);
  say("  pc 0x%08x   hi %d   lo %d\n",
      facts->next_program_counter,
      MULTIPLY_DIVIDE_HIGH,
      MULTIPLY_DIVIDE_LOW);
  const explain_snapshot before = explain_save_snapshot();
  for (int i = 0; i < GENERAL_PURPOSE_REGISTER_COUNT; i++) {
    char value[32];
    char cell[64];
    value_text(general_purpose_registers[i],
               DEPTH_INSTRUCTION,
               false,
               value,
               sizeof value);
    snprintf(cell,
             sizeof cell,
             "%s%s %s",
             marked && general_purpose_registers[i] != before.registers[i]
                 ? "*"
                 : " ",
             explain_register_name(i),
             value);
    say(" %-18s%s", cell, i % 4 == 3 ? "\n" : "");
  }
  if (marked && facts->writes_memory)
    say("  *memory 0x%08x: %d -> %d\n",
        facts->memory_address,
        facts->memory_before,
        facts->memory_after);
}

/* ------------ the entry points ------------ */

/* The level in effect: an encoding view asked for by flag needs the
   instruction view at least. */
static int effective_level(void) {
  const bool wants_encoding = explain_encoding == EXPLAIN_ENCODING_BOX ||
                              explain_encoding == EXPLAIN_ENCODING_DECODE;
  return wants_encoding && explain_level < 2 ? 2 : explain_level;
}

static view_depth depth_of_level(int level) {
  return level <= 1 ? DEPTH_C : level == 2 ? DEPTH_INSTRUCTION : DEPTH_MACHINE;
}

/* Narrate FACTS in the view that is on.  AT_EXIT says the step is the
   system call that ends the program. */
static void narrate(step_facts* facts, bool at_exit) {
  const bool marked_practice = explain_practice == EXPLAIN_PRACTICE_MARKED;
  const bool unmarked_practice = explain_practice == EXPLAIN_PRACTICE_UNMARKED;
  const view_depth depth = depth_of_level(effective_level());
  describe_outcomes(
      facts,
      explain_practice != EXPLAIN_PRACTICE_OFF ? DEPTH_INSTRUCTION : depth);
  last_step = *facts;
  have_last_step = true;

  /* The unmarked practice view shows every step, as a debugger does. */
  if (!unmarked_practice && !is_narrated(facts)) {
    if (ends_skipped_run(facts)) {
      if (!marked_practice) say_preamble(depth);
      flush_skipped(false);
    }
    note_skipped(facts);
    if (at_exit) flush_skipped(true);
    return;
  }
  if (!marked_practice && !unmarked_practice) say_preamble(depth);
  flush_skipped(false);
  user_code_has_run = true;
  if (marked_practice || unmarked_practice)
    say_practice(facts);
  else if (depth == DEPTH_C)
    say_c_view(facts);
  else
    say_instruction_view(facts, depth);
}

void explain_after(const mips_instruction* instruction) {
  if (!explain_active()) return;
  step_facts facts;
  gather(instruction, &facts);
  narrate(&facts, false);
}

void explain_program_exit(const mips_instruction* instruction) {
  if (!explain_active()) return;
  step_facts facts;
  gather(instruction, &facts);
  narrate(&facts, true);
  flush_skipped(true);
  const int status = program_exit_status();
  if (status != spim_return_value)
    say("\nThe program exited with status %d (128 + exception code %d: an "
        "exception occurred earlier in the run).\n",
        status,
        first_bad_exception);
  else
    say("\nThe program exited with status %d.\n", status);
}

void explain_set_level(int level) {
  explain_level = level;
  if (level == 0)
    say("Teaching mode is off.\n");
  else
    say("Teaching mode is at level %d.\n", level);
}

void explain_watch(int register_number, const char* variable) {
  if (register_number == 0) {
    say("$zero always holds 0, so no step writes it; watch another "
        "register.\n");
    return;
  }
  watch_register = register_number >= 0 ? register_number : WATCH_NONE;
  snprintf(watch_variable,
           sizeof watch_variable,
           "%s",
           register_number < 0 && variable != nullptr ? variable : "");
  if (watch_register != WATCH_NONE)
    say("Narrating only the steps that read or write $%s.\n",
        explain_register_name(watch_register));
  else if (watch_variable[0] != '\0')
    say("Narrating only the steps that read or write the variable %s.\n",
        watch_variable);
  else
    say("Narrating every step.\n");
  if (!explain_active())
    say("The teaching mode is off; `explain 1` turns it on.\n");
}

void explain_more(void) {
  if (!have_last_step) {
    say("No step to show in more detail yet; `step` first.\n");
    return;
  }
  switch (last_depth) {
    case DEPTH_C:
      say_block(&last_step, DEPTH_INSTRUCTION, true);
      last_depth = DEPTH_INSTRUCTION;
      break;
    case DEPTH_INSTRUCTION:
      say_block(&last_step, DEPTH_MACHINE, true);
      last_depth = DEPTH_MACHINE;
      break;
    case DEPTH_MACHINE:
      say_encoding(last_step.instruction, explain_write_bit_layout, true);
      last_depth = DEPTH_BOX;
      break;
    case DEPTH_BOX:
      say_encoding(last_step.instruction, explain_write_decoding_steps, false);
      last_depth = DEPTH_DECODE;
      break;
    case DEPTH_DECODE:
      say("Nothing deeper to show for this step.\n");
      break;
    default:
      fatal_error("explain_more: unknown depth %d\n", (int)last_depth);
      break;
  }
}
