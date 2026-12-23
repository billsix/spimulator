//! Teaching mode: the settings and the state the narration keeps on the
//! machine, the snapshot taken before each instruction, the per-opcode
//! machine prose, the field box and the decode frames, the categories and
//! modifiers, and the pseudo-instruction descriptions (`explain.c`).
//!
//! The run loop calls [`Machine::explain_before`] before each instruction
//! runs and [`Machine::explain_after`] after; the views themselves are in
//! [`crate::explain_views`], an instruction as C in [`crate::explain_c`],
//! and what the narration reads from the source text in
//! [`crate::explain_source`].  The design (the learner, the views, what
//! each view may say) is `tasks/reference/teaching-mode-learner-model.md`.
//!
//! # Examples
//!
//! The narration writes to stderr, so this example only turns the mode on
//! and reads what the machine kept:
//!
//! ```
//! use spimulator::machine::Machine;
//!
//! let mut machine: Machine = Machine::new();
//! assert!(!machine.explain_active());
//! machine.explain.level = 2;
//! assert!(machine.explain_active());
//! ```

use crate::explain_c::register_name;
use crate::explain_source::SourceFiles;
use crate::explain_views::Session;
use crate::instruction::Instruction;
use crate::machine::Machine;
use crate::memory::TEXT_BOTTOM;
use crate::opcodes::*;

/// The encoding view shown after a step at level 2 and above
/// (`explain_encoding_choice`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Encoding {
    /// None at levels 1 and 2, the box at 3, the decode frames at 4.
    #[default]
    ByLevel,
    /// None.
    Off,
    /// The field box.
    Box,
    /// The decode frames.
    Decode,
}

/// The practice view: a debugger's display after each step, in place of
/// the narration (`explain_practice_choice`).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Practice {
    /// The narration.
    #[default]
    Off,
    /// What changed is marked.
    Marked,
    /// Nothing is marked.
    Unmarked,
}

/// The state [`Machine::explain_before`] records for the narration
/// (`explain_snapshot`).
///
/// With delayed branches the delay-slot instruction runs (and is
/// narrated) between a branch's `explain_before` and `explain_after`, so
/// the run loop saves the branch's snapshot around it and puts it back
/// before the branch is narrated.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Snapshot {
    /// The general registers before the instruction.
    pub registers: [i32; 32],
    /// HI before the instruction.
    pub multiply_divide_high: i32,
    /// LO before the instruction.
    pub multiply_divide_low: i32,
    /// The instruction's address.
    pub program_counter: u32,
    /// A store's old memory was read.
    pub has_memory: bool,
    /// Where the store writes.
    pub memory_address: u32,
    /// What the store replaces.
    pub memory_value: i32,
}

/// The teaching mode's settings and state, kept on the machine.
#[derive(Clone, Debug, Default)]
pub struct Explain {
    /// The narration level (`explain_level`): 0 off, 1 the C view, 2 the
    /// instruction view, 3 the machine view with the field box, 4 the
    /// machine view with the decode frames.
    pub level: i32,
    /// `-encoding`.
    pub encoding: Encoding,
    /// `-practice`.
    pub practice: Practice,
    /// The state before the instruction being narrated.
    pub snapshot: Snapshot,
    /// The commands the most recent step's `try` section offered, for
    /// the REPL's completion.
    pub suggestions: Vec<Vec<u8>>,
    /// What the narration read from the loaded files.
    pub sources: SourceFiles,
    /// What the narration has said so far this session.
    pub session: Session,
}

/// The most suggestions a step keeps.
const MAX_SUGGESTIONS: usize = 16;

impl Explain {
    /// Offer `command` to the REPL's completion for the step just shown
    /// (`explain_add_suggestion`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::explain::Explain;
    ///
    /// let mut explain: Explain = Explain::default();
    /// explain.add_suggestion(b"print -8($fp)");
    /// assert_eq!(explain.suggestions, vec![b"print -8($fp)".to_vec()]);
    /// ```
    pub fn add_suggestion(&mut self, command: &[u8]) {
        if self.suggestions.len() < MAX_SUGGESTIONS {
            self.suggestions.push(command.to_vec());
        }
    }
}

/// Append formatted text to a byte buffer.
macro_rules! put {
    ($out:expr, $($argument:tt)*) => {
        $out.extend_from_slice(format!($($argument)*).as_bytes())
    };
}

/// A pseudo-instruction and what it means.
struct PseudoInformation {
    /// Its mnemonic.
    name: &'static str,
    /// What it means and what it becomes.
    what_it_means: &'static str,
}

/// The pseudo-instructions, alphabetical (`pseudo_ops`).
const PSEUDO_OPS: &[PseudoInformation] = &[
    PseudoInformation {
        name: "abs",
        what_it_means: "Absolute Value — set $rd to |$rs|. Multi-instruction expansion using\n    arithmetic-shift / xor / sub to avoid a conditional branch.",
    },
    PseudoInformation {
        name: "b",
        what_it_means: "Branch — unconditional jump to a label. Encoded as `bgez $0, label`\n    ($0 is never negative, so the branch is always taken).",
    },
    PseudoInformation {
        name: "bal",
        what_it_means: "Branch-and-Link — unconditional call to a label, saving the return\n    address in $ra. Encoded as `bgezal $0, label`.",
    },
    PseudoInformation {
        name: "beqz",
        what_it_means: "Branch if Equal to Zero — branch if $rs == 0. Encoded as\n    `beq $rs, $0, label`.",
    },
    PseudoInformation {
        name: "bnez",
        what_it_means: "Branch if Not Equal to Zero — branch if $rs != 0. Encoded as\n    `bne $rs, $0, label`.",
    },
    PseudoInformation {
        name: "bge",
        what_it_means: "Branch if Greater or Equal (signed) — branch if $rs >= $rt. Expands\n    to `slt $at, $rs, $rt` + `beq $at, $0, label` (with an immediate,\n    `slti $at, $rs, imm` + `beq`).",
    },
    PseudoInformation {
        name: "bgeu",
        what_it_means: "Branch if Greater or Equal (unsigned) — branch if $rs >= $rt unsigned.\n    Expands to `sltu $at, $rs, $rt` + `beq $at, $0, label`.",
    },
    PseudoInformation {
        name: "bgt",
        what_it_means: "Branch if Greater Than (signed) — branch if $rs > $rt. Expands to\n    `slt $at, $rt, $rs` + `bne $at, $0, label` (with an immediate,\n    `slti $at, $rs, imm+1` + `beq $at, $0, label`).",
    },
    PseudoInformation {
        name: "bgtu",
        what_it_means: "Branch if Greater Than (unsigned) — branch if $rs > $rt unsigned.\n    Expands to `sltu $at, $rt, $rs` + `bne $at, $0, label`.",
    },
    PseudoInformation {
        name: "ble",
        what_it_means: "Branch if Less or Equal (signed) — branch if $rs <= $rt. Expands to\n    `slt $at, $rt, $rs` + `beq $at, $0, label` (with an immediate,\n    `slti $at, $rs, imm+1` + `bne $at, $0, label`).",
    },
    PseudoInformation {
        name: "bleu",
        what_it_means: "Branch if Less or Equal (unsigned) — branch if $rs <= $rt unsigned.\n    Expands to `sltu $at, $rt, $rs` + `beq $at, $0, label`.",
    },
    PseudoInformation {
        name: "blt",
        what_it_means: "Branch if Less Than (signed) — branch if $rs < $rt. Expands to\n    `slt $at, $rs, $rt` + `bne $at, $0, label` (with an immediate,\n    `slti $at, $rs, imm` + `bne`).",
    },
    PseudoInformation {
        name: "bltu",
        what_it_means: "Branch if Less Than (unsigned) — branch if $rs < $rt unsigned.\n    Expands to `sltu $at, $rs, $rt` + `bne $at, $0, label`.",
    },
    PseudoInformation {
        name: "la",
        what_it_means: "Load Address — set $rd to the 32-bit address of a label. Expands to\n    `lui $rd, hi(addr)` + `ori $rd, $rd, lo(addr)`, or just the `lui`\n    when the low 16 bits are 0; `la $rd, N($rs)` is `addi $rd, $rs, N`.",
    },
    PseudoInformation {
        name: "ld",
        what_it_means: "Load Doubleword — load 64 bits into a register pair. Expands to two\n    `lw` instructions covering offsets 0 and 4.",
    },
    PseudoInformation {
        name: "li",
        what_it_means: "Load Immediate — set $rd to a 32-bit constant. One that fits in 16\n    unsigned bits is one `ori $rd, $0, imm`; any other expands to `lui`\n    + `ori`, or just the `lui` when the low 16 bits are 0.",
    },
    PseudoInformation {
        name: "move",
        what_it_means: "Move — copy $rs into $rd. Encoded as `addu $rd, $0, $rs` (adding $zero\n    is the simplest way to copy a register).",
    },
    PseudoInformation {
        name: "mulo",
        what_it_means: "Multiply with Overflow check — signed multiply that traps on overflow.\n    Expands to `mult` plus an overflow check plus `mflo`.",
    },
    PseudoInformation {
        name: "mulou",
        what_it_means: "Multiply Unsigned with Overflow check — unsigned variant of `mulo`.",
    },
    PseudoInformation {
        name: "neg",
        what_it_means: "Negate (signed; traps on overflow) — set $rd = -$rs. Encoded as\n    `sub $rd, $0, $rs`.",
    },
    PseudoInformation {
        name: "negu",
        what_it_means: "Negate Unsigned — set $rd = -$rs with no overflow trap. Encoded as\n    `subu $rd, $0, $rs`.",
    },
    PseudoInformation {
        name: "nop",
        what_it_means: "No Operation — do nothing for one cycle. Encoded as `sll $0, $0, 0`\n    (a shift writing to $zero, which is hardwired to 0 and discards\n    the result).",
    },
    PseudoInformation {
        name: "not",
        what_it_means: "Bitwise NOT — set $rd to the one's complement of $rs. Encoded as\n    `nor $rd, $rs, $0` (NOR with $zero is logical NOT).",
    },
    PseudoInformation {
        name: "rem",
        what_it_means: "Signed Remainder — set $rd = $rs % $rt. Expands to a zero-divisor\n    check (`bne` + `break`), then `div $rs, $rt` + `mfhi $rd`.",
    },
    PseudoInformation {
        name: "remu",
        what_it_means: "Unsigned Remainder — set $rd = $rs % $rt unsigned. Expands to a\n    zero-divisor check, then `divu $rs, $rt` + `mfhi $rd`.",
    },
    PseudoInformation {
        name: "rol",
        what_it_means: "Rotate Left — multi-instruction expansion using sll, srl, and or to\n    rotate the bits of $rs left.",
    },
    PseudoInformation {
        name: "ror",
        what_it_means: "Rotate Right — multi-instruction expansion using srl, sll, and or.",
    },
    PseudoInformation {
        name: "sd",
        what_it_means: "Store Doubleword — store 64 bits from a register pair. Expands to two\n    `sw` instructions at offsets 0 and 4.",
    },
    PseudoInformation {
        name: "seq",
        what_it_means: "Set if Equal — set $rd = ($rs == $rt) ? 1 : 0. Expands to `xor` +\n    `sltiu`.",
    },
    PseudoInformation {
        name: "sne",
        what_it_means: "Set if Not Equal — set $rd = ($rs != $rt) ? 1 : 0. Expands to `xor` +\n    `sltu` against $zero.",
    },
    PseudoInformation {
        name: "sge",
        what_it_means: "Set if Greater or Equal (signed) — $rd = ($rs >= $rt) ? 1 : 0.",
    },
    PseudoInformation {
        name: "sgeu",
        what_it_means: "Set if Greater or Equal (unsigned).",
    },
    PseudoInformation {
        name: "sgt",
        what_it_means: "Set if Greater Than (signed) — $rd = ($rs > $rt) ? 1 : 0.",
    },
    PseudoInformation {
        name: "sgtu",
        what_it_means: "Set if Greater Than (unsigned).",
    },
    PseudoInformation {
        name: "sle",
        what_it_means: "Set if Less or Equal (signed) — $rd = ($rs <= $rt) ? 1 : 0.",
    },
    PseudoInformation {
        name: "sleu",
        what_it_means: "Set if Less or Equal (unsigned).",
    },
    PseudoInformation {
        name: "ulh",
        what_it_means: "Unaligned Load Halfword (signed) — read 16 bits at a possibly-unaligned\n    address. Expands to byte loads + shifts.",
    },
    PseudoInformation {
        name: "ulhu",
        what_it_means: "Unaligned Load Halfword Unsigned — zero-extending variant of `ulh`.",
    },
    PseudoInformation {
        name: "ulw",
        what_it_means: "Unaligned Load Word — read 32 bits at a possibly-unaligned address.\n    Expands to `lwl` + `lwr` (or a sequence of byte loads).",
    },
    PseudoInformation {
        name: "ush",
        what_it_means: "Unaligned Store Halfword — write 16 bits at a possibly-unaligned address.",
    },
    PseudoInformation {
        name: "usw",
        what_it_means: "Unaligned Store Word — write 32 bits at a possibly-unaligned address.\n    Expands to `swl` + `swr`.",
    },
];

