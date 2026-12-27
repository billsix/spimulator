//! Teaching mode: an instruction written as C (`explain-c.c`).
//!
//! The learner knows a little C, so every narrated step shows the
//! instruction as a C statement, with registers as variables.  A
//! statement is a mnemonic and its operands, either parsed from the line
//! the student wrote or rebuilt from a real instruction's fields; the
//! table below gives each mnemonic its C shape.
//!
//! # Examples
//!
//! ```
//! use spimulator::explain_c::{parse_statement, render_c, Statement};
//! use spimulator::explain_source::SourceFiles;
//!
//! let (statement, shown): (Statement, Vec<u8>) =
//!     parse_statement(b"loop:  addi $t0, $t0, -8   # count down").expect("an instruction");
//! assert_eq!(shown, b"addi $t0, $t0, -8");
//! let sources: SourceFiles = SourceFiles::default();
//! assert_eq!(render_c(&statement, &sources, 0, 0, 160), b"t0 = t0 - 8;");
//! ```

use crate::explain_source::SourceFiles;
use crate::registers::REGISTER_NAMES;

/// The size of the C engine's operand text buffers: a text keeps at most
/// one byte less.
pub const OPERAND_TEXT_SIZE: usize = 64;

/// The most operands a statement keeps.
pub const OPERAND_MAX: usize = 4;

/// The size of the C engine's mnemonic buffer: a longer mnemonic is no
/// statement.
const MNEMONIC_SIZE: usize = 16;

/// What an operand is.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum OperandKind {
    /// `$t0`.
    #[default]
    Register,
    /// `10`, `0x1f`, `'a'`.
    Number,
    /// `-8($fp)`, `($t0)`, `label($t0)`.
    Memory,
    /// A name, or name+constant; also anything else.
    Label,
}

/// One operand of a statement.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Operand {
    /// What it is.
    pub kind: OperandKind,
    /// As written, without spaces.
    pub text: Vec<u8>,
    /// A register: the register; a memory operand: the base, or -1.
    pub register_number: i32,
    /// A number: its value; a memory operand: the offset.
    pub number: i32,
    /// A memory operand: the label before `(`, or empty.
    pub label: Vec<u8>,
}

/// One instruction as its mnemonic and operands: the line the student
/// wrote, or a real instruction rebuilt from its fields.
///
/// It keeps four operand slots, as the C struct does: a slot past
/// `count` is empty.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Statement {
    /// The mnemonic.
    pub mnemonic: Vec<u8>,
    /// The operands; the first `count` are in use.
    pub operands: [Operand; OPERAND_MAX],
    /// How many operands it has.
    pub count: usize,
}

/// What kind of step a statement is, for the outcome sentence.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StatementKind {
    /// Computes or copies; falls through.
    Plain,
    /// Writes memory.
    Store,
    /// A conditional branch.
    Branch,
    /// An unconditional branch or jump to a label.
    Goto,
    /// `jal`, `bal`, `jalr`.
    Call,
    /// `jr`.
    Return,
    /// `syscall`.
    Syscall,
    /// No C rendering.
    Unknown,
}

/// The C a mnemonic becomes.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Shape {
    /// `d = a OP b;`
    Binary,
    /// `d = ~(a | b);`
    Nor,
    /// `d = (a OP b);`
    Compare,
    /// `d = a;`
    Copy,
    /// `d = OPa;`
    Unary,
    /// `d = abs(a);`
    Absolute,
    /// `d = a << 16;`
    LoadUpper,
    /// `d = memory;`
    Load,
    /// `memory = a;`
    Store,
    /// `if (a OP b) goto label;`
    BranchTwo,
    /// `if (a OP 0) goto label;`
    BranchZero,
    /// `goto label;`
    Goto,
    /// `label();`
    Call,
    /// `return;` or `goto *a;`
    JumpRegister,
    /// `(*a)();`
    CallRegister,
    /// `lo = a * b;`
    Multiply,
    /// `lo = a / b; hi = a % b;`
    Divide,
    /// `d = hi;`
    FromHighLow,
    /// `hi = a;`
    ToHighLow,
    /// `;`
    Nothing,
}

/// One row of the mnemonic-to-C table.
#[derive(Clone, Copy, Debug)]
struct CForm {
    /// The mnemonic.
    mnemonic: &'static str,
    /// How many operands the row is for.
    operand_count: usize,
    /// The C it becomes.
    shape: Shape,
    /// The C operator, or the hi/lo name; empty for none.
    operator_text: &'static str,
    /// A load or store: the C type of the memory.
    type_name: Option<&'static str>,
    /// The operands are compared or shifted unsigned.
    is_unsigned: bool,
}

