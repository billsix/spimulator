/* Teaching mode: an instruction written as C.

   The learner knows a little C, so every narrated step shows the
   instruction as a C statement, with registers as variables.  A
   statement is a mnemonic and its operands, either parsed from the line
   the student wrote or rebuilt from a real instruction's fields; the
   table below gives each mnemonic its C shape.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "spim.h"
#include "spim-utils.h"
#include "registers.h"
#include "explain-internal.h"
#include "explain-source.h"

/* The C a mnemonic becomes. */
typedef enum {
  SHAPE_BINARY,        /* d = a OP b; */
  SHAPE_NOR,           /* d = ~(a | b); */
  SHAPE_COMPARE,       /* d = (a OP b); */
  SHAPE_COPY,          /* d = a; */
  SHAPE_UNARY,         /* d = OPa; */
  SHAPE_ABSOLUTE,      /* d = abs(a); */
  SHAPE_LOAD_UPPER,    /* d = a << 16; */
  SHAPE_LOAD,          /* d = memory; */
  SHAPE_STORE,         /* memory = a; */
  SHAPE_BRANCH_TWO,    /* if (a OP b) goto label; */
  SHAPE_BRANCH_ZERO,   /* if (a OP 0) goto label; */
  SHAPE_GOTO,          /* goto label; */
  SHAPE_CALL,          /* label(); */
  SHAPE_JUMP_REGISTER, /* return;  or  goto *a; */
  SHAPE_CALL_REGISTER, /* (*a)(); */
  SHAPE_MULTIPLY,      /* lo = a * b; */
  SHAPE_DIVIDE,        /* lo = a / b; hi = a % b; */
  SHAPE_FROM_HIGH_LOW, /* d = hi; */
  SHAPE_TO_HIGH_LOW,   /* hi = a; */
  SHAPE_NOTHING        /* ; */
} c_shape;

typedef struct {
  const char* mnemonic;
  int operand_count;
  c_shape shape;
  const char* operator_text; /* the C operator, or the hi/lo name */
  const char* type;          /* LOAD/STORE: the C type of the memory */
  bool is_unsigned;          /* the operands are compared or shifted unsigned */
} c_form;

