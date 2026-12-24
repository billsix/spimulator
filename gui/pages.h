/* The explanation pages and the lists of demos.  gui/pages.c, which holds
   them, is written by tools/gen_gui_pages.py (`make generate`) with the
   files the other two front ends read (port/gui/pages.json, demos.json).
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#ifndef GUI_PAGES_H
#define GUI_PAGES_H

/* One explanation.  A link in its text is written [[id|words]]. */
typedef struct {
  const char* id; /* "instr:lw", "reg:sp", "term:stack" */
  const char* title;
  const char* summary;           /* one sentence */
  const char* const* paragraphs; /* null after the last */
  const char* const* cells;      /* the table, row by row; row 0 is its heads */
  int row_count;                 /* 0 for no table */
  int column_count;
  const char* const* see; /* the ids of related pages; null after the last */
} explanation_page;

/* In the order of their ids (strcmp). */
extern const explanation_page explanation_pages[];
extern const int explanation_page_count;

/* The page ID, or null. */
const explanation_page* find_page(const char* id);

/* One example program and how it is started. */
typedef struct {
  const char* topic;
  const char* name;
  const char* const* files; /* in examples/src */
  int file_count;
  const char* const* arguments;
  int argument_count;
} demo_program;

extern const demo_program demo_programs[];
extern const int demo_program_count;

/* One example in SpimC, which spimcc can compile, and how it is started. */
typedef struct {
  const char* topic;
  const char* file; /* in examples/src */
  const char* const* arguments;
  int argument_count;
} c_program;

extern const c_program c_programs[];
extern const int c_program_count;

#endif
