/* The user's own programs: the files of one directory, PROGRAMS_DIRECTORY,
   which the build sets.  In a browser it is kept in that browser's storage,
   so the files are still there when the page is opened again.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#ifndef GUI_PROGRAMS_H
#define GUI_PROGRAMS_H

#include <stddef.h>

/* Write TEXT to the file NAME, with the directory if need be.  Returns
   false when it cannot be written. */
[[nodiscard]] bool save_program(const char* name, const char* text);

/* The names of the files, in order, and sets *COUNT.  They are valid until
   the next call. */
const char* const* list_programs(int* count);

/* True when the user has a file NAME. */
bool has_program(const char* name);

#ifdef __EMSCRIPTEN__
/* Hand the file NAME to the browser, which saves it as a download. */
void download_program(const char* name);
/* Let the user choose files of theirs to put in the directory. */
void upload_programs(void);
#endif

#endif
