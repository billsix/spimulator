//! The lexical scanner: assembly source text to tokens (`scanner.c`).
//!
//! The scanner reads its input a line at a time (as `fgets` does, at most
//! 4095 bytes at once) and cuts it into tokens: numbers, identifiers,
//! registers, strings, punctuation, and `TOKEN_NEWLINE` at the end of each
//! statement (a newline or a `;`).  A comma is skipped like a space, so
//! `add $t0 $t1 $t2` assembles.
//!
//! The parser looks at most two tokens ahead (`peek`, `peek2`), so the
//! scanner keeps a small buffer of tokens already cut.  That buffer
//! matters to the output: the line number the scanner reports moves to
//! the next line as soon as the newline has been *looked at*, and the
//! listings and error messages of the C engine show exactly that, so the
//! port keeps the same buffer.
//!
//! # Examples
//!
//! ```
//! use spimulator::opcodes::{
//!     TOKEN_ADDU_OPCODE, TOKEN_EOF, TOKEN_INTEGER, TOKEN_NEWLINE, TOKEN_REGISTER,
//! };
//! use spimulator::scanner::{ScanContext, Scanner};
//! use spimulator::symbol_table::SymbolTable;
//!
//! let symbols: SymbolTable = SymbolTable::default();
//! let context: ScanContext<'_> = ScanContext {
//!     symbols: &symbols,
//!     allow_pseudo_ops: true,
//! };
//! let mut scanner: Scanner = Scanner::default();
//! scanner.initialize(b"addu $t0, $t1, 0x10  # a comment\n".to_vec());
//! let mut kinds: Vec<i32> = Vec::new();
//! loop {
//!     let kind: i32 = scanner.advance(&context);
//!     kinds.push(kind);
//!     if kind == TOKEN_EOF {
//!         break;
//!     }
//! }
//! assert_eq!(
//!     kinds,
//!     [
//!         TOKEN_ADDU_OPCODE,
//!         TOKEN_REGISTER,
//!         TOKEN_REGISTER,
//!         TOKEN_INTEGER,
//!         TOKEN_NEWLINE,
//!         TOKEN_EOF
//!     ]
//! );
//! ```

use crate::arith::{c_atof, c_atoi};
use crate::machine::{error_bytes, fatal_error};
use crate::opcode_types::OpType;
use crate::opcodes::{
    c_bsearch, keyword_row, TOKEN_EOF, TOKEN_FLOATING_POINT, TOKEN_FLOATING_POINT_REGISTER,
    TOKEN_IDENTIFIER, TOKEN_INTEGER,
};
use crate::opcodes::{TOKEN_NEWLINE, TOKEN_REGISTER, TOKEN_STRING};
use crate::symbol_table::{Label, SymbolTable};

/// The size of the line buffer (`LINE_BUFFER_MAX`).
const LINE_BUFFER_MAX: usize = 4096;

/// The register names and numbers, sorted for a binary search
/// (`register_tbl`).
const REGISTER_NAMES: [(&str, i32); 35] = [
    ("a0", 4),
    ("a1", 5),
    ("a2", 6),
    ("a3", 7),
    ("at", 1),
    ("fp", 30),
    ("gp", 28),
    ("k0", 26),
    ("k1", 27),
    ("kt0", 26),
    ("kt1", 27),
    ("ra", 31),
    ("s0", 16),
    ("s1", 17),
    ("s2", 18),
    ("s3", 19),
    ("s4", 20),
    ("s5", 21),
    ("s6", 22),
    ("s7", 23),
    ("s8", 30),
    ("sp", 29),
    ("t0", 8),
    ("t1", 9),
    ("t2", 10),
    ("t3", 11),
    ("t4", 12),
    ("t5", 13),
    ("t6", 14),
    ("t7", 15),
    ("t8", 24),
    ("t9", 25),
    ("v0", 2),
    ("v1", 3),
    ("zero", 0),
];

/// The register number a name after `$` stands for, or -1
/// (`register_name_to_number`): `"8"` and `"t0"` are both 8, `"f2"` is
/// floating-point register 2.
///
/// # Examples
///
/// ```
/// use spimulator::scanner::register_name_to_number;
/// assert_eq!(register_name_to_number(b"t0"), 8);
/// assert_eq!(register_name_to_number(b"31"), 31);
/// assert_eq!(register_name_to_number(b"f12"), 12);
/// assert_eq!(register_name_to_number(b"fp"), 30);
/// assert_eq!(register_name_to_number(b"pc"), -1);
/// ```
pub fn register_name_to_number(name: &[u8]) -> i32 {
    let c1: u8 = name.first().copied().unwrap_or(0);
    let c2: u8 = name.get(1).copied().unwrap_or(0);
    let c3: u8 = name.get(2).copied().unwrap_or(0);
    if c1.is_ascii_digit() && (c2 == 0 || (c2.is_ascii_digit() && c3 == 0)) {
        c_atoi(name)
    } else if c1 == b'f' && c2.is_ascii_digit() {
        // $f0..$f31 only; the digits are read without overflow (C: strtol,
        // then the range test), so a long number is not a register.
        let floating_point_register: u64 = name[1..]
            .iter()
            .take_while(|c: &&u8| c.is_ascii_digit())
            .fold(0, |acc: u64, c: &u8| {
                acc.saturating_mul(10).saturating_add(u64::from(c - b'0'))
            });
        i32::try_from(floating_point_register)
            .ok()
            .filter(|n: &i32| *n <= 31)
            .unwrap_or(-1)
    } else {
        let index: Option<usize> = c_bsearch(&REGISTER_NAMES, |entry: &(&str, i32)| {
            name.cmp(entry.0.as_bytes())
        });
        index.map_or(-1, |i: usize| REGISTER_NAMES[i].1)
    }
}

/// The value a token carries (`scan_value`).
///
/// # Examples
///
/// ```
/// use spimulator::scanner::ScanValue;
/// let value: ScanValue = ScanValue::Text(b"main".to_vec());
/// assert_eq!(value.name(), "main");
/// assert_eq!(ScanValue::default(), ScanValue::None);
/// ```
#[derive(Clone, Debug, Default, PartialEq)]
pub enum ScanValue {
    /// No value.
    #[default]
    None,
    /// An integer or a register number.
    Int(i32),
    /// An identifier's name or a string literal's bytes.
    Text(Vec<u8>),
    /// A floating-point literal.
    Fp(f64),
}

impl ScanValue {
    /// The integer value (0 if the token had none).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::scanner::ScanValue;
    /// assert_eq!(ScanValue::Int(8).int(), 8);
    /// assert_eq!(ScanValue::None.int(), 0);
    /// ```
    pub fn int(&self) -> i32 {
        match self {
            ScanValue::Int(value) => *value,
            _ => 0,
        }
    }

    /// The text value (empty if the token had none).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::scanner::ScanValue;
    /// assert_eq!(ScanValue::Text(b"hi\n".to_vec()).text(), b"hi\n");
    /// assert_eq!(ScanValue::Int(8).text(), b"");
    /// ```
    pub fn text(&self) -> Vec<u8> {
        match self {
            ScanValue::Text(text) => text.clone(),
            _ => Vec::new(),
        }
    }

    /// The text value as a string (identifiers are always ASCII).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::scanner::ScanValue;
    /// assert_eq!(ScanValue::Text(b"loop".to_vec()).name(), "loop");
    /// assert_eq!(ScanValue::None.name(), "");
    /// ```
    pub fn name(&self) -> String {
        String::from_utf8_lossy(&self.text()).into_owned()
    }

    /// The floating-point value (0.0 if the token had none).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::scanner::ScanValue;
    /// assert_eq!(ScanValue::Fp(2.5).fp(), 2.5);
    /// assert_eq!(ScanValue::Int(2).fp(), 0.0);
    /// ```
    pub fn fp(&self) -> f64 {
        match self {
            ScanValue::Fp(value) => *value,
            _ => 0.0,
        }
    }
}

