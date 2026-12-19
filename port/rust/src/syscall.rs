//! System calls and the exception messages (`syscall.c`).
//!
//! A program asks the simulator for a service with `syscall`: the service
//! number in `$v0`, arguments in `$a0`..`$a2` (or `$f12`), a result in
//! `$v0` (or `$f0`).
//!
//! | `$v0` | service      | `$v0` | service       |
//! |-------|--------------|-------|---------------|
//! | 1     | print_int    | 10    | exit          |
//! | 2     | print_float  | 11    | print_char    |
//! | 3     | print_double | 12    | read_char     |
//! | 4     | print_string | 13    | open          |
//! | 5     | read_int     | 14    | read          |
//! | 6     | read_float   | 15    | write         |
//! | 7     | read_double  | 16    | close         |
//! | 8     | read_string  | 17    | exit2 (`$a0`) |
//! | 9     | sbrk         |       |               |
//!
//! # Examples
//!
//! `exit2` ends the run with the status in `$a0` (register 4); `$v0` is
//! register 2:
//!
//! ```
//! use spimulator::machine::Machine;
//! use spimulator::memory::TEXT_BOTTOM;
//!
//! let mut machine: Machine = Machine::new();
//! machine.initialize_world(None, false);
//! let source: &[u8] = b"addiu $v0, $zero, 17\naddiu $a0, $zero, 3\nsyscall\n";
//! machine.parser_initialize(source.to_vec(), b"example.s");
//! assert_eq!(machine.parse_file(), 0);
//! let continuable: bool = machine.run_spim(TEXT_BOTTOM, 10, false);
//! assert!(!continuable);
//! assert_eq!(machine.return_value, 3);
//! ```

use crate::arith::c_atof;
use crate::cformat::{format_f, format_g};
use crate::console::{close_fd, open_path, read_fd, read_input, read_integer_input, write_fd};
use crate::machine::{error, run_error, write_stdout, Machine};
use crate::registers::*;
use crate::run::{ExceptionCode, EXCEPTION_ADDRESS};

impl Machine {
    /// The memory at `address` to the end of its segment, for the
    /// syscalls that read or write memory directly (`memory_reference`).
    /// The text segment holds instructions, not bytes, so it reads as
    /// empty.
    ///
    /// # Panics
    ///
    /// Unwinds with [`run_error`] if `address` is in no segment.
    fn memory_reference(&self, address: u32) -> &[u8] {
        if !self.mem.is_mapped(address) {
            run_error("Memory address out of bounds\n");
        }
        self.mem.bytes_from(address).unwrap_or(&[])
    }

    /// Check that `address` is in some segment, as `memory_reference`
    /// does.
    ///
    /// # Panics
    ///
    /// Unwinds with [`run_error`] if it is in none.
    fn check_mapped(&self, address: u32) {
        if !self.mem.is_mapped(address) {
            run_error("Memory address out of bounds\n");
        }
    }

    /// The NUL-terminated string at `address`, without its NUL; it ends
    /// at the end of the segment if no NUL comes first.
    ///
    /// ```text
    /// memory at 0x10000000: 'h' 'i' 0 ...     string_at(0x10000000) == b"hi"
    /// ```
    ///
    /// # Panics
    ///
    /// Unwinds with [`run_error`] if `address` is in no segment.
    fn string_at(&self, address: u32) -> Vec<u8> {
        let bytes: &[u8] = self.memory_reference(address);
        let end: usize = bytes
            .iter()
            .position(|b: &u8| *b == 0)
            .unwrap_or(bytes.len());
        bytes[..end].to_vec()
    }

