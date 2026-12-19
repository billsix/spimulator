//! Memory: the five segments, loads and stores, and the memory-mapped
//! console (`memory.c`, `include/memory.h`).
//!
//! The simulated address space has five pieces:
//!
//! | segment     | starts at    | holds                                  |
//! |-------------|--------------|----------------------------------------|
//! | text        | `0x00400000` | the program's instructions             |
//! | data        | `0x10000000` | static data; grows with `sbrk`         |
//! | stack       | below `0x80000000` | grows down automatically         |
//! | kernel text | `0x80000000` | the exception handler                  |
//! | kernel data | `0x90000000` | the exception handler's data           |
//!
//! Any other address is an error, except the four memory-mapped console
//! registers at `0xffff0000`.  Words are stored little-endian, as on the
//! hosts the C engine runs on.
//!
//! # Examples
//!
//! ```
//! use spimulator::machine::Machine;
//! use spimulator::memory::{DATA_BOTTOM, STACK_TOP};
//!
//! let mut machine: Machine = Machine::new();
//! machine.initialize_world(None, false);
//! machine.memory_write_word(DATA_BOTTOM, 0x1122_3344);
//! // Little-endian: the low byte is at the lowest address.
//! assert_eq!(machine.memory_read_byte(DATA_BOTTOM), 0x44);
//! assert_eq!(machine.memory_read_half(DATA_BOTTOM + 2), 0x1122);
//! // The stack and the data segment are separate pieces.
//! machine.memory_write_word(STACK_TOP - 4, -1);
//! assert_eq!(machine.memory_read_word(STACK_TOP - 4), -1);
//! assert_eq!(machine.memory_read_word(DATA_BOTTOM), 0x1122_3344);
//! ```

use crate::instruction::{InstRef, Instruction};
use crate::machine::{error, fatal_error, run_error, Machine};
use crate::run::ExceptionCode;

/// Bottom of the user text segment.
pub const TEXT_BOTTOM: u32 = 0x0040_0000;
/// Bottom of the user data segment.
pub const DATA_BOTTOM: u32 = 0x1000_0000;
/// One past the top of the stack segment.
pub const STACK_TOP: u32 = 0x8000_0000;
/// Bottom of the kernel text segment.
pub const KERNEL_TEXT_BOTTOM: u32 = 0x8000_0000;
/// Bottom of the kernel data segment.
pub const KERNEL_DATA_BOTTOM: u32 = 0x9000_0000;
/// Bottom of the memory-mapped IO area.
pub const MEMORY_MAPPED_IO_BOTTOM: u32 = 0xffff_0000;

/// The receiver control register (a character is ready).
pub const RECEIVER_CONTROL_ADDRESS: u32 = 0xffff_0000;
/// The receiver data register.
pub const RECEIVER_BUFFER_ADDRESS: u32 = 0xffff_0004;
/// The transmitter control register (ready to print).
pub const TRANSMITTER_CONTROL_ADDRESS: u32 = 0xffff_0008;
/// The transmitter data register.
pub const TRANSMITTER_BUFFER_ADDRESS: u32 = 0xffff_000c;

/// Control register bit: ready.
const READY: u32 = 0x1;
/// Control register bit: interrupt enable.
const INTERRUPT_ENABLE: u32 = 0x2;
/// Hardware interrupt level of the receiver.
const RECEIVER_INTERRUPT_LEVEL: u32 = 3;
/// Hardware interrupt level of the transmitter.
const TRANSMITTER_INTERRUPT_LEVEL: u32 = 2;
/// IO intervals a received character stays in the buffer.
const RECEIVER_INTERVAL: i32 = 100;
/// IO intervals it takes to print a character.
const TRANSMITTER_LATENCY: i32 = 100;

/// The memory of the machine.
///
/// # Examples
///
/// ```
/// use spimulator::machine::Machine;
/// use spimulator::memory::{DATA_BOTTOM, STACK_TOP, TEXT_BOTTOM};
///
/// let mut machine: Machine = Machine::new();
/// machine.initialize_world(None, false);
/// // The default sizes: 256K of text and of data, 64K of stack.
/// assert_eq!(machine.mem.text_top, TEXT_BOTTOM + 256 * 1024);
/// assert_eq!(machine.mem.text.len(), 64 * 1024);
/// assert_eq!(machine.mem.data_top, DATA_BOTTOM + 256 * 1024);
/// assert_eq!(machine.mem.stack_bottom, STACK_TOP - 64 * 1024);
/// ```
#[derive(Debug, Default)]
pub struct Memory {
    /// The user text segment: one slot per word, an instruction or empty.
    pub text: Vec<Option<InstRef>>,
    /// One past the last text address.
    pub text_top: u32,
    /// The user data segment.
    pub data: Vec<u8>,
    /// One past the last data address.
    pub data_top: u32,
    /// The largest the data segment may grow.
    pub data_limit: i32,
    /// The stack segment; `stack[0]` is the byte at `stack_bottom`.
    pub stack: Vec<u8>,
    /// The lowest stack address.
    pub stack_bottom: u32,
    /// The largest the stack may grow.
    pub stack_limit: i32,
    /// The kernel text segment.
    pub kernel_text: Vec<Option<InstRef>>,
    /// One past the last kernel text address.
    pub kernel_text_top: u32,
    /// The kernel data segment.
    pub kernel_data: Vec<u8>,
    /// One past the last kernel data address.
    pub kernel_data_top: u32,
    /// The largest the kernel data segment may grow.
    pub kernel_data_limit: i32,
    /// The middle of the small data area that `$gp` points to.
    pub global_pointer_midpoint: u32,
}

/// The memory-mapped console's registers (the statics of `memory.c`).
///
/// # Examples
///
/// The registers are read and written through the memory functions; at
/// the start the transmitter is ready and no character has arrived:
///
/// ```
/// use spimulator::machine::Machine;
/// use spimulator::memory::{RECEIVER_CONTROL_ADDRESS, TRANSMITTER_CONTROL_ADDRESS};
///
/// let mut machine: Machine = Machine::new();
/// machine.initialize_world(None, false);
/// assert_eq!(machine.memory_read_word(TRANSMITTER_CONTROL_ADDRESS), 1);
/// assert_eq!(machine.memory_read_word(RECEIVER_CONTROL_ADDRESS), 0);
/// ```
#[derive(Debug)]
pub struct MappedIo {
    /// The receiver control register: ready and interrupt-enable bits.
    receiver_control: u32,
    /// The character last received.
    receiver_buffer: i32,
    /// IO intervals before the next typed character is taken.
    receiver_buffer_full_timer: i32,
    /// The transmitter control register: ready and interrupt-enable bits.
    transmitter_control: u32,
    /// The character last printed.
    transmitter_buffer: i32,
    /// IO intervals before the transmitter is ready again.
    transmitter_buffer_full_timer: i32,
}

