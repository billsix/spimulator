//! Teaching mode: what the narration reads from an assembly file's text
//! that the assembler does not keep (`explain-source.c`): the comment that
//! heads each group of instructions, the C statement of each bracket, the
//! labels, the routines, and the
//! SYMBOL TABLE comment blocks that name each routine's variables.
//!
//! Each registered file is scanned once, line by line.  A line is blank, a
//! full-line comment, or code; code may define labels and may hold an
//! instruction (anything that is not a directive).  The scan keeps, for
//! each line, the heading, bracket statement, label and routine an
//! instruction on that line would have, and it collects the rows of every SYMBOL TABLE block: a
//! routine's (`SYMBOL TABLE (routine: NAME`) and the file-scope data's
//! (`SYMBOL TABLE (global)`).
//!
//! A label and a routine are shared strings ([`Name`]): the C engine
//! compares routines by the address of the string the scan kept, so two
//! routines are the same only when they are the same definition, and the
//! narration compares them with [`same_name`].
//!
//! # Examples
//!
//! ```
//! use spimulator::explain_source::SourceFiles;
//!
//! let mut sources: SourceFiles = SourceFiles::default();
//! sources.register(b"        .globl main\nmain:\n# x = 1\n        li $t0, 1\n");
//! assert_eq!(sources.current(), 1);
//! assert_eq!(sources.routine(1, 4).as_deref(), Some(&b"main"[..]));
//! assert_eq!(sources.heading(1, 4).0.as_deref(), Some(&b"x = 1"[..]));
//! ```

use std::rc::Rc;

/// The routine of a `SYMBOL TABLE (global)` block's rows: the file-scope
/// data, named in every routine.  No label has parentheses, so it is never
/// a routine's name.
const GLOBAL_TABLE: &[u8] = b"(global)";

/// A string the scan kept: a label, a routine, a heading or a variable.
pub type Name = Rc<[u8]>;

/// True when `a` and `b` are the same kept string, or both none (the C
/// engine's pointer comparison of two routines).
///
/// # Examples
///
/// ```
/// use std::rc::Rc;
/// use spimulator::explain_source::{same_name, Name};
///
/// let main: Name = Rc::from(&b"main"[..]);
/// let other_main: Name = Rc::from(&b"main"[..]);
/// assert!(same_name(&Some(main.clone()), &Some(main.clone())));
/// assert!(!same_name(&Some(main), &Some(other_main)));
/// assert!(same_name(&None, &None));
/// ```
pub fn same_name(a: &Option<Name>, b: &Option<Name>) -> bool {
    match (a, b) {
        (Some(a), Some(b)) => Rc::ptr_eq(a, b),
        (None, None) => true,
        _ => false,
    }
}

/// What an instruction on one source line belongs to.
#[derive(Clone, Debug, Default)]
struct LineRecord {
    /// The heading of the group the line is in.
    heading: Option<Name>,
    /// The line of that heading, or 0.
    heading_line: i32,
    /// The line of the `-.` that opens the bracket the line is in, or 0;
    /// that line's record holds the statement.
    statement_line: i32,
    /// On a bracket's first line, its C statement.
    statement: Option<Vec<u8>>,
    /// The label defined on the line or on the label-only lines above.
    label: Option<Name>,
    /// The routine the line belongs to.
    routine: Option<Name>,
    /// Where the line is in the file's text: its start and length; none
    /// for the empty line after a final newline.
    text: Option<(usize, usize)>,
}

/// One row of a SYMBOL TABLE block: in `routine`, the storage written
/// `location` (spaces removed) holds the C variable `name`.
#[derive(Clone, Debug)]
struct SymbolRow {
    /// The routine the table is for.
    routine: Vec<u8>,
    /// The storage, as `-8($fp)`, without spaces.
    location: Vec<u8>,
    /// The C variable.
    name: Name,
}

/// One registered file.
#[derive(Clone, Debug, Default)]
struct SourceFile {
    /// The exception handler or the code that calls `main`.
    startup: bool,
    /// The file's bytes.
    text: Vec<u8>,
    /// One record per line, indexed by line number - 1.
    lines: Vec<LineRecord>,
    /// The SYMBOL TABLE rows, in the order the file gives them.
    rows: Vec<SymbolRow>,
}

