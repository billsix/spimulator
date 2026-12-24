//! Teaching mode: a step's facts, and the views that render them
//! (`explain-views.c`).
//!
//! [`Machine::explain_after`] gathers what one instruction did into a
//! [`StepFacts`] (what it read and wrote, its C rendering, its outcome in
//! the student's terms), then prints it in the view that is on:
//!
//! ```text
//! level 1   the C view: instructions grouped under the source's
//!           statement comments, one line each
//! level 2   the instruction view: an outcome line, then fixed sections
//! level 3   the machine view: level 2 plus the machine's rules
//! encoding  the field box or the decode frames, after a step
//! practice  a debugger's display, in place of the narration
//! ```
//!
//! The views say a thing once: a term is explained the first time it
//! appears, a repeated instruction prints its outcome line only, and
//! startup code is summarized in one line.  The session's memory of what
//! it has said is a [`Session`], kept on the machine.  Everything is
//! written to stderr, where the C engine's `message_out` goes, so the
//! functions here have no examples; the comparisons with the C engine
//! (`port/harness/`) test them.

use std::collections::HashMap;

use crate::explain::{field_roles, Encoding, Format, Practice, Snapshot};
use crate::explain_c::{
    bounded, branch_condition, parse_statement, register_name, render_c, render_memory,
    statement_kind, statement_target, Operand, OperandKind, Statement, StatementKind,
    OPERAND_TEXT_SIZE,
};
use crate::explain_source::{same_name, Name};
use crate::instruction::Instruction;
use crate::machine::{error_bytes, Machine};
use crate::memory::{DATA_BOTTOM, KERNEL_DATA_BOTTOM, KERNEL_TEXT_BOTTOM, STACK_TOP, TEXT_BOTTOM};
use crate::opcode_types::OpType;
use crate::opcodes::*;
use crate::registers::{
    ARGUMENT_REGISTER_0, FRAME_POINTER_REGISTER, REGISTER_NAMES, STACK_POINTER_REGISTER,
    VALUE_REGISTER_0,
};

/// The width the narration wraps its text to, in bytes.
const WRAP_WIDTH: usize = 80;

/// The size of the C engine's narration buffers.
const NARRATION_TEXT_SIZE: usize = 160;

/// How far a step has been shown: the three narration levels, then the
/// two encoding views (`view_depth`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, PartialOrd, Ord)]
enum Depth {
    /// The C view.
    #[default]
    C = 1,
    /// The instruction view.
    Instruction = 2,
    /// The machine view.
    Machine = 3,
    /// The field box.
    Box = 4,
    /// The decode frames.
    Decode = 5,
}

/// A register a step read or wrote, with its value before and after.
#[derive(Clone, Copy, Debug, Default)]
pub(crate) struct RegisterFact {
    /// The register.
    pub(crate) number: usize,
    /// Its value before the step.
    pub(crate) before: i32,
    /// Its value after the step.
    pub(crate) after: i32,
}

/// A step kept for a graphical front end, with what later steps overwrite.
#[derive(Clone, Debug)]
pub(crate) struct RecordedStep {
    /// What the instruction did.
    pub(crate) facts: StepFacts,
    /// The machine view's prose about it.
    pub(crate) prose: Vec<u8>,
    /// [`Machine::register_words`] after it.
    pub(crate) registers: [u32; 35],
}

/// What one instruction did, gathered once and rendered by any view
/// (`step_facts`).
#[derive(Clone, Debug, Default)]
pub struct StepFacts {
    /// The instruction.
    pub(crate) instruction: Instruction,
    /// Its address.
    pub(crate) program_counter: u32,
    /// The address that runs next.
    pub(crate) next_program_counter: u32,
    /// How many times this instruction has now run.
    pub(crate) execution_count: i32,
    /// The file it came from (0 for none).
    pub(crate) file: i32,
    /// Its source line, or 0.
    pub(crate) line: i32,
    /// The source line parsed.
    pub(crate) has_source: bool,
    /// The instruction as the student wrote it.
    pub(crate) source_text: Vec<u8>,
    /// The source line as a statement.
    pub(crate) source: Statement,
    /// It is the last real instruction its source line became.
    pub(crate) ends_line: bool,
    /// Its 1-based place among them.
    pub(crate) part: i32,
    /// How many real instructions the line became.
    pub(crate) part_count: i32,
    /// The source line is a pseudo-instruction.
    pub(crate) from_pseudo: bool,
    /// The real instruction, as text.
    pub(crate) real_text: Vec<u8>,
    /// The real instruction as a statement.
    pub(crate) real: Statement,
    /// Its operands could be rebuilt.
    pub(crate) has_real: bool,
    /// The registers it read.
    pub(crate) reads: Vec<RegisterFact>,
    /// It read memory.
    pub(crate) reads_memory: bool,
    /// Every register that changed, plus its destination when that kept
    /// its value.
    pub(crate) writes: Vec<RegisterFact>,
    /// It wrote memory.
    pub(crate) writes_memory: bool,
    /// The memory it read or wrote.
    pub(crate) memory_address: u32,
    /// The width of that memory, or 0 for none.
    pub(crate) memory_width: i32,
    /// The base register of the address.
    pub(crate) memory_base: usize,
    /// The offset of the address.
    pub(crate) memory_offset: i32,
    /// The memory before.
    pub(crate) memory_before: i32,
    /// The memory after.
    pub(crate) memory_after: i32,
    /// HI changed.
    pub(crate) high_changed: bool,
    /// LO changed.
    pub(crate) low_changed: bool,
    /// The registers when its source line began, for the line's outcome.
    pub(crate) line_registers: [i32; 32],
    /// Control did not fall through to the next instruction.
    pub(crate) transfers: bool,
    /// It ran between a branch and the branch's effect.
    pub(crate) in_delay_slot: bool,
    /// It is a `syscall`.
    pub(crate) is_syscall: bool,
    /// `$v0` before it ran.
    pub(crate) syscall_number: i32,
    /// It raised an exception.
    pub(crate) raised_exception: bool,
    /// The exception code.
    pub(crate) exception_code: i32,
    /// The real instruction as C; empty for none.
    pub(crate) real_c: Vec<u8>,
    /// The source line as C; empty for none.
    pub(crate) source_c: Vec<u8>,
    /// The real instruction's outcome.
    pub(crate) real_outcome: Vec<u8>,
    /// The source line's outcome.
    pub(crate) line_outcome: Vec<u8>,
}

/// The terms the narration explains the first time each appears
/// (`glossary_term`), in the order the `new here` lines list them.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Term {
    /// PC.
    ProgramCounter,
    /// `$zero`.
    Zero,
    /// `$at`.
    AssemblerTemporary,
    /// `$v0`.
    ValueRegister,
    /// `$a0`.
    ArgumentRegister,
    /// `$ra`.
    ReturnAddress,
    /// `$sp`.
    StackPointer,
    /// `$fp`.
    FramePointer,
    /// A pseudo-instruction.
    PseudoInstruction,
    /// An expanded instruction.
    Expanded,
    /// A label.
    Label,
    /// `N($reg)`.
    BaseOffset,
    /// `int32_t` and the other sized types.
    SizedType,
    /// `syscall`.
    Syscall,
    /// HI and LO.
    HighLow,
    /// Sign extension.
    SignExtension,
    /// The overflow trap.
    OverflowTrap,
    /// Alignment.
    Alignment,
    /// The delay slot.
    DelaySlot,
    /// The operand names of a pseudo-instruction's description.
    OperandNames,
    /// The textbook the section numbers cite.
    Textbook,
}

/// How many terms there are.
const TERM_COUNT: usize = 21;

/// One glossary entry: the lowest level that may use the term, its name
/// and what it means.
struct GlossaryEntry {
    /// The term.
    term: Term,
    /// The lowest level that may use it.
    level: i32,
    /// Its name.
    name: &'static str,
    /// What it means.
    text: &'static str,
}

/// The glossary (`glossary`); `tests/explain-glossary.tsv` lists the same
/// terms for the test that checks no view uses one above its level.
const GLOSSARY: [GlossaryEntry; TERM_COUNT] = [
    GlossaryEntry {
        term: Term::ProgramCounter,
        level: 2,
        name: "PC",
        text: "the program counter, the address of the instruction that runs next. Addresses are written in hex (0x...).",
    },
    GlossaryEntry {
        term: Term::Zero,
        level: 2,
        name: "$zero",
        text: "a register that always holds 0; writing to it changes nothing.",
    },
    GlossaryEntry {
        term: Term::AssemblerTemporary,
        level: 2,
        name: "$at",
        text: "the assembler's scratch register. It appears in the instructions the assembler writes for you; you never write to it.",
    },
    GlossaryEntry {
        term: Term::ValueRegister,
        level: 2,
        name: "$v0",
        text: "holds a function's return value, and the number of the system call a `syscall` asks for.",
    },
    GlossaryEntry {
        term: Term::ArgumentRegister,
        level: 2,
        name: "$a0",
        text: "$a0 to $a3 carry the arguments of a function call or a system call.",
    },
    GlossaryEntry {
        term: Term::ReturnAddress,
        level: 2,
        name: "$ra",
        text: "the return address: `jal` puts the address of the instruction after the call here, and `jr $ra` goes back to it.",
    },
    GlossaryEntry {
        term: Term::StackPointer,
        level: 2,
        name: "$sp",
        text: "the stack pointer: the address of the lowest word of the stack, which is the newest one. The stack grows downward, toward lower addresses: a function makes room for its variables by subtracting from $sp, and gives the room back by adding.",
    },
    GlossaryEntry {
        term: Term::FramePointer,
        level: 2,
        name: "$fp",
        text: "the frame pointer: a fixed address inside the current function's part of the stack, which its variables are found from (-8($fp) is the word 8 bytes below it).",
    },
    GlossaryEntry {
        term: Term::PseudoInstruction,
        level: 2,
        name: "pseudo-instruction",
        text: "shorthand the assembler accepts and rewrites as one or more real instructions; \"2 of 2\" is the second real instruction the line became.",
    },
    GlossaryEntry {
        term: Term::Expanded,
        level: 2,
        name: "expanded instruction",
        text: "an operand that does not fit in one instruction (a label's address, a large constant) makes the assembler write more than one.",
    },
    GlossaryEntry {
        term: Term::Label,
        level: 2,
        name: "label",
        text: "a name for an address: a place in the program to go to, or a piece of data.",
    },
    GlossaryEntry {
        term: Term::BaseOffset,
        level: 2,
        name: "N($reg)",
        text: "base + offset addressing: the memory at the address in the register plus N bytes.",
    },
    GlossaryEntry {
        term: Term::SizedType,
        level: 2,
        name: "int32_t",
        text: "a C integer 32 bits wide, as a register is; it is the type that C calls `int` here. uint32_t is the same without a sign, and int16_t and int8_t are 2 bytes and 1 byte wide.",
    },
    GlossaryEntry {
        term: Term::Syscall,
        level: 2,
        name: "syscall",
        text: "asks the operating system for a service (print, read, exit); $v0 says which one.",
    },
    GlossaryEntry {
        term: Term::HighLow,
        level: 2,
        name: "HI and LO",
        text: "two registers that multiply and divide write: the product (or quotient) in LO, its upper half (or the remainder) in HI. `mflo` and `mfhi` copy them out.",
    },
    GlossaryEntry {
        term: Term::SignExtension,
        level: 3,
        name: "sign extension",
        text: "a 16-bit immediate or an 8- or 16-bit load is widened to 32 bits by copying its top bit, so a negative number stays negative; zero extension fills with 0 instead.",
    },
    GlossaryEntry {
        term: Term::OverflowTrap,
        level: 3,
        name: "overflow trap",
        text: "add, addi and sub raise an exception when the signed result does not fit in 32 bits; the `u` forms wrap around instead.",
    },
    GlossaryEntry {
        term: Term::Alignment,
        level: 3,
        name: "alignment",
        text: "a word's address must be a multiple of 4 and a half's a multiple of 2, or the load or store raises an address error.",
    },
    GlossaryEntry {
        term: Term::DelaySlot,
        level: 3,
        name: "delay slot",
        text: "with -delayed_branches the instruction after a branch or jump runs before control transfers.",
    },
    GlossaryEntry {
        term: Term::OperandNames,
        level: 3,
        name: "$rd, $rs, $rt",
        text: "how the description of a pseudo-instruction names its operands, whichever registers you wrote: $rd is the register it writes, $rs and $rt are the ones it reads. `imm` is a constant.",
    },
    GlossaryEntry {
        term: Term::Textbook,
        level: 3,
        name: "COD",
        text: "the textbook \"Computer Organization and Design\" by Patterson and Hennessy; \"COD §2.8\" is its section 2.8.",
    },
];

