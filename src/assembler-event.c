/* SPIM S20 MIPS simulator.
   Assemble-time event stream — observer slot and fire helpers.

   The observer is a single global function pointer.  Callers fire
   events through asm_fire_* helpers; the helpers populate the event
   struct (including source-line context from the scanner + parser)
   and invoke the observer.  When no observer is installed, the
   helpers are a single null-check.

   SPDX-License-Identifier: BSD-3-Clause */

#include <stdio.h>

#include "assembler-event.h"
#include "instruction.h"
#include "scanner.h"
#include "parser.h"

static assembler_event_observer current_observer = nullptr;

assembler_event_observer assembler_set_observer(
    assembler_event_observer observer) {
  const assembler_event_observer previous = current_observer;
  current_observer = observer;
  return previous;
}

/* Stamp the source position every event carries, then hand the event
   to the observer.  Callers check for a null observer first, so the
   no-observer fast path builds nothing. */
static void fire(assembler_event event) {
  event.source_line = line_no;
  event.source_file = input_file_name_get();
  current_observer(&event);
}

void assembler_fire_label_definition(memory_address address,
                                     const char* name,
                                     bool global) {
  if (current_observer == nullptr) return;
  fire((assembler_event){
      .kind = ASSEMBLER_EVENT_LABEL_DEFINITION,
      .address = address,
      .payload.label_definition = {.name = name, .global = global}});
}

void assembler_fire_text_instruction(memory_address address,
                                     uint32_t encoding) {
  if (current_observer == nullptr) return;
  fire((assembler_event){.kind = ASSEMBLER_EVENT_TEXT_INSTRUCTION,
                         .address = address,
                         .payload.text_instruction = {.encoding = encoding}});
}

void assembler_fire_data_byte(memory_address address, int value) {
  if (current_observer == nullptr) return;
  fire((assembler_event){.kind = ASSEMBLER_EVENT_DATA_BYTE,
                         .address = address,
                         .payload.data_integer = {.value = value}});
}

void assembler_fire_data_half(memory_address address, int value) {
  if (current_observer == nullptr) return;
  fire((assembler_event){.kind = ASSEMBLER_EVENT_DATA_HALF,
                         .address = address,
                         .payload.data_integer = {.value = value}});
}

void assembler_fire_data_word(memory_address address, int value) {
  if (current_observer == nullptr) return;
  fire((assembler_event){.kind = ASSEMBLER_EVENT_DATA_WORD,
                         .address = address,
                         .payload.data_integer = {.value = value}});
}

void assembler_fire_data_double(memory_address address, double value) {
  if (current_observer == nullptr) return;
  fire((assembler_event){.kind = ASSEMBLER_EVENT_DATA_DOUBLE,
                         .address = address,
                         .payload.data_double = {.value = value}});
}

void assembler_fire_data_string(memory_address address,
                                const char* string,
                                int length,
                                bool null_term) {
  if (current_observer == nullptr) return;
  fire((assembler_event){
      .kind = ASSEMBLER_EVENT_DATA_STRING,
      .address = address,
      .payload.data_string = {.string = string,
                              .length = length,
                              .null_term = null_term},
  });
}

void assembler_fire_forward_reference(memory_address from, const char* symbol) {
  if (current_observer == nullptr) return;
  fire((assembler_event){
      .kind = ASSEMBLER_EVENT_FORWARD_REF,
      .address = from,
      .payload.forward_ref = {.symbol = symbol, .from = from}});
}

void assembler_fire_forward_resolved(memory_address at,
                                     const char* symbol,
                                     int32_t value) {
  if (current_observer == nullptr) return;
  fire((assembler_event){
      .kind = ASSEMBLER_EVENT_FORWARD_RESOLVED,
      .address = at,
      .payload.forward_resolved = {.symbol = symbol, .at = at, .value = value},
  });
}

