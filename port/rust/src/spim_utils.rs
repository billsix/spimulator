//! Setting the machine up, loading files, the program's stack, running,
//! and breakpoints (`spim-utils.c`).
//!
//! # Examples
//!
//! Set the machine up with the built-in exception handler, whose start-up
//! code (`__start`) is the first thing in the user text segment:
//!
//! ```
//! use spimulator::machine::Machine;
//! use spimulator::memory::TEXT_BOTTOM;
//! use spimulator::spim_utils::ExceptionHandler;
//!
//! let mut machine: Machine = Machine::new();
//! machine.initialize_world(Some(&ExceptionHandler::Embedded), false);
//! assert_eq!(machine.starting_address(), TEXT_BOTTOM);
//! ```

use crate::instruction::InstRef;
use crate::machine::{error, fatal_error, Breakpoint, Machine, Options};
use crate::memory::{
    Memory, DATA_BOTTOM, KERNEL_DATA_BOTTOM, KERNEL_TEXT_BOTTOM, STACK_TOP, TEXT_BOTTOM,
};
use crate::registers::*;
use crate::run::ExceptionCode;

/// The default exception handler, built into the program as the C engine
/// builds it in with `#embed`.
pub const EMBEDDED_EXCEPTIONS: &[u8] = include_bytes!("../../../src/exceptions.s");

/// The name the built-in exception handler is reported by.
pub const EMBEDDED_EXCEPTIONS_NAME: &[u8] = b"<embedded exceptions.s>";

/// Where the exception handler comes from.
///
/// # Examples
///
/// ```
/// use spimulator::spim_utils::ExceptionHandler;
///
/// let handler: ExceptionHandler = ExceptionHandler::Files(b"a.s;b.s".to_vec());
/// assert_ne!(handler, ExceptionHandler::Embedded);
/// ```
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ExceptionHandler {
    /// The built-in copy of `exceptions.s`.
    Embedded,
    /// Files named on the command line, separated by `;`.
    Files(Vec<u8>),
}

/// The version banner's first line.
pub const SPIM_VERSION: &str = "Version 9.1.24 of August 1, 2023 (final)";

