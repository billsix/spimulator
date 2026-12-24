// Copyright (c) 2026 William Emerison Six
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in
// all copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.

/* PURPOSE: spimcc, the mini C compiler: reads one SpimC program on stdin
 *          and writes MIPS assembly for spimulator on stdout, in the
 *          teaching style of the hand-written demos (a SYMBOL TABLE per
 *          routine and a global one, and a -. | -' bracket around the
 *          instructions of each C statement).
 *
 *          SpimC, the subset it accepts, is described in
 *          tasks/reference/spimc-subset.md; anything else stops the
 *          compiler with a line-numbered error and exit status 1.
 *
 *          The compiler is written in SpimC itself, so it can compile
 *          itself.  spimcc.asm, beside this file, is this program translated
 *          to MIPS by hand; a change here is made there too.
 *
 *          SHAPE: syntax-directed translation in one pass, Crenshaw's
 *          "Let's Build a Compiler" style: a recursive-descent parser
 *          that emits code as it recognizes each construct.  There is
 *          no syntax tree.  Every expression leaves its value in $t0; a
 *          binary operator pushes its left operand on the stack while it
 *          computes the right one.  Every local lives in the stack frame
 *          at a fixed -N($fp) slot, laid out from the declarations at the
 *          top of the function before the first statement is read.
 *
 *          The one place the parser reads source twice is a `for` loop:
 *          its step is written in the source before the body but runs
 *          after it, so the parser skips the step, compiles the body,
 *          then goes back and compiles the step (the lexer works from a
 *          position in the source buffer, so going back is setting that
 *          position).
 *
 *          BUILD (native, from this file's directory), then compile a
 *          demo and run the output:
 *            $ gcc -g -std=gnu23 -nostdlib -I../.. -o spimcc spimcc.c \
 *                ../../print-string.c ../../print-char.c \
 *                ../../read-char.c ../../lib/libstr/libstr.c
 *            $ ./spimcc < ../../intro/helloworld/helloworld.c > hello.asm
 *            $ spimulator -f hello.asm
 *          examples/src/lang/spimcc/test_spimcc.py runs every demo
 *          against its hand-written asm.
 */

#include "io.h" /* print_string, print_char, read_char, os_exit */
#include "lib/libstr/libstr.h" /* strcmp, strlen, strcpy */

#define SOURCE_MAX 131072
#define CODE_MAX 1048576
#define DATA_MAX 131072
#define STATEMENT_MAX 32768
#define WORD_MAX 64
#define NAMES_MAX 16384
#define SYMBOLS_MAX 512
/* the length of `[]` until its initializer is read */
#define UNSIZED 1000000000
#define CELL_MAX 96
#define ROWS_MAX 1088
#define ROUTINE_ROW_FIRST 1024
#define LOOPS_MAX 32
#define LABEL_MAX 40
#define COMMENT_COLUMN 37
/* SpimC array lengths are numbers, so the products are written out. */
#define LOOP_LABELS_BYTES 1280 /* LOOPS_MAX * LABEL_MAX */
#define CELLS_BYTES 626688     /* ROWS_MAX * 6 * CELL_MAX */
#define TEXT_MAX 96            /* a message, a title, a "label (.data)" */

/* Token kinds. */
#define TOKEN_END 0
#define TOKEN_WORD 1
#define TOKEN_NUMBER 2
#define TOKEN_CHARACTER 3
#define TOKEN_STRING 4
#define TOKEN_PUNCT 5

/* Base types; a symbol's or expression's type is a base plus a pointer
   depth plus, for an array, its element count. */
#define BASE_VOID 0
#define BASE_CHAR 1
#define BASE_INT8 2
#define BASE_UINT8 3
#define BASE_INT16 4
#define BASE_UINT16 5
#define BASE_INT32 6  /* also int and long */
#define BASE_UINT32 7 /* also uint32_t and size_t */

/* Symbol kinds. */
#define SYMBOL_GLOBAL 1
#define SYMBOL_LOCAL 2
#define SYMBOL_FUNCTION 3
#define SYMBOL_CONSTANT 4
#define SYMBOL_MACRO 5 /* a #define of an expression */

/* Where the expression just parsed is: its value in $t0, or an lvalue not
   yet loaded (a frame slot, a .data label, or an address in $t0). */
#define PLACE_VALUE 0
#define PLACE_LOCAL 1
#define PLACE_GLOBAL 2
#define PLACE_ADDRESS 3

/* ---- the source and the lexer ---- */
char source[SOURCE_MAX];
int32_t source_length;
int32_t position; /* next unread byte of source */
int32_t line;     /* line of the next unread byte */

int32_t token;             /* TOKEN_* */
char token_text[WORD_MAX]; /* a word or a punctuator */
int32_t token_value;       /* a number's or a character's value */
int32_t token_start;       /* offset of the token in source */
int32_t token_line;
char string_bytes[DATA_MAX]; /* a string literal's bytes, decoded */
int32_t string_length;

/* ---- the output ---- */
char code[CODE_MAX]; /* the .text section, routine by routine */
int32_t code_length;
char data[DATA_MAX]; /* the .data section */
int32_t data_length;
char statement[STATEMENT_MAX]; /* the current statement's lines */
int32_t statement_length;
char line_text[256]; /* the instruction being built */
int32_t line_text_length;
char note_text[128]; /* its note, after the bracket mark */
int32_t note_text_length;

/* ---- symbols: parallel arrays, one entry per name ---- */
char names[NAMES_MAX];
int32_t names_length;
int32_t symbol_count;
int32_t global_symbol_count;          /* symbols below this are file scope */
int32_t symbol_name[SYMBOLS_MAX];     /* offset into names */
int32_t symbol_kind[SYMBOLS_MAX];     /* SYMBOL_* */
int32_t symbol_base[SYMBOLS_MAX];     /* BASE_* */
int32_t symbol_depth[SYMBOLS_MAX];    /* pointer depth */
int32_t symbol_count_of[SYMBOLS_MAX]; /* array length, 0 if not an array */
int32_t symbol_value[SYMBOLS_MAX]; /* frame offset, constant value, or a macro's
                                  offset in source */

/* ---- the expression just parsed ---- */
int32_t place;         /* PLACE_* */
int32_t place_symbol;  /* for PLACE_LOCAL and PLACE_GLOBAL */
int32_t type_base;     /* BASE_* */
int32_t type_depth;    /* pointer depth */
int32_t type_is_array; /* an array not yet decayed to a pointer */

/* ---- the function being compiled ---- */
char function_name[WORD_MAX];
int32_t function_base; /* what it returns */
int32_t function_depth;
int32_t frame_size;
int32_t label_number;
char break_labels[LOOP_LABELS_BYTES];
char continue_labels[LOOP_LABELS_BYTES];
int32_t loop_depth;

/* ---- the SYMBOL TABLE rows: six cells each; the global table's rows
   come first, the current routine's start at ROUTINE_ROW_FIRST ---- */
char cells[CELLS_BYTES];
int32_t global_rows;
int32_t routine_rows;
int32_t string_count;
int32_t text_started;

/* ---- small string helpers ---- */

/* Report an error at the current token's line and stop. */
void fail(const char* message) {
  char number[16];
  int32_t length;
  int32_t value;
  int32_t index;
  print_string("spimcc: line ");
  length = 0;
  value = token_line;
  if (value == 0) {
    number[length] = '0';
    length++;
  }
  while (value > 0) {
    number[length] = (char)('0' + value % 10);
    length++;
    value = value / 10;
  }
  index = length - 1;
  while (index >= 0) {
    print_char(number[index]);
    index--;
  }
  print_string(": ");
  print_string(message);
  print_string("\n");
  os_exit(1);
}

/* Append text to one of the output buffers. */
void append(char* buffer, int32_t* length, int32_t capacity, const char* text) {
  int32_t index;
  index = 0;
  while (text[index] != 0) {
    if (*length >= capacity - 1) fail("output too large");
    buffer[*length] = text[index];
    *length = *length + 1;
    index++;
  }
  buffer[*length] = 0;
}

/* Write value in decimal into text (at least 16 bytes). */
void decimal(int32_t value, char* text) {
  char digits[16];
  int32_t count;
  int32_t index;
  uint32_t magnitude;
  count = 0;
  index = 0;
  if (value < 0) {
    text[index] = '-';
    index++;
    magnitude = (uint32_t)0 - (uint32_t)value;
  } else {
    magnitude = (uint32_t)value;
  }
  if (magnitude == 0) {
    digits[count] = '0';
    count++;
  }
  while (magnitude > 0) {
    digits[count] = (char)('0' + magnitude % 10);
    count++;
    magnitude = magnitude / 10;
  }
  while (count > 0) {
    count--;
    text[index] = digits[count];
    index++;
  }
  text[index] = 0;
}

/* ---- the lexer ---- */

int32_t is_letter(int32_t c) {
  return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_';
}

int32_t is_digit(int32_t c) { return c >= '0' && c <= '9'; }

int32_t peek(int32_t offset) {
  if (position + offset >= source_length) return 0;
  return source[position + offset];
}

void advance(void) {
  if (source[position] == '\n') line++;
  position++;
}

/* Read one escape sequence after a backslash; return the byte. */
int32_t escape(void) {
  int32_t c;
  int32_t value;
  c = peek(0);
  advance();
  if (c == 'n') return '\n';
  if (c == 't') return '\t';
  if (c == 'r') return '\r';
  if (c == 'a') return '\a';
  if (c == 'b') return '\b';
  if (c == 'f') return '\f';
  if (c == 'v') return '\v';
  if (c >= '0' && c <= '7') {
    value = c - '0';
    while (peek(0) >= '0' && peek(0) <= '7') {
      value = value * 8 + (peek(0) - '0');
      advance();
    }
    return value;
  }
  return c; /* \\ \' \" */
}

