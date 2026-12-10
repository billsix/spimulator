/* SPIM S20 MIPS simulator.
   AST constructors, recursive free, indented text printer, JSON
   printer.  Node shapes and ownership rules live in include/ast.h.

   The constructors stamp each new node with statement_line_no, the line
   the statement being parsed starts on; callers that build nodes off the
   parser's current line (e.g. multi-line data directives) override
   node->source_line by hand after construction.

   ast_free is recursive over both the .next sibling chain and any
   .child list (AST_FILE, AST_PSEUDO).  Free is idempotent on NULL.

   ast_print and ast_print_json walk the tree in source order.  The
   text printer is for direct human reading (-print-ast,
   -show-expansion); the JSON printer is the data surface for
   external tooling.

   SPDX-License-Identifier: BSD-3-Clause */

#include <string.h>

#include "ast.h"
#include "spim-utils.h"   /* allocate_or_exit                    */
#include "scanner.h"      /* statement_line_no            */
#include "spim.h"         /* fatal_error                  */
#include "symbol-table.h" /* struct label definition      */
#include "tokens.h"       /* TOKEN_*_OPCODE names for ast_print */

/* ------------------------------------------------------------------ */
/* Internal node allocator                                             */
/* ------------------------------------------------------------------ */

static ast_node* new_node(ast_node initialize) {
  ast_node* n = (ast_node*)allocate_or_exit(sizeof(ast_node));
  /* The caller's compound literal zero-initializes every member it does
     not name (including the sibling link).  Stamp the statement's line
     (line_no may already be on the next line) and its text; emit_ast
     replays source_text at emit time (see ast_node.source_text). */
  initialize.source_line = statement_line_no;
  initialize.column_begin = scanner_statement_column_begin();
  initialize.source_text = source_line();
  *n = initialize;
  return n;
}

/* ------------------------------------------------------------------ */
/* Instruction constructors                                            */
/* ------------------------------------------------------------------ */

ast_node* ast_make_instruction_r(int opcode,
                                 int destination_register,
                                 int source_register,
                                 int target_register) {
  return new_node((ast_node){
      .kind = AST_INSTRUCTION_R,
      .payload.instruction_r = {.opcode = opcode,
                                .destination_register = destination_register,
                                .source_register = source_register,
                                .target_register = target_register},
  });
}

ast_node* ast_make_instruction_r_shift(int opcode,
                                       int destination_register,
                                       int target_register,
                                       int shift_amount) {
  return new_node((ast_node){
      .kind = AST_INSTRUCTION_R_SHIFT,
      .payload.instruction_r_shift = {.opcode = opcode,
                                      .destination_register =
                                          destination_register,
                                      .target_register = target_register,
                                      .shift_amount = shift_amount},
  });
}

ast_node* ast_make_instruction_i(int opcode,
                                 int target_register,
                                 int source_register,
                                 immediate_expression* immediate) {
  return new_node((ast_node){
      .kind = AST_INSTRUCTION_I,
      .payload.instruction_i = {.opcode = opcode,
                                .target_register = target_register,
                                .source_register = source_register,
                                .immediate = immediate},
  });
}

ast_node* ast_make_instruction_j(int opcode, immediate_expression* target) {
  return new_node((ast_node){
      .kind = AST_INSTRUCTION_J,
      .payload.instruction_j = {.opcode = opcode, .target = target},
  });
}

ast_node* ast_make_instruction_floating_point_r(int opcode,
                                                int floating_point_destination,
                                                int floating_point_source,
                                                int floating_point_target) {
  return new_node((ast_node){
      .kind = AST_INSTRUCTION_FLOATING_POINT_R,
      .payload.instruction_floating_point_r =
          {.opcode = opcode,
           .floating_point_destination = floating_point_destination,
           .floating_point_source = floating_point_source,
           .floating_point_target = floating_point_target},
  });
}

ast_node* ast_make_instruction_floating_point_compare(int opcode,
                                                      int floating_point_source,
                                                      int floating_point_target,
                                                      int condition_code) {
  return new_node((ast_node){
      .kind = AST_INSTRUCTION_FLOATING_POINT_COMPARE,
      .payload.instruction_floating_point_compare =
          {.opcode = opcode,
           .floating_point_source = floating_point_source,
           .floating_point_target = floating_point_target,
           .condition_code = condition_code},
  });
}

ast_node* ast_make_pseudo(const char* mnemonic) {
  return new_node((ast_node){
      .kind = AST_PSEUDO,
      .payload.pseudo = {.mnemonic = strdup(mnemonic)},
  });
}