/// Every file registered since the machine was initialized.
///
/// Files are numbered from 1 in the order they are registered; 0 is no
/// file.
#[derive(Clone, Debug, Default)]
pub struct SourceFiles {
    /// The files, file 1 first.
    files: Vec<SourceFile>,
    /// Files registered from now on are startup files.
    registering_startup: bool,
}

/// True for a byte of a name: a letter, a digit, `_`, `.` or `$`.
fn is_name_character(c: u8) -> bool {
    c.is_ascii_alphanumeric() || c == b'_' || c == b'.' || c == b'$'
}

/// The first position at or after `at`, before `end`, that is not a
/// space, a tab or a carriage return.
fn skip_spaces(text: &[u8], mut at: usize, end: usize) -> usize {
    while at < end && matches!(text[at], b' ' | b'\t' | b'\r') {
        at += 1;
    }
    at
}

/// The end of the name that starts at `at`.
fn name_end(text: &[u8], mut at: usize, end: usize) -> usize {
    while at < end && is_name_character(text[at]) {
        at += 1;
    }
    at
}

/// The text of a full-line comment `text[line..end]` without its marker
/// and decoration: the leading `#`s, spaces and dashes, and the trailing
/// spaces and dashes.  Returns its start and end.
fn comment_body(text: &[u8], line: usize, mut end: usize) -> (usize, usize) {
    let mut start: usize = line;
    while start < end && matches!(text[start], b'#' | b' ' | b'\t' | b'-' | b'\r') {
        start += 1;
    }
    while end > start && matches!(text[end - 1], b' ' | b'\t' | b'-' | b'\r') {
        end -= 1;
    }
    (start, end)
}

/// One `|`-separated field of a table row `line`, trimmed; `field` counts
/// from 0.  Empty when the row has no such field.
fn table_field(line: &[u8], field: usize) -> &[u8] {
    let mut start: usize = 0;
    for _ in 0..field {
        match line[start..].iter().position(|c: &u8| *c == b'|') {
            Some(bar) => start += bar + 1,
            None => return &[],
        }
    }
    let mut stop: usize = line[start..]
        .iter()
        .position(|c: &u8| *c == b'|')
        .map_or(line.len(), |bar: usize| start + bar);
    while start < stop && matches!(line[start], b' ' | b'\t' | b'#') {
        start += 1;
    }
    while stop > start && matches!(line[stop - 1], b' ' | b'\t' | b'\r') {
        stop -= 1;
    }
    &line[start..stop]
}

/// The SYMBOL TABLE row on the comment line `line`, for the routine
/// `routine`.  A header row, a rule, and a row whose variable lives only
/// in a register (its location is a dash) give none.
fn symbol_row(routine: &[u8], line: &[u8]) -> Option<SymbolRow> {
    let name: &[u8] = table_field(line, 0);
    let location: &[u8] = table_field(line, 1);
    let is_header: bool = name == b"C variable";
    // A location that starts with a digit, a sign, a parenthesis or a name
    // character is storage; an em dash or a hyphen alone is "none".
    let has_location: bool = !location.is_empty()
        && (is_name_character(location[0])
            || location[0] == b'('
            || (location[0] == b'-' && location.len() > 1));
    if name.is_empty() || is_header || !has_location {
        return None;
    }
    let mut compact: Vec<u8> = location
        .iter()
        .copied()
        .filter(|c: &u8| *c != b' ' && *c != b'\t')
        .collect();
    // `buf (.data)` is the label buf, the operand a load or store writes.
    const DATA_SUFFIX: &[u8] = b"(.data)";
    if compact.len() > DATA_SUFFIX.len() && compact.ends_with(DATA_SUFFIX) {
        compact.truncate(compact.len() - DATA_SUFFIX.len());
    }
    Some(SymbolRow {
        routine: routine.to_vec(),
        location: compact,
        name: Rc::from(name),
    })
}

