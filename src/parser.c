/* SPIM S20 MIPS simulator.
   Hand-written recursive-descent parser.

   Copyright (c) 2026, William Emerison Six.
   BSD 3-Clause.
*/

#include <stdio.h>
#include <string.h>

#include "spim.h"
#include "instruction.h"
#include "data.h"
#include "symbol-table.h"
#include "scanner.h"
#include "parser.h"
#include "tokens.h"
#include "opcode-types.h"
#include "opcode-tables.h"
#include "spim-utils.h"
#include "pseudo-op.h"
#include "ast.h"

/* ------- runtime-visible globals --------------------------- */

bool data_directive = false; /* => item in data segment */
bool text_directive = true;  /* => item in text segment */
/* parse_error_occurred / parse_errors_seen live in pseudo_op.c
   alongside the parse_error funnel that sets them; declared extern
   here for the parse_line tail. */
extern bool parse_error_occurred;
extern int parse_errors_seen;

/* Source file name, used by parse_error / parse_warn for messages.  Exposed
   via the accessor below so pseudo_op.c can read it without
   needing the static directly. */
static char* input_file_name = nullptr;
char* input_file_name_get(void) { return input_file_name; }
void set_input_file_name(char* name) { input_file_name = name; }

/* These globals control directive emission.  Local to this TU. */

static bool null_term;

/* ------- Forward declarations for items defined below ------ */

static void prepend_label(label* entry);
static bool auto_align; /* defined as static further down */

/* ------- Parser mode and AST state ------------------------- */

/* The parser builds an abstract syntax tree during the parse, then
   emit_ast walks it in source order calling the action helpers
   (r_type, store_word, ...) that commit each statement's effect to
   the simulator.  This is the sole parse strategy: the older inline
   "syntax-directed translation" path (PARSE_DIRECT), which fired the
   action helpers directly during the parse instead of building a tree,
   was removed once the AST became the only driver (2026-08-03).
   The `print_ast_only_` flag (set by -print-ast / -show-expansion /
   -print-ast-json) suppresses the emit pass entirely so spim can dump
   the tree without committing anything to memory. */
static ast_node* current_file = nullptr;
static bool print_ast_after_parse = false;
static FILE* ast_print_out = nullptr;
static bool print_ast_only_ = false;

/* parse_factor stashes the FIRST unresolved label it sees in the
   current expression here so data_integer_push can attach symbol info to
   the AST immediate_expression; emit_ast then records the forward-reference use
   at the correct (emit-time) data PC. */
static label* expression_unresolved_label = nullptr;

/* When non-null, AST nodes built by the dispatch helpers go into this
   pseudo-op's child list instead of the file-level child list.
   parse_pseudo sets this around its expansion body so the AST keeps
   the structural "this is one pseudo-op that expanded to N
   instructions" relationship.  Nesting via saved_pseudo lets a
   pseudo-op that internally uses another expander (e.g. `li` with a
   big constant inside `la`) keep its outer wrapping. */
static ast_node* current_pseudo = nullptr;

/* Append `node` to the current scope: if a pseudo-op is being built,
   its child list; otherwise the file root. */
static void ast_append(ast_node* node) {
  if (node == nullptr) return;
  /* Every operand has been consumed by the time a node is appended, so the
     last token's end is the statement's end. */
  node->column_end = scanner_last_token_column_end();
  if (current_pseudo != nullptr) {
    ast_pseudo_append(current_pseudo, node);
  } else if (current_file != nullptr) {
    ast_file_append(current_file, node);
  } else {
    /* No tree is being built (parser_initialize has not run): the node is
       dropped. */
  }
}

void emit_ast(const ast_node* file, const ast_node* after);

void parser_set_print_ast(bool enabled, FILE* output) {
  print_ast_after_parse = enabled;
  ast_print_out = (output != nullptr) ? output : stderr;
}

static bool show_expansion_after_parse = false;
static FILE* show_expansion_out = nullptr;

void parser_set_show_expansion(bool enabled, FILE* output) {
  show_expansion_after_parse = enabled;
  show_expansion_out = (output != nullptr) ? output : stderr;
}

static bool print_ast_json_after_parse = false;
static FILE* ast_json_out = nullptr;

void parser_set_print_ast_json(bool enabled, FILE* output) {
  print_ast_json_after_parse = enabled;
  ast_json_out = (output != nullptr) ? output : stderr;
}

/* Walk the AST and print just the AST_PSEUDO wrappers + their
   expanded children.  Used by -show-expansion. */
static void print_pseudo_walk(const ast_node* node, FILE* output);
static void print_pseudo_in_chain(const ast_node* head, FILE* output) {
  for (const ast_node* n = head; n != nullptr; n = n->next)
    print_pseudo_walk(n, output);
}
static void print_pseudo_walk(const ast_node* node, FILE* output) {
  if (node == nullptr) return;
  if (node->kind == AST_PSEUDO) {
    /* ast_print already knows how to render a pseudo node + its
       children.  Reuse it. */
    ast_print(node, output);
  } else if (node->kind == AST_FILE) {
    print_pseudo_in_chain(node->payload.file.child, output);
  } else {
    /* Other node kinds are skipped — -show-expansion is a focused view. */
  }
}

void parser_set_print_ast_only(bool enabled) { print_ast_only_ = enabled; }

bool parser_get_print_ast_only(void) { return print_ast_only_; }

/* Deep-copy an immediate_expression so the AST can own its own copy independent
   of the one the action helper sees. */
static immediate_expression* duplicate_immediate(
    const immediate_expression* expression) {
  if (expression == nullptr) return nullptr;
  immediate_expression* c =
      (immediate_expression*)allocate_or_exit(sizeof(immediate_expression));
  *c = *expression;
  return c;
}

/* ----- instruction dispatch helpers ------------------------ */

void emit_r(int opcode,
            int destination_register,
            int source_register,
            int target_register) {
  ast_append(ast_make_instruction_r(opcode,
                                    destination_register,
                                    source_register,
                                    target_register));
}

void emit_r_shift(int opcode,
                  int destination_register,
                  int target_register,
                  int shift_amount) {
  ast_append(ast_make_instruction_r_shift(opcode,
                                          destination_register,
                                          target_register,
                                          shift_amount));
}

/* emit_i: caller keeps ownership of imm (the AST takes its own copy). */
void emit_i(int opcode,
            int target_register,
            int source_register,
            const immediate_expression* immediate) {
  ast_append(ast_make_instruction_i(opcode,
                                    target_register,
                                    source_register,
                                    duplicate_immediate(immediate)));
}

/* emit_i_free: caller transfers ownership of imm.  The AST takes a copy,
   so the original is freed here. */
void emit_i_free(int opcode,
                 int target_register,
                 int source_register,
                 immediate_expression* immediate) {
  ast_append(ast_make_instruction_i(opcode,
                                    target_register,
                                    source_register,
                                    duplicate_immediate(immediate)));
  free(immediate);
}

void emit_j(int opcode, const immediate_expression* target) {
  /* The AST takes its own copy; caller (parse_j) frees the original. */
  ast_append(ast_make_instruction_j(opcode, duplicate_immediate(target)));
}

void emit_floating_point_r(int opcode,
                           int floating_point_destination,
                           int floating_point_source,
                           int floating_point_target) {
  ast_append(ast_make_instruction_floating_point_r(opcode,
                                                   floating_point_destination,
                                                   floating_point_source,
                                                   floating_point_target));
}

void emit_floating_point_compare(int opcode,
                                 int floating_point_source,
                                 int floating_point_target,
                                 int condition_code) {
  ast_append(ast_make_instruction_floating_point_compare(opcode,
                                                         floating_point_source,
                                                         floating_point_target,
                                                         condition_code));
}

/* ----- data dispatch helpers ------------------------------- */

/* Buffered current-directive accumulator.  parse_directive_word / half / byte
   set the kind, then parse_expression_list collects values into this buffer;
   at the end of the list, finalize_data_int_node builds one AST node. */
static ast_kind data_integer_kind = AST_DATA_WORD;
static immediate_expression** data_integer_buffer = nullptr;
static int data_integer_count = 0;
static int data_integer_capacity = 0;
/* Source line of the directive that opened the current accumulator.
   Captured at *_begin so the AST node reflects the directive's first
   line even if its value list spans onto the next line (`.word a,b,\n
   c,d`). */
static int data_directive_line = 0;

static double* data_floating_point_buffer = nullptr;
static int data_floating_point_count = 0;
static int data_floating_point_capacity = 0;

static void data_integer_begin(ast_kind kind) {
  data_integer_kind = kind;
  data_integer_count = 0;
  data_directive_line = line_no;
  if (data_integer_buffer == nullptr) {
    data_integer_capacity = 8;
    data_integer_buffer = (immediate_expression**)allocate_or_exit(
        (size_t)data_integer_capacity * sizeof(immediate_expression*));
  }
}

static void data_integer_push(int value) {
  if (data_integer_count == data_integer_capacity) {
    data_integer_capacity *= 2;
    immediate_expression** const grow =
        (immediate_expression**)allocate_or_exit((size_t)data_integer_capacity *
                                                 sizeof(immediate_expression*));
    memcpy(grow,
           data_integer_buffer,
           (size_t)data_integer_count * sizeof(immediate_expression*));
    free(data_integer_buffer);
    data_integer_buffer = grow;
  }
  /* If parse_factor stashed an unresolved label for this expression
     (deferred mode), wire it into the immediate_expression so emit_ast can
     register the use against the correct PC. */
  const char* const symbol_name = expression_unresolved_label != nullptr
                                      ? expression_unresolved_label->name
                                      : nullptr;
  data_integer_buffer[data_integer_count++] =
      make_immediate_expression(value, (char*)symbol_name, false);
  expression_unresolved_label = nullptr;
}

static void data_integer_finalize(void) {
  if (data_integer_count == 0) {
    return;
  }
  /* Hand off the array as-is; ast_node owns it now. */
  immediate_expression** const expressions =
      (immediate_expression**)allocate_or_exit((size_t)data_integer_count *
                                               sizeof(immediate_expression*));
  memcpy(expressions,
         data_integer_buffer,
         (size_t)data_integer_count * sizeof(immediate_expression*));
  ast_node* node;
  /* Integer values are only collected after data_integer_begin, whose callers
     pass AST_DATA_BYTE, _HALF or _WORD; no other kind builds a data-int node,
     so -Wswitch-enum's demand for a case per kind does not apply here. */
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wswitch-enum"
  switch (data_integer_kind) {
    case AST_DATA_BYTE:
      node = ast_make_data_byte(data_integer_count, expressions);
      break;
    case AST_DATA_HALF:
      node = ast_make_data_half(data_integer_count, expressions);
      break;
    case AST_DATA_WORD:
      node = ast_make_data_word(data_integer_count, expressions);
      break;
    default:
      node = ast_make_data_word(data_integer_count, expressions);
      break;
  }
#pragma GCC diagnostic pop
  node->source_line = data_directive_line;
  ast_append(node);
  data_integer_count = 0;
}

static void data_floating_point_begin(ast_kind kind) {
  data_integer_kind = kind; /* reuse the discriminant */
  data_floating_point_count = 0;
  data_directive_line = line_no;
  if (data_floating_point_buffer == nullptr) {
    data_floating_point_capacity = 8;
    data_floating_point_buffer = (double*)allocate_or_exit(
        (size_t)data_floating_point_capacity * sizeof(double));
  }
}

static void data_floating_point_push(double value) {
  if (data_floating_point_count == data_floating_point_capacity) {
    data_floating_point_capacity *= 2;
    double* const grow = (double*)allocate_or_exit(
        (size_t)data_floating_point_capacity * sizeof(double));
    memcpy(grow,
           data_floating_point_buffer,
           (size_t)data_floating_point_count * sizeof(double));
    free(data_floating_point_buffer);
    data_floating_point_buffer = grow;
  }
  data_floating_point_buffer[data_floating_point_count++] = value;
}

static void data_floating_point_finalize(void) {
  if (data_floating_point_count == 0) {
    return;
  }
  double* const values = (double*)allocate_or_exit(
      (size_t)data_floating_point_count * sizeof(double));
  memcpy(values,
         data_floating_point_buffer,
         (size_t)data_floating_point_count * sizeof(double));
  ast_node* node =
      (data_integer_kind == AST_DATA_FLOAT)
          ? ast_make_data_float(data_floating_point_count, values)
          : ast_make_data_double(data_floating_point_count, values);
  node->source_line = data_directive_line;
  ast_append(node);
  data_floating_point_count = 0;
}

static void emit_data_string(const char* string,
                             int length,
                             bool add_null_terminator) {
  ast_append(ast_make_data_string(string, length, add_null_terminator));
}

/* ----- label + directive dispatch helpers ------------------ */

static void emit_label_normal(const char* name) {
  ast_append(ast_make_label_normal(name));
  scanner_start_statement();
}

static void emit_label_constant(const char* name, int value) {
  ast_append(ast_make_label_constant(name, value));
}

static void emit_directive_globl(const char* name) {
  ast_append(ast_make_directive_globl(name));
}

static void emit_directive_align(int alignment_power) {
  ast_append(ast_make_directive_align(alignment_power));
}

static void emit_directive_space(int size) {
  ast_append(ast_make_directive_space(size));
}

static void emit_directive_extern(const char* symbol, int size) {
  ast_append(ast_make_directive_extern(symbol, size));
}

static void emit_directive_comm(const char* symbol, int size) {
  ast_append(ast_make_directive_comm(symbol, size));
}

