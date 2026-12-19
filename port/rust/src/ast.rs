//! The abstract syntax tree the parser builds, and its two printers
//! (`ast.c`, `include/ast.h`).
//!
//! The parser does not assemble as it reads.  It builds a tree with one
//! node per statement; then `emit_ast` walks the tree in source order and
//! assembles each node.  `-print-ast`, `-print-ast-json` and
//! `-show-expansion` print the tree instead of assembling it, so a student
//! can see what the parser understood, and what each pseudo-instruction
//! (`li`, `la`, `bge`, ...) turns into.

use crate::cformat::format_g;
use crate::instruction::{bprint, ImmediateExpression};
use crate::opcodes::token_name;
use crate::symbol_table::SymbolTable;

/// What a node is, with its payload.
#[derive(Clone, Debug, PartialEq)]
pub enum AstKind {
    /// `op rd, rs, rt`.
    InstructionR {
        /// The opcode's token (`TOKEN_ADDU_OPCODE`, ...).
        op: i32,
        /// `rd`, the register written.
        destination_register: i32,
        /// `rs`, the first operand.
        source_register: i32,
        /// `rt`, the second operand.
        target_register: i32,
    },
    /// `op rd, rt, shamt`.
    InstructionRShift {
        /// The opcode's token (`TOKEN_SLL_OPCODE`, ...).
        op: i32,
        /// `rd`, the register written.
        destination_register: i32,
        /// `rt`, the register shifted.
        target_register: i32,
        /// `shamt`, the distance in bits.
        shift_amount: i32,
    },
    /// `op rt, rs, imm`.
    InstructionI {
        /// The opcode's token (`TOKEN_ADDIU_OPCODE`, ...).
        op: i32,
        /// `rt`: the register written, or a branch's second operand.
        target_register: i32,
        /// `rs`: the operand, or a load's or store's base register.
        source_register: i32,
        /// The immediate, the offset or the branch target.
        immediate: ImmediateExpression,
    },
    /// `op target`.
    InstructionJ {
        /// The opcode's token (`TOKEN_J_OPCODE` or `TOKEN_JAL_OPCODE`).
        op: i32,
        /// The label jumped to.
        target: ImmediateExpression,
    },
    /// `op fd, fs, ft`.
    InstructionFloatingPointR {
        /// The opcode's token (`TOKEN_ADD_D_OPCODE`, ...).
        op: i32,
        /// `fd`, the register written.
        floating_point_destination: i32,
        /// `fs`, the first operand.
        fs: i32,
        /// `ft`, the second operand (for `mfc1` and its like, the general
        /// register).
        floating_point_target: i32,
    },
    /// `op fs, ft, cc`.
    InstructionFloatingPointCompare {
        /// The opcode's token (`TOKEN_C_EQ_D_OPCODE`, ...).
        op: i32,
        /// `fs`, the left operand.
        fs: i32,
        /// `ft`, the right operand.
        floating_point_target: i32,
        /// Which of the eight condition flags the result goes to.
        condition_code: i32,
    },
    /// A pseudo-instruction, with the real instructions it became.
    Pseudo {
        /// The pseudo-instruction's name as written (`li`, `bge`, ...).
        mnemonic: String,
        /// The real instructions it expands to, in order.
        children: Vec<AstNode>,
    },
    /// `.byte` values.
    DataByte(Vec<ImmediateExpression>),
    /// `.half` values.
    DataHalf(Vec<ImmediateExpression>),
    /// `.word` values.
    DataWord(Vec<ImmediateExpression>),
    /// `.float` values.
    DataFloat(Vec<f64>),
    /// `.double` values.
    DataDouble(Vec<f64>),
    /// `.ascii` / `.asciiz`.
    DataString {
        /// The string's bytes, escapes already decoded.
        bytes: Vec<u8>,
        /// `.asciiz` (store a NUL after the bytes) or `.ascii`.
        null_terminate: bool,
    },
    /// `.text [ADDR]`.
    DirectiveText(Option<u32>),
    /// `.data [ADDR]`.
    DirectiveData(Option<u32>),
    /// `.ktext [ADDR]`.
    DirectiveKtext(Option<u32>),
    /// `.kdata [ADDR]`.
    DirectiveKdata(Option<u32>),
    /// `.align N`.
    DirectiveAlign(i32),
    /// `.space N`.
    DirectiveSpace(i32),
    /// `.globl NAME`.
    DirectiveGlobl(String),
    /// `.extern NAME SIZE`.
    DirectiveExtern {
        /// The label declared.
        name: String,
        /// The bytes reserved for it.
        size: i32,
    },
    /// `.comm NAME SIZE`.
    DirectiveComm {
        /// The label declared.
        name: String,
        /// The bytes reserved for it.
        size: i32,
    },
    /// `NAME:`.
    LabelNormal(String),
    /// `NAME = VALUE`.
    LabelConstant(String, i32),
    /// The root: one per file.
    File {
        /// The file's name as given on the command line, if it has one.
        source_file: Option<Vec<u8>>,
        /// The statements, in source order.
        children: Vec<AstNode>,
    },
}

