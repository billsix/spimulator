/* libstr.c — naive string and memory primitives.
 *
 * Adapted from musl libc src/string/ (one function per musl
 * source file, consolidated here into one file to mirror the
 * bundled libstr.asm).
 *   musl:    https://musl.libc.org/
 *   License: MIT — see LICENSE-musl in this directory.
 *
 * Each function is the naive byte-at-a-time version — musl's
 * production code does word-at-a-time copies, alignment
 * shuffling, and (for strstr, which we don't port) Two-Way
 * matching.  Those are faster but bury the idea; the whole point
 * of a teaching library is that the C here and the MIPS in
 * libstr.asm are the SAME small algorithm you can hold in your
 * head at once.
 */

#include "libstr.h"

/* strlen — count bytes up to (not including) the NUL sentinel.
 *
 * THE foundational byte loop: walk a second pointer forward until
 * it lands on the terminator, then the distance is the length. */
size_t strlen(const char* string) {
  const char* p = string;
  while (*p) {
    p++;
  }
  return (size_t)(p - string);
}

/* strcmp — three-way compare of two NUL-terminated strings.
 *
 * Walk both in lockstep while the bytes match and the left isn't
 * NUL.  The loop exits on the first differing byte OR at a shared
 * NUL; either way the byte difference is the answer.  Casting to
 * unsigned char makes the sign well-defined for high bytes.  Most
 * students reach for `if (left<right) return -1; ...`; musl's single
 * subtraction is shorter and returns the same sign. */
int strcmp(const char* left, const char* right) {
  while (*left && *left == *right) {
    left++;
    right++;
  }
  return (unsigned char)*left - (unsigned char)*right;
}

/* strncmp — strcmp bounded by a byte count.
 *
 * Same lockstep loop, plus a counter: stop after count bytes and
 * report equal.  If we run off the count with everything matched,
 * the strings are equal for the compared prefix. */
int strncmp(const char* left, const char* right, size_t count) {
  while (count && *left && *left == *right) {
    left++;
    right++;
    count--;
  }
  if (count == 0) {
    return 0;
  }
  return (unsigned char)*left - (unsigned char)*right;
}

/* strcpy — copy source (including its NUL) into destination; return
 * destination.
 *
 * The byte loop with the copy done inside the condition: the
 * assignment's value is the byte just written, so the loop stops
 * right after copying the NUL. */
char* strcpy(char* destination, const char* source) {
  char* d = destination;
  while ((*d++ = *source++)) {
  }
  return destination;
}

/* strncpy — copy at most count bytes; NUL-pad the remainder.
 *
 * Two phases: copy while there is source and budget, then fill
 * the rest of the count bytes with NUL.  The gotcha strncpy is famous
 * for: if source is count bytes or longer, destination gets NO terminator. */
char* strncpy(char* destination, const char* source, size_t count) {
  char* d = destination;
  while (count && *source) {
    *d++ = *source++;
    count--;
  }
  while (count) {
    *d++ = '\0';
    count--;
  }
  return destination;
}

/* strchr — first occurrence of c in string, or NULL; the NUL matches.
 *
 * Byte search that returns a pointer instead of a count.  Like
 * musl, searching for '\0' returns the address of the
 * terminator rather than NULL. */
char* strchr(const char* string, int character) {
  char ch = (char)character;
  while (*string) {
    if (*string == ch) {
      return (char*)string;
    }
    string++;
  }
  if (ch == '\0') {
    return (char*)string;
  }
  return NULL;
}

/* memchr — first byte equal to `byte` within the first count bytes of memory.
 *
 * strchr's bounded cousin: no NUL sentinel, a count governs the
 * walk, and bytes are compared as unsigned char. */
void* memchr(const void* memory, int byte, size_t count) {
  const unsigned char* p = memory;
  unsigned char ch = (unsigned char)byte;
  while (count) {
    if (*p == ch) {
      return (void*)p;
    }
    p++;
    count--;
  }
  return NULL;
}

/* memcpy — copy count bytes from source to destination; return destination.
 *
 * The count-driven copy loop.  Undefined if the regions overlap
 * — that is exactly what memmove exists to handle. */
void* memcpy(void* destination, const void* source, size_t count) {
  unsigned char* d = destination;
  const unsigned char* s = source;
  while (count) {
    *d++ = *s++;
    count--;
  }
  return destination;
}

/* memset — write byte into the first count bytes of memory; return memory.
 *
 * The count-driven fill loop — the zero-init/clear primitive. */
void* memset(void* memory, int byte, size_t count) {
  unsigned char* p = memory;
  unsigned char v = (unsigned char)byte;
  while (count) {
    *p++ = v;
    count--;
  }
  return memory;
}

/* memmove — like memcpy, but correct when the regions overlap.
 *
 * The direction check IS the lesson: when destination is below source, a
 * forward (low-to-high) copy is safe; when destination is above source, we
 * must copy backward (high-to-low) so a byte isn't overwritten
 * before it is read.  Get this wrong and the overlapping case
 * scrambles bytes. */
void* memmove(void* destination, const void* source, size_t count) {
  unsigned char* d = destination;
  const unsigned char* s = source;
  if (d < s) {
    while (count) {
      *d++ = *s++;
      count--;
    }
  } else {
    while (count) {
      count--;
      d[count] = s[count];
    }
  }
  return destination;
}
