//! The command line and the interactive REPL (`spim.c`).
//!
//! `spimulator-rust -f prog.s` assembles `prog.s` (after the exception
//! handler) and runs it from `__start`.  With no file, it reads commands
//! from its input: `load "prog.s"`, `run`, `step 3`, `print $t0`, ...
//! (`help` lists them).  The flags and messages are the C engine's.
//!
//! Only [`main`] is public, and it reads the process's arguments, input
//! and environment and ends the process, so this module has no runnable
//! example; its helpers have unit tests.  A session looks like this:
//!
//! ```text
//! $ spimulator-rust
//! Loaded: <embedded exceptions.s>
//! breakpoint 0x00400000
//! list
//! Breakpoint at 0x00400000
//! print $t0
//! Reg 8 = 0x00000000 (0)
//! exit
//! ```

use std::io::Write;

use crate::explain::{Encoding, Practice};
use crate::machine::{catch_run_error, error, error_bytes, install_panic_hook};
use crate::machine::{Machine, Options};
use crate::memory::{DATA_BOTTOM, KERNEL_TEXT_BOTTOM, TEXT_BOTTOM};
use crate::opcodes::{
    TOKEN_EOF, TOKEN_FLOATING_POINT_REGISTER, TOKEN_IDENTIFIER, TOKEN_INTEGER, TOKEN_NEWLINE,
    TOKEN_REGISTER, TOKEN_STRING,
};
use crate::registers::Registers;
use crate::spim_utils::{os_path, ExceptionHandler};

/// The usage message printed after an unknown flag.
const USAGE: &str =
    "Usage: spimulator [option ...] [-file] file [-file file ...] [program arguments]
\t-asm, -a\t\tExtended machine (pseudo-ops, no delayed branches and loads) (default)
\t-bare, -b\t\tBare machine (no pseudo-ops, delayed branches and loads)
\t-delayed_branches, -db\tExecute delayed branches
\t-delayed_loads, -dl\tExecute delayed loads
\t-pseudo, -p\t\tAccept pseudo-instructions (default)
\t-nopseudo, -np\t\tDo not accept pseudo-instructions
\t-exception, -e\t\tLoad the exception handler (default); also -trap, -t
\t-noexception, -ne\tDo not load the exception handler; also -notrap, -nt
\t-exception_file <file>, -ef <file>
\t\t\t\tLoad <file> as the exception handler; also -trap_file, -tf
\t-quiet, -q\t\tDo not print warnings
\t-noquiet, -nq\t\tPrint warnings (default)
\t-explain [N], -x [N]\tNarrate every instruction (teaching mode).
\t\t\t\tLevel N selects the view: 1 = each instruction beside
\t\t\t\tits C (default when N omitted), 2 = what each
\t\t\t\tinstruction read and wrote, 3 = the machine's rules
\t\t\t\tand the bit-field box, 4 = level 3 with the decoder
\t\t\t\twalkthrough.  Also accepts -explain=N.
\t-encoding[=box|decode|off]
\t\t\t\tShow (or with off, hide) the instruction's encoding
\t\t\t\tafter each step; implies at least -explain=2
\t-explain-only=LABELS\tNarrate only the routines named (comma-separated);
\t\t\t\tsummarize the rest in one line each
\t-practice[=unmarked]\tIn place of the narration, show the registers after
\t\t\t\teach step as a debugger does, with the changes
\t\t\t\tmarked (or with unmarked, not marked)
\t-noexplain, -nx\t\tDisable teaching mode (default)
\t-mapped_io, -mio\tEnable memory-mapped IO
\t-nomapped_io, -nmio\tDo not enable memory-mapped IO (default)
\t-stext, -st <size>\tInitial text segment size, in bytes
\t-sdata, -sd <size>\tInitial data segment size, in bytes
\t-sstack, -ss <size>\tInitial stack segment size, in bytes
\t-sktext, -skt <size>\tInitial kernel text segment size, in bytes
\t-skdata, -skd <size>\tInitial kernel data segment size, in bytes
\t-ldata, -ld <size>\tData segment size limit, in bytes
\t-lstack, -ls <size>\tStack segment size limit, in bytes
\t-lkdata, -lkd <size>\tKernel data segment size limit, in bytes
\t-file <file>, -f <file>\tAssembly code file; repeat to load several into one
\t\t\t\tsymbol table (forward references resolve across files).
\t\t\t\tA bare argument is loaded as a file too; the arguments
\t\t\t\tafter the last file are the program's arguments.
\t-assemble\t\tWrite assembled code to <file>.out
\t-listing <file>\t\tWrite assemble-time event trace to <file> (use - for stderr)
\t-print-ast\t\tParse to AST, print it to stderr, and exit without emitting any code
\t-print-ast-json\t\tParse to AST, dump JSON to stdout (for tooling), and exit
\t-show-expansion\t\tParse to AST, print just the pseudo-op wrappers + their expansion, and exit
\t-dump\t\t\tWrite user data and text segments into files
\t-full_dump\t\tWrite user and kernel data and text into files.
";

/// The run never stops for a step count (`DEFAULT_RUN_STEPS`).
const DEFAULT_RUN_STEPS: i32 = i32::MAX;

/// The REPL's commands (`UNKNOWN_CMD`, ...).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Command {
    /// A word that is no command.
    Unknown,
    /// `exit`, `quit`: leave the simulator.
    Exit,
    /// `read "FILE"`, `load "FILE"`: assemble a file into memory.
    Read,
    /// `run [ADDR]`: start the program.
    Run,
    /// `step [N]`: run N instructions, printing each.
    Step,
    /// `print ...`: show a register, a memory word or a label.
    Print,
    /// `print_symbols`: list the labels.
    PrintSymbols,
    /// `print_all_regs [hex]`: the register dump.
    PrintAllRegisters,
    /// `reinitialize`: clear the memory and registers.
    Reinitialize,
    /// A line that starts with `.`: assemble the rest of it.
    Asm,
    /// A blank line: repeat the previous command.
    Redo,
    /// Nothing to repeat (the state before the first command).
    Nop,
    /// `help`, `?`: list the commands.
    Help,
    /// `explain [N]`: set the teaching mode's level.
    Explain,
    /// `more`: show the step just narrated one view deeper.
    More,
    /// `watch [NAME]`: narrate only the steps that touch a register or a
    /// C variable.
    Watch,
    /// `continue`: go on after a breakpoint.
    Continue,
    /// `breakpoint ADDR`: set a breakpoint.
    SetBreakpoint,
    /// `delete ADDR`: remove a breakpoint.
    DeleteBreakpoint,
    /// `list`: list the breakpoints.
    ListBreakpoints,
    /// `dumpnative ["FILE"]`: write the code in host byte order.
    DumpNative,
    /// `dump ["FILE"]`: write the code in network byte order.
    Dump,
    /// `disasm`: list the user text segment.
    Disassembly,
    /// `args ...`: set the next run's arguments.
    Arguments,
}