static void emit_directive_segment(ast_kind kind,
                                   bool has_address,
                                   memory_address address) {
  /* The kernel/user distinction is implied by `kind` (KTEXT/KDATA vs
     TEXT/DATA) in the AST node; the segment switch happens at emit time. */
  /* Update parser-state flags unconditionally so subsequent directive
     parsing (e.g. the .asciiz text/data check) sees the right segment
     even in -print-ast-only mode. */
  if (kind == AST_DIRECTIVE_TEXT || kind == AST_DIRECTIVE_KTEXT) {
    data_directive = false;
    text_directive = true;
  } else {
    data_directive = true;
    text_directive = false;
    auto_align = true;
  }
  /* The segment change's action-helper side effects (switching segment,
     setting the PC) happen at emit time from emit_one; here we only
     record the directive in the AST. */
  ast_node* n;
  /* kind is only ever one of the four segment directives; the other kinds are
     not segments, so -Wswitch-enum's demand for a case per kind does not apply
     here. */
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wswitch-enum"
  switch (kind) {
    case AST_DIRECTIVE_TEXT:
      n = ast_make_directive_text(has_address, address);
      break;
    case AST_DIRECTIVE_DATA:
      n = ast_make_directive_data(has_address, address);
      break;
    case AST_DIRECTIVE_KTEXT:
      n = ast_make_directive_ktext(has_address, address);
      break;
    case AST_DIRECTIVE_KDATA:
      n = ast_make_directive_kdata(has_address, address);
      break;
    default:
      n = ast_make_directive_data(has_address, address);
      break;
  }
#pragma GCC diagnostic pop
  ast_append(n);
}

/* Labels collected on the current line, flushed (resolved + freed)
   at line end.  The list persists across newlines until an ASM_CODE
   or ASM_DIRECTIVE clears it, so that `set_data_alignment` (called
   from inside the directive) can retroactively update label
   addresses via fix_current_label_address. */

typedef struct label_cell {
  label* label;
  struct label_cell* next;
} label_cell;

static label_cell* this_line_labels = nullptr;

/* Mirror of data.c's `enable_data_auto_alignment` static.
   Cleared by `.align 0`, set by `.data` / `.kdata`. */
static bool auto_align = true;

static void prepend_label(label* entry) {
  label_cell* c = (label_cell*)allocate_or_exit(sizeof(label_cell));
  c->label = entry;
  c->next = this_line_labels;
  this_line_labels = c;
}

/* Resolve and free. */
static void clear_labels(void) {
  while (this_line_labels != nullptr) {
    label_cell* const next = this_line_labels->next;
    resolve_label_uses(this_line_labels->label);
    free(this_line_labels);
    this_line_labels = next;
  }
}

/* Retroactive label fix-up.  Called both internally (before
   alignment-emitting directives) and externally from data.c /
   instruction.c whenever `align_data` / `align_text` advances the PC for
   alignment, so any labels recorded on the current line follow
   the PC to its aligned position. */
void fix_current_label_address(memory_address new_address) {
  for (label_cell* c = this_line_labels; c != nullptr; c = c->next) {
    c->label->address = new_address;
  }
}
/* Internal call sites kept under the old name to minimize churn. */
#define fix_current_label_address fix_current_label_address

/* ---------------- error helpers ---------------- */

static void parse_error_on_line(const char* message, int line) {
  parse_error_occurred = true;
  parse_errors_seen += 1;
  error("spim: (parser) %s on line %d of file %s\n",
        message,
        line,
        input_file_name ? input_file_name : "(stdin)");
}

static void parse_error_at(const char* message) {
  parse_error_on_line(message, line_no);
}

/* Skip tokens up to (but NOT past) the next newline.  parse_line's
   tail consumes that newline; consuming it here would leave the
   outer loop pointing at the next line's first token and the
   newline check would mis-fire "Extra tokens after instruction"
   on every line that follows an ignored directive like `.set`. */
static void sync_to_newline(void) {
  while (scanner_peek() != TOKEN_NEWLINE && scanner_peek() != TOKEN_EOF) {
    const int t = scanner_advance();
    /* TOKEN_IDENTIFIER / TOKEN_STRING tokens own a heap string that advance
       moves into scan_value; discarding the token here (ignored directives,
       error recovery) means nobody else will free it. */
    if (t == TOKEN_IDENTIFIER || t == TOKEN_STRING) free(scan_value.pointer);
  }
}

/* Consume a token and assert it matches `expected`; on
   mismatch, emit an error and DON'T consume. */
static bool expect(int expected, const char* what) {
  if (scanner_peek() == expected) {
    scanner_advance();
    return true;
  }
  parse_error_at(what);
  return false;
}

/* ---------------- operand parsers ---------------- */

/* TOKEN_REGISTER → register number 0..31 */
static int parse_register(void) {
  if (scanner_peek() == TOKEN_REGISTER) {
    scanner_advance();
    return scan_value.integer;
  }
  parse_error_at("Expected register");
  return 0;
}

/* TOKEN_FLOATING_POINT_REGISTER → FP register number 0..31 */
static int parse_floating_point_register(void) {
  if (scanner_peek() == TOKEN_FLOATING_POINT_REGISTER) {
    scanner_advance();
    return scan_value.integer;
  }
  parse_error_at("Expected FP register");
  return 0;
}

/* ABS_ADDR : TOKEN_INTEGER | TOKEN_INTEGER '+' TOKEN_INTEGER | TOKEN_INTEGER
 * TOKEN_INTEGER (negative sub) */
static int parse_absolute_address(void) {
  if (scanner_peek() != TOKEN_INTEGER) {
    parse_error_at("Expected integer");
    return 0;
  }
  scanner_advance();
  const int v = scan_value.integer;
  if (scanner_peek() == '+') {
    scanner_advance();
    if (scanner_peek() != TOKEN_INTEGER) {
      parse_error_at("Expected integer after '+'");
      return v;
    }
    scanner_advance();
    return v + scan_value.integer;
  } else if (scanner_peek() == TOKEN_INTEGER) {
    /* TOKEN_INTEGER TOKEN_INTEGER (with the second negative) is the historical
       subtraction handling — see scanner-parser-inventory Part 8F.
       Peek the next value. */
    scanner_advance();
    if (scan_value.integer >= 0) parse_error_at("Syntax error");
    return v - (-scan_value.integer);
  } else {
    return v;
  }
}

/* FACTOR : TOKEN_INTEGER | '(' EXPRESSION ')' | ID.
   ID resolves to its label's address; forward references
   record a data-uses-symbol entry for later resolution. */

static int parse_sum_of_terms(void); /* forward */
static int parse_factor(void) {
  switch (scanner_peek()) {
    case TOKEN_INTEGER:
      scanner_advance();
      return scan_value.integer;
    case '(': {
      scanner_advance();
      const int v = parse_sum_of_terms();
      expect(')', "Expected ')'");
      return v;
    }
    case TOKEN_IDENTIFIER: {
      scanner_advance();
      char* const symbol_name = (char*)scan_value.pointer;
      label* const l = lookup_label(symbol_name);
      if (!SYMBOL_IS_DEFINED(l)) {
        /* Forward reference.  current_data_location isn't the right address at
           parse time (emission is deferred to emit_ast), so stash the
           label and let emit_ast record the use against the actual data
           PC. */
        if (expression_unresolved_label == nullptr) {
          expression_unresolved_label = l;
        } else {
          /* Only the one label is patched in when it is defined; a second
             one would be dropped, and `b - a` would assemble to b. */
          parse_error_at("Only one label may appear in an expression");
        }
        free(symbol_name);
        return 0;
      }
      const int address = (int)l->address;
      free(symbol_name);
      return address;
    }
    default:
      parse_error_at("Expected expression");
      return 0;
  }
}

/* TRM : FACTOR ( ('*'|'/') FACTOR )* */
static int parse_term(void) {
  const bool label_before = expression_unresolved_label != nullptr;
  int v = parse_factor();
  while (scanner_peek() == '*' || scanner_peek() == '/') {
    const int operator = scanner_advance();
    /* The operator's line: the scanner may read past the newline after r. */
    const int line = line_no;
    const int r = parse_factor();
    /* The label's address is added when it is defined, so it cannot be
       scaled. */
    if (!label_before && expression_unresolved_label != nullptr)
      parse_error_on_line("A label may not be multiplied or divided", line);
    /* The assembler's constant arithmetic wraps at 32 bits, as the machine's
       does; C's signed overflow (and INT_MIN / -1) would be undefined
       behavior.  Division by zero gives 0. */
    if (operator == '*')
      v = (int)((unsigned)v * (unsigned)r);
    else if (r == 0)
      v = 0;
    else if (r == -1)
      v = (int)(0u - (unsigned)v);
    else
      v = v / r;
  }
  return v;
}

/* EXPRESSION : TRM ( ('+'|'-') TRM )* */
static int parse_sum_of_terms(void) {
  int v = parse_term();
  while (scanner_peek() == '+' || scanner_peek() == '-') {
    const int operator = scanner_advance();
    const bool label_before = expression_unresolved_label != nullptr;
    /* The operator's line: the scanner may read past the newline after r. */
    const int line = line_no;
    const int r = parse_term();
    /* The label's address is added when it is defined, never subtracted. */
    if (operator == '-' && !label_before &&
        expression_unresolved_label != nullptr)
      parse_error_on_line(
          "A label may only be added in an expression, not subtracted",
          line);
    if (operator == '+')
      v = (int)((unsigned)v + (unsigned)r);
    else
      v = (int)((unsigned)v - (unsigned)r);
  }
  return v;
}

/* EXPRESSION: like EXPRESSION but with the next-token force-identifier flag.
   Resets expression_unresolved_label so the side-channel only carries the
   symbol of THIS expression, not a leftover from a previous one. */
static int parse_expression(void) {
  scanner_force_identifier();
  expression_unresolved_label = nullptr;
  return parse_sum_of_terms();
}

/* IMM32 : ABS_ADDR | '(' ABS_ADDR ')' '>' '>' TOKEN_INTEGER
        | TOKEN_IDENTIFIER | TOKEN_IDENTIFIER '+' ABS_ADDR | TOKEN_IDENTIFIER
   '-' ABS_ADDR */
static immediate_expression* parse_immediate32(void) {
  scanner_force_identifier();
  /* TOKEN_IDENTIFIER lookahead: maybe followed by + or - */
  if (scanner_peek() == TOKEN_IDENTIFIER) {
    scanner_advance();
    char* const symbol = (char*)scan_value.pointer;
    if (scanner_peek() == '+') {
      scanner_advance();
      const int offset = parse_absolute_address();
      immediate_expression* const r =
          make_immediate_expression(offset, symbol, false);
      /* make_immediate_expression copies sym internally, so free our local. */
      free(symbol);
      return r;
    } else if (scanner_peek() == '-') {
      scanner_advance();
      const int offset = parse_absolute_address();
      immediate_expression* const r =
          make_immediate_expression(-offset, symbol, false);
      free(symbol);
      return r;
    } else {
      immediate_expression* const r =
          make_immediate_expression(0, symbol, false);
      /* make_immediate_expression does not retain `sym`; this frame owns and
       * frees it. */
      free(symbol);
      return r;
    }
  } else if (scanner_peek() == '(') {
    /* '(' ABS_ADDR ')' '>' '>' TOKEN_INTEGER */
    scanner_advance();
    const int v = parse_absolute_address();
    expect(')', "Expected ')'");
    expect('>', "Expected '>'");
    expect('>', "Expected '>'");
    if (scanner_peek() != TOKEN_INTEGER) {
      parse_error_at("Expected integer after '>>'");
      return make_immediate_expression(0, nullptr, false);
    }
    scanner_advance();
    const int shift_amount = scan_value.integer;
    return make_immediate_expression(v >> shift_amount, nullptr, false);
  } else {
    /* ABS_ADDR */
    const int v = parse_absolute_address();
    return make_immediate_expression(v, nullptr, false);
  }
}

/* IMM16, UIMM16 — IMM32 plus range check */
static immediate_expression* parse_immediate16(void) {
  /* The instruction's line: parsing the immediate can scan the newline after
     it, which advances line_no. */
  const int line = line_no;
  immediate_expression* const e = parse_immediate32();
  check_immediate_range(e, IMMEDIATE_MIN, IMMEDIATE_MAX, line);
  return e;
}

static immediate_expression* parse_unsigned_immediate16(void) {
  const int line = line_no; /* as in parse_immediate16 */
  immediate_expression* const e = parse_immediate32();
  check_unsigned_immediate_range(e,
                                 UNSIGNED_IMMEDIATE_MIN,
                                 UNSIGNED_IMMEDIATE_MAX,
                                 line);
  return e;
}

/* LABEL — like ID but produces a PC-relative immediate_expression suitable
   for a branch target.  Matches exactly:
   the initial offset is `-current_text_location()`, which gets
   overwritten with `-pc` in resolve_a_label_subtract at fix-up
   time, encoding the (target - branch_pc) displacement that
   MIPS branches require. */
static immediate_expression* parse_label(void) {
  if (scanner_peek() != TOKEN_IDENTIFIER) {
    parse_error_at("Expected label");
    return make_immediate_expression(0, nullptr, true);
  }
  scanner_advance();
  char* const symbol = (char*)scan_value.pointer;
  immediate_expression* const r =
      make_immediate_expression(-(int)current_text_location(), symbol, true);
  /* make_immediate_expression looks `sym` up into a label* and does not retain
     the string, so this frame owns it and must free it. */
  free(symbol);
  return r;
}

/* ADDR — the 9-alternative address production.  This is where
   the 25 shift-reduce conflicts collapse into one explicit
   lookahead. */