/// The bytes of `text` outside quotes, with their positions.  A quoted
/// character or string (`'#'`, `"a(b"`) is skipped, its backslash escapes
/// included; an unclosed quote runs to the end.
fn outside_quotes(text: &[u8]) -> Vec<(usize, u8)> {
    let mut kept: Vec<(usize, u8)> = Vec::new();
    let mut quote: Option<u8> = None;
    let mut at: usize = 0;
    while at < text.len() {
        let c: u8 = text[at];
        match quote {
            Some(open) => {
                if c == b'\\' && at + 1 < text.len() {
                    at += 1;
                } else if c == open {
                    quote = None;
                } else {
                    // Inside the quotes.
                }
            }
            None => {
                if c == b'\'' || c == b'"' {
                    quote = Some(c);
                } else {
                    kept.push((at, c));
                }
            }
        }
        at += 1;
    }
    kept
}

/// The `#` comment after the code `code`, without the `#`; none when the
/// line has no comment.  A `#` inside a quoted character or string is not
/// a comment.
fn trailing_comment(code: &[u8]) -> Option<&[u8]> {
    outside_quotes(code)
        .into_iter()
        .find(|&(_, c): &(usize, u8)| c == b'#')
        .map(|(at, _): (usize, u8)| &code[at + 1..])
}

/// How many more `(` than `)` `text` holds, outside quotes.
fn open_parentheses(text: &[u8]) -> i32 {
    outside_quotes(text)
        .into_iter()
        .map(|(_, c): (usize, u8)| match c {
            b'(' => 1,
            b')' => -1,
            _ => 0,
        })
        .sum()
}

/// `text` without its leading and trailing spaces, tabs and carriage
/// returns.
fn trim_spaces(text: &[u8]) -> &[u8] {
    let start: usize = skip_spaces(text, 0, text.len());
    let mut end: usize = text.len();
    while end > start && matches!(text[end - 1], b' ' | b'\t' | b'\r') {
        end -= 1;
    }
    &text[start..end]
}

/// The lines of `text`, as start and end positions (the end is the
/// newline, or the end of the text).  A final newline starts no line.
fn line_spans(text: &[u8]) -> Vec<(usize, usize)> {
    let mut spans: Vec<(usize, usize)> = Vec::new();
    let mut line: usize = 0;
    while line < text.len() {
        let end: usize = text[line..]
            .iter()
            .position(|c: &u8| *c == b'\n')
            .map_or(text.len(), |newline: usize| line + newline);
        spans.push((line, end));
        line = if end < text.len() {
            end + 1
        } else {
            text.len()
        };
    }
    spans
}

/// The first pass over the text: the names the file declares `.globl` or
/// calls with `jal`, which are where its routines start.
fn routine_names(text: &[u8], spans: &[(usize, usize)]) -> Vec<Vec<u8>> {
    let mut names: Vec<Vec<u8>> = Vec::new();
    for &(line, end) in spans {
        let mut word: usize = skip_spaces(text, line, end);
        // Step over labels defined on the line.
        loop {
            let stop: usize = name_end(text, word, end);
            if stop > word && stop < end && text[stop] == b':' {
                word = skip_spaces(text, stop + 1, end);
            } else {
                break;
            }
        }
        let word_end: usize = name_end(text, word, end);
        let names_a_routine: bool = matches!(&text[word..word_end], b".globl" | b"jal");
        if names_a_routine {
            let name: usize = skip_spaces(text, word_end, end);
            let stop: usize = name_end(text, name, end);
            let found: &[u8] = &text[name..stop];
            if !found.is_empty()
                && found[0] != b'$'
                && !names.iter().any(|kept: &Vec<u8>| kept == found)
            {
                names.push(found.to_vec());
            }
        }
    }
    names
}

impl SourceFiles {
    /// Forget every registered file (`explain_source_reset`: the machine
    /// is being reinitialized).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::explain_source::SourceFiles;
    ///
    /// let mut sources: SourceFiles = SourceFiles::default();
    /// sources.register(b"nop\n");
    /// sources.reset();
    /// assert_eq!(sources.current(), 0);
    /// ```
    pub fn reset(&mut self) {
        self.files.clear();
    }