/// The description of the pseudo-instruction `name`
/// (`explain_pseudo_description`).
///
/// # Examples
///
/// ```
/// use spimulator::explain::pseudo_description;
///
/// assert!(pseudo_description("li").is_some_and(|text: &str| text.starts_with("Load Immediate")));
/// assert!(pseudo_description("addu").is_none());
/// ```
pub fn pseudo_description(name: &str) -> Option<&'static str> {
    PSEUDO_OPS
        .iter()
        .find(|pseudo: &&PseudoInformation| pseudo.name == name)
        .map(|pseudo: &PseudoInformation| pseudo.what_it_means)
}

/// True for the I-type primary opcodes whose 16-bit immediate is
/// zero-extended (`andi`, `ori`, `xori`), or for `lui` used as is in the
/// upper half: none of them sign-extends it.
fn immediate_not_sign_extended(primary: u32) -> bool {
    matches!(primary, 0x0c..=0x0f)
}

/// `source` with the field placeholders `$rs`, `$rt` and `$rd` replaced
/// by the registers this instruction uses (`substitute_field_registers`);
/// a field given as `None` stays a placeholder.
fn substitute_field_registers(
    source: &str,
    source_register: Option<usize>,
    target_register: Option<usize>,
    destination_register: Option<usize>,
) -> String {
    let bytes: &[u8] = source.as_bytes();
    let mut out: String = String::new();
    let mut at: usize = 0;
    while at < source.len() {
        let field: Option<u8> = bytes.get(at + 2).copied();
        let after: u8 = bytes.get(at + 3).copied().unwrap_or(0);
        let is_placeholder: bool = bytes[at] == b'$'
            && bytes.get(at + 1) == Some(&b'r')
            && matches!(field, Some(b's' | b't' | b'd'))
            && !after.is_ascii_alphanumeric()
            && after != b'_';
        if is_placeholder {
            let register: Option<usize> = match field {
                Some(b's') => source_register,
                Some(b't') => target_register,
                _ => destination_register,
            };
            if let Some(register) = register.filter(|r: &usize| *r < 32) {
                out.push('$');
                out.push_str(register_name(register));
                at += 3;
                continue;
            }
        }
        let character: char = source[at..].chars().next().unwrap_or('\0');
        out.push(character);
        at += character.len_utf8();
    }
    out
}

/// The 32-bit encoding as eight hex digits and their bits
/// (`render_hex_binary_table`).
fn hex_binary_table(out: &mut Vec<u8>, encoding: u32) {
    let nibble = |i: u32| -> u32 { (encoding >> (28 - 4 * i)) & 0xf };
    out.extend_from_slice(
        "    ┌─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┐\n    │ hex │".as_bytes(),
    );
    for i in 0..8 {
        put!(out, "  {:x}  │", nibble(i));
    }
    out.extend_from_slice(
        "\n    ├─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┤\n    │ bin │".as_bytes(),
    );
    for i in 0..8 {
        put!(out, "{:04b} │", nibble(i));
    }
    out.extend_from_slice(
        "\n    └─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┘\n".as_bytes(),
    );
}

/// Bits `high` down to `low` of `value`, most significant first
/// (`write_bits`).
fn bits(value: u32, high: u32, low: u32) -> String {
    (low..=high)
        .rev()
        .map(|bit: u32| if value & (1 << bit) != 0 { '1' } else { '0' })
        .collect()
}

/// The register name of a 5-bit field.
fn field_name(field: u32) -> &'static str {
    register_name(field as usize)
}

/// The layout an instruction's encoding has (`explain_format`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Format {
    /// Registers only.
    R,
    /// A 16-bit constant.
    I,
    /// A jump target.
    J,
}

/// What the register fields of an R-type instruction do, as a sentence
/// whose `$rs`, `$rt` and `$rd` stand for the registers they name
/// (`r_field_roles`).
fn r_field_roles(encoding: u32) -> &'static str {
    let function_field: u32 = encoding & 0x3f;
    match (encoding >> 26) & 0x3f {
        // SPECIAL
        0x00 => match function_field {
            // sll, srl, sra; a 1 in rs makes srl a rotate.
            0x00 | 0x02 | 0x03 => {
                if (encoding >> 21) & 0x1f == 0 {
                    "rt ($rt) is read, rd ($rd) is the destination, and shamt is how \
many places to shift. rs is not used."
                } else {
                    "rt ($rt) is read, rd ($rd) is the destination, and shamt is how \
many places to rotate."
                }
            }
            // sllv, srlv, srav
            0x04 | 0x06 | 0x07 => {
                "rt ($rt) is the value to shift, rs ($rs) is how many places, and \
rd ($rd) is the destination."
            }
            // jr
            0x08 => "rs ($rs) holds the address to jump to. rt and rd are not used.",
            // jalr
            0x09 => {
                "rs ($rs) holds the address to jump to, and rd ($rd) receives the \
return address."
            }
            // syscall, break, sync
            0x0c | 0x0d | 0x0f => "rs, rt and rd are not used: this instruction names no register.",
            // mfhi, mflo
            0x10 | 0x12 => "rd ($rd) is the destination. rs and rt are not used.",
            // mthi, mtlo
            0x11 | 0x13 => "rs ($rs) is read. rt and rd are not used.",
            // mult, multu, div, divu
            0x18..=0x1b => {
                "rs ($rs) and rt ($rt) are read. rd is not used: the result goes to \
HI and LO."
            }
            // movz, movn, add to nor, slt, sltu
            0x0a | 0x0b | 0x20..=0x27 | 0x2a | 0x2b => {
                "rs ($rs) and rt ($rt) are read, and rd ($rd) is the destination."
            }
            // the register traps, tge to tne
            0x30..=0x34 | 0x36 => "rs ($rs) and rt ($rt) are compared. rd is not used.",
            _ => "",
        },
        // SPECIAL2
        0x1c => match function_field {
            // mul
            0x02 => "rs ($rs) and rt ($rt) are read, and rd ($rd) is the destination.",
            // madd, maddu, msub, msubu
            0x00 | 0x01 | 0x04 | 0x05 => {
                "rs ($rs) and rt ($rt) are read. rd is not used: the result goes to \
HI and LO."
            }
            // clz, clo
            0x20 | 0x21 => "rs ($rs) is read, and rd ($rd) is the destination.",
            _ => "",
        },
        _ => "",
    }
}

