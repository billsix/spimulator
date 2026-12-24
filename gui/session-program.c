/* spimulator-c-session COMMANDS: run session commands from a file and print
   each answer as a line of JSON.  The Python port's
   `python3 -m spimulator_gui.trace` and the Rust port's
   `spimulator-session` do the same, and port/harness/compare_sessions.py
   compares the three.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "session.h"
#include "session-json.h"

int main(int argc, char** argv) {
  if (argc != 2) {
    fprintf(stderr, "usage: spimulator-c-session COMMANDS\n");
    return 2;
  }
  text_buffer commands = {};
  {
    FILE* const file = fopen(argv[1], "r");
    if (file == nullptr) {
      perror(argv[1]);
      return 2;
    }
    char chunk[4096];
    size_t length = 0;
    while ((length = fread(chunk, 1, sizeof chunk, file)) > 0)
      text_append(&commands, chunk, length);
    /* Closed before a program runs, so that the first file it opens has the
       number it has on the command line. */
    fclose(file);
  }
  session_initialize();
  text_buffer answer = {};
  char* rest = commands.text;
  while (rest != nullptr && *rest != '\0') {
    const char* const line = strsep(&rest, "\n");
    text_clear(&answer);
    if (!session_command(line, &answer)) {
      text_clear(&answer);
      text_append(&answer, "{\"error\":", strlen("{\"error\":"));
      json_append_string(&answer, line);
      text_append(&answer, "}", 1);
    }
    puts(text_of(&answer));
  }
  free(answer.text);
  free(commands.text);
  return 0;
}