/* ------------------------------------------------------------------ */
/* Data constructors                                                   */
/* ------------------------------------------------------------------ */

static ast_node* make_data_integer(ast_kind kind,
                                   int count,
                                   immediate_expression** expressions) {
  return new_node((ast_node){
      .kind = kind,
      .payload.data_integer = {.count = count, .expressions = expressions},
  });
}

ast_node* ast_make_data_byte(int count, immediate_expression** expressions) {
  return make_data_integer(AST_DATA_BYTE, count, expressions);
}

ast_node* ast_make_data_half(int count, immediate_expression** expressions) {
  return make_data_integer(AST_DATA_HALF, count, expressions);
}

ast_node* ast_make_data_word(int count, immediate_expression** expressions) {
  return make_data_integer(AST_DATA_WORD, count, expressions);
}

static ast_node* make_data_floating_point(ast_kind kind,
                                          int count,
                                          double* values) {
  return new_node((ast_node){
      .kind = kind,
      .payload.data_floating_point = {.count = count, .values = values},
  });
}

ast_node* ast_make_data_float(int count, double* values) {
  return make_data_floating_point(AST_DATA_FLOAT, count, values);
}

ast_node* ast_make_data_double(int count, double* values) {
  return make_data_floating_point(AST_DATA_DOUBLE, count, values);
}

ast_node* ast_make_data_string(const char* bytes, int length, bool null_term) {
  /* Copy the bytes verbatim (may contain NULs); +1 so callers can also
     read it as a C-string when no embedded NULs are present. */
  char* buffer = (char*)allocate_or_exit((size_t)length + 1);
  memcpy(buffer, bytes, (size_t)length);
  buffer[length] = '\0';
  return new_node((ast_node){
      .kind = AST_DATA_STRING,
      .payload.data_string = {.bytes = buffer,
                              .length = length,
                              .null_terminate = null_term},
  });
}

/* ------------------------------------------------------------------ */
/* Directive constructors                                              */
/* ------------------------------------------------------------------ */

static ast_node* make_directive_segment(ast_kind kind,
                                        bool has_start_address,
                                        memory_address address) {
  return new_node((ast_node){
      .kind = kind,
      .payload.directive_segment = {.has_start_address = has_start_address,
                                    .start_address = address},
  });
}

ast_node* ast_make_directive_text(bool has_start_address,
                                  memory_address start_address) {
  return make_directive_segment(AST_DIRECTIVE_TEXT,
                                has_start_address,
                                start_address);
}

ast_node* ast_make_directive_data(bool has_start_address,
                                  memory_address start_address) {
  return make_directive_segment(AST_DIRECTIVE_DATA,
                                has_start_address,
                                start_address);
}

ast_node* ast_make_directive_ktext(bool has_start_address,
                                   memory_address start_address) {
  return make_directive_segment(AST_DIRECTIVE_KTEXT,
                                has_start_address,
                                start_address);
}

ast_node* ast_make_directive_kdata(bool has_start_address,
                                   memory_address start_address) {
  return make_directive_segment(AST_DIRECTIVE_KDATA,
                                has_start_address,
                                start_address);
}

ast_node* ast_make_directive_align(int alignment_power) {
  return new_node((ast_node){
      .kind = AST_DIRECTIVE_ALIGN,
      .payload.directive_align = {.alignment_power = alignment_power},
  });
}

ast_node* ast_make_directive_space(int size) {
  return new_node((ast_node){
      .kind = AST_DIRECTIVE_SPACE,
      .payload.directive_space = {.size = size},
  });
}

ast_node* ast_make_directive_globl(const char* name) {
  return new_node((ast_node){
      .kind = AST_DIRECTIVE_GLOBL,
      .payload.directive_globl = {.name = strdup(name)},
  });
}

static ast_node* make_named_size(ast_kind kind, const char* name, int size) {
  return new_node((ast_node){
      .kind = kind,
      .payload.directive_named_size = {.name = strdup(name), .size = size},
  });
}

ast_node* ast_make_directive_extern(const char* name, int size) {
  return make_named_size(AST_DIRECTIVE_EXTERN, name, size);
}

ast_node* ast_make_directive_comm(const char* name, int size) {
  return make_named_size(AST_DIRECTIVE_COMM, name, size);
}

/* ------------------------------------------------------------------ */
/* Label constructors                                                  */
/* ------------------------------------------------------------------ */