/// One token: its kind (a `TOK_*` or a punctuation character) and value.
#[derive(Clone, Debug, PartialEq)]
struct Token {
    /// A `TOKEN_*` number, or the character code of a punctuation mark.
    kind: i32,
    /// The value, for the kinds that carry one.
    value: ScanValue,
}

impl Token {
    /// A token of `kind` that carries no value (a newline, the end of
    /// the input).
    fn plain(kind: i32) -> Token {
        Token {
            kind,
            value: ScanValue::None,
        }
    }
}

/// A token in the lookahead buffer, with the 1-based columns it spans on its
/// line: `column_begin` is its first character, `column_end` just past its
/// last.
#[derive(Clone, Debug, PartialEq)]
struct ScannedToken {
    /// The token.
    token: Token,
    /// The 1-based column of the token's first character.
    column_begin: i32,
    /// The 1-based column just past the token's last character.
    column_end: i32,
}

/// The scanner's whole state, saved and restored as one piece by
/// `push_source`/`pop_source` (the REPL scans each command line as its own
/// input, then goes back).
#[derive(Clone, Debug)]
struct ScanState {
    /// The input, read whole.
    input: Vec<u8>,
    /// How far `fgets` has read the input: the index of the next line.
    input_position: usize,
    /// The line buffer, as `fgets` fills it: the bytes of the current line,
    /// a NUL, and whatever earlier lines left after it.
    line_buffer: Vec<u8>,
    /// The index in the line buffer of the next character to scan.
    line_position: usize,
    /// The length of the current line, its newline included.
    line_length: usize,
    /// The input has no more lines.
    at_eof: bool,
    /// The line number of the next token to scan, from 1.
    line_no: i32,
    /// The line the statement being parsed starts on (`statement_line_no`).
    statement_line_no: i32,
    /// The text of the last line a token was scanned from, without its
    /// newline, for error messages and listings.
    current_line_buffer: Vec<u8>,
    /// The line number of `current_line_buffer`.
    current_line_no_saved: i32,
    /// `current_line_buffer` holds the line being scanned.
    current_line_saved: bool,
    /// Scan the next identifier as an identifier even if it is a keyword.
    force_identifier_next: bool,
    /// The lookahead buffer: the tokens cut and not yet taken, next first.
    tokens: [Option<ScannedToken>; 3],
    /// The 1-based column of the first token of the statement being parsed.
    statement_column_begin: i32,
    /// The 1-based column just past the last token taken with `advance`.
    last_token_column_end: i32,
    /// The next token taken starts a statement: at a line's start, and after
    /// a label definition (`start_statement`).
    at_statement_start: bool,
}

impl Default for ScanState {
    /// The state before any input: line 1, an empty line buffer, no token
    /// scanned.
    fn default() -> Self {
        ScanState {
            input: Vec::new(),
            input_position: 0,
            line_buffer: vec![0; LINE_BUFFER_MAX],
            line_position: 0,
            line_length: 0,
            at_eof: false,
            line_no: 1,
            statement_line_no: 1,
            current_line_buffer: Vec::new(),
            current_line_no_saved: 0,
            current_line_saved: false,
            force_identifier_next: false,
            tokens: [None, None, None],
            statement_column_begin: 0,
            last_token_column_end: 0,
            at_statement_start: true,
        }
    }
}

/// The scanner.
///
/// # Examples
///
/// A constant defined with `X = 5` scans as its value, and a `;` ends a
/// statement like a newline:
///
/// ```
/// use spimulator::opcodes::{TOKEN_IDENTIFIER, TOKEN_INTEGER, TOKEN_NEWLINE};
/// use spimulator::scanner::{ScanContext, Scanner};
/// use spimulator::symbol_table::{LabelId, SymbolTable};
///
/// let mut symbols: SymbolTable = SymbolTable::default();
/// let limit: LabelId = symbols.lookup("limit");
/// symbols.label_mut(limit).constant = true;
/// symbols.label_mut(limit).address = 5;
/// let context: ScanContext<'_> = ScanContext {
///     symbols: &symbols,
///     allow_pseudo_ops: true,
/// };
/// let mut scanner: Scanner = Scanner::default();
/// scanner.initialize(b"limit; other\n".to_vec());
/// assert_eq!(scanner.advance(&context), TOKEN_INTEGER);
/// assert_eq!(scanner.scan_value.int(), 5);
/// assert_eq!(scanner.advance(&context), TOKEN_NEWLINE);
/// assert_eq!(scanner.advance(&context), TOKEN_IDENTIFIER);
/// assert_eq!(scanner.scan_value.name(), "other");
/// ```
#[derive(Clone, Debug, Default)]
pub struct Scanner {
    /// The state of the input being scanned.
    state: ScanState,
    /// The states saved by `push_source`, innermost last.
    saved: Vec<ScanState>,
    /// The value of the last token taken with `advance` that had one.
    pub scan_value: ScanValue,
    /// Where the token being scanned starts in the line buffer, past the
    /// white space and comments before it.
    token_start_position: usize,
}

/// What the scanner needs to know about the rest of the machine: which
/// labels are constants, and whether pseudo-instructions are keywords.
///
/// # Examples
///
/// On the bare machine a pseudo-instruction's name is an ordinary
/// identifier:
///
/// ```
/// use spimulator::opcodes::{TOKEN_IDENTIFIER, TOKEN_LI_PSEUDO_OP};
/// use spimulator::scanner::{ScanContext, Scanner};
/// use spimulator::symbol_table::SymbolTable;
///
/// let symbols: SymbolTable = SymbolTable::default();
/// let extended: ScanContext<'_> = ScanContext {
///     symbols: &symbols,
///     allow_pseudo_ops: true,
/// };
/// let bare: ScanContext<'_> = ScanContext {
///     symbols: &symbols,
///     allow_pseudo_ops: false,
/// };
/// let mut scanner: Scanner = Scanner::default();
/// scanner.initialize(b"li li\n".to_vec());
/// assert_eq!(scanner.advance(&extended), TOKEN_LI_PSEUDO_OP);
/// assert_eq!(scanner.advance(&bare), TOKEN_IDENTIFIER);
/// ```
pub struct ScanContext<'a> {
    /// The symbol table, for `X = 5` constants.
    pub symbols: &'a SymbolTable,
    /// Pseudo-instructions are recognized as keywords.
    pub allow_pseudo_ops: bool,
}

impl Scanner {
    /// Start scanning `input` (`scanner_init`).  The text of the last
    /// line seen is kept: error messages may still print it.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::opcodes::{TOKEN_EOF, TOKEN_INTEGER};
    /// use spimulator::scanner::{ScanContext, Scanner};
    /// use spimulator::symbol_table::SymbolTable;
    ///
    /// let symbols: SymbolTable = SymbolTable::default();
    /// let context: ScanContext<'_> = ScanContext {
    ///     symbols: &symbols,
    ///     allow_pseudo_ops: true,
    /// };
    /// let mut scanner: Scanner = Scanner::default();
    /// scanner.initialize(b"1 2 3".to_vec());
    /// assert_eq!(scanner.advance(&context), TOKEN_INTEGER);
    /// // Starting again drops the rest of the old input.
    /// scanner.initialize(Vec::new());
    /// assert_eq!(scanner.advance(&context), TOKEN_EOF);
    /// assert_eq!(scanner.line_no(), 1);
    /// ```
    pub fn initialize(&mut self, input: Vec<u8>) {
        let state: &mut ScanState = &mut self.state;
        state.input = input;
        state.input_position = 0;
        state.line_position = 0;
        state.line_length = 0;
        state.at_eof = false;
        state.line_no = 1;
        state.current_line_saved = false;
        state.force_identifier_next = false;
        state.tokens = [None, None, None];
        state.statement_column_begin = 0;
        state.last_token_column_end = 0;
        state.at_statement_start = true;
    }