impl Machine {
    /// Set up (or reset) the whole machine: memory, registers, symbols,
    /// and the exception handler (`initialize_world`).
    ///
    /// With no `handler` the kernel segments stay empty.  With one, it is
    /// assembled as for the extended machine whatever the options say,
    /// and (unless `-bare`) `main` is made a global label.  With
    /// `print_message`, a "Loaded:" line goes to stderr for each handler
    /// file.
    ///
    /// # Panics
    ///
    /// Ends the process with [`fatal_error`] if a handler file cannot be
    /// read.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::{STACK_TOP, TEXT_BOTTOM};
    /// use spimulator::registers::STACK_POINTER_REGISTER;
    /// use spimulator::run::EXCEPTION_ADDRESS;
    /// use spimulator::spim_utils::ExceptionHandler;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// assert_eq!(machine.current_text_location(), TEXT_BOTTOM);
    /// let sp: u32 = machine.registers.general_purpose_registers[STACK_POINTER_REGISTER] as u32;
    /// assert_eq!(sp, STACK_TOP - 4 - 4096);
    /// assert!(machine.memory_read_instruction(EXCEPTION_ADDRESS).is_none());
    ///
    /// machine.initialize_world(Some(&ExceptionHandler::Embedded), false);
    /// assert!(machine.memory_read_instruction(EXCEPTION_ADDRESS).is_some());
    /// assert!(machine.symbols.find("main").is_some());
    /// ```
    pub fn initialize_world(&mut self, handler: Option<&ExceptionHandler>, print_message: bool) {
        let options: &Options = &self.options;
        self.mem = Memory::new(
            options.initial_text_size,
            options.initial_data_size,
            options.initial_data_limit,
            options.initial_stack_size,
            options.initial_stack_limit,
            options.initial_kernel_text_size,
            options.initial_kernel_data_size,
            options.initial_kernel_data_limit,
        );
        self.initialize_registers();
        self.symbols.clear();
        self.explain.sources.reset();
        self.kernel_text_begins_at_point(KERNEL_TEXT_BOTTOM);
        self.kernel_data_begins_at_point(KERNEL_DATA_BOTTOM);
        self.data_begins_at_point(DATA_BOTTOM);
        self.text_begins_at_point(TEXT_BOTTOM);
        if let Some(handler) = handler {
            // The handler is written for the extended machine.
            let old_bare: bool = self.options.bare_machine;
            let old_accept: bool = self.options.accept_pseudo_instructions;
            self.options.bare_machine = false;
            self.options.accept_pseudo_instructions = true;
            self.explain.sources.set_startup(true);
            match handler {
                ExceptionHandler::Embedded => {
                    self.explain.sources.register(EMBEDDED_EXCEPTIONS);
                    self.parser_initialize(EMBEDDED_EXCEPTIONS.to_vec(), EMBEDDED_EXCEPTIONS_NAME);
                    let _ = self.parse_file();
                    self.flush_local_labels(!self.asm.parse_error_occurred);
                    self.end_of_assembly_file();
                    if print_message {
                        error("Loaded: <embedded exceptions.s>\n");
                    }
                }
                ExceptionHandler::Files(names) => {
                    // Like strtok, skip empty names between separators.
                    let files: Vec<&[u8]> = names
                        .split(|b: &u8| *b == b';')
                        .filter(|name: &&[u8]| !name.is_empty())
                        .collect();
                    for name in files {
                        if !self.read_assembly_file(name) {
                            let mut message: Vec<u8> = b"Cannot read exception handler: ".to_vec();
                            message.extend_from_slice(name);
                            message.push(b'\n');
                            fatal_error(&String::from_utf8_lossy(&message));
                        }
                        if print_message {
                            let mut message: Vec<u8> = b"Loaded: ".to_vec();
                            message.extend_from_slice(name);
                            message.push(b'\n');
                            crate::machine::error_bytes(&message);
                        }
                    }
                }
            }
            self.explain.sources.set_startup(false);
            self.options.bare_machine = old_bare;
            self.options.accept_pseudo_instructions = old_accept;
            if !self.options.bare_machine {
                // In case `.globl main` was forgotten.
                self.make_label_global("main");
                self.record_label("main", 0, false);
            }
        }
        self.scanner.initialize(Vec::new());
        self.breakpoints.clear();
    }

    /// Print the version banner (`write_startup_message`).
    ///
    /// It prints on stderr, so it has no example.
    pub fn write_startup_message(&self) {
        error(&format!("SPIM {SPIM_VERSION}\n"));
        error("Copyright 1990-2023 by James Larus.\n");
        error("All Rights Reserved.\n");
        error("SPIM is distributed under a BSD license.\n");
        error("See the file README for a full copyright notice.\n");
    }

    /// Reset the registers (`initialize_registers`).
    ///
    /// Everything is 0 except `$sp`, which starts 4096 bytes and a word
    /// below the top of the stack, Status (user mode, every interrupt
    /// level unmasked, coprocessors 0 and 1 usable) and the
    /// floating-point implementation register.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::registers::{COPROCESSOR_0_STATUS, STACK_POINTER_REGISTER};
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.registers.general_purpose_registers[8] = 99;
    /// machine.registers.hi = 5;
    /// machine.initialize_registers();
    /// assert_eq!(machine.registers.general_purpose_registers[8], 0);
    /// assert_eq!(machine.registers.hi, 0);
    /// let sp: i32 = machine.registers.general_purpose_registers[STACK_POINTER_REGISTER];
    /// assert_eq!(sp, 0x7fff_effc);
    /// assert_eq!(machine.registers.coprocessor_0(COPROCESSOR_0_STATUS), 0x3000_ff10);
    /// ```
    pub fn initialize_registers(&mut self) {
        self.registers.floating_point_register = [0; 32];
        self.registers.general_purpose_registers = [0; 32];
        self.registers.general_purpose_registers[STACK_POINTER_REGISTER] =
            (STACK_TOP - 4 - 4096) as i32;
        self.registers.hi = 0;
        self.registers.lo = 0;
        self.registers.program_counter = 0;
        self.registers
            .set_coprocessor_0(COPROCESSOR_0_BAD_VIRTUAL_ADDRESS, 0);
        self.registers.set_coprocessor_0(COPROCESSOR_0_COUNT, 0);
        self.registers.set_coprocessor_0(COPROCESSOR_0_COMPARE, 0);
        self.registers.set_coprocessor_0(
            COPROCESSOR_0_STATUS,
            ((STATUS_COPROCESSOR_USABLE & 0x3000_0000) | STATUS_INTERRUPT_MASK | STATUS_USER_MODE)
                as i32,
        );
        self.registers.set_coprocessor_0(COPROCESSOR_0_CAUSE, 0);
        self.registers
            .set_coprocessor_0(COPROCESSOR_0_EXCEPTION_PROGRAM_COUNTER, 0);
        self.registers.set_coprocessor_0(COPROCESSOR_0_CONFIG, 0);
        self.registers.cop[1][FLOATING_POINT_IMPLEMENTATION_REGISTER_NUMBER] =
            FLOATING_POINT_IMPLEMENTATION_HAS_WORD_DOUBLE_SINGLE as i32;
        self.registers.cop[1][FLOATING_POINT_CONTROL_STATUS_REGISTER_NUMBER] = 0;
    }