/// One node: what it is, and where in the source it came from.
#[derive(Clone, Debug, PartialEq)]
pub struct AstNode {
    /// The node's kind and payload.
    pub kind: AstKind,
    /// The line number the scanner was at when the node was built.
    pub source_line: i32,
    /// The 1-based column of the statement's first character on that line
    /// (0 if unknown).  A pseudo-instruction's expansion carries the
    /// pseudo-instruction's columns.
    pub column_begin: i32,
    /// The 1-based column just past the statement's last character (0 if
    /// unknown).
    pub column_end: i32,
    /// The source line as `"12: text"`, for the listing annotation of the
    /// instructions this node assembles into.
    pub source_text: Option<Vec<u8>>,
}

/// Append a JSON string literal (RFC 8259 escapes).
///
/// The quote, the backslash and the control characters are escaped; every
/// other byte is copied as it is:
///
/// ```text
/// a"b<newline><0x01>   becomes   "a\"b\n\u0001"
/// ```
fn json_string(out: &mut Vec<u8>, bytes: &[u8]) {
    out.push(b'"');
    for &c in bytes {
        match c {
            b'"' => out.extend_from_slice(b"\\\""),
            b'\\' => out.extend_from_slice(b"\\\\"),
            b'\n' => out.extend_from_slice(b"\\n"),
            b'\r' => out.extend_from_slice(b"\\r"),
            b'\t' => out.extend_from_slice(b"\\t"),
            0x08 => out.extend_from_slice(b"\\b"),
            0x0c => out.extend_from_slice(b"\\f"),
            c if c < 0x20 => bprint!(out, "\\u{:04x}", c),
            c => out.push(c),
        }
    }
    out.push(b'"');
}

impl AstNode {
    /// Append the `-print-ast` dump of this node and its children to `out`
    /// (`ast_print`).
    ///
    /// Each node is one line: where it came from, its kind, its fields.  A
    /// child is indented two spaces more than its parent.  `symbols` gives
    /// the names of the labels the immediates refer to.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::ast::{AstKind, AstNode};
    /// use spimulator::symbol_table::SymbolTable;
    ///
    /// let node: AstNode = AstNode {
    ///     kind: AstKind::DirectiveAlign(2),
    ///     source_line: 3,
    ///     column_begin: 5,
    ///     column_end: 13,
    ///     source_text: None,
    /// };
    /// let mut out: Vec<u8> = Vec::new();
    /// node.print(&SymbolTable::default(), &mut out);
    /// assert_eq!(out, b"[line 3, col 5-13] DIR_ALIGN n=2\n");
    /// ```
    pub fn print(&self, symbols: &SymbolTable, out: &mut Vec<u8>) {
        self.print_at(symbols, out, 0);
    }

    /// Append an immediate the way `-print-ast` shows it (`print_immediate`).
    ///
    /// A constant is its value.  A label is its name, then a non-zero
    /// offset with its sign, then ` (pc-rel)` for a branch target:
    ///
    /// ```text
    /// 7        loop        table+4        table-4        loop (pc-rel)
    /// ```
    fn print_immediate(expr: &ImmediateExpression, symbols: &SymbolTable, out: &mut Vec<u8>) {
        match expr.symbol {
            Some(id) => {
                out.extend_from_slice(symbols.label(id).name.as_bytes());
                if expr.offset > 0 {
                    bprint!(out, "+{}", expr.offset);
                }
                if expr.offset < 0 {
                    bprint!(out, "{}", expr.offset);
                }
                if expr.program_counter_relative {
                    out.extend_from_slice(b" (pc-rel)");
                }
            }
            None => bprint!(out, "{}", expr.offset),
        }
    }