    /// The line number of the next token to scan (`line_no`), from 1.  It
    /// moves on as soon as the newline has been scanned, even if only by
    /// a `peek`.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::opcodes::{TOKEN_NEWLINE, TOKEN_NOP_PSEUDO_OP};
    /// use spimulator::scanner::{ScanContext, Scanner};
    /// use spimulator::symbol_table::SymbolTable;
    ///
    /// let symbols: SymbolTable = SymbolTable::default();
    /// let context: ScanContext<'_> = ScanContext {
    ///     symbols: &symbols,
    ///     allow_pseudo_ops: true,
    /// };
    /// let mut scanner: Scanner = Scanner::default();
    /// scanner.initialize(b"nop\nnop\n".to_vec());
    /// assert_eq!(scanner.advance(&context), TOKEN_NOP_PSEUDO_OP);
    /// assert_eq!(scanner.line_no(), 1);
    /// assert_eq!(scanner.peek(&context), TOKEN_NEWLINE);
    /// assert_eq!(scanner.line_no(), 2);
    /// ```
    pub fn line_no(&self) -> i32 {
        self.state.line_no
    }

    /// Set the line number (`emit_ast` replays each node's line).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::scanner::Scanner;
    /// let mut scanner: Scanner = Scanner::default();
    /// scanner.set_line_no(12);
    /// assert_eq!(scanner.line_no(), 12);
    /// ```
    pub fn set_line_no(&mut self, line_no: i32) {
        self.state.line_no = line_no;
    }

    /// A new statement starts (`scanner_start_line`): record its line, and
    /// snapshot the line's text anew.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::opcodes::{TOKEN_NEWLINE, TOKEN_NOP_PSEUDO_OP};
    /// use spimulator::scanner::{ScanContext, Scanner};
    /// use spimulator::symbol_table::SymbolTable;
    ///
    /// let symbols: SymbolTable = SymbolTable::default();
    /// let context: ScanContext<'_> = ScanContext {
    ///     symbols: &symbols,
    ///     allow_pseudo_ops: true,
    /// };
    /// let mut scanner: Scanner = Scanner::default();
    /// scanner.initialize(b"nop\nnop\n".to_vec());
    /// assert_eq!(scanner.advance(&context), TOKEN_NOP_PSEUDO_OP);
    /// assert_eq!(scanner.advance(&context), TOKEN_NEWLINE);
    /// assert_eq!(scanner.statement_line_no(), 1);
    /// assert!(scanner.source_line().is_some());
    /// scanner.start_line();
    /// assert_eq!(scanner.statement_line_no(), 2);
    /// assert!(scanner.source_line().is_none());
    /// ```
    pub fn start_line(&mut self) {
        self.state.current_line_saved = false;
        self.state.statement_line_no = self.state.line_no;
        self.state.at_statement_start = true;
    }

    /// The next token taken starts a statement (`scanner_start_statement`):
    /// after a label definition, so the instruction after it on the line
    /// gets its own columns.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::opcodes::{TOKEN_IDENTIFIER, TOKEN_NOP_PSEUDO_OP};
    /// use spimulator::scanner::{ScanContext, Scanner};
    /// use spimulator::symbol_table::SymbolTable;
    ///
    /// let symbols: SymbolTable = SymbolTable::default();
    /// let context: ScanContext<'_> = ScanContext {
    ///     symbols: &symbols,
    ///     allow_pseudo_ops: true,
    /// };
    /// let mut scanner: Scanner = Scanner::default();
    /// scanner.initialize(b"main: nop\n".to_vec());
    /// assert_eq!(scanner.advance(&context), TOKEN_IDENTIFIER);
    /// assert_eq!(scanner.advance(&context), i32::from(b':'));
    /// assert_eq!(scanner.statement_column_begin(), 1);
    /// scanner.start_statement();
    /// assert_eq!(scanner.advance(&context), TOKEN_NOP_PSEUDO_OP);
    /// assert_eq!(scanner.statement_column_begin(), 7);
    /// ```
    pub fn start_statement(&mut self) {
        self.state.at_statement_start = true;
    }

    /// The 1-based column of the first token of the statement being parsed
    /// (`scanner_statement_column_begin`); 0 before any token is taken.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::opcodes::{TOKEN_ADDU_OPCODE, TOKEN_REGISTER};
    /// use spimulator::scanner::{ScanContext, Scanner};
    /// use spimulator::symbol_table::SymbolTable;
    ///
    /// let symbols: SymbolTable = SymbolTable::default();
    /// let context: ScanContext<'_> = ScanContext {
    ///     symbols: &symbols,
    ///     allow_pseudo_ops: true,
    /// };
    /// let mut scanner: Scanner = Scanner::default();
    /// scanner.initialize(b"  addu $t0, $t1, $t2\n".to_vec());
    /// assert_eq!(scanner.statement_column_begin(), 0);
    /// assert_eq!(scanner.advance(&context), TOKEN_ADDU_OPCODE);
    /// assert_eq!(scanner.advance(&context), TOKEN_REGISTER);
    /// // `addu` starts in column 3; the later tokens do not move it.
    /// assert_eq!(scanner.statement_column_begin(), 3);
    /// ```
    pub fn statement_column_begin(&self) -> i32 {
        self.state.statement_column_begin
    }

    /// The 1-based column just past the last token taken
    /// (`scanner_last_token_column_end`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::opcodes::{TOKEN_ADDU_OPCODE, TOKEN_REGISTER};
    /// use spimulator::scanner::{ScanContext, Scanner};
    /// use spimulator::symbol_table::SymbolTable;
    ///
    /// let symbols: SymbolTable = SymbolTable::default();
    /// let context: ScanContext<'_> = ScanContext {
    ///     symbols: &symbols,
    ///     allow_pseudo_ops: true,
    /// };
    /// let mut scanner: Scanner = Scanner::default();
    /// scanner.initialize(b"  addu $t0, $t1, $t2\n".to_vec());
    /// assert_eq!(scanner.advance(&context), TOKEN_ADDU_OPCODE);
    /// // `addu` fills columns 3 to 6.
    /// assert_eq!(scanner.last_token_column_end(), 7);
    /// assert_eq!(scanner.advance(&context), TOKEN_REGISTER);
    /// // `$t0` fills columns 8 to 10.
    /// assert_eq!(scanner.last_token_column_end(), 11);
    /// ```
    pub fn last_token_column_end(&self) -> i32 {
        self.state.last_token_column_end
    }

    /// The line the statement being parsed starts on. AST nodes take their
    /// line from it, because `line_no` has already moved on once the scanner
    /// has read the newline that ends the statement's last operand.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::opcodes::{TOKEN_NEWLINE, TOKEN_NOP_PSEUDO_OP};
    /// use spimulator::scanner::{ScanContext, Scanner};
    /// use spimulator::symbol_table::SymbolTable;
    ///
    /// let symbols: SymbolTable = SymbolTable::default();
    /// let context: ScanContext<'_> = ScanContext {
    ///     symbols: &symbols,
    ///     allow_pseudo_ops: true,
    /// };
    /// let mut scanner: Scanner = Scanner::default();
    /// scanner.initialize(b"nop\nnop\n".to_vec());
    /// scanner.start_line();
    /// assert_eq!(scanner.advance(&context), TOKEN_NOP_PSEUDO_OP);
    /// assert_eq!(scanner.peek(&context), TOKEN_NEWLINE);
    /// assert_eq!(scanner.line_no(), 2);
    /// assert_eq!(scanner.statement_line_no(), 1);
    /// ```
    pub fn statement_line_no(&self) -> i32 {
        self.state.statement_line_no
    }

    /// Scan the next identifier as an identifier even if it is a keyword
    /// (`scanner_force_identifier`), so `j b` can jump to a label `b`.
    /// It must be called before the identifier is looked at with `peek`.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::opcodes::{TOKEN_B_PSEUDO_OP, TOKEN_IDENTIFIER, TOKEN_J_OPCODE};
    /// use spimulator::scanner::{ScanContext, Scanner};
    /// use spimulator::symbol_table::SymbolTable;
    ///
    /// let symbols: SymbolTable = SymbolTable::default();
    /// let context: ScanContext<'_> = ScanContext {
    ///     symbols: &symbols,
    ///     allow_pseudo_ops: true,
    /// };
    /// let mut scanner: Scanner = Scanner::default();
    /// scanner.initialize(b"j b\nj b\n".to_vec());
    /// assert_eq!(scanner.advance(&context), TOKEN_J_OPCODE);
    /// assert_eq!(scanner.advance(&context), TOKEN_B_PSEUDO_OP);
    /// scanner.advance(&context);
    /// assert_eq!(scanner.advance(&context), TOKEN_J_OPCODE);
    /// scanner.force_identifier();
    /// assert_eq!(scanner.advance(&context), TOKEN_IDENTIFIER);
    /// assert_eq!(scanner.scan_value.name(), "b");
    /// ```
    pub fn force_identifier(&mut self) {
        self.state.force_identifier_next = true;
    }