impl Default for MappedIo {
    /// The console at the start: the transmitter ready, no character
    /// received.
    fn default() -> Self {
        MappedIo {
            receiver_control: 0,
            receiver_buffer: 0,
            receiver_buffer_full_timer: 0,
            transmitter_control: READY,
            transmitter_buffer: 0,
            transmitter_buffer_full_timer: 0,
        }
    }
}

/// Round `value` up to a multiple of 4.
///
/// ```text
/// round_up_4(5) == 8    round_up_4(8) == 8    round_up_4(-3) == 0
/// ```
fn round_up_4(value: i32) -> i32 {
    value.wrapping_add(3) & !3
}

/// A segment size as a byte count (a negative size is empty).
fn size_of(bytes: i32) -> usize {
    usize::try_from(bytes).unwrap_or(0)
}

/// A little-endian word from the four bytes of `segment` at `offset`.
///
/// ```text
/// read_little_endian_32(&[0x44, 0x33, 0x22, 0x11], 0) == 0x11223344
/// ```
fn read_little_endian_32(segment: &[u8], offset: usize) -> i32 {
    let bytes: [u8; 4] = [
        segment[offset],
        segment[offset + 1],
        segment[offset + 2],
        segment[offset + 3],
    ];
    i32::from_le_bytes(bytes)
}

impl Memory {
    /// Allocate every segment, empty (`make_memory`).  The sizes are in
    /// bytes.  The data segment is at least the 64K small-data area, and
    /// the data, stack and kernel data sizes are rounded up to a multiple
    /// of 4.
    ///
    /// A text segment smaller than one word, or a kernel text segment too
    /// small to hold the exception handler's entry at `0x80000180`, is a
    /// fatal error: the process ends with status 255.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::memory::{Memory, DATA_BOTTOM, STACK_TOP};
    ///
    /// let memory: Memory = Memory::new(1024, 10, 1 << 20, 4096, 1 << 20, 1024, 4096, 1 << 20);
    /// assert_eq!(memory.text.len(), 256);
    /// assert!(memory.text.iter().all(Option::is_none));
    /// assert_eq!(memory.data.len(), 65536);
    /// assert_eq!(memory.data_top, DATA_BOTTOM + 65536);
    /// assert_eq!(memory.stack_bottom, STACK_TOP - 4096);
    /// assert_eq!(memory.kernel_text.len(), 256);
    /// ```
    #[allow(clippy::too_many_arguments)]
    pub fn new(
        text_size: i32,
        data_size: i32,
        data_limit: i32,
        stack_size: i32,
        stack_limit: i32,
        kernel_text_size: i32,
        kernel_data_size: i32,
        kernel_data_limit: i32,
    ) -> Memory {
        // A text segment that can hold no instruction, or a kernel text
        // segment that stops short of the exception vector, would make every
        // exception jump outside its segment, and the run would loop.
        if text_size < 4 {
            fatal_error(&format!(
                "-stext {text_size}: the text segment needs at least one word (4 bytes)\n"
            ));
        }
        if kernel_text_size < 0x180 + 4 {
            fatal_error(&format!(
                "-sktext {kernel_text_size}: the kernel text segment must hold the exception \
                 handler at 0x80000180 (at least 388 bytes)\n"
            ));
        }
        // The data segment holds at least the 64K small-data area.
        let data_size: i32 = round_up_4(data_size.max(65536));
        let stack_size: i32 = round_up_4(stack_size);
        let kernel_data_size: i32 = round_up_4(kernel_data_size);
        let text_slots: usize = size_of(text_size).div_ceil(4);
        let kernel_text_slots: usize = size_of(kernel_text_size).div_ceil(4);
        Memory {
            text: vec![None; text_slots],
            text_top: TEXT_BOTTOM.wrapping_add(text_size as u32),
            data: vec![0; size_of(data_size)],
            data_top: DATA_BOTTOM.wrapping_add(data_size as u32),
            data_limit,
            stack: vec![0; size_of(stack_size)],
            stack_bottom: STACK_TOP.wrapping_sub(stack_size as u32),
            stack_limit,
            kernel_text: vec![None; kernel_text_slots],
            kernel_text_top: KERNEL_TEXT_BOTTOM.wrapping_add(kernel_text_size as u32),
            kernel_data: vec![0; size_of(kernel_data_size)],
            kernel_data_top: KERNEL_DATA_BOTTOM.wrapping_add(kernel_data_size as u32),
            kernel_data_limit,
            global_pointer_midpoint: 0,
        }
    }

    /// The data segment, the stack or the kernel data segment holding
    /// `address`, and the offset of `address` in it; `None` for an address
    /// in no such segment.
    fn data_segment(&self, address: u32) -> Option<(&[u8], usize)> {
        if (DATA_BOTTOM..self.data_top).contains(&address) {
            Some((&self.data, (address - DATA_BOTTOM) as usize))
        } else if (self.stack_bottom..STACK_TOP).contains(&address) {
            Some((&self.stack, (address - self.stack_bottom) as usize))
        } else if (KERNEL_DATA_BOTTOM..self.kernel_data_top).contains(&address) {
            Some((&self.kernel_data, (address - KERNEL_DATA_BOTTOM) as usize))
        } else {
            None
        }
    }

    /// Like [`Memory::data_segment`], to change.
    fn data_segment_mut(&mut self, address: u32) -> Option<(&mut [u8], usize)> {
        if (DATA_BOTTOM..self.data_top).contains(&address) {
            Some((&mut self.data, (address - DATA_BOTTOM) as usize))
        } else if (self.stack_bottom..STACK_TOP).contains(&address) {
            Some((&mut self.stack, (address - self.stack_bottom) as usize))
        } else if (KERNEL_DATA_BOTTOM..self.kernel_data_top).contains(&address) {
            Some((
                &mut self.kernel_data,
                (address - KERNEL_DATA_BOTTOM) as usize,
            ))
        } else {
            None
        }
    }

    /// The text slot of `address` (word aligned), user or kernel; `None`
    /// for an unaligned address or one outside both text segments.
    fn text_slot(&self, address: u32) -> Option<&Option<InstRef>> {
        if address & 3 != 0 {
            None
        } else if (TEXT_BOTTOM..self.text_top).contains(&address) {
            self.text.get(((address - TEXT_BOTTOM) >> 2) as usize)
        } else if (KERNEL_TEXT_BOTTOM..self.kernel_text_top).contains(&address) {
            self.kernel_text
                .get(((address - KERNEL_TEXT_BOTTOM) >> 2) as usize)
        } else {
            None
        }
    }