    /// Append the dump of this node, indented `depth` levels (two spaces
    /// each), then of its children one level deeper.
    fn print_at(&self, symbols: &SymbolTable, out: &mut Vec<u8>, depth: usize) {
        for _ in 0..depth {
            out.extend_from_slice(b"  ");
        }
        bprint!(
            out,
            "[line {}, col {}-{}] ",
            self.source_line,
            self.column_begin,
            self.column_end
        );
        match &self.kind {
            AstKind::File {
                source_file,
                children,
            } => {
                out.extend_from_slice(b"FILE source=");
                out.extend_from_slice(source_file.as_deref().unwrap_or(b"(stdin)"));
                out.push(b'\n');
                for child in children {
                    child.print_at(symbols, out, depth + 1);
                }
            }
            AstKind::InstructionR {
                op,
                destination_register,
                source_register,
                target_register,
            } => {
                bprint!(
                    out,
                    "INST_R op={} rd={destination_register} rs={source_register} rt={target_register}\n",
                    token_name(*op)
                )
            }
            AstKind::InstructionRShift {
                op,
                destination_register,
                target_register,
                shift_amount,
            } => {
                bprint!(
                    out,
                    "INST_R_SHIFT op={} rd={destination_register} rt={target_register} shamt={shift_amount}\n",
                    token_name(*op)
                )
            }
            AstKind::InstructionI {
                op,
                target_register,
                source_register,
                immediate,
            } => {
                bprint!(
                    out,
                    "INST_I op={} rt={target_register} rs={source_register} imm=",
                    token_name(*op)
                );
                Self::print_immediate(immediate, symbols, out);
                out.push(b'\n');
            }
            AstKind::InstructionJ { op, target } => {
                bprint!(out, "INST_J op={} target=", token_name(*op));
                Self::print_immediate(target, symbols, out);
                out.push(b'\n');
            }
            AstKind::InstructionFloatingPointR {
                op,
                floating_point_destination,
                fs,
                floating_point_target,
            } => {
                bprint!(
                    out,
                    "INST_FP_R op={} fd={floating_point_destination} fs={fs} ft={floating_point_target}\n",
                    token_name(*op)
                )
            }
            AstKind::InstructionFloatingPointCompare {
                op,
                fs,
                floating_point_target,
                condition_code,
            } => {
                bprint!(
                    out,
                    "INST_FP_COMPARE op={} fs={fs} ft={floating_point_target} cc={condition_code}\n",
                    token_name(*op)
                )
            }
            AstKind::Pseudo { mnemonic, children } => {
                bprint!(out, "PSEUDO mnemonic={mnemonic}\n");
                for child in children {
                    child.print_at(symbols, out, depth + 1);
                }
            }
            AstKind::DataByte(values) | AstKind::DataHalf(values) | AstKind::DataWord(values) => {
                let tag: &str = match &self.kind {
                    AstKind::DataByte(_) => "DATA_BYTE",
                    AstKind::DataHalf(_) => "DATA_HALF",
                    _ => "DATA_WORD",
                };
                bprint!(out, "{tag} count={} values=[", values.len());
                for (i, value) in values.iter().enumerate() {
                    if i > 0 {
                        out.extend_from_slice(b", ");
                    }
                    Self::print_immediate(value, symbols, out);
                }
                out.extend_from_slice(b"]\n");
            }
            AstKind::DataFloat(values) | AstKind::DataDouble(values) => {
                let tag: &str = if matches!(self.kind, AstKind::DataFloat(_)) {
                    "DATA_FLOAT"
                } else {
                    "DATA_DOUBLE"
                };
                bprint!(out, "{tag} count={} values=[", values.len());
                for (i, value) in values.iter().enumerate() {
                    if i > 0 {
                        out.extend_from_slice(b", ");
                    }
                    out.extend_from_slice(format_g(false, 6, *value).as_bytes());
                }
                out.extend_from_slice(b"]\n");
            }
            AstKind::DataString {
                bytes,
                null_terminate,
            } => {
                bprint!(
                    out,
                    "DATA_STRING len={} null_term={} value=\"",
                    bytes.len(),
                    if *null_terminate { "yes" } else { "no" }
                );
                for &c in bytes {
                    match c {
                        b'\n' => out.extend_from_slice(b"\\n"),
                        b'\t' => out.extend_from_slice(b"\\t"),
                        b'\\' | b'"' => {
                            out.push(b'\\');
                            out.push(c);
                        }
                        0x20..=0x7e => out.push(c),
                        _ => bprint!(out, "\\x{c:02x}"),
                    }
                }
                out.extend_from_slice(b"\"\n");
            }
            AstKind::DirectiveText(start)
            | AstKind::DirectiveData(start)
            | AstKind::DirectiveKtext(start)
            | AstKind::DirectiveKdata(start) => {
                let tag: &str = match &self.kind {
                    AstKind::DirectiveText(_) => "DIR_TEXT",
                    AstKind::DirectiveData(_) => "DIR_DATA",
                    AstKind::DirectiveKtext(_) => "DIR_KTEXT",
                    _ => "DIR_KDATA",
                };
                match start {
                    Some(address) => bprint!(out, "{tag} start=0x{address:08x}\n"),
                    None => bprint!(out, "{tag}\n"),
                }
            }
            AstKind::DirectiveAlign(n) => bprint!(out, "DIR_ALIGN n={n}\n"),
            AstKind::DirectiveSpace(size) => bprint!(out, "DIR_SPACE size={size}\n"),
            AstKind::DirectiveGlobl(name) => bprint!(out, "DIR_GLOBL name={name}\n"),
            AstKind::DirectiveExtern { name, size } => {
                bprint!(out, "DIR_EXTERN name={name} size={size}\n")
            }
            AstKind::DirectiveComm { name, size } => {
                bprint!(out, "DIR_COMM name={name} size={size}\n")
            }
            AstKind::LabelNormal(name) => bprint!(out, "LABEL_DEF name={name} (placement)\n"),
            AstKind::LabelConstant(name, value) => {
                bprint!(out, "LABEL_DEF name={name} = {value} (constant)\n")
            }
        }
    }