/* The value of the character c as a digit, or 99 if it is none. */
int32_t digit_value(int32_t c) {
  if (is_digit(c)) return c - '0';
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  return 99;
}

/* Read a decimal, hexadecimal (0x) or octal (0) number and its suffix. */
int32_t read_number(void) {
  uint32_t value;
  int32_t radix;
  radix = 10;
  if (peek(0) == '0' && (peek(1) == 'x' || peek(1) == 'X')) {
    radix = 16;
    advance();
    advance();
  } else if (peek(0) == '0') {
    radix = 8;
  }
  value = 0;
  while (digit_value(peek(0)) < radix) {
    value = value * (uint32_t)radix + (uint32_t)digit_value(peek(0));
    advance();
  }
  while (peek(0) == 'u' || peek(0) == 'U' || peek(0) == 'l' || peek(0) == 'L')
    advance();
  return (int32_t)value;
}

/* Record `#define NAME INTEGER` as a constant, and `#define NAME EXPRESSION`
   by where its expression starts, to be compiled at each use. */
void add_symbol(const char* name, int32_t kind, int32_t base, int32_t depth);

void read_define(void) {
  char name[WORD_MAX];
  int32_t length;
  int32_t value;
  int32_t start;
  token_line = line; /* for fail() */
  while (peek(0) == ' ') advance();
  length = 0;
  while (is_letter(peek(0)) || is_digit(peek(0))) {
    if (length < WORD_MAX - 1) {
      name[length] = (char)peek(0);
      length++;
    }
    advance();
  }
  name[length] = 0;
  while (peek(0) == ' ') advance();
  if (peek(0) == '\\') fail("a #define must fit on one line");
  start = position;
  value = 0;
  if (is_digit(peek(0))) value = read_number();
  while (peek(0) == ' ') advance();
  /* Only a comment may follow the number, or it starts an expression. */
  if (position > start &&
      (peek(0) == '\n' || peek(0) == 0 ||
       (peek(0) == '/' && (peek(1) == '*' || peek(1) == '/')))) {
    add_symbol(name, SYMBOL_CONSTANT, BASE_INT32, 0);
    symbol_value[symbol_count - 1] = value;
  } else {
    add_symbol(name, SYMBOL_MACRO, BASE_INT32, 0);
    symbol_value[symbol_count - 1] = start;
  }
}

/* Skip blanks, comments and preprocessor lines (reading #define). */
void skip_comment(void) {
  advance();
  advance();
  while (position < source_length && !(peek(0) == '*' && peek(1) == '/'))
    advance();
  advance();
  advance();
}

void skip_blanks(void) {
  int32_t at_line_start;
  char word[WORD_MAX];
  int32_t length;
  at_line_start = 1;
  while (position < source_length) {
    if (peek(0) == '\n') {
      at_line_start = 1;
      advance();
    } else if (peek(0) == ' ' || peek(0) == '\t' || peek(0) == '\r') {
      advance();
    } else if (peek(0) == '/' && peek(1) == '*') {
      skip_comment();
    } else if (peek(0) == '/' && peek(1) == '/') {
      while (position < source_length && peek(0) != '\n') advance();
    } else if (peek(0) == '#' && at_line_start) {
      advance();
      length = 0;
      while (is_letter(peek(0))) {
        if (length < WORD_MAX - 1) {
          word[length] = (char)peek(0);
          length++;
        }
        advance();
      }
      word[length] = 0;
      if (strcmp(word, "define") == 0) read_define();
      while (position < source_length && peek(0) != '\n') {
        if (peek(0) == '/' && peek(1) == '*') {
          skip_comment(); /* which may run on over several lines */
        } else {
          advance();
        }
      }
    } else {
      return;
    }
  }
}

/* The punctuators, longest first, separated by spaces. */
const char* punctuators =
    "<<= >>= && || == != <= >= << >> ++ -- += -= *= /= %= &= |= ^= -> "
    "+ - * / % = < > ! ~ & | ^ ( ) [ ] { } ; , ? : .";

/* Read the next token into token, token_text and token_value. */
void next(void) {
  int32_t length;
  int32_t index;
  int32_t start;
  skip_blanks();
  token_start = position;
  token_line = line;
  token_text[0] = 0;
  if (position >= source_length) {
    token = TOKEN_END;
    return;
  }
  if (is_letter(peek(0))) {
    length = 0;
    while (is_letter(peek(0)) || is_digit(peek(0))) {
      if (length < WORD_MAX - 1) {
        token_text[length] = (char)peek(0);
        length++;
      }
      advance();
    }
    token_text[length] = 0;
    token = TOKEN_WORD;
    return;
  }
  if (is_digit(peek(0))) {
    token = TOKEN_NUMBER;
    token_value = read_number();
    return;
  }
  if (peek(0) == '\'') {
    advance();
    token_value = peek(0);
    advance();
    if (token_value == '\\') token_value = (char)escape(); /* -128..127 */
    if (peek(0) != '\'') fail("bad character literal");
    advance();
    token = TOKEN_CHARACTER;
    return;
  }
  if (peek(0) == '"') {
    string_length = 0;
    while (peek(0) == '"') { /* adjacent literals are one string */
      advance();
      while (position < source_length && peek(0) != '"') {
        if (peek(0) == '\\') {
          advance();
          string_bytes[string_length] = (char)escape();
        } else {
          string_bytes[string_length] = (char)peek(0);
          advance();
        }
        string_length++;
      }
      advance();
      skip_blanks();
    }
    token = TOKEN_STRING;
    return;
  }
  /* A punctuator: the longest one in the list that matches here. */
  index = 0;
  while (punctuators[index] != 0) {
    start = index;
    length = 0;
    while (punctuators[index] != ' ' && punctuators[index] != 0) {
      length++;
      index++;
    }
    if (strncmp(&punctuators[start], &source[position], length) == 0) {
      strncpy(token_text, &punctuators[start], length);
      token_text[length] = 0;
      index = 0;
      while (index < length) {
        advance();
        index++;
      }
      token = TOKEN_PUNCT;
      return;
    }
    if (punctuators[index] == ' ') index++;
  }
  fail("unexpected character");
}

int32_t is(const char* text) {
  return (token == TOKEN_PUNCT || token == TOKEN_WORD) &&
         strcmp(token_text, text) == 0;
}

void expect(const char* text) {
  char message[TEXT_MAX];
  if (!is(text)) {
    strcpy(message, "expected ");
    strcpy(&message[9], text);
    fail(message);
  }
  next();
}

/* Move the lexer to a saved position and read the token there. */
void rewind_to(int32_t saved_position, int32_t saved_line) {
  position = saved_position;
  line = saved_line;
  next();
}

/* ---- symbols ---- */

void add_symbol(const char* name, int32_t kind, int32_t base, int32_t depth) {
  if (symbol_count >= SYMBOLS_MAX) fail("too many names");
  symbol_name[symbol_count] = names_length;
  append(names, &names_length, NAMES_MAX, name);
  names_length++; /* keep the NUL */
  symbol_kind[symbol_count] = kind;
  symbol_base[symbol_count] = base;
  symbol_depth[symbol_count] = depth;
  symbol_count_of[symbol_count] = 0;
  symbol_value[symbol_count] = 0;
  symbol_count++;
}

/* The newest symbol called name, or -1. */
int32_t find_symbol(const char* name) {
  int32_t index;
  index = symbol_count - 1;
  while (index >= 0) {
    if (strcmp(&names[symbol_name[index]], name) == 0) return index;
    index--;
  }
  return -1;
}

/* Bytes a base type takes; void's 1 makes void * arithmetic count bytes, as
   GNU C does. */
int32_t base_size(int32_t base) {
  if (base == BASE_INT16 || base == BASE_UINT16) return 2;
  if (base == BASE_INT32 || base == BASE_UINT32) return 4;
  return 1;
}

/* Bytes of one element a pointer of this type points at. */
int32_t element_size(int32_t base, int32_t depth) {
  if (depth > 1) return 4;
  return base_size(base);
}

int32_t symbol_bytes(int32_t index) {
  int32_t size;
  size = element_size(symbol_base[index], symbol_depth[index] + 1);
  if (symbol_count_of[index] > 0) return size * symbol_count_of[index];
  return size;
}

/* Write a type as C spells it ("uint32_t", "char *", "char[16]"). */
void type_name(int32_t base, int32_t depth, int32_t count, char* text) {
  char number[16];
  text[0] = 0;
  if (base == BASE_VOID) strcpy(text, "void");
  if (base == BASE_CHAR) strcpy(text, "char");
  if (base == BASE_INT8) strcpy(text, "int8_t");
  if (base == BASE_UINT8) strcpy(text, "uint8_t");
  if (base == BASE_INT16) strcpy(text, "int16_t");
  if (base == BASE_UINT16) strcpy(text, "uint16_t");
  if (base == BASE_INT32) strcpy(text, "int32_t");
  if (base == BASE_UINT32) strcpy(text, "uint32_t");
  if (depth > 0) strcpy(&text[strlen(text)], " ");
  while (depth > 0) {
    strcpy(&text[strlen(text)], "*");
    depth--;
  }
  if (count > 0) {
    decimal(count, number);
    strcpy(&text[strlen(text)], "[");
    strcpy(&text[strlen(text)], number);
    strcpy(&text[strlen(text)], "]");
  }
}

/* ---- the SYMBOL TABLE writer ---- */

void set_cell(int32_t row, int32_t column, const char* text) {
  int32_t offset;
  int32_t index;
  if (row >= ROWS_MAX ||
      (row < ROUTINE_ROW_FIRST && row == ROUTINE_ROW_FIRST - 1))
    fail("too many names for the SYMBOL TABLE");
  offset = (row * 6 + column) * CELL_MAX;
  index = 0;
  while (text[index] != 0 && index < CELL_MAX - 1) {
    cells[offset + index] = text[index];
    index++;
  }
  cells[offset + index] = 0;
}

