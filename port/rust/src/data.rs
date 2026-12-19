//! Placing data: the data directives' store helpers (`data.c`).
//!
//! The assembler keeps a "next datum" address for the user data segment
//! and one for the kernel data segment.  `.word`, `.half`, `.float` and
//! `.double` first align it to their size (unless `.align 0` turned that
//! off), then store their values there and move it on.
//!
//! The first 64K of the user data segment is the small-data area, which
//! `$gp` points into the middle of, so a 16-bit offset off `$gp` reaches
//! all of it; user data starts after it.
//!
//! # Examples
//!
//! A `.word` after a `.byte` skips to the next multiple of 4:
//!
//! ```
//! use spimulator::machine::Machine;
//!
//! let mut machine: Machine = Machine::new();
//! machine.initialize_world(None, false);
//! let start: u32 = machine.current_data_location();
//! assert_eq!(start, 0x1001_0000);
//! machine.parser_initialize(b".data\n.byte 1\n.word 2\n".to_vec(), b"example.s");
//! let errors: i32 = machine.parse_file();
//! assert_eq!(errors, 0);
//! assert_eq!(machine.memory_read_byte(start), 1);
//! assert_eq!(machine.memory_read_word(start + 4), 2);
//! assert_eq!(machine.current_data_location(), start + 8);
//! ```

use crate::machine::Machine;
use crate::registers::GLOBAL_POINTER_REGISTER;

impl Machine {
    /// Send data to the kernel or the user data segment (`.kdata` and
    /// `.data`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::KERNEL_DATA_BOTTOM;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// machine.user_kernel_data_segment(true);
    /// assert_eq!(machine.current_data_location(), KERNEL_DATA_BOTTOM);
    /// machine.user_kernel_data_segment(false);
    /// assert_eq!(machine.current_data_location(), 0x1001_0000);
    /// ```
    pub fn user_kernel_data_segment(&mut self, to_kernel: bool) {
        self.asm.data_in_kernel = to_kernel;
    }

    /// After a file: back to user data, alignment on.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.user_kernel_data_segment(true);
    /// machine.align_data(0);
    /// machine.end_of_assembly_file();
    /// assert!(!machine.asm.data_in_kernel);
    /// assert!(machine.asm.data_auto_align);
    /// ```
    pub fn end_of_assembly_file(&mut self) {
        self.asm.data_in_kernel = false;
        self.asm.data_auto_align = true;
    }

    /// Start the user data segment at `addr`, after the 64K small-data
    /// area, and point `$gp` at the middle of that area
    /// (`data_begins_at_point`).  On the bare machine there is no
    /// small-data area: data starts at `address` and `$gp` is left alone.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::DATA_BOTTOM;
    /// use spimulator::registers::GLOBAL_POINTER_REGISTER;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.data_begins_at_point(DATA_BOTTOM);
    /// assert_eq!(machine.current_data_location(), 0x1001_0000);
    /// assert_eq!(
    ///     machine.registers.general_purpose_registers[GLOBAL_POINTER_REGISTER],
    ///     0x1000_8000
    /// );
    ///
    /// let mut bare: Machine = Machine::new();
    /// bare.options.bare_machine = true;
    /// bare.data_begins_at_point(DATA_BOTTOM);
    /// assert_eq!(bare.current_data_location(), DATA_BOTTOM);
    /// assert_eq!(bare.registers.general_purpose_registers[GLOBAL_POINTER_REGISTER], 0);
    /// ```
    pub fn data_begins_at_point(&mut self, address: u32) {
        if self.options.bare_machine {
            self.asm.next_data_location = address;
        } else {
            self.mem.global_pointer_midpoint = address + 32 * 1024;
            self.registers.general_purpose_registers[GLOBAL_POINTER_REGISTER] =
                self.mem.global_pointer_midpoint as i32;
            self.asm.next_data_location = address + 64 * 1024;
        }
    }

