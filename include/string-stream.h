/* SPIM S20 MIPS simulator.
  Append-only output stream convertable to a string.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#ifndef STRING_STREAM_H
#define STRING_STREAM_H

#include <stdio.h>

/* Backed by POSIX open_memstream (POSIX.1-2008): a FILE* whose writes
   grow a malloc'd, NUL-terminated buffer.  Zero-initialized (static)
   str_streams work without an explicit stream_initialize — every entry point
   lazily creates the stream on first use. */
typedef struct string_stream {
  FILE* stream; /* nullptr until first use */
  char* buffer; /* owned by the stream until stream_take_string */
  size_t size;  /* bytes written, updated on flush */
} string_stream;

void stream_initialize(string_stream* stream);
void stream_clear(string_stream* stream);
void stream_erase(string_stream* stream, int count);
int stream_length(string_stream* stream);
[[nodiscard]] char* stream_to_string(string_stream* stream);
[[nodiscard]] char* stream_take_string(string_stream* stream);
[[gnu::format(printf, 2, 3)]] void stream_printf(string_stream* stream,
                                                 const char* format,
                                                 ...);

#endif