    /// Assemble the file `name` (`read_assembly_file`).  Returns false if
    /// it cannot be opened; parse errors are counted, not returned.
    ///
    /// It reads a file (and reports one it cannot open on stderr), so it
    /// has no example; `parser_initialize` and `parse_file` do the same
    /// work on bytes already in memory.
    pub fn read_assembly_file(&mut self, name: &[u8]) -> bool {
        let path: std::path::PathBuf = os_path(name);
        let Ok(mut file) = std::fs::File::open(&path) else {
            let mut message: Vec<u8> = b"Cannot open file: `".to_vec();
            message.extend_from_slice(name);
            message.extend_from_slice(b"'\n");
            crate::machine::error_bytes(&message);
            return false;
        };
        let mut contents: Vec<u8> = Vec::new();
        // A directory opens but cannot be read: like fgets, see no lines.
        if std::io::Read::read_to_end(&mut file, &mut contents).is_err() {
            contents.clear();
        }
        self.explain.sources.register(&contents);
        self.parser_initialize(contents, name);
        let _ = self.parse_file();
        self.flush_local_labels(!self.asm.parse_error_occurred);
        self.end_of_assembly_file();
        true
    }

    /// The address of `__start`, where a run begins (`starting_address`).
    ///
    /// It is 0 when no file has defined `__start` (the exception handler
    /// does).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::TEXT_BOTTOM;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// assert_eq!(machine.starting_address(), 0);
    /// machine.parser_initialize(b"nop\n__start: nop\n".to_vec(), b"example.s");
    /// assert_eq!(machine.parse_file(), 0);
    /// assert_eq!(machine.starting_address(), TEXT_BOTTOM + 4);
    /// ```
    pub fn starting_address(&mut self) -> u32 {
        self.find_symbol_address("__start")
    }