    /// Like [`Memory::text_slot`], to change.
    fn text_slot_mut(&mut self, address: u32) -> Option<&mut Option<InstRef>> {
        if address & 3 != 0 {
            None
        } else if (TEXT_BOTTOM..self.text_top).contains(&address) {
            self.text.get_mut(((address - TEXT_BOTTOM) >> 2) as usize)
        } else if (KERNEL_TEXT_BOTTOM..self.kernel_text_top).contains(&address) {
            self.kernel_text
                .get_mut(((address - KERNEL_TEXT_BOTTOM) >> 2) as usize)
        } else {
            None
        }
    }

    /// The bytes from `address` to the end of the segment that holds it,
    /// for the syscalls that read memory directly (`memory_reference`).
    /// `None` outside the data, stack and kernel data segments.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::{DATA_BOTTOM, STACK_TOP, TEXT_BOTTOM};
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// machine.memory_write_word(DATA_BOTTOM + 4, 0x000a_6948);
    /// let bytes: &[u8] = machine.mem.bytes_from(DATA_BOTTOM + 4).expect("a data address");
    /// assert_eq!(&bytes[..4], b"Hi\n\0");
    /// assert_eq!(bytes.len(), 256 * 1024 - 4);
    /// assert_eq!(machine.mem.bytes_from(STACK_TOP - 1).map(<[u8]>::len), Some(1));
    /// assert!(machine.mem.bytes_from(TEXT_BOTTOM).is_none());
    /// ```
    pub fn bytes_from(&self, address: u32) -> Option<&[u8]> {
        self.data_segment(address)
            .map(|(segment, offset): (&[u8], usize)| &segment[offset..])
    }

    /// Like [`Memory::bytes_from`], to change.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::DATA_BOTTOM;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// let bytes: &mut [u8] = machine.mem.bytes_from_mut(DATA_BOTTOM).expect("a data address");
    /// bytes[..2].copy_from_slice(b"ok");
    /// assert_eq!(machine.memory_read_byte(DATA_BOTTOM + 1), i32::from(b'k'));
    /// assert!(machine.mem.bytes_from_mut(0).is_none());
    /// ```
    pub fn bytes_from_mut(&mut self, address: u32) -> Option<&mut [u8]> {
        self.data_segment_mut(address)
            .map(|(segment, offset): (&mut [u8], usize)| &mut segment[offset..])
    }

    /// True if `address` is in some segment (`memory_reference` would
    /// succeed).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::{
    ///     DATA_BOTTOM, KERNEL_TEXT_BOTTOM, MEMORY_MAPPED_IO_BOTTOM, STACK_TOP, TEXT_BOTTOM,
    /// };
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// assert!(machine.mem.is_mapped(TEXT_BOTTOM));
    /// assert!(machine.mem.is_mapped(DATA_BOTTOM));
    /// assert!(machine.mem.is_mapped(STACK_TOP - 1));
    /// assert!(machine.mem.is_mapped(KERNEL_TEXT_BOTTOM));
    /// assert!(!machine.mem.is_mapped(0));
    /// assert!(!machine.mem.is_mapped(machine.mem.text_top));
    /// assert!(!machine.mem.is_mapped(MEMORY_MAPPED_IO_BOTTOM));
    /// ```
    pub fn is_mapped(&self, address: u32) -> bool {
        (TEXT_BOTTOM..self.text_top).contains(&address)
            || (KERNEL_TEXT_BOTTOM..self.kernel_text_top).contains(&address)
            || self.data_segment(address).is_some()
    }
}

impl Machine {
    /// Grow the data segment by `additional_bytes`, rounded up to a
    /// multiple of 4 (`expand_data`, for `sbrk` and for data directives
    /// that run past the end).
    ///
    /// # Panics
    ///
    /// Unwinds with a run error, after printing why, when
    /// `additional_bytes` is negative or the segment would pass its limit
    /// (`-ldata`).  A size that wraps negative is a fatal error instead.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::DATA_BOTTOM;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// let old_top: u32 = machine.mem.data_top;
    /// machine.expand_data(10);
    /// assert_eq!(machine.mem.data_top, old_top + 12);
    /// assert_eq!(machine.mem.data.len() as u32, old_top + 12 - DATA_BOTTOM);
    /// assert_eq!(machine.memory_read_word(old_top + 8), 0);
    /// ```
    pub fn expand_data(&mut self, additional_bytes: i32) {
        let delta: i32 = round_up_4(additional_bytes);
        let old_size: i32 = self.mem.data_top.wrapping_sub(DATA_BOTTOM) as i32;
        let new_size: i32 = old_size.wrapping_add(delta);
        if additional_bytes < 0 || new_size > self.mem.data_limit {
            error(&format!(
                "Can't expand data segment by {additional_bytes} bytes to {new_size} bytes\n"
            ));
            run_error(&format!("Use -ldata # with # > {new_size}\n"));
        }
        // The sizes are C ints: a growth that wraps negative passes the limit
        // check, and C's realloc of that size then fails.
        if new_size < 0 {
            fatal_error("realloc failed in expand_data\n");
        }
        self.mem.data.resize(size_of(new_size), 0);
        self.mem.data_top = self.mem.data_top.wrapping_add(delta as u32);
    }

    /// Grow the stack by at least `additional_bytes`, doubling it
    /// (`expand_stack`).  The stack grows down, so the old contents move
    /// to the top of the new segment.
    ///
    /// # Panics
    ///
    /// Unwinds with a run error, after printing why, when
    /// `additional_bytes` is negative or the stack would pass its limit
    /// (`-lstack`).  A size that wraps negative is a fatal error instead.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::STACK_TOP;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// machine.memory_write_word(STACK_TOP - 4, 42);
    /// assert_eq!(machine.mem.stack_bottom, STACK_TOP - 64 * 1024);
    /// machine.expand_stack(4);
    /// // Asked for 4 bytes; the stack doubled.
    /// assert_eq!(machine.mem.stack_bottom, STACK_TOP - 128 * 1024);
    /// assert_eq!(machine.memory_read_word(STACK_TOP - 4), 42);
    /// ```
    pub fn expand_stack(&mut self, additional_bytes: i32) {
        let delta: i32 = round_up_4(additional_bytes);
        let old_size: i32 = STACK_TOP.wrapping_sub(self.mem.stack_bottom) as i32;
        let new_size: i32 = old_size.wrapping_add(delta.max(old_size));
        if additional_bytes < 0 || new_size > self.mem.stack_limit {
            run_error(&format!(
                "Can't expand stack segment by {additional_bytes} bytes to {new_size} bytes.\nUse -lstack # with # > {new_size}\n"
            ));
        }
        // As in expand_data; C hands the negative int to xmalloc as a size_t.
        if new_size < 0 {
            let request: u64 = i64::from(new_size) as u64;
            fatal_error(&format!("Out of memory at request for {request} bytes.\n"));
        }
        let mut new_stack: Vec<u8> = vec![0; size_of(new_size)];
        let start: usize = size_of(new_size - old_size);
        new_stack[start..].copy_from_slice(&self.mem.stack);
        self.mem.stack = new_stack;
        self.mem.stack_bottom = self
            .mem
            .stack_bottom
            .wrapping_sub((new_size - old_size) as u32);
    }