static address_expression* parse_address(void) {
  scanner_force_identifier();

  switch (scanner_peek()) {
    case '(': {
      /* '(' REGISTER ')' */
      scanner_advance();
      const int register_number = parse_register();
      expect(')', "Expected ')' after register");
      return make_address_expression(0, nullptr, register_number);
    }

    case TOKEN_INTEGER: {
      /* ABS_ADDR [ '(' REGISTER ')' ] */
      const int immediate = parse_absolute_address();
      if (scanner_peek() == '+' && scanner_peek2() == TOKEN_IDENTIFIER) {
        /* ABS_ADDR '+' ID.  Never taken: parse_absolute_address takes a
           '+' that follows the integer and reports "Expected integer
           after '+'", so `4+table` is a parse error (the harness case
           value_plus_label). */
        scanner_advance(); /* + */
        scanner_force_identifier();
        scanner_advance();
        char* const symbol = (char*)scan_value.pointer;
        address_expression* const r =
            make_address_expression(immediate, symbol, 0);
        /* make_address_expression does not retain `sym` (see instruction.c);
           free it, matching the TOKEN_IDENTIFIER path below. */
        free(symbol);
        return r;
      } else if (scanner_peek() == '(') {
        scanner_advance();
        const int register_number = parse_register();
        expect(')', "Expected ')'");
        return make_address_expression(immediate, nullptr, register_number);
      } else {
        return make_address_expression(immediate, nullptr, 0);
      }
    }

    case TOKEN_IDENTIFIER: {
      /* TOKEN_IDENTIFIER [ '+' ABS_ADDR | '-' ABS_ADDR ] [ '(' REGISTER ')' ]
       */
      scanner_advance();
      char* const symbol = (char*)scan_value.pointer;
      int offset = 0;
      if (scanner_peek() == '+') {
        scanner_advance();
        offset = parse_absolute_address();
      } else if (scanner_peek() == '-') {
        scanner_advance();
        offset = -parse_absolute_address();
      } else {
        /* No offset: off stays 0. */
      }
      int register_number = 0;
      if (scanner_peek() == '(') {
        scanner_advance();
        register_number = parse_register();
        expect(')', "Expected ')'");
      }
      address_expression* const r =
          make_address_expression(offset, symbol, register_number);
      free(symbol);
      return r;
    }

    default:
      parse_error_at("Expected address");
      return make_address_expression(0, nullptr, 0);
  }
}

/* ---------------- instruction parsers ---------------- */

/* Return true if `op` is a BINARYI_OPS opcode (has both reg-reg
   and reg-imm forms — add, addu, and, or, xor, slt, sltu).
   */
static bool opcode_has_immediate_form(int opcode) {
  switch (opcode) {
    case TOKEN_ADD_OPCODE:
    case TOKEN_ADDU_OPCODE:
    case TOKEN_AND_OPCODE:
    case TOKEN_OR_OPCODE:
    case TOKEN_XOR_OPCODE:
    case TOKEN_SLT_OPCODE:
    case TOKEN_SLTU_OPCODE:
      return true;
    default:
      return false;
  }
}

/* DESTINATION_REGISTER_SOURCE_REGISTER_TARGET_REGISTER_INSTRUCTION: <op> DEST,
SRC1, SRC2.  For BINARYI_OPS opcodes, also accepts <op> DEST, SRC1, IMMEDIATE
and <op> DEST, IMMEDIATE (see SUB_OPS (sub, subu) similarly accept an immediate,
converted to addi/addiu with a negated value
*/

static void parse_r3(int opcode) {
  const int destination_register = parse_register();
  if (opcode == TOKEN_CLO_OPCODE || opcode == TOKEN_CLZ_OPCODE) {
    /* COUNT_LEADING_OPS DEST SRC1 — RT must equal RD.
     */
    const int source_register = parse_register();
    emit_r(opcode, destination_register, source_register, destination_register);
    return;
  } else if (opcode == TOKEN_MUL_OPCODE) {
    /* MULT_OPS3 DEST SRC1 (SRC2|IMMEDIATE).  3-reg or 3-with-imm. Imm form uses
     * $at + ori. */
    const int source_register = parse_register();
    if (scanner_peek() == TOKEN_REGISTER) {
      const int target_register = parse_register();
      emit_r(opcode, destination_register, source_register, target_register);
    } else {
      immediate_expression* const immediate = parse_immediate32();
      emit_i_free(TOKEN_ORI_OPCODE, 1, 0, immediate);
      emit_r(opcode, destination_register, source_register, 1);
    }
    return;
  } else if (opcode == TOKEN_SUB_OPCODE || opcode == TOKEN_SUBU_OPCODE) {
    /* SUB_OPS: 3-reg, 3-with-imm, or 2-with-imm.  Convert imm
       form to addi/addiu with negated value. */
    if (scanner_peek() != TOKEN_REGISTER) {
      immediate_expression* const immediate = parse_immediate32();
      const int value = evaluate_immediate_expression(immediate);
      emit_i(
          opcode == TOKEN_SUB_OPCODE ? TOKEN_ADDI_OPCODE : TOKEN_ADDIU_OPCODE,
          destination_register,
          destination_register,
          make_immediate_expression(-value, nullptr, false));
      free(immediate);
      return;
    }
    const int source_register = parse_register();
    if (scanner_peek() == TOKEN_REGISTER) {
      const int target_register = parse_register();
      emit_r(opcode, destination_register, source_register, target_register);
    } else {
      immediate_expression* const immediate = parse_immediate32();
      const int value = evaluate_immediate_expression(immediate);
      emit_i(
          opcode == TOKEN_SUB_OPCODE ? TOKEN_ADDI_OPCODE : TOKEN_ADDIU_OPCODE,
          destination_register,
          source_register,
          make_immediate_expression(-value, nullptr, false));
      free(immediate);
    }
    return;
  } else if (opcode_has_immediate_form(opcode)) {
    /* Two-operand form: <op> DEST, IMMEDIATE */
    if (scanner_peek() != TOKEN_REGISTER) {
      immediate_expression* const immediate = parse_immediate32();
      emit_i_free(opcode_to_immediate_opcode(opcode),
                  destination_register,
                  destination_register,
                  immediate);
      return;
    }
    const int source_register = parse_register();
    /* Three-operand form: <op> DEST, SRC1, SRC2 (reg) or
       <op> DEST, SRC1, IMMEDIATE (immediate) */
    if (scanner_peek() == TOKEN_REGISTER) {
      const int target_register = parse_register();
      emit_r(opcode, destination_register, source_register, target_register);
    } else {
      immediate_expression* const immediate = parse_immediate32();
      emit_i_free(opcode_to_immediate_opcode(opcode),
                  destination_register,
                  source_register,
                  immediate);
    }
    return;
  } else {
    /* Plain R3 (no immediate form): three registers */
    const int source_register = parse_register();
    const int target_register = parse_register();
    emit_r(opcode, destination_register, source_register, target_register);
  }
}

/* DESTINATION_REGISTER_TARGET_REGISTER_SHIFT_AMOUNT_INSTRUCTION: <op> DEST,
   SRC1, SHIFT_AMOUNT (immediate 0..31). ssnop is a special no-operand case
   emitting `sll $0, $0, 1`. */
static void parse_two_registers_shift_amount(int opcode) {
  if (opcode == TOKEN_SSNOP_OPCODE) {
    emit_r_shift(TOKEN_SLL_OPCODE, 0, 0, 1);
    return;
  }
  const int destination_register = parse_register();
  const int source_register =
      parse_register(); /* this is rt in MIPS shift encoding */
  if (scanner_peek() != TOKEN_INTEGER) {
    parse_error_at("Expected integer shift amount");
    return;
  }
  scanner_advance();
  const int shift_amount = scan_value.integer;
  emit_r_shift(opcode, destination_register, source_register, shift_amount);
}

/* SOURCE_REGISTER_INSTRUCTION: <op> SRC1 (jr) */
static void parse_r1s(int opcode) {
  const int source_register = parse_register();
  emit_r(opcode, 0, source_register, 0);
}

/* TARGET_REGISTER_SOURCE_REGISTER_IMMEDIATE_INSTRUCTION: <op> DEST, SRC1, IMM16
   Also accepts the 2-operand shorthand `<op> DEST, IMM16` for
   andi/ori/xori where the missing SRC1 defaults to DEST — exception handlers
   use `ori $k0, 0x1`. */
static void parse_i2(int opcode) {
  const int target_register = parse_register();
  const int source_register =
      scanner_peek() == TOKEN_REGISTER ? parse_register() : target_register;
  /* andi/ori/xori take unsigned; addi/addiu/slti signed.  The
     range check happens inside parse_immediate16/parse_unsigned_immediate16. */
  immediate_expression* const immediate =
      (opcode == TOKEN_ANDI_OPCODE || opcode == TOKEN_ORI_OPCODE ||
       opcode == TOKEN_XORI_OPCODE)
          ? parse_unsigned_immediate16()
          : parse_immediate16();
  emit_i_free(opcode, target_register, source_register, immediate);
}

/* TARGET_REGISTER_IMMEDIATE_INSTRUCTION: <op> DEST, UIMM16 (lui) */
static void parse_i1t(int opcode) {
  const int target_register = parse_register();
  immediate_expression* const immediate = parse_unsigned_immediate16();
  emit_i_free(opcode, target_register, 0, immediate);
}

/* TARGET_REGISTER_ADDRESS_INSTRUCTION: <op> DEST, ADDRESS — loads and stores */
static void parse_i2a(int opcode) {
  const int target_register = parse_register();
  address_expression* const address = parse_address();
  emit_i(opcode,
         target_register,
         address_expression_register(address),
         address_expression_immediate(address));
  /* Bison frees the address_expression's inner imm + the address_expression; do
     the same.  spim runtime exposes free_imm_expr but not free_addr_expr — see
     instruction.h.  Use free() since that's what */
  free(address_expression_immediate(address));
  free(address);
}

/* BRANCH_SOURCE_REGISTER_TARGET_REGISTER_LABEL_INSTRUCTION: <op> SRC1, SRC2,
   LABEL (beq, bne) — reg/reg form. Also <op> SRC1, IMMEDIATE, LABEL — reg/imm
   form which uses $at + ori to materialize the immediate, then beq/bne. */
static void parse_b2(int opcode) {
  const int source1 = parse_register();
  if (scanner_peek() == TOKEN_REGISTER) {
    const int source2 = parse_register();
    immediate_expression* const target = parse_label();
    emit_i_free(opcode, source2, source1, target);
  } else {
    /* Immediate form */
    immediate_expression* const immediate = parse_immediate32();
    immediate_expression* const target = parse_label();
    if (is_zero_immediate(immediate)) {
      /* Special case: comparing against literal 0 → use $0 directly */
      emit_i(opcode, source1, 0, target);
    } else {
      /* Use $at: ori $at, $0, imm; <op> src1, $at, target */
      emit_i(TOKEN_ORI_OPCODE, 1, 0, immediate);
      emit_i(opcode, source1, 1, target);
    }
    free(immediate);
    free(target);
  }
}

/* BRANCH_SOURCE_REGISTER_LABEL_INSTRUCTION: <op> SRC1, LABEL (bgez, bltz, etc.)
 */
static void parse_b1(int opcode) {
  const int source_register = parse_register();
  immediate_expression* const target = parse_label();
  emit_i_free(opcode, 0, source_register, target);
}

/* J_TYPE_INSTRUCTION: <op> LABEL  OR  <op> SRC1 (j/jal/jr/jalr), and
   DESTINATION_REGISTER_SOURCE_REGISTER_INSTRUCTION's jalr and jalr.hb.  With a
   label argument we emit j_type with the right absolute-jump opcode; with a
   register argument we emit r_type with the indirect-jump opcode.  jalr.hb
   keeps its own opcode (jalr with the hazard-barrier bit) and takes registers
   only.  cop2 shares J_TYPE_INSTRUCTION but spim has no coprocessor 2, so it is
   an error. */
static void parse_j(int opcode) {
  if (opcode == TOKEN_COP2_OPCODE) {
    parse_error_at("cop2 is not supported: spim has no coprocessor 2");
  } else if (scanner_peek() == TOKEN_REGISTER) {
    /* J_OPS SRC1  or  J_OPS DEST SRC1 — register-indirect jump. */
    const int r1 = parse_register();
    if (scanner_peek() == TOKEN_REGISTER) {
      /* DEST SRC1 form */
      const int r2 = parse_register();
      switch (opcode) {
        case TOKEN_J_OPCODE:
        case TOKEN_JR_OPCODE:
          emit_r(TOKEN_JR_OPCODE, 0, r2, 0);
          break;
        case TOKEN_JAL_OPCODE:
        case TOKEN_JALR_OPCODE:
          emit_r(TOKEN_JALR_OPCODE, r1, r2, 0);
          break;
        case TOKEN_JALR_HB_OPCODE:
          emit_r(TOKEN_JALR_HB_OPCODE, r1, r2, 0);
          break;
        default:
          /* Never reached: parse_assembly_code sends only J_TYPE_INSTRUCTION
             and DESTINATION_REGISTER_SOURCE_REGISTER_INSTRUCTION opcodes here,
             and cop2 is handled above. */
          fatal_error("internal error: parse_j: unexpected opcode %d\n",
                      opcode);
      }
    } else {
      /* SRC1-only form */
      switch (opcode) {
        case TOKEN_J_OPCODE:
        case TOKEN_JR_OPCODE:
          emit_r(TOKEN_JR_OPCODE, 0, r1, 0);
          break;
        case TOKEN_JAL_OPCODE:
        case TOKEN_JALR_OPCODE:
          emit_r(TOKEN_JALR_OPCODE, 31, r1, 0);
          break;
        case TOKEN_JALR_HB_OPCODE:
          emit_r(TOKEN_JALR_HB_OPCODE, 31, r1, 0);
          break;
        default:
          /* Never reached: as in the DEST SRC1 form above. */
          fatal_error("internal error: parse_j: unexpected opcode %d\n",
                      opcode);
      }
    }
  } else if (opcode == TOKEN_JALR_HB_OPCODE) {
    parse_error_at("jalr.hb needs a register operand");
  } else {
    /* J_OPS LABEL — absolute-target jump */
    immediate_expression* const target = parse_label();
    switch (opcode) {
      case TOKEN_J_OPCODE:
      case TOKEN_JR_OPCODE:
        emit_j(TOKEN_J_OPCODE, target);
        break;
      case TOKEN_JAL_OPCODE:
      case TOKEN_JALR_OPCODE:
        emit_j(TOKEN_JAL_OPCODE, target);
        break;
      default:
        /* Never reached: jalr.hb and cop2 are handled above. */
        fatal_error("internal error: parse_j: unexpected opcode %d\n", opcode);
    }
    free(target);
  }
}