static const char* segment_name(assembler_segment segment) {
  switch (segment) {
    case ASSEMBLER_SEGMENT_TEXT:
      return "text";
    case ASSEMBLER_SEGMENT_DATA:
      return "data";
    case ASSEMBLER_SEGMENT_KERNEL_TEXT:
      return "ktext";
    case ASSEMBLER_SEGMENT_KERNEL_DATA:
      return "kdata";
    default:
      /* Never reached: the cases above list every assembler_segment, and the
       * build's -Wswitch-enum fails if a new one is added without a case. */
      fatal_error("internal error: seg_name: unknown segment %d\n",
                  (int)segment);
  }
}

void assembler_write_event(FILE* output, const assembler_event* event) {
  switch (event->kind) {
    case ASSEMBLER_EVENT_LABEL_DEFINITION:
      fprintf(output,
              "line %4d  label  %-24s defined at 0x%08x%s\n",
              event->source_line,
              event->payload.label_definition.name,
              event->address,
              event->payload.label_definition.global ? "  (global)" : "");
      break;
    case ASSEMBLER_EVENT_TEXT_INSTRUCTION: {
      char* const disassembly = instruction_to_string(event->address);
      fprintf(output,
              "line %4d  text   0x%08x  %-32s  0x%08x\n",
              event->source_line,
              event->address,
              disassembly ? disassembly : "",
              event->payload.text_instruction.encoding);
      break;
    }
    case ASSEMBLER_EVENT_DATA_BYTE:
      fprintf(output,
              "line %4d  data   0x%08x  byte    0x%02x\n",
              event->source_line,
              event->address,
              event->payload.data_integer.value & 0xff);
      break;
    case ASSEMBLER_EVENT_DATA_HALF:
      fprintf(output,
              "line %4d  data   0x%08x  half    0x%04x\n",
              event->source_line,
              event->address,
              event->payload.data_integer.value & 0xffff);
      break;
    case ASSEMBLER_EVENT_DATA_WORD:
      fprintf(output,
              "line %4d  data   0x%08x  word    0x%08x\n",
              event->source_line,
              event->address,
              (uint32_t)event->payload.data_integer.value);
      break;
    case ASSEMBLER_EVENT_DATA_DOUBLE:
      fprintf(output,
              "line %4d  data   0x%08x  double  %.18g\n",
              event->source_line,
              event->address,
              event->payload.data_double.value);
      break;
    case ASSEMBLER_EVENT_DATA_STRING:
      fprintf(output,
              "line %4d  data   0x%08x  string  len=%d%s\n",
              event->source_line,
              event->address,
              event->payload.data_string.length,
              event->payload.data_string.null_term ? " (+\\0)" : "");
      break;
    case ASSEMBLER_EVENT_ALIGN:
      fprintf(output,
              "line %4d  align  0x%08x  +%d bytes in %s\n",
              event->source_line,
              event->address,
              event->payload.align.new_program_counter_offset,
              segment_name(event->payload.align.segment));
      break;
    case ASSEMBLER_EVENT_SEGMENT_CHANGE:
      fprintf(output,
              "line %4d  seg    %s  at 0x%08x\n",
              event->source_line,
              segment_name(event->payload.segment_change.segment),
              event->address);
      break;
    case ASSEMBLER_EVENT_FORWARD_REF:
      fprintf(output,
              "line %4d  fref   0x%08x  uses unresolved symbol '%s'\n",
              event->source_line,
              event->payload.forward_ref.from,
              event->payload.forward_ref.symbol);
      break;
    case ASSEMBLER_EVENT_FORWARD_RESOLVED:
      fprintf(output,
              "line %4d  fres   0x%08x  patched '%s' = 0x%08x\n",
              event->source_line,
              event->payload.forward_resolved.at,
              event->payload.forward_resolved.symbol,
              (uint32_t)event->payload.forward_resolved.value);
      break;
    default:
      /* Never reached: the cases above list every assembler_event_kind, and the
       * build's -Wswitch-enum fails if a new one is added without a case. */
      fatal_error(
          "internal error: assembler_write_event: unknown assembler event kind "
          "%d\n",
          (int)event->kind);
  }
}
