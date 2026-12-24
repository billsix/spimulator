/* Text that grows at its end.  See text-buffer.h.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#include "text-buffer.h"

#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "spim-utils.h"

/* Make room for LENGTH more bytes and the NUL. */
static void reserve(text_buffer* buffer, size_t length) {
  const size_t needed = buffer->length + length + 1;
  if (needed <= buffer->capacity) return;
  size_t capacity = buffer->capacity == 0 ? 256 : buffer->capacity;
  while (capacity < needed) capacity *= 2;
  buffer->text = reallocate_or_exit(buffer->text, capacity);
  buffer->capacity = capacity;
}

void text_append(text_buffer* buffer, const char* bytes, size_t length) {
  reserve(buffer, length);
  if (length > 0) memcpy(buffer->text + buffer->length, bytes, length);
  buffer->length += length;
  buffer->text[buffer->length] = '\0';
}

/* The length of the UTF-8 character at BYTES, of which LENGTH bytes are
   there; or, negated, the length of the part of one that is wrong there. */
static int character_length(const unsigned char* bytes, size_t length) {
  const unsigned char first = bytes[0];
  int wanted = 0;
  /* What the second byte may be: narrower than any continuation byte after
     the first bytes that could begin an overlong form, a surrogate, or a
     value over U+10FFFF. */
  unsigned char low = 0x80;
  unsigned char high = 0xbf;
  if (first < 0x80) {
    return 1;
  } else if (first >= 0xc2 && first <= 0xdf) {
    wanted = 2;
  } else if (first >= 0xe0 && first <= 0xef) {
    wanted = 3;
    if (first == 0xe0) low = 0xa0;
    if (first == 0xed) high = 0x9f;
  } else if (first >= 0xf0 && first <= 0xf4) {
    wanted = 4;
    if (first == 0xf0) low = 0x90;
    if (first == 0xf4) high = 0x8f;
  } else {
    return -1;
  }
  for (int i = 1; i < wanted; i++) {
    if ((size_t)i >= length || bytes[i] < low || bytes[i] > high) return -i;
    low = 0x80;
    high = 0xbf;
  }
  return wanted;
}

size_t text_append_utf8(text_buffer* buffer, const char* bytes, size_t length) {
  size_t characters = 0;
  size_t at = 0;
  while (at < length) {
    const int found =
        character_length((const unsigned char*)bytes + at, length - at);
    if (found > 0) {
      text_append(buffer, bytes + at, (size_t)found);
      at += (size_t)found;
    } else {
      text_append(buffer, "\xef\xbf\xbd", 3); /* U+FFFD */
      at += (size_t)-found;
    }
    characters++;
  }
  return characters;
}

void text_append_format(text_buffer* buffer, const char* format, ...) {
  va_list arguments;
  va_start(arguments, format);
  va_list again;
  va_copy(again, arguments);
  const int length = vsnprintf(nullptr, 0, format, arguments);
  va_end(arguments);
  if (length > 0) {
    reserve(buffer, (size_t)length);
    vsnprintf(buffer->text + buffer->length, (size_t)length + 1, format, again);
    buffer->length += (size_t)length;
  }
  va_end(again);
}

void text_clear(text_buffer* buffer) {
  buffer->length = 0;
  if (buffer->text != nullptr) buffer->text[0] = '\0';
}

const char* text_of(const text_buffer* buffer) {
  return buffer->text != nullptr ? buffer->text : "";
}