/// The names the encoding views print, and what each means: the formats,
/// then the fields (`field_texts`).
const FIELD_TEXTS: [&str; FIELD_COUNT] = [
    "R-type: the layout of an instruction whose operands are all registers.",
    "I-type: the layout of an instruction that holds a 16-bit constant.",
    "J-type: the layout of `j` and `jal`, which hold the place to jump to.",
    "opcode: operation code, the first 6 of the instruction's 32 bits: which instruction this is, or which group of instructions it belongs to.",
    "rs: register source, the number of a register the instruction reads.",
    "rt: register target. In an R-type instruction it is a second register to read; in a load, or arithmetic with a constant, it is the destination. The `here` line under the fields says which.",
    "rd: register destination, the register an R-type instruction writes.",
    "shamt: shift amount, how many places a shift moves the bits; 0 in other instructions.",
    "funct: function, which instruction of the opcode's group this is.",
    "immediate (or imm): a constant stored in the instruction itself.",
    "target: the address to jump to, divided by 4.",
];

/// How many field names there are.
const FIELD_COUNT: usize = 11;

/// The places in [`FIELD_TEXTS`] of the names a layout uses.
fn fields_of(format: Format) -> &'static [usize] {
    match format {
        Format::R => &[0, 3, 4, 5, 6, 7, 8],
        Format::I => &[1, 3, 4, 5, 9],
        Format::J => &[2, 3, 10],
    }
}

/// The stack pictures drawn so far; each is drawn once, then only for
/// `more`.
#[derive(Clone, Copy, Debug, Default)]
struct PicturesShown {
    /// `$sp` moved down.
    growth: bool,
    /// `$sp` moved up.
    release: bool,
    /// `$fp` was set up.
    frame: bool,
}

/// A stack picture lists at most this many words before it leaves some out.
const PICTURE_WORDS_MAX: u32 = 6;

/// The largest change of `$sp`, in bytes, that is taken for a frame.
const FRAME_BYTES_MAX: u32 = 0x10000;

/// What the narration has said and counted this session; nothing resets
/// it, not even `reinitialize`.
#[derive(Clone, Debug)]
pub struct Session {
    /// The steps made since [`Session::take_recorded`], when they are kept
    /// for a graphical front end instead of being narrated.
    recorded: Option<Vec<RecordedStep>>,
    /// The step narrated last, for `more`.
    last_step: Option<Box<StepFacts>>,
    /// How deep the last step has been shown.
    last_depth: Depth,
    /// The registers when the current source line's first instruction
    /// began.
    line_start_registers: [i32; 32],
    /// How many times each instruction has run, by address; a loop's top
    /// is counted at its address with the low bit set.
    run_counts: HashMap<u32, i32>,
    /// The steps not narrated since the last narrated one.
    skipped_count: i32,
    /// They are startup code.
    skipped_startup: bool,
    /// They are the exception handler's.
    skipped_kernel: bool,
    /// The routine they are in.
    skipped_routine: Option<Name>,
    /// Code outside the startup code and the handler has run.
    user_code_has_run: bool,
    /// The file the C view showed last.
    shown_file: i32,
    /// The heading line the C view showed last (-1: a heading is due).
    shown_heading_line: i32,
    /// The bracket statement's line the C view showed last (-1: none
    /// since the heading).
    shown_statement_line: i32,
    /// The routine the C view showed last.
    shown_routine: Option<Name>,
    /// The C view announced a loop pass.
    pass_announced: bool,
    /// Which views' preambles have been shown, by depth.
    preamble_shown: [bool; 6],
    /// `watch`: the register whose steps alone are narrated, or -1.
    watch_register: i32,
    /// `watch`: the C variable whose steps alone are narrated, or empty.
    watch_variable: Vec<u8>,
    /// `-explain-only`: the routines to narrate; none means every routine
    /// of the user's files.
    only_routines: Vec<Vec<u8>>,
    /// The glossary terms explained.
    term_seen: [bool; TERM_COUNT],
    /// The field names explained.
    field_seen: [bool; FIELD_COUNT],
    /// The stack pictures drawn.
    pictures_shown: PicturesShown,
    /// The categories and letter modifiers explained.
    seen_names: Vec<&'static str>,
}

impl Default for Session {
    /// A session that has said nothing.
    fn default() -> Self {
        Session {
            recorded: None,
            last_step: None,
            last_depth: Depth::C,
            line_start_registers: [0; 32],
            run_counts: HashMap::new(),
            skipped_count: 0,
            skipped_startup: false,
            skipped_kernel: false,
            skipped_routine: None,
            user_code_has_run: false,
            shown_file: 0,
            shown_heading_line: -1,
            shown_statement_line: -1,
            shown_routine: None,
            pass_announced: false,
            preamble_shown: [false; 6],
            watch_register: -1,
            watch_variable: Vec::new(),
            only_routines: Vec::new(),
            term_seen: [false; TERM_COUNT],
            field_seen: [false; FIELD_COUNT],
            pictures_shown: PicturesShown::default(),
            seen_names: Vec::new(),
        }
    }
}

/// The line above a stack picture.
const HIGHER: &[u8] = b"               higher addresses\n";

/// The line below a stack picture.
const LOWER: &[u8] = b"               lower addresses\n";

/// The words between `high` and `low`, the two values of `$sp`, each with
/// what happened to it; `$sp` now holds `low` when it `grew`.
fn say_stack_change(high: u32, low: u32, grew: bool) {
    let words: u32 = (high - low) / 4;
    let (heading, start, what, end): (&str, &str, &str, &str) = if grew {
        (
            "the stack grows downward: the new words have lower addresses.",
            "was here",
            "new word",
            "is here now",
        )
    } else {
        (
            "the function gives its words back; the next call will use them again.",
            "is here now",
            "given back",
            "was here",
        )
    };
    say_section("stack", heading.as_bytes());
    say(HIGHER);
    say(format!("                 0x{high:08x}  <- $sp {start}\n").as_bytes());
    for word in 1..=words {
        if words > PICTURE_WORDS_MAX && word > 2 && word < words {
            if word == 3 {
                say(
                    format!("                 ...         ({} more words)\n", words - 3).as_bytes(),
                );
            }
        } else {
            let mark: String = if word < words {
                String::new()
            } else {
                format!("  <- $sp {end}")
            };
            say(format!("                 0x{:08x}  {what}{mark}\n", high - 4 * word).as_bytes());
        }
    }
    say(LOWER);
}

/// The most `-explain-only` routines kept.
const ONLY_MAX: usize = 16;

/// The most category and modifier names remembered.
const SEEN_NAMES_MAX: usize = 32;

/// Concatenate byte strings.
fn cat(parts: &[&[u8]]) -> Vec<u8> {
    parts.concat()
}

/// `text` padded with spaces on the right to `width` bytes (`%-Ns`).
fn pad_right(text: &[u8], width: usize) -> Vec<u8> {
    let mut out: Vec<u8> = text.to_vec();
    while out.len() < width {
        out.push(b' ');
    }
    out
}

/// `text` padded with spaces on the left to `width` bytes (`%Ns`).
fn pad_left(text: &[u8], width: usize) -> Vec<u8> {
    let mut out: Vec<u8> = vec![b' '; width.saturating_sub(text.len())];
    out.extend_from_slice(text);
    out
}

/// Write `text` to stderr as the C engine's `say` does: through a buffer
/// of 1024 bytes.
fn say(text: &[u8]) {
    error_bytes(&text[..text.len().min(1023)]);
}

/// Print `text` wrapped to 80 columns, counted in bytes (`say_wrapped`):
/// `first` before its first line, `rest` before the others.  A newline in
/// `text` is a space.
fn say_wrapped(first: &[u8], rest: &[u8], text: &[u8]) {
    let width: usize = WRAP_WIDTH.saturating_sub(first.len());
    let byte = |at: usize| -> u8 { text.get(at).copied().unwrap_or(0) };
    let mut prefix: &[u8] = first;
    let mut at: usize = 0;
    loop {
        while matches!(byte(at), b' ' | b'\n') {
            at += 1;
        }
        if byte(at) == 0 {
            break;
        }
        // Take words while they fit.
        let mut line: Vec<u8> = Vec::new();
        while byte(at) != 0 {
            let mut word_end: usize = at;
            while !matches!(byte(word_end), 0 | b' ' | b'\n') {
                word_end += 1;
            }
            let word_length: usize = word_end - at;
            let needed: usize = if line.is_empty() {
                word_length
            } else {
                line.len() + 1 + word_length
            };
            if needed > width && !line.is_empty() {
                break;
            }
            if !line.is_empty() {
                line.push(b' ');
            }
            let copied: usize = word_length.min(WRAP_WIDTH - line.len());
            line.extend_from_slice(&text[at..at + copied]);
            at = word_end;
            while matches!(byte(at), b' ' | b'\n') {
                at += 1;
            }
        }
        say(&cat(&[prefix, &line, b"\n"]));
        prefix = rest;
    }
}

/// Print a section of the instruction view: its label in a column of
/// nine, then the text wrapped beside it (`say_section`).
fn say_section(label: &str, text: &[u8]) {
    let first: String = format!("     {label:<9} ");
    say_wrapped(first.as_bytes(), b"               ", text);
}

/// True when `value` is better read in hex: too large to be a count.
fn reads_as_bits(value: i32) -> bool {
    !(-32768..=65535).contains(&value)
}

/// The line of its source file `instruction` came from, or 0.
fn source_line_number(instruction: &Instruction) -> i32 {
    if instruction.source_file != 0 {
        instruction.source_line_number
    } else {
        0
    }
}