/// A row with an operator (or none) and no type, signed.
const fn form(mnemonic: &'static str, count: usize, shape: Shape, operator: &'static str) -> CForm {
    CForm {
        mnemonic,
        operand_count: count,
        shape,
        operator_text: operator,
        type_name: None,
        is_unsigned: false,
    }
}

/// The same row, unsigned.
const fn unsigned(row: CForm) -> CForm {
    CForm {
        is_unsigned: true,
        ..row
    }
}

/// A load or store row with the C type of its memory.
const fn memory(mnemonic: &'static str, shape: Shape, type_name: &'static str) -> CForm {
    CForm {
        mnemonic,
        operand_count: 2,
        shape,
        operator_text: "",
        type_name: Some(type_name),
        is_unsigned: false,
    }
}

/// The mnemonic-to-C table (`forms`), written by hand: it is keyed by
/// mnemonic and operand count and includes pseudo-instructions.
const FORMS: &[CForm] = &[
    form("add", 3, Shape::Binary, "+"),
    form("addu", 3, Shape::Binary, "+"),
    form("addi", 3, Shape::Binary, "+"),
    form("addiu", 3, Shape::Binary, "+"),
    form("sub", 3, Shape::Binary, "-"),
    form("subu", 3, Shape::Binary, "-"),
    form("and", 3, Shape::Binary, "&"),
    form("andi", 3, Shape::Binary, "&"),
    form("or", 3, Shape::Binary, "|"),
    form("ori", 3, Shape::Binary, "|"),
    form("xor", 3, Shape::Binary, "^"),
    form("xori", 3, Shape::Binary, "^"),
    form("sll", 3, Shape::Binary, "<<"),
    form("sllv", 3, Shape::Binary, "<<"),
    form("sra", 3, Shape::Binary, ">>"),
    form("srav", 3, Shape::Binary, ">>"),
    unsigned(form("srl", 3, Shape::Binary, ">>")),
    unsigned(form("srlv", 3, Shape::Binary, ">>")),
    form("mul", 3, Shape::Binary, "*"),
    form("div", 3, Shape::Binary, "/"),
    unsigned(form("divu", 3, Shape::Binary, "/")),
    form("rem", 3, Shape::Binary, "%"),
    unsigned(form("remu", 3, Shape::Binary, "%")),
    form("nor", 3, Shape::Nor, ""),
    form("slt", 3, Shape::Compare, "<"),
    form("slti", 3, Shape::Compare, "<"),
    unsigned(form("sltu", 3, Shape::Compare, "<")),
    unsigned(form("sltiu", 3, Shape::Compare, "<")),
    form("seq", 3, Shape::Compare, "=="),
    form("sne", 3, Shape::Compare, "!="),
    form("sge", 3, Shape::Compare, ">="),
    unsigned(form("sgeu", 3, Shape::Compare, ">=")),
    form("sgt", 3, Shape::Compare, ">"),
    unsigned(form("sgtu", 3, Shape::Compare, ">")),
    form("sle", 3, Shape::Compare, "<="),
    unsigned(form("sleu", 3, Shape::Compare, "<=")),
    form("li", 2, Shape::Copy, ""),
    form("la", 2, Shape::Copy, ""),
    form("move", 2, Shape::Copy, ""),
    form("neg", 2, Shape::Unary, "-"),
    form("negu", 2, Shape::Unary, "-"),
    form("not", 2, Shape::Unary, "~"),
    form("abs", 2, Shape::Absolute, ""),
    form("lui", 2, Shape::LoadUpper, ""),
    memory("lw", Shape::Load, "int32_t"),
    memory("lh", Shape::Load, "int16_t"),
    memory("lhu", Shape::Load, "uint16_t"),
    memory("lb", Shape::Load, "int8_t"),
    memory("lbu", Shape::Load, "uint8_t"),
    memory("sw", Shape::Store, "int32_t"),
    memory("sh", Shape::Store, "int16_t"),
    memory("sb", Shape::Store, "int8_t"),
    form("beq", 3, Shape::BranchTwo, "=="),
    form("bne", 3, Shape::BranchTwo, "!="),
    form("blt", 3, Shape::BranchTwo, "<"),
    unsigned(form("bltu", 3, Shape::BranchTwo, "<")),
    form("ble", 3, Shape::BranchTwo, "<="),
    unsigned(form("bleu", 3, Shape::BranchTwo, "<=")),
    form("bgt", 3, Shape::BranchTwo, ">"),
    unsigned(form("bgtu", 3, Shape::BranchTwo, ">")),
    form("bge", 3, Shape::BranchTwo, ">="),
    unsigned(form("bgeu", 3, Shape::BranchTwo, ">=")),
    form("beqz", 2, Shape::BranchZero, "=="),
    form("bnez", 2, Shape::BranchZero, "!="),
    form("bltz", 2, Shape::BranchZero, "<"),
    form("blez", 2, Shape::BranchZero, "<="),
    form("bgtz", 2, Shape::BranchZero, ">"),
    form("bgez", 2, Shape::BranchZero, ">="),
    form("b", 1, Shape::Goto, ""),
    form("j", 1, Shape::Goto, ""),
    form("jal", 1, Shape::Call, ""),
    form("bal", 1, Shape::Call, ""),
    form("jr", 1, Shape::JumpRegister, ""),
    form("jr.hb", 1, Shape::JumpRegister, ""),
    form("jalr", 1, Shape::CallRegister, ""),
    form("jalr", 2, Shape::CallRegister, ""),
    form("jalr.hb", 1, Shape::CallRegister, ""),
    form("jalr.hb", 2, Shape::CallRegister, ""),
    form("mult", 2, Shape::Multiply, ""),
    unsigned(form("multu", 2, Shape::Multiply, "")),
    form("div", 2, Shape::Divide, ""),
    unsigned(form("divu", 2, Shape::Divide, "")),
    form("mfhi", 1, Shape::FromHighLow, "hi"),
    form("mflo", 1, Shape::FromHighLow, "lo"),
    form("mthi", 1, Shape::ToHighLow, "hi"),
    form("mtlo", 1, Shape::ToHighLow, "lo"),
    form("nop", 0, Shape::Nothing, ""),
];