ast_node* ast_make_label_normal(const char* name) {
  return new_node((ast_node){
      .kind = AST_LABEL_DEFINITION,
      .payload.label_definition = {.kind = AST_LABEL_NORMAL,
                                   .name = strdup(name)},
  });
}

ast_node* ast_make_label_constant(const char* name, int32_t value) {
  return new_node((ast_node){
      .kind = AST_LABEL_DEFINITION,
      .payload.label_definition = {.kind = AST_LABEL_CONSTANT,
                                   .name = strdup(name),
                                   .value = value},
  });
}

/* ------------------------------------------------------------------ */
/* File + error                                                        */
/* ------------------------------------------------------------------ */

ast_node* ast_make_file(const char* source_file) {
  ast_node* const file = new_node((ast_node){
      .kind = AST_FILE,
      .payload.file = {.source_file =
                           source_file ? strdup(source_file) : nullptr},
  });
  /* A file is not a statement: it has no columns. */
  file->column_begin = 0;
  return file;
}

/* ------------------------------------------------------------------ */
/* Tree manipulation                                                   */
/* ------------------------------------------------------------------ */

ast_node* ast_file_append(ast_node* file, ast_node* statement) {
  if (file == nullptr || statement == nullptr) {
    return file;
  } else if (file->payload.file.child == nullptr) {
    file->payload.file.child = statement;
    return file;
  } else {
    ast_node* t = file->payload.file.child;
    while (t->next != nullptr) t = t->next;
    t->next = statement;
    return file;
  }
}

ast_node* ast_pseudo_append(ast_node* pseudo, ast_node* child) {
  if (pseudo == nullptr || child == nullptr) {
    return pseudo;
  } else if (pseudo->payload.pseudo.child == nullptr) {
    pseudo->payload.pseudo.child = child;
    return pseudo;
  } else {
    ast_node* t = pseudo->payload.pseudo.child;
    while (t->next != nullptr) t = t->next;
    t->next = child;
    return pseudo;
  }
}

/* ------------------------------------------------------------------ */
/* ast_free — recursive cleanup                                        */
/* ------------------------------------------------------------------ */

static void free_immediate_array(immediate_expression** array, int count) {
  if (array == nullptr) return;
  for (int i = 0; i < count; i++)
    if (array[i] != nullptr) free(array[i]);
  free(array);
}

void ast_free(ast_node* node) {
  while (node != nullptr) {
    ast_node* const next_sibling = node->next;

    switch (node->kind) {
      case AST_INSTRUCTION_R:
      case AST_INSTRUCTION_R_SHIFT:
      case AST_INSTRUCTION_FLOATING_POINT_R:
      case AST_INSTRUCTION_FLOATING_POINT_COMPARE:
        break; /* nothing owned */

      case AST_INSTRUCTION_I:
        if (node->payload.instruction_i.immediate)
          free(node->payload.instruction_i.immediate);
        break;

      case AST_INSTRUCTION_J:
        if (node->payload.instruction_j.target)
          free(node->payload.instruction_j.target);
        break;

      case AST_PSEUDO:
        free(node->payload.pseudo.mnemonic);
        ast_free(node->payload.pseudo.child);
        break;

      case AST_DATA_BYTE:
      case AST_DATA_HALF:
      case AST_DATA_WORD:
        free_immediate_array(node->payload.data_integer.expressions,
                             node->payload.data_integer.count);
        break;

      case AST_DATA_FLOAT:
      case AST_DATA_DOUBLE:
        free(node->payload.data_floating_point.values);
        break;

      case AST_DATA_STRING:
        free(node->payload.data_string.bytes);
        break;

      case AST_DIRECTIVE_TEXT:
      case AST_DIRECTIVE_DATA:
      case AST_DIRECTIVE_KTEXT:
      case AST_DIRECTIVE_KDATA:
      case AST_DIRECTIVE_ALIGN:
      case AST_DIRECTIVE_SPACE:
        break; /* nothing owned */

      case AST_DIRECTIVE_GLOBL:
        free(node->payload.directive_globl.name);
        break;

      case AST_DIRECTIVE_EXTERN:
      case AST_DIRECTIVE_COMM:
        free(node->payload.directive_named_size.name);
        break;

      case AST_LABEL_DEFINITION:
        free(node->payload.label_definition.name);
        break;

      case AST_FILE:
        ast_free(node->payload.file.child);
        free(node->payload.file.source_file);
        break;

      case AST_ERROR:
        free(node->payload.error.message);
        break;
      default:
        /* Never reached: the cases above list every ast_kind, and the build's
         * -Wswitch-enum fails if a new one is added without a case. */
        fatal_error("internal error: ast_free: unknown AST node kind %d\n",
                    (int)node->kind);
    }

    free(node->source_text);
    free(node);
    node = next_sibling;
  }
}