/// The same for an I-type instruction (`i_field_roles`).
fn i_field_roles(encoding: u32) -> &'static str {
    match (encoding >> 26) & 0x3f {
        // REGIMM: a branch, or with bit 3 of rt set a trap.
        0x01 => {
            if (encoding >> 16) & 0x08 == 0 {
                "rs ($rs) is compared with 0. rt does not name a register here: it \
says which branch this is."
            } else {
                "rs ($rs) is compared with the immediate. rt does not name a \
register here: it says which trap this is."
            }
        }
        // beq, bne, beql, bnel
        0x04 | 0x05 | 0x14 | 0x15 => {
            "rs ($rs) and rt ($rt) are compared, so both are read. The \
immediate is the distance to the label, in instructions."
        }
        // blez, bgtz, blezl, bgtzl
        0x06 | 0x07 | 0x16 | 0x17 => {
            "rs ($rs) is compared with 0. rt is not used. The immediate is the \
distance to the label, in instructions."
        }
        // addi to xori
        0x08..=0x0e => "rs ($rs) is read, and rt ($rt) is the destination.",
        // lui
        0x0f => "rt ($rt) is the destination. rs is not used.",
        // the coprocessors
        0x10..=0x12 => {
            "rs does not name a register here: it says which coprocessor \
operation this is."
        }
        // lb to lwr, ll
        0x20..=0x26 | 0x30 => {
            "rs ($rs) holds the base address, and rt ($rt) is the destination: \
the register loaded."
        }
        // sb to swr
        0x28..=0x2b | 0x2e => {
            "rs ($rs) holds the base address, and rt ($rt) is read: the \
register stored."
        }
        // sc
        0x38 => {
            "rs ($rs) holds the base address. rt ($rt) is stored, then receives \
1 or 0 for whether the store happened."
        }
        // lwc1, ldc1
        0x31 | 0x35 => {
            "rs ($rs) holds the base address. rt is the number of a \
floating-point register here: the one loaded."
        }
        // swc1, sdc1
        0x39 | 0x3d => {
            "rs ($rs) holds the base address. rt is the number of a \
floating-point register here: the one stored."
        }
        _ => "",
    }
}

/// The layout of `instruction`'s encoding and what each register field does
/// in it, empty when there is nothing to say (`explain_field_roles`). `None`
/// for a `nop`, which has no drawing.
///
/// # Examples
///
/// ```
/// use spimulator::explain::{field_roles, Format};
/// use spimulator::instruction::Instruction;
/// use spimulator::opcodes::TOKEN_ADDU_OPCODE;
///
/// let addu: Instruction = Instruction::r_type(TOKEN_ADDU_OPCODE, 10, 8, 9);
/// let (format, roles): (Format, String) = field_roles(&addu).expect("not a nop");
/// assert_eq!(format, Format::R);
/// assert_eq!(roles, "rs ($t0) and rt ($t1) are read, and rd ($t2) is the destination.");
/// ```
pub fn field_roles(instruction: &Instruction) -> Option<(Format, String)> {
    let encoding: u32 = instruction.encode() as u32;
    if encoding == 0 {
        return None;
    }
    let (format, text): (Format, &str) = match (encoding >> 26) & 0x3f {
        0x00 | 0x1c | 0x1f => (Format::R, r_field_roles(encoding)),
        0x02 | 0x03 => (Format::J, ""),
        _ => (Format::I, i_field_roles(encoding)),
    };
    let field = |low: u32| -> Option<usize> { Some(((encoding >> low) & 0x1f) as usize) };
    Some((
        format,
        substitute_field_registers(text, field(21), field(16), field(11)),
    ))
}

/// The unknown placeholders of the decode frames, as wide as each field.
const UNKNOWN5: &str = "  ?  ";
/// A 6-bit field's placeholder.
const UNKNOWN6: &str = "  ?   ";
/// A 16-bit field's placeholder.
const UNKNOWN16: &str = "       ?        ";
/// A 26-bit field's placeholder.
const UNKNOWN26: &str = "            ?             ";

/// The SPECIAL group's operations by funct (`special_function_field_to_name`).
fn special_function_name(function_field: u32) -> Option<&'static str> {
    Some(match function_field {
        0x00 => "sll",
        0x02 => "srl",
        0x03 => "sra",
        0x04 => "sllv",
        0x06 => "srlv",
        0x07 => "srav",
        0x08 => "jr",
        0x09 => "jalr",
        0x0a => "movz",
        0x0b => "movn",
        0x0c => "syscall",
        0x0d => "break",
        0x10 => "mfhi",
        0x11 => "mthi",
        0x12 => "mflo",
        0x13 => "mtlo",
        0x18 => "mult",
        0x19 => "multu",
        0x1a => "div",
        0x1b => "divu",
        0x20 => "add",
        0x21 => "addu",
        0x22 => "sub",
        0x23 => "subu",
        0x24 => "and",
        0x25 => "or",
        0x26 => "xor",
        0x27 => "nor",
        0x2a => "slt",
        0x2b => "sltu",
        _ => return None,
    })
}

/// The REGIMM group's operations by rt
/// (`register_immediate_target_register_to_name`).
fn register_immediate_name(target_register: u32) -> Option<&'static str> {
    match target_register {
        0x00 => Some("bltz"),
        0x01 => Some("bgez"),
        0x10 => Some("bltzal"),
        0x11 => Some("bgezal"),
        _ => None,
    }
}

/// The instruction categories (`instruction_category`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Category {
    /// Integer math.
    Arithmetic,
    /// Bitwise operations and shifts.
    Logical,
    /// Loads and stores.
    DataTransfer,
    /// Conditional branches.
    ConditionBranch,
    /// Jumps.
    UnconditionalJump,
    /// Set-on-less-than.
    Comparison,
    /// `lui`, and the `lui`/`ori` of an `li` or `la`.
    Constant,
    /// `syscall`.
    System,
}

impl Category {
    /// The category's name.
    fn name(self) -> &'static str {
        match self {
            Category::Arithmetic => "Arithmetic",
            Category::Logical => "Logical",
            Category::DataTransfer => "Data transfer",
            Category::ConditionBranch => "Conditional branch",
            Category::UnconditionalJump => "Unconditional jump",
            Category::Comparison => "Comparison",
            Category::Constant => "Constant",
            Category::System => "System / coprocessor",
        }
    }

    /// The category's one-sentence description.
    fn description(self) -> &'static str {
        match self {
            Category::Arithmetic => "Integer math on registers. (COD §2.2.)",
            Category::Logical => "Bitwise operations and shifts. (COD §2.6.)",
            Category::DataTransfer => "Move data between registers and memory.  MIPS is\n    load/store — math never operates on memory directly.\n    (COD §2.3, §2.9.)",
            Category::ConditionBranch => "Test a condition; if true, transfer PC to a labeled target.\n    (COD §2.7.)",
            Category::UnconditionalJump => "Transfer PC unconditionally — no condition test. (COD §2.8.)",
            Category::Comparison => "Compare two values and set a register to 1 or 0; a following\n    beq/bne branches on the result. (COD §2.7.)",
            Category::Constant => "Build a constant in a register, with no memory access: `lui`\n    sets the upper 16 bits, `ori` the lower 16. (COD §2.10.)",
            Category::System => "Operating-system services and miscellaneous control.",
        }
    }
}

/// The mnemonic-letter modifiers (`instruction_modifier`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Modifier {
    /// `u` on arithmetic: no overflow trap.
    UnsignedArithmetic,
    /// `u` on a narrow load: zero-extend.
    ZeroExtend,
    /// `u` on slt: compare unsigned.
    UnsignedCompare,
    /// `i`: a 16-bit constant in the instruction.
    Immediate,
    /// `v`: the shift count from a register.
    VariableShift,
    /// `al`: write `$ra`.
    AndLink,
    /// `l`: branch-likely.
    Likely,
    /// `w`: a word.
    Word,
    /// `h`: a halfword.
    Halfword,
    /// `b`: a byte.
    Byte,
}

impl Modifier {
    /// The letters, quoted.
    fn letters(self) -> &'static str {
        match self {
            Modifier::UnsignedArithmetic | Modifier::ZeroExtend | Modifier::UnsignedCompare => {
                "`u`"
            }
            Modifier::Immediate => "`i`",
            Modifier::VariableShift => "`v`",
            Modifier::AndLink => "`al`",
            Modifier::Likely => "`l`",
            Modifier::Word => "`w`",
            Modifier::Halfword => "`h`",
            Modifier::Byte => "`b`",
        }
    }

    /// What the letters mean.
    fn description(self) -> &'static str {
        match self {
            Modifier::UnsignedArithmetic => "no overflow trap: the `u` form wraps around on overflow,\n          where the plain (no-`u`) form traps.  Despite the\n          name the operands are not treated as unsigned.",
            Modifier::UnsignedCompare => "unsigned: compare the operands as unsigned numbers.  The\n          plain (no-`u`) form compares them as signed.",
            Modifier::ZeroExtend => "unsigned: zero-extend the loaded value to 32 bits. The\n          plain (no-`u`) load sign-extends instead.",
            Modifier::Immediate => "immediate form: one operand is a 16-bit constant baked\n          into the instruction word, not a register. Lets\n          small constants be supplied without a separate\n          load.",
            Modifier::VariableShift => "variable shift: the shift count comes from a register\n          (rs), not the 5-bit `shamt` field. Allows the\n          count to be computed at runtime.",
            Modifier::AndLink => "and link: save the return address (PC+4, or PC+8 with\n          delayed branches) into $ra. Turns the\n          branch/jump into a subroutine call.",
            Modifier::Word => "word width: the load/store transfers 32 bits — one full\n          register's worth.  MIPS is word-aligned, so the\n          effective address must be a multiple of 4.",
            Modifier::Halfword => "halfword width: the load/store transfers 16 bits.  The\n          effective address must be a multiple of 2.",
            Modifier::Byte => "byte width: the load/store transfers 8 bits — the smallest\n          addressable unit on MIPS.  No alignment\n          requirement.",
            Modifier::Likely => "likely: if the branch is not taken, the instruction in the\n          delay slot is NOT executed (\"nullified\").  The\n          plain (no-`l`) branch always executes the delay\n          slot regardless of the branch outcome.  Used by\n          compilers to fill the delay slot more aggressively.",
        }
    }
}