    /// Save the scanner and start scanning `input` (`scanner_push_source`).
    /// Eight sources may be saved at once; a ninth is a fatal error, which
    /// ends the process with status 255.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::opcodes::{TOKEN_INTEGER, TOKEN_NOP_PSEUDO_OP};
    /// use spimulator::scanner::{ScanContext, Scanner};
    /// use spimulator::symbol_table::SymbolTable;
    ///
    /// let symbols: SymbolTable = SymbolTable::default();
    /// let context: ScanContext<'_> = ScanContext {
    ///     symbols: &symbols,
    ///     allow_pseudo_ops: true,
    /// };
    /// let mut scanner: Scanner = Scanner::default();
    /// scanner.initialize(b"nop\n".to_vec());
    /// scanner.push_source(b"42\n".to_vec());
    /// assert_eq!(scanner.advance(&context), TOKEN_INTEGER);
    /// scanner.pop_source();
    /// assert_eq!(scanner.advance(&context), TOKEN_NOP_PSEUDO_OP);
    /// ```
    pub fn push_source(&mut self, input: Vec<u8>) {
        if self.saved.len() >= 8 {
            fatal_error("scanner_push_source: nested scanner stack overflow\n");
        }
        self.saved.push(self.state.clone());
        self.initialize(input);
    }

    /// Go back to the scanner saved by the last `push_source`
    /// (`scanner_pop_source`); nothing if none is saved.
    ///
    /// # Examples
    ///
    /// The saved scanner comes back with its line number:
    ///
    /// ```
    /// use spimulator::scanner::Scanner;
    /// let mut scanner: Scanner = Scanner::default();
    /// scanner.set_line_no(7);
    /// scanner.push_source(b"step\n".to_vec());
    /// assert_eq!(scanner.line_no(), 1);
    /// scanner.pop_source();
    /// assert_eq!(scanner.line_no(), 7);
    /// scanner.pop_source();
    /// assert_eq!(scanner.line_no(), 7);
    /// ```
    pub fn pop_source(&mut self) {
        if let Some(state) = self.saved.pop() {
            self.state = state;
        }
    }

    /// The kind of the next token (`scanner_peek`), which stays the next
    /// token.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::opcodes::{TOKEN_EOF, TOKEN_REGISTER};
    /// use spimulator::scanner::{ScanContext, Scanner};
    /// use spimulator::symbol_table::SymbolTable;
    ///
    /// let symbols: SymbolTable = SymbolTable::default();
    /// let context: ScanContext<'_> = ScanContext {
    ///     symbols: &symbols,
    ///     allow_pseudo_ops: true,
    /// };
    /// let mut scanner: Scanner = Scanner::default();
    /// scanner.initialize(b"$sp".to_vec());
    /// assert_eq!(scanner.peek(&context), TOKEN_REGISTER);
    /// assert_eq!(scanner.advance(&context), TOKEN_REGISTER);
    /// assert_eq!(scanner.peek(&context), TOKEN_EOF);
    /// ```
    pub fn peek(&mut self, context: &ScanContext<'_>) -> i32 {
        self.ensure_filled(1, context);
        self.state.tokens[0]
            .as_ref()
            .map_or(TOKEN_EOF, |t: &ScannedToken| t.token.kind)
    }

    /// The kind of the token after the next (`scanner_peek2`).
    ///
    /// # Examples
    ///
    /// The parser tells a label definition from an instruction by the `:`
    /// after the name:
    ///
    /// ```
    /// use spimulator::opcodes::TOKEN_IDENTIFIER;
    /// use spimulator::scanner::{ScanContext, Scanner};
    /// use spimulator::symbol_table::SymbolTable;
    ///
    /// let symbols: SymbolTable = SymbolTable::default();
    /// let context: ScanContext<'_> = ScanContext {
    ///     symbols: &symbols,
    ///     allow_pseudo_ops: true,
    /// };
    /// let mut scanner: Scanner = Scanner::default();
    /// scanner.initialize(b"main: nop\n".to_vec());
    /// assert_eq!(scanner.peek2(&context), i32::from(b':'));
    /// assert_eq!(scanner.peek(&context), TOKEN_IDENTIFIER);
    /// ```
    pub fn peek2(&mut self, context: &ScanContext<'_>) -> i32 {
        self.ensure_filled(2, context);
        self.state.tokens[1]
            .as_ref()
            .map_or(TOKEN_EOF, |t: &ScannedToken| t.token.kind)
    }

    /// Take the next token and return its kind (`scanner_advance`).  If it
    /// carries a value, the value goes to `scan_value`.  At the end of the
    /// input every call returns `TOKEN_EOF`.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::opcodes::{
    ///     TOKEN_EOF, TOKEN_FLOATING_POINT, TOKEN_FLOATING_POINT_REGISTER, TOKEN_INTEGER,
    ///     TOKEN_REGISTER, TOKEN_STRING,
    /// };
    /// use spimulator::scanner::{ScanContext, Scanner};
    /// use spimulator::symbol_table::SymbolTable;
    ///
    /// let symbols: SymbolTable = SymbolTable::default();
    /// let context: ScanContext<'_> = ScanContext {
    ///     symbols: &symbols,
    ///     allow_pseudo_ops: true,
    /// };
    /// let mut scanner: Scanner = Scanner::default();
    /// scanner.initialize(br#"$t0 $f2 -0x10 'A' 1.5 "hi\n""#.to_vec());
    /// assert_eq!(scanner.advance(&context), TOKEN_REGISTER);
    /// assert_eq!(scanner.scan_value.int(), 8);
    /// assert_eq!(scanner.advance(&context), TOKEN_FLOATING_POINT_REGISTER);
    /// assert_eq!(scanner.scan_value.int(), 2);
    /// assert_eq!(scanner.advance(&context), TOKEN_INTEGER);
    /// assert_eq!(scanner.scan_value.int(), -16);
    /// assert_eq!(scanner.advance(&context), TOKEN_INTEGER);
    /// assert_eq!(scanner.scan_value.int(), 65);
    /// assert_eq!(scanner.advance(&context), TOKEN_FLOATING_POINT);
    /// assert_eq!(scanner.scan_value.fp(), 1.5);
    /// assert_eq!(scanner.advance(&context), TOKEN_STRING);
    /// assert_eq!(scanner.scan_value.text(), b"hi\n");
    /// assert_eq!(scanner.advance(&context), TOKEN_EOF);
    /// assert_eq!(scanner.advance(&context), TOKEN_EOF);
    /// ```
    pub fn advance(&mut self, context: &ScanContext<'_>) -> i32 {
        self.ensure_filled(1, context);
        let scanned: ScannedToken = self.state.tokens[0]
            .take()
            .expect("ensure_filled filled the first slot");
        match scanned.token.kind {
            TOKEN_NEWLINE | TOKEN_EOF => self.state.at_statement_start = true,
            _ => {
                if self.state.at_statement_start {
                    self.state.statement_column_begin = scanned.column_begin;
                    self.state.at_statement_start = false;
                }
                self.state.last_token_column_end = scanned.column_end;
            }
        }
        let token: Token = scanned.token;
        if matches!(
            token.kind,
            TOKEN_INTEGER
                | TOKEN_IDENTIFIER
                | TOKEN_REGISTER
                | TOKEN_FLOATING_POINT_REGISTER
                | TOKEN_STRING
                | TOKEN_FLOATING_POINT
        ) {
            self.scan_value = token.value;
        }
        self.state.tokens.rotate_left(1);
        token.kind
    }