static const c_form forms[] = {
    {.mnemonic = "add",
     .operand_count = 3,
     .shape = SHAPE_BINARY,
     .operator_text = "+"},
    {.mnemonic = "addu",
     .operand_count = 3,
     .shape = SHAPE_BINARY,
     .operator_text = "+"},
    {.mnemonic = "addi",
     .operand_count = 3,
     .shape = SHAPE_BINARY,
     .operator_text = "+"},
    {.mnemonic = "addiu",
     .operand_count = 3,
     .shape = SHAPE_BINARY,
     .operator_text = "+"},
    {.mnemonic = "sub",
     .operand_count = 3,
     .shape = SHAPE_BINARY,
     .operator_text = "-"},
    {.mnemonic = "subu",
     .operand_count = 3,
     .shape = SHAPE_BINARY,
     .operator_text = "-"},
    {.mnemonic = "and",
     .operand_count = 3,
     .shape = SHAPE_BINARY,
     .operator_text = "&"},
    {.mnemonic = "andi",
     .operand_count = 3,
     .shape = SHAPE_BINARY,
     .operator_text = "&"},
    {.mnemonic = "or",
     .operand_count = 3,
     .shape = SHAPE_BINARY,
     .operator_text = "|"},
    {.mnemonic = "ori",
     .operand_count = 3,
     .shape = SHAPE_BINARY,
     .operator_text = "|"},
    {.mnemonic = "xor",
     .operand_count = 3,
     .shape = SHAPE_BINARY,
     .operator_text = "^"},
    {.mnemonic = "xori",
     .operand_count = 3,
     .shape = SHAPE_BINARY,
     .operator_text = "^"},
    {.mnemonic = "sll",
     .operand_count = 3,
     .shape = SHAPE_BINARY,
     .operator_text = "<<"},
    {.mnemonic = "sllv",
     .operand_count = 3,
     .shape = SHAPE_BINARY,
     .operator_text = "<<"},
    {.mnemonic = "sra",
     .operand_count = 3,
     .shape = SHAPE_BINARY,
     .operator_text = ">>"},
    {.mnemonic = "srav",
     .operand_count = 3,
     .shape = SHAPE_BINARY,
     .operator_text = ">>"},
    {.mnemonic = "srl",
     .operand_count = 3,
     .shape = SHAPE_BINARY,
     .operator_text = ">>",
     .is_unsigned = true},
    {.mnemonic = "srlv",
     .operand_count = 3,
     .shape = SHAPE_BINARY,
     .operator_text = ">>",
     .is_unsigned = true},
    {.mnemonic = "mul",
     .operand_count = 3,
     .shape = SHAPE_BINARY,
     .operator_text = "*"},
    {.mnemonic = "div",
     .operand_count = 3,
     .shape = SHAPE_BINARY,
     .operator_text = "/"},
    {.mnemonic = "divu",
     .operand_count = 3,
     .shape = SHAPE_BINARY,
     .operator_text = "/",
     .is_unsigned = true},
    {.mnemonic = "rem",
     .operand_count = 3,
     .shape = SHAPE_BINARY,
     .operator_text = "%"},
    {.mnemonic = "remu",
     .operand_count = 3,
     .shape = SHAPE_BINARY,
     .operator_text = "%",
     .is_unsigned = true},
    {.mnemonic = "nor", .operand_count = 3, .shape = SHAPE_NOR},
    {.mnemonic = "slt",
     .operand_count = 3,
     .shape = SHAPE_COMPARE,
     .operator_text = "<"},
    {.mnemonic = "slti",
     .operand_count = 3,
     .shape = SHAPE_COMPARE,
     .operator_text = "<"},
    {.mnemonic = "sltu",
     .operand_count = 3,
     .shape = SHAPE_COMPARE,
     .operator_text = "<",
     .is_unsigned = true},
    {.mnemonic = "sltiu",
     .operand_count = 3,
     .shape = SHAPE_COMPARE,
     .operator_text = "<",
     .is_unsigned = true},
    {.mnemonic = "seq",
     .operand_count = 3,
     .shape = SHAPE_COMPARE,
     .operator_text = "=="},
    {.mnemonic = "sne",
     .operand_count = 3,
     .shape = SHAPE_COMPARE,
     .operator_text = "!="},
    {.mnemonic = "sge",
     .operand_count = 3,
     .shape = SHAPE_COMPARE,
     .operator_text = ">="},
    {.mnemonic = "sgeu",
     .operand_count = 3,
     .shape = SHAPE_COMPARE,
     .operator_text = ">=",
     .is_unsigned = true},
    {.mnemonic = "sgt",
     .operand_count = 3,
     .shape = SHAPE_COMPARE,
     .operator_text = ">"},
    {.mnemonic = "sgtu",
     .operand_count = 3,
     .shape = SHAPE_COMPARE,
     .operator_text = ">",
     .is_unsigned = true},
    {.mnemonic = "sle",
     .operand_count = 3,
     .shape = SHAPE_COMPARE,
     .operator_text = "<="},
    {.mnemonic = "sleu",
     .operand_count = 3,
     .shape = SHAPE_COMPARE,
     .operator_text = "<=",
     .is_unsigned = true},
    {.mnemonic = "li", .operand_count = 2, .shape = SHAPE_COPY},
    {.mnemonic = "la", .operand_count = 2, .shape = SHAPE_COPY},
    {.mnemonic = "move", .operand_count = 2, .shape = SHAPE_COPY},
    {.mnemonic = "neg",
     .operand_count = 2,
     .shape = SHAPE_UNARY,
     .operator_text = "-"},
    {.mnemonic = "negu",
     .operand_count = 2,
     .shape = SHAPE_UNARY,
     .operator_text = "-"},
    {.mnemonic = "not",
     .operand_count = 2,
     .shape = SHAPE_UNARY,
     .operator_text = "~"},
    {.mnemonic = "abs", .operand_count = 2, .shape = SHAPE_ABSOLUTE},
    {.mnemonic = "lui", .operand_count = 2, .shape = SHAPE_LOAD_UPPER},
    {.mnemonic = "lw",
     .operand_count = 2,
     .shape = SHAPE_LOAD,
     .type = "int32_t"},
    {.mnemonic = "lh",
     .operand_count = 2,
     .shape = SHAPE_LOAD,
     .type = "int16_t"},
    {.mnemonic = "lhu",
     .operand_count = 2,
     .shape = SHAPE_LOAD,
     .type = "uint16_t"},
    {.mnemonic = "lb",
     .operand_count = 2,
     .shape = SHAPE_LOAD,
     .type = "int8_t"},
    {.mnemonic = "lbu",
     .operand_count = 2,
     .shape = SHAPE_LOAD,
     .type = "uint8_t"},
    {.mnemonic = "sw",
     .operand_count = 2,
     .shape = SHAPE_STORE,
     .type = "int32_t"},
    {.mnemonic = "sh",
     .operand_count = 2,
     .shape = SHAPE_STORE,
     .type = "int16_t"},
    {.mnemonic = "sb",
     .operand_count = 2,
     .shape = SHAPE_STORE,
     .type = "int8_t"},
    {.mnemonic = "beq",
     .operand_count = 3,
     .shape = SHAPE_BRANCH_TWO,
     .operator_text = "=="},
    {.mnemonic = "bne",
     .operand_count = 3,
     .shape = SHAPE_BRANCH_TWO,
     .operator_text = "!="},
    {.mnemonic = "blt",
     .operand_count = 3,
     .shape = SHAPE_BRANCH_TWO,
     .operator_text = "<"},
    {.mnemonic = "bltu",
     .operand_count = 3,
     .shape = SHAPE_BRANCH_TWO,
     .operator_text = "<",
     .is_unsigned = true},
    {.mnemonic = "ble",
     .operand_count = 3,
     .shape = SHAPE_BRANCH_TWO,
     .operator_text = "<="},
    {.mnemonic = "bleu",
     .operand_count = 3,
     .shape = SHAPE_BRANCH_TWO,
     .operator_text = "<=",
     .is_unsigned = true},
    {.mnemonic = "bgt",
     .operand_count = 3,
     .shape = SHAPE_BRANCH_TWO,
     .operator_text = ">"},
    {.mnemonic = "bgtu",
     .operand_count = 3,
     .shape = SHAPE_BRANCH_TWO,
     .operator_text = ">",
     .is_unsigned = true},
    {.mnemonic = "bge",
     .operand_count = 3,
     .shape = SHAPE_BRANCH_TWO,
     .operator_text = ">="},
    {.mnemonic = "bgeu",
     .operand_count = 3,
     .shape = SHAPE_BRANCH_TWO,
     .operator_text = ">=",
     .is_unsigned = true},
    {.mnemonic = "beqz",
     .operand_count = 2,
     .shape = SHAPE_BRANCH_ZERO,
     .operator_text = "=="},
    {.mnemonic = "bnez",
     .operand_count = 2,
     .shape = SHAPE_BRANCH_ZERO,
     .operator_text = "!="},
    {.mnemonic = "bltz",
     .operand_count = 2,
     .shape = SHAPE_BRANCH_ZERO,
     .operator_text = "<"},
    {.mnemonic = "blez",
     .operand_count = 2,
     .shape = SHAPE_BRANCH_ZERO,
     .operator_text = "<="},
    {.mnemonic = "bgtz",
     .operand_count = 2,
     .shape = SHAPE_BRANCH_ZERO,
     .operator_text = ">"},
    {.mnemonic = "bgez",
     .operand_count = 2,
     .shape = SHAPE_BRANCH_ZERO,
     .operator_text = ">="},
    {.mnemonic = "b", .operand_count = 1, .shape = SHAPE_GOTO},
    {.mnemonic = "j", .operand_count = 1, .shape = SHAPE_GOTO},
    {.mnemonic = "jal", .operand_count = 1, .shape = SHAPE_CALL},
    {.mnemonic = "bal", .operand_count = 1, .shape = SHAPE_CALL},
    {.mnemonic = "jr", .operand_count = 1, .shape = SHAPE_JUMP_REGISTER},
    {.mnemonic = "jr.hb", .operand_count = 1, .shape = SHAPE_JUMP_REGISTER},
    {.mnemonic = "jalr", .operand_count = 1, .shape = SHAPE_CALL_REGISTER},
    {.mnemonic = "jalr", .operand_count = 2, .shape = SHAPE_CALL_REGISTER},
    {.mnemonic = "jalr.hb", .operand_count = 1, .shape = SHAPE_CALL_REGISTER},
    {.mnemonic = "jalr.hb", .operand_count = 2, .shape = SHAPE_CALL_REGISTER},
    {.mnemonic = "mult", .operand_count = 2, .shape = SHAPE_MULTIPLY},
    {.mnemonic = "multu",
     .operand_count = 2,
     .shape = SHAPE_MULTIPLY,
     .is_unsigned = true},
    {.mnemonic = "div", .operand_count = 2, .shape = SHAPE_DIVIDE},
    {.mnemonic = "divu",
     .operand_count = 2,
     .shape = SHAPE_DIVIDE,
     .is_unsigned = true},
    {.mnemonic = "mfhi",
     .operand_count = 1,
     .shape = SHAPE_FROM_HIGH_LOW,
     .operator_text = "hi"},
    {.mnemonic = "mflo",
     .operand_count = 1,
     .shape = SHAPE_FROM_HIGH_LOW,
     .operator_text = "lo"},
    {.mnemonic = "mthi",
     .operand_count = 1,
     .shape = SHAPE_TO_HIGH_LOW,
     .operator_text = "hi"},
    {.mnemonic = "mtlo",
     .operand_count = 1,
     .shape = SHAPE_TO_HIGH_LOW,
     .operator_text = "lo"},
    {.mnemonic = "nop", .operand_count = 0, .shape = SHAPE_NOTHING},
};