void add_row(int32_t row,
             const char* name,
             const char* where,
             const char* type) {
  set_cell(row, 0, name);
  set_cell(row, 1, where);
  set_cell(row, 2, "—");
  set_cell(row, 3, type);
}

int32_t display_width(const char* text) {
  int32_t index;
  int32_t width;
  index = 0;
  width = 0;
  while (text[index] != 0) {
    if ((text[index] & 0xC0) != 0x80) width++; /* count UTF-8 lead bytes */
    index++;
  }
  return width;
}

void pad(char* buffer, int32_t* length, int32_t capacity, int32_t count) {
  while (count > 0) {
    append(buffer, length, capacity, " ");
    count--;
  }
}

/* Write a table's header and rows first..first+count-1 into code. */
void write_table(const char* title, int32_t first, int32_t count) {
  int32_t widths[6];
  int32_t column;
  int32_t row;
  int32_t width;
  const char* headers;
  char header[TEXT_MAX];
  int32_t offset;
  strcpy(header, "C variable");
  strcpy(&header[16], "memory addr");
  strcpy(&header[32], "register");
  strcpy(&header[48], "C type");
  strcpy(&header[64], "bytes");
  strcpy(&header[80], "role / notes");
  headers = header;
  column = 0;
  while (column < 6) {
    widths[column] = display_width(&headers[column * 16]);
    row = first;
    while (row < first + count) {
      width = display_width(&cells[(row * 6 + column) * CELL_MAX]);
      if (width > widths[column]) widths[column] = width;
      row++;
    }
    column++;
  }
  append(code, &code_length, CODE_MAX, "#  ");
  append(code, &code_length, CODE_MAX, title);
  append(code, &code_length, CODE_MAX, "\n#\n#  ");
  column = 0;
  while (column < 6) {
    append(code, &code_length, CODE_MAX, &headers[column * 16]);
    if (column < 5) {
      pad(code,
          &code_length,
          CODE_MAX,
          widths[column] - display_width(&headers[column * 16]));
      append(code, &code_length, CODE_MAX, " | ");
    }
    column++;
  }
  append(code, &code_length, CODE_MAX, "\n#  ");
  column = 0;
  while (column < 6) {
    width = widths[column];
    if (column == 5) width = 26;
    while (width > 0) {
      append(code, &code_length, CODE_MAX, "-");
      width--;
    }
    if (column < 5) append(code, &code_length, CODE_MAX, "-+-");
    column++;
  }
  append(code, &code_length, CODE_MAX, "\n");
  row = first;
  while (row < first + count) {
    append(code, &code_length, CODE_MAX, "#  ");
    column = 0;
    while (column < 6) {
      offset = (row * 6 + column) * CELL_MAX;
      append(code, &code_length, CODE_MAX, &cells[offset]);
      if (column < 5) {
        pad(code,
            &code_length,
            CODE_MAX,
            widths[column] - display_width(&cells[offset]));
        append(code, &code_length, CODE_MAX, " | ");
      }
      column++;
    }
    append(code, &code_length, CODE_MAX, "\n");
    row++;
  }
  append(code, &code_length, CODE_MAX, "#\n");
}

/* ---- emitting instructions ---- */

/* Start an instruction line. */
void op(const char* text) {
  strcpy(line_text, text);
  line_text_length = (int32_t)strlen(text);
  note_text[0] = 0;
  note_text_length = 0;
}

void op_text(const char* text) {
  strcpy(&line_text[line_text_length], text);
  line_text_length = line_text_length + (int32_t)strlen(text);
}

void op_number(int32_t value) {
  char number[16];
  decimal(value, number);
  op_text(number);
}

void note_number(int32_t value);

void note(const char* text) {
  strcpy(&note_text[note_text_length], text);
  note_text_length = note_text_length + (int32_t)strlen(text);
}

void note_number(int32_t value) {
  char number[16];
  decimal(value, number);
  note(number);
}

/* Finish the instruction line: add it to the current statement. */
void done(void) {
  append(statement, &statement_length, STATEMENT_MAX, "I");
  append(statement, &statement_length, STATEMENT_MAX, line_text);
  append(statement, &statement_length, STATEMENT_MAX, "\t");
  append(statement, &statement_length, STATEMENT_MAX, note_text);
  append(statement, &statement_length, STATEMENT_MAX, "\n");
}

/* An instruction with no operands to build. */
void emit(const char* text) {
  op(text);
  done();
}

void emit_label(const char* label) {
  append(statement, &statement_length, STATEMENT_MAX, "L");
  append(statement, &statement_length, STATEMENT_MAX, label);
  append(statement, &statement_length, STATEMENT_MAX, "\n");
}

/* Copy source[start..end) into text, each run of blanks as one space. */
void source_text(int32_t start, int32_t end, char* text, int32_t capacity) {
  int32_t length;
  int32_t blank;
  length = 0;
  blank = 0;
  while (start < end && length < capacity - 1) {
    if (source[start] == ' ' || source[start] == '\n' ||
        source[start] == '\t') {
      blank = 1;
    } else {
      if (blank && length > 0) {
        text[length] = ' ';
        length++;
      }
      blank = 0;
      text[length] = source[start];
      length++;
    }
    start++;
  }
  text[length] = 0;
}

/* Write the current statement's lines into code: each run of instructions
   between labels is joined by a bracket, the first run's first line
   carrying the C text. */
void flush(const char* c_text) {
  int32_t index;
  int32_t end;
  int32_t run_end;
  int32_t in_run;
  int32_t first_run;
  int32_t count;
  int32_t width;
  index = 0;
  first_run = 1;
  in_run = 0;
  while (index < statement_length) {
    end = index;
    while (statement[end] != '\n') end++;
    if (statement[index] == 'L') {
      statement[end] = 0;
      append(code, &code_length, CODE_MAX, &statement[index + 1]);
      append(code, &code_length, CODE_MAX, ":\n");
      in_run = 0;
    } else {
      /* Count this run's instructions, to know which line is last. */
      count = 0;
      run_end = index;
      while (run_end < statement_length && statement[run_end] == 'I') {
        while (statement[run_end] != '\n') run_end++;
        run_end++;
        count++;
      }
      while (index < run_end) {
        end = index;
        while (statement[end] != '\n') end++;
        statement[end] = 0;
        width = index + 1;
        while (statement[width] != '\t') width++;
        statement[width] = 0;
        append(code, &code_length, CODE_MAX, "        ");
        append(code, &code_length, CODE_MAX, &statement[index + 1]);
        pad(code,
            &code_length,
            CODE_MAX,
            COMMENT_COLUMN - 8 - display_width(&statement[index + 1]));
        if (COMMENT_COLUMN - 8 - display_width(&statement[index + 1]) < 1)
          append(code, &code_length, CODE_MAX, " ");
        if (count == 1) {
          append(code, &code_length, CODE_MAX, "# ");
          if (first_run) {
            append(code, &code_length, CODE_MAX, c_text);
          } else {
            append(code, &code_length, CODE_MAX, &statement[width + 1]);
          }
        } else if (!in_run) {
          append(code, &code_length, CODE_MAX, "# -.  ");
          if (first_run) {
            append(code, &code_length, CODE_MAX, c_text);
          } else {
            append(code, &code_length, CODE_MAX, &statement[width + 1]);
          }
          in_run = 1;
        } else if (end + 1 >= run_end) {
          append(code, &code_length, CODE_MAX, "# -'");
          if (statement[width + 1] != 0)
            append(code, &code_length, CODE_MAX, "  ");
          append(code, &code_length, CODE_MAX, &statement[width + 1]);
          in_run = 0;
        } else {
          append(code, &code_length, CODE_MAX, "#  |");
          if (statement[width + 1] != 0)
            append(code, &code_length, CODE_MAX, "  ");
          append(code, &code_length, CODE_MAX, &statement[width + 1]);
        }
        /* Trim trailing blanks from the line just written. */
        while (code[code_length - 1] == ' ') code_length--;
        append(code, &code_length, CODE_MAX, "\n");
        index = end + 1;
      }
      in_run = 0;
      first_run = 0;
      continue;
    }
    index = end + 1;
  }
  statement_length = 0;
  statement[0] = 0;
}

/* Flush the statement whose source runs from start to end. */
void flush_range(int32_t start, int32_t end) {
  char text[200];
  source_text(start, end, text, 200);
  flush(text);
}

/* Flush the statement whose source runs from start to the current token. */
void flush_source(int32_t start) { flush_range(start, token_start); }

/* Make a fresh label "kind_N" (with a suffix) in text. */
void make_label(const char* kind,
                int32_t number,
                const char* suffix,
                char* text) {
  char digits[16];
  strcpy(text, kind);
  strcpy(&text[strlen(text)], "_");
  decimal(number, digits);
  strcpy(&text[strlen(text)], digits);
  strcpy(&text[strlen(text)], suffix);
}

void push_t0(void) {
  emit("addiu $sp, $sp, -4");
  op("sw $t0, 0($sp)");
  note("push");
  done();
}

void pop_t1(void) {
  emit("lw $t1, 0($sp)");
  op("addiu $sp, $sp, 4");
  note("pop");
  done();
}

/* ---- expressions ---- */

void expression(void);

/* Load the parsed lvalue's value into $t0 (an array becomes its address). */
void load(void) {
  const char* load_op;
  load_op = "lw ";
  if (type_depth == 0) {
    if (type_base == BASE_CHAR || type_base == BASE_INT8) load_op = "lb ";
    if (type_base == BASE_UINT8) load_op = "lbu ";
    if (type_base == BASE_INT16) load_op = "lh ";
    if (type_base == BASE_UINT16) load_op = "lhu ";
  }
  if (place == PLACE_LOCAL) {
    if (type_is_array) {
      op("addiu $t0, $fp, ");
      op_number(symbol_value[place_symbol]);
      note("&");
      note(&names[symbol_name[place_symbol]]);
    } else {
      op(load_op);
      op_text("$t0, ");
      op_number(symbol_value[place_symbol]);
      op_text("($fp)");
      note(&names[symbol_name[place_symbol]]);
    }
    done();
  } else if (place == PLACE_GLOBAL) {
    if (type_is_array) {
      op("la $t0, ");
    } else {
      op(load_op);
      op_text("$t0, ");
    }
    op_text(&names[symbol_name[place_symbol]]);
    done();
  } else if (place == PLACE_ADDRESS) {
    if (!type_is_array) {
      op(load_op);
      op_text("$t0, 0($t0)");
      done();
    }
  }
  if (type_is_array) {
    type_depth++;
    type_is_array = 0;
  }
  place = PLACE_VALUE;
}

