/* SPIM S20 MIPS simulator.
   Definitions for the SPIM S20.
   SPDX-License-Identifier: BSD-3-Clause
   See LICENSE in the project root for full text. */

#ifndef SPIM_H
#define SPIM_H

/* This declaration must match the endianness of the machine SPIM is running on.
   You CANNOT set SPIM to simulate a different endianness than the machine that
   executes it.  meson.build auto-detects host endianness and defines
   SPIM_BIGENDIAN when needed; little-endian is the default (and matches every
   common host: x86, ARM, RISC-V, Apple Silicon). */

#ifndef SPIM_BIGENDIAN
#define SPIM_LITTLE_ENDIAN
#endif

/* spim simulates a 32-bit MIPS, so register and memory words must be
   exactly 32 bits wide regardless of host word size.  Use the fixed-width
   integer types from <stdint.h>. */

#include <limits.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>

typedef union {
  int integer;
  void* pointer;
} integer_or_pointer_union;

static inline bool strings_equal(const char* left, const char* right) {
  return strcmp(left, right) == 0;
}

/* Sign-extend the low 16 bits of x to a 32-bit signed integer.
   Casting through int16_t lets the compiler emit a single movsx. */
static inline int32_t sign_ex(int value) { return (int32_t)(int16_t)value; }

/* MIN/MAX/ROUND macros use C23-standardized typeof to capture each
   argument into a local before comparing, so the arguments are
   evaluated exactly once even when they have side effects.  Macros
   rather than functions because they need to be polymorphic across
   int / memory_address / size_t / etc.  GNU statement-expression form
   (allowed by c_std=gnu23); the __extension__ keyword silences
   -Wpedantic's complaint about ISO C not allowing braced-groups in
   expressions. */

#ifdef MIN /* Some systems define these in system includes */
#undef MIN
#endif
#ifdef MAX
#undef MAX
#endif
#define MIN(A, B)                              \
  __extension__({                              \
    const typeof(A) _spim_a_ = (A);            \
    const typeof(B) _spim_b_ = (B);            \
    _spim_a_ < _spim_b_ ? _spim_a_ : _spim_b_; \
  })

#define MAX(A, B)                              \
  __extension__({                              \
    const typeof(A) _spim_a_ = (A);            \
    const typeof(B) _spim_b_ = (B);            \
    _spim_a_ > _spim_b_ ? _spim_a_ : _spim_b_; \
  })

/* Round V to next greatest B boundary (B must be a power of two). */
#define ROUND_UP(V, B)                                        \
  __extension__({                                             \
    const typeof(V) _spim_v_ = (V);                           \
    const typeof(V) _spim_b_ = (typeof(V))(B);                \
    (typeof(V))((_spim_v_ + _spim_b_ - 1) & ~(_spim_b_ - 1)); \
  })

#define ROUND_DOWN(V, B)                       \
  __extension__({                              \
    const typeof(V) _spim_v_ = (V);            \
    const typeof(V) _spim_b_ = (typeof(V))(B); \
    (typeof(V))(_spim_v_ & ~(_spim_b_ - 1));   \
  })

constexpr int kilo = 1024;
constexpr int mega = kilo * kilo;

/* Type of a memory address.  Must be a 32-bit quantity to match MIPS.  */

typedef uint32_t memory_address;

constexpr int BYTES_PER_WORD = 4; /* On the MIPS processor */

/* Sizes of memory segments. */

constexpr int TEXT_SIZE = 256 * kilo;       /* Initial text segment.  1/4 MB */
constexpr int KERNEL_TEXT_SIZE = 64 * kilo; /* Initial k_text segment.  64 KB */

/* The data segment must be larger than 64K since we immediately grab
   64K for the small data segment pointed to by $gp. The data segment is
   expanded by an sbrk system call. */