    /// Files registered from now on are startup files (the exception
    /// handler and the code that calls `main`), or the user's own
    /// (`explain_source_set_startup`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::explain_source::SourceFiles;
    ///
    /// let mut sources: SourceFiles = SourceFiles::default();
    /// sources.set_startup(true);
    /// sources.register(b"nop\n");
    /// sources.set_startup(false);
    /// sources.register(b"nop\n");
    /// assert!(sources.is_startup(1));
    /// assert!(!sources.is_startup(2));
    /// ```
    pub fn set_startup(&mut self, startup: bool) {
        self.registering_startup = startup;
    }

    /// The index of the file being assembled, for an instruction's
    /// `source_file`; 0 before any file is registered
    /// (`explain_source_current`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::explain_source::SourceFiles;
    ///
    /// let mut sources: SourceFiles = SourceFiles::default();
    /// assert_eq!(sources.current(), 0);
    /// sources.register(b"nop\n");
    /// assert_eq!(sources.current(), 1);
    /// ```
    pub fn current(&self) -> usize {
        self.files.len()
    }

    /// True when `file` is a startup file; false for file 0
    /// (`explain_source_is_startup`).  The example of
    /// [`SourceFiles::set_startup`] shows it.
    pub fn is_startup(&self, file: i32) -> bool {
        self.file(file)
            .is_some_and(|source: &SourceFile| source.startup)
    }

    /// The file numbered `file`, if there is one.
    fn file(&self, file: i32) -> Option<&SourceFile> {
        usize::try_from(file)
            .ok()
            .filter(|index: &usize| *index >= 1)
            .and_then(|index: usize| self.files.get(index - 1))
    }

    /// The record of `line` of `file`, if there is such a line.
    fn record(&self, file: i32, line: i32) -> Option<(&SourceFile, &LineRecord)> {
        let source: &SourceFile = self.file(file)?;
        let index: usize = usize::try_from(line).ok().filter(|l: &usize| *l >= 1)?;
        source
            .lines
            .get(index - 1)
            .map(|record: &LineRecord| (source, record))
    }

