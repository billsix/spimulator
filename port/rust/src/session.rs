//! One program being stepped, as a graphical front end needs it.
//!
//! A [`Session`] loads a program into the engine, runs it one instruction at
//! a time, and describes each step as plain data ([`Json`]).  It draws
//! nothing.  The Tauri program (`port/rust/tauri/`) sends it commands;
//! `port/python/spimulator_gui/session.py` is the same layer in Python, and
//! `port/harness/compare_sessions.py` checks that the two give the same data.
//!
//! The engine writes to file descriptors 1 and 2 and reads descriptor 0, as
//! the command-line simulator does.  While it runs, this module points 1 and
//! 2 at temporary files, so what the program prints can be shown in a
//! window, and feeds descriptor 0 from a pipe.  A program that is about to
//! read more than it has been given stops first, with the status
//! `needs_input`.
//!
//! The descriptors belong to the whole process, so there is one session at a
//! time, on one thread.

use std::cell::RefCell;
use std::collections::{BTreeSet, HashMap};
use std::fs::File;
use std::io::{self, Read, Seek, SeekFrom, Write};
use std::os::fd::{AsRawFd, OwnedFd};
use std::panic::{self, AssertUnwindSafe};
use std::rc::Rc;

use crate::cli::environment;
use crate::console::{duplicate, duplicate_onto, open_pipe, unread_bytes};
use crate::explain::{field_roles, Format};
use crate::explain_c::{Operand, OperandKind, Statement};
use crate::explain_views::{RecordedStep, StepFacts};
use crate::instruction::{InstRef, Instruction};
use crate::json::Json;
use crate::machine::{
    error, error_bytes, set_fatal_errors_unwind, FatalErrorUnwind, Machine, Options, RunErrorUnwind,
};
use crate::memory::{DATA_BOTTOM, KERNEL_DATA_BOTTOM, KERNEL_TEXT_BOTTOM, STACK_TOP, TEXT_BOTTOM};
use crate::opcodes::TOKEN_SYSCALL_OPCODE;
use crate::registers::{
    ARGUMENT_REGISTER_0, ARGUMENT_REGISTER_1, FRAME_POINTER_REGISTER, REGISTER_NAMES,
    STACK_POINTER_REGISTER, VALUE_REGISTER_0,
};
use crate::spim_utils::ExceptionHandler;

/// How many steps Back can go back over.
pub const HISTORY_MAX: usize = 1000;

/// The most instructions of startup or handler code run without showing
/// them.
const HIDDEN_STEPS_MAX: usize = 100_000;

/// The most instructions `statement` and `run_to` run before they give the
/// window back; the state's `stopped_at` is then `limit`, and the command can
/// be given again.
pub const RUN_LIMIT: i32 = 20_000;

/// The most rows of the stack shown.
const STACK_ROWS_MAX: u32 = 96;
/// The most rows of the data segment shown.
const DATA_ROWS_MAX: u32 = 256;
/// The rows shown from an address.
const ROWS_AT_AN_ADDRESS: u32 = 64;
/// The bytes in a word.
const WORD: u32 = 4;

/// A file (counted from 1) and a line in it.
type Place = (i32, i32);

/// Where the program is.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Status {
    /// No program is loaded.
    Empty,
    /// The next instruction can run.
    Ready,
    /// The next instruction reads input that has not been given.
    NeedsInput,
    /// The program has ended.
    Exited,
    /// It could not be loaded, or the simulator stopped it.
    Error,
}

impl Status {
    /// The status's name in the data.
    fn name(self) -> &'static str {
        match self {
            Status::Empty => "empty",
            Status::Ready => "ready",
            Status::NeedsInput => "needs_input",
            Status::Exited => "exited",
            Status::Error => "error",
        }
    }
}

/// What the program and the engine print, kept instead of shown.
#[derive(Debug)]
struct Capture {
    /// The files that stand in for stdout and stderr.
    files: [File; 2],
}

/// A nameless temporary file.
fn temporary_file(name: &str) -> io::Result<File> {
    let path: std::path::PathBuf =
        std::env::temp_dir().join(format!("spimulator-{}-{name}", std::process::id()));
    let file: File = File::options()
        .read(true)
        .write(true)
        .create_new(true)
        .open(&path)?;
    std::fs::remove_file(&path)?;
    Ok(File::from(duplicate(file.as_raw_fd())))
}

impl Capture {
    /// Open the temporary files.
    fn new() -> io::Result<Capture> {
        Ok(Capture {
            files: [temporary_file("stdout")?, temporary_file("stderr")?],
        })
    }

    /// What was written to stdout and stderr since the last call.
    fn take(&mut self) -> [Vec<u8>; 2] {
        let mut taken: [Vec<u8>; 2] = [Vec::new(), Vec::new()];
        for (file, bytes) in self.files.iter_mut().zip(taken.iter_mut()) {
            // A temporary file that cannot be read shows as no output.
            let _ = file.seek(SeekFrom::Start(0));
            let _ = file.read_to_end(bytes);
            let _ = file.seek(SeekFrom::Start(0));
            let _ = file.set_len(0);
        }
        taken
    }
}

/// Descriptor 0 as a pipe that a front end types into.
#[derive(Debug)]
struct Input {
    /// The process's own descriptor 0.
    saved: OwnedFd,
    /// The end to write to; `None` once the program will meet the end of its
    /// input.
    writer: Option<File>,
    /// Everything written.
    written: Vec<u8>,
}

impl Input {
    /// Remember the real descriptor 0; [`Input::reset`] makes the pipe.
    fn new() -> Input {
        Input {
            saved: duplicate(0),
            writer: None,
            written: Vec::new(),
        }
    }

    /// Start again with an empty pipe.
    fn reset(&mut self) {
        let [reader, writer]: [i32; 2] = open_pipe();
        duplicate_onto(reader, 0);
        crate::console::close_fd(reader);
        self.writer = Some(File::from(duplicate(writer)));
        crate::console::close_fd(writer);
        self.written.clear();
    }

    /// Give the program text to read; nothing happens after the end.
    fn write(&mut self, text: &[u8]) {
        if let Some(writer) = &mut self.writer {
            if writer.write_all(text).is_ok() {
                self.written.extend_from_slice(text);
            }
        }
    }

    /// The input written and not yet read.
    fn waiting(&self) -> &[u8] {
        let count: usize = unread_bytes(0).min(self.written.len());
        &self.written[self.written.len() - count..]
    }
}

impl Drop for Input {
    /// Give the real descriptor 0 back.
    fn drop(&mut self) {
        duplicate_onto(self.saved.as_raw_fd(), 0);
    }
}

/// A place for the assembler's listing, shared with the machine.
#[derive(Clone, Debug, Default)]
struct Listing(Rc<RefCell<Vec<u8>>>);

impl Write for Listing {
    fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
        self.0.borrow_mut().extend_from_slice(bytes);
        Ok(bytes.len())
    }

    fn flush(&mut self) -> io::Result<()> {
        Ok(())
    }
}