constexpr int DATA_SIZE = 256 * kilo;       /* Initial data segment.  1/4 MB */
constexpr int DATA_LIMIT = mega;            /* Max data segment.  1 MB */
constexpr int KERNEL_DATA_SIZE = 64 * kilo; /* Initial k_data segment.  64 KB */
constexpr int KERNEL_DATA_LIMIT = mega;     /* Max k_data segment.  1 MB */

/* The stack grows down automatically. */
constexpr int STACK_SIZE = 64 * kilo;   /* Initial stack segment.  64 KB */
constexpr int STACK_LIMIT = 256 * kilo; /* Max stack segment.  1/4 MB */

/* Name of the function to invoke at start up */

constexpr char DEFAULT_RUN_LOCATION[] = "__start";

/* Name of the symbol marking the end of the exception handler */

constexpr char END_OF_TRAP_HANDLER_SYMBOL[] = "__eoth";

/* Default number of instructions to execute. */
constexpr int DEFAULT_RUN_STEPS = INT_MAX;

/* Address to branch to when exception occurs. */
/* MIPS32 */
constexpr memory_address EXCEPTION_ADDRESS = 0x80000180;

/* Maximum size of object stored in the small data segment pointed to by $gp */
constexpr int SMALL_DATA_SEGMENT_MAX_SIZE = 8;

/* Interval (in instructions) at which memory-mapped IO registers are
   checked and updated. (This is to reduce overhead from making system calls
   to check for IO. It can be set as low as 1.) */
constexpr int IO_INTERVAL = 100;

/* Number of IO_INTERVALs that a character remains in receiver buffer,
   even if another character is available. */
constexpr int RECEIVER_INTERVAL = 100;

/* Number of IO_INTERVALs that it takes to write a character. */
constexpr int TRANSMITTER_LATENCY = 100;

/* Interval (milliseconds) for the hardware timer in CP0. */
constexpr int TIMER_TICK_MS = 10; /* 100 times per second */

/* A port is either a Unix file descriptor (an int) or a FILE* pointer. */

#include <stdio.h>

typedef union {
  int descriptor;
  FILE* file;
} port;

/* The functions a program over the engine supplies (spim.c for the command
   line, gui/session.c for the graphical teaching mode): */

int console_input_available(void);
[[gnu::format(printf, 1, 2)]] void error(const char* format, ...);
[[noreturn, gnu::format(printf, 1, 2)]] void fatal_error(const char* format,
                                                         ...);
char get_console_char(void);
void put_console_char(char character);
int read_input(char* string, int size); /* Returns bytes read (0 on EOF). */
[[nodiscard]] int read_integer_input(
    long* value); /* Scanf-style int read for syscall 5.
       Returns 1 on success, 0 on EOF/garbage. */
[[noreturn, gnu::format(printf, 1, 2)]] void run_error(const char* format, ...);
/* read(2), write(2) and close(2), for the program's syscalls 14 to 16. */
ssize_t program_read(int descriptor, void* buffer, size_t size);
ssize_t program_write(int descriptor, const void* buffer, size_t size);
int program_close(int descriptor);
[[gnu::format(printf, 2, 3)]] void write_output(port, const char* format, ...);

/* Exported variables: */

extern bool bare_machine;               /* => simulate bare machine */
extern bool accept_pseudo_instructions; /* => parse pseudo instructions  */
extern bool delayed_branches;           /* => simulate delayed branches */
extern bool delayed_loads;              /* => simulate delayed loads */
extern bool quiet;                      /* => no warning messages */
extern char* exception_file_name;       /* File containing exception handler */
extern bool force_break;                /* => stop interpreter loop  */
extern int spim_return_value;           /* Value returned when spim exits */
/* Actual type of structure pointed to depends on X/terminal interface */
extern port message_out, console_out, console_input;
extern bool mapped_io; /* => activate memory-mapped IO */
extern int initial_text_size;
extern int initial_data_size;
extern memory_address initial_data_limit;
extern int initial_stack_size;
extern memory_address initial_stack_limit;
extern int initial_kernel_text_size;
extern int initial_kernel_data_size;
extern memory_address initial_kernel_data_limit;

#endif