/* ------------------------------------------------------------------ */
/* ast_print — indented text dump                                      */
/* ------------------------------------------------------------------ */

static void indent(FILE* output, int depth) {
  for (int i = 0; i < depth; i++) fputs("  ", output);
}

/* Render an immediate_expression to a short string.  Used for both data values
   and instruction immediates. */
static void print_immediate(const immediate_expression* expression,
                            FILE* output) {
  if (expression == nullptr) {
    fputs("(null)", output);
    return;
  }
  if (expression->symbol != nullptr && expression->symbol->name != nullptr) {
    fprintf(output, "%s", expression->symbol->name);
    if (expression->offset > 0) fprintf(output, "+%d", expression->offset);
    if (expression->offset < 0)
      fprintf(output, "%d", expression->offset); /* the - is in the number */
    if (expression->program_counter_relative) fputs(" (pc-rel)", output);
  } else {
    fprintf(output, "%d", expression->offset);
  }
}

static void print_node(const ast_node* node, FILE* output, int depth);

static void print_chain(const ast_node* head, FILE* output, int depth) {
  for (const ast_node* n = head; n != nullptr; n = n->next)
    print_node(n, output, depth);
}

static void print_node(const ast_node* node, FILE* output, int depth) {
  if (node == nullptr) return;

  indent(output, depth);
  fprintf(output,
          "[line %d, col %d-%d] ",
          node->source_line,
          node->column_begin,
          node->column_end);

  switch (node->kind) {
    case AST_FILE:
      fprintf(output,
              "FILE source=%s\n",
              node->payload.file.source_file ? node->payload.file.source_file
                                             : "(stdin)");
      print_chain(node->payload.file.child, output, depth + 1);
      return;

    case AST_INSTRUCTION_R:
      fprintf(output,
              "INST_R op=%s rd=%d rs=%d rt=%d\n",
              opcode_token_name(node->payload.instruction_r.opcode),
              node->payload.instruction_r.destination_register,
              node->payload.instruction_r.source_register,
              node->payload.instruction_r.target_register);
      return;

    case AST_INSTRUCTION_R_SHIFT:
      fprintf(output,
              "INST_R_SHIFT op=%s rd=%d rt=%d shamt=%d\n",
              opcode_token_name(node->payload.instruction_r_shift.opcode),
              node->payload.instruction_r_shift.destination_register,
              node->payload.instruction_r_shift.target_register,
              node->payload.instruction_r_shift.shift_amount);
      return;

    case AST_INSTRUCTION_I:
      fprintf(output,
              "INST_I op=%s rt=%d rs=%d imm=",
              opcode_token_name(node->payload.instruction_i.opcode),
              node->payload.instruction_i.target_register,
              node->payload.instruction_i.source_register);
      print_immediate(node->payload.instruction_i.immediate, output);
      fputc('\n', output);
      return;

    case AST_INSTRUCTION_J:
      fprintf(output,
              "INST_J op=%s target=",
              opcode_token_name(node->payload.instruction_j.opcode));
      print_immediate(node->payload.instruction_j.target, output);
      fputc('\n', output);
      return;

    case AST_INSTRUCTION_FLOATING_POINT_R:
      fprintf(
          output,
          "INST_FP_R op=%s fd=%d fs=%d ft=%d\n",
          opcode_token_name(node->payload.instruction_floating_point_r.opcode),
          node->payload.instruction_floating_point_r.floating_point_destination,
          node->payload.instruction_floating_point_r.floating_point_source,
          node->payload.instruction_floating_point_r.floating_point_target);
      return;

    case AST_INSTRUCTION_FLOATING_POINT_COMPARE:
      fprintf(output,
              "INST_FP_COMPARE op=%s fs=%d ft=%d cc=%d\n",
              opcode_token_name(
                  node->payload.instruction_floating_point_compare.opcode),
              node->payload.instruction_floating_point_compare
                  .floating_point_source,
              node->payload.instruction_floating_point_compare
                  .floating_point_target,
              node->payload.instruction_floating_point_compare.condition_code);
      return;

    case AST_PSEUDO:
      fprintf(output, "PSEUDO mnemonic=%s\n", node->payload.pseudo.mnemonic);
      print_chain(node->payload.pseudo.child, output, depth + 1);
      return;

    case AST_DATA_BYTE:
    case AST_DATA_HALF:
    case AST_DATA_WORD: {
      const char* const tag = node->kind == AST_DATA_BYTE   ? "DATA_BYTE"
                              : node->kind == AST_DATA_HALF ? "DATA_HALF"
                                                            : "DATA_WORD";
      fprintf(output,
              "%s count=%d values=[",
              tag,
              node->payload.data_integer.count);
      for (int i = 0; i < node->payload.data_integer.count; i++) {
        if (i > 0) fputs(", ", output);
        print_immediate(node->payload.data_integer.expressions[i], output);
      }
      fputs("]\n", output);
      return;
    }

    case AST_DATA_FLOAT:
    case AST_DATA_DOUBLE: {
      const char* const tag =
          node->kind == AST_DATA_FLOAT ? "DATA_FLOAT" : "DATA_DOUBLE";
      fprintf(output,
              "%s count=%d values=[",
              tag,
              node->payload.data_floating_point.count);
      for (int i = 0; i < node->payload.data_floating_point.count; i++) {
        if (i > 0) fputs(", ", output);
        fprintf(output, "%g", node->payload.data_floating_point.values[i]);
      }
      fputs("]\n", output);
      return;
    }

    case AST_DATA_STRING:
      fprintf(output,
              "DATA_STRING len=%d null_term=%s value=\"",
              node->payload.data_string.length,
              node->payload.data_string.null_terminate ? "yes" : "no");
      for (int i = 0; i < node->payload.data_string.length; i++) {
        const unsigned char c =
            (unsigned char)node->payload.data_string.bytes[i];
        if (c == '\n')
          fputs("\\n", output);
        else if (c == '\t')
          fputs("\\t", output);
        else if (c == '\\' || c == '"')
          fprintf(output, "\\%c", c);
        else if (c >= 0x20 && c < 0x7f)
          fputc(c, output);
        else
          fprintf(output, "\\x%02x", c);
      }
      fputs("\"\n", output);
      return;

    case AST_DIRECTIVE_TEXT:
    case AST_DIRECTIVE_DATA:
    case AST_DIRECTIVE_KTEXT:
    case AST_DIRECTIVE_KDATA: {
      const char* const tag = node->kind == AST_DIRECTIVE_TEXT    ? "DIR_TEXT"
                              : node->kind == AST_DIRECTIVE_DATA  ? "DIR_DATA"
                              : node->kind == AST_DIRECTIVE_KTEXT ? "DIR_KTEXT"
                                                                  : "DIR_KDATA";
      if (node->payload.directive_segment.has_start_address)
        fprintf(output,
                "%s start=0x%08x\n",
                tag,
                node->payload.directive_segment.start_address);
      else
        fprintf(output, "%s\n", tag);
      return;
    }

    case AST_DIRECTIVE_ALIGN:
      fprintf(output,
              "DIR_ALIGN n=%d\n",
              node->payload.directive_align.alignment_power);
      return;

    case AST_DIRECTIVE_SPACE:
      fprintf(output,
              "DIR_SPACE size=%d\n",
              node->payload.directive_space.size);
      return;

    case AST_DIRECTIVE_GLOBL:
      fprintf(output,
              "DIR_GLOBL name=%s\n",
              node->payload.directive_globl.name);
      return;

    case AST_DIRECTIVE_EXTERN:
    case AST_DIRECTIVE_COMM: {
      const char* const tag =
          node->kind == AST_DIRECTIVE_EXTERN ? "DIR_EXTERN" : "DIR_COMM";
      fprintf(output,
              "%s name=%s size=%d\n",
              tag,
              node->payload.directive_named_size.name,
              node->payload.directive_named_size.size);
      return;
    }

    case AST_LABEL_DEFINITION:
      if (node->payload.label_definition.kind == AST_LABEL_NORMAL)
        fprintf(output,
                "LABEL_DEF name=%s (placement)\n",
                node->payload.label_definition.name);
      else
        fprintf(output,
                "LABEL_DEF name=%s = %d (constant)\n",
                node->payload.label_definition.name,
                node->payload.label_definition.value);
      return;

    case AST_ERROR:
      fprintf(output,
              "ERROR %s\n",
              node->payload.error.message ? node->payload.error.message
                                          : "(no message)");
      return;
    default:
      /* Never reached: the cases above list every ast_kind, and the build's
       * -Wswitch-enum fails if a new one is added without a case. */
      fatal_error("internal error: print_node: unknown AST node kind %d\n",
                  (int)node->kind);
  }
}