    /// Grow the kernel data segment by `additional_bytes`, rounded up to
    /// a multiple of 4 (`expand_kernel_data`).
    ///
    /// # Panics
    ///
    /// Unwinds with a run error, after printing why, when
    /// `additional_bytes` is negative or the segment would pass its limit
    /// (`-lkdata`).  A size that wraps negative is a fatal error instead.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// let old_top: u32 = machine.mem.kernel_data_top;
    /// machine.expand_kernel_data(100);
    /// assert_eq!(machine.mem.kernel_data_top, old_top + 100);
    /// ```
    pub fn expand_kernel_data(&mut self, additional_bytes: i32) {
        let delta: i32 = round_up_4(additional_bytes);
        let old_size: i32 = self.mem.kernel_data_top.wrapping_sub(KERNEL_DATA_BOTTOM) as i32;
        let new_size: i32 = old_size.wrapping_add(delta);
        if additional_bytes < 0 || new_size > self.mem.kernel_data_limit {
            run_error(&format!(
                "Can't expand kernel data segment by {additional_bytes} bytes to {new_size} bytes.\nUse -lkdata # with # > {new_size}\n"
            ));
        }
        // As in expand_data.
        if new_size < 0 {
            fatal_error("realloc failed in expand_k_data\n");
        }
        self.mem.kernel_data.resize(size_of(new_size), 0);
        self.mem.kernel_data_top = self.mem.kernel_data_top.wrapping_add(delta as u32);
    }

    /// The text slot of `address`, read without side effects
    /// (`memory_peek_instruction`): no exception is raised and nothing grows.
    /// `None` when `address` is not an aligned location in a text segment;
    /// `Some(None)` for a slot that holds no instruction.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::{DATA_BOTTOM, TEXT_BOTTOM};
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// machine.parser_initialize(b"addu $t0, $t1, $t2\n".to_vec(), b"example.s");
    /// let errors: i32 = machine.parse_file();
    /// assert_eq!(errors, 0);
    /// assert!(matches!(machine.memory_peek_instruction(TEXT_BOTTOM), Some(Some(_))));
    /// assert!(matches!(machine.memory_peek_instruction(TEXT_BOTTOM + 4), Some(None)));
    /// assert!(machine.memory_peek_instruction(TEXT_BOTTOM + 2).is_none());
    /// assert!(machine.memory_peek_instruction(DATA_BOTTOM).is_none());
    /// assert!(!machine.exception_occurred);
    /// ```
    pub fn memory_peek_instruction(&self, address: u32) -> Option<Option<InstRef>> {
        self.mem.text_slot(address).cloned()
    }

    /// The instruction at `address`, or `None` for an empty slot
    /// (`memory_read_instruction`).  An address outside the text segments,
    /// or an unaligned one, raises a bus error and reads as the
    /// instruction 0 (a `nop`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::InstRef;
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::{DATA_BOTTOM, TEXT_BOTTOM};
    /// use spimulator::run::ExceptionCode;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// // addu $t0, $t1, $t2
    /// machine.memory_write_word(TEXT_BOTTOM, 0x012a_4021);
    /// let instruction: InstRef = machine.memory_read_instruction(TEXT_BOTTOM).expect("stored");
    /// assert_eq!(instruction.borrow().encoding, 0x012a_4021);
    /// assert!(machine.memory_read_instruction(TEXT_BOTTOM + 4).is_none());
    /// assert!(!machine.exception_occurred);
    ///
    /// let outside: InstRef = machine.memory_read_instruction(DATA_BOTTOM).expect("a nop");
    /// assert_eq!(outside.borrow().encoding, 0);
    /// assert!(machine.exception_occurred);
    /// assert_eq!(
    ///     machine.registers.exception_code(),
    ///     ExceptionCode::InstructionBusError as u32
    /// );
    /// ```
    pub fn memory_read_instruction(&mut self, address: u32) -> Option<InstRef> {
        match self.mem.text_slot(address) {
            Some(slot) => slot.clone(),
            None => {
                self.raise_exception(ExceptionCode::InstructionBusError);
                self.registers.set_coprocessor_0(
                    crate::registers::COPROCESSOR_0_BAD_VIRTUAL_ADDRESS,
                    address as i32,
                );
                Some(Instruction::decode(0).into_ref())
            }
        }
    }

    /// Put `instruction` in the text slot of `address`
    /// (`memory_write_instruction`); `None` empties the slot.  An address
    /// that is no text slot raises a bus error, and the instruction's
    /// encoding is then stored there as a data word.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::{InstRef, Instruction};
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::TEXT_BOTTOM;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// // addu $t0, $t1, $t2
    /// let instruction: InstRef = Instruction::decode(0x012a_4021).into_ref();
    /// machine.memory_write_instruction(TEXT_BOTTOM, Some(instruction));
    /// // A load from the text segment reads the instruction's encoding.
    /// assert_eq!(machine.memory_read_word(TEXT_BOTTOM), 0x012a_4021);
    /// machine.memory_write_instruction(TEXT_BOTTOM, None);
    /// assert!(machine.memory_read_instruction(TEXT_BOTTOM).is_none());
    /// ```
    pub fn memory_write_instruction(&mut self, address: u32, instruction: Option<InstRef>) {
        match self.mem.text_slot_mut(address) {
            Some(slot) => *slot = instruction,
            None => {
                self.raise_exception(ExceptionCode::InstructionBusError);
                self.registers.set_coprocessor_0(
                    crate::registers::COPROCESSOR_0_BAD_VIRTUAL_ADDRESS,
                    address as i32,
                );
                let encoding: i32 =
                    instruction.map_or(0, |instruction: InstRef| instruction.borrow().encoding);
                self.memory_write_word(address, encoding);
            }
        }
    }

    /// Load a byte, sign-extended (`memory_read_byte`).  An address outside
    /// the data segments is one of the unusual loads: a byte of the
    /// instruction in a text slot, a console register, a grown stack, or
    /// a bus error that reads as 0.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::DATA_BOTTOM;
    /// use spimulator::run::ExceptionCode;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// machine.memory_write_byte(DATA_BOTTOM, 0x80);
    /// assert_eq!(machine.memory_read_byte(DATA_BOTTOM), -128);
    /// assert!(!machine.exception_occurred);
    /// // Address 0 is in no segment.
    /// assert_eq!(machine.memory_read_byte(0), 0);
    /// assert_eq!(machine.registers.exception_code(), ExceptionCode::DataBusError as u32);
    /// ```
    pub fn memory_read_byte(&mut self, address: u32) -> i32 {
        match self.mem.data_segment(address) {
            Some((segment, offset)) => i32::from(segment[offset] as i8),
            None => self.bad_memory_read(address, 0),
        }
    }