static const c_form* find_form(const statement* the_statement) {
  for (size_t i = 0; i < sizeof forms / sizeof forms[0]; i++) {
    if (forms[i].operand_count == the_statement->count &&
        strcmp(forms[i].mnemonic, the_statement->mnemonic) == 0)
      return &forms[i];
  }
  return nullptr;
}

const char* explain_register_name(int number) {
  return number == 0 ? "zero" : integer_register_names[number];
}

/* The number of the integer register NAME (without its `$`), or -1. */
static int register_number_of(const char* name) {
  if (isdigit((unsigned char)name[0])) {
    char* end = nullptr;
    const long number = strtol(name, &end, 10);
    return *end == '\0' && number >= 0 && number < 32 ? (int)number : -1;
  } else if (strcmp(name, "zero") == 0) {
    return 0;
  } else if (strcmp(name, "s8") == 0) {
    return 30;
  } else {
    for (int i = 0; i < 32; i++) {
      if (strcmp(name, integer_register_names[i]) == 0) return i;
    }
    return -1;
  }
}

/* True, with *VALUE set, when TOKEN is a whole number or a character
   constant. */
static bool parse_number(const char* token, int32_t* value) {
  if (token[0] == '\'' && token[1] != '\0') {
    if (token[1] == '\\') {
      switch (token[2]) {
        case 'n':
          *value = '\n';
          break;
        case 't':
          *value = '\t';
          break;
        case '0':
          *value = 0;
          break;
        default:
          /* Any other escaped character stands for itself. */
          *value = (unsigned char)token[2];
          break;
      }
    } else {
      *value = (unsigned char)token[1];
    }
    return true;
  } else if (token[0] == '\0') {
    return false;
  } else {
    char* end = nullptr;
    /* Wide enough for 0xffffffff, which a 32-bit register holds. */
    const long long number = strtoll(token, &end, 0);
    if (*end != '\0') return false;
    *value = (int32_t)(uint32_t)number;
    return true;
  }
}