/// The source line, label and address of a listing's label line, or `None`
/// for another kind of line.
fn label_definition(line: &str) -> Option<(i32, &str, u32)> {
    let (number, rest): (&str, &str) = line.strip_prefix("line")?.trim_start().split_once(' ')?;
    let rest: &str = rest.trim_start().strip_prefix("label  ")?;
    let (name, rest): (&str, &str) = rest.split_once(' ')?;
    let hex: &str = rest.trim_start().strip_prefix("defined at 0x")?.get(..8)?;
    Some((
        number.parse().ok()?,
        name,
        u32::from_str_radix(hex, 16).ok()?,
    ))
}

/// What a word links to: the register, by its place in a state's, or -1; and
/// the address, or 0.
type Link = (i32, u32);

/// A word that is no link.
const NO_LINK: Link = (-1, 0);

/// What the engine writes for an address in what a step did.
const UNWRITTEN: &str = "an address";

/// A piece of a text, as a front end gets it.
fn piece(text: &str, (number, address): Link) -> Json {
    Json::Object(vec![
        ("text", Json::from(text)),
        ("register", Json::from(number)),
        ("address", Json::from(address)),
    ])
}

/// The length of the word that `text` starts with; 0 when it starts with none.
fn word_length(text: &str) -> usize {
    text.find(|c: char| !(c.is_ascii_alphanumeric() || "_.$".contains(c)))
        .unwrap_or(text.len())
}

/// The place in a state's registers of the one with this name, or -1.
fn register_named(name: &str) -> i32 {
    REGISTER_NAMES
        .iter()
        .chain(&["pc", "hi", "lo"])
        .position(|known: &&str| *known == name && name != "r0")
        .and_then(|number: usize| i32::try_from(number).ok())
        .unwrap_or(-1)
}

/// The register that `name` means after a `$`, or -1.
fn register_written(name: &str) -> i32 {
    let is_number: bool =
        (1..=2).contains(&name.len()) && name.chars().all(|c: char| c.is_ascii_digit());
    let number: i32 = match name {
        "zero" | "r0" => 0,
        "s8" => 30, // the other name of $fp
        _ if is_number => name.parse().unwrap_or(-1),
        _ => register_named(name),
    };
    if number < 32 {
        number
    } else {
        -1
    }
}

/// The page that explains `operand`.
fn operand_page(operand: &Operand) -> String {
    match operand.kind {
        OperandKind::Register => match usize::try_from(operand.register_number) {
            Ok(number) if number < 32 => format!("reg:{}", REGISTER_NAMES[number]),
            _ => "term:immediate".to_string(),
        },
        OperandKind::Memory => "term:base-offset".to_string(),
        OperandKind::Label => "term:label".to_string(),
        OperandKind::Number => "term:immediate".to_string(),
    }
}

/// The instruction's 32 bits, cut into its format's fields.
fn bits(instruction: &Instruction) -> Json {
    let encoding: u32 = instruction.encode() as u32;
    let layout: Option<(Format, String)> = field_roles(instruction);
    let fields: &[(&str, u32, u32)] = match layout {
        Some((Format::R, _)) => &[
            ("opcode", 31, 26),
            ("rs", 25, 21),
            ("rt", 20, 16),
            ("rd", 15, 11),
            ("shamt", 10, 6),
            ("funct", 5, 0),
        ],
        Some((Format::I, _)) => &[
            ("opcode", 31, 26),
            ("rs", 25, 21),
            ("rt", 20, 16),
            ("immediate", 15, 0),
        ],
        Some((Format::J, _)) => &[("opcode", 31, 26), ("target", 25, 0)],
        None => &[],
    };
    let name: &str = match layout {
        Some((Format::R, _)) => "R",
        Some((Format::I, _)) => "I",
        Some((Format::J, _)) => "J",
        None => "NONE",
    };
    Json::Object(vec![
        ("encoding", Json::from(encoding)),
        ("format", Json::from(name)),
        (
            "roles",
            Json::from(layout.map_or(String::new(), |(_, roles): (Format, String)| roles)),
        ),
        (
            "fields",
            Json::List(
                fields
                    .iter()
                    .map(|&(name, high, low): &(&str, u32, u32)| {
                        Json::Object(vec![
                            ("name", Json::from(name)),
                            ("high", Json::from(high)),
                            ("low", Json::from(low)),
                            (
                                "value",
                                Json::from((encoding >> low) & ((1 << (high - low + 1)) - 1)),
                            ),
                        ])
                    })
                    .collect(),
            ),
        ),
    ])
}

/// The bytes of an optional name; empty for `None`.
fn or_empty<T: AsRef<[u8]>>(name: &Option<T>) -> &[u8] {
    name.as_ref().map_or(b"", |name: &T| name.as_ref())
}

/// `text` as one argument of a command: a whole number.
fn number_argument(text: &str) -> Result<i32, String> {
    text.parse::<i32>()
        .map_err(|_: std::num::ParseIntError| format!("not a number: {text}"))
}

/// One program: loaded, stepped, and described as data.
pub struct Session {
    /// The machine the program runs on.
    machine: Machine,
    /// The settings the next load uses.
    options: Options,
    /// Stop in the startup and exception-handler code too, instead of
    /// running through it.
    show_startup: bool,
    /// Load the exception handler.
    handler: bool,
    /// The handler's files, or empty for the built-in one.
    handler_file: String,
    /// The program's output.
    capture: Capture,
    /// The program's input.
    input: Input,
    /// The assembly files.
    files: Vec<String>,
    /// The program's arguments, after its name.
    arguments: Vec<String>,
    /// The name of each registered source file.
    names: Vec<String>,
    /// The lines with a breakpoint.
    breakpoints: BTreeSet<Place>,
    /// The label defined at each address.
    labels: HashMap<u32, String>,
    /// Each label's address: the lowest, when files define their own.
    label_addresses: HashMap<String, u32>,
    /// The line that defines the label at an address.
    label_places: HashMap<u32, Place>,
    /// What `-listing` would write.
    listing: String,
    /// What `-print-ast` would write.
    tree: String,
    /// Where the program is.
    status: Status,
    /// The status it ended with.
    exit_status: i32,
    /// What it has printed.
    output: String,
    /// What the simulator has reported.
    messages: String,
    /// The last steps, oldest first.
    history: Vec<Json>,
    /// The step being shown, counted from 1; 0 for none.
    viewed: usize,
    /// How many steps the program has made.
    step_count: usize,
}

impl Session {
    /// A session with no program.
    ///
    /// # Errors
    ///
    /// The temporary files that hold the program's output cannot be made.
    pub fn new() -> io::Result<Session> {
        set_fatal_errors_unwind(true);
        Ok(Session {
            machine: Machine::new(),
            options: Options::default(),
            show_startup: false,
            handler: true,
            handler_file: String::new(),
            capture: Capture::new()?,
            input: Input::new(),
            files: Vec::new(),
            arguments: Vec::new(),
            names: Vec::new(),
            breakpoints: BTreeSet::new(),
            labels: HashMap::new(),
            label_places: HashMap::new(),
            label_addresses: HashMap::new(),
            listing: String::new(),
            tree: String::new(),
            status: Status::Empty,
            exit_status: 0,
            output: String::new(),
            messages: String::new(),
            history: Vec::new(),
            viewed: 0,
            step_count: 0,
        })
    }