/// The register an instruction of `facts`' operand shape writes even
/// when the value it writes equals the old one; -1 when it has none.
fn nominal_destination(facts: &StepFacts) -> i32 {
    if !facts.has_real
        || facts.real.count == 0
        || facts.real.operands[0].kind != OperandKind::Register
    {
        return -1;
    }
    match statement_kind(&facts.real) {
        StatementKind::Plain => {
            // mult, div and mthi/mtlo write HI/LO, not their first operand.
            let writes_high_low: bool = matches!(
                facts.instruction.opcode,
                TOKEN_MULT_OPCODE
                    | TOKEN_MULTU_OPCODE
                    | TOKEN_DIV_OPCODE
                    | TOKEN_DIVU_OPCODE
                    | TOKEN_MTHI_OPCODE
                    | TOKEN_MTLO_OPCODE
            );
            if writes_high_low || facts.real.mnemonic == b"nop" {
                -1
            } else {
                facts.real.operands[0].register_number
            }
        }
        StatementKind::Store
        | StatementKind::Branch
        | StatementKind::Goto
        | StatementKind::Call
        | StatementKind::Return
        | StatementKind::Syscall
        | StatementKind::Unknown => -1,
    }
}

/// True when `statement` names register `number` among its operands,
/// from operand `from` on (a memory operand's base counts).
fn statement_uses(statement: &Statement, number: usize, from: usize) -> bool {
    statement.operands[..statement.count]
        .iter()
        .skip(from)
        .any(|operand: &Operand| {
            matches!(operand.kind, OperandKind::Register | OperandKind::Memory)
                && operand.register_number == number as i32
        })
}

/// The memory operand of `statement` (its second operand, for a load or
/// store).
fn memory_operand(statement: &Statement) -> Option<&Operand> {
    if statement.count == 2
        && matches!(
            statement.operands[1].kind,
            OperandKind::Memory | OperandKind::Label
        )
    {
        Some(&statement.operands[1])
    } else {
        None
    }
}

/// The system call in `facts` as a C call, using the names of the demos'
/// `examples/src/io.h` and `os.h`; empty for one with no C name.
fn syscall_c(facts: &StepFacts) -> &'static str {
    match facts.syscall_number {
        1 => "print_int(a0);",
        4 => "print_string(a0);",
        11 => "print_char(a0);",
        5 => "v0 = read_int();",
        12 => "v0 = read_char();",
        8 => "read_string(a0, a1);",
        10 => "os_exit(0);",
        17 => "os_exit(a0);",
        13 => "v0 = open(a0, a1, a2);",
        14 => "v0 = read(a0, a1, a2);",
        15 => "v0 = write(a0, a1, a2);",
        16 => "close(a0);",
        9 => "v0 = sbrk(a0);",
        // No C name: the step shows the call number in its outcome.
        _ => "",
    }
}

/// The outcome a step leads with: its source line's when the step ends
/// the line, else the real instruction's.
fn leading_outcome(facts: &StepFacts) -> &[u8] {
    if facts.ends_line {
        &facts.line_outcome
    } else {
        &facts.real_outcome
    }
}

/// The step's header: where it is in the source, the instruction as
/// written, and the real instruction when the line became others.
fn header_text(facts: &StepFacts) -> Vec<u8> {
    let left: Vec<u8> = if facts.has_source {
        cat(&[
            format!("line {:<4} ", facts.line).as_bytes(),
            &facts.source_text,
        ])
    } else {
        cat(&[
            format!("0x{:08x} ", facts.program_counter).as_bytes(),
            &facts.real_text,
        ])
    };
    let left: Vec<u8> = bounded(left, NARRATION_TEXT_SIZE + 16);
    let out: Vec<u8> = if facts.has_source
        && facts.part_count == 1
        && facts.source.mnemonic != facts.real.mnemonic
    {
        cat(&[
            &pad_right(&left, 38),
            b" (assembled as: ",
            &facts.real_text,
            b")",
        ])
    } else if facts.has_source && facts.part_count > 1 {
        cat(&[
            &pad_right(&left, 38),
            format!(" ({} of {}: ", facts.part, facts.part_count).as_bytes(),
            &facts.real_text,
            b")",
        ])
    } else {
        left
    };
    bounded(out, 2 * NARRATION_TEXT_SIZE)
}

/// The view at a narration level.
fn depth_of_level(level: i32) -> Depth {
    if level <= 1 {
        Depth::C
    } else if level == 2 {
        Depth::Instruction
    } else {
        Depth::Machine
    }
}

impl Session {
    /// Keep every step from now on for [`Session::take_recorded`], and
    /// print no narration.
    pub(crate) fn record_steps(&mut self) {
        self.recorded = Some(Vec::new());
    }

    /// The steps recorded since the last call.
    pub(crate) fn take_recorded(&mut self) -> Vec<RecordedStep> {
        self.recorded
            .as_mut()
            .map(std::mem::take)
            .unwrap_or_default()
    }

    /// `-explain-only=LABELS`: narrate only the routines named in the
    /// comma-separated list, and summarize the rest (`explain_only`).
    /// Empty names are skipped; at most 16 are kept in all.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::explain_views::Session;
    ///
    /// let mut session: Session = Session::default();
    /// session.only(b"main,,total");
    /// assert_eq!(session.only_routines(), [b"main".to_vec(), b"total".to_vec()]);
    /// ```
    pub fn only(&mut self, labels: &[u8]) {
        for name in labels.split(|c: &u8| *c == b',') {
            if !name.is_empty() && self.only_routines.len() < ONLY_MAX {
                self.only_routines.push(name.to_vec());
            }
        }
    }

    /// The routines `-explain-only` named.  The example of
    /// [`Session::only`] shows it.
    pub fn only_routines(&self) -> &[Vec<u8>] {
        &self.only_routines
    }
}

impl Machine {
    /// `$0` to `$31`, then PC, HI and LO.
    pub(crate) fn register_words(&self) -> [u32; 35] {
        let mut words: [u32; 35] = [0; 35];
        for (word, value) in words
            .iter_mut()
            .zip(self.registers.general_purpose_registers)
        {
            *word = value as u32;
        }
        words[32] = self.registers.program_counter;
        words[33] = self.registers.hi as u32;
        words[34] = self.registers.lo as u32;
        words
    }

    /// True when `value` reads as an address: it lies in a part of the
    /// text, data or stack segments that is in use, or in the kernel's.
    fn looks_like_address(&self, value: i32) -> bool {
        let address: u32 = value as u32;
        (TEXT_BOTTOM..=self.mem.text_top).contains(&address)
            || (DATA_BOTTOM..=self.mem.data_top).contains(&address)
            || (self.mem.stack_bottom..=STACK_TOP).contains(&address)
            || (KERNEL_TEXT_BOTTOM..=self.mem.kernel_text_top).contains(&address)
            || (KERNEL_DATA_BOTTOM..=self.mem.kernel_data_top).contains(&address)
    }

    /// `value` as the view at `depth` shows it: an address in hex (or, in
    /// the C view, by the words "an address"), a number in decimal, with
    /// its hex beside it when `with_hex`.
    fn value_text(&self, value: i32, depth: Depth, with_hex: bool) -> String {
        if self.looks_like_address(value) {
            if depth == Depth::C {
                "an address".to_string()
            } else {
                format!("0x{:08x}", value as u32)
            }
        } else if reads_as_bits(value) {
            format!("0x{:08x}", value as u32)
        } else if with_hex && depth >= Depth::Machine {
            format!("{value} (0x{:08x})", value as u32)
        } else {
            value.to_string()
        }
    }

    /// The instruction stored at `address`, if any.
    fn peek_instruction(&self, address: u32) -> Option<Instruction> {
        self.memory_peek_instruction(address)
            .flatten()
            .map(|instruction: crate::instruction::InstRef| instruction.borrow().clone())
    }

    /// The file and line of the instruction at `address`; none when there
    /// is no instruction there or it has no source line.
    fn locate(&self, address: u32) -> Option<(i32, i32)> {
        let instruction: Instruction = self.peek_instruction(address)?;
        let line: i32 = source_line_number(&instruction);
        if line != 0 {
            Some((i32::from(instruction.source_file), line))
        } else {
            None
        }
    }

    /// A name for `address` in an instruction's operand: the label
    /// defined there, else the address in hex.
    fn address_name(&self, address: u32) -> Vec<u8> {
        let label: Option<Name> = self
            .locate(address)
            .and_then(|(file, line): (i32, i32)| self.explain.sources.label(file, line));
        match label {
            Some(label) => label.to_vec(),
            None => format!("0x{address:08x}").into_bytes(),
        }
    }

    /// `line N`, or what else to call the instruction at `address`.
    fn place_name(&self, address: u32) -> String {
        let instruction: Option<Instruction> = self.peek_instruction(address);
        if instruction
            .as_ref()
            .is_some_and(|instruction: &Instruction| {
                instruction.source_file != 0
                    && self
                        .explain
                        .sources
                        .is_startup(i32::from(instruction.source_file))
            })
        {
            return "the startup code".to_string();
        }
        match self.locate(address) {
            None => format!("0x{address:08x}"),
            Some((file, _)) if self.explain.sources.is_startup(file) => {
                "the startup code".to_string()
            }
            Some((_, line)) => format!("line {line}"),
        }
    }

    /// Count one more run of the instruction at `address`, and return how
    /// many times it has run.
    fn count_run(&mut self, address: u32) -> i32 {
        let count: &mut i32 = self.explain.session.run_counts.entry(address).or_insert(0);
        *count += 1;
        *count
    }