    /// Load a halfword, sign-extended (`memory_read_half`).  An odd address
    /// raises an address error and reads as 0.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::DATA_BOTTOM;
    /// use spimulator::registers::COPROCESSOR_0_BAD_VIRTUAL_ADDRESS;
    /// use spimulator::run::ExceptionCode;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// machine.memory_write_half(DATA_BOTTOM, 0xfffe);
    /// assert_eq!(machine.memory_read_half(DATA_BOTTOM), -2);
    /// assert_eq!(machine.memory_read_half(DATA_BOTTOM + 1), 0);
    /// assert_eq!(machine.registers.exception_code(), ExceptionCode::AddressErrorLoad as u32);
    /// assert_eq!(
    ///     machine.registers.coprocessor_0(COPROCESSOR_0_BAD_VIRTUAL_ADDRESS) as u32,
    ///     DATA_BOTTOM + 1
    /// );
    /// ```
    pub fn memory_read_half(&mut self, address: u32) -> i32 {
        if address & 1 == 0 {
            if let Some((segment, offset)) = self.mem.data_segment(address) {
                let bytes: [u8; 2] = [segment[offset], segment[offset + 1]];
                return i32::from(i16::from_le_bytes(bytes));
            }
        }
        self.bad_memory_read(address, 1)
    }

    /// Load a word (`memory_read_word`).  An address that is not a multiple
    /// of 4 raises an address error and reads as 0; a load just below the
    /// stack grows the stack.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::{DATA_BOTTOM, STACK_TOP};
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// machine.memory_write_word(DATA_BOTTOM, -7);
    /// assert_eq!(machine.memory_read_word(DATA_BOTTOM), -7);
    /// // One word below the 64K stack: the stack doubles, and reads as 0.
    /// let below: u32 = machine.mem.stack_bottom - 4;
    /// assert_eq!(machine.memory_read_word(below), 0);
    /// assert_eq!(machine.mem.stack_bottom, STACK_TOP - 128 * 1024);
    /// assert!(!machine.exception_occurred);
    /// ```
    pub fn memory_read_word(&mut self, address: u32) -> i32 {
        if address & 3 == 0 {
            if let Some((segment, offset)) = self.mem.data_segment(address) {
                return read_little_endian_32(segment, offset);
            }
        }
        self.bad_memory_read(address, 3)
    }

    /// Store the low byte of `value` (`memory_write_byte`).  A store into
    /// a text slot that holds an instruction replaces that byte of its
    /// encoding and decodes the word again.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::{DATA_BOTTOM, TEXT_BOTTOM};
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// machine.memory_write_byte(DATA_BOTTOM + 3, 0x1234);
    /// assert_eq!(machine.memory_read_word(DATA_BOTTOM), 0x3400_0000);
    /// // addu $t0, $t1, $t2 becomes subu $t0, $t1, $t2 (function 0x23).
    /// machine.memory_write_word(TEXT_BOTTOM, 0x012a_4021);
    /// machine.memory_write_byte(TEXT_BOTTOM, 0x23);
    /// assert_eq!(machine.memory_read_word(TEXT_BOTTOM), 0x012a_4023);
    /// ```
    pub fn memory_write_byte(&mut self, address: u32, value: i32) {
        match self.mem.data_segment_mut(address) {
            Some((segment, offset)) => segment[offset] = value as u8,
            None => self.bad_memory_write(address, value, 0),
        }
    }

    /// Store the low half of `value` (`memory_write_half`).  An odd address
    /// raises an address error and stores nothing.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::DATA_BOTTOM;
    /// use spimulator::run::ExceptionCode;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// machine.memory_write_half(DATA_BOTTOM + 2, 0x1_abcd);
    /// assert_eq!(machine.memory_read_word(DATA_BOTTOM) as u32, 0xabcd_0000);
    /// machine.memory_write_half(DATA_BOTTOM + 5, 1);
    /// assert_eq!(machine.registers.exception_code(), ExceptionCode::AddressErrorStore as u32);
    /// assert_eq!(machine.memory_read_word(DATA_BOTTOM + 4), 0);
    /// ```
    pub fn memory_write_half(&mut self, address: u32, value: i32) {
        if address & 1 == 0 {
            if let Some((segment, offset)) = self.mem.data_segment_mut(address) {
                segment[offset..offset + 2].copy_from_slice(&(value as i16).to_le_bytes());
                return;
            }
        }
        self.bad_memory_write(address, value, 1);
    }

    /// Store a word (`memory_write_word`).  A word stored into the text
    /// segment is decoded into an instruction; an address in no segment
    /// raises a bus error.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::{DATA_BOTTOM, TEXT_BOTTOM};
    /// use spimulator::opcodes::TOKEN_ADDU_OPCODE;
    /// use spimulator::run::ExceptionCode;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// machine.memory_write_word(DATA_BOTTOM, 0x1122_3344);
    /// assert_eq!(machine.mem.data[..4], [0x44, 0x33, 0x22, 0x11]);
    /// // addu $t0, $t1, $t2
    /// machine.memory_write_word(TEXT_BOTTOM, 0x012a_4021);
    /// let opcode: i32 = machine.mem.text[0].as_ref().expect("decoded").borrow().opcode;
    /// assert_eq!(opcode, TOKEN_ADDU_OPCODE);
    /// assert!(!machine.exception_occurred);
    /// machine.memory_write_word(0x0000_0010, 1);
    /// assert_eq!(machine.registers.exception_code(), ExceptionCode::DataBusError as u32);
    /// ```
    pub fn memory_write_word(&mut self, address: u32, value: i32) {
        if address & 3 == 0 {
            if let Some((segment, offset)) = self.mem.data_segment_mut(address) {
                segment[offset..offset + 4].copy_from_slice(&value.to_le_bytes());
                return;
            }
        }
        self.bad_memory_write(address, value, 3);
    }

