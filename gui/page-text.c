/* How the text of the explanation pages, and a 32-bit value, are written.
   See page-text.h.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#include "page-text.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "pages.h"

static int compare_id_to_page(const void* id, const void* page) {
  return strcmp(id, ((const explanation_page*)page)->id);
}

const explanation_page* find_page(const char* id) {
  return bsearch(id,
                 explanation_pages,
                 (size_t)explanation_page_count,
                 sizeof explanation_pages[0],
                 compare_id_to_page);
}

static bool is_word(char c) {
  return isalnum((unsigned char)c) || c == '_' || (unsigned char)c >= 0x80;
}

/* Set *PIECE to the marked piece that starts at TEXT, and return what comes
   after it; null when none starts there.  BEFORE is the character before
   TEXT, or a space. */
static const char* marked_piece(const char* text,
                                char before,
                                text_piece* piece) {
  if (strncmp(text, "[[", 2) == 0) {
    const char* const bar = strchr(text, '|');
    const char* const end = strstr(text, "]]");
    if (bar == nullptr || end == nullptr || end < bar) return nullptr;
    *piece = (text_piece){.text = bar + 1,
                          .length = (size_t)(end - bar - 1),
                          .page = text + 2,
                          .page_length = (size_t)(bar - text - 2)};
    return end + 2;
  } else if (text[0] == '`') {
    const char* const end = strchr(text + 1, '`');
    if (end == nullptr || end == text + 1) return nullptr;
    *piece = (text_piece){.text = text + 1,
                          .length = (size_t)(end - text - 1),
                          .strong = true};
    return end + 1;
  } else if (strncmp(text, "**", 2) == 0) {
    const char* const end = strstr(text + 2, "**");
    if (end == nullptr || end == text + 2) return nullptr;
    *piece = (text_piece){.text = text + 2,
                          .length = (size_t)(end - text - 2),
                          .strong = true};
    return end + 2;
  } else if (text[0] == '*') {
    /* A star counts only against a word, so the C text "rs * rt" is left
       alone. */
    const char* const end = strchr(text + 1, '*');
    if (end == nullptr || end - text < 3 || is_word(before) || before == '(' ||
        !is_word(text[1]) || !is_word(end[-1]) || is_word(end[1]))
      return nullptr;
    *piece = (text_piece){.text = text + 1,
                          .length = (size_t)(end - text - 1),
                          .strong = true};
    return end + 1;
  } else {
    return nullptr;
  }
}

bool next_piece(const char** paragraph, text_piece* piece) {
  const char* const start = *paragraph;
  if (*start == '\0') return false;
  text_piece marked = {};
  char before = ' ';
  const char* at = start;
  const char* after = nullptr;
  while (*at != '\0' &&
         (after = marked_piece(at, before, &marked)) == nullptr) {
    before = *at;
    at++;
  }
  if (after != nullptr && at == start) {
    *piece = marked;
    *paragraph = after;
  } else {
    /* The plain text before the next marked piece, or the end. */
    *piece = (text_piece){.text = start, .length = (size_t)(at - start)};
    *paragraph = at;
  }
  return true;
}

const char* const form_names[FORM_COUNT] = {
    [FORM_DECIMAL] = "decimal",
    [FORM_HEX] = "hex",
    [FORM_BINARY] = "binary",
    [FORM_CHARACTERS] = "characters",
};

const char* write_value(uint32_t value,
                        value_form form,
                        char out[static VALUE_TEXT_SIZE]) {
  switch (form) {
    case FORM_HEX:
      snprintf(out, VALUE_TEXT_SIZE, "0x%08x", value);
      break;
    case FORM_BINARY: {
      size_t length = 0;
      for (int bit = 31; bit >= 0; bit--) {
        out[length++] = (value >> bit & 1) != 0 ? '1' : '0';
        if (bit % 4 == 0 && bit != 0) out[length++] = ' ';
      }
      out[length] = '\0';
      break;
    }
    case FORM_CHARACTERS:
      for (int i = 0; i < 4; i++) {
        const unsigned int byte = value >> (8 * i) & 0xff;
        out[i] = byte >= 32 && byte < 127 ? (char)byte : '.';
      }
      out[4] = '\0';
      break;
    case FORM_DECIMAL:
    default:
      snprintf(out, VALUE_TEXT_SIZE, "%d", (int32_t)value);
      break;
  }
  return out;
}