    /// Rebuild `facts.real` from the instruction's fields, and note the
    /// registers it reads (`describe_real`).  Leaves `has_real` false for
    /// an operand shape the narration does not render (floating point,
    /// coprocessor).
    fn describe_real(&self, facts: &mut StepFacts, before: &Snapshot) {
        let instruction: &Instruction = &facts.instruction;
        let entry: Option<&OpcodeRow> = token_row(instruction.opcode);
        let real: &mut Statement = &mut facts.real;
        real.count = 0;
        real.mnemonic = bounded(
            entry
                .map_or("?", |row: &OpcodeRow| row.name)
                .as_bytes()
                .to_vec(),
            16,
        );
        facts.has_real = entry.is_some();
        let Some(entry) = entry else {
            return;
        };
        let source_register: usize = instruction.source_register() & 31;
        let target_register: usize = instruction.target_register() & 31;
        let destination_register: usize = instruction.destination_register() & 31;
        let immediate: i32 = if matches!(
            instruction.opcode,
            TOKEN_ANDI_OPCODE | TOKEN_ORI_OPCODE | TOKEN_XORI_OPCODE | TOKEN_LUI_OPCODE
        ) {
            i32::from(instruction.immediate() as u16)
        } else {
            i32::from(instruction.immediate())
        };
        let set_register = |number: usize| -> Operand {
            Operand {
                kind: OperandKind::Register,
                text: bounded(
                    format!("${}", register_name(number)).into_bytes(),
                    OPERAND_TEXT_SIZE,
                ),
                register_number: number as i32,
                number: 0,
                label: Vec::new(),
            }
        };
        let set_number = |number: i32| -> Operand {
            Operand {
                kind: OperandKind::Number,
                text: number.to_string().into_bytes(),
                register_number: -1,
                number,
                label: Vec::new(),
            }
        };
        let set_label = |address: u32| -> Operand {
            Operand {
                kind: OperandKind::Label,
                text: bounded(self.address_name(address), OPERAND_TEXT_SIZE),
                register_number: -1,
                number: 0,
                label: Vec::new(),
            }
        };
        // The registers the instruction reads, in operand order; -1 for none.
        let mut reads: [i32; 3] = [-1, -1, -1];
        // The address a branch goes to when taken, as the run loop computes it.
        let branch_target: u32 = before
            .program_counter
            .wrapping_add(instruction.branch_offset() as u32)
            .wrapping_add(if self.options.delayed_branches { 4 } else { 0 });
        let (source, target): (i32, i32) = (source_register as i32, target_register as i32);
        match entry.op_type {
            OpType::DestinationRegisterSourceRegisterTargetRegisterInstruction => {
                real.operands[0] = set_register(destination_register);
                real.operands[1] = set_register(source_register);
                real.operands[2] = set_register(target_register);
                real.count = 3;
                reads[0] = source;
                reads[1] = target;
            }
            OpType::DestinationRegisterTargetRegisterSourceRegisterInstruction => {
                real.operands[0] = set_register(destination_register);
                real.operands[1] = set_register(target_register);
                real.operands[2] = set_register(source_register);
                real.count = 3;
                reads[0] = target;
                reads[1] = source;
            }
            OpType::DestinationRegisterTargetRegisterShiftAmountInstruction => {
                real.operands[0] = set_register(destination_register);
                real.operands[1] = set_register(target_register);
                real.operands[2] = set_number(instruction.shift_amount() as i32);
                real.count = 3;
                reads[0] = target;
            }
            OpType::TargetRegisterSourceRegisterImmediateInstruction => {
                real.operands[0] = set_register(target_register);
                real.operands[1] = set_register(source_register);
                real.operands[2] = set_number(immediate);
                real.count = 3;
                reads[0] = source;
            }
            OpType::TargetRegisterImmediateInstruction => {
                real.operands[0] = set_register(target_register);
                real.operands[1] = set_number(immediate);
                // lui's operand is half of an address or a bit pattern.
                real.operands[1].text = format!("0x{:x}", immediate as u32).into_bytes();
                real.count = 2;
            }
            OpType::TargetRegisterAddressInstruction => {
                real.operands[0] = set_register(target_register);
                let offset: i32 = i32::from(instruction.immediate());
                real.operands[1] = Operand {
                    kind: OperandKind::Memory,
                    text: bounded(
                        format!("{offset}(${})", register_name(source_register)).into_bytes(),
                        OPERAND_TEXT_SIZE,
                    ),
                    register_number: source,
                    number: offset,
                    label: Vec::new(),
                };
                real.count = 2;
                reads[0] = source;
            }
            OpType::SourceRegisterTargetRegisterInstruction => {
                real.operands[0] = set_register(source_register);
                real.operands[1] = set_register(target_register);
                real.count = 2;
                reads[0] = source;
                reads[1] = target;
            }
            OpType::DestinationRegisterInstruction => {
                real.operands[0] = set_register(destination_register);
                real.count = 1;
            }
            OpType::SourceRegisterInstruction => {
                real.operands[0] = set_register(source_register);
                real.count = 1;
                reads[0] = source;
            }
            OpType::DestinationRegisterSourceRegisterInstruction => {
                real.operands[0] = set_register(destination_register);
                real.operands[1] = set_register(source_register);
                real.count = 2;
                reads[0] = source;
            }
            OpType::BranchSourceRegisterLabelInstruction => {
                real.operands[0] = set_register(source_register);
                real.operands[1] = set_label(branch_target);
                real.count = 2;
                reads[0] = source;
            }
            OpType::BranchSourceRegisterTargetRegisterLabelInstruction => {
                real.operands[0] = set_register(source_register);
                real.operands[1] = set_register(target_register);
                real.operands[2] = set_label(branch_target);
                real.count = 3;
                reads[0] = source;
                reads[1] = target;
            }
            OpType::JTypeInstruction => {
                // The top four bits of the PC above the 26-bit word index.
                real.operands[0] =
                    set_label((before.program_counter & 0xf000_0000) | (instruction.target() << 2));
                real.count = 1;
            }
            OpType::NoArgumentTypeInstruction => {}
            _ => {
                // Floating-point and coprocessor operands: the step is
                // narrated without a C rendering or a read list.
                facts.has_real = false;
            }
        }

        // A store reads the register it stores.
        if matches!(
            instruction.opcode,
            TOKEN_SW_OPCODE | TOKEN_SH_OPCODE | TOKEN_SB_OPCODE
        ) {
            reads[1] = target;
        }
        for read in reads {
            // $zero is not worth listing.
            let listed: bool = read <= 0
                || facts
                    .reads
                    .iter()
                    .any(|fact: &RegisterFact| fact.number as i32 == read);
            if !listed {
                let value: i32 = before.registers[read as usize];
                facts.reads.push(RegisterFact {
                    number: read as usize,
                    before: value,
                    after: value,
                });
            }
        }

        let mut text: Vec<u8> = facts.real.mnemonic.clone();
        for (i, operand) in facts.real.operands[..facts.real.count].iter().enumerate() {
            text.extend_from_slice(if i == 0 { b" " } else { b", " });
            text.extend_from_slice(&operand.text);
        }
        facts.real_text = bounded(text, NARRATION_TEXT_SIZE);
    }

    /// Append to `out` (`, `-separated) how register `number` changed, as
    /// the view at `depth` writes it.  `reads_it` says the instruction
    /// also read it, so the old value matters.
    fn append_register_change(
        &self,
        out: &mut Vec<u8>,
        number: usize,
        before: i32,
        after: i32,
        reads_it: bool,
        depth: Depth,
    ) {
        let old_text: String = self.value_text(before, depth, false);
        let new_text: String = self.value_text(after, depth, false);
        if !out.is_empty() {
            out.extend_from_slice(b", ");
        }
        let name: &str = REGISTER_NAMES[number];
        if reads_it && before != after && old_text != new_text {
            out.extend_from_slice(format!("{name}: {old_text} -> {new_text}").as_bytes());
        } else {
            out.extend_from_slice(format!("{name} = {new_text}").as_bytes());
        }
    }

    /// What the system call in `facts` did, in a few words.
    fn syscall_outcome(&self, facts: &StepFacts, before: &Snapshot) -> Vec<u8> {
        let argument: i32 = before.registers[ARGUMENT_REGISTER_0];
        let result: i32 = self.registers.general_purpose_registers[VALUE_REGISTER_0];
        match facts.syscall_number {
            1 => format!("printed \"{argument}\"").into_bytes(),
            4 => {
                // The string, with what cannot be shown escaped, up to a
                // length that keeps the outcome on its line.
                const SHOWN_MAX: u32 = 32;
                let mut out: Vec<u8> = b"printed \"".to_vec();
                for i in 0..SHOWN_MAX {
                    let byte: i32 = self.explain_peek((argument as u32).wrapping_add(i), 1);
                    if byte == 0 {
                        break;
                    }
                    match byte as u8 {
                        b'\n' => out.extend_from_slice(b"\\n"),
                        b'\t' => out.extend_from_slice(b"\\t"),
                        printable @ 0x20..=0x7e => out.push(printable),
                        other => out.extend_from_slice(format!("\\x{other:02x}").as_bytes()),
                    }
                    if i == SHOWN_MAX - 1 {
                        out.extend_from_slice(b"...");
                    }
                }
                out.push(b'"');
                out
            }
            11 => {
                let character: i32 = argument & 0xff;
                if (0x20..=0x7e).contains(&character) {
                    format!("printed '{}'", char::from(character as u8)).into_bytes()
                } else {
                    format!("printed the character {character}").into_bytes()
                }
            }
            5 => format!("read the number {result} into v0").into_bytes(),
            12 => format!("read a character into v0 ({result})").into_bytes(),
            8 => b"read a line into the buffer a0 points to".to_vec(),
            10 | 17 => b"the program ended".to_vec(),
            number => format!("ran system call {number}; v0 = {result}").into_bytes(),
        }
    }

    /// The outcome of `statement`, one of the two a step has: the real
    /// instruction's, with `registers` the registers before it, or its
    /// source line's, with `registers` the registers when the line began
    /// (`describe_outcome`).  Written for the view at `depth`.
    fn describe_outcome(
        &self,
        facts: &StepFacts,
        statement: &Statement,
        registers: &[i32; 32],
        before: &Snapshot,
        depth: Depth,
    ) -> Vec<u8> {
        let next: String = self.place_name(facts.next_program_counter);
        let kind: StatementKind = if facts.is_syscall {
            StatementKind::Syscall
        } else {
            statement_kind(statement)
        };
        let live: &[i32; 32] = &self.registers.general_purpose_registers;
        let mut out: Vec<u8> = match kind {
            StatementKind::Branch => {
                let target: Vec<u8> = statement_target(statement).unwrap_or(b"(null)".to_vec());
                let (condition, holds): (Vec<u8>, bool) =
                    branch_condition(statement, registers, depth != Depth::C)
                        .unwrap_or((b"the condition".to_vec(), facts.transfers));
                if depth == Depth::C {
                    if holds {
                        cat(&[&condition, b" is true: go to ", &target])
                    } else {
                        cat(&[&condition, b" is false: go on"])
                    }
                } else if holds {
                    cat(&[
                        b"taken: ",
                        &condition,
                        b" is true, so ",
                        next.as_bytes(),
                        b" runs next",
                    ])
                } else {
                    cat(&[
                        b"not taken: ",
                        &condition,
                        b" is false, so ",
                        next.as_bytes(),
                        b" runs next",
                    ])
                }
            }
            StatementKind::Goto => {
                let target: Vec<u8> = statement_target(statement).unwrap_or(b"(null)".to_vec());
                cat(&[b"go to ", &target, b" (", next.as_bytes(), b")"])
            }
            StatementKind::Call => match statement_target(statement) {
                Some(target) => cat(&[b"call ", &target, b" (", next.as_bytes(), b")"]),
                None => format!("call the routine at {next}").into_bytes(),
            },
            StatementKind::Return => {
                if statement.operands[0].register_number == 31 {
                    format!("return to {next}").into_bytes()
                } else {
                    format!("go to {next}").into_bytes()
                }
            }
            StatementKind::Syscall => self.syscall_outcome(facts, before),
            StatementKind::Store | StatementKind::Plain | StatementKind::Unknown => {
                let mut out: Vec<u8> = Vec::new();
                // The registers the statement names that changed, and its
                // destination even when that kept its value.
                let destination: i32 = if kind == StatementKind::Plain
                    && statement.count > 0
                    && statement.operands[0].kind == OperandKind::Register
                {
                    statement.operands[0].register_number
                } else {
                    -1
                };
                for (i, register) in registers.iter().enumerate().skip(1) {
                    let changed: bool = live[i] != *register;
                    let named: bool = statement_uses(statement, i, 0);
                    let is_destination: bool = i as i32 == destination && !facts.writes.is_empty();
                    if (changed && (named || kind == StatementKind::Unknown))
                        || (is_destination && nominal_destination(facts) >= 0)
                    {
                        self.append_register_change(
                            &mut out,
                            i,
                            *register,
                            live[i],
                            statement_uses(statement, i, 1),
                            depth,
                        );
                    }
                }
                if facts.writes_memory {
                    let place: Vec<u8> = match memory_operand(statement) {
                        Some(memory) => render_memory(
                            &statement.mnemonic,
                            memory,
                            &self.explain.sources,
                            facts.file,
                            facts.line,
                            NARRATION_TEXT_SIZE,
                        ),
                        None => b"memory".to_vec(),
                    };
                    let old_text: String = self.value_text(facts.memory_before, depth, false);
                    let new_text: String = self.value_text(facts.memory_after, depth, false);
                    if !out.is_empty() {
                        out.extend_from_slice(b", ");
                    }
                    out.extend_from_slice(&place);
                    if facts.memory_before != facts.memory_after && old_text != new_text {
                        out.extend_from_slice(format!(": {old_text} -> {new_text}").as_bytes());
                    } else {
                        out.extend_from_slice(format!(" = {new_text}").as_bytes());
                    }
                }
                // A multiply or divide is for its HI and LO, changed or not.
                let sets_high_low: bool = statement.count == 2
                    && (statement.mnemonic.starts_with(b"mult")
                        || statement.mnemonic.starts_with(b"div"));
                if facts.low_changed || facts.high_changed || sets_high_low {
                    if !out.is_empty() {
                        out.extend_from_slice(b", ");
                    }
                    out.extend_from_slice(
                        format!("lo = {}, hi = {}", self.registers.lo, self.registers.hi)
                            .as_bytes(),
                    );
                }
                if out.is_empty() {
                    out.extend_from_slice(if kind == StatementKind::Unknown {
                        b"(no register changed)"
                    } else {
                        b"nothing changed"
                    });
                }
                out
            }
        };
        if facts.raised_exception {
            let code: i32 = facts.exception_code;
            let name: &str = match code {
                4 => "an address error on a load",
                5 => "an address error on a store",
                6 => "a bad instruction address",
                7 => "a bad data address",
                9 => "a breakpoint",
                10 => "a reserved instruction",
                12 => "an arithmetic overflow",
                13 => "a trap",
                _ => "an exception",
            };
            out = format!("exception {code} ({name}): the instruction did not finish").into_bytes();
        }
        bounded(out, NARRATION_TEXT_SIZE)
    }