/// The engine: the machine plus the settings and REPL state of `spim.c`.
struct Engine {
    /// The simulated machine.
    machine: Machine,
    /// Load an exception handler (`-exception`/`-noexception`).
    load_exception_handler: bool,
    /// Which handler (`-exception_file`), if any.
    exception_file: Option<ExceptionHandler>,
    /// The program's arguments; the first is its name.
    program_argv: Vec<Vec<u8>>,
    /// The REPL's last command, for a blank line to repeat.
    previous_command: Command,
    /// The last `print` operand's token kind.
    previous_token: i32,
    /// The last `run` address.
    run_address: u32,
    /// The last `step` count.
    step_count: i32,
    /// The last `print` location.
    print_location: i32,
    /// The last breakpoint address.
    breakpoint_address: u32,
}

/// The process environment as `NAME=value` strings, in order.
///
/// It reads the environment of the process, so it has no test.
pub(crate) fn environment() -> Vec<Vec<u8>> {
    use std::os::unix::ffi::OsStrExt;
    let mut variables: Vec<Vec<u8>> = Vec::new();
    for (name, value) in std::env::vars_os() {
        let mut entry: Vec<u8> = name.as_bytes().to_vec();
        entry.push(b'=');
        entry.extend_from_slice(value.as_bytes());
        variables.push(entry);
    }
    variables
}

/// True if `s1` is a prefix of `s2` at least `min_match` long
/// (`string_prefix`): `pr` is `print`, `p` is not `print_symbols`.
///
/// ```text
/// string_prefix(b"pr", "print", 1)                    true
/// string_prefix(b"p", "print_symbols", 7)             false (too short)
/// string_prefix(b"print_sym", "print_symbols", 7)     true
/// string_prefix(b"prx", "print", 1)                   false (not a prefix)
/// ```
fn string_prefix(s1: &[u8], s2: &str, min_match: usize) -> bool {
    s1.len() >= min_match && s2.as_bytes().starts_with(s1)
}

/// The C library's message for an error number (`strerror`).
///
/// ```text
/// error number 2 (ENOENT)    "No such file or directory"
/// ```
fn os_error_text(error: &std::io::Error) -> String {
    let text: String = error.to_string();
    // Rust appends " (os error N)" to the C library's message.
    match text.rfind(" (os error ") {
        Some(position) => text[..position].to_string(),
        None => text,
    }
}

impl Engine {
    /// An engine as `spim.c` starts: a new machine, the built-in
    /// exception handler chosen, no program arguments, and no previous
    /// command.
    fn new() -> Engine {
        Engine {
            machine: Machine::new(),
            load_exception_handler: true,
            exception_file: Some(ExceptionHandler::Embedded),
            program_argv: Vec::new(),
            previous_command: Command::Nop,
            previous_token: 0,
            run_address: 0,
            step_count: 0,
            print_location: 0,
            breakpoint_address: 0,
        }
    }

    /// The exception handler to load, if any: none after
    /// `-noexception`, else the built-in one or the `-exception_file`.
    fn handler(&self) -> Option<ExceptionHandler> {
        if self.load_exception_handler {
            self.exception_file.clone()
        } else {
            None
        }
    }

    /// Set the machine up (`initialize_world`) with the chosen exception
    /// handler, saying which was loaded unless `-quiet`.
    fn initialize_world(&mut self) {
        let handler: Option<ExceptionHandler> = self.handler();
        let quiet: bool = self.machine.options.quiet;
        self.machine.initialize_world(handler.as_ref(), !quiet);
    }

    /// Build the program's stack from its arguments and the process's
    /// environment.
    fn initialize_run_stack(&mut self) {
        let argv: Vec<Vec<u8>> = self.program_argv.clone();
        self.machine.initialize_run_stack(&argv, &environment());
    }

    /// Flush the listing trace, then exit the process with `status`.
    fn exit(&mut self, status: i32) -> ! {
        if let Some(listing) = self.machine.listing.as_mut() {
            let _ = listing.flush();
        }
        std::process::exit(status)
    }

    /// Run `body` before there is a top level to return to (while the
    /// world is set up and the `-f` files load): a run-time error there
    /// ends the engine with status 1, after its message.
    fn before_top_level<T>(&mut self, body: impl FnOnce(&mut Engine) -> T) -> T {
        match catch_run_error(|| body(self)) {
            Some(value) => value,
            None => self.exit(1),
        }
    }

    /// Take the next token; at the end of input, exit the process with
    /// status 0 (`read_token`).
    fn read_token(&mut self) -> i32 {
        let token: i32 = self.machine.advance();
        if token == TOKEN_EOF {
            self.exit(0);
        }
        token
    }

    /// Skip the rest of the command line, its newline included
    /// (`flush_to_newline`).
    fn flush_to_newline(&mut self) {
        while self.read_token() != TOKEN_NEWLINE {}
    }

    /// An optional integer operand, 0 if none (`get_optional_integer`).
    /// The rest of the line is consumed.
    ///
    /// ```text
    /// "5\n"      5
    /// "\n"       0
    /// "main\n"   0
    /// ```
    fn get_optional_integer(&mut self) -> i32 {
        let token: i32 = self.read_token();
        if token == TOKEN_INTEGER {
            let value: i32 = self.machine.scanner.scan_value.int();
            self.flush_to_newline();
            value
        } else if token == TOKEN_NEWLINE {
            0
        } else {
            self.flush_to_newline();
            0
        }
    }

    /// Read a command word (`read_assembly_command`).  A command may be
    /// shortened to a prefix that is long enough to tell it from the
    /// others.
    ///
    /// ```text
    /// "s"         Command::Step
    /// "pr"        Command::Print
    /// "print_s"   Command::PrintSymbols
    /// "re"        Command::Read
    /// "?"         Command::Help
    /// ". nop"     Command::Asm
    /// "\n"        Command::Redo
    /// "frob"      Command::Unknown
    /// ```
    fn read_assembly_command(&mut self) -> Command {
        let token: i32 = self.read_token();
        if token == TOKEN_NEWLINE {
            return Command::Redo;
        }
        if token != TOKEN_IDENTIFIER {
            return Command::Unknown;
        }
        let word: Vec<u8> = self.machine.scanner.scan_value.text();
        let table: [(&str, usize, Command); 22] = [
            ("explain", 3, Command::Explain),
            ("more", 1, Command::More),
            ("watch", 1, Command::Watch),
            ("exit", 2, Command::Exit),
            ("quit", 2, Command::Exit),
            ("print", 1, Command::Print),
            ("print_symbols", 7, Command::PrintSymbols),
            ("print_all_regs", 7, Command::PrintAllRegisters),
            ("run", 2, Command::Run),
            ("args", 2, Command::Arguments),
            ("read", 2, Command::Read),
            ("load", 2, Command::Read),
            ("reinitialize", 6, Command::Reinitialize),
            ("step", 1, Command::Step),
            ("help", 1, Command::Help),
            ("continue", 1, Command::Continue),
            ("breakpoint", 2, Command::SetBreakpoint),
            ("delete", 1, Command::DeleteBreakpoint),
            ("list", 2, Command::ListBreakpoints),
            ("dumpnative", 5, Command::DumpNative),
            ("dump", 4, Command::Dump),
            ("disasm", 3, Command::Disassembly),
        ];
        for (name, min_match, command) in table {
            if string_prefix(&word, name, min_match) {
                return command;
            }
        }
        match word.first() {
            Some(b'?') => Command::Help,
            Some(b'.') => Command::Asm,
            _ => Command::Unknown,
        }
    }