    /// The current line for an error message, as `"\t  TEXT\n"`
    /// (`erroneous_line`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::scanner::{ScanContext, Scanner};
    /// use spimulator::symbol_table::SymbolTable;
    ///
    /// let symbols: SymbolTable = SymbolTable::default();
    /// let context: ScanContext<'_> = ScanContext {
    ///     symbols: &symbols,
    ///     allow_pseudo_ops: true,
    /// };
    /// let mut scanner: Scanner = Scanner::default();
    /// scanner.initialize(b"addu $t0\nnop\n".to_vec());
    /// scanner.peek(&context);
    /// assert_eq!(scanner.erroneous_line(), b"\t  addu $t0\n");
    /// ```
    pub fn erroneous_line(&self) -> Vec<u8> {
        let mut text: Vec<u8> = b"\t  ".to_vec();
        text.extend_from_slice(&self.state.current_line_buffer);
        text.push(b'\n');
        text
    }

    /// The current line as `"12: TEXT"`, for an instruction's listing
    /// annotation, or `None` if no token of the line has been scanned
    /// (`source_line`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::scanner::{ScanContext, Scanner};
    /// use spimulator::symbol_table::SymbolTable;
    ///
    /// let symbols: SymbolTable = SymbolTable::default();
    /// let context: ScanContext<'_> = ScanContext {
    ///     symbols: &symbols,
    ///     allow_pseudo_ops: true,
    /// };
    /// let mut scanner: Scanner = Scanner::default();
    /// scanner.initialize(b"\naddu $t0\n".to_vec());
    /// assert_eq!(scanner.source_line(), None);
    /// scanner.advance(&context);
    /// scanner.peek(&context);
    /// assert_eq!(scanner.source_line(), Some(b"2: addu $t0".to_vec()));
    /// ```
    pub fn source_line(&self) -> Option<Vec<u8>> {
        if !self.state.current_line_saved {
            return None;
        }
        let mut text: Vec<u8> = format!("{}: ", self.state.current_line_no_saved).into_bytes();
        text.extend_from_slice(&self.state.current_line_buffer);
        Some(text)
    }

    /// Scan tokens until the first `n` slots of the lookahead buffer are
    /// full, recording the columns each token spans.
    fn ensure_filled(&mut self, n: usize, context: &ScanContext<'_>) {
        for i in 0..n {
            if self.state.tokens[i].is_none() {
                let token: Token = self.scan_one_token(context);
                let column_begin: i32 = self.token_start_position as i32 + 1;
                let column_end: i32 = self.state.line_position as i32 + 1;
                self.state.tokens[i] = Some(ScannedToken {
                    token,
                    column_begin,
                    column_end,
                });
            }
        }
    }

    // ----- Characters -----

    /// Read the next line into the line buffer, as `fgets` does: up to
    /// and including the newline, at most 4095 bytes, then a NUL.  A NUL
    /// byte in the source ends the line early, as `strlen` would see it.
    fn fill_line_buffer(&mut self) {
        let state: &mut ScanState = &mut self.state;
        if state.at_eof {
            return;
        }
        if state.input_position >= state.input.len() {
            state.at_eof = true;
            state.line_length = 0;
            state.line_position = 0;
            return;
        }
        let rest: &[u8] = &state.input[state.input_position..];
        let mut count: usize = 0;
        while count < LINE_BUFFER_MAX - 1 && count < rest.len() {
            count += 1;
            if rest[count - 1] == b'\n' {
                break;
            }
        }
        state.line_buffer[..count].copy_from_slice(&rest[..count]);
        state.line_buffer[count] = 0;
        state.input_position += count;
        // The C engine measures the line with strlen: a NUL byte ends it.
        state.line_length = state.line_buffer[..count]
            .iter()
            .position(|b: &u8| *b == 0)
            .unwrap_or(count);
        state.line_position = 0;
    }

    /// The next character of the line, or 0 at its end.
    fn peek_char(&self) -> u8 {
        if self.state.line_position >= self.state.line_length {
            0
        } else {
            self.state.line_buffer[self.state.line_position]
        }
    }

    /// The character after the next, or 0 past the end of the line.
    fn peek_char2(&self) -> u8 {
        if self.state.line_position + 1 >= self.state.line_length {
            0
        } else {
            self.state.line_buffer[self.state.line_position + 1]
        }
    }

    /// Take the next character of the line; 0, taking nothing, at its end.
    fn next_char(&mut self) -> u8 {
        let c: u8 = self.peek_char();
        if self.state.line_position < self.state.line_length {
            self.state.line_position += 1;
        }
        c
    }

    /// The byte at `index` of the line buffer, as C's pointer would read
    /// it (past the line, the NUL and then older bytes).
    fn buffer_at(&self, index: usize) -> u8 {
        self.state.line_buffer.get(index).copied().unwrap_or(0)
    }

    /// Remember the current line the first time a token of it is scanned.
    fn maybe_snapshot_line(&mut self) {
        let state: &mut ScanState = &mut self.state;
        if !state.current_line_saved {
            let mut length: usize = state.line_length;
            if length > 0 && state.line_buffer[length - 1] == b'\n' {
                length -= 1;
            }
            state.current_line_buffer = state.line_buffer[..length].to_vec();
            state.current_line_no_saved = state.line_no;
            state.current_line_saved = true;
        }
    }

    // ----- Tokens -----

    /// If a floating-point literal (`digits.digits[e[+-]digits]`) starts
    /// here, the position after it (`scan_floating_point_check`).
    ///
    /// ```text
    /// 1.5       the position after the 5
    /// 2.5e-3x   the position of the x
    /// 12        None (an integer)
    /// 1.        None (no digit after the point)
    /// ```
    fn scan_floating_point_check(&self) -> Option<usize> {
        let buffer: &[u8] = &self.state.line_buffer;
        let length: usize = self.state.line_length;
        let mut p: usize = self.state.line_position;
        if p >= length || !buffer[p].is_ascii_digit() {
            return None;
        }
        while p < length && buffer[p].is_ascii_digit() {
            p += 1;
        }
        // The decimal point; `,` separates operands, so `.word 1,2` is two.
        if p >= length || buffer[p] != b'.' {
            return None;
        }
        p += 1;
        if p >= length || !buffer[p].is_ascii_digit() {
            return None;
        }
        while p < length && buffer[p].is_ascii_digit() {
            p += 1;
        }
        if p < length && (buffer[p] == b'e' || buffer[p] == b'E') {
            p += 1;
            if p < length && (buffer[p] == b'+' || buffer[p] == b'-') {
                p += 1;
            }
            while p < length && buffer[p].is_ascii_digit() {
                p += 1;
            }
        }
        Some(p)
    }

    /// Scan the floating-point literal that runs to `end`, as found by
    /// `scan_floating_point_check`; `sign` is -1.0 after a minus sign.  As
    /// in the C engine's 64-byte buffer, at most 63 characters count.
    fn scan_floating_point(&mut self, sign: f64, end: usize) -> Token {
        let start: usize = self.state.line_position;
        let length: usize = (end - start).min(63);
        let value: f64 = sign * c_atof(&self.state.line_buffer[start..start + length]);
        self.state.line_position = end;
        Token {
            kind: TOKEN_FLOATING_POINT,
            value: ScanValue::Fp(value),
        }
    }

    /// An integer, decimal or `0x` hexadecimal; it wraps silently past 32
    /// bits (`scan_integer`).  `sign` multiplies it: 1, or `u32::MAX` (-1)
    /// after a minus sign.
    ///
    /// ```text
    /// 42            42
    /// 0x7fffffff    2147483647
    /// 4294967298    2 (wrapped)
    /// ```
    fn scan_integer(&mut self, sign: u32) -> Token {
        let mut value: u32 = 0;
        if self.peek_char() == b'0' && (self.peek_char2() == b'x' || self.peek_char2() == b'X') {
            self.next_char();
            self.next_char();
            while self.peek_char().is_ascii_hexdigit() {
                let digit: u32 = char::from(self.next_char()).to_digit(16).unwrap_or(0);
                value = (value << 4) | digit;
            }
        } else {
            while self.peek_char().is_ascii_digit() {
                let digit: u32 = u32::from(self.next_char() - b'0');
                value = value.wrapping_mul(10).wrapping_add(digit);
            }
        }
        Token {
            kind: TOKEN_INTEGER,
            value: ScanValue::Int(sign.wrapping_mul(value) as i32),
        }
    }