static void classify_operand(const char* token, operand* out) {
  *out = (operand){.kind = OPERAND_LABEL, .register_number = -1};
  snprintf(out->text, sizeof out->text, "%s", token);
  const char* const parenthesis = strchr(token, '(');
  if (parenthesis != nullptr) {
    char inside[OPERAND_TEXT_SIZE];
    snprintf(inside, sizeof inside, "%s", parenthesis + 1);
    char* const close = strchr(inside, ')');
    if (close != nullptr) *close = '\0';
    const int base = inside[0] == '$' ? register_number_of(inside + 1) : -1;
    if (base >= 0) {
      out->kind = OPERAND_MEMORY;
      out->register_number = base;
      char before[OPERAND_TEXT_SIZE];
      snprintf(before,
               sizeof before,
               "%.*s",
               (int)(parenthesis - token),
               token);
      if (before[0] != '\0' && !parse_number(before, &out->number))
        snprintf(out->label, sizeof out->label, "%s", before);
    } else {
      /* Not base + offset addressing: leave it a label. */
    }
  } else if (token[0] == '$') {
    const int number = register_number_of(token + 1);
    if (number >= 0) {
      out->kind = OPERAND_REGISTER;
      out->register_number = number;
    } else {
      /* A floating-point or coprocessor register: no C rendering. */
    }
  } else if (parse_number(token, &out->number)) {
    out->kind = OPERAND_NUMBER;
  } else {
    /* A label, or label+constant. */
  }
}