/* Store $t0 into the lvalue whose address is in $t1 (PLACE_ADDRESS) or
   whose slot is place_symbol; size from the lvalue's type. */
void store(int32_t target_place,
           int32_t target_symbol,
           int32_t base,
           int32_t depth) {
  const char* store_op;
  store_op = "sw ";
  if (depth == 0 && base_size(base) == 1) store_op = "sb ";
  if (depth == 0 && base_size(base) == 2) store_op = "sh ";
  op(store_op);
  if (target_place == PLACE_LOCAL) {
    op_text("$t0, ");
    op_number(symbol_value[target_symbol]);
    op_text("($fp)");
    note(&names[symbol_name[target_symbol]]);
  } else if (target_place == PLACE_GLOBAL) {
    op_text("$t0, ");
    op_text(&names[symbol_name[target_symbol]]);
  } else {
    op_text("$t0, 0($t1)");
  }
  done();
}

/* A string literal: its bytes go in .data, its address in $t0. */
/* The string literal just read, as .data under label, with its row in the
   global SYMBOL TABLE. */
void string_data(const char* label) {
  char where[TEXT_MAX];
  char number[16];
  char shown[CELL_MAX];
  char type[32];
  int32_t index;
  int32_t printable;
  int32_t shown_length;
  printable = 1;
  index = 0;
  while (index < string_length) {
    if ((string_bytes[index] < ' ' && string_bytes[index] != '\n' &&
         string_bytes[index] != '\t') ||
        string_bytes[index] == 127 || string_bytes[index] == '\\')
      printable = 0; /* spimulator reads "\\n" in .asciiz as \ then \n */
    index++;
  }
  append(data, &data_length, DATA_MAX, label);
  append(data, &data_length, DATA_MAX, ":");
  shown[0] = '"';
  shown_length = 1;
  if (printable) {
    append(data, &data_length, DATA_MAX, " .asciiz \"");
  } else {
    append(data, &data_length, DATA_MAX, " .byte ");
  }
  index = 0;
  while (index < string_length) {
    number[0] = string_bytes[index];
    number[1] = 0;
    if (!printable) {
      decimal(string_bytes[index], number);
      append(data, &data_length, DATA_MAX, number);
      append(data, &data_length, DATA_MAX, ", ");
    } else if (string_bytes[index] == '\n') {
      append(data, &data_length, DATA_MAX, "\\n");
    } else if (string_bytes[index] == '\t') {
      append(data, &data_length, DATA_MAX, "\\t");
    } else if (string_bytes[index] == '"' || string_bytes[index] == '\\') {
      append(data, &data_length, DATA_MAX, "\\");
      append(data, &data_length, DATA_MAX, number);
    } else {
      append(data, &data_length, DATA_MAX, number);
    }
    if (shown_length < CELL_MAX - 8) {
      if (string_bytes[index] == '\n') {
        shown[shown_length] = '\\';
        shown_length++;
        shown[shown_length] = 'n';
      } else if (string_bytes[index] < ' ' || string_bytes[index] == '|') {
        shown[shown_length] = '.';
      } else {
        shown[shown_length] = string_bytes[index];
      }
      shown_length++;
    }
    index++;
  }
  if (printable) {
    append(data, &data_length, DATA_MAX, "\"\n");
  } else {
    append(data, &data_length, DATA_MAX, "0\n");
  }
  shown[shown_length] = '"';
  shown[shown_length + 1] = 0;
  strcpy(type, "char[");
  decimal(string_length + 1, number);
  strcpy(&type[5], number);
  strcpy(&type[strlen(type)], "]");
  strcpy(where, label);
  strcpy(&where[strlen(where)], " (.data)");
  add_row(global_rows, shown, where, type);
  decimal(string_length + 1, number);
  set_cell(global_rows, 4, number);
  set_cell(global_rows, 5, "string literal");
  global_rows++;
}

void string_literal(void) {
  char label[LABEL_MAX];
  make_label("string", string_count, "", label);
  string_count++;
  string_data(label);
  op("la $t0, ");
  op_text(label);
  done();
  place = PLACE_VALUE;
  type_base = BASE_CHAR;
  type_depth = 1;
  type_is_array = 0;
}

/* The base type the current token names, if it is one of <stdint.h>'s and
   <stddef.h>'s names; -1 if not. */
int32_t sized_type(void) {
  if (is("int8_t")) return BASE_INT8;
  if (is("uint8_t")) return BASE_UINT8;
  if (is("int16_t")) return BASE_INT16;
  if (is("uint16_t")) return BASE_UINT16;
  if (is("int32_t")) return BASE_INT32;
  if (is("uint32_t") || is("size_t")) return BASE_UINT32;
  return -1;
}

/* Is the current token the first word of a type? */
int32_t is_type_word(void) {
  return sized_type() >= 0 || is("int") || is("char") || is("unsigned") ||
         is("long") || is("void") || is("const") || is("signed");
}

/* Read a type's base and the stars after it into type_base, type_depth. */
void read_type(void) {
  int32_t unsigned_seen;
  unsigned_seen = 0;
  type_base = BASE_INT32;
  while (is_type_word()) {
    if (sized_type() >= 0) type_base = sized_type();
    if (is("unsigned")) unsigned_seen = 1;
    if (is("char")) type_base = BASE_CHAR;
    if (is("void")) type_base = BASE_VOID;
    next();
  }
  if (unsigned_seen && type_base == BASE_CHAR) type_base = BASE_UINT8;
  if (unsigned_seen && type_base == BASE_INT32) type_base = BASE_UINT32;
  type_depth = 0;
  while (is("*") || is("const")) {
    if (is("*")) type_depth++;
    next();
  }
  type_is_array = 0;
}

/* os_brk(address), its argument in $a0: the new end of the heap, or the
   present one for 0.  spim's syscall 9 takes a byte count to add instead,
   and returns the old end. */
void os_brk_call(void) {
  char label[LABEL_MAX];
  label_number++;
  make_label("brk", label_number, "_end", label);
  op("move $t1, $a0");
  note("the end asked for");
  done();
  emit("li $a0, 0");
  op("li $v0, 9");
  note("syscall 9 = sbrk; adding 0 gives the present end");
  done();
  emit("syscall");
  emit("move $t0, $v0");
  op("beqz $t1, ");
  op_text(label);
  done();
  op("subu $a0, $t1, $t0");
  note("the bytes to add");
  done();
  emit("li $v0, 9");
  emit("syscall");
  emit("move $t0, $t1");
  emit_label(label);
  type_base = BASE_VOID;
  type_depth = 1;
}

/* A call: arguments pushed left to right, popped into $a0..$a3. */
void call(const char* name) {
  int32_t count;
  int32_t index;
  int32_t function;
  char callee[WORD_MAX];
  strcpy(callee, name);
  count = 0;
  next(); /* ( */
  while (!is(")")) {
    expression();
    load();
    count++;
    if (is(",")) {
      push_t0(); /* the last argument stays in $t0 */
      next();
    }
  }
  next();
  if (count > 4) fail("more than four arguments");
  if (count > 0) {
    op("move $a");
    op_number(count - 1);
    op_text(", $t0");
    note("argument ");
    note_number(count);
    done();
  }
  index = count - 2;
  while (index >= 0) {
    op("lw $a");
    op_number(index);
    op_text(", 0($sp)");
    note("argument ");
    note_number(index + 1);
    done();
    op("addiu $sp, $sp, 4");
    note("pop");
    done();
    index--;
  }
  type_base = BASE_INT32;
  type_depth = 0;
  type_is_array = 0;
  place = PLACE_VALUE;
  if (strcmp(callee, "print_string") == 0) {
    op("li $v0, 4");
    note("syscall 4 = print_string");
    done();
    emit("syscall");
    type_base = BASE_VOID;
    return;
  } else if (strcmp(callee, "print_int") == 0) {
    op("li $v0, 1");
    note("syscall 1 = print_int");
    done();
    emit("syscall");
    type_base = BASE_VOID;
    return;
  } else if (strcmp(callee, "print_char") == 0) {
    op("li $v0, 11");
    note("syscall 11 = print_char");
    done();
    emit("syscall");
    type_base = BASE_VOID;
    return;
  } else if (strcmp(callee, "read_char") == 0) {
    op("li $v0, 12");
    note("syscall 12 = read_char (-1 at EOF)");
    done();
  } else if (strcmp(callee, "os_exit") == 0) {
    op("li $v0, 17");
    note("syscall 17 = exit2 (status in $a0)");
    done();
    emit("syscall");
    type_base = BASE_VOID;
    return;
  } else if (strcmp(callee, "os_read") == 0) {
    emit("li $v0, 14");
  } else if (strcmp(callee, "os_write") == 0) {
    emit("li $v0, 15");
  } else if (strcmp(callee, "os_open") == 0) {
    emit("li $v0, 13");
  } else if (strcmp(callee, "os_close") == 0) {
    emit("li $v0, 16");
  } else if (strcmp(callee, "os_brk") == 0) {
    os_brk_call();
    return;
  } else if (strcmp(callee, "read_int_from_stdin") == 0) {
    op("li $v0, 5");
    note("syscall 5 = read_int");
    done();
    emit("syscall");
    op("sw $v0, 0($a0)");
    note("the number, through the pointer");
    done();
    op("move $t0, $a3");
    note("0, or not 0 at EOF");
    done();
    return;
  } else {
    op("jal ");
    op_text(callee);
    done();
    emit("move $t0, $v0");
    function = find_symbol(callee);
    if (function >= 0) {
      type_base = symbol_base[function];
      type_depth = symbol_depth[function];
    }
    return;
  }
  emit("syscall");
  emit("move $t0, $v0");
}