/// The table row for `statement`'s mnemonic and operand count.
fn find_form(statement: &Statement) -> Option<&'static CForm> {
    FORMS.iter().find(|row: &&CForm| {
        row.operand_count == statement.count && row.mnemonic.as_bytes() == statement.mnemonic
    })
}

/// `text`, cut to what a C buffer of `size` bytes holds (`size - 1`
/// bytes), as `snprintf` cuts it.
///
/// # Examples
///
/// ```
/// use spimulator::explain_c::bounded;
///
/// assert_eq!(bounded(b"abcdef".to_vec(), 4), b"abc");
/// assert_eq!(bounded(b"ab".to_vec(), 4), b"ab");
/// ```
pub fn bounded(mut text: Vec<u8>, size: usize) -> Vec<u8> {
    text.truncate(size.saturating_sub(1));
    text
}

/// The `$`-less name of integer register `number`, `zero` for register 0
/// (`explain_register_name`).
///
/// # Examples
///
/// ```
/// use spimulator::explain_c::register_name;
///
/// assert_eq!(register_name(0), "zero");
/// assert_eq!(register_name(8), "t0");
/// ```
pub fn register_name(number: usize) -> &'static str {
    if number == 0 {
        "zero"
    } else {
        REGISTER_NAMES[number & 31]
    }
}

/// The number of the integer register `name` (without its `$`), or -1.
fn register_number_of(name: &[u8]) -> i32 {
    if name.first().is_some_and(u8::is_ascii_digit) {
        // strtol: all digits, and below 32 (a long run saturates).
        if !name.iter().all(u8::is_ascii_digit) {
            return -1;
        }
        let value: u64 = name.iter().fold(0_u64, |accumulator: u64, digit: &u8| {
            accumulator
                .saturating_mul(10)
                .saturating_add(u64::from(digit - b'0'))
        });
        if value < 32 {
            value as i32
        } else {
            -1
        }
    } else if name == b"zero" {
        0
    } else if name == b"s8" {
        30
    } else {
        REGISTER_NAMES
            .iter()
            .position(|register: &&str| register.as_bytes() == name)
            .map_or(-1, |number: usize| number as i32)
    }
}