    /// The character after a backslash in a character literal; `p` is the
    /// index after the backslash and moves past the escape.  The escapes
    /// are `\a \b \f \n \r \t \\ \" \'` and `\xHH`; any other prints an
    /// error and gives 0.
    fn scan_escape_char(&self, p: &mut usize) -> i32 {
        let first: u8 = self.buffer_at(*p);
        *p += 1;
        match first {
            b'a' => 0x07,
            b'b' => 0x08,
            b'f' => 0x0c,
            b'n' => i32::from(b'\n'),
            b'r' => i32::from(b'\r'),
            b't' => i32::from(b'\t'),
            b'\\' => i32::from(b'\\'),
            b'"' => i32::from(b'"'),
            b'\'' => i32::from(b'\''),
            b'x' | b'X' => {
                let high: u8 = self.buffer_at(*p);
                let low: u8 = self.buffer_at(*p + 1);
                let mut value: i32 = 0;
                if high.is_ascii_hexdigit() {
                    value = hex_digit(high) << 4;
                } else {
                    error_bytes(b"Bad character in \\X construct in char literal\n");
                }
                if low.is_ascii_hexdigit() {
                    value |= hex_digit(low);
                } else {
                    error_bytes(b"Bad character in \\X construct in char literal\n");
                }
                *p += 2;
                value
            }
            _ => {
                let mut message: Vec<u8> = b"Bad escape character \\".to_vec();
                message.push(first);
                message.extend_from_slice(b" in char literal\n");
                error_bytes(&message);
                0
            }
        }
    }

    /// Scan an identifier or a keyword (`scan_identifier`).  A defined
    /// constant (`X = 5`) scans as its value.  With `force_identifier` a
    /// keyword's name is an identifier too; at most 255 characters of the
    /// name count.
    fn scan_identifier(&mut self, force_identifier: bool, context: &ScanContext<'_>) -> Token {
        let start: usize = self.state.line_position;
        while self.peek_char() == b'_'
            || self.peek_char() == b'.'
            || self.peek_char().is_ascii_alphanumeric()
        {
            self.next_char();
        }
        let end: usize = self.state.line_position;
        let id: Vec<u8> = self.state.line_buffer[start..start + (end - start).min(255)].to_vec();
        if !force_identifier {
            if let Some(row) = keyword_row(&id) {
                if context.allow_pseudo_ops || row.op_type != OpType::PseudoOp {
                    return Token {
                        kind: row.token,
                        value: ScanValue::Int(row.token),
                    };
                }
            }
        }
        self.identifier_or_constant(id, context)
    }

    /// A defined constant scans as its value, anything else as an
    /// identifier.
    fn identifier_or_constant(&self, id: Vec<u8>, context: &ScanContext<'_>) -> Token {
        let name: String = String::from_utf8_lossy(&id).into_owned();
        if let Some(label) = context.symbols.find(&name) {
            let label: &Label = context.symbols.label(label);
            if label.constant {
                return Token {
                    kind: TOKEN_INTEGER,
                    value: ScanValue::Int(label.address as i32),
                };
            }
        }
        Token {
            kind: TOKEN_IDENTIFIER,
            value: ScanValue::Text(id),
        }
    }

    /// Scan `$name` (`scan_register`): a general register, a
    /// floating-point register, or else an identifier (the name without
    /// its `$`).  `$fp` is the general register 30.
    fn scan_register(&mut self, context: &ScanContext<'_>) -> Token {
        self.next_char();
        let start: usize = self.state.line_position;
        while matches!(self.peek_char(), b'_' | b'.' | b'$')
            || self.peek_char().is_ascii_alphanumeric()
        {
            self.next_char();
        }
        let end: usize = self.state.line_position;
        let name: Vec<u8> = self.state.line_buffer[start..start + (end - start).min(63)].to_vec();
        let number: i32 = register_name_to_number(&name);
        let first: u8 = name.first().copied().unwrap_or(0);
        let second: u8 = name.get(1).copied().unwrap_or(0);
        if number != -1 && first == b'f' && second != b'p' {
            return Token {
                kind: TOKEN_FLOATING_POINT_REGISTER,
                value: ScanValue::Int(number),
            };
        }
        if (0..32).contains(&number) {
            return Token {
                kind: TOKEN_REGISTER,
                value: ScanValue::Int(number),
            };
        }
        self.identifier_or_constant(name, context)
    }

    /// Scan a string literal; its escapes are decoded (`scan_string`).  A
    /// string with no closing quote runs to the end of the line, its
    /// newline included.
    fn scan_string(&mut self) -> Token {
        self.next_char();
        let start: usize = self.state.line_position;
        while self.peek_char() != 0 && self.peek_char() != b'"' {
            if self.peek_char() == b'\\' && self.peek_char2() != 0 {
                self.next_char();
            }
            self.next_char();
        }
        let end: usize = self.state.line_position;
        if self.peek_char() == b'"' {
            self.next_char();
        }
        let decoded: Vec<u8> = decode_string(&self.state.line_buffer[start..end]);
        Token {
            kind: TOKEN_STRING,
            value: ScanValue::Text(decoded),
        }
    }

    /// Scan a character literal `'c'` as an integer (`scan_char`): the
    /// character's code, or the code an escape such as `'\n'` stands for.
    fn scan_char(&mut self) -> Token {
        self.next_char();
        let value: i32 = if self.peek_char() == b'\\' {
            self.next_char();
            let mut p: usize = self.state.line_position;
            let value: i32 = self.scan_escape_char(&mut p);
            self.state.line_position = p;
            value
        } else {
            i32::from(self.next_char())
        };
        if self.peek_char() == b'\'' {
            self.next_char();
        }
        Token {
            kind: TOKEN_INTEGER,
            value: ScanValue::Int(value),
        }
    }

    /// Scan one token, skipping white space, commas and `#` comments, and
    /// reading further lines as needed (`scan_one_token`).  After the last
    /// line it gives `TOKEN_EOF`.
    fn scan_one_token(&mut self, context: &ScanContext<'_>) -> Token {
        self.token_start_position = self.state.line_position;
        let force_identifier: bool = self.state.force_identifier_next;
        self.state.force_identifier_next = false;
        loop {
            while self.state.line_position < self.state.line_length {
                match self.peek_char() {
                    b' ' | b'\t' | b'\r' | b',' => {
                        self.next_char();
                    }
                    b'#' => {
                        while self.peek_char() != 0 && self.peek_char() != b'\n' {
                            self.next_char();
                        }
                    }
                    _ => {
                        self.token_start_position = self.state.line_position;
                        return self.scan_token_at_char(force_identifier, context);
                    }
                }
            }
            if self.state.at_eof {
                return Token::plain(TOKEN_EOF);
            }
            self.fill_line_buffer();
            if self.state.at_eof && self.state.line_length == 0 {
                return Token::plain(TOKEN_EOF);
            }
            self.state.current_line_saved = false;
        }
    }