    /// Build the program's stack: the environment strings and the
    /// arguments, then the `envp` and `argv` vectors and `argc`
    /// (`initialize_run_stack`).  `$a0` is argc, `$a1` argv, `$a2` envp.
    ///
    /// From `$sp` upward the stack then holds argc, the argument
    /// pointers, a null word, the environment pointers, a null word, and
    /// above them the strings themselves.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::registers::{
    ///     ARGUMENT_REGISTER_0, ARGUMENT_REGISTER_1, ARGUMENT_REGISTER_2, STACK_POINTER_REGISTER,
    /// };
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// let argv: Vec<Vec<u8>> = vec![b"prog".to_vec(), b"one".to_vec()];
    /// let environment: Vec<Vec<u8>> = vec![b"A=1".to_vec()];
    /// machine.initialize_run_stack(&argv, &environment);
    ///
    /// let sp: u32 = machine.registers.general_purpose_registers[STACK_POINTER_REGISTER] as u32;
    /// let argv_address: u32 =
    ///     machine.registers.general_purpose_registers[ARGUMENT_REGISTER_1] as u32;
    /// let envp_address: u32 =
    ///     machine.registers.general_purpose_registers[ARGUMENT_REGISTER_2] as u32;
    /// assert_eq!(machine.registers.general_purpose_registers[ARGUMENT_REGISTER_0], 2);
    /// assert_eq!(machine.memory_read_word(sp), 2);
    /// assert_eq!(argv_address, sp + 4);
    /// assert_eq!(machine.memory_read_word(sp + 12), 0); // ends argv
    /// assert_eq!(envp_address, sp + 16);
    /// assert_eq!(machine.memory_read_word(sp + 20), 0); // ends envp
    ///
    /// // argv[0] points at "prog", envp[0] at "A=1".
    /// let program_name: u32 = machine.memory_read_word(argv_address) as u32;
    /// assert_eq!(machine.memory_read_byte(program_name), i32::from(b'p'));
    /// let variable: u32 = machine.memory_read_word(envp_address) as u32;
    /// assert_eq!(machine.memory_read_byte(variable), i32::from(b'A'));
    /// ```
    pub fn initialize_run_stack(&mut self, argv: &[Vec<u8>], environment: &[Vec<u8>]) {
        self.registers.general_purpose_registers[STACK_POINTER_REGISTER] = (STACK_TOP - 1) as i32;
        let mut addresses: Vec<u32> = Vec::new();
        for variable in environment {
            addresses.push(self.copy_string_to_stack(variable));
        }
        let environment_count: usize = addresses.len();
        for argument in argv {
            addresses.push(self.copy_string_to_stack(argument));
        }
        // Word-align the stack pointer, step to the first free word, and
        // align to a double word.
        let sp: i32 =
            ((self.registers.general_purpose_registers[STACK_POINTER_REGISTER] & !3) - 4) & !7;
        self.registers.general_purpose_registers[STACK_POINTER_REGISTER] = sp;
        self.copy_integer_to_stack(0);
        for i in (0..environment_count).rev() {
            self.registers.general_purpose_registers[ARGUMENT_REGISTER_2] =
                self.copy_integer_to_stack(addresses[i] as i32) as i32;
        }
        self.copy_integer_to_stack(0);
        for i in (environment_count..addresses.len()).rev() {
            self.registers.general_purpose_registers[ARGUMENT_REGISTER_1] =
                self.copy_integer_to_stack(addresses[i] as i32) as i32;
        }
        let argc: i32 = argv.len() as i32;
        self.registers.general_purpose_registers[ARGUMENT_REGISTER_0] = argc;
        let sp: u32 = self.registers.general_purpose_registers[STACK_POINTER_REGISTER] as u32;
        self.memory_write_word(sp, argc);
    }

    /// Push a string and its NUL, last byte first; returns its address.
    ///
    /// `$sp` is the address of the next free byte and ends one below the
    /// string:
    ///
    /// ```text
    /// $sp == 0x7fffffff
    /// copy_string_to_stack(b"hi") == 0x7ffffffd      $sp == 0x7ffffffc
    /// ```
    fn copy_string_to_stack(&mut self, text: &[u8]) -> u32 {
        let mut bytes: Vec<u8> = text.to_vec();
        bytes.push(0);
        for &byte in bytes.iter().rev() {
            let sp: u32 = self.registers.general_purpose_registers[STACK_POINTER_REGISTER] as u32;
            self.memory_write_byte(sp, i32::from(byte as i8));
            self.registers.general_purpose_registers[STACK_POINTER_REGISTER] =
                self.registers.general_purpose_registers[STACK_POINTER_REGISTER].wrapping_sub(1);
        }
        (self.registers.general_purpose_registers[STACK_POINTER_REGISTER] as u32).wrapping_add(1)
    }

    /// Push a word; returns its address.
    ///
    /// `$sp` is the address the word goes to and ends 4 below it:
    ///
    /// ```text
    /// $sp == 0x7ffffff8
    /// copy_integer_to_stack(7) == 0x7ffffff8         $sp == 0x7ffffff4
    /// ```
    fn copy_integer_to_stack(&mut self, value: i32) -> u32 {
        let sp: u32 = self.registers.general_purpose_registers[STACK_POINTER_REGISTER] as u32;
        self.memory_write_word(sp, value);
        self.registers.general_purpose_registers[STACK_POINTER_REGISTER] =
            self.registers.general_purpose_registers[STACK_POINTER_REGISTER].wrapping_sub(4);
        (self.registers.general_purpose_registers[STACK_POINTER_REGISTER] as u32).wrapping_add(4)
    }