/// C's `strtoll(text, &end, 0)` when it reads the whole text: leading
/// white space, a sign, then a hex (`0x`), octal (`0`) or decimal number;
/// a value out of range saturates.  None when anything is left over.
fn whole_number(text: &[u8]) -> Option<i64> {
    let mut at: usize = 0;
    while at < text.len() && matches!(text[at], b' ' | b'\t' | b'\n' | b'\r' | 0x0b | 0x0c) {
        at += 1;
    }
    let negative: bool = text.get(at) == Some(&b'-');
    if matches!(text.get(at), Some(b'-' | b'+')) {
        at += 1;
    }
    let hex_prefix: bool = matches!(text.get(at), Some(b'0'))
        && matches!(text.get(at + 1), Some(b'x' | b'X'))
        && text.get(at + 2).is_some_and(u8::is_ascii_hexdigit);
    let (base, digits_start): (u32, usize) = if hex_prefix {
        (16, at + 2)
    } else if text.get(at) == Some(&b'0') {
        (8, at)
    } else {
        (10, at)
    };
    let digits: &[u8] = &text[digits_start..];
    let length: usize = digits
        .iter()
        .take_while(|c: &&u8| char::from(**c).is_digit(base))
        .count();
    if length == 0 || digits_start + length != text.len() {
        return None;
    }
    let magnitude: u128 = digits[..length]
        .iter()
        .fold(0_u128, |accumulator: u128, c: &u8| {
            let digit: u32 = char::from(*c).to_digit(base).unwrap_or(0);
            accumulator
                .saturating_mul(u128::from(base))
                .saturating_add(u128::from(digit))
                .min(u128::from(u64::MAX))
        });
    Some(if negative {
        if magnitude > i64::MAX as u128 {
            i64::MIN
        } else {
            -(magnitude as i64)
        }
    } else {
        magnitude.min(i64::MAX as u128) as i64
    })
}

/// The value of `token` when it is a whole number or a character
/// constant.
fn parse_number(token: &[u8]) -> Option<i32> {
    if token.first() == Some(&b'\'') && token.get(1).is_some_and(|c: &u8| *c != 0) {
        let value: u8 = if token[1] == b'\\' {
            match token.get(2).copied().unwrap_or(0) {
                b'n' => b'\n',
                b't' => b'\t',
                b'0' => 0,
                // Any other escaped character stands for itself.
                other => other,
            }
        } else {
            token[1]
        };
        Some(i32::from(value))
    } else if token.is_empty() {
        None
    } else {
        // Wide enough for 0xffffffff, which a 32-bit register holds.
        whole_number(token).map(|number: i64| number as u32 as i32)
    }
}

/// `token` as an operand (`classify_operand`).
fn classify_operand(token: &[u8]) -> Operand {
    let mut out: Operand = Operand {
        kind: OperandKind::Label,
        text: bounded(token.to_vec(), OPERAND_TEXT_SIZE),
        register_number: -1,
        number: 0,
        label: Vec::new(),
    };
    if let Some(parenthesis) = token.iter().position(|c: &u8| *c == b'(') {
        let mut inside: Vec<u8> = bounded(token[parenthesis + 1..].to_vec(), OPERAND_TEXT_SIZE);
        if let Some(close) = inside.iter().position(|c: &u8| *c == b')') {
            inside.truncate(close);
        }
        let base: i32 = if inside.first() == Some(&b'$') {
            register_number_of(&inside[1..])
        } else {
            -1
        };
        if base >= 0 {
            out.kind = OperandKind::Memory;
            out.register_number = base;
            let before: Vec<u8> = bounded(token[..parenthesis].to_vec(), OPERAND_TEXT_SIZE);
            if !before.is_empty() {
                match parse_number(&before) {
                    Some(number) => out.number = number,
                    None => out.label = before,
                }
            }
        } else {
            // Not base + offset addressing: leave it a label.
        }
    } else if token.first() == Some(&b'$') {
        let number: i32 = register_number_of(&token[1..]);
        if number >= 0 {
            out.kind = OperandKind::Register;
            out.register_number = number;
        } else {
            // A floating-point or coprocessor register: no C rendering.
        }
    } else if let Some(number) = parse_number(token) {
        out.kind = OperandKind::Number;
        out.number = number;
    } else {
        // A label, or label+constant.
    }
    out
}

/// True for C's `isspace`.
fn is_space(c: u8) -> bool {
    matches!(c, b' ' | b'\t' | b'\n' | b'\r' | 0x0b | 0x0c)
}

