//! The register file (`include/registers.h`, `memory.c`'s register
//! globals, `display-utils.c`'s register names).
//!
//! A MIPS32 processor has 32 general registers, the HI and LO registers
//! that `mult` and `div` fill, the program counter, and coprocessors:
//! coprocessor 0 handles exceptions (Status, Cause, EPC, ...), and
//! coprocessor 1 is the floating-point unit with 32 single-precision
//! registers that pair up into 16 double-precision ones.

use crate::machine::run_error;

/// The names the disassembler prints for the 32 general registers.
/// Register 0 is `r0` (not `zero`), as in the C engine's listings.
pub const REGISTER_NAMES: [&str; 32] = [
    "r0", "at", "v0", "v1", "a0", "a1", "a2", "a3", "t0", "t1", "t2", "t3", "t4", "t5", "t6", "t7",
    "s0", "s1", "s2", "s3", "s4", "s5", "s6", "s7", "t8", "t9", "k0", "k1", "gp", "sp", "fp", "ra",
];

/// `$v0`: syscall number and result.
pub const VALUE_REGISTER_0: usize = 2;
/// `$a0`, the first argument register.
pub const ARGUMENT_REGISTER_0: usize = 4;
/// `$a1`.
pub const ARGUMENT_REGISTER_1: usize = 5;
/// `$a2`.
pub const ARGUMENT_REGISTER_2: usize = 6;
/// `$a3`: the syscalls' error flag.
pub const ARGUMENT_REGISTER_3: usize = 7;
/// `$f12`, the floating-point argument of `print_float`/`print_double`.
pub const FLOATING_POINT_ARGUMENT_REGISTER_0: usize = 12;
/// `$gp`, the global pointer.
pub const GLOBAL_POINTER_REGISTER: usize = 28;
/// `$sp`, the stack pointer.
pub const STACK_POINTER_REGISTER: usize = 29;
/// `$fp`, the frame pointer.
pub const FRAME_POINTER_REGISTER: usize = 30;
/// `$ra`, the return address.
pub const RETURN_ADDRESS_REGISTER: usize = 31;

/// Coprocessor 0 register numbers: BadVAddr, the address whose access
/// raised an address exception.
pub const COPROCESSOR_0_BAD_VIRTUAL_ADDRESS: usize = 8;
/// The Count register (a timer the C engine bumps every 10 ms).
pub const COPROCESSOR_0_COUNT: usize = 9;
/// The Compare register (an interrupt when Count reaches it).
pub const COPROCESSOR_0_COMPARE: usize = 11;
/// The Status register.
pub const COPROCESSOR_0_STATUS: usize = 12;
/// The Cause register.
pub const COPROCESSOR_0_CAUSE: usize = 13;
/// The Exception Program Counter.
pub const COPROCESSOR_0_EXCEPTION_PROGRAM_COUNTER: usize = 14;
/// The Config register.
pub const COPROCESSOR_0_CONFIG: usize = 16;

/// Status: coprocessor-usable bits.
pub const STATUS_COPROCESSOR_USABLE: u32 = 0xf000_0000;
/// Status: the interrupt mask.
pub const STATUS_INTERRUPT_MASK: u32 = 0x0000_ff00;
/// Status: user mode.
pub const STATUS_USER_MODE: u32 = 0x0000_0010;
/// Status: exception level (set while handling an exception).
pub const STATUS_EXCEPTION_LEVEL: u32 = 0x0000_0002;
/// Status: interrupts enabled.
pub const STATUS_INTERRUPT_ENABLE: u32 = 0x0000_0001;
/// The Status bits a program may write.
pub const STATUS_MASK: u32 = STATUS_COPROCESSOR_USABLE
    | STATUS_USER_MODE
    | STATUS_INTERRUPT_MASK
    | STATUS_EXCEPTION_LEVEL
    | STATUS_INTERRUPT_ENABLE;

/// Cause: the exception happened in a branch delay slot.
pub const CAUSE_BD: u32 = 0x8000_0000;
/// Cause: pending interrupts.
pub const CAUSE_INTERRUPTS_PENDING: u32 = 0x0000_ff00;
/// Cause: hardware interrupt 5 (the timer).
pub const CAUSE_INTERRUPTS_PENDING_7: u32 = 0x0000_8000;
/// Cause: the exception code field.
pub const CAUSE_EXCCODE: u32 = 0x0000_007c;
/// The Cause bits a program may write (the C engine's `CP0_Cause_Mask`).
pub const CAUSE_MASK: u32 = CAUSE_BD | CAUSE_INTERRUPTS_PENDING | CAUSE_EXCCODE;
/// The Config bits a program may write.
pub const CONFIG_MASK: u32 = 0x0008_0000 | 0x0006_0000 | 0x0001_c000 | 0x0000_0380;