bool explain_parse_statement(const char* text,
                             statement* the_statement,
                             char* shown,
                             size_t shown_size) {
  the_statement->count = 0;
  the_statement->mnemonic[0] = '\0';
  shown[0] = '\0';

  const char* at = text;
  /* Step over the labels defined on the line. */
  while (true) {
    while (*at == ' ' || *at == '\t') at++;
    const char* stop = at;
    while (isalnum((unsigned char)*stop) || *stop == '_' || *stop == '.' ||
           *stop == '$')
      stop++;
    if (stop > at && *stop == ':')
      at = stop + 1;
    else
      break;
  }

  /* The mnemonic. */
  size_t length = 0;
  while (at[length] != '\0' && !isspace((unsigned char)at[length]) &&
         at[length] != '#')
    length++;
  if (length == 0 || length >= sizeof the_statement->mnemonic) return false;
  memcpy(the_statement->mnemonic, at, length);
  the_statement->mnemonic[length] = '\0';
  at += length;
  size_t shown_length =
      (size_t)snprintf(shown, shown_size, "%s", the_statement->mnemonic);

  /* The operands: separated by commas or spaces, outside parentheses and
     quotes; a `#` outside quotes starts the comment. */
  while (the_statement->count < OPERAND_MAX) {
    while (*at == ' ' || *at == '\t' || *at == ',' || *at == '\r') at++;
    if (*at == '\0' || *at == '#' || *at == '\n') break;
    char token[OPERAND_TEXT_SIZE];
    size_t token_length = 0;
    int depth = 0;
    bool quoted = false;
    while (*at != '\0' && *at != '\n' && *at != '\r') {
      if (*at == '\'') quoted = !quoted;
      const bool separates = *at == ',' || *at == ' ' || *at == '\t';
      if (!quoted && (*at == '#' || (depth == 0 && separates))) break;
      if (!quoted && *at == '(')
        depth++;
      else if (!quoted && *at == ')')
        depth--;
      else { /* any other character changes no state */
      }
      if ((quoted || (*at != ' ' && *at != '\t')) &&
          token_length + 1 < sizeof token)
        token[token_length++] = *at;
      at++;
    }
    token[token_length] = '\0';
    classify_operand(token, &the_statement->operands[the_statement->count]);
    if (shown_length < shown_size) {
      shown_length += (size_t)snprintf(shown + shown_length,
                                       shown_size - shown_length,
                                       "%s%s",
                                       the_statement->count == 0 ? " " : ", ",
                                       token);
    }
    the_statement->count++;
  }
  return true;
}

statement_kind explain_statement_kind(const statement* the_statement) {
  if (strcmp(the_statement->mnemonic, "syscall") == 0) return STATEMENT_SYSCALL;
  const c_form* const form = find_form(the_statement);
  if (form == nullptr) return STATEMENT_UNKNOWN;
  switch (form->shape) {
    case SHAPE_STORE:
      return STATEMENT_STORE;
    case SHAPE_BRANCH_TWO:
    case SHAPE_BRANCH_ZERO:
      return STATEMENT_BRANCH;
    case SHAPE_GOTO:
      return STATEMENT_GOTO;
    case SHAPE_CALL:
    case SHAPE_CALL_REGISTER:
      return STATEMENT_CALL;
    case SHAPE_JUMP_REGISTER:
      return STATEMENT_RETURN;
    case SHAPE_BINARY:
    case SHAPE_NOR:
    case SHAPE_COMPARE:
    case SHAPE_COPY:
    case SHAPE_UNARY:
    case SHAPE_ABSOLUTE:
    case SHAPE_LOAD_UPPER:
    case SHAPE_LOAD:
    case SHAPE_MULTIPLY:
    case SHAPE_DIVIDE:
    case SHAPE_FROM_HIGH_LOW:
    case SHAPE_TO_HIGH_LOW:
    case SHAPE_NOTHING:
      return STATEMENT_PLAIN;
    default:
      fatal_error("explain_statement_kind: unknown shape %d\n",
                  (int)form->shape);
      return STATEMENT_UNKNOWN;
  }
}