/// Parse the instruction on a source line `text` (without its `N: `
/// line number prefix): labels and the trailing comment are dropped
/// (`explain_parse_statement`).  Returns the statement and the
/// instruction as written, single-spaced, as a buffer of 160 bytes holds
/// it; none for a line with no instruction.
///
/// # Examples
///
/// ```
/// use spimulator::explain_c::{parse_statement, OperandKind, Statement};
///
/// let (statement, shown): (Statement, Vec<u8>) =
///     parse_statement(b"  sw $t0,  -8($fp)").expect("an instruction");
/// assert_eq!(shown, b"sw $t0, -8($fp)");
/// assert_eq!(statement.count, 2);
/// assert_eq!(statement.operands[1].kind, OperandKind::Memory);
/// assert_eq!(statement.operands[1].number, -8);
/// assert!(parse_statement(b"loop:   # nothing").is_none());
/// ```
pub fn parse_statement(text: &[u8]) -> Option<(Statement, Vec<u8>)> {
    let byte = |at: usize| -> u8 { text.get(at).copied().unwrap_or(0) };
    let mut statement: Statement = Statement::default();
    let mut at: usize = 0;
    // Step over the labels defined on the line.
    loop {
        while matches!(byte(at), b' ' | b'\t') {
            at += 1;
        }
        let mut stop: usize = at;
        while byte(stop).is_ascii_alphanumeric() || matches!(byte(stop), b'_' | b'.' | b'$') {
            stop += 1;
        }
        if stop > at && byte(stop) == b':' {
            at = stop + 1;
        } else {
            break;
        }
    }

    // The mnemonic.
    let mut length: usize = 0;
    while byte(at + length) != 0 && !is_space(byte(at + length)) && byte(at + length) != b'#' {
        length += 1;
    }
    if length == 0 || length >= MNEMONIC_SIZE {
        return None;
    }
    statement.mnemonic = text[at..at + length].to_vec();
    at += length;
    let mut shown: Vec<u8> = statement.mnemonic.clone();

    // The operands: separated by commas or spaces, outside parentheses and
    // quotes; a `#` outside quotes starts the comment.
    while statement.count < OPERAND_MAX {
        while matches!(byte(at), b' ' | b'\t' | b',' | b'\r') {
            at += 1;
        }
        if matches!(byte(at), 0 | b'#' | b'\n') {
            break;
        }
        let mut token: Vec<u8> = Vec::new();
        let mut depth: i32 = 0;
        let mut quoted: bool = false;
        while !matches!(byte(at), 0 | b'\n' | b'\r') {
            let c: u8 = byte(at);
            if c == b'\'' {
                quoted = !quoted;
            }
            let separates: bool = matches!(c, b',' | b' ' | b'\t');
            if !quoted && (c == b'#' || (depth == 0 && separates)) {
                break;
            }
            if !quoted && c == b'(' {
                depth += 1;
            } else if !quoted && c == b')' {
                depth -= 1;
            } else {
                // Any other character changes no state.
            }
            if (quoted || (c != b' ' && c != b'\t')) && token.len() + 1 < OPERAND_TEXT_SIZE {
                token.push(c);
            }
            at += 1;
        }
        statement.operands[statement.count] = classify_operand(&token);
        shown.extend_from_slice(if statement.count == 0 { b" " } else { b", " });
        shown.extend_from_slice(&token);
        statement.count += 1;
    }
    Some((statement, bounded(shown, 160)))
}

/// The kind of `statement`, by its mnemonic and operand count
/// (`explain_statement_kind`).
///
/// # Examples
///
/// ```
/// use spimulator::explain_c::{parse_statement, statement_kind, StatementKind};
///
/// let kind = |line: &[u8]| -> StatementKind {
///     statement_kind(&parse_statement(line).expect("an instruction").0)
/// };
/// assert_eq!(kind(b"bnez $t0, loop"), StatementKind::Branch);
/// assert_eq!(kind(b"jr $ra"), StatementKind::Return);
/// assert_eq!(kind(b"syscall"), StatementKind::Syscall);
/// assert_eq!(kind(b"mtc1 $t0, $f0"), StatementKind::Unknown);
/// ```
pub fn statement_kind(statement: &Statement) -> StatementKind {
    if statement.mnemonic == b"syscall" {
        return StatementKind::Syscall;
    }
    let Some(row) = find_form(statement) else {
        return StatementKind::Unknown;
    };
    match row.shape {
        Shape::Store => StatementKind::Store,
        Shape::BranchTwo | Shape::BranchZero => StatementKind::Branch,
        Shape::Goto => StatementKind::Goto,
        Shape::Call | Shape::CallRegister => StatementKind::Call,
        Shape::JumpRegister => StatementKind::Return,
        Shape::Binary
        | Shape::Nor
        | Shape::Compare
        | Shape::Copy
        | Shape::Unary
        | Shape::Absolute
        | Shape::LoadUpper
        | Shape::Load
        | Shape::Multiply
        | Shape::Divide
        | Shape::FromHighLow
        | Shape::ToHighLow
        | Shape::Nothing => StatementKind::Plain,
    }
}

/// `operand` as a C value: a register is a variable named without its
/// `$`, and register 0 is the constant 0.
fn c_value(operand: &Operand) -> Vec<u8> {
    if operand.kind == OperandKind::Register {
        if operand.register_number == 0 {
            b"0".to_vec()
        } else {
            REGISTER_NAMES[(operand.register_number & 31) as usize]
                .as_bytes()
                .to_vec()
        }
    } else {
        operand.text.clone()
    }
}