/// The FPU implementation register (read only).
pub const FLOATING_POINT_IMPLEMENTATION_REGISTER_NUMBER: usize = 0;
/// The FPU control and status register (holds the condition codes).
pub const FLOATING_POINT_CONTROL_STATUS_REGISTER_NUMBER: usize = 31;
/// FIR: word, double and single formats are implemented.
pub const FLOATING_POINT_IMPLEMENTATION_HAS_WORD_DOUBLE_SINGLE: u32 =
    0x0008000 | 0x0001000 | 0x0000800;
/// The FCSR bits a program may set (the condition codes).
pub const FLOATING_POINT_CONTROL_STATUS_MASK: u32 = 0xfe80_0000;

/// The machine's registers.
#[derive(Clone, Debug, Default)]
pub struct Registers {
    /// The 32 general registers.  Register 0 always reads 0: the run loop
    /// zeroes it before every instruction.
    pub general_purpose_registers: [i32; 32],
    /// HI: the high word of a product, or the remainder of a division.
    pub hi: i32,
    /// LO: the low word of a product, or the quotient of a division.
    pub lo: i32,
    /// The program counter.
    pub program_counter: u32,
    /// The coprocessor registers; `cop[0]` is coprocessor 0 and `cop[1]`
    /// holds the FPU control registers (FIR, FCSR).
    pub cop: [[i32; 32]; 4],
    /// The coprocessor control registers (`cfc0`/`ctc0`).
    pub cop_control: [[i32; 32]; 4],
    /// The 32 floating-point registers as raw bits.  Single register `n` is
    /// `fpr[n]`; double register `n` (even) is `fpr[n]` (low word) and
    /// `fpr[n + 1]` (high word), as on a little-endian host.
    pub floating_point_register: [u32; 32],
}

impl Registers {
    /// Coprocessor 0 register `n`.
    ///
    /// # Panics
    ///
    /// Panics if `n` is 32 or more.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::registers::{Registers, COPROCESSOR_0_STATUS};
    /// let mut registers: Registers = Registers::default();
    /// registers.set_coprocessor_0(COPROCESSOR_0_STATUS, 0x10);
    /// assert_eq!(registers.coprocessor_0(COPROCESSOR_0_STATUS), 0x10);
    /// ```
    pub fn coprocessor_0(&self, n: usize) -> i32 {
        self.cop[0][n]
    }

    /// Set coprocessor 0 register `n`.
    ///
    /// The value is stored as given: the write masks (`STATUS_MASK` and the
    /// others) are applied by the instructions that write these registers.
    ///
    /// # Panics
    ///
    /// Panics if `n` is 32 or more.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::registers::{Registers, COPROCESSOR_0_COUNT};
    /// let mut registers: Registers = Registers::default();
    /// registers.set_coprocessor_0(COPROCESSOR_0_COUNT, 3);
    /// assert_eq!(registers.cop[0][COPROCESSOR_0_COUNT], 3);
    /// ```
    pub fn set_coprocessor_0(&mut self, n: usize, value: i32) {
        self.cop[0][n] = value;
    }

    /// The exception code field of Cause.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::registers::{Registers, COPROCESSOR_0_CAUSE};
    /// let mut registers: Registers = Registers::default();
    /// // Code 12 (arithmetic overflow) sits in bits 2..6 of Cause.
    /// registers.set_coprocessor_0(COPROCESSOR_0_CAUSE, 12 << 2);
    /// assert_eq!(registers.exception_code(), 12);
    /// ```
    pub fn exception_code(&self) -> u32 {
        (self.coprocessor_0(COPROCESSOR_0_CAUSE) as u32 & CAUSE_EXCCODE) >> 2
    }

    /// The FPU control and status register.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::registers::Registers;
    /// let mut registers: Registers = Registers::default();
    /// assert_eq!(registers.floating_point_control_status_register(), 0);
    /// registers.set_floating_point_condition_code(0, 1);
    /// assert_eq!(registers.floating_point_control_status_register(), 1 << 23);
    /// ```
    pub fn floating_point_control_status_register(&self) -> i32 {
        self.cop[1][FLOATING_POINT_CONTROL_STATUS_REGISTER_NUMBER]
    }