    /// Carry out the syscall in `$v0` (`do_syscall`).  Returns false if the
    /// program exits.
    ///
    /// The services are listed in the [module documentation](self).  The
    /// print services write to stdout and the read services read stdin.
    ///
    /// # Panics
    ///
    /// Unwinds with [`run_error`] on a service number that is not in the
    /// table, and when a service is given an address in no segment.
    ///
    /// # Examples
    ///
    /// `sbrk` (9) grows the data segment by `$a0` bytes and answers its
    /// old end; `exit2` (17) stops the program with the status in `$a0`:
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::registers::{ARGUMENT_REGISTER_0, VALUE_REGISTER_0};
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// let old_top: u32 = machine.mem.data_top;
    /// machine.registers.general_purpose_registers[VALUE_REGISTER_0] = 9;
    /// machine.registers.general_purpose_registers[ARGUMENT_REGISTER_0] = 4096;
    /// assert!(machine.do_syscall());
    /// assert_eq!(machine.registers.general_purpose_registers[VALUE_REGISTER_0] as u32, old_top);
    /// assert_eq!(machine.mem.data_top, old_top + 4096);
    ///
    /// machine.registers.general_purpose_registers[VALUE_REGISTER_0] = 17;
    /// machine.registers.general_purpose_registers[ARGUMENT_REGISTER_0] = 3;
    /// assert!(!machine.do_syscall());
    /// assert_eq!(machine.return_value, 3);
    /// ```
    pub fn do_syscall(&mut self) -> bool {
        let a0: i32 = self.registers.general_purpose_registers[ARGUMENT_REGISTER_0];
        let a1: i32 = self.registers.general_purpose_registers[ARGUMENT_REGISTER_1];
        let a2: i32 = self.registers.general_purpose_registers[ARGUMENT_REGISTER_2];
        match self.registers.general_purpose_registers[VALUE_REGISTER_0] {
            1 => write_stdout(a0.to_string().as_bytes()),
            2 => {
                let value: f32 = self
                    .registers
                    .floating_point_register_single(FLOATING_POINT_ARGUMENT_REGISTER_0);
                write_stdout(format_f(8, f64::from(value)).as_bytes());
            }
            3 => {
                let value: f64 = self
                    .registers
                    .double_view(FLOATING_POINT_ARGUMENT_REGISTER_0 / 2);
                write_stdout(format_g(false, 18, value).as_bytes());
            }
            4 => {
                let text: Vec<u8> = self.string_at(a0 as u32);
                write_stdout(&text);
            }
            5 => {
                let value: Option<i64> = read_integer_input();
                self.registers.general_purpose_registers[VALUE_REGISTER_0] =
                    value.unwrap_or(0) as i32;
                self.registers.general_purpose_registers[ARGUMENT_REGISTER_3] =
                    i32::from(value.is_none());
            }
            6 => {
                let mut text: [u8; 256] = [0; 256];
                let count: usize = read_input(&mut text, 256);
                self.registers
                    .set_floating_point_register_single(0, c_atof(&text[..count]) as f32);
            }
            7 => {
                let mut text: [u8; 256] = [0; 256];
                let count: usize = read_input(&mut text, 256);
                self.registers.set_double_view(0, c_atof(&text[..count]));
            }
            8 => {
                let address: u32 = a0 as u32;
                self.check_mapped(address);
                let count: usize = match self.mem.bytes_from_mut(address) {
                    Some(memory) => read_input(memory, a1),
                    None => {
                        let mut scratch: Vec<u8> = Vec::new();
                        read_input(&mut scratch, a1)
                    }
                };
                self.registers.general_purpose_registers[ARGUMENT_REGISTER_3] =
                    i32::from(count == 0);
            }
            9 => {
                let old_top: u32 = self.mem.data_top;
                self.expand_data(a0);
                self.registers.general_purpose_registers[VALUE_REGISTER_0] = old_top as i32;
            }
            10 => {
                self.return_value = 0;
                return false;
            }
            11 => write_stdout(&[a0 as u8]),
            12 => {
                let mut text: [u8; 2] = [0; 2];
                let count: usize = read_input(&mut text, 2);
                // The byte as 0..255, so it never looks like the -1 of EOF.
                self.registers.general_purpose_registers[VALUE_REGISTER_0] =
                    if count == 0 { -1 } else { i32::from(text[0]) };
            }
            13 => {
                let path: Vec<u8> = self.string_at(a0 as u32);
                self.registers.general_purpose_registers[VALUE_REGISTER_0] =
                    open_path(&path, a1, a2);
            }
            14 => {
                self.check_mapped((a1 as u32).wrapping_add(a2 as u32).wrapping_sub(1));
                self.check_mapped(a1 as u32);
                let length: usize = a2 as u32 as usize;
                let result: isize = match self.mem.bytes_from_mut(a1 as u32) {
                    Some(memory) => {
                        let end: usize = length.min(memory.len());
                        read_fd(a0, &mut memory[..end])
                    }
                    None => read_fd(a0, &mut []),
                };
                self.registers.general_purpose_registers[VALUE_REGISTER_0] = result as i32;
            }
            15 => {
                self.check_mapped((a1 as u32).wrapping_add(a2 as u32).wrapping_sub(1));
                let memory: &[u8] = self.memory_reference(a1 as u32);
                let length: usize = (a2 as u32 as usize).min(memory.len());
                let result: isize = write_fd(a0, &memory[..length]);
                self.registers.general_purpose_registers[VALUE_REGISTER_0] = result as i32;
            }
            16 => self.registers.general_purpose_registers[VALUE_REGISTER_0] = close_fd(a0),
            17 => {
                self.return_value = a0;
                return false;
            }
            number => run_error(&format!("Unknown system call: {number}\n")),
        }
        true
    }