    // --- loading ----------------------------------------------------------

    /// Change a setting; it takes effect at the next open or restart.
    fn set(&mut self, name: &str, value: &str) -> Result<Json, String> {
        let on: bool = value == "1";
        match name {
            "bare" => self.options.bare_machine = on,
            "delayed_branches" => self.options.delayed_branches = on,
            "delayed_loads" => self.options.delayed_loads = on,
            "pseudo" => self.options.accept_pseudo_instructions = on,
            "mapped_io" => self.options.mapped_io = on,
            "quiet" => self.options.quiet = on,
            "handler" => self.handler = on,
            "startup" => self.show_startup = on,
            "handler_file" => self.handler_file = value.to_string(),
            _ => return Err(format!("no setting {name}")),
        }
        Ok(self.state())
    }

    /// Every setting's name and value.
    fn settings(&self) -> Json {
        Json::Object(vec![
            ("bare", Json::from(self.options.bare_machine)),
            (
                "delayed_branches",
                Json::from(self.options.delayed_branches),
            ),
            ("delayed_loads", Json::from(self.options.delayed_loads)),
            (
                "pseudo",
                Json::from(self.options.accept_pseudo_instructions),
            ),
            ("mapped_io", Json::from(self.options.mapped_io)),
            ("quiet", Json::from(self.options.quiet)),
            ("handler", Json::from(self.handler)),
            ("startup", Json::from(self.show_startup)),
            ("handler_file", Json::from(self.handler_file.as_str())),
        ])
    }

    /// Load a program and stop before its first instruction.  `files` are
    /// loaded in order, as `-f` would; `arguments` follow the program's name
    /// in its argv.
    fn open(&mut self, files: &[&str], arguments: &[&str]) -> Json {
        self.files = files.iter().map(ToString::to_string).collect();
        self.arguments = arguments.iter().map(ToString::to_string).collect();
        self.breakpoints.clear();
        self.restart()
    }

    /// Load the same program again, as [`Session::open`] does.
    fn restart(&mut self) -> Json {
        self.status = Status::Empty;
        self.exit_status = 0;
        self.output.clear();
        self.messages.clear();
        self.history.clear();
        self.viewed = 0;
        self.step_count = 0;
        self.input.reset();
        if !self.files.is_empty() {
            self.load();
            if self.status == Status::Ready {
                self.run_hidden();
            }
        }
        self.state()
    }

    /// Assemble the files twice: for the syntax tree, then to run.
    fn load(&mut self) {
        self.guard(|session: &mut Session| {
            session.assemble(None);
        });
        // The first pass's messages are the tree; the second repeats any
        // error.
        self.tree = std::mem::take(&mut self.messages);
        if self.status == Status::Error {
            self.messages.clone_from(&self.tree);
            return;
        }
        let listing: Listing = Listing::default();
        let sink: Listing = listing.clone();
        self.guard(|session: &mut Session| session.load_to_run(sink));
        // `assemble` takes the listing back when it is whole.  An error that
        // stops the assembler leaves part of one, which is not shown.
        self.listing = if self.machine.listing.take().is_some() {
            String::new()
        } else {
            String::from_utf8_lossy(&listing.0.borrow()).into_owned()
        };
        self.labels.clear();
        self.label_places.clear();
        self.label_addresses.clear();
        // The file the labels are in, which come file by file.
        let sources: &crate::explain_source::SourceFiles = &self.machine.explain.sources;
        let mut file: i32 = 1;
        for line in self.listing.split('\n') {
            if let Some((number, name, address)) = label_definition(line) {
                let definition: Vec<u8> = format!("{name}:").into_bytes();
                file = (file..=sources.current() as i32)
                    .find(|one: &i32| {
                        sources
                            .line_text(*one, number, usize::MAX)
                            .is_some_and(|text: Vec<u8>| {
                                text.windows(definition.len())
                                    .any(|part: &[u8]| part == definition)
                            })
                    })
                    .unwrap_or(file);
                self.label_places.entry(address).or_insert((file, number));
                self.labels
                    .entry(address)
                    .or_insert_with(|| name.to_string());
                self.label_addresses
                    .entry(name.to_string())
                    .and_modify(|known: &mut u32| *known = address.min(*known))
                    .or_insert(address);
            }
        }
    }

    /// Assemble the files into a machine that is ready to run.
    fn load_to_run(&mut self, listing: Listing) {
        self.assemble(Some(listing));
        let argv: Vec<Vec<u8>> = std::iter::once(&self.files[0])
            .chain(&self.arguments)
            .map(|text: &String| text.clone().into_bytes())
            .collect();
        self.machine.initialize_run_stack(&argv, &environment());
        let undefined: Option<String> = self.machine.undefined_symbol_string();
        if let Some(undefined) = undefined {
            error("The following symbols are undefined:\n");
            error_bytes(undefined.as_bytes());
            error("\n");
            self.status = Status::Error;
            self.exit_status = 1;
        } else if self.machine.asm.parse_errors_seen > 0 {
            // The parser has printed its errors.
            self.status = Status::Error;
            self.exit_status = 2;
        } else {
            self.machine.registers.program_counter = self.machine.starting_address();
            self.status = Status::Ready;
            self.machine.explain.level = 1;
            self.machine.explain.session.record_steps();
        }
    }

    /// Assemble the files into a new machine: for the syntax tree alone, or
    /// into its memory, with the lines `-listing` would write in `listing`.
    fn assemble(&mut self, listing: Option<Listing>) {
        self.machine = Machine::new();
        self.machine.options = self.options.clone();
        self.machine.asm.print_ast = listing.is_none();
        self.machine.asm.print_ast_only = listing.is_none();
        let handler: ExceptionHandler = if self.handler_file.is_empty() {
            ExceptionHandler::Embedded
        } else {
            ExceptionHandler::Files(self.handler_file.clone().into_bytes())
        };
        self.machine
            .initialize_world(self.handler.then_some(&handler), false);
        self.names =
            vec!["the exception handler".to_string(); self.machine.explain.sources.current()];
        self.machine.listing = listing.map(|listing: Listing| Box::new(listing) as Box<dyn Write>);
        for name in &self.files {
            if !self.machine.read_assembly_file(name.as_bytes()) {
                self.machine.asm.parse_errors_seen += 1;
                break;
            }
            self.names.push(name.clone());
        }
        self.machine.listing = None;
    }