    /// Gather what `instruction` did into a step's facts (`gather`).
    fn gather(&mut self, instruction: &Instruction) -> StepFacts {
        let before: Snapshot = self.explain.snapshot;
        let mut facts: StepFacts = StepFacts {
            instruction: instruction.clone(),
            program_counter: before.program_counter,
            next_program_counter: self.registers.program_counter,
            file: i32::from(instruction.source_file),
            line: source_line_number(instruction),
            part: 1,
            part_count: 1,
            ends_line: true,
            ..StepFacts::default()
        };
        facts.execution_count = self.count_run(facts.program_counter);
        facts.transfers = facts.next_program_counter != facts.program_counter.wrapping_add(4);
        facts.raised_exception = self.exception_occurred;
        // With delayed branches the instruction after a branch or jump
        // runs, and is narrated, before the branch is.
        if self.options.delayed_branches {
            if let Some(previous) = self.peek_instruction(facts.program_counter.wrapping_sub(4)) {
                let op_type: Option<OpType> = token_type(previous.opcode);
                facts.in_delay_slot = previous.opcode == TOKEN_JR_OPCODE
                    || previous.opcode == TOKEN_JALR_OPCODE
                    || matches!(
                        op_type,
                        Some(
                            OpType::BranchSourceRegisterLabelInstruction
                                | OpType::BranchSourceRegisterTargetRegisterLabelInstruction
                                | OpType::JTypeInstruction
                        )
                    );
            }
        }
        facts.exception_code = self.registers.exception_code() as i32;

        // The real instructions one source line became sit next to each
        // other, so the instruction's place among them is counted from its
        // neighbors (the assembler records an expansion only for some).
        if facts.line != 0 {
            let same = |at: u32| -> bool { self.locate(at) == Some((facts.file, facts.line)) };
            let mut at: u32 = facts.program_counter;
            let mut part: i32 = facts.part;
            while same(at.wrapping_sub(4)) {
                at = at.wrapping_sub(4);
                part += 1;
            }
            let mut part_count: i32 = part;
            at = facts.program_counter;
            while same(at.wrapping_add(4)) {
                at = at.wrapping_add(4);
                part_count += 1;
            }
            facts.part = part;
            facts.part_count = part_count;
            facts.ends_line = part == part_count;
        }
        facts.from_pseudo = instruction.expansion_of.is_some() && instruction.expansion_of_pseudo;
        if facts.part <= 1 {
            self.explain.session.line_start_registers = before.registers;
        }
        facts.line_registers = self.explain.session.line_start_registers;

        if let Some((statement, shown)) = self
            .explain
            .sources
            .line_text(facts.file, facts.line, 512)
            .and_then(|text: Vec<u8>| parse_statement(&text))
        {
            facts.has_source = true;
            facts.source = statement;
            facts.source_text = shown;
        }

        self.describe_real(&mut facts, &before);

        // Memory: a load reads it, a store writes it.
        let (width, is_store): (i32, bool) = match instruction.opcode {
            TOKEN_LW_OPCODE => (4, false),
            TOKEN_LH_OPCODE | TOKEN_LHU_OPCODE => (2, false),
            TOKEN_LB_OPCODE | TOKEN_LBU_OPCODE => (1, false),
            TOKEN_SW_OPCODE => (4, true),
            TOKEN_SH_OPCODE => (2, true),
            TOKEN_SB_OPCODE => (1, true),
            // The other loads and stores (unaligned, linked, floating
            // point) are narrated by their machine prose only.
            _ => (0, false),
        };
        if width != 0 {
            facts.memory_width = width;
            facts.memory_base = instruction.source_register() & 31;
            facts.memory_offset = i32::from(instruction.immediate());
            facts.memory_address = (before.registers[facts.memory_base] as u32)
                .wrapping_add(facts.memory_offset as u32);
            facts.memory_after = self.explain_peek(facts.memory_address, width);
            facts.memory_before = if is_store {
                before.memory_value
            } else {
                facts.memory_after
            };
            facts.reads_memory = !is_store;
            facts.writes_memory = is_store && !facts.raised_exception;
        }

        // Writes: every register that changed, and the destination.
        let destination: i32 = nominal_destination(&facts);
        for i in 1..32 {
            let after: i32 = self.registers.general_purpose_registers[i];
            if after != before.registers[i] || (i as i32 == destination && !facts.raised_exception)
            {
                facts.writes.push(RegisterFact {
                    number: i,
                    before: before.registers[i],
                    after,
                });
            }
        }
        facts.high_changed = self.registers.hi != before.multiply_divide_high;
        facts.low_changed = self.registers.lo != before.multiply_divide_low;

        facts.is_syscall = instruction.opcode == TOKEN_SYSCALL_OPCODE;
        facts.syscall_number = before.registers[VALUE_REGISTER_0];

        // The C renderings.
        if facts.is_syscall {
            facts.real_c = syscall_c(&facts).as_bytes().to_vec();
            facts.source_c = facts.real_c.clone();
        } else {
            if facts.has_real {
                facts.real_c = render_c(
                    &facts.real,
                    &self.explain.sources,
                    facts.file,
                    facts.line,
                    NARRATION_TEXT_SIZE,
                );
            }
            if facts.has_source {
                facts.source_c = render_c(
                    &facts.source,
                    &self.explain.sources,
                    facts.file,
                    facts.line,
                    NARRATION_TEXT_SIZE,
                );
            }
        }
        facts
    }

    /// Fill `facts`' two outcomes for the view at `depth`
    /// (`describe_outcomes`).  A line the narration cannot read as C takes
    /// the real instruction's outcome.
    fn describe_outcomes(&self, facts: &mut StepFacts, depth: Depth) {
        let before: Snapshot = self.explain.snapshot;
        facts.real_outcome =
            self.describe_outcome(facts, &facts.real, &before.registers, &before, depth);
        facts.line_outcome = if facts.has_source
            && (facts.is_syscall || statement_kind(&facts.source) != StatementKind::Unknown)
        {
            self.describe_outcome(facts, &facts.source, &facts.line_registers, &before, depth)
        } else {
            facts.real_outcome.clone()
        };
    }

    /// The routine `facts`' instruction belongs to.
    fn routine_of(&self, facts: &StepFacts) -> Option<Name> {
        if facts.line != 0 {
            self.explain.sources.routine(facts.file, facts.line)
        } else {
            None
        }
    }

    /// True when the step touches what `watch` names (or nothing is
    /// watched): it reads or writes the register, or its load or store
    /// names the variable, as the SYMBOL TABLE or a data label gives it.
    fn touches_watch(&self, facts: &StepFacts) -> bool {
        let session: &Session = &self.explain.session;
        if session.watch_register != -1 {
            facts
                .reads
                .iter()
                .chain(facts.writes.iter())
                .any(|fact: &RegisterFact| fact.number as i32 == session.watch_register)
        } else if !session.watch_variable.is_empty() {
            if facts.memory_width == 0 {
                return false;
            }
            let sources: &crate::explain_source::SourceFiles = &self.explain.sources;
            let mut name: Option<Vec<u8>> = if facts.has_real {
                sources
                    .variable(facts.file, facts.line, &facts.real.operands[1].text)
                    .map(|name: Name| name.to_vec())
            } else {
                None
            };
            let memory: Option<&Operand> = if facts.has_source {
                memory_operand(&facts.source)
            } else {
                None
            };
            if let (None, Some(memory)) = (&name, memory) {
                name = sources
                    .variable(facts.file, facts.line, &memory.text)
                    .map(|name: Name| name.to_vec());
                if name.is_none() && memory.kind == OperandKind::Label {
                    name = Some(memory.text.clone());
                }
            }
            name.is_some_and(|name: Vec<u8>| name == session.watch_variable)
        } else {
            true
        }
    }

    /// True when the step is narrated in full: it touches what `watch`
    /// names, and it is in a routine `-explain-only` names, or with no
    /// such list, anywhere outside the startup files.
    fn is_narrated(&self, facts: &StepFacts) -> bool {
        if !self.touches_watch(facts) {
            false
        } else if self.explain.session.only_routines.is_empty() {
            !self.explain.sources.is_startup(facts.file)
        } else {
            let routine: Option<Name> = self.routine_of(facts);
            routine.is_some_and(|routine: Name| {
                self.explain
                    .session
                    .only_routines
                    .iter()
                    .any(|name: &Vec<u8>| name[..] == routine[..])
            })
        }
    }

    /// True when `facts`' step, not narrated, is another kind of code than
    /// the run of skipped steps before it (the startup code, the exception
    /// handler, or one routine), so that run is to be summarized first.
    fn ends_skipped_run(&self, facts: &StepFacts) -> bool {
        let session: &Session = &self.explain.session;
        session.skipped_count > 0
            && (self.explain.sources.is_startup(facts.file) != session.skipped_startup
                || (facts.program_counter >= KERNEL_TEXT_BOTTOM) != session.skipped_kernel
                || !same_name(&self.routine_of(facts), &session.skipped_routine))
    }