    /// Register `bytes` as the file the assembler reads next
    /// (`explain_source_register`).  Instructions stored from now on
    /// belong to it.  The example of the module shows it.
    pub fn register(&mut self, bytes: &[u8]) {
        let text: Vec<u8> = bytes.to_vec();
        let line_count: usize = text.iter().filter(|c: &&u8| **c == b'\n').count() + 1;
        let mut lines: Vec<LineRecord> = vec![LineRecord::default(); line_count];
        let mut rows: Vec<SymbolRow> = Vec::new();
        let spans: Vec<(usize, usize)> = line_spans(&text);
        let routines: Vec<Vec<u8>> = routine_names(&text, &spans);

        // The state the scan carries from line to line.
        let mut heading: Option<Name> = None; // of the group being scanned
        let mut heading_line: i32 = 0;
        let mut run_first: Option<Name> = None; // first comment of the run just above
        let mut run_first_line: i32 = 0;
        let mut run_is_above_label: bool = false; // a label line came after the run
        let mut pending_label: Option<Name> = None; // defined, not yet attached
        let mut routine: Option<Name> = None;
        let mut table_routine: Option<Vec<u8>> = None; // inside a SYMBOL TABLE block
        let mut bracket_line: i32 = 0; // the `-.` line of the open bracket; 0 for none
        let mut bracket_depth: i32 = 0; // its statement's unclosed parentheses

        for (index, &(line, end)) in spans.iter().enumerate() {
            let line_number: i32 = (index + 1) as i32;
            let mut start: usize = skip_spaces(&text, line, end);
            lines[index].text = Some((line, end - line));

            if start == end {
                // A blank line separates a comment from the code below it,
                // and ends a bracket.
                run_first = None;
                table_routine = None;
                bracket_line = 0;
            } else if text[start] == b'#' {
                // A full-line comment ends a bracket.
                bracket_line = 0;
                let (body_start, body_end): (usize, usize) = comment_body(&text, start, end);
                let body: &[u8] = &text[body_start..body_end];
                const TABLE_MARK: &[u8] = b"SYMBOL TABLE (routine:";
                const GLOBAL_MARK: &[u8] = b"SYMBOL TABLE (global)";
                let mark: Option<usize> = if body.len() >= TABLE_MARK.len() {
                    text[body_start..end]
                        .windows(TABLE_MARK.len())
                        .position(|window: &[u8]| window == TABLE_MARK)
                        .map(|offset: usize| body_start + offset)
                } else {
                    None
                };
                let is_global: bool = body.len() >= GLOBAL_MARK.len()
                    && text[body_start..end]
                        .windows(GLOBAL_MARK.len())
                        .any(|window: &[u8]| window == GLOBAL_MARK);
                if let Some(mark) = mark {
                    let name: usize = skip_spaces(&text, mark + TABLE_MARK.len(), end);
                    let stop: usize = name_end(&text, name, end);
                    table_routine = Some(text[name..stop].to_vec());
                } else if is_global {
                    table_routine = Some(GLOBAL_TABLE.to_vec());
                } else if table_routine.is_some() && text[start..end].contains(&b'|') {
                    let routine_name: &[u8] = table_routine.as_deref().unwrap_or_default();
                    if let Some(row) = symbol_row(routine_name, &text[start..end]) {
                        rows.push(row);
                    }
                } else if table_routine.is_some() && body.is_empty() && end - start > 20 {
                    // A full-width rule closes the table.
                    table_routine = None;
                } else {
                    // An ordinary comment, or a short blank one inside a table.
                }
                // A statement comment heads the code below it; a SYMBOL TABLE
                // block does not, and a comment after a label replaces one
                // above the label.
                let is_marker: bool = body.starts_with(b"doc-region-");
                if table_routine.is_some() {
                    run_first = None;
                } else if is_marker {
                    // A marker the book's build reads, not a statement comment.
                } else if (run_first.is_none() || run_is_above_label) && !body.is_empty() {
                    run_first = Some(Rc::from(body));
                    run_first_line = line_number;
                    run_is_above_label = false;
                } else {
                    // A later line of the run already kept.
                }
            } else {
                table_routine = None;
                // Labels defined on the line.
                loop {
                    let stop: usize = name_end(&text, start, end);
                    if stop > start && stop < end && text[stop] == b':' {
                        let label: Name = Rc::from(&text[start..stop]);
                        if pending_label.is_none() {
                            pending_label = Some(label.clone());
                        }
                        if routines.iter().any(|name: &Vec<u8>| name[..] == *label) {
                            routine = Some(label);
                        }
                        // A label starts a new group, and ends a bracket.
                        heading = None;
                        heading_line = 0;
                        bracket_line = 0;
                        start = skip_spaces(&text, stop + 1, end);
                    } else {
                        break;
                    }
                }
                let is_instruction: bool =
                    start < end && text[start] != b'#' && text[start] != b'.';
                if is_instruction {
                    if run_first.is_some() {
                        heading = run_first.clone();
                        heading_line = run_first_line;
                    }
                    // A bracket in the comment column: `-.  STATEMENT` on its
                    // first instruction, `|` on each middle one, `-'` on the
                    // last.  While the statement has an unclosed parenthesis,
                    // the text after a later mark continues it.
                    let mark: &[u8] =
                        trailing_comment(&text[start..end]).map_or(&[][..], trim_spaces);
                    let opens: bool = mark.starts_with(b"-.");
                    let closes: bool = mark.starts_with(b"-'");
                    let continues: bool = mark.starts_with(b"|");
                    let mut statement: Option<Vec<u8>> = None;
                    if opens {
                        let after: &[u8] = trim_spaces(&mark[2..]);
                        bracket_line = if after.is_empty() { 0 } else { line_number };
                        if bracket_line != 0 {
                            statement = Some(after.to_vec());
                            bracket_depth = open_parentheses(after);
                        }
                    } else if (closes || continues) && bracket_line != 0 {
                        let after: &[u8] = trim_spaces(&mark[if continues { 1 } else { 2 }..]);
                        if bracket_depth > 0 && !after.is_empty() {
                            let first: &mut LineRecord = &mut lines[(bracket_line - 1) as usize];
                            if let Some(kept) = first.statement.as_mut() {
                                kept.push(b' ');
                                kept.extend_from_slice(after);
                            }
                            bracket_depth += open_parentheses(after);
                        }
                    } else {
                        // An instruction outside a bracket ends any bracket.
                        bracket_line = 0;
                    }
                    lines[index] = LineRecord {
                        heading: heading.clone(),
                        heading_line,
                        statement_line: bracket_line,
                        statement,
                        label: pending_label.take(),
                        routine: routine.clone(),
                        text: Some((line, end - line)),
                    };
                    if closes {
                        bracket_line = 0;
                    }
                    run_first = None;
                } else if start < end && text[start] == b'.' {
                    // A directive (data, or a segment switch) ends the comment
                    // run above it and takes any label for itself, and ends a
                    // bracket.
                    pending_label = None;
                    run_first = None;
                    bracket_line = 0;
                } else {
                    // A label alone on its line: the comment run above it, if
                    // any, still heads the code below, unless another follows
                    // the label.
                    run_is_above_label = run_first.is_some();
                }
            }
        }
        self.files.push(SourceFile {
            startup: self.registering_startup,
            text,
            lines,
            rows,
        });
    }

