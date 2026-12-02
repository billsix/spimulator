/* Teaching mode: narrate each instruction before/after execution. */

#ifndef EXPLAIN_H
#define EXPLAIN_H

#include "spim.h"
#include "instruction.h"
#include "registers.h"

/* Teaching detail level:
     0 — off (no narration; baseline spim behavior)
     1 — semantic: what the instruction does + after-step diff
     2 — + interactive: Inputs/Will-write/Try-it-yourself + syscall details
     3 — + machine encoding: bit-layout diagram + mnemonic decoding
   Level 3 is the historical -explain behavior. */
extern int explain_level;
#define explain_mode (explain_level > 0)

/* Called before the dispatch switch in run_spim. Snapshots register state and
   prints a description of the upcoming instruction. */
void explain_before(const mips_instruction* instruction,
                    memory_address address);

/* Called after the dispatch switch. Prints a diff of register/PC state vs
   the snapshot taken in explain_before. */
void explain_after(const mips_instruction* instruction);

/* Emit the per-step header (legend on first call, then hr separator,
   "Stepped at PC = X:", labeled machine-view line, optional source
   line) for the instruction at `pc`. Used by explain_after at the top
   of its body, and by the default step display in run.c so the
   no-explain step output has the same shape as the explain-mode
   header. Level-independent — `instruction` is the instruction at `pc`. */
void explain_print_step_header(memory_address program_counter,
                               const mips_instruction* instruction);

/* Tab-completion candidates for the most recent instruction's "Try it
   yourself" hints. The list is repopulated each time explain_before runs
   (and only at L2+, since L1 doesn't show the Try-it-yourself block —
   surfacing hidden suggestions via Tab would undermine the level
   distinction). Returned pointers are owned by explain.c and remain valid
   until the next explain_before / explain_clear_suggestions call. */
/* Narrate the exit syscall that ended the program, and the status the
   program exits with (at every level >= 1; explain_after never runs for
   it, since the run stops at the syscall). */
void explain_program_exit(const mips_instruction* instruction);

/* The state explain_before records for explain_after.  With delayed
   branches the delay-slot instruction runs (and is narrated) between a
   branch's explain_before and explain_after, so run.c saves the branch's
   snapshot around it and restores it before the branch is narrated. */
typedef struct {
  register_word registers[GENERAL_PURPOSE_REGISTER_COUNT];
  register_word multiply_divide_high, multiply_divide_low;
  memory_address program_counter;
  bool has_memory;
  memory_address memory_address;
  register_word memory_value;
} explain_snapshot;
explain_snapshot explain_save_snapshot(void);
void explain_restore_snapshot(const explain_snapshot* snapshot);

size_t explain_suggestion_count(void);
const char* explain_suggestion(size_t index);
void explain_clear_suggestions(void);

#endif
