/* Text that grows at its end, always NUL-terminated.  Zero-initialize it.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#ifndef GUI_TEXT_BUFFER_H
#define GUI_TEXT_BUFFER_H

#include <stddef.h>

typedef struct {
  char* text; /* null until something is added; see text_of */
  size_t length;
  size_t capacity;
} text_buffer;

/* Add LENGTH bytes. */
void text_append(text_buffer* buffer, const char* bytes, size_t length);
/* Add LENGTH bytes as valid UTF-8: U+FFFD stands for each part that is not,
   as Python's bytes.decode("utf-8", "replace") has it.  Returns how many
   characters that came to. */
size_t text_append_utf8(text_buffer* buffer, const char* bytes, size_t length);
[[gnu::format(printf, 2, 3)]] void text_append_format(text_buffer* buffer,
                                                      const char* format,
                                                      ...);
/* Empty it, keeping its room. */
void text_clear(text_buffer* buffer);
/* The text; "" before anything was added. */
const char* text_of(const text_buffer* buffer);

#endif