/// The category and modifiers of `instruction` (`lookup_classification`).
fn classification(instruction: &Instruction) -> (Option<Category>, Vec<Modifier>) {
    use Category as C;
    use Modifier as M;
    match instruction.expansion_of {
        // A nop does nothing; the shift it is encoded as is not the point.
        Some("nop") => return (None, Vec::new()),
        // The lui/ori of an li or la builds a constant (an address is one).
        Some("li" | "la")
            if instruction.opcode == TOKEN_LUI_OPCODE || instruction.opcode == TOKEN_ORI_OPCODE =>
        {
            return (Some(C::Constant), Vec::new())
        }
        _ => {}
    }
    let (category, modifiers): (Option<Category>, Vec<Modifier>) = match instruction.opcode {
        TOKEN_ADD_OPCODE | TOKEN_SUB_OPCODE | TOKEN_MUL_OPCODE | TOKEN_MULT_OPCODE
        | TOKEN_DIV_OPCODE | TOKEN_MFHI_OPCODE | TOKEN_MFLO_OPCODE => (Some(C::Arithmetic), vec![]),
        TOKEN_ADDU_OPCODE | TOKEN_SUBU_OPCODE | TOKEN_MULTU_OPCODE | TOKEN_DIVU_OPCODE => {
            (Some(C::Arithmetic), vec![M::UnsignedArithmetic])
        }
        TOKEN_ADDI_OPCODE => (Some(C::Arithmetic), vec![M::Immediate]),
        TOKEN_ADDIU_OPCODE => (
            Some(C::Arithmetic),
            vec![M::Immediate, M::UnsignedArithmetic],
        ),
        TOKEN_AND_OPCODE | TOKEN_OR_OPCODE | TOKEN_XOR_OPCODE | TOKEN_NOR_OPCODE
        | TOKEN_SLL_OPCODE | TOKEN_SRL_OPCODE | TOKEN_SRA_OPCODE => (Some(C::Logical), vec![]),
        TOKEN_ANDI_OPCODE | TOKEN_ORI_OPCODE | TOKEN_XORI_OPCODE => {
            (Some(C::Logical), vec![M::Immediate])
        }
        TOKEN_SLLV_OPCODE | TOKEN_SRLV_OPCODE | TOKEN_SRAV_OPCODE => {
            (Some(C::Logical), vec![M::VariableShift])
        }
        TOKEN_LW_OPCODE | TOKEN_SW_OPCODE => (Some(C::DataTransfer), vec![M::Word]),
        TOKEN_LH_OPCODE | TOKEN_SH_OPCODE => (Some(C::DataTransfer), vec![M::Halfword]),
        TOKEN_LHU_OPCODE => (Some(C::DataTransfer), vec![M::Halfword, M::ZeroExtend]),
        TOKEN_LB_OPCODE | TOKEN_SB_OPCODE => (Some(C::DataTransfer), vec![M::Byte]),
        TOKEN_LBU_OPCODE => (Some(C::DataTransfer), vec![M::Byte, M::ZeroExtend]),
        TOKEN_LUI_OPCODE => (Some(C::Constant), vec![]),
        TOKEN_BEQ_OPCODE | TOKEN_BNE_OPCODE | TOKEN_BGEZ_OPCODE | TOKEN_BGTZ_OPCODE
        | TOKEN_BLEZ_OPCODE | TOKEN_BLTZ_OPCODE => (Some(C::ConditionBranch), vec![]),
        TOKEN_SLT_OPCODE => (Some(C::Comparison), vec![]),
        TOKEN_SLTU_OPCODE => (Some(C::Comparison), vec![M::UnsignedCompare]),
        TOKEN_SLTI_OPCODE => (Some(C::Comparison), vec![M::Immediate]),
        TOKEN_SLTIU_OPCODE => (Some(C::Comparison), vec![M::Immediate, M::UnsignedCompare]),
        TOKEN_BGEZAL_OPCODE | TOKEN_BLTZAL_OPCODE => (Some(C::ConditionBranch), vec![M::AndLink]),
        TOKEN_BEQL_OPCODE | TOKEN_BNEL_OPCODE | TOKEN_BGEZL_OPCODE | TOKEN_BGTZL_OPCODE
        | TOKEN_BLEZL_OPCODE | TOKEN_BLTZL_OPCODE => (Some(C::ConditionBranch), vec![M::Likely]),
        TOKEN_BGEZALL_OPCODE | TOKEN_BLTZALL_OPCODE => {
            (Some(C::ConditionBranch), vec![M::AndLink, M::Likely])
        }
        TOKEN_J_OPCODE | TOKEN_JR_OPCODE | TOKEN_JR_HB_OPCODE => {
            (Some(C::UnconditionalJump), vec![])
        }
        TOKEN_JAL_OPCODE | TOKEN_JALR_OPCODE | TOKEN_JALR_HB_OPCODE => {
            (Some(C::UnconditionalJump), vec![M::AndLink])
        }
        TOKEN_SYSCALL_OPCODE => (Some(C::System), vec![]),
        // Any other opcode has no classification.
        _ => (None, vec![]),
    };
    (category, modifiers)
}

/// The category of `instruction` (Arithmetic, Data transfer, ...) and
/// its one-paragraph description (`explain_category`); none for an
/// opcode with no category.
///
/// # Examples
///
/// ```
/// use spimulator::explain::category;
/// use spimulator::instruction::Instruction;
/// use spimulator::opcodes::{TOKEN_LW_OPCODE, TOKEN_SYNC_OPCODE};
///
/// let load: Instruction = Instruction::new(TOKEN_LW_OPCODE);
/// assert_eq!(category(&load).map(|(name, _)| name), Some("Data transfer"));
/// assert!(category(&Instruction::new(TOKEN_SYNC_OPCODE)).is_none());
/// ```
pub fn category(instruction: &Instruction) -> Option<(&'static str, &'static str)> {
    classification(instruction)
        .0
        .map(|category: Category| (category.name(), category.description()))
}

/// The mnemonic's letter modifiers (`u`, `i`, ...) with what each means
/// (`explain_modifiers`).
///
/// # Examples
///
/// ```
/// use spimulator::explain::modifiers;
/// use spimulator::instruction::Instruction;
/// use spimulator::opcodes::TOKEN_ADDIU_OPCODE;
///
/// let letters: Vec<&str> = modifiers(&Instruction::new(TOKEN_ADDIU_OPCODE))
///     .into_iter()
///     .map(|(letters, _)| letters)
///     .collect();
/// assert_eq!(letters, vec!["`i`", "`u`"]);
/// ```
pub fn modifiers(instruction: &Instruction) -> Vec<(&'static str, &'static str)> {
    classification(instruction)
        .1
        .into_iter()
        .map(|modifier: Modifier| (modifier.letters(), modifier.description()))
        .collect()
}

/// The mnemonic of `instruction`'s opcode (`instruction_opcode_name`).
fn opcode_name(instruction: &Instruction) -> &'static str {
    token_row(instruction.opcode).map_or("<unknown>", |row: &OpcodeRow| row.name)
}

impl Machine {
    /// True when any view of the teaching mode is on (`explain_active`).
    /// The example of the module shows it.
    pub fn explain_active(&self) -> bool {
        self.explain.level > 0
            || self.explain.practice != Practice::Off
            || self.explain.encoding == Encoding::Box
            || self.explain.encoding == Encoding::Decode
    }

    /// Record the state `instruction`, at `address`, is about to change
    /// (`explain_before`); the run loop calls it before the instruction
    /// runs.  Nothing is printed.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::{DATA_BOTTOM, TEXT_BOTTOM};
    /// use spimulator::opcodes::TOKEN_SW_OPCODE;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// machine.explain.level = 2;
    /// machine.memory_write_word(DATA_BOTTOM, 41);
    /// machine.registers.general_purpose_registers[9] = DATA_BOTTOM as i32;
    /// // sw $t0, 0($t1)
    /// let mut store: Instruction = Instruction::new(TOKEN_SW_OPCODE);
    /// store.set_source_register(9);
    /// store.set_target_register(8);
    /// machine.explain_before(&store, TEXT_BOTTOM);
    /// assert_eq!(machine.explain.snapshot.program_counter, TEXT_BOTTOM);
    /// assert!(machine.explain.snapshot.has_memory);
    /// assert_eq!(machine.explain.snapshot.memory_value, 41);
    /// ```
    pub fn explain_before(&mut self, instruction: &Instruction, address: u32) {
        if !self.explain_active() {
            return;
        }
        // The completion suggestions are per instruction.
        self.explain.suggestions.clear();
        let registers: [i32; 32] = self.registers.general_purpose_registers;
        let mut snapshot: Snapshot = Snapshot {
            registers,
            multiply_divide_high: self.registers.hi,
            multiply_divide_low: self.registers.lo,
            program_counter: address,
            has_memory: false,
            memory_address: self.explain.snapshot.memory_address,
            memory_value: self.explain.snapshot.memory_value,
        };
        let effective_address: u32 = (registers[instruction.source_register() & 31] as u32)
            .wrapping_add(i32::from(instruction.immediate()) as u32);
        match instruction.opcode {
            TOKEN_SW_OPCODE | TOKEN_SH_OPCODE | TOKEN_SB_OPCODE | TOKEN_SC_OPCODE => {
                // Read what the store is about to replace, at its width.
                let width: i32 = match instruction.opcode {
                    TOKEN_SB_OPCODE => 1,
                    TOKEN_SH_OPCODE => 2,
                    _ => 4,
                };
                snapshot.memory_address = effective_address;
                snapshot.memory_value = self.explain_peek(effective_address, width);
                snapshot.has_memory = true;
            }
            TOKEN_SWL_OPCODE | TOKEN_SWR_OPCODE => {
                // These merge bytes into the aligned word holding the
                // address, so that word is the one to show.
                snapshot.memory_address = effective_address & !3;
                snapshot.memory_value = self.explain_peek(snapshot.memory_address, 4);
                snapshot.has_memory = true;
            }
            _ => {
                // No other opcode's narration shows the memory it
                // overwrote, so there is nothing to keep.
            }
        }
        self.explain.snapshot = snapshot;
    }