    /// Single-precision register `n` (`FPR_S`).  A register number past
    /// 31 (the assembler does not check `$f40`) reads as 0.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::registers::Registers;
    /// let mut registers: Registers = Registers::default();
    /// registers.set_floating_point_register_single(2, 1.5);
    /// assert_eq!(registers.floating_point_register_single(2), 1.5);
    /// assert_eq!(registers.floating_point_register_single(40), 0.0);
    /// ```
    pub fn floating_point_register_single(&self, n: usize) -> f32 {
        f32::from_bits(self.floating_point_register_word(n) as u32)
    }

    /// Set single-precision register `n` (`SET_FPR_S`).
    ///
    /// A register number past 31 is ignored.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::registers::Registers;
    /// let mut registers: Registers = Registers::default();
    /// registers.set_floating_point_register_single(0, 1.0);
    /// assert_eq!(registers.floating_point_register[0], 0x3f80_0000);
    /// ```
    pub fn set_floating_point_register_single(&mut self, n: usize, value: f32) {
        self.set_floating_point_register_word(n, value.to_bits() as i32);
    }

    /// Register `n` read as a 32-bit integer (`FPR_W`).
    ///
    /// A register number past 31 reads as 0.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::registers::Registers;
    /// let mut registers: Registers = Registers::default();
    /// registers.floating_point_register[4] = 0xffff_fffe;
    /// assert_eq!(registers.floating_point_register_word(4), -2);
    /// assert_eq!(registers.floating_point_register_word(32), 0);
    /// ```
    pub fn floating_point_register_word(&self, n: usize) -> i32 {
        self.floating_point_register
            .get(n)
            .map_or(0, |bits: &u32| *bits as i32)
    }

    /// Set register `n` from a 32-bit integer (`SET_FPR_W`).
    ///
    /// A register number past 31 is ignored.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::registers::Registers;
    /// let mut registers: Registers = Registers::default();
    /// registers.set_floating_point_register_word(4, -2);
    /// assert_eq!(registers.floating_point_register[4], 0xffff_fffe);
    /// registers.set_floating_point_register_word(32, 7);
    /// assert_eq!(registers.floating_point_register, {
    ///     let mut expected: [u32; 32] = [0; 32];
    ///     expected[4] = 0xffff_fffe;
    ///     expected
    /// });
    /// ```
    pub fn set_floating_point_register_word(&mut self, n: usize, value: i32) {
        if let Some(slot) = self.floating_point_register.get_mut(n) {
            *slot = value as u32;
        }
    }

    /// Double register `n / 2` with no check that `n` is even (the C
    /// engine's `fp_double_view[n / 2]`, used by `print_double`).
    ///
    /// A pair past register 31 reads as 0 bits.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::registers::Registers;
    /// let mut registers: Registers = Registers::default();
    /// // 1.0 is 0x3ff00000_00000000: the high word goes in the odd register.
    /// registers.floating_point_register[2] = 0;
    /// registers.floating_point_register[3] = 0x3ff0_0000;
    /// assert_eq!(registers.double_view(1), 1.0);
    /// assert_eq!(registers.double_view(16), 0.0);
    /// ```
    pub fn double_view(&self, index: usize) -> f64 {
        let low: u64 = u64::from(*self.floating_point_register.get(2 * index).unwrap_or(&0));
        let high: u64 = u64::from(
            *self
                .floating_point_register
                .get(2 * index + 1)
                .unwrap_or(&0),
        );
        f64::from_bits((high << 32) | low)
    }

    /// Set double register `n / 2` with no check that `n` is even.
    ///
    /// A pair past register 31 is ignored.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::registers::Registers;
    /// let mut registers: Registers = Registers::default();
    /// registers.set_double_view(1, 1.0);
    /// assert_eq!(registers.floating_point_register[2], 0);
    /// assert_eq!(registers.floating_point_register[3], 0x3ff0_0000);
    /// ```
    pub fn set_double_view(&mut self, index: usize, value: f64) {
        let bits: u64 = value.to_bits();
        if 2 * index + 1 < self.floating_point_register.len() {
            self.floating_point_register[2 * index] = bits as u32;
            self.floating_point_register[2 * index + 1] = (bits >> 32) as u32;
        }
    }

