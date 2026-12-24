/* The user's own programs.  See programs.h.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#include "programs.h"

#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#ifdef __EMSCRIPTEN__
#include <emscripten.h>
#endif

#include "spim-utils.h"

static const char* program_path(const char* name) {
  static char path[4096];
  snprintf(path, sizeof path, "%s/%s", PROGRAMS_DIRECTORY, name);
  return path;
}

/* Make the directory and those it is in. */
static void make_directory(void) {
  char path[] = PROGRAMS_DIRECTORY;
  for (char* slash = strchr(path + 1, '/'); slash != nullptr;
       slash = strchr(slash + 1, '/')) {
    *slash = '\0';
    /* It may be there; if it cannot be made, writing the file says so. */
    (void)mkdir(path, 0777);
    *slash = '/';
  }
  (void)mkdir(path, 0777);
}

#ifdef __EMSCRIPTEN__
/* clang-format off */
/* Copy the directory to the browser's storage, which gui/web/page.js mounted
   there.  It goes on while the page does. */
EM_JS(void, keep_programs, (void), {
  FS.syncfs(false, (error) => {
    if (error) console.error("the browser did not keep the files", error);
  });
})

EM_JS(void, download_file, (const char* path, const char* name), {
  const link = document.createElement("a");
  link.href = URL.createObjectURL(new Blob([FS.readFile(UTF8ToString(path))]));
  link.download = UTF8ToString(name);
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 1000);
})

EM_JS(void, upload_files, (const char* directory), {
  const folder = UTF8ToString(directory);
  const chooser = document.createElement("input");
  chooser.type = "file";
  chooser.multiple = true;
  chooser.onchange = async () => {
    for (const file of chooser.files) {
      FS.writeFile(folder + "/" + file.name, new Uint8Array(await file.arrayBuffer()));
    }
    keep_programs();
  };
  chooser.click();
})
/* clang-format on */

void download_program(const char* name) {
  download_file(program_path(name), name);
}

void upload_programs(void) {
  make_directory();
  upload_files(PROGRAMS_DIRECTORY);
}
#else
/* The directory is the user's own, and stays. */
static void keep_programs(void) {}
#endif

bool save_program(const char* name, const char* text) {
  make_directory();
  FILE* const file = fopen(program_path(name), "w");
  if (file == nullptr) return false;
  const bool written = fputs(text, file) >= 0;
  const bool closed = fclose(file) == 0;
  keep_programs();
  return written && closed;
}

static int compare_names(const void* one, const void* other) {
  return strcmp(*(char* const*)one, *(char* const*)other);
}

const char* const* list_programs(int* count) {
  static char** names;
  static int name_count;
  for (int i = 0; i < name_count; i++) free(names[i]);
  name_count = 0;
  DIR* const directory = opendir(PROGRAMS_DIRECTORY);
  if (directory != nullptr) {
    for (const struct dirent* entry = readdir(directory); entry != nullptr;
         entry = readdir(directory)) {
      if (entry->d_name[0] == '.') continue;
      names =
          reallocate_or_exit(names, (size_t)(name_count + 1) * sizeof(*names));
      names[name_count] = strdup(entry->d_name);
      if (names[name_count] != nullptr) name_count++;
    }
    closedir(directory);
  }
  if (name_count > 0)
    qsort(names, (size_t)name_count, sizeof(*names), compare_names);
  *count = name_count;
  return (const char* const*)names;
}

bool has_program(const char* name) {
  return access(program_path(name), F_OK) == 0;
}