    /// Memory as the narration reads it (`explain_peek`): `width` is 1, 2
    /// or 4 bytes, a byte or half unsigned.  It raises no exception and
    /// grows no segment; a location outside every segment, or an
    /// unaligned one, reads as 0.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::DATA_BOTTOM;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// machine.memory_write_word(DATA_BOTTOM, -2);
    /// assert_eq!(machine.explain_peek(DATA_BOTTOM, 4), -2);
    /// assert_eq!(machine.explain_peek(DATA_BOTTOM, 2), 0xfffe);
    /// assert_eq!(machine.explain_peek(DATA_BOTTOM, 1), 0xfe);
    /// assert_eq!(machine.explain_peek(DATA_BOTTOM + 1, 4), 0);
    /// assert_eq!(machine.explain_peek(0, 4), 0);
    /// assert!(!machine.exception_occurred);
    /// ```
    ///
    /// # Panics
    ///
    /// Ends the process with `fatal_error` for a width that is not 1, 2
    /// or 4.
    pub fn explain_peek(&self, address: u32, width: i32) -> i32 {
        let mask: u32 = match width {
            1 => 0,
            2 => 1,
            4 => 3,
            _ => crate::machine::fatal_error(&format!(
                "explain_peek: width {width} is not 1, 2 or 4\n"
            )),
        };
        if address & mask != 0 {
            return 0;
        }
        if let Some(bytes) = self.mem.bytes_from(address) {
            let byte = |i: usize| -> u32 { u32::from(bytes.get(i).copied().unwrap_or(0)) };
            return match width {
                1 => byte(0) as i32,
                2 => (byte(0) | (byte(1) << 8)) as i32,
                _ => (byte(0) | (byte(1) << 8) | (byte(2) << 16) | (byte(3) << 24)) as i32,
            };
        }
        if (TEXT_BOTTOM..self.mem.text_top).contains(&address) {
            // A text word reads as its encoding; an empty slot as 0.
            let encoding: u32 = self
                .mem
                .text
                .get(((address - TEXT_BOTTOM) >> 2) as usize)
                .and_then(|slot: &Option<crate::instruction::InstRef>| slot.as_ref())
                .map_or(0, |instruction: &crate::instruction::InstRef| {
                    instruction.borrow().encoding as u32
                });
            return match width {
                1 => ((encoding >> (8 * (address & 3))) & 0xff) as i32,
                2 => ((encoding >> (8 * (address & 2))) & 0xffff) as i32,
                _ => encoding as i32,
            };
        }
        0
    }

    /// The effective-address line every base + offset template shares
    /// (`say_effective_address`).
    fn effective_address_line(&self, out: &mut Vec<u8>, base: usize, offset: i16) {
        let before: i32 = self.explain.snapshot.registers[base];
        let effective_address: u32 = (before as u32).wrapping_add(i32::from(offset) as u32);
        let sign: &str = if offset < 0 { "-" } else { "+" };
        let absolute: i32 = i32::from(offset).abs();
        put!(
            out,
            "    Effective address = ${} {sign} {absolute}  =  0x{:08x} {sign} {absolute}  =  0x{effective_address:08x}.\n",
            register_name(base),
            before as u32
        );
    }

    /// The address a taken branch goes to, as the run loop computes it.
    fn branch_target(&self, instruction: &Instruction) -> u32 {
        let target: u32 = self
            .explain
            .snapshot
            .program_counter
            .wrapping_add(instruction.branch_offset() as u32);
        if self.options.delayed_branches {
            target.wrapping_add(4)
        } else {
            target
        }
    }

    /// The address a `j` or `jal` goes to, as the run loop computes it.
    fn jump_target(&self, target: u32) -> u32 {
        (self.explain.snapshot.program_counter & 0xf000_0000) | (target << 2)
    }