    /// Run from `program_counter` for `steps` instructions
    /// (`run_program`).  With `continue_breakpoint`, first step over a
    /// breakpoint at `program_counter`.  Returns `(stopped at a
    /// breakpoint, can continue)`.
    ///
    /// # Panics
    ///
    /// Unwinds as [`Machine::run_spim`] does.
    ///
    /// # Examples
    ///
    /// Stop at a breakpoint on the second instruction, then step over
    /// it; `$t0` is register 8:
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::TEXT_BOTTOM;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// let source: &[u8] = b"addiu $t0, $zero, 7\naddiu $t0, $t0, 1\n";
    /// machine.parser_initialize(source.to_vec(), b"example.s");
    /// assert_eq!(machine.parse_file(), 0);
    /// machine.add_breakpoint(TEXT_BOTTOM + 4);
    ///
    /// let stopped: (bool, bool) = machine.run_program(TEXT_BOTTOM, 10, false, false);
    /// assert_eq!(stopped, (true, true));
    /// assert_eq!(machine.registers.program_counter, TEXT_BOTTOM + 4);
    /// assert_eq!(machine.registers.general_purpose_registers[8], 7);
    ///
    /// let stepped: (bool, bool) = machine.run_program(TEXT_BOTTOM + 4, 1, false, true);
    /// assert_eq!(stepped, (false, true));
    /// assert_eq!(machine.registers.general_purpose_registers[8], 8);
    /// assert!(machine.instruction_is_breakpoint(TEXT_BOTTOM + 4)); // put back
    /// ```
    pub fn run_program(
        &mut self,
        program_counter: u32,
        steps: i32,
        display: bool,
        continue_breakpoint: bool,
    ) -> (bool, bool) {
        let mut program_counter: u32 = program_counter;
        let mut steps: i32 = steps;
        if continue_breakpoint && self.instruction_is_breakpoint(program_counter) {
            let address: u32 = if self.registers.program_counter == 0 {
                program_counter
            } else {
                self.registers.program_counter
            };
            self.delete_breakpoint(address);
            self.exception_occurred = false;
            let _ = self.run_spim(address, 1, display);
            self.add_breakpoint(address);
            steps = steps.wrapping_sub(1);
            program_counter = self.registers.program_counter;
        }
        self.exception_occurred = false;
        let continuable: bool = self.run_spim(program_counter, steps, display);
        if self.exception_occurred
            && self.registers.exception_code() == ExceptionCode::Breakpoint as u32
        {
            // The breakpoint is handled here, not by MIPS code: clear the
            // exception level so later interrupts set EPC again.
            let status: u32 =
                self.registers.coprocessor_0(COPROCESSOR_0_STATUS) as u32 & !STATUS_EXCEPTION_LEVEL;
            self.registers
                .set_coprocessor_0(COPROCESSOR_0_STATUS, status as i32);
            (true, continuable)
        } else {
            (false, continuable)
        }
    }

    /// Set a breakpoint at `address` (`add_breakpoint`).
    ///
    /// The instruction there is replaced by the shared breakpoint
    /// instruction and kept in `breakpoints`.  If there is no
    /// instruction, or one is already replaced, a message goes to stderr
    /// and nothing changes.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::TEXT_BOTTOM;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// machine.parser_initialize(b"nop\n".to_vec(), b"example.s");
    /// assert_eq!(machine.parse_file(), 0);
    /// machine.add_breakpoint(TEXT_BOTTOM);
    /// assert!(machine.instruction_is_breakpoint(TEXT_BOTTOM));
    /// assert_eq!(machine.breakpoints.len(), 1);
    /// assert_eq!(machine.breakpoints[0].address, TEXT_BOTTOM);
    /// ```
    pub fn add_breakpoint(&mut self, address: u32) {
        let instruction: Option<InstRef> = self.set_breakpoint(address);
        if instruction.is_some() {
            self.breakpoints.insert(
                0,
                Breakpoint {
                    address,
                    instruction,
                },
            );
        } else if self.exception_occurred {
            error(&format!(
                "Cannot put a breakpoint at address 0x{address:08x}\n"
            ));
        } else {
            error(&format!(
                "No instruction to breakpoint at address 0x{address:08x}\n"
            ));
        }
    }