/* A use of `#define NAME EXPRESSION`: go back to the expression in the
   source, compile it here, and come back. */
void macro_use(int32_t macro) {
  int32_t saved_position;
  int32_t saved_line;
  int32_t saved_length;
  saved_position = token_start;
  saved_line = token_line;
  saved_length = source_length;
  position = symbol_value[macro];
  source_length = position; /* the expression ends with its line */
  while (source_length < saved_length && source[source_length] != '\n')
    source_length++;
  next();
  expression();
  load();
  if (token != TOKEN_END) fail("a #define must be one expression");
  source_length = saved_length;
  rewind_to(saved_position, saved_line);
}

/* A name: a constant's value, a call, a function's address, or a variable
   (left unloaded). */
void name_reference(void) {
  const char* limit;
  char name[WORD_MAX];
  char message[TEXT_MAX];
  int32_t index;
  strcpy(name, token_text);
  next();
  if (is("(")) {
    call(name);
    return;
  }
  limit = "";
  if (strcmp(name, "CHAR_MIN") == 0) limit = "-128";
  if (strcmp(name, "CHAR_MAX") == 0) limit = "127";
  if (strcmp(name, "INT_MIN") == 0 || strcmp(name, "INT32_MIN") == 0)
    limit = "-2147483648";
  if (strcmp(name, "INT_MAX") == 0 || strcmp(name, "INT32_MAX") == 0)
    limit = "2147483647";
  if (limit[0] != 0) {
    op("li $t0, ");
    op_text(limit);
    note(name);
    done();
    place = PLACE_VALUE;
    type_base = BASE_INT32;
    type_depth = 0;
    type_is_array = 0;
    return;
  }
  index = find_symbol(name);
  if (index < 0) {
    strcpy(message, "undeclared name ");
    strcpy(&message[strlen(message)], name);
    fail(message);
  }
  if (symbol_kind[index] == SYMBOL_MACRO) {
    macro_use(index);
    return;
  }
  if (symbol_kind[index] == SYMBOL_FUNCTION) {
    op("la $t0, ");
    op_text(name);
    note("the function's address");
    done();
    place = PLACE_VALUE;
    type_base = BASE_VOID;
    type_depth = 1;
    type_is_array = 0;
    return;
  }
  if (symbol_kind[index] == SYMBOL_CONSTANT) {
    op("li $t0, ");
    op_number(symbol_value[index]);
    note(name);
    done();
    place = PLACE_VALUE;
    type_base = BASE_INT32;
    type_depth = 0;
    type_is_array = 0;
    return;
  }
  place = PLACE_GLOBAL;
  if (symbol_kind[index] == SYMBOL_LOCAL) place = PLACE_LOCAL;
  place_symbol = index;
  type_base = symbol_base[index];
  type_depth = symbol_depth[index];
  type_is_array = symbol_count_of[index] > 0;
}

/* primary: a literal, a name, or ( expression ). */
void primary(void) {
  if (token == TOKEN_NUMBER || token == TOKEN_CHARACTER) {
    op("li $t0, ");
    op_number(token_value);
    done();
    next();
    place = PLACE_VALUE;
    type_base = BASE_INT32;
    type_depth = 0;
    type_is_array = 0;
  } else if (token == TOKEN_STRING) {
    string_literal();
    next();
  } else if (token == TOKEN_WORD) {
    name_reference();
  } else if (is("(")) {
    next();
    expression();
    expect(")");
  } else {
    fail("expected an expression");
  }
}

/* How far to shift left to multiply by the size of the element that a pointer
   of this type points at: 0 for 1 byte, 1 for 2, 2 for 4. */
int32_t element_shift(int32_t base, int32_t depth) {
  return element_size(base, depth) / 2;
}

/* Multiply the index in a register by the size of that element. */
void scale_index(const char* index_register, int32_t base, int32_t depth) {
  if (element_shift(base, depth) == 0) return;
  op("sll ");
  op_text(index_register);
  op_text(", ");
  op_text(index_register);
  op_text(", ");
  op_number(element_shift(base, depth));
  note("index * ");
  note_number(element_size(base, depth));
  done();
}

/* postfix: primary, then any number of [index]. */
void postfix(void) {
  int32_t base;
  int32_t depth;
  primary();
  while (is("[")) {
    next();
    load(); /* the array's address, or the pointer's value */
    base = type_base;
    depth = type_depth;
    push_t0();
    expression();
    load();
    if (depth > 0) {
      scale_index("$t0", base, depth);
      pop_t1();
    } else { /* 2[a] is a[2] */
      base = type_base;
      depth = type_depth;
      if (depth == 0) fail("* and [] need a pointer or an array");
      pop_t1();
      scale_index("$t1", base, depth);
    }
    op("addu $t0, $t1, $t0");
    note("address of the element");
    done();
    expect("]");
    place = PLACE_ADDRESS;
    type_base = base;
    type_depth = depth - 1;
    type_is_array = 0;
  }
}

/* Make the value in $t0 one that the type holds: keep its low byte or two,
   and extend them. */
void narrow(int32_t base, int32_t depth) {
  int32_t bits;
  char type[32];
  if (depth > 0 || base == BASE_VOID || base_size(base) == 4) return;
  type_name(base, 0, 0, type);
  bits = 32 - 8 * base_size(base);
  if (base == BASE_UINT8) {
    op("andi $t0, $t0, 255");
    note("keep the low byte: ");
  } else if (base == BASE_UINT16) {
    op("andi $t0, $t0, 65535");
    note("keep the low two bytes: ");
  } else {
    op("sll $t0, $t0, ");
    op_number(bits);
    done();
    op("sra $t0, $t0, ");
    op_number(bits);
    note("keep the low bytes, with their sign: ");
  }
  note(type);
  done();
}

/* unary: - ! ~ * & (type) sizeof, then postfix. */
void unary(void) {
  int32_t saved_position;
  int32_t saved_line;
  int32_t index;
  int32_t cast_base;
  int32_t cast_depth;
  if (is("-") || is("!") || is("~")) {
    if (is("-")) {
      next();
      unary();
      load();
      emit("negu $t0, $t0");
    } else if (is("!")) {
      next();
      unary();
      load();
      emit("seq $t0, $t0, $zero");
      type_base = BASE_INT32;
      type_depth = 0;
    } else {
      next();
      unary();
      load();
      emit("not $t0, $t0");
    }
    return;
  }
  if (is("*")) {
    next();
    unary();
    load();
    if (type_depth == 0) fail("* and [] need a pointer or an array");
    place = PLACE_ADDRESS;
    type_depth--;
    return;
  }
  if (is("&")) {
    next();
    unary();
    if (place == PLACE_LOCAL) {
      op("addiu $t0, $fp, ");
      op_number(symbol_value[place_symbol]);
      note("&");
      note(&names[symbol_name[place_symbol]]);
      done();
    } else if (place == PLACE_GLOBAL) {
      op("la $t0, ");
      op_text(&names[symbol_name[place_symbol]]);
      done();
    } else if (place != PLACE_ADDRESS) {
      fail("& needs a variable");
    }
    place = PLACE_VALUE;
    if (type_is_array) type_is_array = 0;
    type_depth++;
    return;
  }
  if (is("sizeof")) {
    next();
    saved_position = token_start;
    if (is("(")) next();
    if (is_type_word()) {
      read_type();
      index = element_size(type_base, type_depth + 1);
    } else {
      index = find_symbol(token_text);
      if (index < 0) fail("sizeof needs a declared name or a type");
      next();
      if (is("[")) { /* one element of an array: its index is not evaluated */
        next();
        if (token != TOKEN_NUMBER) fail("sizeof name[N] needs a number for N");
        next();
        expect("]");
        index = element_size(symbol_base[index], symbol_depth[index] + 1);
      } else {
        index = symbol_bytes(index);
      }
    }
    if (source[saved_position] == '(') expect(")");
    op("li $t0, ");
    op_number(index);
    note("sizeof");
    done();
    place = PLACE_VALUE;
    type_base = BASE_UINT32;
    type_depth = 0;
    type_is_array = 0;
    return;
  }
  if (is("(")) {
    saved_position = token_start;
    saved_line = token_line;
    next();
    if (is_type_word()) {
      read_type();
      cast_base = type_base;
      cast_depth = type_depth;
      expect(")");
      unary();
      if (cast_base == BASE_VOID && cast_depth == 0) {
        place = PLACE_VALUE; /* (void)name: nothing to evaluate */
        type_base = BASE_VOID;
        return;
      }
      load();
      narrow(cast_base, cast_depth);
      type_base = cast_base;
      type_depth = cast_depth;
      return;
    }
    rewind_to(saved_position, saved_line);
  }
  postfix();
}

/* Is the parsed value unsigned (for /, %, >>, and the comparisons)? */
int32_t is_unsigned_type(void) {
  return type_depth > 0 || type_base == BASE_UINT32;
}