    /// Double-precision register `n` (`FPR_D`).  An odd register number
    /// is a run-time error that stops the program, as in the C engine.
    ///
    /// # Panics
    ///
    /// Unwinds with [`run_error`] when `n` is odd.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::registers::Registers;
    /// let mut registers: Registers = Registers::default();
    /// registers.set_floating_point_register_double(12, -2.5);
    /// assert_eq!(registers.floating_point_register_double(12), -2.5);
    /// // The same 64 bits, seen as two single registers' words.
    /// assert_eq!(registers.floating_point_register_word(12), 0);
    /// assert_eq!(registers.floating_point_register_word(13) as u32, 0xc004_0000);
    /// ```
    pub fn floating_point_register_double(&self, n: usize) -> f64 {
        if n & 1 != 0 {
            run_error("Odd FP double register number\n");
        }
        self.double_view(n / 2)
    }

    /// Set double-precision register `n` (`SET_FPR_D`).
    ///
    /// # Panics
    ///
    /// Unwinds with [`run_error`] when `n` is odd.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::registers::Registers;
    /// let mut registers: Registers = Registers::default();
    /// registers.set_floating_point_register_double(0, 1.0);
    /// assert_eq!(registers.double_view(0), 1.0);
    /// ```
    pub fn set_floating_point_register_double(&mut self, n: usize, value: f64) {
        if n & 1 != 0 {
            run_error("Odd FP double register number\n");
        }
        self.set_double_view(n / 2, value);
    }

    /// The FCSR bit of floating-point condition code `n`: code 0 is bit
    /// 23, codes 1..7 are bits 25..31; any other `n` means code 0.
    ///
    /// ```text
    /// 0   0x0080_0000   bit 23
    /// 1   0x0200_0000   bit 25
    /// 7   0x8000_0000   bit 31
    /// 8   0x0080_0000   out of range, so code 0
    /// ```
    fn condition_code_mask(n: i32) -> u32 {
        if n == 0 || n > 7 {
            1 << 23
        } else {
            1 << (25 + n - 1)
        }
    }

    /// Condition code `n`, 0 or 1 (`fcc`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::registers::Registers;
    /// let mut registers: Registers = Registers::default();
    /// assert_eq!(registers.floating_point_condition_code(1), 0);
    /// registers.set_floating_point_condition_code(1, 1);
    /// assert_eq!(registers.floating_point_condition_code(1), 1);
    /// assert_eq!(registers.floating_point_condition_code(0), 0);
    /// ```
    pub fn floating_point_condition_code(&self, n: i32) -> i32 {
        i32::from(
            self.floating_point_control_status_register() as u32 & Self::condition_code_mask(n)
                != 0,
        )
    }

    /// Set condition code `n` to `value` (`set_floating_point_condition_code`).
    ///
    /// Any `value` other than 0 sets the bit.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::registers::Registers;
    /// let mut registers: Registers = Registers::default();
    /// registers.set_floating_point_condition_code(0, 1);
    /// registers.set_floating_point_condition_code(7, 5);
    /// assert_eq!(registers.floating_point_control_status_register() as u32, 0x8080_0000);
    /// registers.set_floating_point_condition_code(7, 0);
    /// assert_eq!(registers.floating_point_control_status_register() as u32, 0x0080_0000);
    /// ```
    pub fn set_floating_point_condition_code(&mut self, n: i32, value: i32) {
        let floating_point_control_status_register: u32 =
            self.floating_point_control_status_register() as u32;
        let updated: u32 = if value == 0 {
            floating_point_control_status_register & !Self::condition_code_mask(n)
        } else {
            floating_point_control_status_register | Self::condition_code_mask(n)
        };
        self.cop[1][FLOATING_POINT_CONTROL_STATUS_REGISTER_NUMBER] = updated as i32;
    }
}

/// Unit tests for the private helpers.
#[cfg(test)]
mod tests {
    use super::*;

    /// Code 0 is bit 23, codes 1 to 7 are bits 25 to 31, others mean code 0.
    #[test]
    fn condition_code_mask_places_each_code() {
        assert_eq!(Registers::condition_code_mask(0), 0x0080_0000);
        assert_eq!(Registers::condition_code_mask(1), 0x0200_0000);
        assert_eq!(Registers::condition_code_mask(7), 0x8000_0000);
        assert_eq!(Registers::condition_code_mask(8), 0x0080_0000);
    }
}