    /// Run the program at `address` for `steps` instructions; report a
    /// breakpoint on stderr.
    fn run_and_report(
        &mut self,
        address: u32,
        steps: i32,
        display: bool,
        continue_breakpoint: bool,
    ) {
        let (breakpoint, _): (bool, bool) =
            self.machine
                .run_program(address, steps, display, continue_breakpoint);
        if breakpoint {
            error(&format!(
                "Breakpoint encountered at 0x{:08x}\n",
                self.machine.registers.program_counter
            ));
        }
    }

    /// Execute one REPL command; with `redo`, repeat the previous one.
    /// Returns true if the command was a blank line, asking for a repeat
    /// (`parse_spim_command`).
    ///
    /// A command's output goes to stderr, and `exit` or the end of input
    /// ends the process.
    ///
    /// # Panics
    ///
    /// Unwinds with `run_error` when the command's work does (a run that
    /// reaches a non-instruction, for example); [`Engine::top_level`]
    /// catches it.
    fn parse_spim_command(&mut self, redo: bool) -> bool {
        let command: Command = if redo {
            self.previous_command
        } else {
            self.read_assembly_command()
        };
        match command {
            Command::Exit => self.exit(0),
            Command::Read => {
                let token: i32 = if redo {
                    self.previous_token
                } else {
                    self.read_token()
                };
                if !redo {
                    self.flush_to_newline();
                }
                if token == TOKEN_STRING {
                    let name: Vec<u8> = self.machine.scanner.scan_value.text();
                    let _ = self.machine.read_assembly_file(&name);
                    self.machine.scanner.pop_source();
                } else {
                    error("Must supply a filename to read\n");
                }
                self.previous_command = Command::Read;
            }
            Command::Run => {
                if !redo {
                    self.run_address = self.get_optional_integer() as u32;
                }
                if self.run_address == 0 {
                    self.run_address = self.machine.starting_address();
                }
                self.initialize_run_stack();
                if self.run_address != 0 {
                    if let Some(undefined) = self.machine.undefined_symbol_string() {
                        error("The following symbols are undefined:\n");
                        error(&undefined);
                        error("\n");
                    }
                    self.run_and_report(self.run_address, DEFAULT_RUN_STEPS, false, false);
                }
                self.previous_command = Command::Run;
            }
            Command::Continue => {
                if self.machine.registers.program_counter != 0 {
                    let program_counter: u32 = self.machine.registers.program_counter;
                    self.run_and_report(program_counter, DEFAULT_RUN_STEPS, false, true);
                }
                self.previous_command = Command::Continue;
            }
            Command::Step => {
                if !redo {
                    self.step_count = self.get_optional_integer();
                }
                let address: u32 = if self.machine.registers.program_counter == 0 {
                    self.machine.starting_address()
                } else {
                    self.machine.registers.program_counter
                };
                if self.step_count == 0 {
                    self.step_count = 1;
                }
                if address != 0 {
                    self.run_and_report(address, self.step_count, true, true);
                }
                self.previous_command = Command::Step;
            }
            Command::Print => self.print_command(redo),
            Command::PrintSymbols => {
                self.machine.print_symbols();
                if !redo {
                    self.flush_to_newline();
                }
                self.previous_command = Command::Nop;
            }
            Command::PrintAllRegisters => {
                let token: i32 = if redo {
                    self.previous_token
                } else {
                    self.read_token()
                };
                let hex: bool =
                    token == TOKEN_IDENTIFIER && self.machine.scanner.scan_value.text() == b"hex";
                let mut text: Vec<u8> = Vec::new();
                self.machine.format_registers(&mut text, hex, hex);
                text.push(b'\n');
                error_bytes(&text);
                if !redo && token != TOKEN_NEWLINE {
                    self.flush_to_newline();
                }
                self.previous_command = Command::Nop;
            }
            Command::Reinitialize => {
                self.flush_to_newline();
                self.initialize_world();
                self.initialize_run_stack();
                self.machine.write_startup_message();
                // Suggestions name addresses of the program just dropped.
                self.machine.explain.suggestions.clear();
                self.previous_command = Command::Nop;
            }
            Command::Asm => {
                let _ = self.machine.parse_file();
                self.previous_command = Command::Asm;
            }
            Command::Redo => return true,
            Command::Nop => self.previous_command = Command::Nop,
            Command::Arguments => self.arguments_command(),
            Command::Help => {
                if !redo {
                    self.flush_to_newline();
                }
                error(HELP);
                self.previous_command = Command::Help;
            }
            Command::SetBreakpoint | Command::DeleteBreakpoint => {
                let token: i32 = if redo {
                    self.previous_token
                } else {
                    self.read_token()
                };
                if !redo && token != TOKEN_NEWLINE {
                    self.flush_to_newline();
                }
                if token == TOKEN_INTEGER {
                    self.breakpoint_address = if redo {
                        self.breakpoint_address.wrapping_add(4)
                    } else {
                        self.machine.scanner.scan_value.int() as u32
                    };
                } else if token == TOKEN_IDENTIFIER {
                    self.breakpoint_address = if redo {
                        self.breakpoint_address.wrapping_add(4)
                    } else {
                        let name: String = self.machine.scanner.scan_value.name();
                        self.machine.find_symbol_address(&name)
                    };
                } else {
                    error("Must supply an address for breakpoint\n");
                    return false;
                }
                if command == Command::SetBreakpoint {
                    self.machine.add_breakpoint(self.breakpoint_address);
                } else {
                    self.machine.delete_breakpoint(self.breakpoint_address);
                }
                self.previous_command = command;
            }
            Command::ListBreakpoints => {
                if !redo {
                    self.flush_to_newline();
                }
                self.machine.list_breakpoints();
                self.previous_command = Command::ListBreakpoints;
            }
            Command::Dump | Command::DumpNative => self.dump_command(command, redo),
            Command::Explain => {
                let token: i32 = self.read_token();
                let value: i32 = self.machine.scanner.scan_value.int();
                if token == TOKEN_INTEGER && (0..=4).contains(&value) {
                    self.machine.explain_set_level(value);
                    self.flush_to_newline();
                } else if token == TOKEN_NEWLINE {
                    let level: i32 = self.machine.explain.level;
                    self.machine.explain_set_level(level);
                } else {
                    error("explain takes a level from 0 to 4\n");
                    self.flush_to_newline();
                }
                self.previous_command = Command::Nop;
            }
            Command::More => {
                self.flush_to_newline();
                self.machine.explain_more();
                self.previous_command = Command::Nop;
            }
            Command::Watch => {
                match self.read_token() {
                    TOKEN_REGISTER => {
                        let register: i32 = self.machine.scanner.scan_value.int();
                        self.machine.explain_watch(register, None);
                        self.flush_to_newline();
                    }
                    TOKEN_IDENTIFIER => {
                        let name: Vec<u8> = self.machine.scanner.scan_value.text();
                        self.machine.explain_watch(-1, Some(&name));
                        self.flush_to_newline();
                    }
                    TOKEN_NEWLINE => self.machine.explain_watch(-1, None),
                    _ => {
                        error("watch takes a register ($t0) or a C variable\n");
                        self.flush_to_newline();
                    }
                }
                self.previous_command = Command::Nop;
            }
            Command::Disassembly => {
                self.machine.print_text_listing();
                if !redo {
                    self.flush_to_newline();
                }
                self.previous_command = Command::Nop;
            }
            Command::Unknown => {
                while self.read_token() != TOKEN_NEWLINE {}
                error("Unknown spim command\n");
            }
        }
        false
    }