void ast_print(const ast_node* node, FILE* output) {
  print_node(node, output, 0);
}

/* ------------------------------------------------------------------ */
/* ast_print_json — JSON dump for external tooling                     */
/* ------------------------------------------------------------------ */

/* Each node renders as one JSON object:
     {"kind":"INST_R","source_line":12,"op":315,"mnemonic":"addu",
      "rd":4,"rs":0,"rt":5}
   AST_FILE / AST_PSEUDO carry their child chain as "children":[...].
   immediate_expression renders as {"value":N,"symbol":null} or
     {"value":N,"symbol":"foo","offset":4,"program_counter_relative":false}.
   String fields are escaped per RFC 8259 (NUL/control bytes become
   \uXXXX). */

static void json_escape_string(const char* string, int length, FILE* output) {
  fputc('"', output);
  if (string == nullptr) {
    fputc('"', output);
    return;
  }
  /* If len < 0, treat as NUL-terminated. */
  const int n = (length < 0) ? (int)strlen(string) : length;
  for (int i = 0; i < n; i++) {
    const unsigned char c = (unsigned char)string[i];
    switch (c) {
      case '"':
        fputs("\\\"", output);
        break;
      case '\\':
        fputs("\\\\", output);
        break;
      case '\n':
        fputs("\\n", output);
        break;
      case '\r':
        fputs("\\r", output);
        break;
      case '\t':
        fputs("\\t", output);
        break;
      case '\b':
        fputs("\\b", output);
        break;
      case '\f':
        fputs("\\f", output);
        break;
      default:
        if (c < 0x20)
          fprintf(output, "\\u%04x", c);
        else
          fputc(c, output);
    }
  }
  fputc('"', output);
}