/* Emit "OP $t0, $t1, $t0" for a binary operator, $t1 the left operand. */
void binary_op(const char* symbol, int32_t both_unsigned) {
  const char* mnemonic;
  mnemonic = "";
  if (strcmp(symbol, "+") == 0) mnemonic = "addu";
  if (strcmp(symbol, "-") == 0) mnemonic = "subu";
  if (strcmp(symbol, "*") == 0) mnemonic = "mul";
  if (strcmp(symbol, "/") == 0) mnemonic = "div";
  if (strcmp(symbol, "%") == 0) mnemonic = "rem";
  if (strcmp(symbol, "&") == 0) mnemonic = "and";
  if (strcmp(symbol, "|") == 0) mnemonic = "or";
  if (strcmp(symbol, "^") == 0) mnemonic = "xor";
  if (strcmp(symbol, "<<") == 0) mnemonic = "sllv";
  if (strcmp(symbol, ">>") == 0) mnemonic = "srav";
  if (strcmp(symbol, "==") == 0) mnemonic = "seq";
  if (strcmp(symbol, "!=") == 0) mnemonic = "sne";
  if (strcmp(symbol, "<") == 0) mnemonic = "slt";
  if (strcmp(symbol, "<=") == 0) mnemonic = "sle";
  if (strcmp(symbol, ">") == 0) mnemonic = "sgt";
  if (strcmp(symbol, ">=") == 0) mnemonic = "sge";
  if (both_unsigned) {
    if (strcmp(symbol, "/") == 0) mnemonic = "divu";
    if (strcmp(symbol, "%") == 0) mnemonic = "remu";
    if (strcmp(symbol, ">>") == 0) mnemonic = "srlv";
    if (strcmp(symbol, "<") == 0) mnemonic = "sltu";
    if (strcmp(symbol, "<=") == 0) mnemonic = "sleu";
    if (strcmp(symbol, ">") == 0) mnemonic = "sgtu";
    if (strcmp(symbol, ">=") == 0) mnemonic = "sgeu";
  }
  op(mnemonic);
  if (strcmp(symbol, "<<") == 0 || strcmp(symbol, ">>") == 0) {
    op_text(" $t0, $t1, $t0"); /* sllv rd, rt, rs: rt shifted by rs */
  } else {
    op_text(" $t0, $t1, $t0");
  }
  note("left ");
  note(symbol);
  note(" right");
  done();
}

/* The binary operator levels, tightest first; level 0 is unary. */
int32_t operator_level(void) {
  if (token != TOKEN_PUNCT) return 0;
  if (is("*") || is("/") || is("%")) return 1;
  if (is("+") || is("-")) return 2;
  if (is("<<") || is(">>")) return 3;
  if (is("<") || is("<=") || is(">") || is(">=")) return 4;
  if (is("==") || is("!=")) return 5;
  if (is("&")) return 6;
  if (is("^")) return 7;
  if (is("|")) return 8;
  return 0;
}

/* Operators at level and tighter: left operand pushed, right in $t0. */
void binary(int32_t level) {
  char symbol[4];
  int32_t left_base;
  int32_t left_depth;
  int32_t left_unsigned;
  int32_t use_unsigned;
  int32_t is_sum;
  if (level == 0) {
    unary();
    return;
  }
  binary(level - 1);
  while (operator_level() == level) {
    strcpy(symbol, token_text);
    next();
    load();
    left_base = type_base;
    left_depth = type_depth;
    left_unsigned = is_unsigned_type();
    push_t0();
    binary(level - 1);
    load();
    is_sum = strcmp(symbol, "+") == 0 || strcmp(symbol, "-") == 0;
    use_unsigned = left_unsigned || is_unsigned_type();
    if (level == 3) use_unsigned = left_unsigned; /* a shift: only the left */
    if (is_sum && left_depth > 0 && type_depth == 0)
      scale_index("$t0", left_base, left_depth);
    pop_t1();
    if (is_sum && left_depth == 0 && type_depth > 0)
      scale_index("$t1", type_base, type_depth);
    binary_op(symbol, use_unsigned);
    if (is_sum && left_depth > 0 && type_depth > 0) {
      if (element_shift(left_base, left_depth) > 0) {
        op("sra $t0, $t0, ");
        op_number(element_shift(left_base, left_depth));
        note("bytes to elements");
        done();
      }
      type_base = BASE_INT32; /* pointer - pointer */
      type_depth = 0;
    } else if (is_sum && left_depth > 0) {
      type_base = left_base; /* pointer + integer */
      type_depth = left_depth;
    } else if (is_sum && type_depth > 0) {
      type_is_array = 0; /* integer + pointer: the type is the right one's */
    } else {
      type_base = BASE_INT32;
      if (level < 4 || level > 5) {
        if (use_unsigned) type_base = BASE_UINT32;
      }
      type_depth = 0;
    }
    place = PLACE_VALUE;
  }
}

/* && and ||: the right operand is evaluated only when it decides. */
void logical(int32_t is_or) {
  char false_label[LABEL_MAX];
  char end_label[LABEL_MAX];
  int32_t number;
  if (is_or) {
    logical(0);
  } else {
    binary(8);
  }
  while ((is_or && is("||")) || (!is_or && is("&&"))) {
    next();
    load();
    label_number++;
    number = label_number;
    if (is_or) {
      make_label("or", number, "_true", false_label);
      make_label("or", number, "_end", end_label);
      op("bnez $t0, ");
    } else {
      make_label("and", number, "_false", false_label);
      make_label("and", number, "_end", end_label);
      op("beqz $t0, ");
    }
    op_text(false_label);
    done();
    if (is_or) {
      logical(0);
    } else {
      binary(8);
    }
    load();
    emit("sne $t0, $t0, $zero");
    op("j ");
    op_text(end_label);
    done();
    emit_label(false_label);
    if (is_or) {
      emit("li $t0, 1");
    } else {
      emit("li $t0, 0");
    }
    emit_label(end_label);
    type_base = BASE_INT32;
    type_depth = 0;
    place = PLACE_VALUE;
  }
}

void expression(void) { logical(1); }

/* ---- statements ---- */

void statement_or_block(void);

/* An expression statement: an assignment, a compound assignment, ++ or
   --, or a call (its value dropped), ending at terminator (";", or ")"
   for a for loop's step). */
void expression_statement(const char* terminator) {
  int32_t target_place;
  int32_t target_symbol;
  int32_t target_base;
  int32_t target_depth;
  char symbol[4];
  int32_t start;
  int32_t end;
  int32_t step;
  int32_t use_unsigned;
  start = token_start;
  if (is("++") || is("--")) {
    strcpy(symbol, token_text);
    next();
    unary();
  } else {
    unary();
    symbol[0] = 0;
    if (is("++") || is("--")) {
      strcpy(symbol, token_text);
      next();
    }
  }
  if (symbol[0] == 0 && !is("=") &&
      !(token == TOKEN_PUNCT && token_text[1] == '=' && token_text[0] != '=' &&
        token_text[0] != '!' && token_text[0] != '<' && token_text[0] != '>') &&
      !is("<<=") && !is(">>=")) {
    if (place != PLACE_VALUE && type_base != BASE_VOID)
      fail("a statement must assign or call");
    end = token_start + (int32_t)strlen(terminator);
    if (is(")")) end = token_start;
    expect(terminator);
    flush_range(start, end);
    return;
  }
  if (place == PLACE_VALUE) fail("assignment needs a variable");
  target_place = place;
  target_symbol = place_symbol;
  target_base = type_base;
  target_depth = type_depth;
  if (place == PLACE_ADDRESS) push_t0(); /* the element's address */
  if (symbol[0] != 0) {
    load();
    op("addiu $t0, $t0, ");
    step = 1;
    if (target_depth > 0) step = element_size(target_base, target_depth);
    if (symbol[0] == '-') step = -step;
    op_number(step);
    done();
  } else if (is("=")) {
    next();
    expression();
    load();
  } else {
    strcpy(symbol, token_text);
    symbol[strlen(symbol) - 1] = 0; /* "+=" -> "+" */
    next();
    load();
    push_t0();
    expression();
    load();
    if (target_depth > 0) scale_index("$t0", target_base, target_depth);
    pop_t1();
    use_unsigned = target_base == BASE_UINT32;
    if (symbol[0] != '<' && symbol[0] != '>' && is_unsigned_type())
      use_unsigned = 1; /* a shift looks only at the variable */
    binary_op(symbol, use_unsigned);
  }
  if (target_place == PLACE_ADDRESS) pop_t1();
  store(target_place, target_symbol, target_base, target_depth);
  end = token_start + (int32_t)strlen(terminator);
  if (is(")")) end = token_start;
  expect(terminator);
  flush_range(start, end);
}

/* Branch to label when $t0 is zero (the test failed). */
void branch_if_false(const char* label) {
  op("beqz $t0, ");
  op_text(label);
  done();
}

void jump(const char* label, const char* comment) {
  op("j ");
  op_text(label);
  done();
  flush(comment);
}

void if_statement(void) {
  char else_label[LABEL_MAX];
  char end_label[LABEL_MAX];
  int32_t start;
  int32_t number;
  label_number++;
  number = label_number;
  make_label("if", number, "_else", else_label);
  make_label("if", number, "_end", end_label);
  start = token_start;
  next();
  expect("(");
  expression();
  load();
  if (!is(")")) fail("expected )");
  branch_if_false(else_label);
  next();
  flush_source(start);
  statement_or_block();
  if (is("else")) {
    jump(end_label, "(skip the else)");
    emit_label(else_label);
    flush("");
    next();
    statement_or_block();
  } else {
    emit_label(else_label);
    flush("");
    return;
  }
  emit_label(end_label);
  flush("");
}

void push_loop(const char* break_label, const char* continue_label) {
  if (loop_depth >= LOOPS_MAX) fail("loops nested too deeply");
  strcpy(&break_labels[loop_depth * LABEL_MAX], break_label);
  strcpy(&continue_labels[loop_depth * LABEL_MAX], continue_label);
  loop_depth++;
}

void while_statement(void) {
  char top_label[LABEL_MAX];
  char end_label[LABEL_MAX];
  int32_t start;
  int32_t number;
  label_number++;
  number = label_number;
  make_label("while", number, "_top", top_label);
  make_label("while", number, "_end", end_label);
  start = token_start;
  emit_label(top_label);
  next();
  expect("(");
  expression();
  load();
  if (!is(")")) fail("expected )");
  branch_if_false(end_label);
  next();
  flush_source(start);
  push_loop(end_label, top_label);
  statement_or_block();
  loop_depth--;
  jump(top_label, "(back to the test)");
  emit_label(end_label);
  flush("");
}