/* NO_ARGUMENT_TYPE_INSTRUCTION: <op>  (syscall) or <op> IMMEDIATE (break N,
   sync N). See. */
static void parse_no_argument(int opcode) {
  if (scanner_peek() == TOKEN_INTEGER) {
    /* break N or sync N — encode the int in the rd slot.
       Bison: emit_r(op, $2.i, 0, 0). */
    scanner_advance();
    const int n = scan_value.integer;
    if (opcode == TOKEN_BREAK_OPCODE && n == 1) {
      parse_error_at("Breakpoint 1 is reserved for debugger");
    }
    emit_r(opcode, n, 0, 0);
  } else {
    emit_r(opcode, 0, 0, 0);
  }
}

/* ---------------- directive parsers ---------------- */

static void parse_directive_data(bool kernel) {
  bool has_address = false;
  memory_address address = 0;
  if (scanner_peek() == TOKEN_INTEGER) {
    scanner_advance();
    has_address = true;
    address = (memory_address)scan_value.integer;
  }
  emit_directive_segment(kernel ? AST_DIRECTIVE_KDATA : AST_DIRECTIVE_DATA,
                         has_address,
                         address);
}

static void parse_directive_text(bool kernel) {
  bool has_address = false;
  memory_address address = 0;
  if (scanner_peek() == TOKEN_INTEGER) {
    scanner_advance();
    has_address = true;
    address = (memory_address)scan_value.integer;
  }
  emit_directive_segment(kernel ? AST_DIRECTIVE_KTEXT : AST_DIRECTIVE_TEXT,
                         has_address,
                         address);
}

static void parse_directive_globl(void) {
  scanner_force_identifier();
  if (scanner_peek() != TOKEN_IDENTIFIER) {
    parse_error_at("Expected identifier after .globl");
    return;
  }
  scanner_advance();
  char* const symbol = (char*)scan_value.pointer;
  emit_directive_globl(symbol);
  free(symbol);
}

static void parse_directive_align(void) {
  const int line = line_no; /* the expression can consume the newline */
  const int v = parse_expression();
  if (v < 0 || v > 31) {
    /* align_data/align_text shift a 32-bit mask by v. */
    parse_error_on_line("Alignment out of range (0 .. 31)", line);
    return;
  }
  if (v == 0) auto_align = false; /* mirror data.c's flag */
  emit_directive_align(v);
}

static void parse_directive_extern(void) {
  scanner_force_identifier();
  if (scanner_peek() != TOKEN_IDENTIFIER) {
    parse_error_at("Expected ID");
    return;
  }
  scanner_advance();
  char* const symbol = (char*)scan_value.pointer;
  const int size = parse_expression();
  emit_directive_extern(symbol, size);
  free(symbol);
}

static void parse_directive_comm(void) {
  scanner_force_identifier();
  if (scanner_peek() != TOKEN_IDENTIFIER) {
    parse_error_at("Expected ID");
    return;
  }
  scanner_advance();
  char* const symbol = (char*)scan_value.pointer;
  const int size = parse_expression();
  emit_directive_comm(symbol, size);
  free(symbol);
}

static void parse_directive_space(void) {
  const int v = parse_expression();
  if (text_directive) {
    parse_error_at("Can't put data in text segment");
    return;
  }
  emit_directive_space(v);
}

/* EXPR_LST: collect each expression value into the AST data
   accumulator; data_integer_finalize builds the AST node. */
static void parse_expression_list(void) {
  while (true) {
    const int errors_before = parse_errors_seen;
    const int v = parse_expression();
    if (parse_errors_seen != errors_before) {
      /* parse_expression reports a token it cannot use without consuming
         it; skip the rest of the line instead of asking again forever. */
      sync_to_newline();
      break;
    }
    data_integer_push(v);
    /* commas are skipped by the scanner; same with whitespace */
    if (scanner_peek() == TOKEN_NEWLINE || scanner_peek() == TOKEN_EOF) break;
    /* Otherwise continue to next expression */
  }
  data_integer_finalize();
}

/* Pre-fix any labels currently on this_line_labels to the
   address they'll occupy AFTER `set_data_alignment(N)` aligns
   the data PC.  `align_data` calls `fix_current_label_address` to align
   `this_line_labels`; we maintain our own and pre-fix here. Respects the same
   auto-align gate that data.c uses. */
static void align_labels_to(int alignment) {
  if (!data_directive || !auto_align || this_line_labels == nullptr) return;
  const memory_address current = current_data_location();
  const memory_address aligned =
      (current + (1u << alignment) - 1) & (~0u << alignment);
  fix_current_label_address(aligned);
}

/* FP_EXPR_LST: consume TOKEN_FLOATING_POINT tokens, collecting into the AST
   data accumulator; data_floating_point_finalize builds the AST node. */
static void parse_floating_point_expression_list(void) {
  while (true) {
    if (scanner_peek() != TOKEN_FLOATING_POINT) {
      parse_error_at("Expected floating-point literal");
      return;
    }
    scanner_advance();
    double* const value = (double*)scan_value.pointer;
    data_floating_point_push(*value);
    if (scanner_peek() == TOKEN_NEWLINE || scanner_peek() == TOKEN_EOF) break;
  }
  data_floating_point_finalize();
}

static void parse_directive_float(void) {
  align_labels_to(2);
  if (data_directive) set_data_alignment(2);
  data_floating_point_begin(AST_DATA_FLOAT);
  parse_floating_point_expression_list();
}

static void parse_directive_double(void) {
  align_labels_to(3);
  if (data_directive) set_data_alignment(3);
  data_floating_point_begin(AST_DATA_DOUBLE);
  parse_floating_point_expression_list();
}

static void parse_directive_word(void) {
  align_labels_to(2);
  if (data_directive) set_data_alignment(2);
  data_integer_begin(AST_DATA_WORD);
  parse_expression_list();
}
static void parse_directive_half(void) {
  align_labels_to(1);
  if (data_directive) set_data_alignment(1);
  data_integer_begin(AST_DATA_HALF);
  parse_expression_list();
}
static void parse_directive_byte(void) {
  data_integer_begin(AST_DATA_BYTE);
  parse_expression_list();
}

/* STR_LST: emit each string via store_string */
static void parse_string_list(void) {
  while (true) {
    if (scanner_peek() != TOKEN_STRING) {
      parse_error_at("Expected string literal");
      return;
    }
    scanner_advance();
    char* const s = (char*)scan_value.pointer;
    if (text_directive) {
      parse_error_at("Can't put data in text segment");
    } else {
      emit_data_string(s, (int)strlen(s), null_term);
    }
    free(s);
    if (scanner_peek() == TOKEN_NEWLINE || scanner_peek() == TOKEN_EOF) break;
  }
}

static void parse_directive_ascii(void) {
  null_term = false;
  parse_string_list();
}
static void parse_directive_asciiz(void) {
  null_term = true;
  parse_string_list();
}

/* ---------------- top-level dispatch ---------------- */

/* Look up an opcode token's operand-shape type tag, in opcode_table
   (opcode-tables.h), which holds {name, token, opcode_type} sorted by token.

   Returns -1 when `op` isn't in the table.  Caller switches treat the
   missing case via `default:` (parse_error_at).  Return type is `int`
   so the -1 sentinel is representable; case labels in the caller's
   switch compare against the typed `opcode_type` enumerators via the
   usual int/enum conversions. */
static int find_opcode_type(int opcode) {
  const name_value_value* const entry =
      map_integer_to_name_value_value(opcode_table, OPCODE_COUNT, opcode);
  return entry ? entry->value2 : -1;
}

/* Pseudo-op dispatcher.  Handled separately from the TYPE
   switch because pseudo-ops share TYPE=PSEUDO_OP but have
   different operand shapes. */
/* Pseudo-op expander.  Each pseudo-op expands into one or more real
   instructions via the emit_* dispatch helpers.  In AST mode this
   function wraps the expansion in an AST_PSEUDO node so the listing
   and -show-expansion output keep the structural pseudo→expansion
   relationship.  do_parse_pseudo holds the per-op switch — the
   outer parse_pseudo handles the wrapping. */
static void do_parse_pseudo(int opcode);

static void parse_pseudo(int opcode) {
  const int saved_line = line_no;
  ast_node* pseudo_node = ast_make_pseudo(opcode_token_name(opcode));
  pseudo_node->source_line = saved_line;
  ast_node* const saved_pseudo = current_pseudo;
  current_pseudo = pseudo_node;

  do_parse_pseudo(opcode);

  /* The expansion is the pseudo-op's line, even when its last operand
     read on to the newline before a child was built. */
  current_pseudo = saved_pseudo;
  ast_append(pseudo_node);
  for (ast_node* c = pseudo_node->payload.pseudo.child; c != nullptr;
       c = c->next) {
    c->source_line = saved_line;
    c->column_begin = pseudo_node->column_begin;
    c->column_end = pseudo_node->column_end;
  }
}