    /// Append the `-print-ast-json` dump of this node to `out`
    /// (`ast_print_json`), without the final newline.
    ///
    /// The node is one JSON object: `kind`, the source position, then the
    /// fields of that kind; a file's or a pseudo-instruction's `children`
    /// are an array of such objects.  An instruction has both `op` (the
    /// token number) and `mnemonic`.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::ast::{AstKind, AstNode};
    /// use spimulator::symbol_table::SymbolTable;
    ///
    /// let node: AstNode = AstNode {
    ///     kind: AstKind::LabelConstant("SIZE".to_string(), 16),
    ///     source_line: 1,
    ///     column_begin: 1,
    ///     column_end: 10,
    ///     source_text: None,
    /// };
    /// let mut out: Vec<u8> = Vec::new();
    /// node.print_json(&SymbolTable::default(), &mut out);
    /// let expected: &str = concat!(
    ///     r#"{"kind":"LABEL_DEF","source_line":1,"col_begin":1,"col_end":10,"#,
    ///     r#""name":"SIZE","label_kind":"constant","value":16}"#,
    /// );
    /// assert_eq!(String::from_utf8(out).unwrap(), expected);
    /// ```
    pub fn print_json(&self, symbols: &SymbolTable, out: &mut Vec<u8>) {
        let kind_name: &str = match &self.kind {
            AstKind::InstructionR { .. } => "INST_R",
            AstKind::InstructionRShift { .. } => "INST_R_SHIFT",
            AstKind::InstructionI { .. } => "INST_I",
            AstKind::InstructionJ { .. } => "INST_J",
            AstKind::InstructionFloatingPointR { .. } => "INST_FP_R",
            AstKind::InstructionFloatingPointCompare { .. } => "INST_FP_COMPARE",
            AstKind::Pseudo { .. } => "PSEUDO",
            AstKind::DataByte(_) => "DATA_BYTE",
            AstKind::DataHalf(_) => "DATA_HALF",
            AstKind::DataWord(_) => "DATA_WORD",
            AstKind::DataFloat(_) => "DATA_FLOAT",
            AstKind::DataDouble(_) => "DATA_DOUBLE",
            AstKind::DataString { .. } => "DATA_STRING",
            AstKind::DirectiveText(_) => "DIR_TEXT",
            AstKind::DirectiveData(_) => "DIR_DATA",
            AstKind::DirectiveKtext(_) => "DIR_KTEXT",
            AstKind::DirectiveKdata(_) => "DIR_KDATA",
            AstKind::DirectiveAlign(_) => "DIR_ALIGN",
            AstKind::DirectiveSpace(_) => "DIR_SPACE",
            AstKind::DirectiveGlobl(_) => "DIR_GLOBL",
            AstKind::DirectiveExtern { .. } => "DIR_EXTERN",
            AstKind::DirectiveComm { .. } => "DIR_COMM",
            AstKind::LabelNormal(_) | AstKind::LabelConstant(..) => "LABEL_DEF",
            AstKind::File { .. } => "FILE",
        };
        bprint!(
            out,
            "{{\"kind\":\"{kind_name}\",\"source_line\":{},\"col_begin\":{},\"col_end\":{}",
            self.source_line,
            self.column_begin,
            self.column_end
        );
        let mnemonic = |out: &mut Vec<u8>, op: i32| -> () {
            bprint!(out, ",\"op\":{op},\"mnemonic\":");
            json_string(out, token_name(op).as_bytes());
        };
        match &self.kind {
            AstKind::File {
                source_file,
                children,
            } => {
                if let Some(name) = source_file {
                    out.extend_from_slice(b",\"source_file\":");
                    json_string(out, name);
                }
                out.extend_from_slice(b",\"children\":");
                Self::json_chain(children, symbols, out);
            }
            AstKind::InstructionR {
                op,
                destination_register,
                source_register,
                target_register,
            } => {
                mnemonic(out, *op);
                bprint!(out, ",\"rd\":{destination_register},\"rs\":{source_register},\"rt\":{target_register}");
            }
            AstKind::InstructionRShift {
                op,
                destination_register,
                target_register,
                shift_amount,
            } => {
                mnemonic(out, *op);
                bprint!(out, ",\"rd\":{destination_register},\"rt\":{target_register},\"shamt\":{shift_amount}");
            }
            AstKind::InstructionI {
                op,
                target_register,
                source_register,
                immediate,
            } => {
                mnemonic(out, *op);
                bprint!(
                    out,
                    ",\"rt\":{target_register},\"rs\":{source_register},\"imm\":"
                );
                Self::json_immediate(immediate, symbols, out);
            }
            AstKind::InstructionJ { op, target } => {
                mnemonic(out, *op);
                out.extend_from_slice(b",\"target\":");
                Self::json_immediate(target, symbols, out);
            }
            AstKind::InstructionFloatingPointR {
                op,
                floating_point_destination,
                fs,
                floating_point_target,
            } => {
                mnemonic(out, *op);
                bprint!(out, ",\"fd\":{floating_point_destination},\"fs\":{fs},\"ft\":{floating_point_target}");
            }
            AstKind::InstructionFloatingPointCompare {
                op,
                fs,
                floating_point_target,
                condition_code,
            } => {
                mnemonic(out, *op);
                bprint!(
                    out,
                    ",\"fs\":{fs},\"ft\":{floating_point_target},\"cc\":{condition_code}"
                );
            }
            AstKind::Pseudo { mnemonic, children } => {
                out.extend_from_slice(b",\"mnemonic\":");
                json_string(out, mnemonic.as_bytes());
                out.extend_from_slice(b",\"children\":");
                Self::json_chain(children, symbols, out);
            }
            AstKind::DataByte(values) | AstKind::DataHalf(values) | AstKind::DataWord(values) => {
                bprint!(out, ",\"count\":{},\"values\":[", values.len());
                for (i, value) in values.iter().enumerate() {
                    if i > 0 {
                        out.push(b',');
                    }
                    Self::json_immediate(value, symbols, out);
                }
                out.push(b']');
            }
            AstKind::DataFloat(values) | AstKind::DataDouble(values) => {
                bprint!(out, ",\"count\":{},\"values\":[", values.len());
                for (i, value) in values.iter().enumerate() {
                    if i > 0 {
                        out.push(b',');
                    }
                    out.extend_from_slice(format_g(false, 17, *value).as_bytes());
                }
                out.push(b']');
            }
            AstKind::DataString {
                bytes,
                null_terminate,
            } => {
                bprint!(
                    out,
                    ",\"length\":{},\"null_terminate\":{},\"value\":",
                    bytes.len(),
                    null_terminate
                );
                json_string(out, bytes);
            }
            AstKind::DirectiveText(start)
            | AstKind::DirectiveData(start)
            | AstKind::DirectiveKtext(start)
            | AstKind::DirectiveKdata(start) => {
                if let Some(address) = start {
                    bprint!(out, ",\"start_addr\":{address}");
                }
            }
            AstKind::DirectiveAlign(n) => bprint!(out, ",\"n\":{n}"),
            AstKind::DirectiveSpace(size) => bprint!(out, ",\"size\":{size}"),
            AstKind::DirectiveGlobl(name) => {
                out.extend_from_slice(b",\"name\":");
                json_string(out, name.as_bytes());
            }
            AstKind::DirectiveExtern { name, size } | AstKind::DirectiveComm { name, size } => {
                out.extend_from_slice(b",\"name\":");
                json_string(out, name.as_bytes());
                bprint!(out, ",\"size\":{size}");
            }
            AstKind::LabelNormal(name) => {
                out.extend_from_slice(b",\"name\":");
                json_string(out, name.as_bytes());
                out.extend_from_slice(b",\"label_kind\":\"placement\"");
            }
            AstKind::LabelConstant(name, value) => {
                out.extend_from_slice(b",\"name\":");
                json_string(out, name.as_bytes());
                bprint!(out, ",\"label_kind\":\"constant\",\"value\":{value}");
            }
        }
        out.push(b'}');
    }