    /// Scan the token that starts at the current character.  A newline or
    /// a `;` is `TOKEN_NEWLINE`; a character that starts no token prints
    /// an error and also scans as `TOKEN_NEWLINE`.
    fn scan_token_at_char(&mut self, force_identifier: bool, context: &ScanContext<'_>) -> Token {
        let c: u8 = self.peek_char();
        if c == b'\n' {
            // The line ends; the next token is on the next line.
            self.next_char();
            self.state.line_no += 1;
            return Token::plain(TOKEN_NEWLINE);
        }
        if c == b';' {
            self.next_char();
            return Token::plain(TOKEN_NEWLINE);
        }
        self.maybe_snapshot_line();
        if c == b'-' && self.peek_char2().is_ascii_digit() {
            // A negative literal: `8 -4` is two integers, not a subtraction.
            self.next_char();
            return match self.scan_floating_point_check() {
                Some(end) => self.scan_floating_point(-1.0, end),
                None => self.scan_integer(u32::MAX),
            };
        }
        if c.is_ascii_digit() {
            return match self.scan_floating_point_check() {
                Some(end) => self.scan_floating_point(1.0, end),
                None => self.scan_integer(1),
            };
        }
        if c == b'_' || c == b'.' || c.is_ascii_alphabetic() {
            return self.scan_identifier(force_identifier, context);
        }
        match c {
            b'$' => self.scan_register(context),
            b'"' => self.scan_string(),
            b'\'' => self.scan_char(),
            b'?' => {
                self.next_char();
                Token {
                    kind: TOKEN_IDENTIFIER,
                    value: ScanValue::Text(b"?".to_vec()),
                }
            }
            b'*' | b'/' | b':' | b'(' | b')' | b'+' | b'-' | b'>' | b'=' => {
                self.next_char();
                Token {
                    kind: i32::from(c),
                    value: ScanValue::Int(i32::from(c)),
                }
            }
            _ => {
                self.next_char();
                let mut message: Vec<u8> = b"Unknown character in source: '".to_vec();
                message.push(c);
                message.extend_from_slice(format!("' (0x{c:02x})\n").as_bytes());
                error_bytes(&message);
                Token::plain(TOKEN_NEWLINE)
            }
        }
    }
}

/// The value of a hexadecimal digit (`hex_digit_value`); 0 for any other
/// character.
fn hex_digit(c: u8) -> i32 {
    char::from(c).to_digit(16).map_or(0, |d: u32| d as i32)
}

/// Decode the escapes of a string literal (`decode_string`): `\n`, `\t`,
/// `\"`, `\\` (one backslash), three-digit octal `\NNN`, and `\XHH`.  Any
/// other backslash is kept.
///
/// # Examples
///
/// ```
/// use spimulator::scanner::decode_string;
/// assert_eq!(decode_string(br"a\nb"), b"a\nb");
/// assert_eq!(decode_string(br"\101\X42"), b"AB");
/// assert_eq!(decode_string(br"x\\y"), br"x\y");
/// assert_eq!(decode_string(br"a\\nb"), br"a\nb");
/// assert_eq!(decode_string(br"\q"), br"\q");
/// ```
pub fn decode_string(source: &[u8]) -> Vec<u8> {
    let mut out: Vec<u8> = Vec::with_capacity(source.len());
    let end: usize = source.len();
    let mut s: usize = 0;
    while s < end {
        if source[s] != b'\\' || s + 1 >= end {
            out.push(source[s]);
            s += 1;
            continue;
        }
        match source[s + 1] {
            b'n' => {
                out.push(b'\n');
                s += 2;
            }
            b't' => {
                out.push(b'\t');
                s += 2;
            }
            b'"' => {
                out.push(b'"');
                s += 2;
            }
            // two backslashes are one; what follows is not part of the escape
            b'\\' => {
                out.push(b'\\');
                s += 2;
            }
            first @ b'0'..=b'3' => {
                if s + 3 >= end {
                    out.push(source[s]);
                    s += 1;
                    continue;
                }
                let (c2, c3): (u8, u8) = (source[s + 2], source[s + 3]);
                let mut byte: i32 = i32::from(first - b'0') << 6;
                if (b'0'..=b'7').contains(&c2) {
                    byte += i32::from(c2 - b'0') << 3;
                } else {
                    error_bytes(b"Bad character in \\ooo construct in string\n");
                }
                if (b'0'..=b'7').contains(&c3) {
                    byte += i32::from(c3 - b'0');
                } else {
                    error_bytes(b"Bad character in \\ooo construct in string\n");
                }
                out.push(byte as u8);
                s += 4;
            }
            b'X' => {
                if s + 3 >= end {
                    out.push(source[s]);
                    s += 1;
                    continue;
                }
                let (c2, c3): (u8, u8) = (source[s + 2], source[s + 3]);
                let mut byte: i32 = 0;
                if c2.is_ascii_hexdigit() {
                    byte = hex_digit(c2);
                } else {
                    error_bytes(b"Bad character in \\X construct in string\n");
                }
                byte <<= 4;
                if c3.is_ascii_hexdigit() {
                    byte |= hex_digit(c3);
                } else {
                    error_bytes(b"Bad character in \\X construct in string\n");
                }
                out.push(byte as u8);
                s += 4;
            }
            _ => {
                out.push(source[s]);
                s += 1;
            }
        }
    }
    out
}

/// Tests of the private scanning steps, which a doc test cannot reach.
#[cfg(test)]
mod tests {
    use super::*;
    use crate::opcodes::TOKEN_ADDU_OPCODE;

    /// A scanner with the first line of `input` in its line buffer.
    fn scanner_on(input: &[u8]) -> Scanner {
        let mut scanner: Scanner = Scanner::default();
        scanner.initialize(input.to_vec());
        scanner.fill_line_buffer();
        scanner
    }

    /// `hex_digit` reads both cases and gives 0 for a non-digit.
    #[test]
    fn hex_digit_values() {
        assert_eq!(hex_digit(b'7'), 7);
        assert_eq!(hex_digit(b'a'), 10);
        assert_eq!(hex_digit(b'F'), 15);
        assert_eq!(hex_digit(b'g'), 0);
    }

    /// `Token::plain` carries no value.
    #[test]
    fn plain_token_has_no_value() {
        let token: Token = Token::plain(TOKEN_NEWLINE);
        assert_eq!(token.kind, TOKEN_NEWLINE);
        assert_eq!(token.value, ScanValue::None);
    }

    /// `fill_line_buffer` reads a line at a time, and the character
    /// readers stop at its end.
    #[test]
    fn lines_and_characters() {
        let mut scanner: Scanner = scanner_on(b"ab\ncd");
        assert_eq!(scanner.state.line_length, 3);
        assert_eq!(scanner.peek_char(), b'a');
        assert_eq!(scanner.peek_char2(), b'b');
        assert_eq!(scanner.next_char(), b'a');
        assert_eq!(scanner.next_char(), b'b');
        assert_eq!(scanner.peek_char2(), 0);
        assert_eq!(scanner.next_char(), b'\n');
        assert_eq!(scanner.peek_char(), 0);
        assert_eq!(scanner.next_char(), 0);
        assert_eq!(scanner.state.line_position, 3);
        // The NUL that fgets writes after the line.
        assert_eq!(scanner.buffer_at(3), 0);
        assert_eq!(scanner.buffer_at(LINE_BUFFER_MAX), 0);
        scanner.fill_line_buffer();
        assert_eq!(scanner.state.line_length, 2);
        assert_eq!(scanner.peek_char(), b'c');
        // After `cd` comes the NUL, then what is left of the first line.
        assert_eq!(scanner.buffer_at(2), 0);
        assert!(!scanner.state.at_eof);
        scanner.fill_line_buffer();
        assert!(scanner.state.at_eof);
        assert_eq!(scanner.state.line_length, 0);
    }

    /// A NUL byte in the source ends the line, as `strlen` would see it.
    #[test]
    fn nul_byte_ends_the_line() {
        let scanner: Scanner = scanner_on(b"a\0b\n");
        assert_eq!(scanner.state.line_length, 1);
    }

    /// `maybe_snapshot_line` keeps the line's text without its newline.
    #[test]
    fn snapshot_of_the_line() {
        let mut scanner: Scanner = scanner_on(b"ab\ncd\n");
        scanner.maybe_snapshot_line();
        assert_eq!(scanner.state.current_line_buffer, b"ab");
        assert_eq!(scanner.state.current_line_no_saved, 1);
        // A second call on a later line changes nothing until the line is
        // marked unsaved.
        scanner.fill_line_buffer();
        scanner.maybe_snapshot_line();
        assert_eq!(scanner.state.current_line_buffer, b"ab");
    }