static void do_parse_pseudo(int opcode) {
  switch (opcode) {
    case TOKEN_LI_PSEUDO_OP: {
      /* li DEST, IMM32  →  ori DEST, $0, imm */
      const int target_register = parse_register();
      immediate_expression* const immediate = parse_immediate32();
      emit_i_free(TOKEN_ORI_OPCODE, target_register, 0, immediate);
      break;
    }
    case TOKEN_MOVE_PSEUDO_OP: {
      /* move DEST, SRC1  →  addu DEST, $0, SRC1 */
      const int destination_register = parse_register();
      const int source_register = parse_register();
      emit_r(TOKEN_ADDU_OPCODE, destination_register, 0, source_register);
      break;
    }
    case TOKEN_NEG_PSEUDO_OP: {
      /* neg DEST, SRC1  →  sub DEST, $0, SRC1 */
      const int destination_register = parse_register();
      const int source_register = parse_register();
      emit_r(TOKEN_SUB_OPCODE, destination_register, 0, source_register);
      break;
    }
    case TOKEN_NEGU_PSEUDO_OP: {
      /* negu DEST, SRC1  →  subu DEST, $0, SRC1 */
      const int destination_register = parse_register();
      const int source_register = parse_register();
      emit_r(TOKEN_SUBU_OPCODE, destination_register, 0, source_register);
      break;
    }
    case TOKEN_NOT_PSEUDO_OP: {
      /* not DEST, SRC1  →  nor DEST, SRC1, $0 */
      const int destination_register = parse_register();
      const int source_register = parse_register();
      emit_r(TOKEN_NOR_OPCODE, destination_register, source_register, 0);
      break;
    }
    case TOKEN_ROR_PSEUDO_OP:
    case TOKEN_ROL_PSEUDO_OP: {
      /* Rotate right / left.  Two forms:
           DEST SRC1 SRC2   — register rotate
           DEST SRC1 IMMEDIATE    — constant rotate */
      const int destination_register = parse_register();
      const int source_register = parse_register();
      if (scanner_peek() == TOKEN_REGISTER) {
        const int target_register = parse_register();
        /* ROR: subu $at,$0,rt; sllv $at,$at,rs; srlv rd,rt,rs; or rd,rd,$at
           ROL: subu $at,$0,rt; srlv $at,$at,rs; sllv rd,rt,rs; or rd,rd,$at */
        emit_r(TOKEN_SUBU_OPCODE, 1, 0, target_register);
        if (opcode == TOKEN_ROR_PSEUDO_OP) {
          emit_r(TOKEN_SLLV_OPCODE, 1, 1, source_register);
          emit_r(TOKEN_SRLV_OPCODE,
                 destination_register,
                 target_register,
                 source_register);
        } else {
          emit_r(TOKEN_SRLV_OPCODE, 1, 1, source_register);
          emit_r(TOKEN_SLLV_OPCODE,
                 destination_register,
                 target_register,
                 source_register);
        }
        emit_r(TOKEN_OR_OPCODE, destination_register, destination_register, 1);
      } else {
        const int line = line_no; /* as in parse_immediate16 */
        immediate_expression* const immediate = parse_immediate32();
        const int distance = evaluate_immediate_expression(immediate);
        check_immediate_range(immediate, 0, 31, line);
        if (opcode == TOKEN_ROR_PSEUDO_OP) {
          emit_r_shift(TOKEN_SLL_OPCODE, 1, source_register, -distance);
          emit_r_shift(TOKEN_SRL_OPCODE,
                       destination_register,
                       source_register,
                       distance);
        } else {
          emit_r_shift(TOKEN_SRL_OPCODE, 1, source_register, -distance);
          emit_r_shift(TOKEN_SLL_OPCODE,
                       destination_register,
                       source_register,
                       distance);
        }
        emit_r(TOKEN_OR_OPCODE, destination_register, destination_register, 1);
        free(immediate);
      }
      break;
    }
    case TOKEN_SLE_PSEUDO_OP:
    case TOKEN_SLEU_PSEUDO_OP:
    case TOKEN_SGT_PSEUDO_OP:
    case TOKEN_SGTU_PSEUDO_OP:
    case TOKEN_SGE_PSEUDO_OP:
    case TOKEN_SGEU_PSEUDO_OP:
    case TOKEN_SEQ_PSEUDO_OP:
    case TOKEN_SNE_PSEUDO_OP: {
      /* SET_*_POPS: DEST SRC1 (SRC2|IMM32).. IMMEDIATE form uses $at + ori when
       * imm
       * != 0. */
      const int destination_register = parse_register();
      const int source_register = parse_register();
      int target_register;
      if (scanner_peek() == TOKEN_REGISTER) {
        target_register = parse_register();
      } else {
        immediate_expression* const immediate = parse_immediate32();
        if (!is_zero_immediate(immediate)) {
          emit_i(TOKEN_ORI_OPCODE, 1, 0, immediate);
          target_register = 1;
        } else {
          target_register = 0;
        }
        free(immediate);
      }
      switch (opcode) {
        case TOKEN_SLE_PSEUDO_OP:
        case TOKEN_SLEU_PSEUDO_OP:
          set_less_or_equal_instruction(opcode,
                                        destination_register,
                                        source_register,
                                        target_register);
          break;
        case TOKEN_SGT_PSEUDO_OP:
        case TOKEN_SGTU_PSEUDO_OP:
          set_greater_than_instruction(opcode,
                                       destination_register,
                                       source_register,
                                       target_register);
          break;
        case TOKEN_SGE_PSEUDO_OP:
        case TOKEN_SGEU_PSEUDO_OP:
          set_greater_or_equal_instruction(opcode,
                                           destination_register,
                                           source_register,
                                           target_register);
          break;
        case TOKEN_SEQ_PSEUDO_OP:
        case TOKEN_SNE_PSEUDO_OP:
          set_equal_instruction(opcode,
                                destination_register,
                                source_register,
                                target_register);
          break;
        default:
          /* Never reached: the enclosing case admits only the eight
           * set-on-compare pseudo-ops listed above. */
          fatal_error(
              "internal error: do_parse_pseudo: not a set-on-compare "
              "pseudo-op: %d\n",
              opcode);
      }
      break;
    }
    case TOKEN_ABS_PSEUDO_OP: {
      /* abs DEST, SRC1: if DEST != SRC1,
         first move; then bgez SRC1 +3; nop; sub DEST, $0, SRC1. */
      const int destination_register = parse_register();
      const int source_register = parse_register();
      if (destination_register != source_register) {
        emit_r(TOKEN_ADDU_OPCODE, destination_register, 0, source_register);
      }
      emit_i_free(TOKEN_BGEZ_OPCODE, 0, source_register, branch_offset(3));
      nop_instruction();
      emit_r(TOKEN_SUB_OPCODE, destination_register, 0, source_register);
      break;
    }
    case TOKEN_NOP_PSEUDO_OP: {
      nop_instruction();
      break;
    }
    case TOKEN_REM_PSEUDO_OP:
    case TOKEN_REMU_PSEUDO_OP: {
      /* rem/remu — DIV_POPS pseudo, 3-operand form only.
       */
      const int destination_register = parse_register();
      const int source_register = parse_register();
      if (scanner_peek() == TOKEN_REGISTER) {
        const int target_register = parse_register();
        divide_instruction(opcode,
                           destination_register,
                           source_register,
                           target_register,
                           0);
      } else {
        immediate_expression* const immediate = parse_immediate32();
        if (is_zero_immediate(immediate)) {
          parse_error_at("Divide by zero");
        } else {
          emit_i_free(TOKEN_ORI_OPCODE, 1, 0, immediate);
          divide_instruction(opcode,
                             destination_register,
                             source_register,
                             1,
                             1);
        }
      }
      break;
    }
    case TOKEN_MULO_PSEUDO_OP:
    case TOKEN_MULOU_PSEUDO_OP: {
      /* mulo/mulou — MUL_POPS, 3-operand form.. */
      const int destination_register = parse_register();
      const int source_register = parse_register();
      if (scanner_peek() == TOKEN_REGISTER) {
        const int target_register = parse_register();
        multiply_instruction(opcode,
                             destination_register,
                             source_register,
                             target_register);
      } else {
        immediate_expression* const immediate = parse_immediate32();
        if (is_zero_immediate(immediate)) {
          /* Optimize: n * 0 == 0 */
          emit_i_free(TOKEN_ORI_OPCODE, destination_register, 0, immediate);
        } else {
          emit_i_free(TOKEN_ORI_OPCODE, 1, 0, immediate);
          multiply_instruction(opcode,
                               destination_register,
                               source_register,
                               1);
        }
      }
      break;
    }
    case TOKEN_MFC1_D_PSEUDO_OP: {
      /* mfc1.d REG COP_REG  →  two mfc1 instructions
       */
      const int line = line_no; /* the last operand can consume the newline */
      const int register_number = parse_register();
      const int coprocessor_register =
          scanner_peek() == TOKEN_FLOATING_POINT_REGISTER
              ? parse_floating_point_register()
              : parse_register();
      if (register_number == 31 || coprocessor_register == 31) {
        /* the pair's second register would be 32, past the register file */
        parse_error_on_line("Register pair starts at the last register (31)",
                            line);
        break;
      }
      emit_floating_point_r(TOKEN_MFC1_OPCODE,
                            0,
                            coprocessor_register,
                            register_number);
      emit_floating_point_r(TOKEN_MFC1_OPCODE,
                            0,
                            coprocessor_register + 1,
                            register_number + 1);
      break;
    }
    case TOKEN_MTC1_D_PSEUDO_OP: {
      /* mtc1.d REG COP_REG  →  two mtc1 instructions
       */
      const int line = line_no; /* the last operand can consume the newline */
      const int register_number = parse_register();
      const int coprocessor_register =
          scanner_peek() == TOKEN_FLOATING_POINT_REGISTER
              ? parse_floating_point_register()
              : parse_register();
      if (register_number == 31 || coprocessor_register == 31) {
        /* the pair's second register would be 32, past the register file */
        parse_error_on_line("Register pair starts at the last register (31)",
                            line);
        break;
      }
      emit_floating_point_r(TOKEN_MTC1_OPCODE,
                            0,
                            coprocessor_register,
                            register_number);
      emit_floating_point_r(TOKEN_MTC1_OPCODE,
                            0,
                            coprocessor_register + 1,
                            register_number + 1);
      break;
    }
    case TOKEN_LI_D_PSEUDO_OP: {
      /* li.d F_DEST <TOKEN_FLOATING_POINT>  →  load double-precision constant
         via two mtc1. */
      const int floating_point_destination = parse_floating_point_register();
      if (scanner_peek() != TOKEN_FLOATING_POINT) {
        parse_error_at("Expected FP literal");
        break;
      }
      scanner_advance();
      int32_t words[2]; /* the double's two words, in host order */
      memcpy(words, scan_value.pointer, sizeof words);
      /* emit_i_free (not emit_i): the constant_immediate_expression node is
         allocated inline with no other owner, so transfer it to be freed. */
      emit_i_free(TOKEN_ORI_OPCODE,
                  1,
                  0,
                  constant_immediate_expression(words[0]));
      emit_floating_point_r(TOKEN_MTC1_OPCODE,
                            0,
                            floating_point_destination,
                            1);
      emit_i_free(TOKEN_ORI_OPCODE,
                  1,
                  0,
                  constant_immediate_expression(words[1]));
      emit_floating_point_r(TOKEN_MTC1_OPCODE,
                            0,
                            floating_point_destination + 1,
                            1);
      break;
    }
    case TOKEN_LI_S_PSEUDO_OP: {
      /* li.s F_DEST <TOKEN_FLOATING_POINT>  →  single-precision const via one
       * mtc1
       */
      const int floating_point_destination = parse_floating_point_register();
      if (scanner_peek() != TOKEN_FLOATING_POINT) {
        parse_error_at("Expected FP literal");
        break;
      }
      scanner_advance();
      float float_value = (float)*((double*)scan_value.pointer);
      int32_t bits; /* the float's bit pattern, not its value */
      memcpy(&bits, &float_value, sizeof bits);
      /* emit_i_free: inline constant_immediate_expression node has no other
       * owner. */
      emit_i_free(TOKEN_ORI_OPCODE, 1, 0, constant_immediate_expression(bits));
      emit_floating_point_r(TOKEN_MTC1_OPCODE,
                            0,
                            floating_point_destination,
                            1);
      break;
    }
    case TOKEN_L_D_PSEUDO_OP: {
      /* l.d F_DEST ADDRESS  →  ldc1. */
      const int floating_point_addend = parse_floating_point_register();
      address_expression* const address = parse_address();
      emit_i(TOKEN_LDC1_OPCODE,
             floating_point_addend,
             address_expression_register(address),
             address_expression_immediate(address));
      free(address_expression_immediate(address));
      free(address);
      break;
    }
    case TOKEN_L_S_PSEUDO_OP: {
      /* l.s F_DEST ADDRESS  →  lwc1. */
      const int floating_point_addend = parse_floating_point_register();
      address_expression* const address = parse_address();
      emit_i(TOKEN_LWC1_OPCODE,
             floating_point_addend,
             address_expression_register(address),
             address_expression_immediate(address));
      free(address_expression_immediate(address));
      free(address);
      break;
    }
    case TOKEN_S_D_PSEUDO_OP: {
      /* s.d F_SRC1 ADDRESS  →  sdc1. */
      const int floating_point_addend = parse_floating_point_register();
      address_expression* const address = parse_address();
      emit_i(TOKEN_SDC1_OPCODE,
             floating_point_addend,
             address_expression_register(address),
             address_expression_immediate(address));
      free(address_expression_immediate(address));
      free(address);
      break;
    }
    case TOKEN_S_S_PSEUDO_OP: {
      /* s.s F_SRC1 ADDRESS  →  swc1. */
      const int floating_point_addend = parse_floating_point_register();
      address_expression* const address = parse_address();
      emit_i(TOKEN_SWC1_OPCODE,
             floating_point_addend,
             address_expression_register(address),
             address_expression_immediate(address));
      free(address_expression_immediate(address));
      free(address);
      break;
    }
    case TOKEN_LD_PSEUDO_OP: {
      /* ld DEST ADDRESS  — load doubleword pseudo, expands to
         two lw instructions */
      const int line = line_no; /* the address can consume the newline */
      const int target_register = parse_register();
      address_expression* const address = parse_address();
      if (target_register == 31) {
        /* the pair's second register would be 32, past the register file */
        parse_error_on_line("Register pair starts at the last register (31)",
                            line);
        free(address_expression_immediate(address));
        free(address);
        break;
      }
      emit_i(TOKEN_LW_OPCODE,
             target_register,
             address_expression_register(address),
             address_expression_immediate(address));
      emit_i_free(
          TOKEN_LW_OPCODE,
          target_register + 1,
          address_expression_register(address),
          increment_expression_offset(address_expression_immediate(address),
                                      4));
      free(address_expression_immediate(address));
      free(address);
      break;
    }
    case TOKEN_SD_PSEUDO_OP: {
      /* sd SRC1 ADDRESS — store doubleword pseudo. */
      const int line = line_no; /* the address can consume the newline */
      const int target_register = parse_register();
      address_expression* const address = parse_address();
      if (target_register == 31) {
        /* the pair's second register would be 32, past the register file */
        parse_error_on_line("Register pair starts at the last register (31)",
                            line);
        free(address_expression_immediate(address));
        free(address);
        break;
      }
      emit_i(TOKEN_SW_OPCODE,
             target_register,
             address_expression_register(address),
             address_expression_immediate(address));
      emit_i_free(
          TOKEN_SW_OPCODE,
          target_register + 1,
          address_expression_register(address),
          increment_expression_offset(address_expression_immediate(address),
                                      4));
      free(address_expression_immediate(address));
      free(address);
      break;
    }
    case TOKEN_ULW_PSEUDO_OP: {
      /* Unaligned load word. , little-endian
         path (the macOS/Linux x86 default).  Emits LWL+LWR with
         offset bumped by 3 on the LWL. */
      const int target_register = parse_register();
      address_expression* const address = parse_address();
      emit_i_free(
          TOKEN_LWL_OPCODE,
          target_register,
          address_expression_register(address),
          increment_expression_offset(address_expression_immediate(address),
                                      3));
      emit_i(TOKEN_LWR_OPCODE,
             target_register,
             address_expression_register(address),
             address_expression_immediate(address));
      free(address_expression_immediate(address));
      free(address);
      break;
    }
    case TOKEN_ULH_PSEUDO_OP:
    case TOKEN_ULHU_PSEUDO_OP: {
      /* Unaligned load half (signed/unsigned). LE path. */
      const int target_register = parse_register();
      address_expression* const address = parse_address();
      emit_i_free(
          opcode == TOKEN_ULH_PSEUDO_OP ? TOKEN_LB_OPCODE : TOKEN_LBU_OPCODE,
          target_register,
          address_expression_register(address),
          increment_expression_offset(address_expression_immediate(address),
                                      1));
      emit_i(TOKEN_LBU_OPCODE,
             1,
             address_expression_register(address),
             address_expression_immediate(address));
      emit_r_shift(TOKEN_SLL_OPCODE, target_register, target_register, 8);
      emit_r(TOKEN_OR_OPCODE, target_register, target_register, 1);
      free(address_expression_immediate(address));
      free(address);
      break;
    }
    case TOKEN_USW_PSEUDO_OP: {
      /* Unaligned store word.  LE path. */
      const int target_register = parse_register();
      address_expression* const address = parse_address();
      emit_i_free(
          TOKEN_SWL_OPCODE,
          target_register,
          address_expression_register(address),
          increment_expression_offset(address_expression_immediate(address),
                                      3));
      emit_i(TOKEN_SWR_OPCODE,
             target_register,
             address_expression_register(address),
             address_expression_immediate(address));
      free(address_expression_immediate(address));
      free(address);
      break;
    }
    case TOKEN_USH_PSEUDO_OP: {
      /* Unaligned store half.. ROL, store
         high byte, ROR. */
      const int target_register = parse_register();
      address_expression* const address = parse_address();
      emit_i(TOKEN_SB_OPCODE,
             target_register,
             address_expression_register(address),
             address_expression_immediate(address));
      /* ROL SRC, SRC, 8 (via SLL+SRL+OR) */
      emit_r_shift(TOKEN_SLL_OPCODE, 1, target_register, 24);
      emit_r_shift(TOKEN_SRL_OPCODE, target_register, target_register, 8);
      emit_r(TOKEN_OR_OPCODE, target_register, target_register, 1);
      emit_i_free(
          TOKEN_SB_OPCODE,
          target_register,
          address_expression_register(address),
          increment_expression_offset(address_expression_immediate(address),
                                      1));
      /* ROR SRC, SRC, 8 (via SRL+SLL+OR) */
      emit_r_shift(TOKEN_SRL_OPCODE, 1, target_register, 24);
      emit_r_shift(TOKEN_SLL_OPCODE, target_register, target_register, 8);
      emit_r(TOKEN_OR_OPCODE, target_register, target_register, 1);
      free(address_expression_immediate(address));
      free(address);
      break;
    }
    case TOKEN_LA_PSEUDO_OP: {
      /* la DEST, ADDRESS.  If ADDRESS has a
         base register, emit `addi DEST, base, offset`; else emit
         `ori DEST, $0, offset`. */
      const int target_register = parse_register();
      address_expression* const address = parse_address();
      if (address_expression_register(address)) {
        emit_i(TOKEN_ADDI_OPCODE,
               target_register,
               address_expression_register(address),
               address_expression_immediate(address));
      } else {
        emit_i(TOKEN_ORI_OPCODE,
               target_register,
               0,
               address_expression_immediate(address));
      }
      free(address_expression_immediate(address));
      free(address);
      break;
    }

    /* UNARY_BR_POPS: beqz, bnez SRC1 LABEL */
    case TOKEN_BEQZ_PSEUDO_OP:
    case TOKEN_BNEZ_PSEUDO_OP: {
      const int source_register = parse_register();
      immediate_expression* const target = parse_label();
      const int real_opcode = (opcode == TOKEN_BEQZ_PSEUDO_OP)
                                  ? TOKEN_BEQ_OPCODE
                                  : TOKEN_BNE_OPCODE;
      emit_i_free(real_opcode, 0, source_register, target);
      break;
    }

    /* B_OPS: b, bal LABEL */
    case TOKEN_B_PSEUDO_OP:
    case TOKEN_BAL_PSEUDO_OP: {
      immediate_expression* const target = parse_label();
      const int real_opcode = (opcode == TOKEN_BAL_PSEUDO_OP)
                                  ? TOKEN_BGEZAL_OPCODE
                                  : TOKEN_BGEZ_OPCODE;
      emit_i_free(real_opcode, 0, 0, target);
      break;
    }

    /* BR_GT_POPS: bgt/bgtu SRC1 (SRC2|IMMEDIATE) LABEL */
    case TOKEN_BGT_PSEUDO_OP:
    case TOKEN_BGTU_PSEUDO_OP: {
      const int source_register = parse_register();
      if (scanner_peek() == TOKEN_REGISTER) {
        const int target_register = parse_register();
        immediate_expression* const target = parse_label();
        emit_r(opcode == TOKEN_BGT_PSEUDO_OP ? TOKEN_SLT_OPCODE
                                             : TOKEN_SLTU_OPCODE,
               1,
               target_register,
               source_register);
        emit_i_free(TOKEN_BNE_OPCODE, 0, 1, target);
      } else {
        /* Immediate form — see */
        immediate_expression* const immediate = parse_immediate32();
        immediate_expression* const target = parse_label();
        if (opcode == TOKEN_BGT_PSEUDO_OP) {
          immediate_expression* const immediate_increment =
              increment_expression_offset(immediate, 1);
          emit_i_free(TOKEN_SLTI_OPCODE,
                      1,
                      source_register,
                      immediate_increment);
          emit_i(TOKEN_BEQ_OPCODE, 0, 1, target);
        } else {
          emit_i(TOKEN_ORI_OPCODE, 1, 0, immediate);
          emit_i_free(TOKEN_BEQ_OPCODE, source_register, 1, branch_offset(3));
          emit_r(TOKEN_SLTU_OPCODE, 1, source_register, 1);
          emit_i(TOKEN_BEQ_OPCODE, 0, 1, target);
        }
        free(immediate);
        free(target);
      }
      break;
    }

    /* BR_GE_POPS: bge/bgeu SRC1 (SRC2|IMMEDIATE) LABEL */
    case TOKEN_BGE_PSEUDO_OP:
    case TOKEN_BGEU_PSEUDO_OP: {
      const int source_register = parse_register();
      if (scanner_peek() == TOKEN_REGISTER) {
        const int target_register = parse_register();
        immediate_expression* const target = parse_label();
        emit_r(opcode == TOKEN_BGE_PSEUDO_OP ? TOKEN_SLT_OPCODE
                                             : TOKEN_SLTU_OPCODE,
               1,
               source_register,
               target_register);
        emit_i_free(TOKEN_BEQ_OPCODE, 0, 1, target);
      } else {
        immediate_expression* const immediate = parse_immediate32();
        immediate_expression* const target = parse_label();
        emit_i(opcode == TOKEN_BGE_PSEUDO_OP ? TOKEN_SLTI_OPCODE
                                             : TOKEN_SLTIU_OPCODE,
               1,
               source_register,
               immediate);
        emit_i_free(TOKEN_BEQ_OPCODE, 0, 1, target);
        free(immediate);
      }
      break;
    }

    /* BR_LT_POPS: blt/bltu SRC1 (SRC2|IMMEDIATE) LABEL */
    case TOKEN_BLT_PSEUDO_OP:
    case TOKEN_BLTU_PSEUDO_OP: {
      const int source_register = parse_register();
      if (scanner_peek() == TOKEN_REGISTER) {
        const int target_register = parse_register();
        immediate_expression* const target = parse_label();
        emit_r(opcode == TOKEN_BLT_PSEUDO_OP ? TOKEN_SLT_OPCODE
                                             : TOKEN_SLTU_OPCODE,
               1,
               source_register,
               target_register);
        emit_i_free(TOKEN_BNE_OPCODE, 0, 1, target);
      } else {
        immediate_expression* const immediate = parse_immediate32();
        immediate_expression* const target = parse_label();
        emit_i(opcode == TOKEN_BLT_PSEUDO_OP ? TOKEN_SLTI_OPCODE
                                             : TOKEN_SLTIU_OPCODE,
               1,
               source_register,
               immediate);
        emit_i_free(TOKEN_BNE_OPCODE, 0, 1, target);
        free(immediate);
      }
      break;
    }

    /* BR_LE_POPS: ble/bleu SRC1 (SRC2|IMMEDIATE) LABEL */
    case TOKEN_BLE_PSEUDO_OP:
    case TOKEN_BLEU_PSEUDO_OP: {
      const int source_register = parse_register();
      if (scanner_peek() == TOKEN_REGISTER) {
        const int target_register = parse_register();
        immediate_expression* const target = parse_label();
        emit_r(opcode == TOKEN_BLE_PSEUDO_OP ? TOKEN_SLT_OPCODE
                                             : TOKEN_SLTU_OPCODE,
               1,
               target_register,
               source_register);
        emit_i_free(TOKEN_BEQ_OPCODE, 0, 1, target);
      } else {
        immediate_expression* const immediate = parse_immediate32();
        immediate_expression* const target = parse_label();
        if (opcode == TOKEN_BLE_PSEUDO_OP) {
          immediate_expression* const immediate_increment =
              increment_expression_offset(immediate, 1);
          emit_i_free(TOKEN_SLTI_OPCODE,
                      1,
                      source_register,
                      immediate_increment);
          emit_i(TOKEN_BNE_OPCODE, 0, 1, target);
        } else {
          emit_i(TOKEN_ORI_OPCODE, 1, 0, immediate);
          emit_i(TOKEN_BEQ_OPCODE, source_register, 1, target);
          emit_r(TOKEN_SLTU_OPCODE, 1, source_register, 1);
          emit_i(TOKEN_BNE_OPCODE, 0, 1, target);
        }
        free(immediate);
        free(target);
      }
      break;
    }

    default:
      parse_error_at("Pseudo-op not yet supported");
      sync_to_newline();
      break;
  }
}