void do_statement(void) {
  char top_label[LABEL_MAX];
  char test_label[LABEL_MAX];
  char end_label[LABEL_MAX];
  int32_t start;
  int32_t number;
  label_number++;
  number = label_number;
  make_label("do", number, "_top", top_label);
  make_label("do", number, "_test", test_label);
  make_label("do", number, "_end", end_label);
  emit_label(top_label);
  flush("");
  next();
  push_loop(end_label, test_label);
  statement_or_block();
  loop_depth--;
  start = token_start;
  emit_label(test_label);
  expect("while");
  expect("(");
  expression();
  load();
  if (!is(")")) fail("expected )");
  op("bnez $t0, ");
  op_text(top_label);
  done();
  next();
  expect(";");
  emit_label(end_label);
  flush_source(start);
}

/* for (init; test; step) body: the step is compiled after the body by
   going back to it in the source. */
void for_statement(void) {
  char test_label[LABEL_MAX];
  char step_label[LABEL_MAX];
  char end_label[LABEL_MAX];
  int32_t start;
  int32_t number;
  int32_t step_position;
  int32_t step_line;
  int32_t depth;
  int32_t after_position;
  int32_t after_line;
  label_number++;
  number = label_number;
  make_label("for", number, "_test", test_label);
  make_label("for", number, "_step", step_label);
  make_label("for", number, "_end", end_label);
  next();
  expect("(");
  if (!is(";")) {
    expression_statement(";"); /* reads the ; and writes the init */
  } else {
    next();
  }
  start = token_start;
  emit_label(test_label);
  if (!is(";")) {
    expression();
    load();
    branch_if_false(end_label);
  }
  expect(";");
  flush_source(start);
  /* Skip the step: find the ) that closes the for. */
  step_position = token_start;
  step_line = token_line;
  depth = 0;
  while (!(depth == 0 && is(")"))) {
    if (token == TOKEN_END) fail("unfinished for");
    if (is("(")) depth++;
    if (is(")")) depth--;
    next();
  }
  next();
  push_loop(end_label, step_label);
  statement_or_block();
  loop_depth--;
  after_position = token_start;
  after_line = token_line;
  emit_label(step_label);
  flush("");
  rewind_to(step_position, step_line);
  if (!is(")")) expression_statement(")");
  jump(test_label, "(back to the test)");
  emit_label(end_label);
  flush("");
  rewind_to(after_position, after_line);
}

void return_statement(void) {
  int32_t start;
  char label[LABEL_MAX];
  start = token_start;
  next();
  if (!is(";")) {
    expression();
    load();
    if (type_base != function_base || type_depth != function_depth)
      narrow(function_base, function_depth);
    emit("move $v0, $t0");
  }
  strcpy(label, function_name);
  strcpy(&label[strlen(label)], "_return");
  op("j ");
  op_text(label);
  done();
  expect(";");
  flush_source(start);
}

void statement_or_block(void) {
  int32_t start;
  if (is("{")) {
    next();
    while (!is("}")) {
      if (token == TOKEN_END) fail("missing }");
      statement_or_block();
    }
    next();
    return;
  }
  if (is_type_word() || is("static")) {
    fail("declarations go at the top of the function, before any statement");
  }
  if (is("if")) {
    if_statement();
  } else if (is("while")) {
    while_statement();
  } else if (is("do")) {
    do_statement();
  } else if (is("for")) {
    for_statement();
  } else if (is("return")) {
    return_statement();
  } else if (is("break") || is("continue")) {
    if (loop_depth == 0) fail("break or continue outside a loop");
    start = token_start;
    op("j ");
    if (is("break")) {
      op_text(&break_labels[(loop_depth - 1) * LABEL_MAX]);
    } else {
      op_text(&continue_labels[(loop_depth - 1) * LABEL_MAX]);
    }
    done();
    next();
    expect(";");
    flush_source(start);
  } else if (is(";")) {
    next();
  } else if (is("switch") || is("goto") || is("struct") || is("enum") ||
             is("typedef") || is("union") || is("float") || is("double")) {
    fail("not in SpimC (tasks/reference/spimc-subset.md)");
  } else {
    expression_statement(";");
  }
}

/* ---- declarations ---- */

/* After a type: a name, and [N] for an array; the symbol is added. At file
   scope the array may be [], which takes its length from its initializer. */
void declarator(int32_t kind) {
  char name[WORD_MAX];
  int32_t count;
  int32_t constant;
  if (token != TOKEN_WORD) fail("expected a name");
  strcpy(name, token_text);
  next();
  add_symbol(name, kind, type_base, type_depth);
  if (is("[")) {
    next();
    count = token_value;
    if (is("]") && kind == SYMBOL_GLOBAL) {
      count = UNSIZED;
    } else if (token == TOKEN_WORD) {
      constant = find_symbol(token_text);
      if (constant < 0 || symbol_kind[constant] != SYMBOL_CONSTANT)
        fail("an array length must be a number or a #define");
      count = symbol_value[constant];
    } else if (token != TOKEN_NUMBER) {
      fail("an array length must be a number or a #define");
    }
    if (count != UNSIZED) next();
    expect("]");
    if (is("[")) fail("arrays have one dimension in SpimC");
    symbol_count_of[symbol_count - 1] = count;
  }
}

/* Round up to a multiple of 4. */
int32_t word_round(int32_t bytes) { return (bytes + 3) / 4 * 4; }

/* The type and role cells of a routine's or the global table's row. */
void describe(int32_t row, int32_t symbol, const char* role) {
  char text[CELL_MAX];
  char number[16];
  type_name(symbol_base[symbol],
            symbol_depth[symbol],
            symbol_count_of[symbol],
            text);
  set_cell(row, 3, text);
  decimal(symbol_bytes(symbol), number);
  set_cell(row, 4, number);
  set_cell(row, 5, role);
}

/* A local's frame slot and its row in the routine's table. */
void place_local(int32_t symbol, int32_t* used, const char* role) {
  char where[32];
  *used = *used + word_round(symbol_bytes(symbol));
  symbol_value[symbol] = -*used;
  decimal(-*used, where);
  strcpy(&where[strlen(where)], "($fp)");
  set_cell(ROUTINE_ROW_FIRST + routine_rows, 0, &names[symbol_name[symbol]]);
  set_cell(ROUTINE_ROW_FIRST + routine_rows, 1, where);
  set_cell(ROUTINE_ROW_FIRST + routine_rows, 2, "—");
  describe(ROUTINE_ROW_FIRST + routine_rows, symbol, role);
  routine_rows++;
}

void bookkeeping_row(const char* name,
                     const char* where,
                     const char* type,
                     const char* role) {
  add_row(ROUTINE_ROW_FIRST + routine_rows, name, where, type);
  set_cell(ROUTINE_ROW_FIRST + routine_rows, 4, "4");
  set_cell(ROUTINE_ROW_FIRST + routine_rows, 5, role);
  routine_rows++;
}

/* A function definition, its name and return type already read. */
void function_definition(const char* name,
                         int32_t return_base,
                         int32_t return_depth) {
  int32_t parameters;
  int32_t used;
  int32_t index;
  int32_t first_local;
  int32_t initializer_count;
  int32_t initializer_starts[64];
  int32_t initializer_lines[64];
  int32_t initializer_symbols[64];
  int32_t start;
  int32_t saved_position;
  int32_t saved_line;
  char title[TEXT_MAX];
  add_symbol(name, SYMBOL_FUNCTION, return_base, return_depth);
  global_symbol_count = symbol_count;
  strcpy(function_name, name);
  function_base = return_base;
  function_depth = return_depth;
  if (strcmp(name, "_start") == 0 || strcmp(name, "my_main") == 0)
    strcpy(function_name, "main");
  routine_rows = 0;
  loop_depth = 0;
  bookkeeping_row("(saved $ra)", "-4($fp)", "code addr", "return address");
  bookkeeping_row("(saved $fp)",
                  "-8($fp)",
                  "frame ptr",
                  "caller's frame pointer");
  used = 8;
  parameters = 0;
  first_local = symbol_count;
  next(); /* ( */
  if (is("void")) next();
  while (!is(")")) {
    read_type();
    declarator(SYMBOL_LOCAL);
    if (symbol_count_of[symbol_count - 1] > 0)
      fail("a parameter cannot be an array: write a pointer");
    place_local(symbol_count - 1, &used, "parameter");
    parameters++;
    if (is(",")) next();
  }
  next();
  if (parameters > 4) fail("more than four parameters");
  if (is(";")) { /* a declaration only: the name is known from here on */
    symbol_count = global_symbol_count;
    next();
    return;
  }
  expect("{");
  /* The declarations at the top of the body lay out the frame. */
  initializer_count = 0;
  while (is_type_word() || is("static")) {
    if (is("static"))
      fail("SpimC has no static local: declare it at file scope");
    start = token_start;
    read_type();
    declarator(SYMBOL_LOCAL);
    place_local(symbol_count - 1, &used, "local");
    if (is(",")) fail("one name per declaration in SpimC");
    if (is("=")) {
      initializer_starts[initializer_count] = start;
      initializer_lines[initializer_count] = token_line;
      initializer_symbols[initializer_count] = symbol_count - 1;
      initializer_count++;
      while (!is(";")) next();
    }
    expect(";");
  }
  frame_size = word_round(used);
  if (frame_size % 8 != 0) frame_size = frame_size + 4;
  /* The routine's header: its SYMBOL TABLE, then the prologue. */
  if (!text_started) {
    append(code, &code_length, CODE_MAX, "\n        .text\n");
    text_started = 1;
  }
  if (strcmp(function_name, "main") == 0)
    append(code, &code_length, CODE_MAX, "        .globl main\n");
  append(code, &code_length, CODE_MAX, "\n");
  strcpy(title, "SYMBOL TABLE (routine: ");
  strcpy(&title[strlen(title)], function_name);
  strcpy(&title[strlen(title)], ")");
  write_table(title, ROUTINE_ROW_FIRST, routine_rows);
  append(code, &code_length, CODE_MAX, function_name);
  append(code, &code_length, CODE_MAX, ":\n");
  op("addiu $sp, $sp, -");
  op_number(frame_size);
  done();
  op("sw $ra, ");
  op_number(frame_size - 4);
  op_text("($sp)");
  note("save $ra -> -4($fp)");
  done();
  op("sw $fp, ");
  op_number(frame_size - 8);
  op_text("($sp)");
  note("save the caller's $fp -> -8($fp)");
  done();
  op("addiu $fp, $sp, ");
  op_number(frame_size);
  note("$fp = top of our frame");
  done();
  index = 0;
  while (index < parameters) {
    op("sw $a");
    op_number(index);
    op_text(", ");
    op_number(symbol_value[first_local + index]);
    op_text("($fp)");
    note(&names[symbol_name[first_local + index]]);
    done();
    index++;
  }
  flush("prologue: build the frame");
  /* The initializers run first, in order, as assignments. */
  index = 0;
  while (index < initializer_count) {
    saved_position = token_start;
    saved_line = token_line;
    rewind_to(initializer_starts[index], initializer_lines[index]);
    read_type();
    next(); /* the name */
    expect("=");
    expression();
    load();
    place_symbol = initializer_symbols[index];
    store(PLACE_LOCAL,
          place_symbol,
          symbol_base[place_symbol],
          symbol_depth[place_symbol]);
    start = initializer_starts[index];
    flush_range(start, token_start + 1);
    rewind_to(saved_position, saved_line);
    index++;
  }
  while (!is("}")) {
    if (token == TOKEN_END) fail("missing }");
    statement_or_block();
  }
  symbol_count = global_symbol_count; /* before next() reads a #define */
  next();
  strcpy(title, function_name);
  strcpy(&title[strlen(title)], "_return");
  emit_label(title);
  emit("lw $ra, -4($fp)");
  emit("move $sp, $fp");
  emit("lw $fp, -8($sp)");
  emit("jr $ra");
  flush("epilogue: pop the frame and return");
}