    /// Count a step that is not narrated.
    fn note_skipped(&mut self, facts: &StepFacts) {
        let startup: bool = self.explain.sources.is_startup(facts.file);
        let routine: Option<Name> = self.routine_of(facts);
        let session: &mut Session = &mut self.explain.session;
        if session.skipped_count == 0 {
            session.skipped_startup = startup;
            session.skipped_kernel = facts.program_counter >= KERNEL_TEXT_BOTTOM;
            session.skipped_routine = routine;
        }
        session.skipped_count += 1;
        if !session.skipped_startup && !session.skipped_kernel {
            session.user_code_has_run = true;
        }
    }

    /// Say in one line what ran without narration.  `at_exit` says the
    /// program is ending.
    fn flush_skipped(&mut self, at_exit: bool) {
        let session: &mut Session = &mut self.explain.session;
        let count: i32 = session.skipped_count;
        if count == 0 {
            return;
        }
        let plural: &str = if count == 1 { "" } else { "s" };
        let text: Vec<u8> = if session.skipped_kernel {
            format!("[the exception handler ran {count} instruction{plural}]\n").into_bytes()
        } else if session.skipped_startup && !session.user_code_has_run {
            format!("[startup code: {count} instruction{plural} set up argc and argv, then called main]\n").into_bytes()
        } else if session.skipped_startup && at_exit {
            format!("[exit code: {count} instruction{plural} passed main's return value to the exit system call]\n").into_bytes()
        } else if let Some(routine) = &session.skipped_routine {
            cat(&[
                b"[",
                routine,
                format!(" ran {count} instruction{plural}, not narrated]\n").as_bytes(),
            ])
        } else {
            format!("[{count} instruction{plural} ran, not narrated]\n").into_bytes()
        };
        say(&text);
        session.skipped_count = 0;
        // A heading is due again after the interruption.
        session.shown_heading_line = -1;
    }

    /// True when the category or modifier `name` has been explained;
    /// with `mark`, remember it from now on.
    fn name_was_seen(&mut self, name: &'static str, mark: bool) -> bool {
        let seen: &mut Vec<&'static str> = &mut self.explain.session.seen_names;
        if seen.contains(&name) {
            return true;
        }
        if mark && seen.len() < SEEN_NAMES_MAX {
            seen.push(name);
        }
        false
    }

    /// Print the `new here` lines for the terms `facts` uses that the
    /// session has not explained (or all of them, when `force`), up to
    /// `level`.
    fn say_new_terms(&mut self, facts: &StepFacts, level: i32, force: bool) {
        let mut uses: [bool; TERM_COUNT] = [false; TERM_COUNT];
        let mark = |uses: &mut [bool; TERM_COUNT], term: Term| uses[term as usize] = true;
        let opcode: i32 = facts.instruction.opcode;
        mark(&mut uses, Term::ProgramCounter);
        if facts.has_real {
            for operand in &facts.real.operands[..facts.real.count] {
                if matches!(operand.kind, OperandKind::Register | OperandKind::Memory) {
                    match operand.register_number {
                        0 => mark(&mut uses, Term::Zero),
                        1 => mark(&mut uses, Term::AssemblerTemporary),
                        2 => mark(&mut uses, Term::ValueRegister),
                        4 => mark(&mut uses, Term::ArgumentRegister),
                        29 => mark(&mut uses, Term::StackPointer),
                        30 => mark(&mut uses, Term::FramePointer),
                        31 => mark(&mut uses, Term::ReturnAddress),
                        // The other registers have no role to explain.
                        _ => {}
                    }
                }
                if operand.kind == OperandKind::Memory {
                    mark(&mut uses, Term::BaseOffset);
                }
            }
        }
        let kind: StatementKind = if facts.has_real {
            statement_kind(&facts.real)
        } else {
            StatementKind::Unknown
        };
        uses[Term::PseudoInstruction as usize] = facts.from_pseudo;
        uses[Term::Expanded as usize] = facts.part_count > 1 && !facts.from_pseudo;
        uses[Term::Label as usize] = matches!(
            kind,
            StatementKind::Branch | StatementKind::Goto | StatementKind::Call
        );
        uses[Term::ReturnAddress as usize] |= opcode == TOKEN_JAL_OPCODE;
        uses[Term::SizedType as usize] = ["int32_t", "int16_t", "int8_t"]
            .iter()
            .any(|name: &&str| String::from_utf8_lossy(&facts.real_c).contains(name));
        uses[Term::Syscall as usize] = facts.is_syscall;
        uses[Term::ValueRegister as usize] |= facts.is_syscall;
        uses[Term::HighLow as usize] = facts.high_changed
            || facts.low_changed
            || opcode == TOKEN_MFHI_OPCODE
            || opcode == TOKEN_MFLO_OPCODE;
        uses[Term::SignExtension as usize] = matches!(
            opcode,
            TOKEN_ADDI_OPCODE
                | TOKEN_ADDIU_OPCODE
                | TOKEN_SLTI_OPCODE
                | TOKEN_SLTIU_OPCODE
                | TOKEN_LB_OPCODE
                | TOKEN_LH_OPCODE
                | TOKEN_LBU_OPCODE
                | TOKEN_LHU_OPCODE
        );
        uses[Term::OverflowTrap as usize] = matches!(
            opcode,
            TOKEN_ADD_OPCODE
                | TOKEN_ADDI_OPCODE
                | TOKEN_SUB_OPCODE
                | TOKEN_ADDU_OPCODE
                | TOKEN_ADDIU_OPCODE
                | TOKEN_SUBU_OPCODE
        );
        uses[Term::Alignment as usize] = facts.memory_width > 1;
        uses[Term::DelaySlot as usize] = self.options.delayed_branches
            && matches!(
                kind,
                StatementKind::Branch
                    | StatementKind::Goto
                    | StatementKind::Call
                    | StatementKind::Return
            );
        uses[Term::OperandNames as usize] = facts.from_pseudo && facts.part == 1;
        uses[Term::Textbook as usize] = crate::explain::category(&facts.instruction)
            .is_some_and(|(_, description): (&str, &str)| description.contains("(COD"));

        let mut label: &str = "new here";
        for entry in &GLOSSARY {
            let term: usize = entry.term as usize;
            if uses[term]
                && entry.level <= level
                && (force || !self.explain.session.term_seen[term])
            {
                let text: Vec<u8> =
                    bounded(format!("{}: {}", entry.name, entry.text).into_bytes(), 512);
                say_section(label, &text);
                label = "";
                self.explain.session.term_seen[term] = true;
            }
        }

        // The instruction's category, and at the machine level the letters
        // of its mnemonic.
        if let Some((category, description)) = crate::explain::category(&facts.instruction) {
            if !self.name_was_seen(category, true) || force {
                let mut text: Vec<u8> = bounded(
                    format!("{category} instructions: {description}").into_bytes(),
                    512,
                );
                // The textbook citation that ends a description belongs to
                // the machine level.
                if level < 3 {
                    if let Some(citation) =
                        text.windows(5).position(|window: &[u8]| window == b" (COD")
                    {
                        text.truncate(citation);
                    }
                }
                say_section(label, &text);
                label = "";
            }
        }
        if level >= 3 {
            for (letters, description) in crate::explain::modifiers(&facts.instruction) {
                if !self.name_was_seen(letters, true) || force {
                    let text: Vec<u8> = bounded(
                        cat(&[
                            letters.as_bytes(),
                            b" in `",
                            &facts.real.mnemonic,
                            b"`: ",
                            description.as_bytes(),
                        ]),
                        512,
                    );
                    say_section(label, &text);
                    label = "";
                }
            }
        }
    }

    /// Explain the names a layout's fields have, each once in the session
    /// (or all of them, when `force`).
    fn say_field_names(&mut self, format: Format, force: bool) {
        let mut label: &str = "fields";
        for field in fields_of(format) {
            if force || !self.explain.session.field_seen[*field] {
                say_section(label, FIELD_TEXTS[*field].as_bytes());
                label = "";
                self.explain.session.field_seen[*field] = true;
            }
        }
        if label.is_empty() {
            say(b"\n");
        }
    }

    /// An instruction's encoding, as the field box or the decode frames
    /// (`view`): the field names not yet explained, the drawing, then what
    /// each register field does in this instruction.
    fn say_encoding(&mut self, instruction: &Instruction, view: Depth, force: bool) {
        let described: Option<(Format, String)> = field_roles(instruction);
        if let Some((format, _)) = &described {
            self.say_field_names(*format, force);
        }
        let drawing: Vec<u8> = if view == Depth::Decode {
            self.decoding_steps(instruction)
        } else {
            self.bit_layout(instruction)
        };
        error_bytes(&drawing);
        if let Some((_, roles)) = &described {
            if !roles.is_empty() {
                say_section("here", roles.as_bytes());
            }
        }
    }

    /// The routine's frame, from `frame` (`$fp`) down to `stack` (`$sp`),
    /// each word with its name in the routine's SYMBOL TABLE.
    fn say_frame(&self, facts: &StepFacts, frame: u32, stack: u32) {
        let routine: Option<Name> = if facts.has_source {
            self.explain.sources.routine(facts.file, facts.line)
        } else {
            None
        };
        let owner: &[u8] = routine.as_deref().map_or(b"this function", |name| name);
        say_section(
            "stack",
            &bounded(
                cat(&[
                    &owner[..owner.len().min(64)],
                    b"'s part of the stack, called its frame. $fp stays at one end of it while the function runs.",
                ]),
                NARRATION_TEXT_SIZE,
            ),
        );
        say(HIGHER);
        say(format!("                 0x{frame:08x}  <- $fp\n").as_bytes());
        let words: u32 = (frame - stack) / 4;
        // The words just passed that have no name.
        let mut unnamed: u32 = 0;
        for word in 1..=words {
            let slot: String = format!("-{}($fp)", 4 * word);
            let name: Option<Name> = if facts.has_source {
                self.explain
                    .sources
                    .variable(facts.file, facts.line, slot.as_bytes())
            } else {
                None
            };
            if name.is_none() && word < words {
                unnamed += 1;
            } else {
                if unnamed > 0 {
                    let plural: &str = if unnamed == 1 { "" } else { "s" };
                    say(format!(
                        "                 ...         ({unnamed} word{plural} with no name)\n"
                    )
                    .as_bytes());
                }
                unnamed = 0;
                let mut line: Vec<u8> =
                    format!("                 0x{:08x}  {slot:<9}", frame - 4 * word).into_bytes();
                if let Some(name) = &name {
                    line.push(b' ');
                    line.extend_from_slice(&name[..name.len().min(30)]);
                }
                if word == words {
                    line.extend_from_slice(b"  <- $sp");
                }
                line.push(b'\n');
                say(&line);
            }
        }
        say(LOWER);
    }