static void parse_assembly_code(void) {
  const int opcode = scanner_advance();
  const int type = find_opcode_type(opcode);

  switch (type) {
    case NO_ARGUMENT_TYPE_INSTRUCTION:
      parse_no_argument(opcode);
      break;
    case DESTINATION_REGISTER_SOURCE_REGISTER_TARGET_REGISTER_INSTRUCTION:
      parse_r3(opcode);
      break;
    case DESTINATION_REGISTER_TARGET_REGISTER_SHIFT_AMOUNT_INSTRUCTION:
      parse_two_registers_shift_amount(opcode);
      break;
    case SOURCE_REGISTER_INSTRUCTION:
      parse_r1s(opcode);
      break;
    case TARGET_REGISTER_SOURCE_REGISTER_IMMEDIATE_INSTRUCTION:
      parse_i2(opcode);
      break;
    case TARGET_REGISTER_IMMEDIATE_INSTRUCTION:
      parse_i1t(opcode);
      break;
    case TARGET_REGISTER_ADDRESS_INSTRUCTION:
      parse_i2a(opcode);
      break;
    case BRANCH_SOURCE_REGISTER_TARGET_REGISTER_LABEL_INSTRUCTION:
      parse_b2(opcode);
      break;
    case BRANCH_SOURCE_REGISTER_LABEL_INSTRUCTION:
      parse_b1(opcode);
      break;
    case J_TYPE_INSTRUCTION:
      parse_j(opcode);
      break;
    case PSEUDO_OP:
      parse_pseudo(opcode);
      break;
    case TARGET_REGISTER_COPROCESSOR_REGISTER_INSTRUCTION: {
      /* mfc0/mtc0/etc.: <op> REG COP_REG.  COP_REG accepts
         TOKEN_REGISTER or TOKEN_FLOATING_POINT_REGISTER. */
      const int register_number = parse_register();
      const int coprocessor_register =
          scanner_peek() == TOKEN_FLOATING_POINT_REGISTER
              ? parse_floating_point_register()
              : parse_register();
      emit_floating_point_r(opcode, 0, coprocessor_register, register_number);
      break;
    }
    case DESTINATION_REGISTER_SOURCE_REGISTER_INSTRUCTION: {
      /* jalr — register-indirect jump-and-link.  Defer to parse_j
         since J_OPS handles the dispatch. */
      parse_j(opcode);
      break;
    }
    case SOURCE_REGISTER_TARGET_REGISTER_INSTRUCTION: {
      /* Two-source R-type with no destination — covers
         mult/multu (always 2-operand) and div/divu (which ALSO
         accept 3-operand DIV_POPS pseudo forms).

         Dispatch by operand count: count registers after the
         first one. */
      const int r1 = parse_register();
      if (scanner_peek() != TOKEN_REGISTER && scanner_peek() != TOKEN_INTEGER &&
          scanner_peek() != TOKEN_IDENTIFIER) {
        /* Not enough operands?  Fall back to plain 2-form
           anyway — produces a syntax error if anything's wrong. */
        parse_error_at("Expected operand for div/mult");
        break;
      }
      switch (opcode) {
        case TOKEN_TEQ_OPCODE:
        case TOKEN_TGE_OPCODE:
        case TOKEN_TGEU_OPCODE:
        case TOKEN_TLT_OPCODE:
        case TOKEN_TLTU_OPCODE:
        case TOKEN_TNE_OPCODE: {
          /* BINARY_TRAP_OPS: <op> SRC1 SRC2 → emit_r(op, 0, r1, r2) */
          const int r2 = parse_register();
          emit_r(opcode, 0, r1, r2);
          break;
        }
        case TOKEN_DIV_OPCODE:
        case TOKEN_DIVU_OPCODE: {
          /* DIV_POPS: can be 2-op (real hardware) or 3-op (pseudo) */
          const int r2 = parse_register();
          switch (scanner_peek()) {
            case TOKEN_NEWLINE:
            case TOKEN_EOF:
              /* 2-operand form: emit_r(op, 0, r1, r2)
                 — note r1 is rs , r2 is rt (SRC1). */
              emit_r(opcode, 0, r1, r2);
              break;
            case TOKEN_REGISTER: {
              const int r3 = parse_register();
              divide_instruction(opcode, r1, r2, r3, 0);
              break;
            }
            default: {
              /* 3-operand form with an immediate divisor. */
              immediate_expression* const immediate = parse_immediate32();
              if (is_zero_immediate(immediate)) {
                parse_error_at("Divide by zero");
              } else {
                emit_i_free(TOKEN_ORI_OPCODE, 1, 0, immediate);
                divide_instruction(opcode, r1, r2, 1, 1);
                /* don't free imm again — i_type_free already freed */
                break;
              }
              free(immediate);
              break;
            }
          }
          break;
        }
        default: {
          /* mult/multu and the other two-source ops: always 2-operand */
          const int r2 = parse_register();
          emit_r(opcode, 0, r1, r2);
          break;
        }
      }
      break;
    }
    case DESTINATION_REGISTER_INSTRUCTION: {
      /* One-destination-register R-type: mfhi/mflo.  See
       */
      const int destination_register = parse_register();
      emit_r(opcode, destination_register, 0, 0);
      break;
    }
    case DESTINATION_REGISTER_TARGET_REGISTER_SOURCE_REGISTER_INSTRUCTION: {
      /* BINARYIR_OPS: sllv, srav, srlv (variable-register shift).
         DEST SRC1 SRC2 — note the r_type call below has rs/rt
         swapped (rt=SRC2, rs=SRC1).  Also accepts immediate form
         which uses opcode_to_immediate_opcode for the shamt encoding. */
      const int destination_register = parse_register();
      const int source_register = parse_register();
      if (scanner_peek() == TOKEN_REGISTER) {
        const int target_register = parse_register();
        emit_r(opcode, destination_register, target_register, source_register);
      } else {
        /* DEST SRC1 TOKEN_INTEGER →
         * emit_r_shift(opcode_to_immediate_opcode(op), DEST, SRC1, shamt) */
        if (scanner_peek() != TOKEN_INTEGER) {
          parse_error_at("Expected register or integer shift");
          break;
        }
        scanner_advance();
        const int shift_amount = scan_value.integer;
        emit_r_shift(opcode_to_immediate_opcode(opcode),
                     destination_register,
                     source_register,
                     shift_amount);
      }
      break;
    }
    case SOURCE_REGISTER_IMMEDIATE_INSTRUCTION: {
      /* BINARYI_TRAP_OPS: teqi/tgei/tgeiu/tlti/tltiu/tnei.
         <op> SRC1 IMM16 → emit_i_free(op, 0, rs, imm).
 */
      const int source_register = parse_register();
      immediate_expression* const immediate = parse_immediate16();
      emit_i_free(opcode, 0, source_register, immediate);
      break;
    }
    case BRANCH_COPROCESSOR_CONDITION_INSTRUCTION: {
      /* BR_COP_OPS: bc1f/bc1t/bc1fl/bc1tl.  Two forms:
           <op> LABEL                  → cc=0
           <op> CC_REG LABEL           → cc=TOKEN_INTEGER
         The RT field is cc_to_rt(cc, nd, tf); RS is 0 (
         uses BINARY_SOURCE_REGISTER($1.i) which is the token-number's bits
         21-25, always 0 for spim's token-number range).  See
        */
      const int nullify_delay = opcode_is_nullified_branch(opcode) ? 1 : 0;
      const int true_false = opcode_is_true_branch(opcode) ? 1 : 0;
      int condition_code = 0;
      if (scanner_peek() == TOKEN_INTEGER) {
        scanner_advance();
        condition_code = scan_value.integer;
      }
      immediate_expression* const target = parse_label();
      const int target_register =
          (condition_code << 2) | (nullify_delay << 1) | true_false;
      emit_i_free(opcode, target_register, 0, target);
      break;
    }
    case MOVE_CONDITIONAL_TYPE_INSTRUCTION: {
      /* MOVECC_OPS: movf/movt DEST SRC1 TOKEN_INTEGER (cc number).
        : emit_r($1, DEST, SRC1, (TOKEN_INTEGER&7)<<2). */
      const int destination_register = parse_register();
      const int source_register = parse_register();
      int condition_code = 0;
      if (scanner_peek() == TOKEN_INTEGER) {
        scanner_advance();
        condition_code = scan_value.integer;
      }
      emit_r(opcode,
             destination_register,
             source_register,
             (condition_code & 0x7) << 2);
      break;
    }

    /* --- FP family --- */
    case FLOATING_POINT_DESTINATION_SOURCE_INSTRUCTION: {
      /* FP_UNARY_OPS / FP_MOVE_OPS: <op> F_DEST F_SRC2.
         etc.: emit_floating_point_r($1, $2, $3, 0). */
      const int floating_point_destination = parse_floating_point_register();
      const int floating_point_source = parse_floating_point_register();
      emit_floating_point_r(opcode,
                            floating_point_destination,
                            floating_point_source,
                            0);
      break;
    }
    case FLOATING_POINT_DESTINATION_SOURCE_TARGET_INSTRUCTION: {
      /* FP_BINARY_OPS: <op> F_DEST F_SRC1 F_SRC2.
       */
      const int floating_point_destination = parse_floating_point_register();
      const int floating_point_source = parse_floating_point_register();
      const int floating_point_target = parse_floating_point_register();
      emit_floating_point_r(opcode,
                            floating_point_destination,
                            floating_point_source,
                            floating_point_target);
      break;
    }
    case FLOATING_POINT_COMPARE_SOURCE_TARGET_INSTRUCTION: {
      /* FP_CMP_OPS: two forms:
           <op> F_SRC1 F_SRC2                   → cc=0
           <op> CC_REG F_SRC1 F_SRC2            → cc=TOKEN_INTEGER */
      int condition_code = 0;
      if (scanner_peek() == TOKEN_INTEGER) {
        scanner_advance();
        condition_code = scan_value.integer;
      }
      const int floating_point_source = parse_floating_point_register();
      const int floating_point_target = parse_floating_point_register();
      emit_floating_point_compare(opcode,
                                  floating_point_source,
                                  floating_point_target,
                                  condition_code);
      break;
    }
    case FLOATING_POINT_MOVE_CONDITIONAL_TYPE_INSTRUCTION: {
      /* FP_MOVC_TYPE covers two families with different operand
         shapes:
           FP_MOVEC_OPS  (movn/movz.{s,d}) : F_DEST F_SRC1 REG
              → emit_floating_point_r(op, fd, fs, rt)
           FP_MOVECC_OPS (movf/movt.{s,d}) : F_DEST F_SRC1 [CC_REG]
              → emit_floating_point_r(op, fd, fs, cc_to_rt(cc, 0, 0))
         Disambiguate by inspecting the third operand. */
      const int floating_point_destination = parse_floating_point_register();
      const int floating_point_source = parse_floating_point_register();
      if (scanner_peek() == TOKEN_REGISTER) {
        const int target_register = parse_register();
        emit_floating_point_r(opcode,
                              floating_point_destination,
                              floating_point_source,
                              target_register);
      } else if (scanner_peek() == TOKEN_INTEGER) {
        scanner_advance();
        const int condition_code = scan_value.integer;
        emit_floating_point_r(opcode,
                              floating_point_destination,
                              floating_point_source,
                              (condition_code & 0x7) << 2);
      } else {
        /* No third operand (movf/movt with implicit cc=0). */
        emit_floating_point_r(opcode,
                              floating_point_destination,
                              floating_point_source,
                              0);
      }
      break;
    }
    case FLOATING_POINT_TARGET_ADDRESS_INSTRUCTION: {
      /* lwc1 / ldc1 / lwc2 etc.: <op> F_REG ADDRESS.
       */
      const int floating_point_addend = parse_floating_point_register();
      address_expression* const address = parse_address();
      emit_i(opcode,
             floating_point_addend,
             address_expression_register(address),
             address_expression_immediate(address));
      free(address_expression_immediate(address));
      free(address);
      break;
    }
    case FLOATING_POINT_TARGET_REGISTER_COPROCESSOR_REGISTER_INSTRUCTION: {
      /* mfc1/mtc1/cfc0/ctc0/cfc1/ctc1: <op> REG COP_REG.
         COP_REG accepts either TOKEN_REGISTER OR TOKEN_FLOATING_POINT_REGISTER
         ( 2574) — both name the coprocessor register number. */
      const int register_number = parse_register();
      const int coprocessor_register =
          scanner_peek() == TOKEN_FLOATING_POINT_REGISTER
              ? parse_floating_point_register()
              : parse_register();
      emit_floating_point_r(opcode, 0, coprocessor_register, register_number);
      break;
    }
    default:
      parse_error_at("Instruction not yet supported");
      sync_to_newline();
      break;
  }
}

