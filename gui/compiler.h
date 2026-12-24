/* Compile SpimC, and load what comes of it.  SpimC is the part of C that
   spimcc accepts (examples/src/lang/spimcc,
   tasks/reference/spimc-subset.md).
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#ifndef GUI_COMPILER_H
#define GUI_COMPILER_H

#include "session.h"
#include "text-buffer.h"

/* Compile the C in SOURCE_FILE to assembly in ASSEMBLY_FILE.  Returns false
   when it is not SpimC: MESSAGE then has what the compiler said about it,
   and *LINE the line it is on (0 when it is on none). */
[[nodiscard]] bool compile_spimc(const char* source_file,
                                 const char* assembly_file,
                                 text_buffer* message,
                                 int* line);

/* Load ASSEMBLY_FILE as session_open does, with the shared files of
   examples/src whose routines it calls (print_uint, strlen) before it. */
void open_with_shared_files(const char* assembly_file,
                            int argument_count,
                            const char* const* arguments);

/* Which line of the C in SOURCE each statement of FILE, its compiled
   assembly, comes from: an element for each of FILE's lines, 0 where no
   statement (or the rest of one after a label) starts.  Free it. */
[[nodiscard]] int* find_c_lines(const char* source, const session_file* file);

/* Add the file PATH to TEXT; false when it cannot be read. */
[[nodiscard]] bool read_file(const char* path, text_buffer* text);

#endif