    /// Draw the stack when the step moved `$sp` or set up `$fp`, the first
    /// time each happens (or whenever `force`).
    fn say_stack_picture(&mut self, facts: &StepFacts, force: bool) {
        let stack: u32 = self.registers.general_purpose_registers[STACK_POINTER_REGISTER] as u32;
        let shown: PicturesShown = self.explain.session.pictures_shown;
        for write in &facts.writes {
            let before: u32 = write.before as u32;
            let after: u32 = write.after as u32;
            if write.number == STACK_POINTER_REGISTER {
                let grew: bool = after < before;
                let bytes: u32 = before.abs_diff(after);
                let was_shown: bool = if grew { shown.growth } else { shown.release };
                if bytes != 0 && bytes <= FRAME_BYTES_MAX && bytes % 4 == 0 && (force || !was_shown)
                {
                    say_stack_change(before.max(after), before.min(after), grew);
                    if grew {
                        self.explain.session.pictures_shown.growth = true;
                    } else {
                        self.explain.session.pictures_shown.release = true;
                    }
                }
            } else if write.number == FRAME_POINTER_REGISTER {
                // A load of $fp puts the caller's back: not this routine's
                // frame.
                if !facts.reads_memory
                    && after > stack
                    && after - stack <= FRAME_BYTES_MAX
                    && (after - stack) % 4 == 0
                    && (force || !shown.frame)
                {
                    self.say_frame(facts, after, stack);
                    self.explain.session.pictures_shown.frame = true;
                }
            } else {
                // Another register: the stack did not change.
            }
        }
    }

    /// The preamble of a view, the first time the view is used.
    fn say_preamble(&mut self, depth: Depth) {
        let shown: &mut bool = &mut self.explain.session.preamble_shown[depth as usize];
        if *shown {
            return;
        }
        *shown = true;
        match depth {
            Depth::C => say_wrapped(
                b"",
                b"",
                b"Teaching mode, level 1. Each group is one statement of the C program (the comment that heads it in the assembly file), then the instructions that carry it out: the line number, the instruction as written, the same thing in C, and what changed. A C statement that takes several instructions is shown, indented, above them. A register ($t0, $a0, ...) is a variable the machine provides; the C drops its `$`. `int32_t` is C's `int` with its size, 32 bits, in the name.",
            ),
            Depth::Instruction | Depth::Machine => say_wrapped(
                b"",
                b"",
                b"Teaching mode: one block for each instruction. Read the `=>` line first; it says what the instruction did. The sections under it are always in the same order, so you can skip to the one you want. `new here` explains a term the first time it appears. An instruction that runs again prints its `=>` line only; type `more` at the (spim) prompt to see a step in more detail.",
            ),
            // The encoding views are shown under a step, with no preamble.
            Depth::Box | Depth::Decode => {}
        }
        say(b"\n");
    }

    /// The machine section: the pseudo-instruction's description, then
    /// the machine prose without its `What it did:` heading.
    fn say_machine_prose(&self, facts: &StepFacts) {
        let describes_pseudo: bool = facts.part == 1 && facts.from_pseudo;
        if describes_pseudo {
            let name: &str = facts.instruction.expansion_of.unwrap_or_default();
            if let Some(description) = crate::explain::pseudo_description(name) {
                let text: Vec<u8> = bounded(format!("`{name}`: {description}").into_bytes(), 640);
                say_section("machine", &text);
            }
        }
        let prose: Vec<u8> = self.machine_prose(&facts.instruction);
        // Drop the "What it did:" heading, and spell the registers one way.
        const HEADING: &[u8] = b"What it did:";
        let mut at: usize = prose
            .windows(HEADING.len())
            .position(|window: &[u8]| window == HEADING)
            .map_or(0, |heading: usize| heading + HEADING.len());
        let mut text: Vec<u8> = Vec::new();
        while at < prose.len() && prose[at] != 0 && text.len() + 8 < 2048 {
            if prose[at..].starts_with(b"$r0") {
                text.extend_from_slice(b"$zero");
                at += 3;
            } else {
                text.push(prose[at]);
                at += 1;
            }
        }
        say_section(if describes_pseudo { "" } else { "machine" }, &text);
    }

    /// One line for an instruction that has run before.
    fn say_repeat(&self, facts: &StepFacts) {
        // A line that became several instructions repeats as one line,
        // when its last instruction has run.
        if !facts.ends_line && !facts.raised_exception {
            return;
        }
        let place: String = if facts.has_source {
            format!("line {}", facts.line)
        } else {
            format!("0x{:08x}", facts.program_counter)
        };
        let text: &[u8] = if facts.has_source {
            &facts.source_text
        } else {
            &facts.real_text
        };
        say(&cat(&[
            &pad_right(place.as_bytes(), 9),
            b" ",
            &pad_right(text, 28),
            b" => ",
            leading_outcome(facts),
            format!("   (pass {})\n", facts.execution_count).as_bytes(),
        ]));
    }

    /// The full block for a step, at level 2 or 3.
    fn say_block(&mut self, facts: &StepFacts, depth: Depth, force: bool) {
        say(&cat(&[&header_text(facts), b"\n"]));
        say(&cat(&[b"  => ", leading_outcome(facts), b"\n"]));

        let c_text: &[u8] = if facts.part_count > 1 || facts.source_c.is_empty() {
            &facts.real_c
        } else {
            &facts.source_c
        };
        if !c_text.is_empty() {
            say_section("in C", c_text);
        }

        let mut label: &str = "read";
        for read in &facts.reads {
            let value: String = self.value_text(read.before, depth, true);
            say_section(
                label,
                format!("${} = {value}", register_name(read.number)).as_bytes(),
            );
            label = "";
        }
        // The memory a load read or a store wrote, with the sum that gives
        // its address.
        let mut memory: Vec<u8> = Vec::new();
        if facts.memory_width != 0 {
            let variable: Option<Name> = if facts.has_real {
                self.explain
                    .sources
                    .variable(facts.file, facts.line, &facts.real.operands[1].text)
            } else {
                None
            };
            if let Some(variable) = &variable {
                memory.extend_from_slice(variable);
                memory.extend_from_slice(b", ");
            }
            memory.extend_from_slice(
                format!(
                    "the {} at 0x{:08x} (${} {} {})",
                    match facts.memory_width {
                        4 => "word",
                        2 => "half",
                        _ => "byte",
                    },
                    facts.memory_address,
                    register_name(facts.memory_base),
                    if facts.memory_offset < 0 { '-' } else { '+' },
                    facts.memory_offset.unsigned_abs()
                )
                .as_bytes(),
            );
            memory = bounded(memory, 2 * NARRATION_TEXT_SIZE);
        }
        if facts.reads_memory && !facts.raised_exception {
            let value: String = self.value_text(facts.memory_after, depth, true);
            let text: Vec<u8> = bounded(
                cat(&[&memory, b": ", value.as_bytes()]),
                2 * NARRATION_TEXT_SIZE + 64,
            );
            say_section(label, &text);
        }

        label = "wrote";
        for write in &facts.writes {
            let old_value: String = self.value_text(write.before, depth, false);
            let new_value: String = self.value_text(write.after, depth, true);
            let name: &str = register_name(write.number);
            let text: String = if write.before != write.after {
                format!("${name}: {old_value} -> {new_value}")
            } else {
                format!("${name} = {new_value} (the value it already held)")
            };
            say_section(label, &bounded(text.into_bytes(), 128));
            label = "";
        }
        if facts.writes_memory {
            let old_value: String = self.value_text(facts.memory_before, depth, false);
            let new_value: String = self.value_text(facts.memory_after, depth, true);
            let text: Vec<u8> = if facts.memory_before != facts.memory_after {
                cat(&[&memory, format!(": {old_value} -> {new_value}").as_bytes()])
            } else {
                cat(&[
                    &memory,
                    format!(": {new_value} (the value it already held)").as_bytes(),
                ])
            };
            say_section(label, &bounded(text, 2 * NARRATION_TEXT_SIZE + 128));
            label = "";
        }
        if facts.high_changed || facts.low_changed {
            say_section(
                label,
                format!("LO = {}, HI = {}", self.registers.lo, self.registers.hi).as_bytes(),
            );
            label = "";
        }
        if !label.is_empty() {
            say_section(label, b"nothing");
        }

        let place: String = self.place_name(facts.next_program_counter);
        let exits: bool = facts.is_syscall && matches!(facts.syscall_number, 10 | 17);
        let next: String = if exits {
            "nothing: the program has ended".to_string()
        } else if facts.raised_exception {
            "the exception handler".to_string()
        } else if facts.in_delay_slot {
            "decided by the branch or jump just before this line: this is its delay slot"
                .to_string()
        } else {
            format!("{place}   (PC 0x{:08x})", facts.next_program_counter)
        };
        say_section("next", next.as_bytes());

        self.say_new_terms(facts, if depth == Depth::Machine { 3 } else { 2 }, force);
        self.say_stack_picture(facts, force);
        if depth == Depth::Machine {
            self.say_machine_prose(facts);
        }

        // A command to try, when the step touched memory the REPL can show.
        if facts.memory_width != 0 && facts.has_real {
            let command: Vec<u8> = bounded(
                cat(&[b"print ", &facts.real.operands[1].text]),
                OPERAND_TEXT_SIZE + 8,
            );
            self.explain.add_suggestion(&command);
            say_section("try", &command);
        }
        say(b"\n");
    }

    /// The encoding view the session shows after a step at `level`.
    fn encoding_for(&self, level: i32) -> Encoding {
        if self.explain.encoding != Encoding::ByLevel {
            self.explain.encoding
        } else if level == 3 {
            Encoding::Box
        } else if level >= 4 {
            Encoding::Decode
        } else {
            Encoding::Off
        }
    }

    /// The instruction or machine view of a step.
    fn say_instruction_view(&mut self, facts: &StepFacts, depth: Depth) {
        self.say_preamble(depth);
        if facts.execution_count > 1 {
            self.say_repeat(facts);
            self.explain.session.last_depth = depth;
            return;
        }
        self.say_block(facts, depth, false);
        self.explain.session.last_depth = depth;
        // By level, unless a flag chose.
        match self.encoding_for(self.explain.level) {
            Encoding::Box => {
                self.say_encoding(&facts.instruction, Depth::Box, false);
                say(b"\n");
                self.explain.session.last_depth = Depth::Box;
            }
            Encoding::Decode => {
                self.say_encoding(&facts.instruction, Depth::Decode, false);
                say(b"\n");
                self.explain.session.last_depth = Depth::Decode;
            }
            Encoding::Off | Encoding::ByLevel => {}
        }
    }