    /// The unusual loads (`bad_memory_read`): misaligned (an address error),
    /// from the text segment (the encoding of the instruction there), just
    /// below the stack (the stack grows), from the console registers, or
    /// from nowhere (a bus error).  `mask` is 0, 1 or 3 for a byte, half
    /// or word.  A load that raises an exception reads as 0.
    ///
    /// # Panics
    ///
    /// Unwinds with a run error for a console address that is not one of
    /// the four registers, and when the stack cannot grow.
    fn bad_memory_read(&mut self, address: u32, mask: u32) -> i32 {
        if address & mask != 0 {
            self.raise_exception(ExceptionCode::AddressErrorLoad);
            self.registers.set_coprocessor_0(
                crate::registers::COPROCESSOR_0_BAD_VIRTUAL_ADDRESS,
                address as i32,
            );
        } else if (TEXT_BOTTOM..self.mem.text_top).contains(&address) {
            let slot: Option<InstRef> =
                self.mem.text[((address - TEXT_BOTTOM) >> 2) as usize].clone();
            // A word holding no instruction reads as 0.
            let encoding: u32 = slot.map_or(0, |instruction: InstRef| {
                instruction.borrow().encoding as u32
            });
            return match mask {
                0 => ((encoding >> (8 * (address & 3))) & 0xff) as i32,
                1 => ((encoding >> (8 * (address & 2))) & 0xffff) as i32,
                _ => encoding as i32,
            };
        } else if address > self.mem.data_top
            && address < self.mem.stack_bottom
            && address > self.mem.stack_bottom.wrapping_sub(16 * 1024 * 1024)
        {
            // Within 16 MB below the stack: grow the stack.
            self.expand_stack(self.mem.stack_bottom.wrapping_sub(address).wrapping_add(4) as i32);
            return 0;
        } else if address >= MEMORY_MAPPED_IO_BOTTOM {
            return self.read_memory_mapped_io(address);
        } else {
            self.raise_exception(ExceptionCode::DataBusError);
            self.registers.set_coprocessor_0(
                crate::registers::COPROCESSOR_0_BAD_VIRTUAL_ADDRESS,
                address as i32,
            );
        }
        0
    }

    /// The unusual stores (`bad_memory_write`): misaligned, into the text
    /// segment (the word is decoded into a new instruction), just below
    /// the stack, into the console registers, or nowhere.  `mask` is 0, 1
    /// or 3 for a byte, half or word.
    ///
    /// # Panics
    ///
    /// Unwinds with a run error for a console address that is not one of
    /// the four registers, and when the stack cannot grow.
    fn bad_memory_write(&mut self, address: u32, value: i32, mask: u32) {
        if address & mask != 0 {
            self.raise_exception(ExceptionCode::AddressErrorStore);
            self.registers.set_coprocessor_0(
                crate::registers::COPROCESSOR_0_BAD_VIRTUAL_ADDRESS,
                address as i32,
            );
        } else if (TEXT_BOTTOM..self.mem.text_top).contains(&address) {
            let index: usize = ((address - TEXT_BOTTOM) >> 2) as usize;
            let word: i32 = match &self.mem.text[index] {
                // An empty slot gets an instruction only from a full word.
                None => {
                    if mask == 3 {
                        value
                    } else {
                        0
                    }
                }
                Some(instruction) => {
                    let old: u32 = instruction.borrow().encoding as u32;
                    let value: u32 = value as u32;
                    match mask {
                        0 => {
                            let shift: u32 = 8 * (address & 3);
                            ((old & !(0xff << shift)) | ((value & 0xff) << shift)) as i32
                        }
                        1 => {
                            let shift: u32 = 8 * (address & 2);
                            ((old & !(0xffff << shift)) | ((value & 0xffff) << shift)) as i32
                        }
                        _ => value as i32,
                    }
                }
            };
            self.mem.text[index] = Some(Instruction::decode(word).into_ref());
        } else if address > self.mem.data_top
            && address < self.mem.stack_bottom
            && address > self.mem.stack_bottom.wrapping_sub(16 * 1024 * 1024)
        {
            self.expand_stack(self.mem.stack_bottom.wrapping_sub(address).wrapping_add(4) as i32);
            if address >= self.mem.stack_bottom {
                let offset: usize = (address - self.mem.stack_bottom) as usize;
                match mask {
                    0 => self.mem.stack[offset] = value as u8,
                    1 => self.mem.stack[offset..offset + 2]
                        .copy_from_slice(&(value as i16).to_le_bytes()),
                    _ => self.mem.stack[offset..offset + 4].copy_from_slice(&value.to_le_bytes()),
                }
            } else {
                self.raise_exception(ExceptionCode::DataBusError);
                self.registers.set_coprocessor_0(
                    crate::registers::COPROCESSOR_0_BAD_VIRTUAL_ADDRESS,
                    address as i32,
                );
            }
        } else if address >= MEMORY_MAPPED_IO_BOTTOM {
            self.write_memory_mapped_io(address, value);
        } else {
            self.raise_exception(ExceptionCode::DataBusError);
            self.registers.set_coprocessor_0(
                crate::registers::COPROCESSOR_0_BAD_VIRTUAL_ADDRESS,
                address as i32,
            );
        }
    }

    /// Poll the console every IO interval (`check_memory_mapped_IO`): take
    /// a typed character into the receiver, finish a pending print.  Each
    /// raises its interrupt if the program enabled it.  Without `-mapped_io`
    /// the keyboard is not looked at.
    pub fn check_memory_mapped_io(&mut self) {
        if self.mmio.receiver_buffer_full_timer > 0 {
            self.mmio.receiver_buffer_full_timer -= 1;
        } else if crate::console::console_input_available(self.options.mapped_io) {
            self.mmio.receiver_buffer = i32::from(crate::console::get_console_char() as i8);
            self.mmio.receiver_control |= READY;
            self.mmio.receiver_buffer_full_timer = RECEIVER_INTERVAL;
            if self.mmio.receiver_control & INTERRUPT_ENABLE != 0 {
                self.raise_interrupt(RECEIVER_INTERRUPT_LEVEL);
            }
        }
        if self.mmio.transmitter_buffer_full_timer > 0 {
            self.mmio.transmitter_buffer_full_timer -= 1;
        } else if self.mmio.transmitter_control & READY == 0 {
            self.mmio.transmitter_control |= READY;
            if self.mmio.transmitter_control & INTERRUPT_ENABLE != 0 {
                self.raise_interrupt(TRANSMITTER_INTERRUPT_LEVEL);
            }
        }
    }