static void json_immediate(const immediate_expression* expression,
                           FILE* output) {
  if (expression == nullptr) {
    fputs("null", output);
    return;
  }
  fputs("{\"offset\":", output);
  fprintf(output, "%d", expression->offset);
  fputs(",\"symbol\":", output);
  if (expression->symbol != nullptr && expression->symbol->name != nullptr) {
    json_escape_string(expression->symbol->name, -1, output);
  } else {
    fputs("null", output);
  }
  fputs(",\"pc_relative\":", output);
  fputs(expression->program_counter_relative ? "true" : "false", output);
  fputc('}', output);
}

static void json_kind_header(const ast_node* node, FILE* output) {
  const char* kind_name = "?";
  switch (node->kind) {
    case AST_INSTRUCTION_R:
      kind_name = "INST_R";
      break;
    case AST_INSTRUCTION_R_SHIFT:
      kind_name = "INST_R_SHIFT";
      break;
    case AST_INSTRUCTION_I:
      kind_name = "INST_I";
      break;
    case AST_INSTRUCTION_J:
      kind_name = "INST_J";
      break;
    case AST_INSTRUCTION_FLOATING_POINT_R:
      kind_name = "INST_FP_R";
      break;
    case AST_INSTRUCTION_FLOATING_POINT_COMPARE:
      kind_name = "INST_FP_COMPARE";
      break;
    case AST_PSEUDO:
      kind_name = "PSEUDO";
      break;
    case AST_DATA_BYTE:
      kind_name = "DATA_BYTE";
      break;
    case AST_DATA_HALF:
      kind_name = "DATA_HALF";
      break;
    case AST_DATA_WORD:
      kind_name = "DATA_WORD";
      break;
    case AST_DATA_FLOAT:
      kind_name = "DATA_FLOAT";
      break;
    case AST_DATA_DOUBLE:
      kind_name = "DATA_DOUBLE";
      break;
    case AST_DATA_STRING:
      kind_name = "DATA_STRING";
      break;
    case AST_DIRECTIVE_TEXT:
      kind_name = "DIR_TEXT";
      break;
    case AST_DIRECTIVE_DATA:
      kind_name = "DIR_DATA";
      break;
    case AST_DIRECTIVE_KTEXT:
      kind_name = "DIR_KTEXT";
      break;
    case AST_DIRECTIVE_KDATA:
      kind_name = "DIR_KDATA";
      break;
    case AST_DIRECTIVE_ALIGN:
      kind_name = "DIR_ALIGN";
      break;
    case AST_DIRECTIVE_SPACE:
      kind_name = "DIR_SPACE";
      break;
    case AST_DIRECTIVE_GLOBL:
      kind_name = "DIR_GLOBL";
      break;
    case AST_DIRECTIVE_EXTERN:
      kind_name = "DIR_EXTERN";
      break;
    case AST_DIRECTIVE_COMM:
      kind_name = "DIR_COMM";
      break;
    case AST_LABEL_DEFINITION:
      kind_name = "LABEL_DEF";
      break;
    case AST_FILE:
      kind_name = "FILE";
      break;
    case AST_ERROR:
      kind_name = "ERROR";
      break;
    default:
      /* Never reached: the cases above list every ast_kind, and the build's
       * -Wswitch-enum fails if a new one is added without a case. */
      fatal_error(
          "internal error: json_kind_header: unknown AST node kind %d\n",
          (int)node->kind);
  }
  fputs("{\"kind\":\"", output);
  fputs(kind_name, output);
  fputs("\",\"source_line\":", output);
  fprintf(output, "%d", node->source_line);
  fprintf(output,
          ",\"col_begin\":%d,\"col_end\":%d",
          node->column_begin,
          node->column_end);
}