/* OPERAND as a C value: a register is a variable named without its `$`,
   and register 0 is the constant 0. */
static void c_value(const operand* the_operand, char* out, size_t out_size) {
  if (the_operand->kind == OPERAND_REGISTER) {
    snprintf(out,
             out_size,
             "%s",
             the_operand->register_number == 0
                 ? "0"
                 : integer_register_names[the_operand->register_number]);
  } else {
    snprintf(out, out_size, "%s", the_operand->text);
  }
}

void explain_render_memory(const char* mnemonic,
                           const operand* the_operand,
                           int file,
                           int line,
                           char* out,
                           size_t out_size) {
  const char* const variable =
      explain_source_variable(file, line, the_operand->text);
  const char* type = "int32_t";
  for (size_t i = 0; i < sizeof forms / sizeof forms[0]; i++) {
    if (forms[i].type != nullptr && strcmp(forms[i].mnemonic, mnemonic) == 0)
      type = forms[i].type;
  }
  if (variable != nullptr) {
    snprintf(out, out_size, "%s", variable);
  } else if (the_operand->kind != OPERAND_MEMORY) {
    /* A data label names the variable there; with a constant added it is
       that many bytes past the label. */
    const char* const plus = strchr(the_operand->text, '+');
    if (plus == nullptr) {
      snprintf(out, out_size, "%s", the_operand->text);
    } else {
      snprintf(out,
               out_size,
               "*(%s *)((char *)&%.*s + %s)",
               type,
               (int)(plus - the_operand->text),
               the_operand->text,
               plus + 1);
    }
  } else if (the_operand->label[0] != '\0') {
    snprintf(out,
             out_size,
             "*(%s *)((char *)&%s + %s)",
             type,
             the_operand->label,
             integer_register_names[the_operand->register_number]);
  } else if (the_operand->number == 0) {
    snprintf(out,
             out_size,
             "*(%s *)%s",
             type,
             integer_register_names[the_operand->register_number]);
  } else {
    snprintf(out,
             out_size,
             "*(%s *)(%s %c %lld)",
             type,
             integer_register_names[the_operand->register_number],
             the_operand->number < 0 ? '-' : '+',
             llabs((long long)the_operand->number));
  }
}