    /// A store to a console register (`write_memory_mapped_IO`).  In a
    /// control register only the interrupt-enable bit can be set; a store
    /// to the transmitter's data register prints the character, unless the
    /// transmitter is busy; a store to the receiver's data register does
    /// nothing.
    ///
    /// # Panics
    ///
    /// Unwinds with a run error for any other address.
    fn write_memory_mapped_io(&mut self, address: u32, value: i32) {
        let value: u32 = value as u32;
        match address {
            TRANSMITTER_CONTROL_ADDRESS => {
                // A program may set only the interrupt-enable bit.
                if value & INTERRUPT_ENABLE != 0 {
                    self.mmio.transmitter_control |= INTERRUPT_ENABLE;
                    if self.mmio.transmitter_control & READY != 0 {
                        self.raise_interrupt(TRANSMITTER_INTERRUPT_LEVEL);
                    }
                } else {
                    self.mmio.transmitter_control &= !INTERRUPT_ENABLE;
                    self.clear_interrupt(TRANSMITTER_INTERRUPT_LEVEL);
                }
            }
            TRANSMITTER_BUFFER_ADDRESS => {
                // A write while the device is busy is lost.
                if self.mmio.transmitter_control & READY != 0 {
                    self.mmio.transmitter_buffer = (value & 0xff) as i32;
                    crate::console::put_console_char(self.mmio.transmitter_buffer as u8);
                    self.mmio.transmitter_control &= !READY;
                    self.mmio.transmitter_buffer_full_timer = TRANSMITTER_LATENCY;
                    self.clear_interrupt(TRANSMITTER_INTERRUPT_LEVEL);
                }
            }
            RECEIVER_CONTROL_ADDRESS => {
                if value & INTERRUPT_ENABLE != 0 {
                    self.mmio.receiver_control |= INTERRUPT_ENABLE;
                    if self.mmio.receiver_control & READY != 0 {
                        self.raise_interrupt(RECEIVER_INTERRUPT_LEVEL);
                    }
                } else {
                    self.mmio.receiver_control &= !INTERRUPT_ENABLE;
                    self.clear_interrupt(RECEIVER_INTERRUPT_LEVEL);
                }
            }
            RECEIVER_BUFFER_ADDRESS => {}
            _ => run_error(&format!(
                "Write to unused memory-mapped IO address (0x{address:x})\n"
            )),
        }
    }

    /// A load from a console register (`read_memory_mapped_IO`).  Reading
    /// the receiver's data register takes the character: the receiver is
    /// no longer ready and its interrupt is cleared.
    ///
    /// # Panics
    ///
    /// Unwinds with a run error for any other address.
    fn read_memory_mapped_io(&mut self, address: u32) -> i32 {
        match address {
            TRANSMITTER_CONTROL_ADDRESS => self.mmio.transmitter_control as i32,
            TRANSMITTER_BUFFER_ADDRESS => self.mmio.transmitter_buffer & 0xff,
            RECEIVER_CONTROL_ADDRESS => self.mmio.receiver_control as i32,
            RECEIVER_BUFFER_ADDRESS => {
                self.mmio.receiver_control &= !READY;
                self.mmio.receiver_buffer_full_timer = 0;
                self.clear_interrupt(RECEIVER_INTERRUPT_LEVEL);
                self.mmio.receiver_buffer & 0xff
            }
            _ => run_error(&format!(
                "Read from unused memory-mapped IO address (0x{address:x})\n"
            )),
        }
    }

    /// Set the pending bit of hardware interrupt `level` in Cause (bit
    /// `level + 8`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::registers::COPROCESSOR_0_CAUSE;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.raise_interrupt(3);
    /// assert_eq!(machine.registers.coprocessor_0(COPROCESSOR_0_CAUSE), 1 << 11);
    /// machine.raise_interrupt(2);
    /// assert_eq!(machine.registers.coprocessor_0(COPROCESSOR_0_CAUSE), 0b11 << 10);
    /// ```
    pub fn raise_interrupt(&mut self, level: u32) {
        let cause: u32 = self
            .registers
            .coprocessor_0(crate::registers::COPROCESSOR_0_CAUSE) as u32;
        self.registers.set_coprocessor_0(
            crate::registers::COPROCESSOR_0_CAUSE,
            (cause | (1 << (level + 8))) as i32,
        );
    }

    /// Clear the pending bit of interrupt `level` in Cause.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::registers::COPROCESSOR_0_CAUSE;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.raise_interrupt(3);
    /// machine.raise_interrupt(2);
    /// machine.clear_interrupt(3);
    /// assert_eq!(machine.registers.coprocessor_0(COPROCESSOR_0_CAUSE), 1 << 10);
    /// // Clearing a bit that is not set changes nothing.
    /// machine.clear_interrupt(3);
    /// assert_eq!(machine.registers.coprocessor_0(COPROCESSOR_0_CAUSE), 1 << 10);
    /// ```
    pub fn clear_interrupt(&mut self, level: u32) {
        let cause: u32 = self
            .registers
            .coprocessor_0(crate::registers::COPROCESSOR_0_CAUSE) as u32;
        self.registers.set_coprocessor_0(
            crate::registers::COPROCESSOR_0_CAUSE,
            (cause & !(1 << (level + 8))) as i32,
        );
    }

    /// Print the word or instruction at `address`, rounded down to a
    /// multiple of 4, on stderr (`print_memory`, the REPL's `print ADDR`).
    /// A data word prints as
    /// `Data seg @ 0x10010000 (268500992) = 0x00000005 (5)`, a text address
    /// as the instruction's listing, and an address in no segment as an
    /// error message.
    pub fn print_memory(&mut self, address: u32) {
        let address: u32 = address & !3;
        let data_name: Option<&str> = if (TEXT_BOTTOM..self.mem.text_top).contains(&address) {
            None
        } else if (DATA_BOTTOM..self.mem.data_top).contains(&address) {
            Some("Data seg")
        } else if (self.mem.stack_bottom..STACK_TOP).contains(&address) {
            Some("Stack seg")
        } else if (KERNEL_TEXT_BOTTOM..self.mem.kernel_text_top).contains(&address) {
            None
        } else if (KERNEL_DATA_BOTTOM..self.mem.kernel_data_top).contains(&address) {
            Some("Kernel Data seg")
        } else {
            error(&format!(
                "Address 0x{address:08x} ({}) to print_mem is out of bounds\n",
                address as i32
            ));
            return;
        };
        match data_name {
            None => self.print_instruction(address),
            Some(name) => {
                let value: i32 = self.memory_read_word(address);
                error(&format!(
                    "{name} @ 0x{address:08x} ({}) = 0x{:08x} ({value})\n",
                    address as i32, value as u32
                ));
            }
        }
    }
}

/// Tests of the private helpers, which a doc test cannot reach.
#[cfg(test)]
mod tests {
    use super::*;
    use crate::registers::COPROCESSOR_0_CAUSE;

    /// A machine with the default memory and no exception handler.
    fn machine() -> Machine {
        let mut machine: Machine = Machine::new();
        machine.initialize_world(None, false);
        machine
    }

    /// `round_up_4` rounds up, and leaves a multiple of 4 alone.
    #[test]
    fn round_up_4_values() {
        assert_eq!(round_up_4(0), 0);
        assert_eq!(round_up_4(5), 8);
        assert_eq!(round_up_4(8), 8);
        assert_eq!(round_up_4(-3), 0);
    }

    /// `size_of` treats a negative size as empty.
    #[test]
    fn size_of_values() {
        assert_eq!(size_of(12), 12);
        assert_eq!(size_of(-1), 0);
    }

    /// `read_little_endian_32` puts the first byte lowest.
    #[test]
    fn read_little_endian_32_values() {
        let bytes: [u8; 6] = [0xff, 0x44, 0x33, 0x22, 0x11, 0xff];
        assert_eq!(read_little_endian_32(&bytes, 1), 0x1122_3344);
    }