    /// Start the kernel data segment at `address`.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::KERNEL_DATA_BOTTOM;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.kernel_data_begins_at_point(KERNEL_DATA_BOTTOM);
    /// machine.user_kernel_data_segment(true);
    /// assert_eq!(machine.current_data_location(), KERNEL_DATA_BOTTOM);
    /// ```
    pub fn kernel_data_begins_at_point(&mut self, address: u32) {
        self.asm.next_kernel_data_location = address;
    }

    /// Advance the data address to a multiple of `2^alignment` and move
    /// this line's labels along (`align_data`).  `.align 0` turns the
    /// automatic alignment off instead.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// machine.store_byte(1);
    /// assert_eq!(machine.current_data_location(), 0x1001_0001);
    /// machine.align_data(2);
    /// assert_eq!(machine.current_data_location(), 0x1001_0004);
    /// // Already a multiple of 4: nothing moves.
    /// machine.align_data(2);
    /// assert_eq!(machine.current_data_location(), 0x1001_0004);
    /// machine.align_data(0);
    /// assert!(!machine.asm.data_auto_align);
    /// ```
    pub fn align_data(&mut self, alignment: i32) {
        if alignment == 0 {
            self.asm.data_auto_align = false;
            return;
        }
        let round = |program_counter: u32| -> u32 {
            program_counter
                .wrapping_add(1u32.wrapping_shl(alignment as u32))
                .wrapping_sub(1)
                & 0xffff_ffffu32.wrapping_shl(alignment as u32)
        };
        if self.asm.data_in_kernel {
            self.asm.next_kernel_data_location = round(self.asm.next_kernel_data_location);
            self.fix_current_label_address(self.asm.next_kernel_data_location);
        } else {
            self.asm.next_data_location = round(self.asm.next_data_location);
            self.fix_current_label_address(self.asm.next_data_location);
        }
    }

    /// Align the data address unless `.align 0` turned that off.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// machine.store_byte(1);
    /// machine.set_data_alignment(1);
    /// assert_eq!(machine.current_data_location(), 0x1001_0002);
    /// machine.store_byte(1);
    /// machine.align_data(0);
    /// machine.set_data_alignment(2);
    /// assert_eq!(machine.current_data_location(), 0x1001_0003);
    /// ```
    pub fn set_data_alignment(&mut self, alignment: i32) {
        if self.asm.data_auto_align {
            self.align_data(alignment);
        }
    }

    /// Turn automatic alignment back on (`.data`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.align_data(0);
    /// assert!(!machine.asm.data_auto_align);
    /// machine.enable_data_alignment();
    /// assert!(machine.asm.data_auto_align);
    /// ```
    pub fn enable_data_alignment(&mut self) {
        self.asm.data_auto_align = true;
    }

    /// Set the data address (`.data ADDR`) of the segment data is going
    /// to.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.set_data_location(0x1001_0100);
    /// assert_eq!(machine.asm.next_data_location, 0x1001_0100);
    /// machine.user_kernel_data_segment(true);
    /// machine.set_data_location(0x9000_0200);
    /// assert_eq!(machine.asm.next_kernel_data_location, 0x9000_0200);
    /// assert_eq!(machine.asm.next_data_location, 0x1001_0100);
    /// ```
    pub fn set_data_location(&mut self, address: u32) {
        if self.asm.data_in_kernel {
            self.asm.next_kernel_data_location = address;
        } else {
            self.asm.next_data_location = address;
        }
    }

    /// The address of the next datum (`current_data_location`), in the
    /// kernel or the user data segment, whichever data is going to.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// assert_eq!(machine.current_data_location(), 0x1001_0000);
    /// machine.store_word(5);
    /// assert_eq!(machine.current_data_location(), 0x1001_0004);
    /// ```
    pub fn current_data_location(&self) -> u32 {
        if self.asm.data_in_kernel {
            self.asm.next_kernel_data_location
        } else {
            self.asm.next_data_location
        }
    }