    /// Do `action` with the engine's output captured and its failures kept.
    fn guard(&mut self, action: impl FnOnce(&mut Session)) {
        // The capture is moved out while the action borrows the session.
        let mut result: std::thread::Result<()> = Ok(());
        let files: [i32; 2] = [
            self.capture.files[0].as_raw_fd(),
            self.capture.files[1].as_raw_fd(),
        ];
        let saved: [OwnedFd; 2] = [duplicate(1), duplicate(2)];
        duplicate_onto(files[0], 1);
        duplicate_onto(files[1], 2);
        if let Err(payload) = panic::catch_unwind(AssertUnwindSafe(|| action(self))) {
            result = Err(payload);
        }
        duplicate_onto(saved[0].as_raw_fd(), 1);
        duplicate_onto(saved[1].as_raw_fd(), 2);
        let [output, messages]: [Vec<u8>; 2] = self.capture.take();
        self.output.push_str(&String::from_utf8_lossy(&output));
        self.messages.push_str(&String::from_utf8_lossy(&messages));
        if let Err(payload) = result {
            self.status = Status::Error;
            if payload.is::<RunErrorUnwind>() {
                self.exit_status = match self.machine.return_value {
                    0 => 1,
                    status => status,
                };
            } else if let Some(FatalErrorUnwind(status)) = payload.downcast_ref() {
                self.exit_status = *status;
            } else {
                panic::resume_unwind(payload);
            }
        }
    }

    // --- running ----------------------------------------------------------

    /// Run one instruction of the program.
    fn step(&mut self) -> Json {
        self.viewed = self.history.len();
        if self.can_run() {
            self.advance();
        }
        self.state()
    }

    /// Run to the end of the C statement (or, without one, of the line).
    fn statement(&mut self) -> Json {
        let start: Place = self.statement_place();
        match self.run_until(RUN_LIMIT, |session: &Session| {
            session.statement_place() != start
        }) {
            "place" => self.state(),
            stopped_at => self.state_stopped_at(stopped_at),
        }
    }