    /// Append a JSON array of the dumps of `children`.
    fn json_chain(children: &[AstNode], symbols: &SymbolTable, out: &mut Vec<u8>) {
        out.push(b'[');
        for (i, child) in children.iter().enumerate() {
            if i > 0 {
                out.push(b',');
            }
            child.print_json(symbols, out);
        }
        out.push(b']');
    }

    /// Append an immediate as a JSON object: its constant part, its label's
    /// name (or `null`), and whether it is relative to the program counter.
    ///
    /// ```text
    /// {"offset":4,"symbol":"table","pc_relative":false}
    /// ```
    fn json_immediate(expr: &ImmediateExpression, symbols: &SymbolTable, out: &mut Vec<u8>) {
        bprint!(out, "{{\"offset\":{},\"symbol\":", expr.offset);
        match expr.symbol {
            Some(id) => json_string(out, symbols.label(id).name.as_bytes()),
            None => out.extend_from_slice(b"null"),
        }
        bprint!(out, ",\"pc_relative\":{}}}", expr.program_counter_relative);
    }
}

/// Unit tests of the private printers.
#[cfg(test)]
mod tests {
    use super::*;
    use crate::opcodes::{TOKEN_ADDU_OPCODE, TOKEN_ORI_OPCODE};

    /// A node of `kind` at line 1, columns 1 to 2.
    fn node_of(kind: AstKind) -> AstNode {
        AstNode {
            kind,
            source_line: 1,
            column_begin: 1,
            column_end: 2,
            source_text: None,
        }
    }