    /// Move the data address on by `delta` bytes, growing the segment in
    /// 64K steps if it runs past the end (`increment_data_location`).
    ///
    /// # Panics
    ///
    /// Unwinds with a run error when the segment would grow past its
    /// limit (`-ldata`, `-lkdata`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// machine.increment_data_location(12);
    /// assert_eq!(machine.current_data_location(), 0x1001_000c);
    /// // The segment is 256K by default; stepping past its end adds 64K.
    /// assert_eq!(machine.mem.data_top, 0x1004_0000);
    /// machine.set_data_location(0x1003_fffc);
    /// machine.increment_data_location(8);
    /// assert_eq!(machine.mem.data_top, 0x1005_0000);
    /// ```
    pub fn increment_data_location(&mut self, delta: i32) {
        let round_64k = |bytes: u32| -> i32 { (bytes.wrapping_add(0xffff) & !0xffff) as i32 };
        if self.asm.data_in_kernel {
            self.asm.next_kernel_data_location = self
                .asm
                .next_kernel_data_location
                .wrapping_add(delta as u32);
            if self.mem.kernel_data_top <= self.asm.next_kernel_data_location {
                let missing: u32 =
                    self.asm.next_kernel_data_location - self.mem.kernel_data_top + 1;
                self.expand_kernel_data(round_64k(missing));
            }
        } else {
            self.asm.next_data_location = self.asm.next_data_location.wrapping_add(delta as u32);
            if self.mem.data_top <= self.asm.next_data_location {
                let missing: u32 = self.asm.next_data_location - self.mem.data_top + 1;
                self.expand_data(round_64k(missing));
            }
        }
    }

    /// Store a string, and a NUL after it for `.asciiz` (`store_string`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// let at: u32 = machine.current_data_location();
    /// machine.store_string(b"hi", true);
    /// assert_eq!(machine.mem.bytes_from(at).map(|bytes: &[u8]| &bytes[..3]), Some(&b"hi\0"[..]));
    /// assert_eq!(machine.current_data_location(), at + 3);
    /// machine.store_string(b"!", false);
    /// assert_eq!(machine.current_data_location(), at + 4);
    /// ```
    pub fn store_string(&mut self, bytes: &[u8], null_terminate: bool) {
        let at: u32 = self.current_data_location();
        self.asm.data_store_depth += 1;
        for &byte in bytes {
            self.store_byte(i32::from(byte as i8));
        }
        if null_terminate {
            self.store_byte(0);
        }
        self.asm.data_store_depth -= 1;
        if self.asm.data_store_depth == 0 {
            self.listing_data_string(at, bytes.len(), null_terminate);
        }
    }

    /// Store the low byte of `value` at the data address and move the
    /// address on by 1 (`store_byte`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// let at: u32 = machine.current_data_location();
    /// machine.store_byte(0x1ff);
    /// // Only the low byte is kept; a load sign-extends it.
    /// assert_eq!(machine.memory_read_byte(at), -1);
    /// assert_eq!(machine.current_data_location(), at + 1);
    /// ```
    pub fn store_byte(&mut self, value: i32) {
        let at: u32 = self.current_data_location();
        self.memory_write_byte(at, value);
        self.increment_data_location(1);
        if self.asm.data_store_depth == 0 {
            self.listing_data_byte(at, value);
        }
    }