    /// Line `line` of `file`, without its newline
    /// (`explain_source_line_text`), as C copies it into a buffer of
    /// `size` bytes: at most `size - 1` bytes, and none past a NUL.  None
    /// when there is no such line.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::explain_source::SourceFiles;
    ///
    /// let mut sources: SourceFiles = SourceFiles::default();
    /// sources.register(b"main: nop\n  jr $ra\n");
    /// assert_eq!(sources.line_text(1, 2, 512), Some(b"  jr $ra".to_vec()));
    /// assert_eq!(sources.line_text(1, 3, 512), None);
    /// ```
    pub fn line_text(&self, file: i32, line: i32, size: usize) -> Option<Vec<u8>> {
        let (source, record): (&SourceFile, &LineRecord) = self.record(file, line)?;
        let (start, length): (usize, usize) = record.text?;
        let bytes: &[u8] = &source.text[start..start + length];
        let until_nul: &[u8] = bytes.split(|c: &u8| *c == 0).next().unwrap_or_default();
        Some(until_nul[..until_nul.len().min(size - 1)].to_vec())
    }

    /// The heading of the group `line` of `file` belongs to, and that
    /// comment's line (`explain_source_heading`): the first line of the
    /// run of full-line comments directly above the group's first
    /// instruction, without its comment marker.  None and 0 when the line
    /// has no heading.  The example of the module shows it.
    pub fn heading(&self, file: i32, line: i32) -> (Option<Name>, i32) {
        self.record(file, line)
            .map_or((None, 0), |(_, record): (&SourceFile, &LineRecord)| {
                (record.heading.clone(), record.heading_line)
            })
    }

    /// The C statement of the bracket `line` of `file` is in, and the line
    /// of the `-.` that opens it (`explain_source_statement`): the text
    /// after that `-.` in the comment column, joined with the text after
    /// the later marks while it has an unclosed parenthesis.  A bracket is
    /// a run of instruction lines marked `-.`, then `|`, then `-'`; a blank
    /// line, a full-line comment, a label or a directive ends it.  None and
    /// 0 when the line is in no bracket.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::explain_source::SourceFiles;
    ///
    /// let mut sources: SourceFiles = SourceFiles::default();
    /// sources.register(b"main: li $a0, 1  # -.  f(1,\n  li $v0, 1  #  |  2);\n  syscall  # -'\n  nop  # x\n");
    /// assert_eq!(sources.statement(1, 3), (Some(b"f(1, 2);".to_vec()), 1));
    /// assert_eq!(sources.statement(1, 4), (None, 0));
    /// ```
    pub fn statement(&self, file: i32, line: i32) -> (Option<Vec<u8>>, i32) {
        let Some((source, record)): Option<(&SourceFile, &LineRecord)> = self.record(file, line)
        else {
            return (None, 0);
        };
        if record.statement_line == 0 {
            return (None, 0);
        }
        let first: Option<&LineRecord> = source.lines.get((record.statement_line - 1) as usize);
        (
            first.and_then(|first: &LineRecord| first.statement.clone()),
            record.statement_line,
        )
    }