    /// Run up to `steps` instructions, and say what stopped the run:
    /// `breakpoint`, `place` (`arrived` is true), `limit`, or nothing when
    /// the program stopped by itself.
    fn run_until(&mut self, steps: i32, arrived: impl Fn(&Session) -> bool) -> &'static str {
        let mut stopped_at: &'static str = "";
        let mut left: i32 = steps;
        while stopped_at.is_empty() && self.can_run() {
            self.advance();
            left -= 1;
            stopped_at = if self.at_breakpoint() {
                "breakpoint"
            } else if arrived(self) {
                "place"
            } else if left <= 0 {
                "limit"
            } else {
                ""
            };
        }
        self.viewed = self.history.len();
        stopped_at
    }

    /// Run up to `steps` instructions, to a breakpoint or the end.  A front
    /// end sends this again and again, so that its window stays alive.
    fn run(&mut self, steps: i32) -> Json {
        match self.run_until(steps, |_: &Session| false) {
            "limit" => self.state(),
            stopped_at => self.state_stopped_at(stopped_at),
        }
    }

    /// True when the program can run its next instruction now.
    fn can_run(&mut self) -> bool {
        if matches!(self.status, Status::Ready | Status::NeedsInput) {
            self.status = if self.has_input() {
                Status::Ready
            } else {
                Status::NeedsInput
            };
        }
        self.status == Status::Ready
    }

    /// Run the next instruction, keep its records, and skip hidden code.
    fn advance(&mut self) {
        self.execute();
        for recorded in self.machine.explain.session.take_recorded() {
            self.step_count += 1;
            let record: Json = self.record(&recorded);
            self.history.push(record);
        }
        let extra: usize = self.history.len().saturating_sub(HISTORY_MAX);
        self.history.drain(..extra);
        self.viewed = self.history.len();
        self.run_hidden();
    }

    /// Run through startup and handler code, unless it is to be shown.
    fn run_hidden(&mut self) {
        self.machine.explain.level = 0;
        for _ in 0..HIDDEN_STEPS_MAX {
            if self.show_startup || !self.is_hidden() || !self.can_run() {
                break;
            }
            self.execute();
        }
        self.machine.explain.level = 1;
        self.can_run();
    }

    /// True when the next instruction is startup or handler code.
    fn is_hidden(&self) -> bool {
        self.next_instruction()
            .is_some_and(|next: InstRef| self.is_startup(&next.borrow()))
    }

    /// True when `instruction` came from a startup file.
    fn is_startup(&self, instruction: &Instruction) -> bool {
        self.machine
            .explain
            .sources
            .is_startup(i32::from(instruction.source_file))
    }

    /// Run one instruction; the engine records its facts.
    fn execute(&mut self) {
        self.guard(|session: &mut Session| {
            let start: u32 = session.machine.registers.program_counter;
            if !session.machine.run_spim(start, 1, false) {
                session.status = Status::Exited;
                session.exit_status = session.machine.return_value;
                if session.machine.first_bad_exception != -1 && session.exit_status == 0 {
                    session.exit_status = 128 + session.machine.first_bad_exception;
                }
            }
        });
    }

    /// The instruction at `address`, or `None`.
    fn instruction_at(&self, address: u32) -> Option<InstRef> {
        self.machine.memory_peek_instruction(address).flatten()
    }

    /// The instruction the program counter is at, or `None`.
    fn next_instruction(&self) -> Option<InstRef> {
        self.instruction_at(self.machine.registers.program_counter)
    }

    /// The file and line of the next instruction; (0, 0) for none.
    fn next_place(&self) -> Place {
        match self.next_instruction() {
            Some(next) if next.borrow().source_file != 0 => {
                let next: std::cell::Ref<'_, Instruction> = next.borrow();
                (i32::from(next.source_file), next.source_line_number)
            }
            _ => (0, 0),
        }
    }

    /// The file, and the first line of the C statement that runs next.
    fn statement_place(&self) -> Place {
        let (file, line): Place = self.next_place();
        match self.machine.explain.sources.statement(file, line).1 {
            0 => (file, line),
            first_line => (file, first_line),
        }
    }

    /// True when the next instruction is the first one of `place`.
    fn starts_line(&self, place: Place) -> bool {
        self.next_place() == place
            && self
                .instruction_at(self.machine.registers.program_counter.wrapping_sub(WORD))
                .is_none_or(|before: InstRef| {
                    let before: std::cell::Ref<'_, Instruction> = before.borrow();
                    (i32::from(before.source_file), before.source_line_number) != place
                })
    }

    /// True when a breakpoint is on the line about to start.
    fn at_breakpoint(&self) -> bool {
        self.breakpoints
            .iter()
            .any(|&place: &Place| self.starts_line(place))
    }

    /// Put a breakpoint on a line, or take it off.
    fn toggle_breakpoint(&mut self, place: Place) -> Json {
        if !self.breakpoints.remove(&place) {
            self.breakpoints.insert(place);
        }
        self.state()
    }

    // --- input ------------------------------------------------------------

    /// Give the program text to read.
    fn give_input(&mut self, text: &[u8]) -> Json {
        self.input.write(text);
        self.can_run();
        self.state()
    }

    /// Let the program meet the end of its input, as Ctrl-D does.
    fn end_input(&mut self) -> Json {
        self.input.writer = None;
        self.can_run();
        self.state()
    }

    /// False when the next instruction reads more than there is to read.
    fn has_input(&self) -> bool {
        let is_syscall: bool = self
            .next_instruction()
            .is_some_and(|next: InstRef| next.borrow().opcode == TOKEN_SYSCALL_OPCODE);
        if self.input.writer.is_none() || !is_syscall {
            return true;
        }
        let registers: &[i32; 32] = &self.machine.registers.general_purpose_registers;
        let waiting: &[u8] = self.input.waiting();
        let has_line = |bytes: &[u8]| -> bool { bytes.contains(&b'\n') };
        match registers[VALUE_REGISTER_0] {
            // read_int: the number is read after any white space, with the
            // byte after it.
            5 => {
                let start: usize = waiting
                    .iter()
                    .position(|c: &u8| !matches!(c, b' ' | b'\t'..=b'\r'))
                    .unwrap_or(waiting.len());
                has_line(&waiting[start..])
            }
            // read_float, read_double
            6 | 7 => has_line(waiting),
            // read_string
            8 => {
                let size: i64 = i64::from(registers[ARGUMENT_REGISTER_1]);
                has_line(waiting) || waiting.len() as i64 >= size - 1
            }
            // read_char
            12 => !waiting.is_empty(),
            // read, from stdin
            14 => registers[ARGUMENT_REGISTER_0] != 0 || !waiting.is_empty(),
            _ => true,
        }
    }

    // --- the step records -------------------------------------------------

    /// Describe a step the engine has made.
    fn record(&self, recorded: &RecordedStep) -> Json {
        let facts: &StepFacts = &recorded.facts;
        let place: Place = (facts.file, facts.line);
        let sources: &crate::explain_source::SourceFiles = &self.machine.explain.sources;
        let first = |first: &[u8], second: &[u8]| -> Json {
            Json::from(if first.is_empty() { second } else { first })
        };
        let shown: &Statement = if facts.has_source {
            &facts.source
        } else {
            &facts.real
        };
        Json::Object(vec![
            ("number", Json::from(self.step_count)),
            ("address", Json::from(facts.program_counter)),
            ("file", Json::from(facts.file)),
            ("line", Json::from(facts.line)),
            ("text", first(&facts.source_text, &facts.real_text)),
            ("real", Json::from(facts.real_text.as_slice())),
            ("mnemonic", Json::from(shown.mnemonic.as_slice())),
            ("part", Json::from(facts.part)),
            ("parts", Json::from(facts.part_count)),
            ("pseudo", Json::from(facts.from_pseudo)),
            ("runs", Json::from(facts.execution_count)),
            (
                "statement",
                Json::from(or_empty(&sources.statement(place.0, place.1).0)),
            ),
            (
                "heading",
                Json::from(or_empty(&sources.heading(place.0, place.1).0)),
            ),
            (
                "routine",
                Json::from(or_empty(&sources.routine(place.0, place.1))),
            ),
            ("c", first(&facts.source_c, &facts.real_c)),
            (
                "changed",
                if facts.ends_line {
                    Json::from(facts.line_outcome.as_slice())
                } else {
                    Json::from("")
                },
            ),
            ("real_c", Json::from(facts.real_c.as_slice())),
            ("real_changed", Json::from(facts.real_outcome.as_slice())),
            (
                "reads",
                Json::List(
                    facts
                        .reads
                        .iter()
                        .map(|fact: &crate::explain_views::RegisterFact| {
                            Json::Object(vec![
                                ("register", Json::from(fact.number)),
                                ("value", Json::from(fact.before as u32)),
                            ])
                        })
                        .collect(),
                ),
            ),
            (
                "writes",
                Json::List(
                    facts
                        .writes
                        .iter()
                        .map(|fact: &crate::explain_views::RegisterFact| {
                            Json::Object(vec![
                                ("register", Json::from(fact.number)),
                                ("before", Json::from(fact.before as u32)),
                                ("after", Json::from(fact.after as u32)),
                            ])
                        })
                        .collect(),
                ),
            ),
            ("memory", self.memory_access(facts)),
            (
                "operands",
                Json::List(
                    shown.operands[..shown.count]
                        .iter()
                        .map(|operand: &Operand| self.operand(facts, operand))
                        .collect(),
                ),
            ),
            (
                "syscall",
                Json::from(if facts.is_syscall {
                    facts.syscall_number
                } else {
                    -1
                }),
            ),
            (
                "exception",
                Json::from(if facts.raised_exception {
                    facts.exception_code
                } else {
                    -1
                }),
            ),
            ("delay_slot", Json::from(facts.in_delay_slot)),
            ("jumped", Json::from(facts.transfers)),
            ("bits", bits(&facts.instruction)),
            ("detail", Json::from(recorded.prose.as_slice())),
            (
                "registers",
                Json::List(recorded.registers.iter().copied().map(Json::from).collect()),
            ),
            ("output_length", Json::from(self.output.chars().count())),
        ])
    }

    /// The C variable the source's SYMBOL TABLE names `operand`, or empty.
    fn variable(&self, facts: &StepFacts, operand: &[u8]) -> Vec<u8> {
        or_empty(
            &self
                .machine
                .explain
                .sources
                .variable(facts.file, facts.line, operand),
        )
        .to_vec()
    }

    /// The memory the step read or wrote, or null.
    fn memory_access(&self, facts: &StepFacts) -> Json {
        if !(facts.reads_memory || facts.writes_memory) {
            return Json::Null;
        }
        let operands: &[Operand] = if facts.has_source {
            &facts.source.operands[..facts.source.count]
        } else {
            &[]
        };
        let name: Vec<u8> = operands
            .iter()
            .filter(|operand: &&Operand| {
                matches!(operand.kind, OperandKind::Memory | OperandKind::Label)
            })
            .map(|operand: &Operand| self.variable(facts, &operand.text))
            .find(|name: &Vec<u8>| !name.is_empty())
            .unwrap_or_default();
        Json::Object(vec![
            ("address", Json::from(facts.memory_address)),
            ("width", Json::from(facts.memory_width)),
            ("wrote", Json::from(facts.writes_memory)),
            ("before", Json::from(facts.memory_before as u32)),
            ("after", Json::from(facts.memory_after as u32)),
            ("name", Json::from(name.as_slice())),
        ])
    }

    /// An operand as the source writes it, with its page.
    fn operand(&self, facts: &StepFacts, operand: &Operand) -> Json {
        let is_memory: bool = operand.kind == OperandKind::Memory;
        let name: Vec<u8> = if operand.kind == OperandKind::Number {
            Vec::new()
        } else {
            self.variable(facts, &operand.text)
        };
        Json::Object(vec![
            ("text", Json::from(operand.text.as_slice())),
            ("page", Json::from(operand_page(operand))),
            ("name", Json::from(name.as_slice())),
            (
                "register",
                Json::from(if is_memory || operand.kind == OperandKind::Register {
                    operand.register_number
                } else {
                    -1
                }),
            ),
            (
                "offset",
                Json::from(if is_memory { operand.number } else { 0 }),
            ),
            (
                "address",
                Json::from(match operand.kind {
                    OperandKind::Memory if facts.reads_memory || facts.writes_memory => {
                        facts.memory_address
                    }
                    OperandKind::Label => {
                        self.address_of_label(&String::from_utf8_lossy(&operand.text))
                    }
                    _ => 0,
                }),
            ),
        ])
    }

    // --- what a front end shows -------------------------------------------

    /// Where the program is, and the step being shown.
    fn state(&self) -> Json {
        self.state_stopped_at("")
    }

    /// [`Session::state`], with what stopped a run.
    fn state_stopped_at(&self, stopped_at: &str) -> Json {
        let running: bool = matches!(self.status, Status::Ready | Status::NeedsInput)
            && self.next_instruction().is_some();
        let (file, line): Place = if running { self.next_place() } else { (0, 0) };
        let address: u32 = if running {
            self.machine.registers.program_counter
        } else {
            0
        };
        Json::Object(vec![
            ("status", Json::from(self.status.name())),
            ("exit_status", Json::from(self.exit_status)),
            (
                "next",
                Json::Object(vec![
                    ("address", Json::from(address)),
                    ("file", Json::from(file)),
                    ("line", Json::from(line)),
                ]),
            ),
            (
                "step",
                self.viewed
                    .checked_sub(1)
                    .map_or(Json::Null, |index: usize| self.history[index].clone()),
            ),
            ("viewing", Json::from(self.viewed)),
            ("steps", Json::from(self.history.len())),
            ("output", Json::from(self.output.as_str())),
            ("messages", Json::from(self.messages.as_str())),
            (
                "registers",
                Json::List(
                    self.machine
                        .register_words()
                        .iter()
                        .copied()
                        .map(Json::from)
                        .collect(),
                ),
            ),
            (
                "breakpoints",
                Json::List(
                    self.breakpoints
                        .iter()
                        .map(|&(file, line): &Place| {
                            Json::List(vec![Json::from(file), Json::from(line)])
                        })
                        .collect(),
                ),
            ),
            ("stopped_at", Json::from(stopped_at)),
            (
                "segments",
                Json::List(
                    self.segments()
                        .iter()
                        .map(|(low, high): &(u32, u32)| {
                            Json::List(vec![Json::from(*low), Json::from(*high)])
                        })
                        .collect(),
                ),
            ),
        ])
    }

    /// The source files: each line's text, address, label and C statement.
    fn program(&self) -> Json {
        let mut addresses: HashMap<Place, u32> = HashMap::new();
        for (bottom, segment) in [
            (TEXT_BOTTOM, &self.machine.mem.text),
            (KERNEL_TEXT_BOTTOM, &self.machine.mem.kernel_text),
        ] {
            for (address, assembled) in (bottom..).step_by(WORD as usize).zip(segment) {
                if let Some(assembled) = assembled {
                    let assembled: std::cell::Ref<'_, Instruction> = assembled.borrow();
                    if assembled.source_file != 0 {
                        addresses
                            .entry((
                                i32::from(assembled.source_file),
                                assembled.source_line_number,
                            ))
                            .or_insert(address);
                    }
                }
            }
        }
        let mut files: Vec<Json> = Vec::new();
        for (file, name) in (1..).zip(&self.names) {
            let startup: bool = self.machine.explain.sources.is_startup(file);
            if startup && !self.show_startup {
                continue;
            }
            files.push(Json::Object(vec![
                ("file", Json::from(file)),
                ("name", Json::from(name.as_str())),
                ("startup", Json::from(startup)),
                ("lines", self.source_lines(file, &addresses)),
            ]));
        }
        Json::Object(vec![("files", Json::List(files))])
    }

    /// The lines of `file`, for [`Session::program`].
    fn source_lines(&self, file: i32, addresses: &HashMap<Place, u32>) -> Json {
        let sources: &crate::explain_source::SourceFiles = &self.machine.explain.sources;
        let mut lines: Vec<Json> = Vec::new();
        for line in 1.. {
            let Some(text) = sources.line_text(file, line, usize::MAX) else {
                break;
            };
            let (statement, first_line): (Option<Vec<u8>>, i32) = sources.statement(file, line);
            lines.push(Json::Object(vec![
                ("line", Json::from(line)),
                ("text", Json::from(text.as_slice())),
                (
                    "address",
                    Json::from(addresses.get(&(file, line)).copied().unwrap_or(0)),
                ),
                (
                    "statement",
                    if first_line == line {
                        Json::from(or_empty(&statement))
                    } else {
                        Json::from("")
                    },
                ),
                ("label", Json::from(or_empty(&sources.label(file, line)))),
            ]));
        }
        Json::List(lines)
    }

    /// What the assembler did: its syntax tree, and what it stored where.
    fn assembly(&self) -> Json {
        Json::Object(vec![
            ("tree", Json::from(self.tree.as_str())),
            ("listing", Json::from(self.listing.as_str())),
        ])
    }

    /// The words of one region of memory: `stack`, `data`, `program`, or the
    /// 64 words from an address in hex.  Lowest address first.
    fn memory(&mut self, region: &str) -> Result<Json, String> {
        let rows: Vec<Json> = match region {
            _ if self.status == Status::Empty => Vec::new(),
            "stack" => self.stack_rows(),
            "data" => {
                let start: u32 = DATA_BOTTOM + 0x1_0000;
                let used: u32 = self.machine.current_data_location().saturating_sub(start);
                self.rows(start, used.div_ceil(WORD).min(DATA_ROWS_MAX), &[])
            }
            "program" => self.program_rows(),
            _ => {
                let start: u32 = u32::from_str_radix(region.trim_start_matches("0x"), 16)
                    .map_err(|_: std::num::ParseIntError| format!("no region {region}"))?;
                self.rows(
                    (start & !3).saturating_sub(ROWS_AT_AN_ADDRESS / 2 * WORD),
                    ROWS_AT_AN_ADDRESS,
                    &[],
                )
            }
        };
        Ok(Json::Object(vec![
            ("region", Json::from(region)),
            ("rows", Json::List(rows)),
        ]))
    }

    /// The program's instructions, for [`Session::memory`].
    fn program_rows(&mut self) -> Vec<Json> {
        let addresses: Vec<(u32, i32)> = (TEXT_BOTTOM..)
            .step_by(WORD as usize)
            .zip(&self.machine.mem.text)
            .filter_map(|(address, assembled): (u32, &Option<InstRef>)| {
                let assembled: std::cell::Ref<'_, Instruction> = assembled.as_ref()?.borrow();
                (self.show_startup || !self.is_startup(&assembled))
                    .then_some((address, assembled.encoding))
            })
            .collect();
        addresses
            .into_iter()
            .map(|(address, encoding): (u32, i32)| {
                let text: Vec<u8> = self.machine.instruction_to_string(address);
                Json::Object(vec![
                    ("address", Json::from(address)),
                    ("value", Json::from(encoding as u32)),
                    ("name", Json::from(self.label_at(address))),
                    ("text", Json::from(text.as_slice())),
                ])
            })
            .collect()
    }

    /// The label defined at `address`, or empty.
    fn label_at(&self, address: u32) -> &str {
        self.labels.get(&address).map_or("", String::as_str)
    }

    /// The address of the label `name`, or 0.
    fn address_of_label(&self, name: &str) -> u32 {
        self.label_addresses.get(name).copied().unwrap_or(0)
    }

    /// The memory the program has: each part's bottom, and the end of it.
    fn segments(&self) -> Vec<(u32, u32)> {
        if self.status == Status::Empty {
            return Vec::new();
        }
        let memory: &crate::memory::Memory = &self.machine.mem;
        vec![
            (TEXT_BOTTOM, memory.text_top),
            (DATA_BOTTOM, memory.data_top),
            // Its last byte, the largest int32_t, is nearly always a number.
            (memory.stack_bottom, STACK_TOP - WORD),
            // The exception handler starts here.  Nothing is under it, and its
            // bottom, the least int32_t, is nearly always a number too.
            (KERNEL_TEXT_BOTTOM + 0x180, memory.kernel_text_top),
            (KERNEL_DATA_BOTTOM, memory.kernel_data_top),
        ]
    }

    /// `value` if it lies in the program's memory, so that it is a link; or 0.
    fn as_address(&self, value: i64) -> u32 {
        u32::try_from(value)
            .ok()
            .filter(|value: &u32| {
                self.segments()
                    .iter()
                    .any(|(low, high): &(u32, u32)| (*low..*high).contains(value))
            })
            .unwrap_or(0)
    }

    /// Where a front end shows the address `typed`, which is in hex: the
    /// region, the word it is in, and its instruction's line, if one is shown.
    fn locate(&mut self, typed: &str) -> Result<Json, String> {
        let exact: u32 = u32::from_str_radix(typed.trim_start_matches("0x"), 16)
            .map_err(|_: std::num::ParseIntError| format!("no address {typed}"))?;
        let address: u32 = exact & !3;
        let instruction: Place = match self.instruction_at(address) {
            Some(found) if self.status != Status::Empty => {
                let found: std::cell::Ref<'_, Instruction> = found.borrow();
                if found.source_file != 0 && (self.show_startup || !self.is_startup(&found)) {
                    (i32::from(found.source_file), found.source_line_number)
                } else {
                    (0, 0)
                }
            }
            _ => (0, 0),
        };
        // No instruction: the line that defines a label of data.
        let (file, line): Place = match self.label_places.get(&exact) {
            Some(&place)
                if instruction.0 == 0
                    && self.status != Status::Empty
                    && (self.show_startup || !self.machine.explain.sources.is_startup(place.0)) =>
            {
                place
            }
            _ => instruction,
        };
        let whole: String = format!("{address:08x}");
        let mut shown: (&str, Json) = ("an address", Json::Null);
        for region in ["stack", "data", "program", &whole] {
            let rows: Json = self.memory(region)?;
            let found: Option<&Json> = rows
                .member("rows")
                .items()
                .iter()
                .find(|row: &&Json| row.member("address").number() == i64::from(address));
            if let Some(row) = found {
                let is_named: bool = region != whole;
                shown = (if is_named { region } else { "an address" }, row.clone());
                break;
            }
        }
        let (region, row): (&str, Json) = shown;
        Ok(Json::Object(vec![
            ("address", Json::from(address)),
            ("region", Json::from(region)),
            ("value", Json::Number(row.member("value").number())),
            ("name", Json::from(row.member("name").text())),
            ("text", Json::from(row.member("text").text())),
            ("file", Json::from(file)),
            ("line", Json::from(line)),
        ]))
    }

    /// The registers and addresses in `text`, for a front end to make links of.
    /// `kind` says what the text is: `step` for the shown step's C and what it
    /// changed, `program` for instructions, the syntax tree and the listing,
    /// `message` for what the simulator said.
    fn links(&self, kind: &str, text: &str) -> Result<Json, String> {
        if !matches!(kind, "step" | "program" | "message") {
            return Err(format!("no kind {kind}"));
        }
        let mut pieces: Vec<Json> = Vec::new();
        let mut plain: usize = 0;
        let mut at: usize = 0;
        while at < text.len() {
            let rest: &str = &text[at..];
            let run: usize = word_length(rest);
            let is_unwritten: bool = kind == "step"
                && rest
                    .strip_prefix(UNWRITTEN)
                    .is_some_and(|after: &str| word_length(after) == 0);
            // A full stop ends a sentence, not a name.
            let word: &str = if is_unwritten {
                UNWRITTEN
            } else {
                rest[..run].trim_end_matches('.')
            };
            let (number, address): Link = if is_unwritten {
                (-1, self.unwritten_address(&rest[UNWRITTEN.len()..]))
            } else {
                self.classify(kind, &text[..at], word)
            };
            if number >= 0 || address != 0 {
                if plain < at {
                    pieces.push(piece(&text[plain..at], NO_LINK));
                }
                pieces.push(piece(word, (number, address)));
                plain = at + word.len();
            }
            at += if word.is_empty() {
                rest.chars().next().map_or(1, char::len_utf8)
            } else {
                word.len()
            };
        }
        if plain < text.len() {
            pieces.push(piece(&text[plain..], NO_LINK));
        }
        Ok(Json::Object(vec![("pieces", Json::List(pieces))]))
    }

    /// The register and the address that `word`, which follows `before`, is.
    fn classify(&self, kind: &str, before: &str, word: &str) -> Link {
        let is_step: bool = kind == "step";
        if word.is_empty() {
            return NO_LINK;
        } else if let Some(name) = word.strip_prefix('$') {
            return (register_written(name), 0);
        } else if let Some(digits) = word.strip_prefix("0x").filter(|rest| !rest.is_empty()) {
            // In the listing an instruction's encoding is after a tab, or alone
            // on a line; it may look like an address.
            let is_encoding: bool = kind == "program"
                && (before.ends_with('\t') || before == "  " || before.ends_with("\n  "));
            return if is_encoding {
                NO_LINK
            } else {
                (-1, self.address_written(digits, 16))
            };
        } else if word.starts_with(|c: char| c.is_ascii_digit()) {
            return if is_step && !before.ends_with('-') {
                (-1, self.address_written(word, 10))
            } else if kind == "message" && word.len() == 8 {
                (-1, self.address_written(word, 16))
            } else {
                NO_LINK
            };
        } else if kind == "message" {
            return NO_LINK; // a name there may be an English word
        } else if is_step {
            let variable: Link = self.variable_named(word);
            if variable != NO_LINK {
                return variable;
            }
            // "at" is an English word more often than it is $at.
            let number: i32 = if word == "at" {
                -1
            } else {
                register_named(word)
            };
            if number >= 0 {
                return (number, 0);
            }
        } else {
            // Only a label can be named in a program's text.
        }
        (-1, self.address_of_label(word))
    }

    /// The address `digits` write in `base`; 0 when it is not the program's.
    fn address_written(&self, digits: &str, base: u32) -> u32 {
        let longest: usize = if base == 10 { 10 } else { 8 };
        if digits.len() > longest || !digits.chars().all(|c: char| c.is_digit(base)) {
            return 0;
        }
        i64::from_str_radix(digits, base).map_or(0, |value: i64| self.as_address(value))
    }

    /// The step being shown, or [`Json::Null`].
    fn shown_step(&self) -> &Json {
        self.viewed
            .checked_sub(1)
            .map_or(&Json::Null, |index: usize| &self.history[index])
    }

    /// What "an address", followed by `after`, stands for in what the shown step
    /// changed.
    fn unwritten_address(&self, after: &str) -> u32 {
        let step: &Json = self.shown_step();
        let when: &str = if after.starts_with(" -> ") {
            "before"
        } else {
            "after"
        };
        let memory: &Json = step.member("memory");
        match step.member("writes").items() {
            _ if *memory.member("wrote") == Json::Bool(true) => {
                self.as_address(memory.member(when).number())
            }
            [write] => self.as_address(write.member(when).number()),
            _ => 0,
        }
    }

    /// The register or address of the shown step's operand of that C name.
    fn variable_named(&self, name: &str) -> Link {
        self.shown_step()
            .member("operands")
            .items()
            .iter()
            .filter(|operand: &&Json| operand.member("name").text() == name)
            .map(|operand: &Json| {
                if operand.member("page").text().starts_with("reg:") {
                    let number: i64 = operand.member("register").number();
                    (i32::try_from(number).unwrap_or(-1), 0)
                } else {
                    let address: i64 = operand.member("address").number();
                    (-1, u32::try_from(address).unwrap_or(0))
                }
            })
            .find(|link: &Link| *link != NO_LINK)
            .unwrap_or(NO_LINK)
    }

    /// `count` words from `start`, each named by the label defined there, or
    /// by `names`, which gives an address's name.
    fn rows(&self, start: u32, count: u32, names: &[(u32, Vec<u8>)]) -> Vec<Json> {
        (0..count)
            .map_while(|index: u32| start.checked_add(index * WORD))
            .map(|address: u32| {
                let named: Option<&(u32, Vec<u8>)> = names
                    .iter()
                    .find(|(at, _): &&(u32, Vec<u8>)| *at == address);
                Json::Object(vec![
                    ("address", Json::from(address)),
                    (
                        "value",
                        Json::from(self.machine.explain_peek(address, WORD as i32) as u32),
                    ),
                    (
                        "name",
                        match named {
                            Some((_, name)) => Json::from(name.as_slice()),
                            None => Json::from(self.label_at(address)),
                        },
                    ),
                    ("text", Json::from("")),
                ])
            })
            .collect()
    }

    /// The stack: a little below `$sp`, up to the program's arguments.
    fn stack_rows(&self) -> Vec<Json> {
        let registers: &[i32; 32] = &self.machine.registers.general_purpose_registers;
        let stack: u32 = registers[STACK_POINTER_REGISTER] as u32 & !3;
        let frame: u32 = registers[FRAME_POINTER_REGISTER] as u32;
        let bottom: u32 = self.machine.mem.stack_bottom;
        if !(bottom..STACK_TOP).contains(&stack) {
            return Vec::new();
        }
        let start: u32 = (stack - 4 * WORD).max(bottom);
        let count: u32 = ((STACK_TOP - start) / WORD).min(STACK_ROWS_MAX);
        let (file, line): Place = self.next_place();
        let names: Vec<(u32, Vec<u8>)> = (0..count)
            .filter_map(|index: u32| {
                let address: u32 = start + index * WORD;
                [(frame, "$fp"), (stack, "$sp")].into_iter().find_map(
                    |(base, register): (u32, &str)| {
                        let offset: i32 = address.wrapping_sub(base) as i32;
                        let operand: String = format!("{offset}({register})");
                        self.machine
                            .explain
                            .sources
                            .variable(file, line, operand.as_bytes())
                            .map(|name: crate::explain_source::Name| (address, name.to_vec()))
                    },
                )
            })
            .collect();
        self.rows(start, count, &names)
    }

    // --- commands ---------------------------------------------------------

    /// Do one command: a word and its arguments, separated by tabs.
    ///
    /// `open` takes the files, then `--`, then the program's arguments;
    /// `input` adds the newline.  The others are `set NAME VALUE`,
    /// `run STEPS`, `run_to FILE LINE`, `break FILE LINE`, `memory REGION`,
    /// `locate ADDRESS`, `links KIND TEXT`,
    /// and `restart`, `step`, `statement`, `back`, `forward`, `latest`,
    /// `end_input`, `program`, `assembly`, `state` and `settings`.
    ///
    /// # Errors
    ///
    /// There is no such command, or an argument is wrong.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::session::Session;
    ///
    /// let mut session: Session = Session::new().expect("temporary files");
    /// let rows: String = session.command("memory\tstack").expect("a region").to_string();
    /// assert_eq!(rows, r#"{"region":"stack","rows":[]}"#);
    /// assert!(session.command("jump").is_err());
    /// ```
    pub fn command(&mut self, line: &str) -> Result<Json, String> {
        let words: Vec<&str> = line.split('\t').collect();
        Ok(match words.as_slice() {
            ["set", name, value] => return self.set(name, value),
            ["open", words @ ..] => {
                let split: usize = words
                    .iter()
                    .position(|word: &&str| *word == "--")
                    .unwrap_or(words.len());
                self.open(&words[..split], words.get(split + 1..).unwrap_or(&[]))
            }
            ["run", steps] => self.run(number_argument(steps)?),
            ["run_to", file, at] => {
                let place: Place = (number_argument(file)?, number_argument(at)?);
                let stopped_at: &str =
                    self.run_until(RUN_LIMIT, |session: &Session| session.starts_line(place));
                self.state_stopped_at(stopped_at)
            }
            ["break", file, at] => {
                self.toggle_breakpoint((number_argument(file)?, number_argument(at)?))
            }
            ["input", text @ ..] => self.give_input(format!("{}\n", text.join("\t")).as_bytes()),
            ["memory", region] => return self.memory(region),
            ["locate", address] => return self.locate(address),
            ["links", kind, text @ ..] if !text.is_empty() => {
                return self.links(kind, &text.join("\t"))
            }
            ["restart"] => self.restart(),
            ["step"] => self.step(),
            ["statement"] => self.statement(),
            ["back"] => {
                let first: usize = self.history.len().min(1);
                self.viewed = self.viewed.saturating_sub(1).max(first);
                self.state()
            }
            ["forward"] => {
                self.viewed = (self.viewed + 1).min(self.history.len());
                self.state()
            }
            ["latest"] => {
                self.viewed = self.history.len();
                self.state()
            }
            ["end_input"] => self.end_input(),
            ["program"] => self.program(),
            ["assembly"] => self.assembly(),
            ["state"] => self.state(),
            ["settings"] => self.settings(),
            _ => return Err(format!("no command {line}")),
        })
    }
}
