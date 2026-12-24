/* The session's commands as text, and its data as JSON: what
   port/harness/compare_sessions.py compares between the engines.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#ifndef GUI_SESSION_JSON_H
#define GUI_SESSION_JSON_H

#include "text-buffer.h"

/* Do one command: a word and its arguments, separated by tabs, as
   port/python/spimulator_gui/session.py's `command` reads them.  `open`
   takes the files, then `--`, then the program's arguments; `input` adds
   the newline.  Adds the answer to ANSWER as one line of JSON, without a
   newline.  Returns false, adding nothing, when there is no such command
   or an argument is wrong. */
[[nodiscard]] bool session_command(const char* line, text_buffer* answer);

/* Add TEXT to BUFFER as a JSON string. */
void json_append_string(text_buffer* buffer, const char* text);

#endif