    /// `json_string` escapes the quote, the backslash and control
    /// characters, and copies the rest.
    #[test]
    fn json_string_escapes() {
        let mut out: Vec<u8> = Vec::new();
        json_string(&mut out, b"a\"b\\c\n\r\t\x08\x0c\x01z");
        assert_eq!(out, br#""a\"b\\c\n\r\t\b\f\u0001z""#);
    }

    /// `print_immediate` shows a constant, a label, a signed offset and
    /// the branch-target mark.
    #[test]
    fn print_immediate_forms() {
        let mut symbols: SymbolTable = SymbolTable::default();
        let table: Option<crate::symbol_table::LabelId> = Some(symbols.lookup("table"));
        let forms: [(ImmediateExpression, &str); 5] = [
            (ImmediateExpression::constant(7), "7"),
            (
                ImmediateExpression {
                    symbol: table,
                    ..ImmediateExpression::default()
                },
                "table",
            ),
            (
                ImmediateExpression {
                    offset: 4,
                    symbol: table,
                    ..ImmediateExpression::default()
                },
                "table+4",
            ),
            (
                ImmediateExpression {
                    offset: -4,
                    symbol: table,
                    ..ImmediateExpression::default()
                },
                "table-4",
            ),
            (
                ImmediateExpression {
                    symbol: table,
                    program_counter_relative: true,
                    ..ImmediateExpression::default()
                },
                "table (pc-rel)",
            ),
        ];
        for (expression, expected) in forms {
            let mut out: Vec<u8> = Vec::new();
            AstNode::print_immediate(&expression, &symbols, &mut out);
            assert_eq!(String::from_utf8(out).unwrap(), expected);
        }
    }

    /// `print_at` indents a pseudo-instruction's children one level
    /// deeper than the pseudo-instruction.
    #[test]
    fn print_at_indents_children() {
        let child: AstNode = node_of(AstKind::InstructionR {
            op: TOKEN_ADDU_OPCODE,
            destination_register: 8,
            source_register: 0,
            target_register: 9,
        });
        let pseudo: AstNode = node_of(AstKind::Pseudo {
            mnemonic: "move".to_string(),
            children: vec![child],
        });
        let mut out: Vec<u8> = Vec::new();
        pseudo.print_at(&SymbolTable::default(), &mut out, 1);
        assert_eq!(
            String::from_utf8(out).unwrap(),
            "  [line 1, col 1-2] PSEUDO mnemonic=move\n    \
             [line 1, col 1-2] INST_R op=addu rd=8 rs=0 rt=9\n"
        );
    }

    /// `json_immediate` writes the offset, the label's name or `null`,
    /// and the relative flag.
    #[test]
    fn json_immediate_forms() {
        let mut symbols: SymbolTable = SymbolTable::default();
        let table: Option<crate::symbol_table::LabelId> = Some(symbols.lookup("table"));
        let mut out: Vec<u8> = Vec::new();
        AstNode::json_immediate(&ImmediateExpression::constant(7), &symbols, &mut out);
        assert_eq!(out, br#"{"offset":7,"symbol":null,"pc_relative":false}"#);
        let on_label: ImmediateExpression = ImmediateExpression {
            offset: 4,
            symbol: table,
            ..ImmediateExpression::default()
        };
        let mut out: Vec<u8> = Vec::new();
        AstNode::json_immediate(&on_label, &symbols, &mut out);
        assert_eq!(out, br#"{"offset":4,"symbol":"table","pc_relative":false}"#);
    }

    /// `json_chain` separates the children's objects with commas, and an
    /// instruction's object names its mnemonic.
    #[test]
    fn json_chain_of_two() {
        let symbols: SymbolTable = SymbolTable::default();
        let mut out: Vec<u8> = Vec::new();
        AstNode::json_chain(&[], &symbols, &mut out);
        assert_eq!(out, b"[]");
        let children: [AstNode; 2] = [
            node_of(AstKind::DirectiveAlign(2)),
            node_of(AstKind::InstructionI {
                op: TOKEN_ORI_OPCODE,
                target_register: 8,
                source_register: 0,
                immediate: ImmediateExpression::constant(7),
            }),
        ];
        let mut out: Vec<u8> = Vec::new();
        AstNode::json_chain(&children, &symbols, &mut out);
        let expected: String = format!(
            concat!(
                r#"[{{"kind":"DIR_ALIGN","source_line":1,"col_begin":1,"col_end":2,"n":2}},"#,
                r#"{{"kind":"INST_I","source_line":1,"col_begin":1,"col_end":2,"#,
                r#""op":{},"mnemonic":"ori","rt":8,"rs":0,"#,
                r#""imm":{{"offset":7,"symbol":null,"pc_relative":false}}}}]"#,
            ),
            TOKEN_ORI_OPCODE
        );
        assert_eq!(String::from_utf8(out).unwrap(), expected);
    }
}