    /// The machine prose for the instruction just run: a `What it did:`
    /// heading and the sentences under it (`explain_write_machine_prose`,
    /// `render_dispatch`).  It reads the instruction's inputs from the
    /// snapshot.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// use spimulator::machine::Machine;
    /// use spimulator::opcodes::TOKEN_ADDU_OPCODE;
    ///
    /// let machine: Machine = Machine::new();
    /// let addu: Instruction = Instruction::r_type(TOKEN_ADDU_OPCODE, 10, 8, 9);
    /// let prose: String = String::from_utf8(machine.machine_prose(&addu)).expect("UTF-8");
    /// assert_eq!(
    ///     prose,
    ///     "  What it did:\n    Add Unsigned — computed $t0 + $t1 with no overflow trap; \
    ///      the result was placed in $t2.\n"
    /// );
    /// ```
    pub fn machine_prose(&self, instruction: &Instruction) -> Vec<u8> {
        let mut out: Vec<u8> = Vec::new();
        let source_register: usize = instruction.source_register() & 31;
        let target_register: usize = instruction.target_register() & 31;
        let destination_register: usize = instruction.destination_register() & 31;
        let shift_amount: usize = instruction.shift_amount();
        let offset: i16 = instruction.immediate();
        let snapshot: &Snapshot = &self.explain.snapshot;
        let heading = |out: &mut Vec<u8>| out.extend_from_slice(b"  What it did:\n");
        let r3 = |out: &mut Vec<u8>, label: &str, text: &str| {
            heading(out);
            let text: String = substitute_field_registers(
                text,
                Some(source_register),
                Some(target_register),
                Some(destination_register),
            );
            put!(
                out,
                "    {label} — {text}; the result was placed in ${}.\n",
                register_name(destination_register)
            );
        };
        let i2 = |out: &mut Vec<u8>, label: &str, text: &str| {
            heading(out);
            let text: String = substitute_field_registers(
                text,
                Some(source_register),
                Some(target_register),
                None,
            );
            put!(
                out,
                "    {label} — {text}; the result was placed in ${}.\n",
                register_name(target_register)
            );
        };
        let shift = |out: &mut Vec<u8>, label: &str, text: &str| {
            heading(out);
            let text: String = substitute_field_registers(
                text,
                None,
                Some(target_register),
                Some(destination_register),
            );
            put!(
                out,
                "    {label} — {text} by {shift_amount} bit{}; the result was placed in ${}.\n",
                if shift_amount == 1 { "" } else { "s" },
                register_name(destination_register)
            );
        };
        let load = |out: &mut Vec<u8>, label: &str, text: &str| {
            heading(out);
            put!(
                out,
                "    {label} — read {text} from memory at the effective address; placed the result in ${}.\n",
                register_name(target_register)
            );
            self.effective_address_line(out, source_register, offset);
        };
        let store = |out: &mut Vec<u8>, label: &str, text: &str| {
            heading(out);
            put!(
                out,
                "    {label} — wrote {text} from ${} into memory at the effective address.\n",
                register_name(target_register)
            );
            self.effective_address_line(out, source_register, offset);
        };
        let load_unaligned = |out: &mut Vec<u8>, label: &str, text: &str| {
            heading(out);
            put!(
                out,
                "    {label} — merged {text} into ${}; preserved the other bytes already there.\n",
                register_name(target_register)
            );
            self.effective_address_line(out, source_register, offset);
            out.extend_from_slice(b"    Typically paired with the matching opcode to assemble a full word from a potentially-misaligned address.\n");
        };
        let store_unaligned = |out: &mut Vec<u8>, label: &str, text: &str| {
            heading(out);
            put!(
                out,
                "    {label} — wrote {text} from ${} into the word containing the effective address; preserved the other bytes of that word.\n",
                register_name(target_register)
            );
            self.effective_address_line(out, source_register, offset);
            out.extend_from_slice(b"    Typically paired with the matching opcode to store a full word to a potentially-misaligned address.\n");
        };
        let floating_point_target: usize = instruction.floating_point_target();
        let load_floating_point = |out: &mut Vec<u8>, label: &str, width: i32| {
            heading(out);
            if width == 4 {
                put!(out, "    {label} — read 4 bytes from memory at the effective address; placed the result in FP register $f{floating_point_target}.\n");
            } else {
                put!(out, "    {label} — read 8 bytes from memory at the effective address; placed them in the FP register pair $f{floating_point_target} / $f{}.\n", floating_point_target + 1);
            }
            self.effective_address_line(out, source_register, offset);
            if width == 8 {
                out.extend_from_slice(
                    b"    ldc1 in spim requires 4-byte alignment; real MIPS requires 8-byte alignment.\n",
                );
            }
        };
        let store_floating_point = |out: &mut Vec<u8>, label: &str, width: i32| {
            heading(out);
            if width == 4 {
                put!(out, "    {label} — wrote 4 bytes from FP register $f{floating_point_target} into memory at the effective address.\n");
            } else {
                put!(out, "    {label} — wrote 8 bytes from the FP register pair $f{floating_point_target} / $f{} into memory at the effective address.\n", floating_point_target + 1);
            }
            self.effective_address_line(out, source_register, offset);
            if width == 8 {
                out.extend_from_slice(
                    b"    sdc1 in spim requires 4-byte alignment; real MIPS requires 8-byte alignment.\n",
                );
            }
        };
        let before = |register: usize| -> i32 { snapshot.registers[register] };
        let branch2 = |out: &mut Vec<u8>, label: &str, symbol: &str, taken: bool| {
            heading(out);
            put!(
                out,
                "    {label} — would transfer to 0x{:08x} if (${} {symbol} ${}).\n",
                self.branch_target(instruction),
                register_name(source_register),
                register_name(target_register)
            );
            out.extend_from_slice(b"  Comparison:\n");
            put!(
                out,
                "    {} {symbol} {}  →  {}  →  branch was {}\n",
                before(source_register),
                before(target_register),
                if taken { "true" } else { "false" },
                if taken { "taken" } else { "NOT taken" }
            );
        };
        let branch1 = |out: &mut Vec<u8>, label: &str, symbol: &str, taken: bool| {
            heading(out);
            put!(
                out,
                "    {label} — would transfer to 0x{:08x} if (${} {symbol} 0).\n",
                self.branch_target(instruction),
                register_name(source_register)
            );
            out.extend_from_slice(b"  Comparison:\n");
            put!(
                out,
                "    {} {symbol} 0  →  {}  →  branch was {}\n",
                before(source_register),
                if taken { "true" } else { "false" },
                if taken { "taken" } else { "NOT taken" }
            );
        };
        let hazard_barrier = |out: &mut Vec<u8>| {
            out.extend_from_slice(b"    The `.hb` (hazard barrier) form also waits until earlier\n    changes to processor state have taken effect; spim has no\n    such hazards, so it runs this as the plain jump.\n");
        };
        match instruction.opcode {
            TOKEN_ADD_OPCODE => r3(
                &mut out,
                "Add",
                "computed $rs + $rt as a signed sum; trapped on overflow",
            ),
            TOKEN_ADDU_OPCODE => r3(
                &mut out,
                "Add Unsigned",
                "computed $rs + $rt with no overflow trap",
            ),
            TOKEN_SUB_OPCODE => r3(
                &mut out,
                "Subtract",
                "computed $rs - $rt as a signed difference; trapped on overflow",
            ),
            TOKEN_SUBU_OPCODE => r3(
                &mut out,
                "Subtract Unsigned",
                "computed $rs - $rt with no overflow trap",
            ),
            TOKEN_AND_OPCODE => r3(
                &mut out,
                "Bitwise AND",
                "computed the bitwise AND of $rs and $rt",
            ),
            TOKEN_OR_OPCODE => r3(
                &mut out,
                "Bitwise OR",
                "computed the bitwise OR of $rs and $rt",
            ),
            TOKEN_XOR_OPCODE => r3(
                &mut out,
                "Bitwise XOR",
                "computed the bitwise XOR of $rs and $rt",
            ),
            TOKEN_NOR_OPCODE => r3(&mut out, "Bitwise NOR", "computed NOT($rs OR $rt)"),
            TOKEN_SLT_OPCODE => r3(
                &mut out,
                "Set on Less Than (signed)",
                "set the destination to 1 if $rs < $rt (signed), else 0",
            ),
            TOKEN_SLTU_OPCODE => r3(
                &mut out,
                "Set on Less Than (unsigned)",
                "set the destination to 1 if $rs < $rt (unsigned), else 0",
            ),
            TOKEN_MUL_OPCODE => r3(
                &mut out,
                "Multiply (MIPS32)",
                "computed the low 32 bits of $rs * $rt",
            ),
            TOKEN_ADDI_OPCODE => i2(
                &mut out,
                "Add Immediate",
                "computed $rs + immediate; trapped on overflow",
            ),
            TOKEN_ADDIU_OPCODE => i2(
                &mut out,
                "Add Immediate Unsigned",
                "computed $rs + sign-extended immediate, no overflow trap",
            ),
            TOKEN_ANDI_OPCODE => i2(
                &mut out,
                "AND Immediate",
                "computed $rs AND zero-extended immediate",
            ),
            TOKEN_ORI_OPCODE => i2(
                &mut out,
                "OR Immediate",
                "computed $rs OR zero-extended immediate",
            ),
            TOKEN_XORI_OPCODE => i2(
                &mut out,
                "XOR Immediate",
                "computed $rs XOR zero-extended immediate",
            ),
            TOKEN_SLTI_OPCODE => i2(
                &mut out,
                "Set Less Than Immediate (signed)",
                "set destination to 1 if $rs < imm (signed)",
            ),
            TOKEN_SLTIU_OPCODE => i2(
                &mut out,
                "Set Less Than Immediate (unsigned)",
                "set destination to 1 if $rs < imm (unsigned)",
            ),
            TOKEN_LUI_OPCODE => {
                heading(&mut out);
                put!(out, "    Load Upper Immediate — placed the 16-bit immediate into the\n    upper 16 bits of ${}, zeroing the lower 16. Often paired with\n    `ori` to construct a full 32-bit constant.\n", register_name(target_register));
            }
            TOKEN_SLL_OPCODE
                if destination_register == 0 && target_register == 0 && shift_amount == 0 =>
            {
                // nop = sll $0, $0, 0
                heading(&mut out);
                out.extend_from_slice("    No Operation. The processor took one cycle and did nothing.\n    (Encoded as `sll $0, $0, 0` — a shift of $zero with no destination.)\n".as_bytes());
            }
            TOKEN_SLL_OPCODE => shift(
                &mut out,
                "Shift Left Logical",
                "shifted $rt left, filling with 0",
            ),
            TOKEN_SRL_OPCODE => shift(
                &mut out,
                "Shift Right Logical",
                "shifted $rt right, filling with 0",
            ),
            TOKEN_SRA_OPCODE => shift(
                &mut out,
                "Shift Right Arithmetic",
                "shifted $rt right, filling with the sign bit",
            ),
            TOKEN_LW_OPCODE => load(&mut out, "Load Word", "a 32-bit word"),
            TOKEN_LB_OPCODE => load(&mut out, "Load Byte (signed)", "one byte, sign-extended"),
            TOKEN_LBU_OPCODE => load(&mut out, "Load Byte Unsigned", "one byte, zero-extended"),
            TOKEN_LH_OPCODE => load(&mut out, "Load Halfword (signed)", "16 bits, sign-extended"),
            TOKEN_LHU_OPCODE => load(&mut out, "Load Halfword Unsigned", "16 bits, zero-extended"),
            TOKEN_SW_OPCODE => store(&mut out, "Store Word", "the 32-bit value"),
            TOKEN_SB_OPCODE => store(&mut out, "Store Byte", "the low 8 bits"),
            TOKEN_SH_OPCODE => store(&mut out, "Store Halfword", "the low 16 bits"),
            TOKEN_LWL_OPCODE => load_unaligned(
                &mut out,
                "Load Word Left",
                "the high bytes of the addressed word",
            ),
            TOKEN_LWR_OPCODE => load_unaligned(
                &mut out,
                "Load Word Right",
                "the low bytes of the addressed word",
            ),
            TOKEN_SWL_OPCODE => {
                store_unaligned(&mut out, "Store Word Left", "the high bytes of $rt")
            }
            TOKEN_SWR_OPCODE => {
                store_unaligned(&mut out, "Store Word Right", "the low bytes of $rt")
            }
            TOKEN_LL_OPCODE => {
                heading(&mut out);
                put!(out, "    Load Linked — read a 32-bit word from memory at the effective address; placed the result in ${}.\n", register_name(target_register));
                self.effective_address_line(&mut out, source_register, offset);
                out.extend_from_slice(b"    On real multiprocessor MIPS, ll also tags a link register so a subsequent sc can detect intervening writes.  In spim's single-threaded model, ll is just a plain word load.\n");
            }
            TOKEN_SC_OPCODE => {
                heading(&mut out);
                put!(out, "    Store Conditional — wrote the 32-bit value from ${} into memory at the effective address.\n", register_name(target_register));
                self.effective_address_line(&mut out, source_register, offset);
                put!(out, "    On real multiprocessor MIPS, sc only succeeds if no intervening write happened since the matching ll, and writes 1 (success) or 0 (failure) to ${0}.  In spim, sc always succeeds and does NOT update ${0}.\n", register_name(target_register));
            }
            TOKEN_LWC1_OPCODE => load_floating_point(&mut out, "Load Word Coprocessor 1", 4),
            TOKEN_LDC1_OPCODE => load_floating_point(&mut out, "Load Double Coprocessor 1", 8),
            TOKEN_SWC1_OPCODE => store_floating_point(&mut out, "Store Word Coprocessor 1", 4),
            TOKEN_SDC1_OPCODE => store_floating_point(&mut out, "Store Double Coprocessor 1", 8),
            TOKEN_BEQ_OPCODE => branch2(
                &mut out,
                "Branch if Equal",
                "==",
                before(source_register) == before(target_register),
            ),
            TOKEN_BNE_OPCODE => branch2(
                &mut out,
                "Branch if Not Equal",
                "!=",
                before(source_register) != before(target_register),
            ),
            TOKEN_BGEZ_OPCODE => branch1(
                &mut out,
                "Branch if Greater or Equal Zero",
                ">=",
                before(source_register) >= 0,
            ),
            TOKEN_BGTZ_OPCODE => branch1(
                &mut out,
                "Branch if Greater Than Zero",
                ">",
                before(source_register) > 0,
            ),
            TOKEN_BLEZ_OPCODE => branch1(
                &mut out,
                "Branch if Less or Equal Zero",
                "<=",
                before(source_register) <= 0,
            ),
            TOKEN_BLTZ_OPCODE => branch1(
                &mut out,
                "Branch if Less Than Zero",
                "<",
                before(source_register) < 0,
            ),
            TOKEN_J_OPCODE => {
                heading(&mut out);
                put!(
                    out,
                    "    Jump — jumped unconditionally to 0x{:08x}.\n",
                    self.jump_target(instruction.target())
                );
            }
            TOKEN_JAL_OPCODE => {
                heading(&mut out);
                put!(out, "    Jump and Link — saved the return address into $ra,\n    then jumped to 0x{:08x}.\n", self.jump_target(instruction.target()));
                out.extend_from_slice(
                    b"    (Standard subroutine call: $ra holds the return address.)\n",
                );
            }
            TOKEN_JR_OPCODE | TOKEN_JR_HB_OPCODE => {
                heading(&mut out);
                put!(out, "    Jump Register — jumped to the address held in ${}.\n    (Used to return from a subroutine when $rs == $ra.)\n    Destination = 0x{:08x}.\n", register_name(source_register), before(source_register) as u32);
                if instruction.opcode == TOKEN_JR_HB_OPCODE {
                    hazard_barrier(&mut out);
                }
            }
            TOKEN_JALR_OPCODE | TOKEN_JALR_HB_OPCODE => {
                heading(&mut out);
                put!(out, "    Jump and Link Register — saved the return address into ${},\n    then jumped to the address in ${} (0x{:08x}).\n", register_name(destination_register), register_name(source_register), before(source_register) as u32);
                if instruction.opcode == TOKEN_JALR_HB_OPCODE {
                    hazard_barrier(&mut out);
                }
            }
            TOKEN_MFHI_OPCODE => {
                heading(&mut out);
                put!(out, "    Move From HI — copied the special HI register into ${}.\n    HI holds the high half of a multiplication, or the remainder of a division.\n", register_name(destination_register));
            }
            TOKEN_MFLO_OPCODE => {
                heading(&mut out);
                put!(out, "    Move From LO — copied the special LO register into ${}.\n    LO holds the low half of a multiplication, or the quotient of a division.\n", register_name(destination_register));
            }
            TOKEN_MULT_OPCODE => {
                heading(&mut out);
                put!(out, "    Multiply (signed) — computed ${} * ${} as a 64-bit result.\n    The high 32 bits went to HI; the low 32 bits went to LO.\n    Use mfhi / mflo to retrieve them.\n", register_name(source_register), register_name(target_register));
            }
            TOKEN_DIV_OPCODE => {
                heading(&mut out);
                put!(out, "    Divide (signed) — computed ${} / ${}.\n    Quotient went to LO; remainder went to HI.\n", register_name(source_register), register_name(target_register));
            }
            TOKEN_MULTU_OPCODE => {
                heading(&mut out);
                put!(out, "    Multiply Unsigned — computed ${} * ${} as a 64-bit unsigned result.\n    The high 32 bits went to HI; the low 32 bits went to LO.\n    Use mfhi / mflo to retrieve them. No overflow trap.\n", register_name(source_register), register_name(target_register));
            }
            TOKEN_DIVU_OPCODE => {
                heading(&mut out);
                put!(out, "    Divide Unsigned — computed ${} / ${}, treating both operands as unsigned.\n    Quotient went to LO; remainder went to HI.\n", register_name(source_register), register_name(target_register));
            }
            TOKEN_SYSCALL_OPCODE => self.syscall_prose(&mut out),
            _ => out.extend_from_slice(
                "  (no detailed explanation for this opcode yet — see the disassembly above)\n"
                    .as_bytes(),
            ),
        }
        out
    }

