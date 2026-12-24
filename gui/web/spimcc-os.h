/* The system calls of examples/src/os.h, for the compiler that runs in a
   page.  That header has inline assembly for real processors, which
   WebAssembly does not have; this one is included before it
   (gui/web/page.mk) and takes its place.  spimcc-os.js has the bodies.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#ifndef OS_H
#define OS_H

#include <stddef.h>
#include <stdint.h>

#define ALWAYS_INLINE __attribute__((always_inline))
#define STDIN 0
#define STDOUT 1
#define STDERR 2
#define END_OF_FILE 0

int32_t os_read(int32_t file_descriptor, void* buffer, size_t length);
int32_t os_write(int32_t file_descriptor, const void* buffer, size_t length);
__attribute__((noreturn)) void os_exit(int32_t status);

#endif
