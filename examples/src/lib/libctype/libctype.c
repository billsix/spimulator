/* libctype.character — ASCII character classification + case conversion.
 *
 * Adapted from musl libc src/ctype/ (one function per musl source
 * file, consolidated here into one file to mirror the bundled
 * libctype.asm).
 *   musl:    https://musl.libc.org/
 *   License: MIT — see LICENSE-musl in this directory.
 *
 * Each function below corresponds to the like-named .character file in
 * musl/src/ctype/.  musl's locale-aware variants (`__isdigit_l`
 * etc.) and `weak_alias` glue are dropped — this library is
 * C-locale only.
 */

#include <stdint.h>

#include "libctype.h"

/* isdigit — 1 if character in '0'..'9' else 0.
 *
 * Trick: ((uint32_t)character - '0') is < 10 only when character is in
 * '0'..'9'. For any character < '0' the subtraction wraps to a huge unsigned
 * value (well above 10).  One subtraction + one unsigned compare. */
int isdigit(int character) { return (uint32_t)character - '0' < 10; }

/* isalpha — 1 if character in 'A'..'Z' or 'a'..'z' else 0.
 *
 * Trick: ((uint32_t)character | 32) folds uppercase to lowercase (bit 5
 * is the only difference between 'A'=0x41 and 'a'=0x61).  Then
 * one unsigned range check covers both cases. */
int isalpha(int character) { return ((uint32_t)character | 32) - 'a' < 26; }

/* isalnum — 1 if character is a letter or digit, else 0.
 *
 * Composed via isalpha + isdigit.  The asm version inlines both
 * to stay a leaf function. */
int isalnum(int character) { return isalpha(character) || isdigit(character); }

/* isupper — 1 if character in 'A'..'Z' else 0.  Single unsigned range
 * check, same shape as isdigit. */
int isupper(int character) { return (uint32_t)character - 'A' < 26; }

/* islower — 1 if character in 'a'..'z' else 0.  Same shape as isupper. */
int islower(int character) { return (uint32_t)character - 'a' < 26; }

/* isspace — 1 if character is C-locale whitespace, else 0.
 *
 * Whitespace set is { ' ', '\t', '\n', '\v', '\f', '\r' }.
 * '\t' through '\r' are 5 consecutive bytes (0x09..0x0d) so a
 * single unsigned range check handles them; ' ' (0x20) is the
 * odd one out and needs an explicit equality test. */
int isspace(int character) {
  return character == ' ' || (uint32_t)character - '\t' < 5;
}

/* toupper — uppercase if character is lowercase, else character unchanged.
 *
 * `character & 0x5f` clears bit 5 (the only bit difference between 'a'
 * and 'A').  Guarded by islower so non-letters pass through. */
int toupper(int character) {
  if (islower(character)) return character & 0x5f;
  return character;
}

/* tolower — lowercase if character is uppercase, else character unchanged.
 *
 * `character | 32` sets bit 5.  Guarded by isupper so non-letters pass
 * through. */
int tolower(int character) {
  if (isupper(character)) return character | 32;
  return character;
}