    /// `print $N`, `print $fN`, `print ADDR`, `print N($reg)`,
    /// `print LABEL`, `print $pc`...
    ///
    /// The value goes to stderr.  With `redo`, the previous operand is
    /// printed again (for a memory address, the word after it).
    fn print_command(&mut self, redo: bool) {
        let token: i32 = if redo {
            self.previous_token
        } else {
            self.read_token()
        };
        let mut consumed_newline: bool = false;
        if token == TOKEN_REGISTER {
            self.print_location = if redo {
                self.print_location.wrapping_add(1)
            } else {
                self.machine.scanner.scan_value.int()
            };
            self.print_register(self.print_location);
        } else if token == TOKEN_FLOATING_POINT_REGISTER {
            self.print_location = if redo {
                self.print_location.wrapping_add(2)
            } else {
                self.machine.scanner.scan_value.int()
            };
            self.print_floating_point_register(self.print_location);
        } else if token == TOKEN_INTEGER {
            if redo {
                self.print_location = self.print_location.wrapping_add(4);
                self.machine.print_memory(self.print_location as u32);
            } else {
                let value: i32 = self.machine.scanner.scan_value.int();
                let next: i32 = self.read_token();
                if next == i32::from(b'(') {
                    let register_token: i32 = self.read_token();
                    let register_number: i32 = if register_token == TOKEN_REGISTER {
                        self.machine.scanner.scan_value.int()
                    } else {
                        -1
                    };
                    let close: i32 = if register_token == TOKEN_REGISTER {
                        self.read_token()
                    } else {
                        0
                    };
                    if register_token == TOKEN_NEWLINE || close == TOKEN_NEWLINE {
                        consumed_newline = true;
                    }
                    if register_number < 0 || close != i32::from(b')') {
                        error("expected $reg) after '(' in print N($reg) form\n");
                    } else {
                        self.print_location = self.machine.registers.general_purpose_registers
                            [(register_number & 31) as usize]
                            .wrapping_add(value);
                        self.machine.print_memory(self.print_location as u32);
                    }
                } else {
                    self.print_location = value;
                    self.machine.print_memory(value as u32);
                    if next == TOKEN_NEWLINE {
                        consumed_newline = true;
                    }
                }
            }
        } else if token == TOKEN_IDENTIFIER {
            let name: Vec<u8> = self.machine.scanner.scan_value.text();
            if !self.print_register_from_string(&name) {
                if redo {
                    self.print_location = self.print_location.wrapping_add(4);
                } else {
                    let label: String = String::from_utf8_lossy(&name).into_owned();
                    self.print_location = self.machine.find_symbol_address(&label) as i32;
                }
                if self.print_location != 0 {
                    self.machine.print_memory(self.print_location as u32);
                } else {
                    let mut message: Vec<u8> = b"Unknown label: ".to_vec();
                    message.extend_from_slice(&name);
                    message.push(b'\n');
                    error_bytes(&message);
                }
            }
        } else {
            error("Print what?\n");
        }
        if !redo && !consumed_newline {
            self.flush_to_newline();
        }
        self.previous_command = Command::Print;
        self.previous_token = token;
    }

    /// `Reg N = 0x... (...)` (`print_register`), on stderr; a number
    /// that is no register prints as 0.
    fn print_register(&self, n: i32) {
        let value: i32 = usize::try_from(n)
            .ok()
            .and_then(|i: usize| {
                self.machine
                    .registers
                    .general_purpose_registers
                    .get(i)
                    .copied()
            })
            .unwrap_or(0);
        error(&format!("Reg {n} = 0x{:08x} ({value})\n", value as u32));
    }

    /// `FP reg N = ... (double)` and `(single)`
    /// (`print_floating_point_register`), on stderr.  Only an even
    /// register has a double.
    fn print_floating_point_register(&self, n: i32) {
        let index: usize = usize::try_from(n).unwrap_or(usize::MAX);
        if n & 1 == 0 {
            let value: f64 = self.machine.registers.floating_point_register_double(index);
            error(&format!(
                "FP reg {n} = {} (double)\n",
                crate::cformat::format_g6(value)
            ));
        }
        let value: f32 = self.machine.registers.floating_point_register_single(index);
        error(&format!(
            "FP reg {n} = {} (single)\n",
            crate::cformat::format_g6(f64::from(value))
        ));
    }

    /// `print $pc`, `print hi`, ... (`print_register_from_string`).  Returns
    /// false if the name is not one of these registers.
    ///
    /// The names are `pc`, `hi`, `lo`, `fpcond`, `cause`, `epc`, `status`
    /// and `badvaddr`, in either case, with or without a `$`.  The value
    /// goes to stderr.
    fn print_register_from_string(&self, name: &[u8]) -> bool {
        let lower: Vec<u8> = name.iter().take(100).map(u8::to_ascii_lowercase).collect();
        let name: &[u8] = lower.strip_prefix(b"$").unwrap_or(&lower);
        let registers: &Registers = &self.machine.registers;
        let (label, value): (&str, i32) = match name {
            b"pc" => ("PC", registers.program_counter as i32),
            b"hi" => ("HI", registers.hi),
            b"lo" => ("LO", registers.lo),
            b"fpcond" => ("FCSR", registers.floating_point_control_status_register()),
            b"cause" => (
                "Cause",
                registers.coprocessor_0(crate::registers::COPROCESSOR_0_CAUSE),
            ),
            b"epc" => (
                "EPC",
                registers.coprocessor_0(crate::registers::COPROCESSOR_0_EXCEPTION_PROGRAM_COUNTER),
            ),
            b"status" => (
                "Status",
                registers.coprocessor_0(crate::registers::COPROCESSOR_0_STATUS),
            ),
            b"badvaddr" => (
                "BadVAddr",
                registers.coprocessor_0(crate::registers::COPROCESSOR_0_BAD_VIRTUAL_ADDRESS),
            ),
            _ => return false,
        };
        error(&format!("{label} = 0x{:08x} ({value})\n", value as u32));
        true
    }