    /// The machine prose of a `syscall` (`explain_syscall`).  The call
    /// number is the `$v0` before it ran: `read_int` overwrites `$v0`.
    fn syscall_prose(&self, out: &mut Vec<u8>) {
        let v0: i32 = self.explain.snapshot.registers[crate::registers::VALUE_REGISTER_0];
        out.extend_from_slice(b"  What it did:\n");
        out.extend_from_slice(b"    System Call \xe2\x80\x94 invoked the kernel.  The call number was in $v0;\n    arguments were in $a0..$a3 (and $f12 for floats).\n");
        match v0 {
            1 => out.extend_from_slice("    $v0 = 1  →  print_int: printed the integer in $a0.\n  Output:\n    Wrote the integer to the console.\n".as_bytes()),
            4 => out.extend_from_slice("    $v0 = 4  →  print_string: printed the null-terminated\n    string whose address was in $a0.\n  Output:\n    Wrote the string to the console.\n".as_bytes()),
            5 => out.extend_from_slice("    $v0 = 5  →  read_int: read an integer from the console\n    and returned it in $v0.\n".as_bytes()),
            8 => out.extend_from_slice("    $v0 = 8  →  read_string: read a string into the buffer\n    at $a0, up to $a1 bytes.\n".as_bytes()),
            10 => out.extend_from_slice("    $v0 = 10 →  exit: halted the program.\n".as_bytes()),
            11 => out.extend_from_slice("    $v0 = 11 →  print_char: printed the byte in $a0 as a character.\n  Output:\n    Wrote one character to the console.\n".as_bytes()),
            _ => put!(out, "    $v0 = {v0} (no detailed explanation for this syscall yet).\n"),
        }
    }

    /// The field box of `instruction`'s encoding
    /// (`explain_write_bit_layout`); empty for the all-zero `nop`.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// use spimulator::machine::Machine;
    /// use spimulator::opcodes::TOKEN_ADDU_OPCODE;
    ///
    /// let machine: Machine = Machine::new();
    /// let addu: Instruction = Instruction::r_type(TOKEN_ADDU_OPCODE, 10, 8, 9);
    /// let layout: String = String::from_utf8(machine.bit_layout(&addu)).expect("UTF-8");
    /// assert!(layout.starts_with("  Bit layout (R-type, encoding 0x01095021):\n"));
    /// assert!(layout.ends_with("       funct=0x21 selects the `addu` instruction.\n"));
    /// ```
    pub fn bit_layout(&self, instruction: &Instruction) -> Vec<u8> {
        let mut out: Vec<u8> = Vec::new();
        let encoding: u32 = instruction.encode() as u32;
        // A nop really does encode to 0; "all zeros" says nothing a
        // student needs.
        if encoding == 0 {
            return out;
        }
        let mnemonic: &str = opcode_name(instruction);
        let opcode: u32 = (encoding >> 26) & 0x3f;
        let source_register: u32 = (encoding >> 21) & 0x1f;
        let target_register: u32 = (encoding >> 16) & 0x1f;
        match opcode {
            0x00 | 0x1c | 0x1f => {
                let destination_register: u32 = (encoding >> 11) & 0x1f;
                let shift_amount: u32 = (encoding >> 6) & 0x1f;
                let function_field: u32 = encoding & 0x3f;
                let group: &str = match opcode {
                    0x00 => "SPECIAL",
                    0x1c => "SPECIAL2",
                    _ => "SPECIAL3",
                };
                put!(out, "  Bit layout (R-type, encoding 0x{encoding:08x}):\n");
                hex_binary_table(&mut out, encoding);
                put!(
                    out,
                    "     31    26 25  21 20  16 15  11 10   6 5     0\n    ┌────────┬───────┬───────┬───────┬───────┬────────┐\n    │ {} │ {} │ {} │ {} │ {} │ {} │\n    └────────┴───────┴───────┴───────┴───────┴────────┘\n      opcode    rs      rt      rd     shamt    funct\n       = {opcode:<2}   = ${:<4} = ${:<4} = ${:<4}   = {shift_amount:<2}    = 0x{function_field:02x}\n    -> opcode=0x{opcode:02x} ({group}) tells the CPU to look at funct;\n       funct=0x{function_field:02x} selects the `{mnemonic}` instruction.\n",
                    bits(encoding, 31, 26),
                    bits(encoding, 25, 21),
                    bits(encoding, 20, 16),
                    bits(encoding, 15, 11),
                    bits(encoding, 10, 6),
                    bits(encoding, 5, 0),
                    field_name(source_register),
                    field_name(target_register),
                    field_name(destination_register)
                );
            }
            0x02 | 0x03 => {
                let target: u32 = encoding & 0x03ff_ffff;
                put!(out, "  Bit layout (J-type, encoding 0x{encoding:08x}):\n");
                hex_binary_table(&mut out, encoding);
                put!(
                    out,
                    "     31    26 25                          0\n    ┌────────┬────────────────────────────┐\n    │ {} │ {} │\n    └────────┴────────────────────────────┘\n      opcode         target (26-bit word index)\n      = 0x{opcode:02x}  = 0x{target:07x}  ->  jump addr = (PC[31:28] | target<<2) = 0x{:08x}\n    -> opcode=0x{opcode:02x} selects the `{mnemonic}` instruction.\n",
                    bits(encoding, 31, 26),
                    bits(encoding, 25, 0),
                    self.jump_target(target)
                );
            }
            _ => {
                let unsigned_immediate: bool = immediate_not_sign_extended(opcode);
                let immediate: u32 = encoding & 0xffff;
                let value: i32 = if unsigned_immediate {
                    immediate as i32
                } else {
                    i32::from(immediate as u16 as i16)
                };
                put!(out, "  Bit layout (I-type, encoding 0x{encoding:08x}):\n");
                hex_binary_table(&mut out, encoding);
                put!(
                    out,
                    "     31    26 25  21 20  16 15                 0\n    ┌────────┬───────┬───────┬──────────────────┐\n    │ {} │ {} │ {} │ {} │\n    └────────┴───────┴───────┴──────────────────┘\n      opcode    rs      rt        immediate (16-bit)\n      = 0x{opcode:02x}  = ${:<4} = ${:<4}   = {value}  ({}) / 0x{immediate:04x}\n    -> opcode=0x{opcode:02x} selects the `{mnemonic}` instruction.\n",
                    bits(encoding, 31, 26),
                    bits(encoding, 25, 21),
                    bits(encoding, 20, 16),
                    bits(encoding, 15, 0),
                    field_name(source_register),
                    field_name(target_register),
                    if unsigned_immediate { "unsigned" } else { "signed" }
                );
            }
        }
        out
    }

    /// The step-by-step decode of `instruction`'s encoding, frame by
    /// frame (`explain_write_decoding_steps`); empty for the all-zero
    /// `nop`.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// use spimulator::machine::Machine;
    /// use spimulator::opcodes::TOKEN_ADDU_OPCODE;
    ///
    /// let machine: Machine = Machine::new();
    /// let addu: Instruction = Instruction::r_type(TOKEN_ADDU_OPCODE, 10, 8, 9);
    /// let frames: String = String::from_utf8(machine.decoding_steps(&addu)).expect("UTF-8");
    /// assert!(frames.starts_with("  Decoding 0x01095021 step by step:\n"));
    /// assert!(frames.contains("  Step 3 — read the remaining R-type fields.\n"));
    /// ```
    pub fn decoding_steps(&self, instruction: &Instruction) -> Vec<u8> {
        let mut out: Vec<u8> = Vec::new();
        let encoding: u32 = instruction.encode() as u32;
        if encoding == 0 {
            return out;
        }
        let mnemonic: &str = opcode_name(instruction);
        let opcode: u32 = (encoding >> 26) & 0x3f;
        put!(out, "  Decoding 0x{encoding:08x} step by step:\n");
        hex_binary_table(&mut out, encoding);
        out.push(b'\n');
        let steps: u32 = if matches!(opcode, 0x00 | 0x1c | 0x1f | 0x01) {
            3
        } else {
            2
        };
        for step in 1..=steps {
            if step > 1 {
                out.push(b'\n');
            }
            match opcode {
                0x00 | 0x1c | 0x1f => self.r_decode_step(&mut out, encoding, step, mnemonic),
                0x01 => register_immediate_decode_step(
                    &mut out,
                    encoding,
                    step,
                    mnemonic,
                    self.options.delayed_branches,
                ),
                0x02 | 0x03 => self.j_decode_step(&mut out, encoding, step, mnemonic),
                // Every other primary opcode is I-type.
                _ => i_decode_step(&mut out, encoding, step, mnemonic),
            }
        }
        out
    }

