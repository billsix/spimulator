/* Teaching mode: narrate each instruction after it runs.  The design
   (the learner, the views, what each view may say) is
   tasks/reference/teaching-mode-learner-model.md. */

#ifndef EXPLAIN_H
#define EXPLAIN_H

#include "spim.h"
#include "instruction.h"
#include "registers.h"

/* The narration level, as -explain=N and the REPL's `explain N` set it:
     0  off
     1  the C view: statement groups, each instruction beside its C
     2  the instruction view: an outcome line and fixed sections
     3  the machine view: level 2 plus the machine's rules; with the
        field box unless explain_encoding says otherwise
     4  the machine view with the decode frames */
extern int explain_level;

/* The encoding view shown after a step at level 2 and above. */
typedef enum {
  EXPLAIN_ENCODING_BY_LEVEL, /* none at 1 and 2, the box at 3, decode at 4 */
  EXPLAIN_ENCODING_OFF,
  EXPLAIN_ENCODING_BOX,
  EXPLAIN_ENCODING_DECODE
} explain_encoding_choice;
extern explain_encoding_choice explain_encoding;

/* The practice view: a debugger's display after each step, in place of
   the narration. */
typedef enum {
  EXPLAIN_PRACTICE_OFF,
  EXPLAIN_PRACTICE_MARKED,  /* what changed is marked */
  EXPLAIN_PRACTICE_UNMARKED /* nothing is marked */
} explain_practice_choice;
extern explain_practice_choice explain_practice;

/* True when any view is on. */
bool explain_active(void);

/* -explain-only=LABELS: narrate only the routines named in the
   comma-separated list, and summarize the rest. */
void explain_only(const char* labels);

/* Called before the dispatch switch in run_spim: records the state the
   instruction is about to change. */
void explain_before(const mips_instruction* instruction,
                    memory_address address);

/* Called after the dispatch switch: narrates the step in the view that
   is on. */
void explain_after(const mips_instruction* instruction);

/* Narrate the exit syscall that ended the program, and the status the
   program exits with (explain_after never runs for it, since the run
   stops at the syscall). */
void explain_program_exit(const mips_instruction* instruction);

/* The REPL's `explain N`: change the level in mid-session. */
void explain_set_level(int level);

/* The REPL's `more`: narrate the step just shown one view deeper. */
void explain_more(void);

/* The REPL's `watch`: narrate only the steps that read or write integer
   register REGISTER_NUMBER, or (with REGISTER_NUMBER -1) the steps whose
   load or store names the C variable VARIABLE.  Neither (-1 and null)
   narrates every step again. */
void explain_watch(int register_number, const char* variable);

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

/* Tab-completion candidates: the commands the most recent step's `try`
   section offered.  Returned pointers are owned by explain.c and remain
   valid until the next step or explain_clear_suggestions call. */
size_t explain_suggestion_count(void);
const char* explain_suggestion(size_t index);
void explain_clear_suggestions(void);

#endif
