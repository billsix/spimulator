/* How the text of the explanation pages, and a 32-bit value, are written.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#ifndef GUI_PAGE_TEXT_H
#define GUI_PAGE_TEXT_H

#include <stddef.h>
#include <stdint.h>

/* A run of a paragraph that is drawn one way. */
typedef struct {
  const char* text;
  size_t length;
  const char* page; /* the page it links to, or null */
  size_t page_length;
  bool strong; /* `code`, **strong** and *emphasis* alike */
} text_piece;

/* Take the next piece off the front of *PARAGRAPH.  Returns false at its
   end. */
[[nodiscard]] bool next_piece(const char** paragraph, text_piece* piece);

typedef enum {
  FORM_DECIMAL,
  FORM_HEX,
  FORM_BINARY,
  FORM_CHARACTERS /* the first byte in memory comes first */
} value_form;

constexpr int FORM_COUNT = 4;
extern const char* const form_names[FORM_COUNT];

/* VALUE in FORM, written to OUT. */
constexpr int VALUE_TEXT_SIZE = 48;
const char* write_value(uint32_t value,
                        value_form form,
                        char out[static VALUE_TEXT_SIZE]);

#endif