    /// Store a halfword; at an odd address, as two bytes (`store_half`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// let at: u32 = machine.current_data_location();
    /// machine.store_half(0x1234);
    /// assert_eq!(machine.memory_read_half(at), 0x1234);
    /// machine.store_byte(0);
    /// // At the odd address `at + 3`, low byte first.
    /// machine.store_half(0x5678);
    /// assert_eq!(machine.memory_read_byte(at + 3), 0x78);
    /// assert_eq!(machine.memory_read_byte(at + 4), 0x56);
    /// assert_eq!(machine.current_data_location(), at + 5);
    /// ```
    pub fn store_half(&mut self, value: i32) {
        let at: u32 = self.current_data_location();
        let outer: bool = self.asm.data_store_depth == 0;
        self.asm.data_store_depth += 1;
        if at & 1 != 0 {
            self.store_byte(value & 0xff);
            self.store_byte((value >> 8) & 0xff);
        } else {
            self.memory_write_half(at, value);
            self.increment_data_location(2);
        }
        self.asm.data_store_depth -= 1;
        if outer {
            self.listing_data_half(at, value);
        }
    }

    /// Store a word; at an unaligned address, as two halves (`store_word`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// let at: u32 = machine.current_data_location();
    /// machine.store_word(-2);
    /// assert_eq!(machine.memory_read_word(at), -2);
    /// machine.store_half(0);
    /// // At `at + 6`, which is not a multiple of 4, low half first.
    /// machine.store_word(0x1122_3344);
    /// assert_eq!(machine.memory_read_half(at + 6), 0x3344);
    /// assert_eq!(machine.memory_read_half(at + 8), 0x1122);
    /// assert_eq!(machine.current_data_location(), at + 10);
    /// ```
    pub fn store_word(&mut self, value: i32) {
        let at: u32 = self.current_data_location();
        let outer: bool = self.asm.data_store_depth == 0;
        self.asm.data_store_depth += 1;
        if at & 3 != 0 {
            self.store_half(value & 0xffff);
            self.store_half((value >> 16) & 0xffff);
        } else {
            self.memory_write_word(at, value);
            self.increment_data_location(4);
        }
        self.asm.data_store_depth -= 1;
        if outer {
            self.listing_data_word(at, value);
        }
    }

    /// Store a double as its two words, low word first (`store_double`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// let at: u32 = machine.current_data_location();
    /// // 1.0 is 0x3ff00000_00000000.
    /// machine.store_double(1.0);
    /// assert_eq!(machine.memory_read_word(at), 0);
    /// assert_eq!(machine.memory_read_word(at + 4), 0x3ff0_0000);
    /// assert_eq!(machine.current_data_location(), at + 8);
    /// ```
    pub fn store_double(&mut self, value: f64) {
        let at: u32 = self.current_data_location();
        let outer: bool = self.asm.data_store_depth == 0;
        self.asm.data_store_depth += 1;
        let bits: u64 = value.to_bits();
        let (low, high): (i32, i32) = (bits as i32, (bits >> 32) as i32);
        if at & 7 != 0 {
            self.store_word(low);
            self.store_word(high);
        } else {
            self.memory_write_word(self.current_data_location(), low);
            self.increment_data_location(4);
            self.memory_write_word(self.current_data_location(), high);
            self.increment_data_location(4);
        }
        self.asm.data_store_depth -= 1;
        if outer {
            self.listing_data_double(at, value);
        }
    }

    /// Store a float, rounded from the literal's double (`store_float`).
    /// No listing line is written for it.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// let at: u32 = machine.current_data_location();
    /// // 1.5 is 0x3fc00000 in single precision.
    /// machine.store_float(1.5);
    /// assert_eq!(machine.memory_read_word(at), 0x3fc0_0000);
    /// machine.store_float(0.1);
    /// assert_eq!(machine.memory_read_word(at + 4) as u32, 0.1_f32.to_bits());
    /// assert_eq!(machine.current_data_location(), at + 8);
    /// ```
    pub fn store_float(&mut self, value: f64) {
        let bits: i32 = (value as f32).to_bits() as i32;
        let at: u32 = self.current_data_location();
        if at & 3 != 0 {
            self.store_half(bits & 0xffff);
            self.store_half((bits >> 16) & 0xffff);
        } else {
            self.memory_write_word(at, bits);
            self.increment_data_location(4);
        }
    }
}