    /// One frame of an R-type decode (`render_r_decode_step`).
    fn r_decode_step(&self, out: &mut Vec<u8>, encoding: u32, step: u32, mnemonic: &str) {
        let opcode: u32 = (encoding >> 26) & 0x3f;
        let group: &str = match opcode {
            0x00 => "SPECIAL",
            0x1c => "SPECIAL2",
            _ => "SPECIAL3",
        };
        let source_register: u32 = (encoding >> 21) & 0x1f;
        let target_register: u32 = (encoding >> 16) & 0x1f;
        let destination_register: u32 = (encoding >> 11) & 0x1f;
        let shift_amount: u32 = (encoding >> 6) & 0x1f;
        let function_field: u32 = encoding & 0x3f;
        let known = |bits_text: String, at: u32, unknown: &str| -> String {
            if step >= at {
                bits_text
            } else {
                unknown.to_string()
            }
        };
        match step {
            1 => out.extend_from_slice("  Step 1 — start with the opcode.\n".as_bytes()),
            2 => out.extend_from_slice("  Step 2 — read funct (bits [5:0]).\n".as_bytes()),
            _ => out.extend_from_slice("  Step 3 — read the remaining R-type fields.\n".as_bytes()),
        }
        put!(
            out,
            "  ┌────────┬───────┬───────┬───────┬───────┬────────┐\n  │ {} │ {} │ {} │ {} │ {} │ {} │\n  └────────┴───────┴───────┴───────┴───────┴────────┘\n",
            bits(encoding, 31, 26),
            known(bits(encoding, 25, 21), 3, UNKNOWN5),
            known(bits(encoding, 20, 16), 3, UNKNOWN5),
            known(bits(encoding, 15, 11), 3, UNKNOWN5),
            known(bits(encoding, 10, 6), 3, UNKNOWN5),
            known(bits(encoding, 5, 0), 2, UNKNOWN6)
        );
        let name = |at: u32, text: &'static str| -> &'static str {
            if step >= at {
                text
            } else {
                "?"
            }
        };
        put!(
            out,
            "   opcode    {:<7} {:<7} {:<7} {:<7} {}\n",
            name(3, "rs"),
            name(3, "rt"),
            name(3, "rd"),
            name(3, "shamt"),
            name(2, "funct")
        );
        match step {
            1 => {
                put!(out, "   = 0x{opcode:02x}\n");
                put!(out, "  Opcode 0x{opcode:02x} is the {group} group. The CPU can't decide the\n  operation from the opcode alone — read the funct field next.\n");
            }
            2 => {
                put!(
                    out,
                    "   = 0x{opcode:02x}                                       = 0x{function_field:02x}\n"
                );
                let name: &str = if opcode == 0 {
                    special_function_name(function_field).unwrap_or(mnemonic)
                } else {
                    mnemonic
                };
                put!(out, "  In the {group} table, funct=0x{function_field:02x} is `{name}`. Now we know\n  this is R-type {name}, so the remaining fields are rs, rt, rd,\n  shamt — read them in turn.\n");
            }
            _ => {
                put!(
                    out,
                    "   = 0x{opcode:02x}    = ${:<5} = ${:<5} = ${:<5} = {shift_amount:<5} = 0x{function_field:02x}\n",
                    field_name(source_register),
                    field_name(target_register),
                    field_name(destination_register)
                );
                if !matches!(mnemonic, "sll" | "srl" | "sra") {
                    put!(
                        out,
                        "                                     (unused for {mnemonic})\n"
                    );
                }
            }
        }
    }

    /// One frame of a J-type decode (`render_j_decode_step`).
    fn j_decode_step(&self, out: &mut Vec<u8>, encoding: u32, step: u32, mnemonic: &str) {
        let opcode: u32 = (encoding >> 26) & 0x3f;
        let target: u32 = encoding & 0x03ff_ffff;
        if step == 1 {
            out.extend_from_slice("  Step 1 — start with the opcode.\n".as_bytes());
        } else {
            out.extend_from_slice("  Step 2 — read the target field.\n".as_bytes());
        }
        put!(
            out,
            "  ┌────────┬────────────────────────────┐\n  │ {} │ {} │\n  └────────┴────────────────────────────┘\n",
            bits(encoding, 31, 26),
            if step >= 2 { bits(encoding, 25, 0) } else { UNKNOWN26.to_string() }
        );
        put!(
            out,
            "   opcode    {}\n",
            if step >= 2 {
                "target (26-bit word index)"
            } else {
                "?"
            }
        );
        if step == 1 {
            put!(out, "   = 0x{opcode:02x}\n");
            put!(out, "  Opcode 0x{opcode:02x} in the primary table is `{mnemonic}`. J-type —\n  one big target field below.\n");
        } else {
            put!(
                out,
                "   = 0x{opcode:02x}    = 0x{target:07x}\n             -> actual address = (PC[31:28] | target<<2)\n                                = 0x{:08x}\n",
                self.jump_target(target)
            );
        }
    }
}

/// One frame of an I-type decode (`render_i_decode_step`).
fn i_decode_step(out: &mut Vec<u8>, encoding: u32, step: u32, mnemonic: &str) {
    let opcode: u32 = (encoding >> 26) & 0x3f;
    let source_register: u32 = (encoding >> 21) & 0x1f;
    let target_register: u32 = (encoding >> 16) & 0x1f;
    let immediate: u32 = encoding & 0xffff;
    let unsigned_immediate: bool = immediate_not_sign_extended(opcode);
    if step == 1 {
        out.extend_from_slice("  Step 1 — start with the opcode.\n".as_bytes());
    } else {
        out.extend_from_slice("  Step 2 — read the remaining I-type fields.\n".as_bytes());
    }
    let known = |bits_text: String, unknown: &str| -> String {
        if step >= 2 {
            bits_text
        } else {
            unknown.to_string()
        }
    };
    put!(
        out,
        "  ┌────────┬───────┬───────┬──────────────────┐\n  │ {} │ {} │ {} │ {} │\n  └────────┴───────┴───────┴──────────────────┘\n",
        bits(encoding, 31, 26),
        known(bits(encoding, 25, 21), UNKNOWN5),
        known(bits(encoding, 20, 16), UNKNOWN5),
        known(bits(encoding, 15, 0), UNKNOWN16)
    );
    put!(
        out,
        "   opcode    {:<7} {:<7} {}\n",
        if step >= 2 { "rs" } else { "?" },
        if step >= 2 { "rt" } else { "?" },
        if step < 2 {
            "?"
        } else if unsigned_immediate {
            "imm (16-bit, unsigned)"
        } else {
            "imm (16-bit, signed)"
        }
    );
    if step == 1 {
        put!(out, "   = 0x{opcode:02x}\n");
        put!(
            out,
            "  Opcode 0x{opcode:02x} in the primary table is `{mnemonic}`. This is an\n  I-type instruction; the rest of the word is rs, rt, and\n  a 16-bit {} immediate.\n",
            if unsigned_immediate { "unsigned" } else { "signed" }
        );
    } else {
        let value: i32 = if unsigned_immediate {
            immediate as i32
        } else {
            i32::from(immediate as u16 as i16)
        };
        put!(
            out,
            "   = 0x{opcode:02x}    = ${:<5} = ${:<5} = {value}  (0x{immediate:04x})\n",
            field_name(source_register),
            field_name(target_register)
        );
    }
}

/// One frame of a REGIMM decode (`render_register_immediate_decode_step`).
fn register_immediate_decode_step(
    out: &mut Vec<u8>,
    encoding: u32,
    step: u32,
    mnemonic: &str,
    delayed_branches: bool,
) {
    let opcode: u32 = (encoding >> 26) & 0x3f;
    let source_register: u32 = (encoding >> 21) & 0x1f;
    let target_register: u32 = (encoding >> 16) & 0x1f;
    let immediate: i32 = i32::from((encoding & 0xffff) as u16 as i16);
    let name: &str = register_immediate_name(target_register).unwrap_or(mnemonic);
    match step {
        1 => out.extend_from_slice("  Step 1 — start with the opcode.\n".as_bytes()),
        2 => out.extend_from_slice("  Step 2 — read rt-as-selector (bits [20:16]).\n".as_bytes()),
        _ => out.extend_from_slice("  Step 3 — read the rs and offset fields.\n".as_bytes()),
    }
    put!(
        out,
        "  ┌────────┬───────┬───────┬──────────────────┐\n  │ {} │ {} │ {} │ {} │\n  └────────┴───────┴───────┴──────────────────┘\n",
        bits(encoding, 31, 26),
        if step >= 3 { bits(encoding, 25, 21) } else { UNKNOWN5.to_string() },
        if step >= 2 { bits(encoding, 20, 16) } else { UNKNOWN5.to_string() },
        if step >= 3 { bits(encoding, 15, 0) } else { UNKNOWN16.to_string() }
    );
    put!(
        out,
        "   opcode    {:<7} {:<7} {}\n",
        if step >= 3 { "rs" } else { "?" },
        if step >= 2 { "rt-sel" } else { "?" },
        if step >= 3 { "offset (signed)" } else { "?" }
    );
    match step {
        1 => {
            put!(out, "   = 0x{opcode:02x}\n");
            put!(out, "  Opcode 0x{opcode:02x} is the REGIMM group. Like SPECIAL, but the\n  selector is in the rt field — not funct. Read rt next.\n");
        }
        2 => {
            put!(out, "   = 0x{opcode:02x}            = {name}\n");
            put!(out, "  In the REGIMM table, rt=0x{target_register:02x} is `{name}`. This is I-type\n  with a register tested against zero and a 16-bit branch\n  displacement.\n");
        }
        _ => {
            put!(
                out,
                "   = 0x{opcode:02x}    = ${:<5} = {name:<6} = {immediate}  (target = {} + (offset<<2))\n",
                field_name(source_register),
                if delayed_branches { "PC+4" } else { "PC" }
            );
        }
    }
}

/// Unit tests of the private helpers, which a doc test cannot reach.
#[cfg(test)]
mod tests {
    use super::*;

    /// Placeholders become the instruction's registers; a field given as
    /// none, or a longer word, stays.
    #[test]
    fn substitute_field_registers_names_the_registers() {
        assert_eq!(
            substitute_field_registers("$rs + $rt — $rd", Some(8), Some(9), None),
            "$t0 + $t1 — $rd"
        );
        assert_eq!(
            substitute_field_registers("$rsx $rs", Some(0), None, None),
            "$rsx $zero"
        );
    }

    /// The bits of a field, most significant first.
    #[test]
    fn bits_most_significant_first() {
        assert_eq!(bits(0b1010_0000, 7, 4), "1010");
        assert_eq!(bits(0x8000_0000, 31, 26), "100000");
    }
}