    /// Report an exception on stderr and send the program to the exception
    /// handler (`handle_exception`).  A breakpoint is left for the REPL.
    ///
    /// The exception is the one Cause holds.  Nothing is printed with
    /// `options.quiet`, or for an interrupt.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::run::{ExceptionCode, EXCEPTION_ADDRESS};
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.options.quiet = true; // no message on stderr
    /// machine.initialize_world(None, false);
    /// machine.raise_exception(ExceptionCode::Trap);
    /// machine.handle_exception();
    /// assert!(!machine.exception_occurred);
    /// assert_eq!(machine.registers.program_counter, EXCEPTION_ADDRESS);
    /// ```
    pub fn handle_exception(&mut self) {
        let code: u32 = self.registers.exception_code();
        let quiet: bool = self.options.quiet;
        if !quiet && code != ExceptionCode::Interrupt as u32 {
            error(&format!(
                "Exception occurred at PC=0x{:08x}\n",
                self.registers
                    .coprocessor_0(COPROCESSOR_0_EXCEPTION_PROGRAM_COUNTER) as u32
            ));
        }
        self.exception_occurred = false;
        self.registers.program_counter = EXCEPTION_ADDRESS;
        let bad_vaddr: u32 = self
            .registers
            .coprocessor_0(COPROCESSOR_0_BAD_VIRTUAL_ADDRESS) as u32;
        let message: Option<String> = match code {
            0 => None,
            4 => Some(format!(
                "  Unaligned address in instruction/data fetch: 0x{bad_vaddr:08x}\n"
            )),
            5 => Some(format!("  Unaligned address in store: 0x{bad_vaddr:08x}\n")),
            6 => Some(format!("  Bad address in text read: 0x{bad_vaddr:08x}\n")),
            7 => Some(format!(
                "  Bad address in data/stack read: 0x{bad_vaddr:08x}\n"
            )),
            8 => Some("  Error in syscall\n".to_string()),
            9 => {
                self.exception_occurred = false;
                return;
            }
            10 => Some("  Reserved instruction execution\n".to_string()),
            // The C engine's message spells it "unuable".
            11 => Some("  Coprocessor unuable\n".to_string()),
            12 => Some("  Arithmetic overflow\n".to_string()),
            13 => Some("  Trap\n".to_string()),
            15 => Some("  Floating point\n".to_string()),
            other => Some(format!("Unknown exception: {other}\n")),
        };
        if let Some(text) = message {
            if !quiet {
                error(&text);
            }
        }
    }
}

/// Unit tests of the private memory helpers, which a doc test cannot
/// reach.
#[cfg(test)]
mod tests {
    use super::*;
    use crate::memory::{DATA_BOTTOM, TEXT_BOTTOM};

    /// A string in the data segment is read up to its NUL; the text
    /// segment reads as empty.
    #[test]
    fn string_at_stops_at_nul() {
        let mut machine: Machine = Machine::new();
        machine.initialize_world(None, false);
        for (offset, byte) in b"hi\0there".iter().enumerate() {
            machine.memory_write_byte(DATA_BOTTOM + offset as u32, i32::from(*byte));
        }
        assert_eq!(machine.string_at(DATA_BOTTOM), b"hi".to_vec());
        assert_eq!(machine.string_at(DATA_BOTTOM + 3), b"there".to_vec());
        assert!(machine.memory_reference(TEXT_BOTTOM).is_empty());
    }

    /// An address in a segment passes the check, and its memory runs to
    /// the end of the segment.
    #[test]
    fn memory_reference_runs_to_end_of_segment() {
        let mut machine: Machine = Machine::new();
        machine.initialize_world(None, false);
        machine.check_mapped(DATA_BOTTOM);
        let size: usize = (machine.mem.data_top - DATA_BOTTOM) as usize;
        assert_eq!(machine.memory_reference(DATA_BOTTOM).len(), size);
        assert_eq!(machine.memory_reference(DATA_BOTTOM + 16).len(), size - 16);
    }
}