void global_row(int32_t symbol);

/* A file-scope variable, its type and name read: its .data entry. */
void global_variable(int32_t symbol) {
  char number[16];
  int32_t count;
  int32_t element;
  int32_t negative;
  char label[LABEL_MAX];
  /* Every file-scope variable starts on a word boundary, so an int32_t after
     a string or a char array is aligned for lw and sw. */
  append(data, &data_length, DATA_MAX, "        .align 2\n");
  if (is("=")) {
    next();
    if (token == TOKEN_STRING && symbol_count_of[symbol] > 0) {
      string_data(&names[symbol_name[symbol]]); /* char name[] = "..." */
      set_cell(global_rows - 1, 0, &names[symbol_name[symbol]]);
      if (symbol_count_of[symbol] == UNSIZED)
        symbol_count_of[symbol] = string_length + 1;
      describe(global_rows - 1, symbol, "string literal");
      if (symbol_count_of[symbol] > string_length + 1) {
        append(data, &data_length, DATA_MAX, "        .space ");
        decimal(symbol_count_of[symbol] - string_length - 1, number);
        append(data, &data_length, DATA_MAX, number);
        append(data, &data_length, DATA_MAX, "\n");
      }
      next();
      return;
    }
    if (token == TOKEN_STRING) { /* const char *name = "..." */
      make_label("string", string_count, "", label);
      string_count++;
      string_data(label);
      append(data, &data_length, DATA_MAX, &names[symbol_name[symbol]]);
      append(data, &data_length, DATA_MAX, ": .word ");
      append(data, &data_length, DATA_MAX, label);
      append(data, &data_length, DATA_MAX, "\n");
      next();
      global_row(symbol);
      return;
    }
    append(data, &data_length, DATA_MAX, &names[symbol_name[symbol]]);
    append(data, &data_length, DATA_MAX, ":");
    element = element_size(symbol_base[symbol], symbol_depth[symbol] + 1);
    if (element == 1) {
      append(data, &data_length, DATA_MAX, " .byte ");
    } else if (element == 2) {
      append(data, &data_length, DATA_MAX, " .half ");
    } else {
      append(data, &data_length, DATA_MAX, " .word ");
    }
    count = 0;
    if (is("{")) next();
    while (!is(";") && !is("}")) {
      if (is("(")) { /* a cast: the table's own type decides */
        next();
        while (is_type_word() || is("*")) next();
        expect(")");
      }
      negative = is("-");
      if (negative) next();
      if (token == TOKEN_WORD) {
        element = find_symbol(token_text);
        if (element < 0 || symbol_kind[element] == SYMBOL_MACRO ||
            (symbol_kind[element] == SYMBOL_GLOBAL &&
             symbol_count_of[element] == 0))
          fail("an initializer must be a constant or an array's name");
        token_value = symbol_value[element];
      } else if (token != TOKEN_NUMBER && token != TOKEN_CHARACTER) {
        fail("an initializer must be a constant or an array's name");
      }
      if (negative) token_value = -token_value;
      if (count > 0) append(data, &data_length, DATA_MAX, ", ");
      if (token == TOKEN_WORD && symbol_kind[element] != SYMBOL_CONSTANT) {
        append(data, &data_length, DATA_MAX, token_text); /* its address */
      } else {
        decimal(token_value, number);
        append(data, &data_length, DATA_MAX, number);
      }
      count++;
      next();
      if (is(",")) next();
    }
    if (is("}")) next();
    append(data, &data_length, DATA_MAX, "\n");
    if (symbol_count_of[symbol] == UNSIZED) symbol_count_of[symbol] = count;
    if (symbol_count_of[symbol] > count) {
      append(data, &data_length, DATA_MAX, "        .space ");
      decimal((symbol_count_of[symbol] - count) *
                  element_size(symbol_base[symbol], symbol_depth[symbol] + 1),
              number);
      append(data, &data_length, DATA_MAX, number);
      append(data, &data_length, DATA_MAX, "\n");
    }
  } else {
    if (symbol_count_of[symbol] == UNSIZED)
      fail("an array written [] needs an initializer");
    append(data, &data_length, DATA_MAX, &names[symbol_name[symbol]]);
    append(data, &data_length, DATA_MAX, ": .space ");
    decimal(word_round(symbol_bytes(symbol)), number);
    append(data, &data_length, DATA_MAX, number);
    append(data, &data_length, DATA_MAX, "\n");
  }
  global_row(symbol);
}

/* A file-scope variable's row in the global SYMBOL TABLE. */
void global_row(int32_t symbol) {
  char where[TEXT_MAX];
  strcpy(where, &names[symbol_name[symbol]]);
  strcpy(&where[strlen(where)], " (.data)");
  set_cell(global_rows, 0, &names[symbol_name[symbol]]);
  set_cell(global_rows, 1, where);
  set_cell(global_rows, 2, "—");
  describe(global_rows, symbol, "file scope");
  global_rows++;
}

/* A constant whose #define is in a header, which spimcc does not read. */
void header_constant(const char* name, int32_t value) {
  add_symbol(name, SYMBOL_CONSTANT, BASE_INT32, 0);
  symbol_value[symbol_count - 1] = value;
}

void header_constants(void) {
  header_constant("true", 1);
  header_constant("false", 0);
  header_constant("NULL", 0);
  header_constant("STDIN", 0);
  header_constant("STDOUT", 1);
  header_constant("STDERR", 2);
  /* spim hands the open flags to Linux, so they are Linux's. */
  header_constant("OS_O_RDONLY", 0);
  header_constant("OS_O_WRONLY", 1);
  header_constant("OS_O_CREAT", 64);
  header_constant("OS_O_TRUNC", 512);
}

/* The file: declarations of variables and functions. */
void translation_unit(void) {
  char name[WORD_MAX];
  int32_t base;
  int32_t depth;
  int32_t start;
  int32_t start_line;
  next();
  while (token != TOKEN_END) {
    if (is("__attribute__")) {
      next();
      expect("(");
      expect("(");
      next();
      expect(")");
      expect(")");
    }
    if (is("static")) next();
    if (!is_type_word()) fail("expected a declaration");
    read_type();
    base = type_base;
    depth = type_depth;
    if (token != TOKEN_WORD) fail("expected a name");
    strcpy(name, token_text);
    start = token_start;
    start_line = token_line;
    next();
    if (is("(")) {
      function_definition(name, base, depth);
      continue;
    }
    rewind_to(start, start_line);
    type_base = base;
    type_depth = depth;
    declarator(SYMBOL_GLOBAL);
    global_variable(symbol_count - 1);
    if (is(",")) fail("one name per declaration in SpimC");
    expect(";");
    global_symbol_count = symbol_count;
  }
}

__attribute__((noreturn)) void _start(void) {
  int32_t c;
  int32_t text_end;
  c = read_char();
  while (c != -1) {
    if (source_length >= SOURCE_MAX - 1) fail("source too large");
    source[source_length] = (char)c;
    source_length++;
    c = read_char();
  }
  line = 1;
  header_constants();
  translation_unit();
  text_end = code_length;
  if (global_rows == 0) {
    add_row(0, "(none)", "—", "—");
    set_cell(0, 4, "—");
    set_cell(0, 5, "no file-scope data");
    global_rows = 1;
  }
  write_table("SYMBOL TABLE (global)", 0, global_rows);
  print_string(
      "# Compiled by spimcc (examples/src/lang/spimcc) from SpimC.\n#\n");
  print_string(&code[text_end]);
  print_string("\n        .data\n");
  print_string(data);
  code[text_end] = 0;
  print_string(code);
  os_exit(0);
}