bool explain_render_c(const statement* the_statement,
                      int file,
                      int line,
                      char* out,
                      size_t out_size) {
  out[0] = '\0';
  const c_form* const form = find_form(the_statement);
  if (form == nullptr) return false;

  char first[OPERAND_TEXT_SIZE] = "";
  char second[OPERAND_TEXT_SIZE] = "";
  char third[OPERAND_TEXT_SIZE] = "";
  if (the_statement->count > 0)
    c_value(&the_statement->operands[0], first, sizeof first);
  if (the_statement->count > 1)
    c_value(&the_statement->operands[1], second, sizeof second);
  if (the_statement->count > 2)
    c_value(&the_statement->operands[2], third, sizeof third);
  const char* const cast = form->is_unsigned ? "(uint32_t)" : "";

  switch (form->shape) {
    case SHAPE_BINARY: {
      const operand* const right = &the_statement->operands[2];
      /* `a + -8` reads better as `a - 8`. */
      if (strcmp(form->operator_text, "+") == 0 &&
          right->kind == OPERAND_NUMBER && right->number < 0) {
        snprintf(out,
                 out_size,
                 "%s = %s - %lld;",
                 first,
                 second,
                 -(long long)right->number);
      } else {
        snprintf(out,
                 out_size,
                 "%s = %s%s %s %s;",
                 first,
                 cast,
                 second,
                 form->operator_text,
                 third);
      }
      break;
    }
    case SHAPE_NOR:
      snprintf(out, out_size, "%s = ~(%s | %s);", first, second, third);
      break;
    case SHAPE_COMPARE:
      snprintf(out,
               out_size,
               "%s = (%s%s %s %s%s);",
               first,
               cast,
               second,
               form->operator_text,
               cast,
               third);
      break;
    case SHAPE_COPY:
      snprintf(out, out_size, "%s = %s;", first, second);
      break;
    case SHAPE_UNARY:
      snprintf(out, out_size, "%s = %s%s;", first, form->operator_text, second);
      break;
    case SHAPE_ABSOLUTE:
      snprintf(out, out_size, "%s = abs(%s);", first, second);
      break;
    case SHAPE_LOAD_UPPER:
      snprintf(out, out_size, "%s = %s << 16;", first, second);
      break;
    case SHAPE_LOAD: {
      char memory[2 * OPERAND_TEXT_SIZE];
      explain_render_memory(the_statement->mnemonic,
                            &the_statement->operands[1],
                            file,
                            line,
                            memory,
                            sizeof memory);
      snprintf(out, out_size, "%s = %s;", first, memory);
      break;
    }
    case SHAPE_STORE: {
      char memory[2 * OPERAND_TEXT_SIZE];
      explain_render_memory(the_statement->mnemonic,
                            &the_statement->operands[1],
                            file,
                            line,
                            memory,
                            sizeof memory);
      snprintf(out, out_size, "%s = %s;", memory, first);
      break;
    }
    case SHAPE_BRANCH_TWO:
      snprintf(out,
               out_size,
               "if (%s%s %s %s%s) goto %s;",
               cast,
               first,
               form->operator_text,
               cast,
               second,
               third);
      break;
    case SHAPE_BRANCH_ZERO:
      snprintf(out,
               out_size,
               "if (%s %s 0) goto %s;",
               first,
               form->operator_text,
               second);
      break;
    case SHAPE_GOTO:
      snprintf(out, out_size, "goto %s;", first);
      break;
    case SHAPE_CALL:
      snprintf(out, out_size, "%s();", first);
      break;
    case SHAPE_JUMP_REGISTER:
      if (the_statement->operands[0].kind == OPERAND_REGISTER &&
          the_statement->operands[0].register_number == 31)
        snprintf(out, out_size, "return;");
      else
        snprintf(out, out_size, "goto *%s;", first);
      break;
    case SHAPE_CALL_REGISTER:
      /* With two operands the first is where the return address goes. */
      snprintf(out,
               out_size,
               "(*%s)();",
               the_statement->count == 2 ? second : first);
      break;
    case SHAPE_MULTIPLY:
      snprintf(out, out_size, "lo = %s%s * %s%s;", cast, first, cast, second);
      break;
    case SHAPE_DIVIDE:
      snprintf(out,
               out_size,
               "lo = %s%s / %s%s; hi = %s%s %% %s%s;",
               cast,
               first,
               cast,
               second,
               cast,
               first,
               cast,
               second);
      break;
    case SHAPE_FROM_HIGH_LOW:
      snprintf(out, out_size, "%s = %s;", first, form->operator_text);
      break;
    case SHAPE_TO_HIGH_LOW:
      snprintf(out, out_size, "%s = %s;", form->operator_text, first);
      break;
    case SHAPE_NOTHING:
      snprintf(out, out_size, ";");
      break;
    default:
      fatal_error("explain_render_c: unknown shape %d\n", (int)form->shape);
      break;
  }
  return true;
}

/* True, with *VALUE set, when OPERAND's value is known: a register's
   from REGISTERS, a number's own. */
static bool operand_value(const operand* the_operand,
                          const register_word* registers,
                          int32_t* value) {
  switch (the_operand->kind) {
    case OPERAND_REGISTER:
      *value = the_operand->register_number == 0
                   ? 0
                   : registers[the_operand->register_number];
      return true;
    case OPERAND_NUMBER:
      *value = the_operand->number;
      return true;
    case OPERAND_MEMORY:
    case OPERAND_LABEL:
      return false;
    default:
      fatal_error("operand_value: unknown operand kind %d\n",
                  (int)the_operand->kind);
      return false;
  }
}

/* OPERAND with its value: "3", or "t0 (3)" when NAMED and it is a
   register other than $zero. */