static void parse_directive(int directive_token) {
  switch (directive_token) {
    case TOKEN_DATA_DIRECTIVE:
      parse_directive_data(false);
      break;
    case TOKEN_K_DATA_DIRECTIVE:
      parse_directive_data(true);
      break;
    case TOKEN_TEXT_DIRECTIVE:
      parse_directive_text(false);
      break;
    case TOKEN_K_TEXT_DIRECTIVE:
      parse_directive_text(true);
      break;
    case TOKEN_GLOBAL_DIRECTIVE:
      parse_directive_globl();
      break;
    case TOKEN_WORD_DIRECTIVE:
      parse_directive_word();
      break;
    case TOKEN_HALF_DIRECTIVE:
      parse_directive_half();
      break;
    case TOKEN_BYTE_DIRECTIVE:
      parse_directive_byte();
      break;
    case TOKEN_ASCII_DIRECTIVE:
      parse_directive_ascii();
      break;
    case TOKEN_ASCIIZ_DIRECTIVE:
      parse_directive_asciiz();
      break;
    case TOKEN_FLOAT_DIRECTIVE:
      parse_directive_float();
      break;
    case TOKEN_DOUBLE_DIRECTIVE:
      parse_directive_double();
      break;
    case TOKEN_SPACE_DIRECTIVE:
      parse_directive_space();
      break;
    case TOKEN_ALIGN_DIRECTIVE:
      parse_directive_align();
      break;
    case TOKEN_COMM_DIRECTIVE:
      parse_directive_comm();
      break;
    case TOKEN_EXTERN_DIRECTIVE:
      parse_directive_extern();
      break;
    case TOKEN_ERR_DIRECTIVE:
      parse_error_at(".err directive");
      break;
    /* Metadata directives — swallow the rest of the line. */
    case TOKEN_FILE_DIRECTIVE:
    case TOKEN_LOC_DIRECTIVE:
    case TOKEN_FRAME_DIRECTIVE:
    case TOKEN_MASK_DIRECTIVE:
    case TOKEN_FMASK_DIRECTIVE:
    case TOKEN_ENT_DIRECTIVE:
    case TOKEN_END_DIRECTIVE:
    case TOKEN_LABEL_DIRECTIVE:
    case TOKEN_LIVEREG_DIRECTIVE:
    case TOKEN_OPTIONS_DIRECTIVE:
    case TOKEN_BGNB_DIRECTIVE:
    case TOKEN_ENDB_DIRECTIVE:
    case TOKEN_ENDR_DIRECTIVE:
    case TOKEN_ASM0_DIRECTIVE:
    case TOKEN_ALIAS_DIRECTIVE:
    case TOKEN_SET_DIRECTIVE:
      sync_to_newline();
      break;
    default:
      parse_error_at("Directive not yet supported");
      sync_to_newline();
      break;
  }
}

/* Helper: is this token an assembler directive? */
static bool is_directive(int token) {
  return find_opcode_type(token) == ASSEMBLER_DIRECTIVE;
}

/* OPT_LBL: ID ':'  |  ID '=' EXPRESSION */
static void parse_optional_label(void) {
  /* The peek2 disambiguation already happened in parse_line.
     We know peek == TOKEN_IDENTIFIER and peek2 == ':' or '='.  Don't call
     scanner_force_identifier here — the TOKEN_IDENTIFIER was already
     classified at the peek site, so the flag would
     incorrectly affect a LATER token (e.g., misclassifying
     `buf: .word 42`'s `.word` as TOKEN_IDENTIFIER). */
  scanner_advance(); /* consume TOKEN_IDENTIFIER */
  char* const symbol = (char*)scan_value.pointer;
  const int separator = scanner_advance(); /* ':' or '=' */

  if (separator == ':') {
    /* The label's address is assigned at emit time (emit_one's
       AST_LABEL_DEFINITION case), where it also conses onto this_line_labels so
       a subsequent .word's alignment can retroactively fix the address
       via fix_current_label_address before the use is resolved. */
    emit_label_normal(symbol);
    free(symbol);
  } else {
    /* ID '=' EXPRESSION : constant label */
    const int v = parse_expression();
    emit_label_constant(symbol, v);
    free(symbol);
  }
}

/* LINE / LBL_CMD / CMD */
static void parse_line(void) {
  /* Empty line? */
  if (scanner_peek() == TOKEN_NEWLINE) {
    scanner_advance();
    return;
  } else if (scanner_peek() == TOKEN_EOF) {
    return;
  } else {
    /* Look ahead for optional label */
    if (scanner_peek() == TOKEN_IDENTIFIER &&
        (scanner_peek2() == ':' || scanner_peek2() == '=')) {
      parse_optional_label();
    }

    /* Then maybe directive or instruction */
    const int t = scanner_peek();
    if (t == TOKEN_NEWLINE) {
      scanner_advance();
      return;
    } else if (t == TOKEN_EOF) {
      return;
    } else {
      if (is_directive(t)) {
        const int directive_token = scanner_advance();
        parse_directive(directive_token);
        clear_labels(); /* clear labels after the directive */
      } else {
        parse_assembly_code();
        clear_labels(); /* clear labels after the instruction */
      }

      /* Expect newline or EOF */
      if (parse_error_occurred) {
        sync_to_newline();
      } else if (scanner_peek() == TOKEN_NEWLINE) {
        scanner_advance();
      } else if (scanner_peek() != TOKEN_EOF) {
        parse_error_at("Extra tokens after instruction");
        sync_to_newline();
      } else {
        /* At TOKEN_EOF: there is no newline to consume. */
      }
    }
  }
}