/// The name of `operand`'s base register (`r0` for register 0, as the C
/// engine's table names it).
fn base_name(operand: &Operand) -> &'static str {
    REGISTER_NAMES[(operand.register_number & 31) as usize]
}

/// `operand`, a memory operand of a load or store named `mnemonic`, as a
/// C lvalue (`explain_render_memory`): the SYMBOL TABLE's variable when
/// `line` of `file` has one, else a pointer expression.  Cut to a buffer
/// of `size` bytes.
///
/// # Examples
///
/// ```
/// use spimulator::explain_c::{parse_statement, render_memory, Statement};
/// use spimulator::explain_source::SourceFiles;
///
/// let sources: SourceFiles = SourceFiles::default();
/// let (load, _): (Statement, Vec<u8>) = parse_statement(b"lbu $t0, 3($a0)").expect("a load");
/// assert_eq!(
///     render_memory(&load.mnemonic, &load.operands[1], &sources, 0, 0, 128),
///     b"*(uint8_t *)(a0 + 3)"
/// );
/// ```
pub fn render_memory(
    mnemonic: &[u8],
    operand: &Operand,
    sources: &SourceFiles,
    file: i32,
    line: i32,
    size: usize,
) -> Vec<u8> {
    let variable: Option<crate::explain_source::Name> = sources.variable(file, line, &operand.text);
    let type_name: &str = FORMS
        .iter()
        .rev()
        .find(|row: &&CForm| row.type_name.is_some() && row.mnemonic.as_bytes() == mnemonic)
        .and_then(|row: &CForm| row.type_name)
        .unwrap_or("int32_t");
    let mut out: Vec<u8> = Vec::new();
    if let Some(variable) = variable {
        out.extend_from_slice(&variable);
    } else if operand.kind != OperandKind::Memory {
        // A data label names the variable there; with a constant added it
        // is that many bytes past the label.
        match operand.text.iter().position(|c: &u8| *c == b'+') {
            None => out.extend_from_slice(&operand.text),
            Some(plus) => {
                out.extend_from_slice(format!("*({type_name} *)((char *)&").as_bytes());
                out.extend_from_slice(&operand.text[..plus]);
                out.extend_from_slice(b" + ");
                out.extend_from_slice(&operand.text[plus + 1..]);
                out.push(b')');
            }
        }
    } else if !operand.label.is_empty() {
        out.extend_from_slice(format!("*({type_name} *)((char *)&").as_bytes());
        out.extend_from_slice(&operand.label);
        out.extend_from_slice(format!(" + {})", base_name(operand)).as_bytes());
    } else if operand.number == 0 {
        out.extend_from_slice(format!("*({type_name} *){}", base_name(operand)).as_bytes());
    } else {
        out.extend_from_slice(
            format!(
                "*({type_name} *)({} {} {})",
                base_name(operand),
                if operand.number < 0 { '-' } else { '+' },
                i64::from(operand.number).abs()
            )
            .as_bytes(),
        );
    }
    bounded(out, size)
}

/// Concatenate byte strings.
fn cat(parts: &[&[u8]]) -> Vec<u8> {
    parts.concat()
}