    /// `args A B C`: the arguments of the next run (`ARGS_CMD`).
    ///
    /// The program's name stays as it was (`<repl>` if no file gave
    /// one); strings, words and integers become arguments.
    ///
    /// ```text
    /// args one "two words" 3     program_argv == ["<repl>", "one", "two words", "3"]
    /// args                       program_argv == ["<repl>"]
    /// ```
    fn arguments_command(&mut self) {
        let argv0: Vec<u8> = self
            .program_argv
            .first()
            .cloned()
            .unwrap_or_else(|| b"<repl>".to_vec());
        let mut arguments: Vec<Vec<u8>> = vec![argv0];
        loop {
            let token: i32 = self.read_token();
            if token == TOKEN_NEWLINE || token == 0 {
                break;
            }
            if token == TOKEN_STRING || token == TOKEN_IDENTIFIER {
                arguments.push(self.machine.scanner.scan_value.text());
            } else if token == TOKEN_INTEGER {
                arguments.push(
                    self.machine
                        .scanner
                        .scan_value
                        .int()
                        .to_string()
                        .into_bytes(),
                );
            }
        }
        self.program_argv = arguments;
        self.previous_command = Command::Arguments;
    }

    /// `dump ["FILE"]` / `dumpnative ["FILE"]`: write the user program's
    /// instruction words to a file (`spim.dump` if none is named), in
    /// network or host byte order, and say on stderr how many.
    fn dump_command(&mut self, command: Command, redo: bool) {
        let token: i32 = if redo {
            self.previous_token
        } else {
            self.read_token()
        };
        let name: &str = if command == Command::Dump {
            "dump"
        } else {
            "dumpnative"
        };
        let filename: Vec<u8> = if token == TOKEN_STRING {
            self.machine.scanner.scan_value.text()
        } else if token == TOKEN_NEWLINE {
            b"spim.dump".to_vec()
        } else {
            error(&format!("usage: {name} [ \"filename\" ]\n"));
            return;
        };
        let mut file: std::fs::File = match std::fs::File::create(os_path(&filename)) {
            Ok(file) => file,
            Err(failure) => {
                let mut message: Vec<u8> = filename.clone();
                message.extend_from_slice(format!(": {}\n", os_error_text(&failure)).as_bytes());
                error_bytes(&message);
                return;
            }
        };
        self.machine.user_kernel_text_segment(false);
        let start: u32 = self.machine.find_symbol_address("__eoth");
        let end: u32 = self.machine.current_text_location();
        let mut words: i32 = 0;
        let mut bytes: Vec<u8> = Vec::new();
        let mut address: u32 = start;
        while address < end {
            let code: i32 = self
                .machine
                .memory_read_instruction(address)
                .map_or(0, |instruction| instruction.borrow().encode());
            if command == Command::Dump {
                bytes.extend_from_slice(&code.to_be_bytes());
            } else {
                bytes.extend_from_slice(&code.to_le_bytes());
            }
            words += 1;
            address = address.wrapping_add(4);
        }
        let _ = file.write_all(&bytes);
        let mut message: Vec<u8> =
            format!("Dumped {words} words starting at 0x{start:08x} to file ").into_bytes();
        message.extend_from_slice(&filename);
        message.push(b'\n');
        error_bytes(&message);
        self.previous_command = command;
    }

    /// The REPL (`top_level`): read a line, execute it, repeat.  A blank
    /// line repeats the previous command.
    ///
    /// A run-time error ends the command, not the REPL.  It never
    /// returns: `exit` or the end of input ends the process.
    fn top_level(&mut self) -> ! {
        self.machine.scanner.initialize(Vec::new());
        self.machine.asm.input_file_name = Some(b"<standard input>".to_vec());
        let mut redo: bool = false;
        loop {
            let mut pushed: bool = false;
            if !redo {
                let Some(line) = crate::console::read_command_line() else {
                    error("\n");
                    self.exit(0);
                };
                let mut input: Vec<u8> = line;
                input.push(b'\n');
                self.machine.scanner.push_source(input);
                pushed = true;
            }
            let current: bool = redo;
            match catch_run_error(|| self.parse_spim_command(current)) {
                Some(again) => redo = again,
                None => redo = false,
            }
            if pushed {
                self.machine.scanner.pop_source();
            }
        }
    }

    /// `-assemble`: write the assembled words to `NAME.out`
    /// (`write_assembled_code`).  Returns true on failure: the program
    /// had a parse error, or the file cannot be created.
    fn write_assembled_code(&mut self, program_name: &[u8]) -> bool {
        if self.machine.asm.parse_error_occurred {
            return true;
        }
        let mut filename: Vec<u8> = program_name.to_vec();
        filename.extend_from_slice(b".out");
        let mut file: std::fs::File = match std::fs::File::create(os_path(&filename)) {
            Ok(file) => file,
            Err(failure) => {
                let mut message: Vec<u8> = filename.clone();
                message.extend_from_slice(format!(": {}\n", os_error_text(&failure)).as_bytes());
                error_bytes(&message);
                return true;
            }
        };
        let mut out: String = String::new();
        self.machine.user_kernel_text_segment(false);
        let start: u32 = self.machine.find_symbol_address("__eoth");
        let end: u32 = self.machine.current_text_location();
        out.push_str(&format!(".text # 0x{start:x} .. 0x{end:x}\n.word "));
        let mut address: u32 = start;
        while address < end {
            let code: i32 = self
                .machine
                .memory_read_instruction(address)
                .map_or(0, |instruction| instruction.borrow().encode());
            let separator: &str = if address != start { ", " } else { "" };
            out.push_str(&format!("{separator}0x{:x}", code as u32));
            address = address.wrapping_add(4);
        }
        out.push('\n');
        self.machine.user_kernel_data_segment(false);
        let start: u32 = if self.machine.options.bare_machine {
            0
        } else {
            DATA_BOTTOM
        };
        let end: u32 = self.machine.current_data_location();
        if end > start {
            out.push_str(&format!(".data # 0x{start:x} .. 0x{end:x}\n.word "));
            let mut address: u32 = start;
            while address < end {
                let code: i32 = self.machine.memory_read_word(address);
                let separator: &str = if address != start { ", " } else { "" };
                out.push_str(&format!("{separator}0x{:x}", code as u32));
                address = address.wrapping_add(4);
            }
            out.push('\n');
        }
        let _ = file.write_all(out.as_bytes());
        false
    }

    /// `-dump`/`-full_dump`: write `data.asm` and `text.asm` in the
    /// current directory, with the stack and the kernel segments too if
    /// `kernel_also`.
    fn dump_segments(&mut self, kernel_also: bool) {
        let mut data: Vec<u8> = Vec::new();
        if kernel_also {
            self.machine.format_data_segments(&mut data);
        } else {
            data.extend_from_slice(b"\tDATA\n");
            let top: u32 = self.machine.mem.data_top;
            self.machine.format_memory(&mut data, DATA_BOTTOM, top);
        }
        let _ = std::fs::write("data.asm", &data);
        let mut text: Vec<u8> = Vec::new();
        let top: u32 = self.machine.mem.text_top;
        if kernel_also {
            self.machine
                .format_instructions(&mut text, TEXT_BOTTOM, top);
            text.extend_from_slice(b"\n\tKERNEL\n");
            let kernel_top: u32 = self.machine.mem.kernel_text_top;
            self.machine
                .format_instructions(&mut text, KERNEL_TEXT_BOTTOM, kernel_top);
        } else {
            text.extend_from_slice(b"\n\tUSER TEXT SEGMENT\n");
            self.machine
                .format_instructions(&mut text, TEXT_BOTTOM, top);
        }
        let _ = std::fs::write("text.asm", &text);
    }
}