    /// The C view of a step: one line beside its C, under the statement
    /// comment that heads its group.
    fn say_c_view(&mut self, facts: &StepFacts) {
        self.say_preamble(Depth::C);
        self.explain.session.last_depth = Depth::C;
        if !facts.ends_line && !facts.raised_exception {
            return;
        }
        let routine: Option<Name> = self.routine_of(facts);
        if routine.is_some() && !same_name(&routine, &self.explain.session.shown_routine) {
            say(&cat(&[
                b"in ",
                routine.as_deref().unwrap_or_default(),
                b":\n",
            ]));
            self.explain.session.shown_routine = routine.clone();
            self.explain.session.shown_heading_line = -1;
        }
        let (heading, heading_line): (Option<Name>, i32) =
            self.explain.sources.heading(facts.file, facts.line);
        // A label names the place a `goto` comes to.
        if let Some(here) = self.explain.sources.label(facts.file, facts.line) {
            if routine
                .as_deref()
                .is_none_or(|routine: &[u8]| *here != *routine)
            {
                say(&cat(&[&here, b":\n"]));
            }
        }
        let session: &mut Session = &mut self.explain.session;
        if heading_line != session.shown_heading_line
            || facts.file != session.shown_file
            || session.pass_announced
        {
            if let Some(heading) = &heading {
                say(&cat(&[heading, b"\n"]));
            }
            session.shown_heading_line = heading_line;
            session.shown_file = facts.file;
            session.pass_announced = false;
            session.shown_statement_line = -1;
        }
        // A bracket's C statement heads its instructions, indented under the
        // group's heading, unless it says the same as the heading.
        let (statement, statement_line): (Option<Vec<u8>>, i32) =
            self.explain.sources.statement(facts.file, facts.line);
        if let Some(statement) = statement {
            if statement_line != session.shown_statement_line {
                if heading
                    .as_deref()
                    .is_none_or(|heading: &[u8]| *heading != statement[..])
                {
                    say(&cat(&[b"  ", &statement, b"\n"]));
                }
                session.shown_statement_line = statement_line;
            }
        }

        let number: String = if facts.line != 0 {
            facts.line.to_string()
        } else {
            String::new()
        };
        let (text, c): (&[u8], &[u8]) = if facts.has_source {
            (&facts.source_text, &facts.source_c)
        } else {
            (&facts.real_text, &facts.real_c)
        };
        say(&cat(&[
            &pad_left(number.as_bytes(), 5),
            b"  ",
            &pad_right(text, 26),
            b" ",
            &pad_right(c, 30),
            b" ",
            &facts.line_outcome,
            b"\n",
        ]));

        // A transfer backward to a label starts another pass of a loop.
        if facts.transfers
            && !facts.raised_exception
            && facts.next_program_counter <= facts.program_counter
        {
            let label: Option<Name> = self
                .locate(facts.next_program_counter)
                .and_then(|(file, line): (i32, i32)| self.explain.sources.label(file, line));
            let kind: StatementKind = if facts.has_source {
                statement_kind(&facts.source)
            } else {
                StatementKind::Unknown
            };
            if let Some(label) = label {
                if matches!(kind, StatementKind::Branch | StatementKind::Goto) {
                    // A loop's top is an instruction, so the run counts
                    // serve: its address with the low bit set cannot
                    // collide with an instruction's.
                    let pass: i32 = self.count_run(facts.next_program_counter | 1) + 1;
                    say(&cat(&[
                        format!("pass {pass} of the loop at ").as_bytes(),
                        &label,
                        b"\n",
                    ]));
                    self.explain.session.pass_announced = true;
                }
            }
        }
    }

    /// The practice view: a debugger's register display after the step.
    fn say_practice(&self, facts: &StepFacts) {
        let marked: bool = self.explain.practice == Practice::Marked;
        say(&cat(&[b"\n", &header_text(facts), b"\n"]));
        say(format!(
            "  pc 0x{:08x}   hi {}   lo {}\n",
            facts.next_program_counter, self.registers.hi, self.registers.lo
        )
        .as_bytes());
        let before: &Snapshot = &self.explain.snapshot;
        for (i, value) in self.registers.general_purpose_registers.iter().enumerate() {
            let text: String = self.value_text(*value, Depth::Instruction, false);
            let mark: &str = if marked && *value != before.registers[i] {
                "*"
            } else {
                " "
            };
            let cell: String = format!("{mark}{} {text}", register_name(i));
            say(format!(" {cell:<18}{}", if i % 4 == 3 { "\n" } else { "" }).as_bytes());
        }
        if marked && facts.writes_memory {
            say(format!(
                "  *memory 0x{:08x}: {} -> {}\n",
                facts.memory_address, facts.memory_before, facts.memory_after
            )
            .as_bytes());
        }
    }

    /// The level in effect: an encoding view asked for by flag needs the
    /// instruction view at least.
    fn effective_level(&self) -> i32 {
        let wants_encoding: bool =
            matches!(self.explain.encoding, Encoding::Box | Encoding::Decode);
        if wants_encoding && self.explain.level < 2 {
            2
        } else {
            self.explain.level
        }
    }

    /// Narrate `facts` in the view that is on.  `at_exit` says the step is
    /// the system call that ends the program.
    fn narrate(&mut self, mut facts: StepFacts, at_exit: bool) {
        let marked_practice: bool = self.explain.practice == Practice::Marked;
        let unmarked_practice: bool = self.explain.practice == Practice::Unmarked;
        let depth: Depth = depth_of_level(self.effective_level());
        self.describe_outcomes(
            &mut facts,
            if self.explain.practice != Practice::Off {
                Depth::Instruction
            } else {
                depth
            },
        );
        if self.explain.session.recorded.is_some() {
            let step: RecordedStep = RecordedStep {
                prose: self.machine_prose(&facts.instruction),
                registers: self.register_words(),
                facts,
            };
            if let Some(recorded) = &mut self.explain.session.recorded {
                recorded.push(step);
            }
            return;
        }
        self.explain.session.last_step = Some(Box::new(facts.clone()));

        // The unmarked practice view shows every step, as a debugger does.
        if !unmarked_practice && !self.is_narrated(&facts) {
            if self.ends_skipped_run(&facts) {
                if !marked_practice {
                    self.say_preamble(depth);
                }
                self.flush_skipped(false);
            }
            self.note_skipped(&facts);
            if at_exit {
                self.flush_skipped(true);
            }
            return;
        }
        if !marked_practice && !unmarked_practice {
            self.say_preamble(depth);
        }
        self.flush_skipped(false);
        self.explain.session.user_code_has_run = true;
        if marked_practice || unmarked_practice {
            self.say_practice(&facts);
        } else if depth == Depth::C {
            self.say_c_view(&facts);
        } else {
            self.say_instruction_view(&facts, depth);
        }
    }

    /// Narrate the step `instruction` just made, in the view that is on
    /// (`explain_after`); the run loop calls it after the instruction runs
    /// and the program counter moves on.  It writes to stderr.
    pub fn explain_after(&mut self, instruction: &Instruction) {
        if !self.explain_active() {
            return;
        }
        let facts: StepFacts = self.gather(instruction);
        self.narrate(facts, false);
    }

    /// Narrate the exit system call that ended the program, and the
    /// status the program exits with (`explain_program_exit`):
    /// [`Machine::explain_after`] never runs for it, since the run stops
    /// at the system call.  It writes to stderr.
    pub fn explain_program_exit(&mut self, instruction: &Instruction) {
        if !self.explain_active() {
            return;
        }
        let facts: StepFacts = self.gather(instruction);
        self.narrate(facts, true);
        if self.explain.session.recorded.is_some() {
            return;
        }
        self.flush_skipped(true);
        let status: i32 = if self.first_bad_exception != -1 && self.return_value == 0 {
            128 + self.first_bad_exception
        } else {
            self.return_value
        };
        if status != self.return_value {
            say(format!(
                "\nThe program exited with status {status} (128 + exception code {}: an exception occurred earlier in the run).\n",
                self.first_bad_exception
            )
            .as_bytes());
        } else {
            say(format!("\nThe program exited with status {status}.\n").as_bytes());
        }
    }

    /// The REPL's `explain N`: change the level in mid-session, and say
    /// so on stderr (`explain_set_level`).
    pub fn explain_set_level(&mut self, level: i32) {
        self.explain.level = level;
        if level == 0 {
            say(b"Teaching mode is off.\n");
        } else {
            say(format!("Teaching mode is at level {level}.\n").as_bytes());
        }
    }

    /// The REPL's `watch`: narrate only the steps that read or write
    /// integer register `register_number`, or (with -1) the steps whose
    /// load or store names the C variable `variable`; neither narrates
    /// every step again (`explain_watch`).  It says what it did on
    /// stderr.
    pub fn explain_watch(&mut self, register_number: i32, variable: Option<&[u8]>) {
        if register_number == 0 {
            say(b"$zero always holds 0, so no step writes it; watch another register.\n");
            return;
        }
        let session: &mut Session = &mut self.explain.session;
        session.watch_register = if register_number >= 0 {
            register_number
        } else {
            -1
        };
        session.watch_variable = match variable {
            Some(name) if register_number < 0 => bounded(name.to_vec(), OPERAND_TEXT_SIZE),
            _ => Vec::new(),
        };
        if session.watch_register != -1 {
            say(format!(
                "Narrating only the steps that read or write ${}.\n",
                register_name(session.watch_register as usize)
            )
            .as_bytes());
        } else if !session.watch_variable.is_empty() {
            say(&cat(&[
                b"Narrating only the steps that read or write the variable ",
                &session.watch_variable,
                b".\n",
            ]));
        } else {
            say(b"Narrating every step.\n");
        }
        if !self.explain_active() {
            say(b"The teaching mode is off; `explain 1` turns it on.\n");
        }
    }

    /// The REPL's `more`: narrate the step just shown one view deeper
    /// (`explain_more`).  It writes to stderr.
    pub fn explain_more(&mut self) {
        let Some(last_step) = self.explain.session.last_step.clone() else {
            say(b"No step to show in more detail yet; `step` first.\n");
            return;
        };
        match self.explain.session.last_depth {
            Depth::C => {
                self.say_block(&last_step, Depth::Instruction, true);
                self.explain.session.last_depth = Depth::Instruction;
            }
            Depth::Instruction => {
                self.say_block(&last_step, Depth::Machine, true);
                self.explain.session.last_depth = Depth::Machine;
            }
            Depth::Machine => {
                self.say_encoding(&last_step.instruction, Depth::Box, true);
                self.explain.session.last_depth = Depth::Box;
            }
            Depth::Box => {
                self.say_encoding(&last_step.instruction, Depth::Decode, false);
                self.explain.session.last_depth = Depth::Decode;
            }
            Depth::Decode => say(b"Nothing deeper to show for this step.\n"),
        }
    }
}

/// Unit tests of the private helpers, which a doc test cannot reach.
#[cfg(test)]
mod tests {
    use super::*;

    /// Padding counts bytes, as `printf`'s field widths do.
    #[test]
    fn padding_counts_bytes() {
        assert_eq!(pad_right(b"ab", 4), b"ab  ");
        assert_eq!(pad_right("—".as_bytes(), 4), "— ".as_bytes());
        assert_eq!(pad_left(b"7", 3), b"  7");
        assert_eq!(pad_left(b"1234", 3), b"1234");
    }

    /// A value too large to be a count reads as bits.
    #[test]
    fn large_values_read_as_bits() {
        assert!(reads_as_bits(65536));
        assert!(reads_as_bits(-32769));
        assert!(!reads_as_bits(-1));
    }

    /// The memory operand of a load, and the registers a statement names.
    #[test]
    fn memory_operand_and_statement_uses() {
        let (load, _): (Statement, Vec<u8>) = parse_statement(b"lw $t0, -8($fp)").expect("a load");
        assert!(memory_operand(&load).is_some());
        assert!(statement_uses(&load, 30, 1));
        assert!(!statement_uses(&load, 8, 1));
        assert!(statement_uses(&load, 8, 0));
    }
}