/// `statement` as a C statement (`explain_render_c`), cut to a buffer of
/// `size` bytes; `file` and `line` locate it, for the SYMBOL TABLE's
/// variable names.  Empty when the mnemonic has no C rendering.  The
/// example of the module shows it.
pub fn render_c(
    statement: &Statement,
    sources: &SourceFiles,
    file: i32,
    line: i32,
    size: usize,
) -> Vec<u8> {
    let Some(row) = find_form(statement) else {
        return Vec::new();
    };
    let value = |index: usize| -> Vec<u8> {
        if statement.count > index {
            bounded(c_value(&statement.operands[index]), OPERAND_TEXT_SIZE)
        } else {
            Vec::new()
        }
    };
    let (first, second, third): (Vec<u8>, Vec<u8>, Vec<u8>) = (value(0), value(1), value(2));
    let cast: &[u8] = if row.is_unsigned { b"(uint32_t)" } else { b"" };
    let operator: &[u8] = row.operator_text.as_bytes();
    let memory = || -> Vec<u8> {
        render_memory(
            &statement.mnemonic,
            &statement.operands[1],
            sources,
            file,
            line,
            2 * OPERAND_TEXT_SIZE,
        )
    };
    let out: Vec<u8> = match row.shape {
        Shape::Binary => {
            let right: &Operand = &statement.operands[2];
            // `a + -8` reads better as `a - 8`.
            if row.operator_text == "+" && right.kind == OperandKind::Number && right.number < 0 {
                let amount: String = (-i64::from(right.number)).to_string();
                cat(&[&first, b" = ", &second, b" - ", amount.as_bytes(), b";"])
            } else {
                cat(&[
                    &first, b" = ", cast, &second, b" ", operator, b" ", &third, b";",
                ])
            }
        }
        Shape::Nor => cat(&[&first, b" = ~(", &second, b" | ", &third, b");"]),
        Shape::Compare => cat(&[
            &first, b" = (", cast, &second, b" ", operator, b" ", cast, &third, b");",
        ]),
        Shape::Copy => cat(&[&first, b" = ", &second, b";"]),
        Shape::Unary => cat(&[&first, b" = ", operator, &second, b";"]),
        Shape::Absolute => cat(&[&first, b" = abs(", &second, b");"]),
        Shape::LoadUpper => cat(&[&first, b" = ", &second, b" << 16;"]),
        Shape::Load => cat(&[&first, b" = ", &memory(), b";"]),
        Shape::Store => cat(&[&memory(), b" = ", &first, b";"]),
        Shape::BranchTwo => cat(&[
            b"if (", cast, &first, b" ", operator, b" ", cast, &second, b") goto ", &third, b";",
        ]),
        Shape::BranchZero => cat(&[b"if (", &first, b" ", operator, b" 0) goto ", &second, b";"]),
        Shape::Goto => cat(&[b"goto ", &first, b";"]),
        Shape::Call => cat(&[&first, b"();"]),
        Shape::JumpRegister => {
            let target: &Operand = &statement.operands[0];
            if target.kind == OperandKind::Register && target.register_number == 31 {
                b"return;".to_vec()
            } else {
                cat(&[b"goto *", &first, b";"])
            }
        }
        // With two operands the first is where the return address goes.
        Shape::CallRegister => cat(&[
            b"(*",
            if statement.count == 2 {
                &second
            } else {
                &first
            },
            b")();",
        ]),
        Shape::Multiply => cat(&[b"lo = ", cast, &first, b" * ", cast, &second, b";"]),
        Shape::Divide => cat(&[
            b"lo = ", cast, &first, b" / ", cast, &second, b"; hi = ", cast, &first, b" % ", cast,
            &second, b";",
        ]),
        Shape::FromHighLow => cat(&[&first, b" = ", operator, b";"]),
        Shape::ToHighLow => cat(&[operator, b" = ", &first, b";"]),
        Shape::Nothing => b";".to_vec(),
    };
    bounded(out, size)
}

/// The value of `operand` when it is known: a register's from
/// `registers`, a number's own.
fn operand_value(operand: &Operand, registers: &[i32; 32]) -> Option<i32> {
    match operand.kind {
        OperandKind::Register => Some(if operand.register_number == 0 {
            0
        } else {
            registers[(operand.register_number & 31) as usize]
        }),
        OperandKind::Number => Some(operand.number),
        OperandKind::Memory | OperandKind::Label => None,
    }
}

/// `operand` with its value: `3`, or `t0 (3)` when `named` and it is a
/// register other than `$zero`.
fn value_text(operand: &Operand, value: i32, is_unsigned: bool, named: bool) -> Vec<u8> {
    // A value too large to be a count is an address or a bit pattern.  An
    // unsigned value is measured as unsigned, so -1 is 0xffffffff there.
    let is_count: bool = if is_unsigned {
        value as u32 <= 65535
    } else {
        (-32768..=65535).contains(&value)
    };
    let number: String = if !is_count {
        format!("0x{:08x}", value as u32)
    } else if is_unsigned {
        (value as u32).to_string()
    } else {
        value.to_string()
    };
    let text: String =
        if named && operand.kind == OperandKind::Register && operand.register_number != 0 {
            format!("{} ({number})", base_name(operand))
        } else {
            number
        };
    bounded(text.into_bytes(), OPERAND_TEXT_SIZE)
}