    /// `data_segment` and `data_segment_mut` find the segment and the
    /// offset, and no segment for a text or an unmapped address.
    #[test]
    fn data_segment_lookup() {
        let mut machine: Machine = machine();
        let stack_bottom: u32 = machine.mem.stack_bottom;
        let (data, offset): (&[u8], usize) =
            machine.mem.data_segment(DATA_BOTTOM + 8).expect("data");
        assert_eq!((data.len(), offset), (256 * 1024, 8));
        let (stack, offset): (&[u8], usize) =
            machine.mem.data_segment(stack_bottom + 4).expect("stack");
        assert_eq!((stack.len(), offset), (64 * 1024, 4));
        let (kernel_data, offset): (&mut [u8], usize) = machine
            .mem
            .data_segment_mut(KERNEL_DATA_BOTTOM)
            .expect("kernel data");
        assert_eq!((kernel_data.len(), offset), (64 * 1024, 0));
        assert!(machine.mem.data_segment(TEXT_BOTTOM).is_none());
        assert!(machine.mem.data_segment_mut(stack_bottom - 1).is_none());
        assert!(machine.mem.data_segment(STACK_TOP).is_none());
    }

    /// `text_slot` and `text_slot_mut` need an aligned address in a text
    /// segment.
    #[test]
    fn text_slot_lookup() {
        let mut machine: Machine = machine();
        *machine.mem.text_slot_mut(TEXT_BOTTOM + 8).expect("a slot") =
            Some(Instruction::decode(0).into_ref());
        assert!(machine.mem.text[2].is_some());
        assert!(matches!(
            machine.mem.text_slot(TEXT_BOTTOM + 8),
            Some(Some(_))
        ));
        assert!(matches!(
            machine.mem.text_slot(KERNEL_TEXT_BOTTOM),
            Some(None)
        ));
        assert!(machine.mem.text_slot(TEXT_BOTTOM + 2).is_none());
        assert!(machine.mem.text_slot_mut(DATA_BOTTOM).is_none());
        assert!(machine.mem.text_slot(machine.mem.text_top).is_none());
    }

    /// `bad_memory_read` reads part of an instruction's encoding from the
    /// text segment.
    #[test]
    fn loads_from_the_text_segment() {
        let mut machine: Machine = machine();
        machine.memory_write_word(TEXT_BOTTOM, 0x1122_3344);
        assert_eq!(machine.bad_memory_read(TEXT_BOTTOM + 1, 0), 0x33);
        assert_eq!(machine.bad_memory_read(TEXT_BOTTOM + 2, 1), 0x1122);
        assert_eq!(machine.bad_memory_read(TEXT_BOTTOM, 3), 0x1122_3344);
        // An empty slot reads as 0.
        assert_eq!(machine.bad_memory_read(TEXT_BOTTOM + 4, 3), 0);
        assert!(!machine.exception_occurred);
    }

    /// `bad_memory_write` gives an empty text slot an instruction only
    /// from a full word, and grows the stack for a store just below it.
    #[test]
    fn unusual_stores() {
        let mut machine: Machine = machine();
        machine.bad_memory_write(TEXT_BOTTOM, 0x1234, 1);
        assert_eq!(machine.memory_read_word(TEXT_BOTTOM), 0);
        machine.bad_memory_write(TEXT_BOTTOM, 0x012a_4021, 3);
        machine.bad_memory_write(TEXT_BOTTOM + 2, 0x012b, 1);
        assert_eq!(machine.memory_read_word(TEXT_BOTTOM), 0x012b_4021);
        let below: u32 = machine.mem.stack_bottom - 8;
        machine.bad_memory_write(below, 77, 3);
        assert_eq!(machine.mem.stack_bottom, STACK_TOP - 128 * 1024);
        assert_eq!(machine.memory_read_word(below), 77);
        assert!(!machine.exception_occurred);
    }

    /// The control registers keep only the interrupt-enable bit, and
    /// enabling a ready device's interrupt raises it at once.
    #[test]
    fn console_control_registers() {
        let mut machine: Machine = machine();
        machine.write_memory_mapped_io(TRANSMITTER_CONTROL_ADDRESS, 0xff);
        assert_eq!(
            machine.read_memory_mapped_io(TRANSMITTER_CONTROL_ADDRESS),
            (READY | INTERRUPT_ENABLE) as i32
        );
        assert_eq!(
            machine.registers.coprocessor_0(COPROCESSOR_0_CAUSE),
            1 << (TRANSMITTER_INTERRUPT_LEVEL + 8)
        );
        machine.write_memory_mapped_io(TRANSMITTER_CONTROL_ADDRESS, 0);
        assert_eq!(machine.registers.coprocessor_0(COPROCESSOR_0_CAUSE), 0);
        // The receiver is not ready, so enabling its interrupt raises none.
        machine.write_memory_mapped_io(RECEIVER_CONTROL_ADDRESS, INTERRUPT_ENABLE as i32);
        assert_eq!(
            machine.read_memory_mapped_io(RECEIVER_CONTROL_ADDRESS),
            INTERRUPT_ENABLE as i32
        );
        assert_eq!(machine.registers.coprocessor_0(COPROCESSOR_0_CAUSE), 0);
    }

    /// Reading the receiver's data register takes the character.
    #[test]
    fn reading_the_receiver_takes_the_character() {
        let mut machine: Machine = machine();
        machine.mmio.receiver_buffer = i32::from(b'x');
        machine.mmio.receiver_control = READY;
        machine.mmio.receiver_buffer_full_timer = RECEIVER_INTERVAL;
        machine.raise_interrupt(RECEIVER_INTERRUPT_LEVEL);
        assert_eq!(
            machine.read_memory_mapped_io(RECEIVER_BUFFER_ADDRESS),
            i32::from(b'x')
        );
        assert_eq!(machine.mmio.receiver_control, 0);
        assert_eq!(machine.mmio.receiver_buffer_full_timer, 0);
        assert_eq!(machine.registers.coprocessor_0(COPROCESSOR_0_CAUSE), 0);
    }

    /// `check_memory_mapped_io` counts the transmitter's latency down,
    /// then makes it ready again and raises its interrupt if enabled.
    #[test]
    fn transmitter_becomes_ready_again() {
        let mut machine: Machine = machine();
        machine.mmio.transmitter_control = INTERRUPT_ENABLE;
        machine.mmio.transmitter_buffer_full_timer = 1;
        machine.check_memory_mapped_io();
        assert_eq!(machine.mmio.transmitter_control, INTERRUPT_ENABLE);
        machine.check_memory_mapped_io();
        assert_eq!(machine.mmio.transmitter_control, INTERRUPT_ENABLE | READY);
        assert_eq!(
            machine.registers.coprocessor_0(COPROCESSOR_0_CAUSE),
            1 << (TRANSMITTER_INTERRUPT_LEVEL + 8)
        );
    }
}
