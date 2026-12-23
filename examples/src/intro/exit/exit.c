// Copyright (c) 2021-2026 William Emerison Six
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in
// all copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.

/* PURPOSE: The simplest possible program — exit with a status
 *          code, no output of any kind.  Inspect the status in
 *          the shell with `echo $?`.
 *
 *          Inspired by Programming from the Ground Up's first
 *          program ("exit.s"), retargeted to Linux + spim.
 *
 *          To experiment:
 *              $ ./exit ; echo $?
 *              0
 *
 *              # change the literal below to 42, rebuild, rerun:
 *              $ ./exit ; echo $?
 *              42
 *
 *          The paired .asm shows the equivalent MIPS — the one
 *          syscall every program performs.
 */

// doc-region-begin include
/* clang-format off */
/* BUILD AND RUN, from this file's directory:
 *
 *   native Linux build, then run:
 *     $ gcc -g -std=gnu23 -nostdlib -I../.. -o exit exit.c
 *     $ ./exit
 *
 *   the paired MIPS assembly, in spimulator:
 *     $ spimulator -f exit.asm
 *
 *   the same assembly, in the Python port:
 *     $ spimulator-python -f exit.asm
 *
 *   the same assembly, in the GHC Haskell port:
 *     $ spimulator-haskell -f exit.asm
 *
 *   the same assembly, in the Rust port:
 *     $ spimulator-rust -f exit.asm
 */
/* clang-format on */

#include "io.h"
// doc-region-end include

// doc-region-begin start
__attribute__((noreturn)) void _start(void) { os_exit(0); }
// doc-region-end start