    /// Remove the breakpoints at `address`, putting the old instructions
    /// back (`delete_breakpoint`).
    ///
    /// If there is none, a message goes to stderr.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::TEXT_BOTTOM;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// machine.parser_initialize(b"nop\n".to_vec(), b"example.s");
    /// assert_eq!(machine.parse_file(), 0);
    /// machine.add_breakpoint(TEXT_BOTTOM);
    /// machine.delete_breakpoint(TEXT_BOTTOM);
    /// assert!(!machine.instruction_is_breakpoint(TEXT_BOTTOM));
    /// assert!(machine.breakpoints.is_empty());
    /// ```
    pub fn delete_breakpoint(&mut self, address: u32) {
        let mut deleted: bool = false;
        let mut index: usize = 0;
        while index < self.breakpoints.len() {
            if self.breakpoints[index].address == address {
                let breakpoint: Breakpoint = self.breakpoints.remove(index);
                self.memory_write_instruction(address, breakpoint.instruction);
                deleted = true;
            } else {
                index += 1;
            }
        }
        if !deleted {
            error(&format!("No breakpoint to delete at 0x{address:08x}\n"));
        }
    }

    /// List the breakpoints (`list_breakpoints`).
    ///
    /// It prints on stderr, so it has no example.
    pub fn list_breakpoints(&self) {
        if self.breakpoints.is_empty() {
            error("No breakpoints set\n");
        }
        for breakpoint in &self.breakpoints {
            error(&format!("Breakpoint at 0x{:08x}\n", breakpoint.address));
        }
    }
}

/// A file name from the command line (bytes, as Unix has them) as a path.
///
/// # Examples
///
/// ```
/// use spimulator::spim_utils::os_path;
/// use std::path::PathBuf;
///
/// let path: PathBuf = os_path(b"tests/tt.core.s");
/// assert_eq!(path, PathBuf::from("tests/tt.core.s"));
/// assert_eq!(path.file_name().unwrap(), "tt.core.s");
/// ```
pub fn os_path(name: &[u8]) -> std::path::PathBuf {
    use std::os::unix::ffi::OsStrExt;
    std::path::PathBuf::from(std::ffi::OsStr::from_bytes(name))
}

/// Unit tests of the private stack helpers, which a doc test cannot
/// reach.
#[cfg(test)]
mod tests {
    use super::*;

    /// A string goes below the stack pointer with its NUL, and the
    /// pointer ends one byte below the string.
    #[test]
    fn copy_string_to_stack_pushes_bytes_and_nul() {
        let mut machine: Machine = Machine::new();
        machine.initialize_world(None, false);
        machine.registers.general_purpose_registers[STACK_POINTER_REGISTER] =
            (STACK_TOP - 1) as i32;
        let address: u32 = machine.copy_string_to_stack(b"hi");
        assert_eq!(address, 0x7fff_fffd);
        assert_eq!(machine.memory_read_byte(address), i32::from(b'h'));
        assert_eq!(machine.memory_read_byte(address + 1), i32::from(b'i'));
        assert_eq!(machine.memory_read_byte(address + 2), 0);
        assert_eq!(
            machine.registers.general_purpose_registers[STACK_POINTER_REGISTER] as u32,
            0x7fff_fffc
        );
    }

    /// A word goes at the stack pointer, which then moves down by 4.
    #[test]
    fn copy_integer_to_stack_pushes_a_word() {
        let mut machine: Machine = Machine::new();
        machine.initialize_world(None, false);
        machine.registers.general_purpose_registers[STACK_POINTER_REGISTER] =
            (STACK_TOP - 8) as i32;
        let address: u32 = machine.copy_integer_to_stack(7);
        assert_eq!(address, 0x7fff_fff8);
        assert_eq!(machine.memory_read_word(address), 7);
        assert_eq!(
            machine.registers.general_purpose_registers[STACK_POINTER_REGISTER] as u32,
            0x7fff_fff4
        );
    }
}