    /// The label defined on `line` of `file` or on the label-only lines
    /// directly above it (`explain_source_label`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::explain_source::SourceFiles;
    ///
    /// let mut sources: SourceFiles = SourceFiles::default();
    /// sources.register(b"loop:\n  addi $t0, $t0, 1\n  nop\n");
    /// assert_eq!(sources.label(1, 2).as_deref(), Some(&b"loop"[..]));
    /// assert_eq!(sources.label(1, 3), None);
    /// ```
    pub fn label(&self, file: i32, line: i32) -> Option<Name> {
        self.record(file, line)
            .and_then(|(_, record): (&SourceFile, &LineRecord)| record.label.clone())
    }

    /// The routine `line` of `file` belongs to: the nearest label at or
    /// above it that the file declares `.globl` or calls with `jal`
    /// (`explain_source_routine`).  The example of the module shows it.
    pub fn routine(&self, file: i32, line: i32) -> Option<Name> {
        self.record(file, line)
            .and_then(|(_, record): (&SourceFile, &LineRecord)| record.routine.clone())
    }

    /// The C variable the SYMBOL TABLE of `line`'s routine gives for
    /// `operand` (`-8($fp)`, a data label), compared without spaces, else
    /// the one the file's `SYMBOL TABLE (global)` gives
    /// (`explain_source_variable`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::explain_source::SourceFiles;
    ///
    /// let mut sources: SourceFiles = SourceFiles::default();
    /// sources.register(concat!(
    ///     "        .globl main\n",
    ///     "# SYMBOL TABLE (routine: main)\n",
    ///     "# C variable | location\n",
    ///     "# sum        | -8($fp)\n",
    ///     "\n",
    ///     "main:   lw $t0, -8($fp)\n",
    /// ).as_bytes());
    /// assert_eq!(sources.variable(1, 6, b"-8( $fp)").as_deref(), Some(&b"sum"[..]));
    /// assert_eq!(sources.variable(1, 6, b"-4($fp)"), None);
    ///
    /// sources.register(concat!(
    ///     "        .globl main\n",
    ///     "# SYMBOL TABLE (global)\n",
    ///     "# total | total\n",
    ///     "# n     | n\n",
    ///     "\n",
    ///     "# SYMBOL TABLE (routine: main)\n",
    ///     "# m     | n\n",
    ///     "\n",
    ///     "main:   lw $t0, total\n",
    /// ).as_bytes());
    /// assert_eq!(sources.variable(2, 9, b"total").as_deref(), Some(&b"total"[..]));
    /// assert_eq!(sources.variable(2, 9, b"n").as_deref(), Some(&b"m"[..]));
    /// ```
    pub fn variable(&self, file: i32, line: i32, operand: &[u8]) -> Option<Name> {
        let (source, record): (&SourceFile, &LineRecord) = self.record(file, line)?;
        let routine: Option<Name> = record.routine.clone();
        let compact: Vec<u8> = operand
            .iter()
            .copied()
            .take_while(|c: &u8| *c != 0)
            .filter(|c: &u8| *c != b' ' && *c != b'\t')
            .take(63)
            .collect();
        // The newest row wins, as the C engine's list keeps the newest
        // first; a row of the routine's own table wins over a global one.
        fn row_name(rows: &[SymbolRow], table: &[u8], compact: &[u8]) -> Option<Name> {
            rows.iter()
                .rev()
                .find(|row: &&SymbolRow| {
                    row.routine[..] == table[..] && row.location[..] == compact[..]
                })
                .map(|row: &SymbolRow| row.name.clone())
        }
        routine
            .and_then(|routine: Name| row_name(&source.rows, &routine, &compact))
            .or_else(|| row_name(&source.rows, GLOBAL_TABLE, &compact))
    }
}