    /// `scan_floating_point_check` finds where a literal ends, and
    /// `scan_floating_point` reads it.
    #[test]
    fn floating_point_literals() {
        assert_eq!(scanner_on(b"1.5 ").scan_floating_point_check(), Some(3));
        assert_eq!(scanner_on(b"2.5e-3x").scan_floating_point_check(), Some(6));
        assert_eq!(scanner_on(b"12").scan_floating_point_check(), None);
        assert_eq!(scanner_on(b"1.").scan_floating_point_check(), None);
        assert_eq!(scanner_on(b"x1.5").scan_floating_point_check(), None);
        let mut scanner: Scanner = scanner_on(b"1.5 ");
        let token: Token = scanner.scan_floating_point(-1.0, 3);
        assert_eq!(token.kind, TOKEN_FLOATING_POINT);
        assert_eq!(token.value, ScanValue::Fp(-1.5));
        assert_eq!(scanner.state.line_position, 3);
    }

    /// `scan_integer` reads decimal and hexadecimal, wraps past 32 bits,
    /// and applies the sign.
    #[test]
    fn integer_literals() {
        assert_eq!(scanner_on(b"42").scan_integer(1).value, ScanValue::Int(42));
        assert_eq!(
            scanner_on(b"0x7fffffff").scan_integer(1).value,
            ScanValue::Int(i32::MAX)
        );
        assert_eq!(
            scanner_on(b"0XFFFFFFFF").scan_integer(1).value,
            ScanValue::Int(-1)
        );
        assert_eq!(
            scanner_on(b"4294967298").scan_integer(1).value,
            ScanValue::Int(2)
        );
        assert_eq!(
            scanner_on(b"7").scan_integer(u32::MAX).value,
            ScanValue::Int(-7)
        );
    }

    /// `scan_escape_char` decodes an escape and moves past it.
    #[test]
    fn character_escapes() {
        let mut position: usize = 0;
        assert_eq!(scanner_on(b"n").scan_escape_char(&mut position), 10);
        assert_eq!(position, 1);
        position = 0;
        assert_eq!(scanner_on(b"x41").scan_escape_char(&mut position), 0x41);
        assert_eq!(position, 3);
        position = 0;
        assert_eq!(scanner_on(b"\\").scan_escape_char(&mut position), 0x5c);
    }

    /// `scan_char` reads a plain and an escaped character literal.
    #[test]
    fn character_literals() {
        let mut scanner: Scanner = scanner_on(b"'A' ");
        assert_eq!(scanner.scan_char().value, ScanValue::Int(65));
        assert_eq!(scanner.state.line_position, 3);
        let mut scanner: Scanner = scanner_on(b"'\\t'");
        assert_eq!(scanner.scan_char().value, ScanValue::Int(9));
        assert_eq!(scanner.state.line_position, 4);
    }

    /// `scan_string` decodes escapes, and an unclosed string runs to the
    /// end of the line, newline included.
    #[test]
    fn string_literals() {
        let mut scanner: Scanner = scanner_on(br#""a\"b\n" rest"#);
        let token: Token = scanner.scan_string();
        assert_eq!(token.kind, TOKEN_STRING);
        assert_eq!(token.value, ScanValue::Text(b"a\"b\n".to_vec()));
        assert_eq!(scanner.peek_char(), b' ');
        let mut scanner: Scanner = scanner_on(b"\"abc\n");
        assert_eq!(
            scanner.scan_string().value,
            ScanValue::Text(b"abc\n".to_vec())
        );
    }

    /// `scan_identifier` finds keywords unless told not to, and
    /// `identifier_or_constant` replaces a constant by its value.
    #[test]
    fn identifiers_keywords_and_constants() {
        let mut symbols: SymbolTable = SymbolTable::default();
        let size: usize = symbols.lookup("size");
        symbols.label_mut(size).constant = true;
        symbols.label_mut(size).address = 64;
        let context: ScanContext<'_> = ScanContext {
            symbols: &symbols,
            allow_pseudo_ops: true,
        };
        let keyword: Token = scanner_on(b"addu").scan_identifier(false, &context);
        assert_eq!(keyword.kind, TOKEN_ADDU_OPCODE);
        assert_eq!(keyword.value, ScanValue::Int(TOKEN_ADDU_OPCODE));
        let forced: Token = scanner_on(b"addu").scan_identifier(true, &context);
        assert_eq!(forced.kind, TOKEN_IDENTIFIER);
        assert_eq!(forced.value, ScanValue::Text(b"addu".to_vec()));
        let constant: Token = scanner_on(b"size").scan_identifier(false, &context);
        assert_eq!(constant.kind, TOKEN_INTEGER);
        assert_eq!(constant.value, ScanValue::Int(64));
        let name: Token = scanner_on(b"").identifier_or_constant(b"a.b_1".to_vec(), &context);
        assert_eq!(name.kind, TOKEN_IDENTIFIER);
        assert_eq!(name.value, ScanValue::Text(b"a.b_1".to_vec()));
    }

    /// `scan_register` tells general registers, floating-point registers
    /// and plain names apart.
    #[test]
    fn register_names() {
        let symbols: SymbolTable = SymbolTable::default();
        let context: ScanContext<'_> = ScanContext {
            symbols: &symbols,
            allow_pseudo_ops: true,
        };
        let general: Token = scanner_on(b"$t0").scan_register(&context);
        assert_eq!(general.kind, TOKEN_REGISTER);
        assert_eq!(general.value, ScanValue::Int(8));
        let floating: Token = scanner_on(b"$f4").scan_register(&context);
        assert_eq!(floating.kind, TOKEN_FLOATING_POINT_REGISTER);
        assert_eq!(floating.value, ScanValue::Int(4));
        let frame: Token = scanner_on(b"$fp").scan_register(&context);
        assert_eq!(frame.kind, TOKEN_REGISTER);
        assert_eq!(frame.value, ScanValue::Int(30));
        let name: Token = scanner_on(b"$foo").scan_register(&context);
        assert_eq!(name.kind, TOKEN_IDENTIFIER);
        assert_eq!(name.value, ScanValue::Text(b"foo".to_vec()));
    }

    /// `scan_one_token` skips white space, commas and comments, and
    /// `scan_token_at_char` counts a line for a newline but not for `;`.
    #[test]
    fn separators_and_line_ends() {
        let symbols: SymbolTable = SymbolTable::default();
        let context: ScanContext<'_> = ScanContext {
            symbols: &symbols,
            allow_pseudo_ops: true,
        };
        let mut scanner: Scanner = Scanner::default();
        scanner.initialize(b" ,\t; # a comment\n(".to_vec());
        assert_eq!(
            scanner.scan_one_token(&context),
            Token::plain(TOKEN_NEWLINE)
        );
        assert_eq!(scanner.state.line_no, 1);
        assert_eq!(
            scanner.scan_one_token(&context),
            Token::plain(TOKEN_NEWLINE)
        );
        assert_eq!(scanner.state.line_no, 2);
        let parenthesis: Token = scanner.scan_one_token(&context);
        assert_eq!(parenthesis.kind, i32::from(b'('));
        assert_eq!(scanner.token_start_position, 0);
        assert_eq!(scanner.scan_one_token(&context), Token::plain(TOKEN_EOF));
    }

    /// `ensure_filled` fills only the slots asked for, with each token's
    /// columns.
    #[test]
    fn lookahead_buffer_and_columns() {
        let symbols: SymbolTable = SymbolTable::default();
        let context: ScanContext<'_> = ScanContext {
            symbols: &symbols,
            allow_pseudo_ops: true,
        };
        let mut scanner: Scanner = Scanner::default();
        scanner.initialize(b"a bc d".to_vec());
        scanner.ensure_filled(2, &context);
        let second: &ScannedToken = scanner.state.tokens[1]
            .as_ref()
            .expect("two tokens scanned");
        assert_eq!((second.column_begin, second.column_end), (3, 5));
        assert_eq!(second.token.value, ScanValue::Text(b"bc".to_vec()));
        assert!(scanner.state.tokens[2].is_none());
    }
}