/// For a branch `statement`, its condition with values in place of
/// names (`3 > 10`, or `t0 (3) > 10` when `named`), reading the
/// registers from `registers`, and whether it holds
/// (`explain_branch_condition`).  None when the statement is not a
/// conditional branch or an operand's value is unknown.
///
/// # Examples
///
/// ```
/// use spimulator::explain_c::{branch_condition, parse_statement, Statement};
///
/// let (branch, _): (Statement, Vec<u8>) = parse_statement(b"bgt $t0, 10, done").expect("a branch");
/// let mut registers: [i32; 32] = [0; 32];
/// registers[8] = 3;
/// assert_eq!(branch_condition(&branch, &registers, false), Some((b"3 > 10".to_vec(), false)));
/// assert_eq!(
///     branch_condition(&branch, &registers, true),
///     Some((b"t0 (3) > 10".to_vec(), false))
/// );
/// ```
pub fn branch_condition(
    statement: &Statement,
    registers: &[i32; 32],
    named: bool,
) -> Option<(Vec<u8>, bool)> {
    let row: &CForm = find_form(statement)?;
    if row.shape != Shape::BranchTwo && row.shape != Shape::BranchZero {
        return None;
    }
    let left: i32 = operand_value(&statement.operands[0], registers)?;
    let right: i32 = if row.shape == Shape::BranchTwo {
        operand_value(&statement.operands[1], registers)?
    } else {
        0
    };
    // Compared as 64-bit numbers so one comparison serves both signs.
    let widen = |value: i32| -> i64 {
        if row.is_unsigned {
            i64::from(value as u32)
        } else {
            i64::from(value)
        }
    };
    let (a, b): (i64, i64) = (widen(left), widen(right));
    let holds: bool = match row.operator_text {
        "==" => a == b,
        "!=" => a != b,
        "<" => a < b,
        "<=" => a <= b,
        ">" => a > b,
        ">=" => a >= b,
        other => crate::machine::fatal_error(&format!(
            "explain_branch_condition: unknown operator {other}\n"
        )),
    };
    let left_text: Vec<u8> = value_text(&statement.operands[0], left, row.is_unsigned, named);
    let out: Vec<u8> = if row.shape == Shape::BranchTwo {
        let right_text: Vec<u8> = value_text(&statement.operands[1], right, row.is_unsigned, named);
        cat(&[
            &left_text,
            b" ",
            row.operator_text.as_bytes(),
            b" ",
            &right_text,
        ])
    } else {
        cat(&[&left_text, b" ", row.operator_text.as_bytes(), b" 0"])
    };
    Some((bounded(out, 160), holds))
}

/// The label a branch, goto or call `statement` names
/// (`explain_statement_target`).
///
/// # Examples
///
/// ```
/// use spimulator::explain_c::{parse_statement, statement_target};
///
/// let target = |line: &[u8]| -> Option<Vec<u8>> {
///     statement_target(&parse_statement(line).expect("an instruction").0)
/// };
/// assert_eq!(target(b"beq $t0, $t1, done"), Some(b"done".to_vec()));
/// assert_eq!(target(b"jal print"), Some(b"print".to_vec()));
/// assert_eq!(target(b"jr $ra"), None);
/// ```
pub fn statement_target(statement: &Statement) -> Option<Vec<u8>> {
    let row: &CForm = find_form(statement)?;
    match row.shape {
        Shape::BranchTwo => Some(statement.operands[2].text.clone()),
        Shape::BranchZero => Some(statement.operands[1].text.clone()),
        Shape::Goto | Shape::Call => Some(statement.operands[0].text.clone()),
        Shape::Binary
        | Shape::Nor
        | Shape::Compare
        | Shape::Copy
        | Shape::Unary
        | Shape::Absolute
        | Shape::LoadUpper
        | Shape::Load
        | Shape::Store
        | Shape::JumpRegister
        | Shape::CallRegister
        | Shape::Multiply
        | Shape::Divide
        | Shape::FromHighLow
        | Shape::ToHighLow
        | Shape::Nothing => None,
    }
}

/// Unit tests of the private helpers, which a doc test cannot reach.
#[cfg(test)]
mod tests {
    use super::*;

    /// `strtoll` with base 0: hex, octal, decimal, signs, leftovers.
    #[test]
    fn whole_number_reads_like_strtoll() {
        assert_eq!(whole_number(b"0x1f"), Some(31));
        assert_eq!(whole_number(b"010"), Some(8));
        assert_eq!(whole_number(b"-12"), Some(-12));
        assert_eq!(whole_number(b"0"), Some(0));
        assert_eq!(whole_number(b"08"), None);
        assert_eq!(whole_number(b"0x"), None);
        assert_eq!(whole_number(b"label"), None);
        assert_eq!(whole_number(b"-"), None);
    }

    /// Registers by number and by name, `$zero` and `$s8` included.
    #[test]
    fn register_numbers() {
        assert_eq!(register_number_of(b"8"), 8);
        assert_eq!(register_number_of(b"32"), -1);
        assert_eq!(register_number_of(b"zero"), 0);
        assert_eq!(register_number_of(b"s8"), 30);
        assert_eq!(register_number_of(b"ra"), 31);
        assert_eq!(register_number_of(b"f0"), -1);
    }

    /// Character constants and their escapes.
    #[test]
    fn character_constants() {
        assert_eq!(parse_number(b"'a'"), Some(97));
        assert_eq!(parse_number(b"'\\n'"), Some(10));
        assert_eq!(parse_number(b"0xffffffff"), Some(-1));
    }
}