static void value_text(const operand* the_operand,
                       int32_t value,
                       bool is_unsigned,
                       bool named,
                       char* out,
                       size_t out_size) {
  char number[24];
  /* A value too large to be a count is an address or a bit pattern.  An
     unsigned value is measured as unsigned, so -1 is 0xffffffff there. */
  const bool is_count = is_unsigned ? (uint32_t)value <= 65535
                                    : (value >= -32768 && value <= 65535);
  if (!is_count)
    snprintf(number, sizeof number, "0x%08x", (uint32_t)value);
  else if (is_unsigned)
    snprintf(number, sizeof number, "%u", (uint32_t)value);
  else
    snprintf(number, sizeof number, "%d", value);
  if (named && the_operand->kind == OPERAND_REGISTER &&
      the_operand->register_number != 0)
    snprintf(out,
             out_size,
             "%s (%s)",
             integer_register_names[the_operand->register_number],
             number);
  else
    snprintf(out, out_size, "%s", number);
}

bool explain_branch_condition(const statement* the_statement,
                              const register_word* registers,
                              bool named,
                              char* out,
                              size_t out_size,
                              bool* holds) {
  out[0] = '\0';
  const c_form* const form = find_form(the_statement);
  if (form == nullptr ||
      (form->shape != SHAPE_BRANCH_TWO && form->shape != SHAPE_BRANCH_ZERO))
    return false;

  int32_t left = 0;
  int32_t right = 0;
  const bool known =
      operand_value(&the_statement->operands[0], registers, &left) &&
      (form->shape != SHAPE_BRANCH_TWO ||
       operand_value(&the_statement->operands[1], registers, &right));
  if (!known) return false;

  /* Compared as 64-bit numbers so one comparison serves both signs. */
  const long long a =
      form->is_unsigned ? (long long)(uint32_t)left : (long long)left;
  const long long b =
      form->is_unsigned ? (long long)(uint32_t)right : (long long)right;
  const char* const operator_text = form->operator_text;
  if (strcmp(operator_text, "==") == 0)
    *holds = a == b;
  else if (strcmp(operator_text, "!=") == 0)
    *holds = a != b;
  else if (strcmp(operator_text, "<") == 0)
    *holds = a < b;
  else if (strcmp(operator_text, "<=") == 0)
    *holds = a <= b;
  else if (strcmp(operator_text, ">") == 0)
    *holds = a > b;
  else if (strcmp(operator_text, ">=") == 0)
    *holds = a >= b;
  else
    fatal_error("explain_branch_condition: unknown operator %s\n",
                operator_text);

  char left_text[OPERAND_TEXT_SIZE];
  value_text(&the_statement->operands[0],
             left,
             form->is_unsigned,
             named,
             left_text,
             sizeof left_text);
  if (form->shape == SHAPE_BRANCH_TWO) {
    char right_text[OPERAND_TEXT_SIZE];
    value_text(&the_statement->operands[1],
               right,
               form->is_unsigned,
               named,
               right_text,
               sizeof right_text);
    snprintf(out, out_size, "%s %s %s", left_text, operator_text, right_text);
  } else {
    snprintf(out, out_size, "%s %s 0", left_text, operator_text);
  }
  return true;
}

const char* explain_statement_target(const statement* the_statement) {
  const c_form* const form = find_form(the_statement);
  if (form == nullptr) return nullptr;
  switch (form->shape) {
    case SHAPE_BRANCH_TWO:
      return the_statement->operands[2].text;
    case SHAPE_BRANCH_ZERO:
      return the_statement->operands[1].text;
    case SHAPE_GOTO:
    case SHAPE_CALL:
      return the_statement->operands[0].text;
    case SHAPE_BINARY:
    case SHAPE_NOR:
    case SHAPE_COMPARE:
    case SHAPE_COPY:
    case SHAPE_UNARY:
    case SHAPE_ABSOLUTE:
    case SHAPE_LOAD_UPPER:
    case SHAPE_LOAD:
    case SHAPE_STORE:
    case SHAPE_JUMP_REGISTER:
    case SHAPE_CALL_REGISTER:
    case SHAPE_MULTIPLY:
    case SHAPE_DIVIDE:
    case SHAPE_FROM_HIGH_LOW:
    case SHAPE_TO_HIGH_LOW:
    case SHAPE_NOTHING:
      return nullptr;
    default:
      fatal_error("explain_statement_target: unknown shape %d\n",
                  (int)form->shape);
      return nullptr;
  }
}