/* ---------------- public API ---------------- */

void parser_initialize(FILE* input, char* file_name) {
  scanner_initialize(input);
  input_file_name = file_name;
  parse_errors_seen = 0;
  parse_error_occurred = false;
  data_directive = false;
  text_directive = true;
  /* If a previous parse left a tree around, drop it. */
  if (current_file != nullptr) {
    ast_free(current_file);
    current_file = nullptr;
  }
  current_file = ast_make_file(file_name);
}

/* The last top-level node of FILE's tree, or nullptr if it has none. */
static const ast_node* last_child(const ast_node* file) {
  if (file == nullptr) return nullptr;
  const ast_node* last = nullptr;
  for (const ast_node* n = file->payload.file.child; n != nullptr; n = n->next)
    last = n;
  return last;
}

int parse_file(void) {
  /* Emit only what this call parses, starting in the segment that was
     current when it began.  The REPL's `.` command parses one line onto
     the tree of the file loaded last, whose nodes were emitted already;
     and the parse itself moves data_directive/text_directive as it meets .data
     and .text, which emit_ast must replay from the start. */
  const ast_node* const emitted = last_child(current_file);
  const bool start_data_directive = data_directive;
  const bool start_text_directive = text_directive;
  while (scanner_peek() != TOKEN_EOF) {
    parse_error_occurred = false;
    scanner_start_line();
    parse_line();
  }
  /* if the last lines were bare-label definitions, their uses
     need resolving here. */
  clear_labels();

  /* If -print-ast was requested, dump the tree now (after parse,
     possibly before/instead of emit). */
  if (print_ast_after_parse && current_file != nullptr) {
    ast_print(current_file, ast_print_out ? ast_print_out : stderr);
  }

  /* If -show-expansion was requested, dump just the pseudo-op
     wrappers from this file. */
  if (show_expansion_after_parse && current_file != nullptr) {
    print_pseudo_walk(current_file,
                      show_expansion_out ? show_expansion_out : stderr);
  }

  /* If -print-ast-json was requested, dump the tree as JSON. */
  if (print_ast_json_after_parse && current_file != nullptr) {
    ast_print_json(current_file, ast_json_out ? ast_json_out : stderr);
  }

  /* Walk the tree and emit code via the action helpers.  Skipped when
     the user asked to just inspect the tree (-print-ast /
     -show-expansion / -print-ast-json). */
  if (!print_ast_only_ && current_file != nullptr) {
    data_directive = start_data_directive;
    text_directive = start_text_directive;
    emit_ast(current_file, emitted);
  }

  return parse_errors_seen;
}

/* ------- emit_ast — AST walker ------------------------------

   Walks the file's children in source order, calling the action
   helpers (r_type, store_word, record_label, ...) that commit
   each node's effect to the simulator's memory and symbol table.

   This is the only driver for the action helpers: the parse phase
   builds the tree and emit_ast walks it to commit the effects.

   Forward references in `.word LABEL`-style data work via a small
   side channel: the parser attaches the unresolved label to the
   immediate_expression in the AST_DATA_* node, and emit_data_integer_node here
   records the use at the correct data PC at emit time.
*/

static void emit_one(const ast_node* node);

/* Emit FILE's top-level nodes that come after AFTER (all of them when AFTER is
   nullptr). */
void emit_ast(const ast_node* file, const ast_node* after) {
  if (file == nullptr || file->kind != AST_FILE) return;
  const ast_node* const first =
      after == nullptr ? file->payload.file.child : after->next;
  for (const ast_node* n = first; n != nullptr; n = n->next) {
    emit_one(n);
    /* Match parse_line's "clear labels after a non-label
       directive or instruction" rule. */
    if (n->kind != AST_LABEL_DEFINITION && n->kind != AST_DIRECTIVE_GLOBL) {
      clear_labels();
    }
  }
  /* Trailing labels (file ends with `foo:` and no following
     directive) get their uses resolved here, just like
     parse_file does. */
  clear_labels();
  /* Stop overriding the source annotation; any later direct emission
     (e.g. interactive REPL) should read the live scanner line. */
  emit_source_clear();
}

/* Emit one .byte/.half/.word value list.  For literal-only exprs
   (no symbol), evaluate and store.  For symbol-bearing exprs whose
   symbol is still unresolved at emit time, store the partial value
   and record the use at the (now-correct) data PC; the existing
   resolve_label_uses mechanism patches it when the label is later
   defined. */
static void emit_data_integer_node(const ast_node* node,
                                   void (*store)(int),
                                   int width) {
  for (int i = 0; i < node->payload.data_integer.count; i++) {
    immediate_expression* const e = node->payload.data_integer.expressions[i];
    if (e == nullptr) {
      store(0);
      continue;
    }
    if (e->symbol != nullptr && !SYMBOL_IS_DEFINED(e->symbol)) {
      record_data_uses_symbol(current_data_location(),
                              e->symbol,
                              e->offset,
                              width);
      store(e->offset);
    } else {
      store(evaluate_immediate_expression(e));
    }
  }
}

static void emit_data_floating_point_node(const ast_node* node,
                                          void (*store)(double*)) {
  for (int i = 0; i < node->payload.data_floating_point.count; i++) {
    double temporary = node->payload.data_floating_point.values[i];
    store(&temporary);
  }
}

static void emit_node(const ast_node* node);

/* Emit NODE, recording which instructions a pseudo-op, or a real
   instruction the assembler has to expand, became (expansion_begin). */
static void emit_one(const ast_node* node) {
  if (node == nullptr) return;
  if (node->kind == AST_PSEUDO) {
    expansion_begin(node->payload.pseudo.mnemonic, true);
    emit_node(node);
    expansion_end();
  } else if (node->kind == AST_INSTRUCTION_I) {
    /* The one kind i_type may expand (a label or wide immediate). */
    expansion_begin(opcode_token_name(node->payload.instruction_i.opcode),
                    false);
    emit_node(node);
    expansion_end();
  } else {
    emit_node(node);
  }
}

static void emit_node(const ast_node* node) {
  /* Restore the per-node source line so listing observers (and any
     parse_error / parse_warn fired from inside an action helper)
     report the right line.  Without this, the scanner's line_no
     stays at the file's last line throughout emit_ast.  The source
     TEXT (for an assembled instruction's annotation) comes from the
     node too — see ast_node.source_text — since source_line() would
     likewise return the stale last line at emit time. */
  line_no = node->source_line;
  emit_source_set(node->source_text);

  switch (node->kind) {
    case AST_FILE:
    case AST_ERROR:
      return; /* shouldn't appear as a direct child of the file root */

    /* Segment changes — mirror parse_directive_data / parse_directive_text. */
    case AST_DIRECTIVE_TEXT:
      user_kernel_text_segment(false);
      data_directive = false;
      text_directive = true;
      if (node->payload.directive_segment.has_start_address)
        set_text_location(node->payload.directive_segment.start_address);
      return;
    case AST_DIRECTIVE_KTEXT:
      user_kernel_text_segment(true);
      data_directive = false;
      text_directive = true;
      if (node->payload.directive_segment.has_start_address)
        set_text_location(node->payload.directive_segment.start_address);
      return;
    case AST_DIRECTIVE_DATA:
      user_kernel_data_segment(false);
      data_directive = true;
      text_directive = false;
      enable_data_alignment();
      auto_align = true;
      if (node->payload.directive_segment.has_start_address)
        set_data_location(node->payload.directive_segment.start_address);
      return;
    case AST_DIRECTIVE_KDATA:
      user_kernel_data_segment(true);
      data_directive = true;
      text_directive = false;
      enable_data_alignment();
      auto_align = true;
      if (node->payload.directive_segment.has_start_address)
        set_data_location(node->payload.directive_segment.start_address);
      return;

    case AST_DIRECTIVE_ALIGN: {
      const int v = node->payload.directive_align.alignment_power;
      if (v == 0) auto_align = false;
      if (text_directive)
        align_text(v);
      else
        align_data(v);
      return;
    }

    case AST_DIRECTIVE_SPACE:
      increment_data_location(node->payload.directive_space.size);
      return;

    case AST_DIRECTIVE_GLOBL:
      make_label_global(node->payload.directive_globl.name);
      return;

    case AST_DIRECTIVE_EXTERN: {
      const char* const symbol = node->payload.directive_named_size.name;
      make_label_global((char*)symbol);
      if (!SYMBOL_IS_DEFINED(lookup_label((char*)symbol)))
        record_label((char*)symbol, current_data_location(), true);
      increment_data_location(node->payload.directive_named_size.size);
      return;
    }

    case AST_DIRECTIVE_COMM: {
      const char* const symbol = node->payload.directive_named_size.name;
      align_data(2);
      if (!SYMBOL_IS_DEFINED(lookup_label((char*)symbol)))
        record_label((char*)symbol, current_data_location(), true);
      increment_data_location(node->payload.directive_named_size.size);
      return;
    }

    /* Data. */
    case AST_DATA_BYTE:
      emit_data_integer_node(node, store_byte, 1);
      return;
    case AST_DATA_HALF:
      align_labels_to(1);
      if (data_directive) set_data_alignment(1);
      emit_data_integer_node(node, store_half, 2);
      return;
    case AST_DATA_WORD:
      align_labels_to(2);
      if (data_directive) set_data_alignment(2);
      emit_data_integer_node(node, store_word, 4);
      return;
    case AST_DATA_FLOAT:
      align_labels_to(2);
      if (data_directive) set_data_alignment(2);
      emit_data_floating_point_node(node, store_float);
      return;
    case AST_DATA_DOUBLE:
      align_labels_to(3);
      if (data_directive) set_data_alignment(3);
      emit_data_floating_point_node(node, store_double);
      return;

    case AST_DATA_STRING:
      if (!text_directive) {
        store_string(node->payload.data_string.bytes,
                     node->payload.data_string.length,
                     node->payload.data_string.null_terminate);
      }
      return;

    /* Labels. */
    case AST_LABEL_DEFINITION:
      if (node->payload.label_definition.kind == AST_LABEL_NORMAL) {
        const memory_address address =
            text_directive ? current_text_location() : current_data_location();
        label* const l =
            record_label((char*)node->payload.label_definition.name,
                         address,
                         false);
        prepend_label(l);
      } else {
        (void)record_constant(
            node->payload.label_definition.name,
            (memory_address)node->payload.label_definition.value);
      }
      return;

    /* Instructions — pass copies of immediate_expression so the AST keeps its
       own.  The action helpers (i_type, j_type) already
       copy what they store, so a single dup is enough for either
       to drop on the floor / store internally. */
    case AST_INSTRUCTION_R:
      r_type(node->payload.instruction_r.opcode,
             node->payload.instruction_r.destination_register,
             node->payload.instruction_r.source_register,
             node->payload.instruction_r.target_register);
      return;
    case AST_INSTRUCTION_R_SHIFT:
      r_shift_amount_type(
          node->payload.instruction_r_shift.opcode,
          node->payload.instruction_r_shift.destination_register,
          node->payload.instruction_r_shift.target_register,
          node->payload.instruction_r_shift.shift_amount);
      return;
    case AST_INSTRUCTION_I: {
      immediate_expression* const copy =
          duplicate_immediate(node->payload.instruction_i.immediate);
      i_type_free(node->payload.instruction_i.opcode,
                  node->payload.instruction_i.target_register,
                  node->payload.instruction_i.source_register,
                  copy);
      return;
    }
    case AST_INSTRUCTION_J: {
      immediate_expression* const copy =
          duplicate_immediate(node->payload.instruction_j.target);
      j_type(node->payload.instruction_j.opcode, copy);
      free(copy);
      return;
    }
    case AST_INSTRUCTION_FLOATING_POINT_R:
      r_coprocessor_type(
          node->payload.instruction_floating_point_r.opcode,
          node->payload.instruction_floating_point_r.floating_point_destination,
          node->payload.instruction_floating_point_r.floating_point_source,
          node->payload.instruction_floating_point_r.floating_point_target);
      return;
    case AST_INSTRUCTION_FLOATING_POINT_COMPARE:
      r_condition_type(
          node->payload.instruction_floating_point_compare.opcode,
          node->payload.instruction_floating_point_compare
              .floating_point_source,
          node->payload.instruction_floating_point_compare
              .floating_point_target,
          node->payload.instruction_floating_point_compare.condition_code);
      return;

    case AST_PSEUDO:
      /* Walk the expansion children — the real instructions the
         parser emitted for this pseudo-op (la, li, bge, ...).  Same
         line-boundary clear_labels rule as the file-level walk. */
      for (const ast_node* c = node->payload.pseudo.child; c != nullptr;
           c = c->next) {
        emit_one(c);
        if (c->kind != AST_LABEL_DEFINITION && c->kind != AST_DIRECTIVE_GLOBL) {
          clear_labels();
        }
      }
      return;
    default:
      /* Never reached: the cases above list every ast_kind, and the build's
       * -Wswitch-enum fails if a new one is added without a case. */
      fatal_error("internal error: emit_one: unknown AST node kind %d\n",
                  (int)node->kind);
  }
}