/// The REPL's `help` text.
const HELP: &str = "
SPIM is a MIPS32 simulator.
Its top-level commands are:
exit  -- Exit the simulator
quit  -- Exit the simulator
read \"FILE\" -- Read FILE containing assembly code into memory
load \"FILE\" -- Same as read
run <ADDR> -- Start the program at (optional) ADDRESS
args <ARG ...> -- Set the args the next `run` will pass to the program;
                  argv[0] stays as the loaded program path.  `args`
                  with no operands clears the args.
step <N> -- Step the program for N instructions (default 1)
explain <N> -- Set the teaching mode's level (0 to 4; 0 is off)
more -- Show the step just narrated in more detail
watch <NAME> -- Narrate only the steps that touch register or variable NAME
                (no NAME: every step)
continue -- Continue program execution without stepping
print $N -- Print register N
print $fN -- Print floating point register N
print ADDR -- Print contents of memory at ADDRESS
print_symbols -- Print all global symbols
print_all_regs -- Print all MIPS registers
print_all_regs hex -- Print all MIPS registers in hex
reinitialize -- Clear the memory and registers
breakpoint <ADDR> -- Set a breakpoint at address ADDR
delete <ADDR> -- Delete breakpoint at address ADDR
list -- List all breakpoints
dump [ \"FILE\" ] -- Dump binary code to spim.dump or FILE in network byte order
dumpnative [ \"FILE\" ] -- Dump binary code to spim.dump or FILE in host byte order
disasm -- Print a disassembly listing of the loaded program's text segment
. -- Rest of line is assembly instruction to execute
<cr> -- Newline reexecutes previous command
? -- Print this message

Most commands can be abbreviated to their unique prefix
e.g., ex(it), re(ad), l(oad), ru(n), s(tep), p(rint)

";

/// The flags that set a segment size or limit.
#[derive(Clone, Copy, Debug)]
enum SizeFlag {
    /// `-stext`: the text segment's initial size.
    TextSize,
    /// `-sdata`: the data segment's initial size.
    DataSize,
    /// `-ldata`: the data segment's limit.
    DataLimit,
    /// `-sstack`: the stack's initial size.
    StackSize,
    /// `-lstack`: the stack's limit.
    StackLimit,
    /// `-sktext`: the kernel text segment's initial size.
    KernelTextSize,
    /// `-skdata`: the kernel data segment's initial size.
    KernelDataSize,
    /// `-lkdata`: the kernel data segment's limit.
    KernelDataLimit,
}

/// Which size flag `argument` is (`-stext`/`-st`, ...), if any.
///
/// ```text
/// size_flag(b"-stext")    Some(SizeFlag::TextSize)
/// size_flag(b"-lkd")      Some(SizeFlag::KernelDataLimit)
/// size_flag(b"-quiet")    None
/// ```
fn size_flag(argument: &[u8]) -> Option<SizeFlag> {
    let flags: [(&str, &str, SizeFlag); 8] = [
        ("-stext", "-st", SizeFlag::TextSize),
        ("-sdata", "-sd", SizeFlag::DataSize),
        ("-ldata", "-ld", SizeFlag::DataLimit),
        ("-sstack", "-ss", SizeFlag::StackSize),
        ("-lstack", "-ls", SizeFlag::StackLimit),
        ("-sktext", "-skt", SizeFlag::KernelTextSize),
        ("-skdata", "-skd", SizeFlag::KernelDataSize),
        ("-lkdata", "-lkd", SizeFlag::KernelDataLimit),
    ];
    flags
        .iter()
        .find(|(long, short, _)| argument == long.as_bytes() || argument == short.as_bytes())
        .map(|(_, _, flag)| *flag)
}

/// True, after saying so on stderr, if the flag `arguments[i]`, which
/// takes a value, is the last argument (`flag_value_missing`).
fn flag_value_missing(arguments: &[Vec<u8>], i: usize) -> bool {
    if i + 1 < arguments.len() {
        return false;
    }
    let mut message: Vec<u8> = b"spimulator: ".to_vec();
    message.extend_from_slice(&arguments[i]);
    message.extend_from_slice(b" requires a value\n");
    error_bytes(&message);
    true
}

/// The engine's `main`: parse the flags, load the files, then run the
/// program (or the REPL).
///
/// Every path ends the process itself, with the engine's exit status
/// (after flushing the listing trace), so the `i32` is never returned:
/// 0, the status the program gave `exit2`, 128 plus the code of the
/// first fault, 1 for a run-time error or undefined labels, 2 for a
/// file that cannot be read or has parse errors.
///
/// It reads the process's arguments, environment and input, so it has
/// no example.
pub fn main() -> i32 {
    use std::os::unix::ffi::OsStrExt;
    install_panic_hook();
    crate::console::restore_sigpipe();
    let arguments: Vec<Vec<u8>> = std::env::args_os()
        .map(|argument: std::ffi::OsString| argument.as_bytes().to_vec())
        .collect();
    let mut engine: Engine = Engine::new();
    if let Some(handler) = std::env::var_os("SPIM_EXCEPTION_HANDLER") {
        engine.exception_file = Some(ExceptionHandler::Files(handler.as_bytes().to_vec()));
    }
    let mut assemble: bool = false;
    let mut dump_user: bool = false;
    let mut dump_all: bool = false;
    let mut print_usage: bool = false;
    let mut file_loaded: bool = false;
    let mut file_attempted: bool = false;
    let mut world_initialized: bool = false;
    let mut last_file: Option<usize> = None;
    let argc: usize = arguments.len();
    let mut i: usize = 1;
    while i < argc {
        let argument: &[u8] = &arguments[i];
        let is: &dyn Fn(&str, &str) -> bool =
            &|long: &str, short: &str| argument == long.as_bytes() || argument == short.as_bytes();
        let options: &mut Options = &mut engine.machine.options;
        if is("-asm", "-a") {
            options.bare_machine = false;
            options.delayed_branches = false;
            options.delayed_loads = false;
        } else if is("-bare", "-b") {
            options.bare_machine = true;
            options.delayed_branches = true;
            options.delayed_loads = true;
            options.quiet = true;
        } else if is("-delayed_branches", "-db") {
            options.delayed_branches = true;
        } else if is("-delayed_loads", "-dl") {
            options.delayed_loads = true;
        } else if is("-exception", "-e") || is("-trap", "-t") {
            engine.load_exception_handler = true;
        } else if is("-noexception", "-ne") || is("-notrap", "-nt") {
            engine.load_exception_handler = false;
        } else if is("-exception_file", "-ef") || is("-trap_file", "-tf") {
            if flag_value_missing(&arguments, i) {
                print_usage = true;
            } else {
                i += 1;
                engine.exception_file = Some(ExceptionHandler::Files(arguments[i].clone()));
                engine.load_exception_handler = true;
            }
        } else if is("-mapped_io", "-mio") {
            options.mapped_io = true;
        } else if is("-nomapped_io", "-nmio") {
            options.mapped_io = false;
        } else if is("-pseudo", "-p") {
            options.accept_pseudo_instructions = true;
        } else if is("-nopseudo", "-np") {
            options.accept_pseudo_instructions = false;
        } else if is("-quiet", "-q") {
            options.quiet = true;
        } else if is("-noquiet", "-nq") {
            options.quiet = false;
        } else if is("-noexplain", "-nx") {
            engine.machine.explain.level = 0;
        } else if argument.starts_with(b"-explain=") || argument.starts_with(b"-x=") {
            // -explain=N / -x=N: N is a single digit 0..4.
            let position: usize = argument.iter().position(|b: &u8| *b == b'=').unwrap_or(0);
            let level: &[u8] = &argument[position + 1..];
            if level.len() == 1 && (b'0'..=b'4').contains(&level[0]) {
                engine.machine.explain.level = i32::from(level[0] - b'0');
            } else {
                let mut message: Vec<u8> = b"spimulator: ".to_vec();
                message.extend_from_slice(argument);
                message.extend_from_slice(b" requires a level in 0..4\n");
                error_bytes(&message);
                print_usage = true;
            }
        } else if is("-explain", "-x") {
            // Bare -explain is level 1; an optional next argument sets
            // another level: `-explain 2`.
            match arguments.get(i + 1) {
                Some(level) if level.len() == 1 && (b'0'..=b'4').contains(&level[0]) => {
                    engine.machine.explain.level = i32::from(level[0] - b'0');
                    i += 1;
                }
                _ => engine.machine.explain.level = 1,
            }
        } else if argument == b"-encoding" || argument == b"-encoding=box" {
            engine.machine.explain.encoding = Encoding::Box;
        } else if argument == b"-encoding=decode" {
            engine.machine.explain.encoding = Encoding::Decode;
        } else if argument == b"-encoding=off" {
            engine.machine.explain.encoding = Encoding::Off;
        } else if argument.starts_with(b"-encoding=") {
            let mut message: Vec<u8> = b"spimulator: ".to_vec();
            message.extend_from_slice(argument);
            message.extend_from_slice(b": -encoding takes box, decode or off\n");
            error_bytes(&message);
            print_usage = true;
        } else if argument == b"-practice" || argument == b"-practice=marked" {
            engine.machine.explain.practice = Practice::Marked;
        } else if argument == b"-practice=unmarked" {
            engine.machine.explain.practice = Practice::Unmarked;
        } else if argument.starts_with(b"-practice=") {
            let mut message: Vec<u8> = b"spimulator: ".to_vec();
            message.extend_from_slice(argument);
            message.extend_from_slice(b": -practice takes marked or unmarked\n");
            error_bytes(&message);
            print_usage = true;
        } else if argument.starts_with(b"-explain-only=") && argument.len() > 14 {
            engine.machine.explain.session.only(&argument[14..]);
        } else if let Some(field) = size_flag(argument) {
            // -stext N, -sdata N, ...: a size or limit (C's atoi).
            if flag_value_missing(&arguments, i) {
                print_usage = true;
            } else {
                i += 1;
                let value: i32 = crate::arith::c_atoi(&arguments[i]);
                match field {
                    SizeFlag::TextSize => options.initial_text_size = value,
                    SizeFlag::DataSize => options.initial_data_size = value,
                    SizeFlag::DataLimit => options.initial_data_limit = value,
                    SizeFlag::StackSize => options.initial_stack_size = value,
                    SizeFlag::StackLimit => options.initial_stack_limit = value,
                    SizeFlag::KernelTextSize => options.initial_kernel_text_size = value,
                    SizeFlag::KernelDataSize => options.initial_kernel_data_size = value,
                    SizeFlag::KernelDataLimit => options.initial_kernel_data_limit = value,
                }
            }
        } else if (is("-file", "-f") && i + 1 < argc) || argument.first() != Some(&b'-') {
            // `-f FILE` may repeat; a bare FILE is both the program and
            // its argv[0], and everything after it is the program's argv.
            let explicit: bool = argument.first() == Some(&b'-');
            if !explicit && file_loaded {
                break;
            }
            let file_index: usize = if explicit { i + 1 } else { i };
            if !world_initialized {
                engine.before_top_level(Engine::initialize_world);
                world_initialized = true;
            }
            file_attempted = true;
            let name: Vec<u8> = arguments[file_index].clone();
            let loaded: bool = engine
                .before_top_level(|engine: &mut Engine| engine.machine.read_assembly_file(&name));
            if !loaded {
                break;
            }
            file_loaded = true;
            last_file = Some(file_index);
            if explicit {
                i = file_index + 1;
                continue;
            }
            engine.program_argv = arguments[file_index..].to_vec();
            break;
        } else if argument == b"-assemble" {
            assemble = true;
        } else if argument == b"-print-ast" {
            engine.machine.asm.print_ast = true;
            engine.machine.asm.print_ast_only = true;
        } else if argument == b"-show-expansion" {
            engine.machine.asm.show_expansion = true;
            engine.machine.asm.print_ast_only = true;
        } else if argument == b"-print-ast-json" {
            engine.machine.asm.print_ast_json = true;
            engine.machine.asm.print_ast_only = true;
        } else if argument == b"-listing" {
            if i + 1 >= argc {
                error("\n-listing requires a filename argument\n");
                print_usage = true;
                i += 1;
                continue;
            }
            i += 1;
            let path: &[u8] = &arguments[i];
            if path == b"-" {
                engine.machine.listing = Some(Box::new(std::io::stderr()));
            } else {
                match std::fs::File::create(os_path(path)) {
                    Ok(file) => {
                        // Line-buffered: every listing event is one line, and
                        // fatal_error's process::exit runs no destructors, so a
                        // BufWriter would lose its tail where C's exit() flushes.
                        engine.machine.listing = Some(Box::new(std::io::LineWriter::new(file)));
                    }
                    Err(_) => {
                        let mut message: Vec<u8> = b"\nCannot open listing file '".to_vec();
                        message.extend_from_slice(path);
                        message.extend_from_slice(b"'\n");
                        error_bytes(&message);
                        print_usage = true;
                    }
                }
            }
        } else if argument == b"-dump" {
            dump_user = true;
        } else if argument == b"-full_dump" {
            dump_all = true;
        } else {
            let mut message: Vec<u8> = b"\nUnknown argument: ".to_vec();
            message.extend_from_slice(argument);
            message.extend_from_slice(b" (ignored)\n");
            error_bytes(&message);
            print_usage = true;
        }
        i += 1;
    }

    // With only `-f` files, argv[0] is the last file loaded.
    if file_loaded && engine.program_argv.is_empty() {
        if let Some(index) = last_file {
            engine.program_argv = arguments[index..].to_vec();
        }
    }
    if print_usage {
        error(USAGE);
    }
    if !file_loaded {
        if file_attempted {
            // The file could not be opened: do not wait for REPL input.
            let status: i32 = engine.machine.return_value;
            engine.exit(if status != 0 { status } else { 2 });
        }
        engine.before_top_level(Engine::initialize_world);
        engine.before_top_level(Engine::initialize_run_stack);
        engine.top_level();
    }
    if engine.machine.asm.parse_errors_seen > 0 {
        let status: i32 = engine.machine.return_value;
        engine.exit(if status != 0 { status } else { 2 });
    }
    if engine.machine.asm.print_ast_only {
        engine.exit(0);
    }
    if assemble {
        let name: Vec<u8> = engine.program_argv.first().cloned().unwrap_or_default();
        let failed: bool = engine.write_assembled_code(&name);
        engine.exit(i32::from(failed));
    } else if dump_user {
        engine.dump_segments(false);
    } else if dump_all {
        engine.dump_segments(true);
    } else {
        engine.before_top_level(Engine::initialize_run_stack);
        let undefined: Option<String> = engine.machine.undefined_symbol_string();
        if let Some(undefined) = undefined {
            error("The following symbols are undefined:\n");
            error(&undefined);
            error("\n");
            let status: i32 = engine.machine.return_value;
            engine.exit(if status != 0 { status } else { 1 });
        }
        let finished: Option<(bool, bool)> = catch_run_error(|| {
            let start: u32 = engine.machine.find_symbol_address("__start");
            engine
                .machine
                .run_program(start, DEFAULT_RUN_STEPS, false, false)
        });
        // run_error printed why the run stopped; exit 1 unless the program
        // already set its own status.
        if finished.is_none() && engine.machine.return_value == 0 {
            engine.machine.return_value = 1;
        }
        // A fault the program did not report itself through exit2 becomes
        // the exit status 128 + its exception code.
        if engine.machine.first_bad_exception != -1 && engine.machine.return_value == 0 {
            engine.machine.return_value = 128 + engine.machine.first_bad_exception;
        }
    }
    let status: i32 = engine.machine.return_value;
    engine.exit(status)
}

/// Unit tests of the command line's private helpers; nothing here is
/// reachable from a doc test.
#[cfg(test)]
mod tests {
    use super::*;

    /// An engine whose scanner will read `line` as a REPL command line.
    fn engine_reading(line: &[u8]) -> Engine {
        let mut engine: Engine = Engine::new();
        engine.machine.scanner.initialize(Vec::new());
        engine.machine.scanner.push_source(line.to_vec());
        engine
    }

    /// A prefix must be long enough and must match.
    #[test]
    fn string_prefix_needs_length_and_match() {
        assert!(string_prefix(b"pr", "print", 1));
        assert!(!string_prefix(b"p", "print_symbols", 7));
        assert!(string_prefix(b"print_sym", "print_symbols", 7));
        assert!(!string_prefix(b"prx", "print", 1));
    }

    /// Rust's " (os error N)" suffix is dropped.
    #[test]
    fn os_error_text_is_the_c_library_message() {
        let missing: std::io::Error = std::io::Error::from_raw_os_error(2);
        assert_eq!(os_error_text(&missing), "No such file or directory");
        let other: std::io::Error = std::io::Error::other("plain message");
        assert_eq!(os_error_text(&other), "plain message");
    }

    /// The long and the short spelling name the same flag.
    #[test]
    fn size_flag_knows_long_and_short_names() {
        assert!(matches!(size_flag(b"-stext"), Some(SizeFlag::TextSize)));
        assert!(matches!(size_flag(b"-st"), Some(SizeFlag::TextSize)));
        assert!(matches!(
            size_flag(b"-lkd"),
            Some(SizeFlag::KernelDataLimit)
        ));
        assert!(size_flag(b"-quiet").is_none());
    }

    /// A flag followed by another argument has its value.
    #[test]
    fn flag_value_missing_is_false_when_a_value_follows() {
        let arguments: Vec<Vec<u8>> = vec![b"spim".to_vec(), b"-f".to_vec(), b"a.s".to_vec()];
        assert!(!flag_value_missing(&arguments, 1));
    }

    /// A new engine loads the built-in handler; `-noexception` loads
    /// none.
    #[test]
    fn new_engine_and_its_handler() {
        let mut engine: Engine = Engine::new();
        assert_eq!(engine.previous_command, Command::Nop);
        assert!(engine.program_argv.is_empty());
        assert_eq!(engine.handler(), Some(ExceptionHandler::Embedded));
        engine.load_exception_handler = false;
        assert_eq!(engine.handler(), None);
    }

    /// The engine's `initialize_world` loads the handler into the
    /// machine.
    #[test]
    fn initialize_world_loads_the_handler() {
        let mut engine: Engine = Engine::new();
        engine.machine.options.quiet = true; // no "Loaded:" message
        engine.initialize_world();
        assert_eq!(engine.machine.starting_address(), TEXT_BOTTOM);
    }

    /// Command words, their abbreviations, and the special first
    /// characters.
    #[test]
    fn read_assembly_command_recognizes_words() {
        let cases: [(&[u8], Command); 10] = [
            (b"s\n", Command::Step),
            (b"pr\n", Command::Print),
            (b"print_s\n", Command::PrintSymbols),
            (b"re\n", Command::Read),
            (b"dump\n", Command::Dump),
            (b"dumpn\n", Command::DumpNative),
            (b"?\n", Command::Help),
            (b". nop\n", Command::Asm),
            (b"\n", Command::Redo),
            (b"frobnicate\n", Command::Unknown),
        ];
        for (line, command) in cases {
            let mut engine: Engine = engine_reading(line);
            assert_eq!(engine.read_assembly_command(), command, "{line:?}");
        }
    }

    /// An integer operand is returned; anything else is 0.
    #[test]
    fn get_optional_integer_defaults_to_zero() {
        assert_eq!(engine_reading(b"5\n").get_optional_integer(), 5);
        assert_eq!(engine_reading(b"\n").get_optional_integer(), 0);
        assert_eq!(engine_reading(b"main\n").get_optional_integer(), 0);
    }

    /// `flush_to_newline` leaves the scanner at the next line.
    #[test]
    fn flush_to_newline_skips_the_line() {
        let mut engine: Engine = engine_reading(b"one two\n7\n");
        engine.flush_to_newline();
        assert_eq!(engine.read_token(), TOKEN_INTEGER);
    }

    /// Words, strings and integers become the program's arguments.
    #[test]
    fn arguments_command_collects_operands() {
        let mut engine: Engine = engine_reading(b"one \"two words\" 3\n");
        engine.arguments_command();
        let expected: Vec<Vec<u8>> = vec![
            b"<repl>".to_vec(),
            b"one".to_vec(),
            b"two words".to_vec(),
            b"3".to_vec(),
        ];
        assert_eq!(engine.program_argv, expected);
        assert_eq!(engine.previous_command, Command::Arguments);
    }

    /// A name that is no special register is refused without printing.
    #[test]
    fn print_register_from_string_refuses_other_names() {
        let engine: Engine = Engine::new();
        assert!(!engine.print_register_from_string(b"$t0"));
    }

    /// `before_top_level` hands back what its body returns.
    #[test]
    fn before_top_level_returns_the_body_value() {
        let mut engine: Engine = Engine::new();
        let count: usize = engine.before_top_level(|engine: &mut Engine| engine.program_argv.len());
        assert_eq!(count, 0);
    }
}