static void json_node(const ast_node* node, FILE* output);

static void json_chain(const ast_node* head, FILE* output) {
  fputc('[', output);
  bool first = true;
  for (const ast_node* n = head; n != nullptr; n = n->next) {
    if (!first) fputc(',', output);
    first = false;
    json_node(n, output);
  }
  fputc(']', output);
}

static void json_immediate_array(immediate_expression* const* array,
                                 int count,
                                 FILE* output) {
  fputc('[', output);
  for (int i = 0; i < count; i++) {
    if (i > 0) fputc(',', output);
    json_immediate(array[i], output);
  }
  fputc(']', output);
}

static void json_node(const ast_node* node, FILE* output) {
  if (node == nullptr) {
    fputs("null", output);
    return;
  }
  json_kind_header(node, output);

  switch (node->kind) {
    case AST_FILE:
      if (node->payload.file.source_file != nullptr) {
        fputs(",\"source_file\":", output);
        json_escape_string(node->payload.file.source_file, -1, output);
      }
      fputs(",\"children\":", output);
      json_chain(node->payload.file.child, output);
      break;

    case AST_INSTRUCTION_R:
      fprintf(output,
              ",\"op\":%d,\"mnemonic\":",
              node->payload.instruction_r.opcode);
      json_escape_string(opcode_token_name(node->payload.instruction_r.opcode),
                         -1,
                         output);
      fprintf(output,
              ",\"rd\":%d,\"rs\":%d,\"rt\":%d",
              node->payload.instruction_r.destination_register,
              node->payload.instruction_r.source_register,
              node->payload.instruction_r.target_register);
      break;

    case AST_INSTRUCTION_R_SHIFT:
      fprintf(output,
              ",\"op\":%d,\"mnemonic\":",
              node->payload.instruction_r_shift.opcode);
      json_escape_string(
          opcode_token_name(node->payload.instruction_r_shift.opcode),
          -1,
          output);
      fprintf(output,
              ",\"rd\":%d,\"rt\":%d,\"shamt\":%d",
              node->payload.instruction_r_shift.destination_register,
              node->payload.instruction_r_shift.target_register,
              node->payload.instruction_r_shift.shift_amount);
      break;

    case AST_INSTRUCTION_I:
      fprintf(output,
              ",\"op\":%d,\"mnemonic\":",
              node->payload.instruction_i.opcode);
      json_escape_string(opcode_token_name(node->payload.instruction_i.opcode),
                         -1,
                         output);
      fprintf(output,
              ",\"rt\":%d,\"rs\":%d,\"imm\":",
              node->payload.instruction_i.target_register,
              node->payload.instruction_i.source_register);
      json_immediate(node->payload.instruction_i.immediate, output);
      break;

    case AST_INSTRUCTION_J:
      fprintf(output,
              ",\"op\":%d,\"mnemonic\":",
              node->payload.instruction_j.opcode);
      json_escape_string(opcode_token_name(node->payload.instruction_j.opcode),
                         -1,
                         output);
      fputs(",\"target\":", output);
      json_immediate(node->payload.instruction_j.target, output);
      break;

    case AST_INSTRUCTION_FLOATING_POINT_R:
      fprintf(output,
              ",\"op\":%d,\"mnemonic\":",
              node->payload.instruction_floating_point_r.opcode);
      json_escape_string(
          opcode_token_name(node->payload.instruction_floating_point_r.opcode),
          -1,
          output);
      fprintf(
          output,
          ",\"fd\":%d,\"fs\":%d,\"ft\":%d",
          node->payload.instruction_floating_point_r.floating_point_destination,
          node->payload.instruction_floating_point_r.floating_point_source,
          node->payload.instruction_floating_point_r.floating_point_target);
      break;

    case AST_INSTRUCTION_FLOATING_POINT_COMPARE:
      fprintf(output,
              ",\"op\":%d,\"mnemonic\":",
              node->payload.instruction_floating_point_compare.opcode);
      json_escape_string(
          opcode_token_name(
              node->payload.instruction_floating_point_compare.opcode),
          -1,
          output);
      fprintf(output,
              ",\"fs\":%d,\"ft\":%d,\"cc\":%d",
              node->payload.instruction_floating_point_compare
                  .floating_point_source,
              node->payload.instruction_floating_point_compare
                  .floating_point_target,
              node->payload.instruction_floating_point_compare.condition_code);
      break;

    case AST_PSEUDO:
      fputs(",\"mnemonic\":", output);
      json_escape_string(node->payload.pseudo.mnemonic, -1, output);
      fputs(",\"children\":", output);
      json_chain(node->payload.pseudo.child, output);
      break;

    case AST_DATA_BYTE:
    case AST_DATA_HALF:
    case AST_DATA_WORD:
      fprintf(output,
              ",\"count\":%d,\"values\":",
              node->payload.data_integer.count);
      json_immediate_array(node->payload.data_integer.expressions,
                           node->payload.data_integer.count,
                           output);
      break;

    case AST_DATA_FLOAT:
    case AST_DATA_DOUBLE: {
      fprintf(output,
              ",\"count\":%d,\"values\":[",
              node->payload.data_floating_point.count);
      for (int i = 0; i < node->payload.data_floating_point.count; i++) {
        if (i > 0) fputc(',', output);
        fprintf(output, "%.17g", node->payload.data_floating_point.values[i]);
      }
      fputc(']', output);
      break;
    }

    case AST_DATA_STRING:
      fprintf(output,
              ",\"length\":%d,\"null_terminate\":%s,\"value\":",
              node->payload.data_string.length,
              node->payload.data_string.null_terminate ? "true" : "false");
      json_escape_string(node->payload.data_string.bytes,
                         node->payload.data_string.length,
                         output);
      break;

    case AST_DIRECTIVE_TEXT:
    case AST_DIRECTIVE_DATA:
    case AST_DIRECTIVE_KTEXT:
    case AST_DIRECTIVE_KDATA:
      if (node->payload.directive_segment.has_start_address) {
        fprintf(output,
                ",\"start_addr\":%u",
                (unsigned)node->payload.directive_segment.start_address);
      }
      break;

    case AST_DIRECTIVE_ALIGN:
      fprintf(output,
              ",\"n\":%d",
              node->payload.directive_align.alignment_power);
      break;

    case AST_DIRECTIVE_SPACE:
      fprintf(output, ",\"size\":%d", node->payload.directive_space.size);
      break;

    case AST_DIRECTIVE_GLOBL:
      fputs(",\"name\":", output);
      json_escape_string(node->payload.directive_globl.name, -1, output);
      break;

    case AST_DIRECTIVE_EXTERN:
    case AST_DIRECTIVE_COMM:
      fputs(",\"name\":", output);
      json_escape_string(node->payload.directive_named_size.name, -1, output);
      fprintf(output, ",\"size\":%d", node->payload.directive_named_size.size);
      break;

    case AST_LABEL_DEFINITION:
      fputs(",\"name\":", output);
      json_escape_string(node->payload.label_definition.name, -1, output);
      fputs(",\"label_kind\":\"", output);
      fputs(node->payload.label_definition.kind == AST_LABEL_NORMAL
                ? "placement"
                : "constant",
            output);
      fputc('"', output);
      if (node->payload.label_definition.kind == AST_LABEL_CONSTANT) {
        fprintf(output, ",\"value\":%d", node->payload.label_definition.value);
      }
      break;

    case AST_ERROR:
      fputs(",\"message\":", output);
      json_escape_string(
          node->payload.error.message ? node->payload.error.message : "",
          -1,
          output);
      break;
    default:
      /* Never reached: the cases above list every ast_kind, and the build's
       * -Wswitch-enum fails if a new one is added without a case. */
      fatal_error("internal error: json_node: unknown AST node kind %d\n",
                  (int)node->kind);
  }

  fputc('}', output);
}

void ast_print_json(const ast_node* node, FILE* output) {
  json_node(node, output);
  fputc('\n', output);
}
