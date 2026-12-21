//! Instructions: how one is represented, encoded, decoded, printed, and
//! built by the assembler (`instruction.c`, `include/instruction.h`).
//!
//! The text segment does not hold 32-bit words; like the C engine, it
//! holds *instruction objects*: the opcode token, the register and
//! immediate fields, the binary encoding, the expression the immediate
//! came from (`label+4`), and the source line, for listings.  An
//! instruction waiting for a forward reference is shared between the text
//! segment and the symbol table, so it is an [`InstRef`]:
//! `Rc<RefCell<Instruction>>`, Rust's spelling of a shared, mutable object.

use std::cell::{Ref, RefCell, RefMut};
use std::rc::Rc;

use crate::arith::sign_extend_16;
use crate::machine::{error, Machine};
use crate::opcode_types::OpType;
use crate::opcodes::*;
use crate::registers::{GLOBAL_POINTER_REGISTER, REGISTER_NAMES};
use crate::symbol_table::{Label, LabelId};

/// The most real instructions one source instruction's expansion records
/// (`EXPANSION_MAX`); a longer expansion (none is) is still stored.
const EXPANSION_MAX: usize = 16;

/// Append `format!` output to a byte buffer.
macro_rules! bprint {
    ($buffer:expr, $($argument:tt)*) => {
        $buffer.extend_from_slice(format!($($argument)*).as_bytes())
    };
}
pub(crate) use bprint;

/// An instruction shared between the text segment and the symbol table.
pub type InstRef = Rc<RefCell<Instruction>>;

/// The expression an immediate field comes from: `symbol + offset`
/// (`imm_expr`).  Either part may be missing.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct ImmediateExpression {
    /// The constant part.
    pub offset: i32,
    /// The label, if any.
    pub symbol: Option<LabelId>,
    /// Which bits of the value the instruction wants: positive for the
    /// upper 16 (`lui`), negative for the lower 16, 0 for all 32.
    pub bits: i16,
    /// A branch target: the value is relative to the branch's address.
    pub program_counter_relative: bool,
}

impl ImmediateExpression {
    /// A constant (`const_imm_expr`).
    ///
    /// The expression wants all 32 bits and is not relative to a branch.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::ImmediateExpression;
    /// let five: ImmediateExpression = ImmediateExpression::constant(5);
    /// assert_eq!(five.offset, 5);
    /// assert_eq!(five.symbol, None);
    /// assert_eq!(five.bits, 0);
    /// assert!(!five.program_counter_relative);
    /// ```
    pub fn constant(value: i32) -> ImmediateExpression {
        ImmediateExpression {
            offset: value,
            ..ImmediateExpression::default()
        }
    }

    /// A copy that wants only the upper 16 bits (`upper_bits_of_expr`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::ImmediateExpression;
    /// use spimulator::machine::Machine;
    /// let machine: Machine = Machine::new();
    /// let whole: ImmediateExpression = ImmediateExpression::constant(0x1234_5678);
    /// let upper: ImmediateExpression = whole.upper_bits();
    /// assert_eq!(upper.bits, 1);
    /// assert_eq!(machine.evaluate_immediate_expression(&upper), 0x1234);
    /// ```
    pub fn upper_bits(self) -> ImmediateExpression {
        ImmediateExpression { bits: 1, ..self }
    }

    /// A copy that wants only the lower 16 bits (`lower_bits_of_expr`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::ImmediateExpression;
    /// use spimulator::machine::Machine;
    /// let machine: Machine = Machine::new();
    /// let whole: ImmediateExpression = ImmediateExpression::constant(0x1234_5678);
    /// let lower: ImmediateExpression = whole.lower_bits();
    /// assert_eq!(lower.bits, -1);
    /// assert_eq!(machine.evaluate_immediate_expression(&lower), 0x5678);
    /// ```
    pub fn lower_bits(self) -> ImmediateExpression {
        ImmediateExpression { bits: -1, ..self }
    }

    /// A copy with `value` added to the constant (`incr_expr_offset`).
    ///
    /// The sum wraps around, as the C engine's `int` addition does on this host.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::ImmediateExpression;
    /// let base: ImmediateExpression = ImmediateExpression::constant(4);
    /// assert_eq!(base.plus(8).offset, 12);
    /// assert_eq!(ImmediateExpression::constant(i32::MAX).plus(1).offset, i32::MIN);
    /// ```
    pub fn plus(self, value: i32) -> ImmediateExpression {
        ImmediateExpression {
            offset: self.offset.wrapping_add(value),
            ..self
        }
    }

    /// True for the constant 0 (`is_zero_imm`).
    ///
    /// An expression with a label is never zero, whatever its constant part.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::ImmediateExpression;
    /// use spimulator::machine::Machine;
    /// use spimulator::symbol_table::LabelId;
    /// assert!(ImmediateExpression::constant(0).is_zero());
    /// assert!(!ImmediateExpression::constant(1).is_zero());
    /// let mut machine: Machine = Machine::new();
    /// let label: LabelId = machine.symbols.lookup("buffer");
    /// let at_label: ImmediateExpression = ImmediateExpression {
    ///     symbol: Some(label),
    ///     ..ImmediateExpression::default()
    /// };
    /// assert!(!at_label.is_zero());
    /// ```
    pub fn is_zero(&self) -> bool {
        self.offset == 0 && self.symbol.is_none()
    }
}

/// One instruction (`mips_instruction`).
///
/// The C struct keeps its fields in overlapping unions, close to the real
/// encoding: `rs`, `rt`, then either a 16-bit immediate or the `rd` and
/// `shamt` bytes, and a J-type target that overlays all four bytes.  The
/// port keeps those four bytes as they are (`fields`) and reads them
/// through accessors, so writing one field changes the overlapping ones
/// exactly as in C.  The floating-point names are aliases: `fs` is `rd`,
/// `ft` is `rt`, `fd` is `shamt`.
#[derive(Clone, Debug, Default)]
pub struct Instruction {
    /// The opcode token (`TOKEN_ADD_OPCODE`, ...), or 0 for a word that
    /// decodes to no instruction.
    pub opcode: i32,
    /// The four bytes `rs`, `rt`, `rd`, `shamt` (or the immediate in the
    /// last two, or the target in all four), little-endian.
    fields: [u8; 4],
    /// The binary encoding, or 0 if it has not been computed yet.
    pub encoding: i32,
    /// The expression the immediate or target came from, if any.
    pub expr: Option<ImmediateExpression>,
    /// The source line, as `"12: add $t0, $t1, $t2"`, for listings.
    pub source: Option<Rc<[u8]>>,
    /// The mnemonic of the source instruction this one is part of, when
    /// the assembler wrote it for a pseudo-instruction, or as one of
    /// several for an instruction whose operand does not fit; the
    /// teaching mode reads it.
    pub expansion_of: Option<&'static str>,
    /// The source instruction is a pseudo-instruction.
    pub expansion_of_pseudo: bool,
    /// The teaching mode's number of the file the instruction came from
    /// (0 for none).
    pub source_file: u8,
    /// The line of that file it came from.
    pub source_line_number: i32,
}

impl Instruction {
    /// An instruction with just an opcode, every field 0.
    ///
    /// The encoding is 0 too, meaning "not computed yet".
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// use spimulator::opcodes::TOKEN_SYSCALL_OPCODE;
    /// let instruction: Instruction = Instruction::new(TOKEN_SYSCALL_OPCODE);
    /// assert_eq!(instruction.opcode, TOKEN_SYSCALL_OPCODE);
    /// assert_eq!(instruction.target(), 0);
    /// assert_eq!(instruction.encoding, 0);
    /// assert!(instruction.expr.is_none());
    /// ```
    pub fn new(opcode: i32) -> Instruction {
        Instruction {
            opcode,
            ..Instruction::default()
        }
    }

    /// Wrap the instruction to share it.
    ///
    /// # Examples
    ///
    /// ```
    /// use std::rc::Rc;
    /// use spimulator::instruction::{InstRef, Instruction};
    /// use spimulator::opcodes::TOKEN_ADDIU_OPCODE;
    /// let shared: InstRef = Instruction::new(TOKEN_ADDIU_OPCODE).into_ref();
    /// let other: InstRef = Rc::clone(&shared);
    /// other.borrow_mut().set_immediate(7);
    /// assert_eq!(shared.borrow().immediate(), 7);
    /// ```
    pub fn into_ref(self) -> InstRef {
        Rc::new(RefCell::new(self))
    }

    /// The `rs` field (also `base` and the compare `cond`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// // addu $t2, $t0, $t1: rs is $t0, register 8.
    /// let addu: Instruction = Instruction::decode(0x0109_5021);
    /// assert_eq!(addu.source_register(), 8);
    /// ```
    pub fn source_register(&self) -> usize {
        usize::from(self.fields[0])
    }
    /// The `rt` field (also `ft`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// // addu $t2, $t0, $t1: rt is $t1, register 9.
    /// let addu: Instruction = Instruction::decode(0x0109_5021);
    /// assert_eq!(addu.target_register(), 9);
    /// ```
    pub fn target_register(&self) -> usize {
        usize::from(self.fields[1])
    }
    /// The `rd` field (also `fs`).
    ///
    /// In an instruction with an immediate, this is the immediate's low byte.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// // addu $t2, $t0, $t1: rd is $t2, register 10.
    /// let addu: Instruction = Instruction::decode(0x0109_5021);
    /// assert_eq!(addu.destination_register(), 10);
    /// ```
    pub fn destination_register(&self) -> usize {
        usize::from(self.fields[2])
    }
    /// The `shamt` field (also `fd`).
    ///
    /// In an instruction with an immediate, this is the immediate's high byte.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// // sll $t0, $t1, 4
    /// let sll: Instruction = Instruction::decode(0x0009_4100);
    /// assert_eq!(sll.shift_amount(), 4);
    /// ```
    pub fn shift_amount(&self) -> usize {
        usize::from(self.fields[3])
    }
    /// The 16-bit immediate, signed.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// // addiu $t0, $zero, -7
    /// let addiu: Instruction = Instruction::decode(0x2408_fff9);
    /// assert_eq!(addiu.immediate(), -7);
    /// ```
    pub fn immediate(&self) -> i16 {
        i16::from_le_bytes([self.fields[2], self.fields[3]])
    }
    /// The 26-bit jump target (all four bytes).
    ///
    /// The field holds the target's word number: the address is this value
    /// times 4, with the top four bits of the program counter.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// // j 0x00400000
    /// let jump: Instruction = Instruction::decode(0x0810_0000);
    /// assert_eq!(jump.target(), 0x0010_0000);
    /// assert_eq!(jump.target() << 2, 0x0040_0000);
    /// ```
    pub fn target(&self) -> u32 {
        u32::from_le_bytes(self.fields)
    }
    /// `fs`, the first floating-point source.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// // add.s $f2, $f4, $f6
    /// let add_s: Instruction = Instruction::decode(0x4606_2080);
    /// assert_eq!(add_s.fs(), 4);
    /// assert_eq!(add_s.fs(), add_s.destination_register());
    /// ```
    pub fn fs(&self) -> usize {
        self.destination_register()
    }
    /// `ft`, the second floating-point source.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// // add.s $f2, $f4, $f6
    /// let add_s: Instruction = Instruction::decode(0x4606_2080);
    /// assert_eq!(add_s.floating_point_target(), 6);
    /// ```
    pub fn floating_point_target(&self) -> usize {
        self.target_register()
    }
    /// `fd`, the floating-point destination.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// // add.s $f2, $f4, $f6
    /// let add_s: Instruction = Instruction::decode(0x4606_2080);
    /// assert_eq!(add_s.floating_point_destination(), 2);
    /// ```
    pub fn floating_point_destination(&self) -> usize {
        self.shift_amount()
    }
    /// The condition-code number of a `bc1t` (`rt >> 2`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// use spimulator::opcodes::TOKEN_BC1T_OPCODE;
    /// // bc1t on condition code 1: rt holds the code above the true/false bit.
    /// let branch: Instruction = Instruction::decode(0x4505_0003);
    /// assert_eq!(branch.opcode, TOKEN_BC1T_OPCODE);
    /// assert_eq!(branch.target_register(), 5);
    /// assert_eq!(branch.condition_code(), 1);
    /// ```
    pub fn condition_code(&self) -> i32 {
        (self.target_register() >> 2) as i32
    }

    /// Set `rs`; like C's `(uint8_t)` store, only the low 8 bits are kept.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// let mut instruction: Instruction = Instruction::default();
    /// instruction.set_source_register(8);
    /// assert_eq!(instruction.source_register(), 8);
    /// instruction.set_source_register(0x109);
    /// assert_eq!(instruction.source_register(), 9);
    /// ```
    pub fn set_source_register(&mut self, value: i32) {
        self.fields[0] = value as u8;
    }
    /// Set `rt`.
    ///
    /// Only the low 8 bits of `value` are kept.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// let mut instruction: Instruction = Instruction::default();
    /// instruction.set_target_register(9);
    /// assert_eq!(instruction.target_register(), 9);
    /// assert_eq!(instruction.floating_point_target(), 9);
    /// ```
    pub fn set_target_register(&mut self, value: i32) {
        self.fields[1] = value as u8;
    }
    /// Set `rd`.
    ///
    /// Only the low 8 bits of `value` are kept.  This is also the low byte of
    /// the immediate, so it overwrites that.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// let mut instruction: Instruction = Instruction::default();
    /// instruction.set_destination_register(10);
    /// assert_eq!(instruction.destination_register(), 10);
    /// assert_eq!(instruction.immediate(), 10);
    /// ```
    pub fn set_destination_register(&mut self, value: i32) {
        self.fields[2] = value as u8;
    }
    /// Set `shamt`.
    ///
    /// Only the low 8 bits of `value` are kept.  This is also the high byte of
    /// the immediate, so it overwrites that.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// let mut instruction: Instruction = Instruction::default();
    /// instruction.set_shift_amount(4);
    /// assert_eq!(instruction.shift_amount(), 4);
    /// assert_eq!(instruction.immediate(), 0x0400);
    /// ```
    pub fn set_shift_amount(&mut self, value: i32) {
        self.fields[3] = value as u8;
    }
    /// Set the immediate (its low 16 bits).
    ///
    /// The immediate shares its two bytes with `rd` and `shamt`.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// let mut instruction: Instruction = Instruction::default();
    /// instruction.set_immediate(0x1_fff9);
    /// assert_eq!(instruction.immediate(), -7);
    /// assert_eq!(instruction.destination_register(), 0xf9);
    /// assert_eq!(instruction.shift_amount(), 0xff);
    /// ```
    pub fn set_immediate(&mut self, value: i32) {
        let bytes: [u8; 2] = (value as i16).to_le_bytes();
        self.fields[2] = bytes[0];
        self.fields[3] = bytes[1];
    }
    /// Set the jump target.
    ///
    /// The target takes all four bytes, so it overwrites every other field.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// let mut instruction: Instruction = Instruction::default();
    /// instruction.set_source_register(8);
    /// instruction.set_target(0x0010_0000);
    /// assert_eq!(instruction.target(), 0x0010_0000);
    /// assert_eq!(instruction.source_register(), 0);
    /// assert_eq!(instruction.destination_register(), 0x10);
    /// ```
    pub fn set_target(&mut self, value: u32) {
        self.fields = value.to_le_bytes();
    }

    /// The branch displacement in bytes: the 16-bit word offset,
    /// sign-extended, times 4 (`BRANCH_OFFSET`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// let mut branch: Instruction = Instruction::default();
    /// branch.set_immediate(3);
    /// assert_eq!(branch.branch_offset(), 12);
    /// branch.set_immediate(-2);
    /// assert_eq!(branch.branch_offset(), -8);
    /// ```
    pub fn branch_offset(&self) -> i32 {
        (sign_extend_16(i32::from(self.immediate())) as u32).wrapping_shl(2) as i32
    }

    /// The binary encoding of the instruction (`inst_encode`).
    ///
    /// The opcode's bits come from the opcode table and the fields are placed
    /// by the opcode's type.  An opcode that is no token of the table (0, the
    /// opcode of an undecodable word) encodes to 0.
    ///
    /// The token of an assembler directive or of a pseudo-instruction has no
    /// encoding: it is reported with `fatal_error`, which ends the process.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// use spimulator::opcodes::TOKEN_ADDU_OPCODE;
    /// // addu $t2, $t0, $t1
    /// let addu: Instruction = Instruction::r_type(TOKEN_ADDU_OPCODE, 10, 8, 9);
    /// assert_eq!(addu.encode(), 0x0109_5021);
    /// assert_eq!(Instruction::new(0).encode(), 0);
    /// ```
    pub fn encode(&self) -> i32 {
        let Some(row) = token_row(self.opcode) else {
            return 0;
        };
        let table_opcode: i32 = row.encoding;
        let register_number =
            |value: usize, shift: u32| -> i32 { ((value & 0x1f) << shift) as i32 };
        let immediate_16: i32 = i32::from(self.immediate()) & 0xffff;
        match row.op_type {
            OpType::BranchCoprocessorConditionInstruction => {
                table_opcode
                    | register_number((self.condition_code() as usize) << 2, 16)
                    | immediate_16
            }
            OpType::BranchSourceRegisterLabelInstruction
            | OpType::SourceRegisterImmediateInstruction => {
                table_opcode | register_number(self.source_register(), 21) | immediate_16
            }
            OpType::TargetRegisterImmediateInstruction
            | OpType::TargetRegisterSourceRegisterImmediateInstruction
            | OpType::BranchSourceRegisterTargetRegisterLabelInstruction
            | OpType::TargetRegisterAddressInstruction
            | OpType::FloatingPointTargetAddressInstruction => {
                table_opcode
                    | register_number(self.source_register(), 21)
                    | register_number(self.target_register(), 16)
                    | immediate_16
            }
            OpType::SourceRegisterInstruction => {
                table_opcode | register_number(self.source_register(), 21)
            }
            OpType::DestinationRegisterInstruction => {
                table_opcode | register_number(self.destination_register(), 11)
            }
            OpType::TargetRegisterCoprocessorRegisterInstruction
            | OpType::FloatingPointTargetRegisterCoprocessorRegisterInstruction => {
                table_opcode
                    | register_number(self.target_register(), 16)
                    | register_number(self.destination_register(), 11)
            }
            OpType::SourceRegisterTargetRegisterInstruction => {
                table_opcode
                    | register_number(self.source_register(), 21)
                    | register_number(self.target_register(), 16)
            }
            OpType::DestinationRegisterSourceRegisterInstruction => {
                table_opcode
                    | register_number(self.source_register(), 21)
                    | register_number(self.destination_register(), 11)
            }
            OpType::DestinationRegisterTargetRegisterShiftAmountInstruction => {
                table_opcode
                    | register_number(self.target_register(), 16)
                    | register_number(self.destination_register(), 11)
                    | register_number(self.shift_amount(), 6)
            }
            OpType::DestinationRegisterSourceRegisterTargetRegisterInstruction
            | OpType::DestinationRegisterTargetRegisterSourceRegisterInstruction
            | OpType::MoveConditionalTypeInstruction => {
                table_opcode
                    | register_number(self.source_register(), 21)
                    | register_number(self.target_register(), 16)
                    | register_number(self.destination_register(), 11)
            }
            OpType::FloatingPointDestinationSourceInstruction => {
                table_opcode
                    | register_number(self.fs(), 11)
                    | register_number(self.floating_point_destination(), 6)
            }
            OpType::FloatingPointCompareSourceTargetInstruction => {
                table_opcode
                    | register_number(self.floating_point_target(), 16)
                    | register_number(self.fs(), 11)
                    | register_number(self.floating_point_destination(), 6)
                    | self.source_register() as i32
            }
            OpType::FloatingPointDestinationSourceTargetInstruction
            | OpType::FloatingPointMoveConditionalTypeInstruction => {
                table_opcode
                    | register_number(self.floating_point_target(), 16)
                    | register_number(self.fs(), 11)
                    | register_number(self.floating_point_destination(), 6)
            }
            OpType::JTypeInstruction => (table_opcode as u32 | self.target()) as i32,
            OpType::NoArgumentTypeInstruction => table_opcode,
            OpType::AssemblerDirective
            | OpType::PseudoOp
            | OpType::FloatingPointDestinationAddendSourceTargetInstruction => {
                crate::machine::fatal_error("Unknown instruction type in inst_encoding\n")
            }
        }
    }

    /// Decode a 32-bit word into an instruction (`inst_decode`).  A word
    /// that is no instruction decodes to opcode 0.
    ///
    /// The result keeps `value` as its encoding.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// use spimulator::opcodes::TOKEN_ADDIU_OPCODE;
    /// // addiu $t0, $zero, 7
    /// let addiu: Instruction = Instruction::decode(0x2408_0007);
    /// assert_eq!(addiu.opcode, TOKEN_ADDIU_OPCODE);
    /// assert_eq!(addiu.target_register(), 8);
    /// assert_eq!(addiu.source_register(), 0);
    /// assert_eq!(addiu.immediate(), 7);
    /// assert_eq!(addiu.encoding, 0x2408_0007);
    /// assert_eq!(addiu.encode(), 0x2408_0007);
    /// // No instruction has every bit set.
    /// assert_eq!(Instruction::decode(-1).opcode, 0);
    /// ```
    pub fn decode(value: i32) -> Instruction {
        let word: u32 = value as u32;
        let mut table_opcode: u32 = word & 0xfc00_0000;
        // Some opcode classes continue the opcode in other fields.
        if table_opcode == 0 || table_opcode == 0x7000_0000 {
            table_opcode |= word & 0x3f; // SPECIAL, SPECIAL2: the funct field
        } else if table_opcode == 0x0400_0000 {
            table_opcode |= word & 0x001f_0000; // REGIMM: the rt field
        } else if table_opcode == 0x4000_0000 {
            table_opcode |= (word & 0x03e0_0000) | (word & 0x1f); // COP0
        } else if table_opcode == 0x4400_0000 {
            table_opcode |= word & 0x03e0_0000; // COP1
            if word & 0xff00_0000 == 0x4500_0000 {
                table_opcode |= word & 0x0001_0000; // bc1f/bc1t
            } else {
                table_opcode |= word & 0x3f;
            }
        } else if table_opcode == 0x4800_0000 {
            table_opcode |= word & 0x03e0_0000; // COP2: the rs field
        } else if table_opcode == 0x4c00_0000 {
            table_opcode |= word & 0x3f; // COP1X: the funct field
        }

        let field = |shift: u32| -> i32 { ((word >> shift) & 0x1f) as i32 };
        let (source_register, target_register, destination_register, shift_amount): (
            i32,
            i32,
            i32,
            i32,
        ) = (field(21), field(16), field(11), field(6));
        let low16: i32 = (word & 0xffff) as i32;
        let invalid: Instruction = Self::make_r(value, 0, 0, 0, 0, 0);
        let Some(token) = decode_token(table_opcode as i32) else {
            return invalid;
        };
        let Some(op_type) = token_type(token) else {
            return invalid;
        };
        match op_type {
            OpType::BranchCoprocessorConditionInstruction
            | OpType::TargetRegisterImmediateInstruction
            | OpType::TargetRegisterSourceRegisterImmediateInstruction
            | OpType::BranchSourceRegisterTargetRegisterLabelInstruction
            | OpType::TargetRegisterAddressInstruction
            | OpType::FloatingPointTargetAddressInstruction => {
                Self::make_i(value, token, source_register, target_register, low16)
            }
            OpType::BranchSourceRegisterLabelInstruction
            | OpType::SourceRegisterImmediateInstruction => {
                Self::make_i(value, token, source_register, 0, low16)
            }
            OpType::SourceRegisterInstruction => {
                Self::make_r(value, token, source_register, 0, 0, 0)
            }
            OpType::DestinationRegisterInstruction => {
                Self::make_r(value, token, 0, 0, destination_register, 0)
            }
            OpType::TargetRegisterCoprocessorRegisterInstruction
            | OpType::FloatingPointTargetRegisterCoprocessorRegisterInstruction => {
                Self::make_r(value, token, 0, target_register, destination_register, 0)
            }
            OpType::SourceRegisterTargetRegisterInstruction => {
                Self::make_r(value, token, source_register, target_register, 0, 0)
            }
            OpType::DestinationRegisterSourceRegisterInstruction => {
                Self::make_r(value, token, source_register, 0, destination_register, 0)
            }
            OpType::DestinationRegisterTargetRegisterShiftAmountInstruction => Self::make_r(
                value,
                token,
                0,
                target_register,
                destination_register,
                shift_amount,
            ),
            OpType::DestinationRegisterSourceRegisterTargetRegisterInstruction
            | OpType::DestinationRegisterTargetRegisterSourceRegisterInstruction
            | OpType::MoveConditionalTypeInstruction => Self::make_r(
                value,
                token,
                source_register,
                target_register,
                destination_register,
                0,
            ),
            OpType::FloatingPointDestinationSourceInstruction => {
                Self::make_coprocessor_r(value, token, destination_register, 0, shift_amount)
            }
            OpType::FloatingPointCompareSourceTargetInstruction => {
                // fs lives in the rd slot; the condition goes in the rs slot.
                let mut instruction: Instruction = Self::make_coprocessor_r(
                    value,
                    token,
                    destination_register,
                    target_register,
                    shift_amount,
                );
                instruction.set_source_register(value & 0xf);
                instruction
            }
            OpType::FloatingPointDestinationSourceTargetInstruction
            | OpType::FloatingPointMoveConditionalTypeInstruction => Self::make_coprocessor_r(
                value,
                token,
                destination_register,
                target_register,
                shift_amount,
            ),
            OpType::JTypeInstruction => {
                let mut instruction: Instruction = Instruction::new(token);
                instruction.set_target(word & 0x03ff_ffff);
                instruction.encoding = value;
                instruction
            }
            OpType::NoArgumentTypeInstruction => Self::make_r(value, token, 0, 0, 0, 0),
            OpType::AssemblerDirective
            | OpType::PseudoOp
            | OpType::FloatingPointDestinationAddendSourceTargetInstruction => invalid,
        }
    }

    /// A decoded R-type instruction (`mk_r_inst`).
    ///
    /// The encoding is `value`, the word being decoded.
    fn make_r(
        value: i32,
        opcode: i32,
        source_register: i32,
        target_register: i32,
        destination_register: i32,
        shift_amount: i32,
    ) -> Instruction {
        let mut instruction: Instruction = Instruction::new(opcode);
        instruction.set_source_register(source_register);
        instruction.set_target_register(target_register);
        instruction.set_destination_register(destination_register);
        instruction.set_shift_amount(shift_amount);
        instruction.encoding = value;
        instruction
    }

    /// A decoded coprocessor R-type instruction (`mk_co_r_inst`).
    ///
    /// The encoding is `value`; `fs` goes in the `rd` slot, `ft` in `rt` and
    /// `fd` in `shamt`.
    fn make_coprocessor_r(
        value: i32,
        opcode: i32,
        fs: i32,
        floating_point_target: i32,
        floating_point_destination: i32,
    ) -> Instruction {
        let mut instruction: Instruction = Instruction::new(opcode);
        instruction.set_destination_register(fs);
        instruction.set_target_register(floating_point_target);
        instruction.set_shift_amount(floating_point_destination);
        instruction.encoding = value;
        instruction
    }

    /// A decoded I-type instruction (`mk_i_inst`).
    ///
    /// The encoding is `value`; `offset` is the 16-bit immediate.
    fn make_i(
        value: i32,
        opcode: i32,
        source_register: i32,
        target_register: i32,
        offset: i32,
    ) -> Instruction {
        let mut instruction: Instruction = Instruction::new(opcode);
        instruction.set_source_register(source_register);
        instruction.set_target_register(target_register);
        instruction.set_immediate(offset);
        instruction.encoding = value;
        instruction
    }

    /// An R-type instruction built by the assembler (`make_r_type`).  The
    /// shift amount is 0 and the encoding is not computed.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::Instruction;
    /// use spimulator::opcodes::TOKEN_ADDU_OPCODE;
    /// // addu $t2, $t0, $t1: the destination comes first, as in the source.
    /// let addu: Instruction = Instruction::r_type(TOKEN_ADDU_OPCODE, 10, 8, 9);
    /// assert_eq!(addu.destination_register(), 10);
    /// assert_eq!(addu.source_register(), 8);
    /// assert_eq!(addu.target_register(), 9);
    /// assert_eq!(addu.shift_amount(), 0);
    /// assert_eq!(addu.encoding, 0);
    /// ```
    pub fn r_type(
        opcode: i32,
        destination_register: i32,
        source_register: i32,
        target_register: i32,
    ) -> Instruction {
        let mut instruction: Instruction = Instruction::new(opcode);
        instruction.set_source_register(source_register);
        instruction.set_target_register(target_register);
        instruction.set_destination_register(destination_register);
        instruction
    }
}

/// True for the conditional branches, including the branch
/// pseudo-instructions (`opcode_is_branch`).
///
/// # Examples
///
/// ```
/// use spimulator::instruction::opcode_is_branch;
/// use spimulator::opcodes::{TOKEN_BEQ_OPCODE, TOKEN_BGE_PSEUDO_OP, TOKEN_J_OPCODE};
/// assert!(opcode_is_branch(TOKEN_BEQ_OPCODE));
/// assert!(opcode_is_branch(TOKEN_BGE_PSEUDO_OP));
/// assert!(!opcode_is_branch(TOKEN_J_OPCODE));
/// ```
pub fn opcode_is_branch(opcode: i32) -> bool {
    matches!(
        opcode,
        TOKEN_BC1F_OPCODE
            | TOKEN_BC1FL_OPCODE
            | TOKEN_BC1T_OPCODE
            | TOKEN_BC1TL_OPCODE
            | TOKEN_BC2F_OPCODE
            | TOKEN_BC2FL_OPCODE
            | TOKEN_BC2T_OPCODE
            | TOKEN_BC2TL_OPCODE
            | TOKEN_BEQ_OPCODE
            | TOKEN_BEQL_OPCODE
            | TOKEN_BEQZ_PSEUDO_OP
            | TOKEN_BGE_PSEUDO_OP
            | TOKEN_BGEU_PSEUDO_OP
            | TOKEN_BGEZ_OPCODE
            | TOKEN_BGEZAL_OPCODE
            | TOKEN_BGEZALL_OPCODE
            | TOKEN_BGEZL_OPCODE
            | TOKEN_BGT_PSEUDO_OP
            | TOKEN_BGTU_PSEUDO_OP
            | TOKEN_BGTZ_OPCODE
            | TOKEN_BGTZL_OPCODE
            | TOKEN_BLE_PSEUDO_OP
            | TOKEN_BLEU_PSEUDO_OP
            | TOKEN_BLEZ_OPCODE
            | TOKEN_BLEZL_OPCODE
            | TOKEN_BLT_PSEUDO_OP
            | TOKEN_BLTU_PSEUDO_OP
            | TOKEN_BLTZ_OPCODE
            | TOKEN_BLTZAL_OPCODE
            | TOKEN_BLTZALL_OPCODE
            | TOKEN_BLTZL_OPCODE
            | TOKEN_BNE_OPCODE
            | TOKEN_BNEL_OPCODE
            | TOKEN_BNEZ_PSEUDO_OP
    )
}

/// True for the branch-likely forms, which skip their delay slot when not
/// taken (`opcode_is_nullified_branch`).
///
/// # Examples
///
/// ```
/// use spimulator::instruction::opcode_is_nullified_branch;
/// use spimulator::opcodes::{TOKEN_BEQL_OPCODE, TOKEN_BEQ_OPCODE};
/// assert!(opcode_is_nullified_branch(TOKEN_BEQL_OPCODE));
/// assert!(!opcode_is_nullified_branch(TOKEN_BEQ_OPCODE));
/// ```
pub fn opcode_is_nullified_branch(opcode: i32) -> bool {
    matches!(
        opcode,
        TOKEN_BC1FL_OPCODE
            | TOKEN_BC1TL_OPCODE
            | TOKEN_BC2FL_OPCODE
            | TOKEN_BC2TL_OPCODE
            | TOKEN_BEQL_OPCODE
            | TOKEN_BGEZALL_OPCODE
            | TOKEN_BGEZL_OPCODE
            | TOKEN_BGTZL_OPCODE
            | TOKEN_BLEZL_OPCODE
            | TOKEN_BLTZALL_OPCODE
            | TOKEN_BLTZL_OPCODE
            | TOKEN_BNEL_OPCODE
    )
}

/// True for the coprocessor branches taken on a true condition.
///
/// # Examples
///
/// ```
/// use spimulator::instruction::opcode_is_true_branch;
/// use spimulator::opcodes::{TOKEN_BC1F_OPCODE, TOKEN_BC1T_OPCODE, TOKEN_BEQ_OPCODE};
/// assert!(opcode_is_true_branch(TOKEN_BC1T_OPCODE));
/// assert!(!opcode_is_true_branch(TOKEN_BC1F_OPCODE));
/// assert!(!opcode_is_true_branch(TOKEN_BEQ_OPCODE));
/// ```
pub fn opcode_is_true_branch(opcode: i32) -> bool {
    matches!(
        opcode,
        TOKEN_BC1T_OPCODE | TOKEN_BC1TL_OPCODE | TOKEN_BC2T_OPCODE | TOKEN_BC2TL_OPCODE
    )
}

/// True for `j` and `jal`.
///
/// `jr` and `jalr` jump through a register and are not counted.
///
/// # Examples
///
/// ```
/// use spimulator::instruction::opcode_is_jump;
/// use spimulator::opcodes::{TOKEN_JAL_OPCODE, TOKEN_JR_OPCODE, TOKEN_J_OPCODE};
/// assert!(opcode_is_jump(TOKEN_J_OPCODE));
/// assert!(opcode_is_jump(TOKEN_JAL_OPCODE));
/// assert!(!opcode_is_jump(TOKEN_JR_OPCODE));
/// ```
pub fn opcode_is_jump(opcode: i32) -> bool {
    matches!(opcode, TOKEN_J_OPCODE | TOKEN_JAL_OPCODE)
}

/// True for the loads and stores.
///
/// # Examples
///
/// ```
/// use spimulator::instruction::opcode_is_load_store;
/// use spimulator::opcodes::{TOKEN_ADDIU_OPCODE, TOKEN_LW_OPCODE, TOKEN_SWC1_OPCODE};
/// assert!(opcode_is_load_store(TOKEN_LW_OPCODE));
/// assert!(opcode_is_load_store(TOKEN_SWC1_OPCODE));
/// assert!(!opcode_is_load_store(TOKEN_ADDIU_OPCODE));
/// ```
pub fn opcode_is_load_store(opcode: i32) -> bool {
    matches!(
        opcode,
        TOKEN_LB_OPCODE
            | TOKEN_LBU_OPCODE
            | TOKEN_LH_OPCODE
            | TOKEN_LHU_OPCODE
            | TOKEN_LL_OPCODE
            | TOKEN_LDC1_OPCODE
            | TOKEN_LDC2_OPCODE
            | TOKEN_LW_OPCODE
            | TOKEN_LWC1_OPCODE
            | TOKEN_LWC2_OPCODE
            | TOKEN_LWL_OPCODE
            | TOKEN_LWR_OPCODE
            | TOKEN_SB_OPCODE
            | TOKEN_SC_OPCODE
            | TOKEN_SH_OPCODE
            | TOKEN_SDC1_OPCODE
            | TOKEN_SDC2_OPCODE
            | TOKEN_SW_OPCODE
            | TOKEN_SWC1_OPCODE
            | TOKEN_SWC2_OPCODE
            | TOKEN_SWL_OPCODE
            | TOKEN_SWR_OPCODE
    )
}

/// True for the immediates that the hardware sign-extends; a value for
/// them fits in the field if its top 17 bits are all 0 or all 1.  They are
/// the arithmetic, comparison and trap immediates, and the offset of a
/// load or store that wants all the bits of its expression.
///
/// ```text
/// addiu, any expression             true
/// ori, any expression               false   (zero-extended)
/// lw, an expression with bits == 0  true
/// lw, the lower half of a label     false
/// ```
fn is_sign_extended_immediate(opcode: i32, expr: &ImmediateExpression) -> bool {
    matches!(
        opcode,
        TOKEN_ADDI_OPCODE
            | TOKEN_ADDIU_OPCODE
            | TOKEN_SLTI_OPCODE
            | TOKEN_SLTIU_OPCODE
            | TOKEN_TEQI_OPCODE
            | TOKEN_TGEI_OPCODE
            | TOKEN_TGEIU_OPCODE
            | TOKEN_TLTI_OPCODE
            | TOKEN_TLTIU_OPCODE
            | TOKEN_TNEI_OPCODE
    ) || (opcode_is_load_store(opcode) && expr.bits == 0)
}

impl Machine {
    /// The value of an immediate expression
    /// (`evaluate_immediate_expression`): the label's address plus the
    /// constant, then the upper or lower 16 bits if the expression asks for
    /// them.
    ///
    /// An undefined label is reported on stderr and counts as 0.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::ImmediateExpression;
    /// use spimulator::machine::Machine;
    /// use spimulator::symbol_table::LabelId;
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// let buffer: LabelId = machine.record_label("buffer", 0x1001_0004, false);
    /// let expr: ImmediateExpression = ImmediateExpression {
    ///     offset: 8,
    ///     symbol: Some(buffer),
    ///     ..ImmediateExpression::default()
    /// };
    /// assert_eq!(machine.evaluate_immediate_expression(&expr), 0x1001_000c);
    /// assert_eq!(machine.evaluate_immediate_expression(&expr.upper_bits()), 0x1001);
    /// assert_eq!(machine.evaluate_immediate_expression(&expr.lower_bits()), 0x000c);
    /// ```
    pub fn evaluate_immediate_expression(&self, expr: &ImmediateExpression) -> i32 {
        let value: i32 = match expr.symbol {
            None => expr.offset,
            Some(id) if self.symbols.label(id).is_defined() => expr
                .offset
                .wrapping_add(self.symbols.label(id).address as i32),
            Some(id) => {
                error(&format!(
                    "Evaluated undefined symbol: {}\n",
                    self.symbols.label(id).name
                ));
                0
            }
        };
        if expr.bits > 0 {
            (value >> 16) & 0xffff
        } else if expr.bits < 0 {
            value & 0xffff
        } else {
            value
        }
    }

    /// True if the expression has no label, or its label is defined.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::ImmediateExpression;
    /// use spimulator::machine::Machine;
    /// use spimulator::symbol_table::LabelId;
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// assert!(machine.expression_is_known(&ImmediateExpression::constant(4)));
    /// let later: LabelId = machine.symbols.lookup("later");
    /// let expr: ImmediateExpression = ImmediateExpression {
    ///     symbol: Some(later),
    ///     ..ImmediateExpression::default()
    /// };
    /// assert!(!machine.expression_is_known(&expr));
    /// machine.record_label("later", 0x0040_0010, false);
    /// assert!(machine.expression_is_known(&expr));
    /// ```
    pub fn expression_is_known(&self, expr: &ImmediateExpression) -> bool {
        expr.symbol
            .is_none_or(|id: LabelId| self.symbols.label(id).is_defined())
    }

    // ----- Where the next instruction goes -----

    /// Start the user text segment at `address` (`text_begins_at_point`), and
    /// send the next instructions there.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// let mut machine: Machine = Machine::new();
    /// machine.text_begins_at_point(0x0040_0000);
    /// assert_eq!(machine.asm.next_text_location, 0x0040_0000);
    /// assert_eq!(machine.current_text_location(), 0x0040_0000);
    /// ```
    pub fn text_begins_at_point(&mut self, address: u32) {
        self.asm.next_text_location = address;
        self.asm.text_in_kernel = false;
    }

    /// Start the kernel text segment at `address`.  The next instructions
    /// still go to the user text segment, until
    /// [`Machine::user_kernel_text_segment`] says otherwise.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// let mut machine: Machine = Machine::new();
    /// machine.kernel_text_begins_at_point(0x8000_0180);
    /// assert_eq!(machine.asm.next_kernel_text_location, 0x8000_0180);
    /// assert!(!machine.asm.text_in_kernel);
    /// ```
    pub fn kernel_text_begins_at_point(&mut self, address: u32) {
        self.asm.next_kernel_text_location = address;
        self.asm.text_in_kernel = false;
    }

    /// Advance the text PC to a multiple of `2^alignment` (`.align` in
    /// the text segment), moving this line's labels along.
    ///
    /// An `alignment` of 0 changes nothing.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// let mut machine: Machine = Machine::new();
    /// machine.text_begins_at_point(0x0040_0004);
    /// machine.align_text(3);
    /// assert_eq!(machine.current_text_location(), 0x0040_0008);
    /// // Already a multiple of 8.
    /// machine.align_text(3);
    /// assert_eq!(machine.current_text_location(), 0x0040_0008);
    /// ```
    pub fn align_text(&mut self, alignment: i32) {
        if alignment == 0 {
            return;
        }
        let round = |program_counter: u32| -> u32 {
            program_counter
                .wrapping_add(1u32.wrapping_shl(alignment as u32))
                .wrapping_sub(1)
                & 0xffff_ffffu32.wrapping_shl(alignment as u32)
        };
        if self.asm.text_in_kernel {
            self.asm.next_kernel_text_location = round(self.asm.next_kernel_text_location);
            self.fix_current_label_address(self.asm.next_kernel_text_location);
        } else {
            self.asm.next_text_location = round(self.asm.next_text_location);
            self.fix_current_label_address(self.asm.next_text_location);
        }
    }

    /// Set the text PC of the segment in use, user or kernel (`.text ADDR`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// let mut machine: Machine = Machine::new();
    /// machine.set_text_location(0x0040_0100);
    /// assert_eq!(machine.asm.next_text_location, 0x0040_0100);
    /// machine.user_kernel_text_segment(true);
    /// machine.set_text_location(0x8000_0200);
    /// assert_eq!(machine.asm.next_kernel_text_location, 0x8000_0200);
    /// assert_eq!(machine.asm.next_text_location, 0x0040_0100);
    /// ```
    pub fn set_text_location(&mut self, address: u32) {
        if self.asm.text_in_kernel {
            self.asm.next_kernel_text_location = address;
        } else {
            self.asm.next_text_location = address;
        }
    }

    /// The address the next instruction goes to (`current_text_location`).
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::{KERNEL_TEXT_BOTTOM, TEXT_BOTTOM};
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// assert_eq!(machine.current_text_location(), TEXT_BOTTOM);
    /// machine.user_kernel_text_segment(true);
    /// assert_eq!(machine.current_text_location(), KERNEL_TEXT_BOTTOM);
    /// ```
    pub fn current_text_location(&self) -> u32 {
        if self.asm.text_in_kernel {
            self.asm.next_kernel_text_location
        } else {
            self.asm.next_text_location
        }
    }

    /// Step the text PC of the segment in use by `delta` bytes, past an
    /// instruction just stored.
    ///
    /// # Panics
    ///
    /// Unwinds with `run_error` when the PC reaches the top of its segment.
    fn increment_text_location(&mut self, delta: u32) {
        if self.asm.text_in_kernel {
            self.asm.next_kernel_text_location =
                self.asm.next_kernel_text_location.wrapping_add(delta);
            if self.mem.kernel_text_top <= self.asm.next_kernel_text_location {
                crate::machine::run_error("Can't expand kernel text segment\n");
            }
        } else {
            self.asm.next_text_location = self.asm.next_text_location.wrapping_add(delta);
            if self.mem.text_top <= self.asm.next_text_location {
                crate::machine::run_error("Can't expand text segment\n");
            }
        }
    }

    /// Send the next instructions to the kernel or the user text segment.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// let mut machine: Machine = Machine::new();
    /// machine.user_kernel_text_segment(true);
    /// assert!(machine.asm.text_in_kernel);
    /// machine.user_kernel_text_segment(false);
    /// assert!(!machine.asm.text_in_kernel);
    /// ```
    pub fn user_kernel_text_segment(&mut self, to_kernel: bool) {
        self.asm.text_in_kernel = to_kernel;
    }

    // ----- Building instructions -----

    /// Start emitting the real instructions of the source instruction
    /// `mnemonic` (`expansion_begin`); `is_pseudo` says it is a
    /// pseudo-instruction.  Nested calls count, and only the outermost
    /// records.  The example of [`Machine::expansion_end`] shows it.
    pub fn expansion_begin(&mut self, mnemonic: &str, is_pseudo: bool) {
        self.asm.expansion_depth += 1;
        if self.asm.expansion_depth > 1 {
            return;
        }
        // The opcode table's copy of the name outlives the AST.
        self.asm.expansion_mnemonic =
            crate::opcodes::keyword_row(mnemonic.as_bytes()).map(|row: &OpcodeRow| row.name);
        self.asm.expansion_is_pseudo = is_pseudo;
        self.asm.expansion_instructions.clear();
    }

    /// Finish the source instruction [`Machine::expansion_begin`] started
    /// (`expansion_end`): when it was a pseudo-instruction or became more
    /// than one real instruction, each of them records what it is part of.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.expansion_begin("li", true);
    /// machine.expansion_end();
    /// assert_eq!(machine.asm.expansion_depth, 0);
    /// assert!(machine.asm.expansion_instructions.is_empty());
    /// ```
    pub fn expansion_end(&mut self) {
        self.asm.expansion_depth -= 1;
        if self.asm.expansion_depth > 0 {
            return;
        }
        let instructions: Vec<InstRef> = std::mem::take(&mut self.asm.expansion_instructions);
        if let Some(mnemonic) = self.asm.expansion_mnemonic {
            if self.asm.expansion_is_pseudo || instructions.len() > 1 {
                for instruction in &instructions {
                    let mut instruction: RefMut<'_, Instruction> = instruction.borrow_mut();
                    instruction.expansion_of = Some(mnemonic);
                    instruction.expansion_of_pseudo = self.asm.expansion_is_pseudo;
                }
            }
        }
    }

    /// Store an instruction at the next text address (`store_instruction`).
    /// In the data segment, an instruction is stored as its encoding.
    ///
    /// In the text segment the instruction also gets its source line and, if
    /// it has none yet, its encoding, the teaching mode's file and line, and the `-listing`
    /// trace records it.
    ///
    /// # Panics
    ///
    /// Unwinds with `run_error` when the text segment is full.
    fn store_instruction(&mut self, instruction: InstRef) {
        if self.asm.data_dir {
            self.store_word(instruction.borrow().encode());
        } else if self.asm.text_directive {
            let at: u32 = self.current_text_location();
            self.exception_occurred = false;
            self.memory_write_instruction(at, Some(instruction.clone()));
            if self.exception_occurred {
                error(&format!("Invalid address (0x{at:08x}) for instruction\n"));
            } else {
                self.increment_text_location(4);
            }
            let source: Option<Rc<[u8]>> = if self.asm.emit_source_active {
                self.asm.emit_source_text.clone()
            } else {
                self.scanner.source_line().map(Rc::from)
            };
            let encoding: i32 = {
                let mut instruction: RefMut<'_, Instruction> = instruction.borrow_mut();
                instruction.source = source;
                if instruction.encoding == 0 {
                    instruction.encoding = instruction.encode();
                }
                instruction.source_file = self.explain.sources.current() as u8;
                instruction.source_line_number = self.scanner.line_no();
                instruction.encoding
            };
            if self.asm.expansion_depth > 0 && self.asm.expansion_instructions.len() < EXPANSION_MAX
            {
                self.asm.expansion_instructions.push(instruction.clone());
            }
            self.listing_text_instruction(at, encoding as u32);
        } else {
            // Never reached: the parser always sets data_dir and text_directive as a pair, one true.
            crate::machine::fatal_error("internal error: store_instruction: neither the data nor the text segment is active\n");
        }
    }

    /// Build and store an I-type instruction (`i_type`).
    ///
    /// On the extended machine, an immediate that does not fit in 16 bits (or
    /// a label not defined yet, of which all 32 bits are wanted) produces a
    /// sequence of instructions that builds the value in `$at` first.  On the
    /// bare machine the instruction is stored as it is, and a label not
    /// defined yet is recorded as a forward reference.
    ///
    /// # Panics
    ///
    /// Unwinds with `run_error` when the text segment is full.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::{ImmediateExpression, InstRef};
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::TEXT_BOTTOM;
    /// use spimulator::opcodes::TOKEN_ADDIU_OPCODE;
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// // addiu $t0, $zero, 7 fits in one instruction.
    /// machine.i_type(TOKEN_ADDIU_OPCODE, 8, 0, &ImmediateExpression::constant(7));
    /// let small: InstRef = machine.memory_read_instruction(TEXT_BOTTOM).unwrap();
    /// assert_eq!(small.borrow().encoding, 0x2408_0007);
    /// assert_eq!(machine.current_text_location(), TEXT_BOTTOM + 4);
    /// // addiu $t0, $zero, 0x12345678 becomes lui $at, 0x1234 and
    /// // ori $t0, $at, 0x5678.
    /// machine.i_type(TOKEN_ADDIU_OPCODE, 8, 0, &ImmediateExpression::constant(0x1234_5678));
    /// let lui: InstRef = machine.memory_read_instruction(TEXT_BOTTOM + 4).unwrap();
    /// let ori: InstRef = machine.memory_read_instruction(TEXT_BOTTOM + 8).unwrap();
    /// assert_eq!(lui.borrow().encoding, 0x3c01_1234);
    /// assert_eq!(ori.borrow().encoding, 0x3428_5678);
    /// ```
    pub fn i_type(
        &mut self,
        opcode: i32,
        target_register: i32,
        source_register: i32,
        expr: &ImmediateExpression,
    ) {
        let mut instruction: Instruction = Instruction::new(opcode);
        instruction.set_source_register(source_register);
        instruction.set_target_register(target_register);
        instruction.expr = Some(*expr);
        let instruction: InstRef = instruction.into_ref();
        if self.expression_is_known(expr) {
            let value: i32 = self.evaluate_immediate_expression(expr);
            let bits: u32 = value as u32;
            let too_big: bool = if is_sign_extended_immediate(opcode, expr) {
                bits & 0xffff_8000 != 0 && bits & 0xffff_8000 != 0xffff_8000
            } else {
                bits & 0xffff_0000 != 0
            };
            if !self.options.bare_machine && too_big {
                self.i_type_full_word(opcode, target_register, source_register, expr, true, value);
                return;
            }
            self.resolve_a_label(&instruction);
        } else if self.options.bare_machine || expr.bits != 0 {
            // The value is unknown, but only 16 bits of it are needed.
            let id: LabelId = expr.symbol.expect("an unknown expression has a label");
            self.record_inst_uses_symbol(&instruction, id);
        } else {
            // All 32 bits of an unknown value: assume it will not fit.
            self.i_type_full_word(opcode, target_register, source_register, expr, false, 0);
            return;
        }
        self.store_instruction(instruction);
    }

    /// Build an I-type instruction whose immediate does not fit in 16
    /// bits, using `$at` (`i_type_full_word`).
    ///
    /// A load or store goes through `$gp` for a small-data label, and
    /// otherwise through `lui $at` (plus `addu $at, $at, base` when there is a
    /// base register).  A branch keeps the low 16 bits.  Any other instruction
    /// loads the value with [`Machine::produce_immediate`], straight into the
    /// target register when the instruction only loads a value (`ori`, `addi`,
    /// `addiu` or `lui` on `$zero`), else into `$at` followed by the
    /// register form of the instruction.
    fn i_type_full_word(
        &mut self,
        opcode: i32,
        target_register: i32,
        source_register: i32,
        expr: &ImmediateExpression,
        value_known: bool,
        value: i32,
    ) {
        let global_pointer_offset: Option<i32> =
            self.global_pointer_relative_offset(expr, source_register);
        if opcode_is_load_store(opcode) {
            if let Some(offset) = global_pointer_offset {
                self.i_type(
                    opcode,
                    target_register,
                    GLOBAL_POINTER_REGISTER as i32,
                    &ImmediateExpression::constant(offset),
                );
            } else if value_known {
                let mut high: i32 = (value >> 16) & 0xffff;
                let low: i32 = value & 0xffff;
                if !(high == 0 && low & 0x8000 == 0) && !(high == 0xffff && low & 0x8000 != 0) {
                    // Some of the high 16 bits are set.
                    if low & 0x8000 != 0 {
                        // The load sign-extends the low half; compensate.
                        high += 1;
                    }
                    self.i_type(TOKEN_LUI_OPCODE, 1, 0, &ImmediateExpression::constant(high));
                    if source_register != 0 {
                        self.r_type(TOKEN_ADDU_OPCODE, 1, 1, source_register);
                    }
                    self.i_type(
                        opcode,
                        target_register,
                        1,
                        &ImmediateExpression::constant(low).lower_bits(),
                    );
                } else {
                    // Sign-extending the low half gives the high half.
                    self.i_type(
                        opcode,
                        target_register,
                        source_register,
                        &ImmediateExpression::constant(low),
                    );
                }
            } else {
                self.i_type(TOKEN_LUI_OPCODE, 1, 0, &expr.upper_bits());
                if source_register != 0 {
                    self.r_type(TOKEN_ADDU_OPCODE, 1, 1, source_register);
                }
                self.i_type(opcode, target_register, 1, &expr.lower_bits());
            }
        } else if opcode_is_branch(opcode) {
            // This only allows branches +/- 32K, which is not correct!
            self.i_type(opcode, target_register, source_register, &expr.lower_bits());
        } else if let Some(offset) = global_pointer_offset {
            let op: i32 = if opcode == TOKEN_LUI_OPCODE {
                TOKEN_ADDIU_OPCODE
            } else {
                opcode
            };
            self.i_type(
                op,
                target_register,
                GLOBAL_POINTER_REGISTER as i32,
                &ImmediateExpression::constant(offset),
            );
        } else if matches!(
            opcode,
            TOKEN_ORI_OPCODE | TOKEN_ADDI_OPCODE | TOKEN_ADDIU_OPCODE | TOKEN_LUI_OPCODE
        ) && source_register == 0
        {
            self.produce_immediate(expr, target_register, value_known, value);
        } else {
            self.produce_immediate(expr, 1, value_known, value);
            self.r_type(
                crate::pseudo_op::immediate_opcode_to_opcode(opcode),
                target_register,
                source_register,
                1,
            );
        }
    }

    /// The offset from `$gp` of an expression on a small-data label, if it
    /// fits in 16 bits and no base register is used.
    ///
    /// ```text
    /// label at offset 0x20 of the small-data area, expression label+4,
    /// no base register                                   Some(0x24)
    /// the same with a base register                      None
    /// a label that is not in the small-data area         None
    /// ```
    fn global_pointer_relative_offset(
        &self,
        expr: &ImmediateExpression,
        source_register: i32,
    ) -> Option<i32> {
        let label: &Label = self.symbols.label(expr.symbol?);
        if !label.gp || source_register != 0 {
            return None;
        }
        let offset: i32 = (label.address + i64::from(expr.offset)) as i32;
        (-0x8000..=0x7fff).contains(&offset).then_some(offset)
    }

    /// Load a 32-bit value into register `target_register` with `lui` and/or
    /// `ori` (`produce_immediate`).  A value known to have a zero lower half
    /// takes the `lui` alone, one known to have a zero upper half takes the
    /// `ori` alone, and any other (or an unknown one) takes both, through
    /// `$at`.
    ///
    /// ```text
    /// 0x12340000   lui  $t0, 0x1234
    /// 0x00005678   ori  $t0, $zero, 0x5678
    /// 0x12345678   lui  $at, 0x1234
    ///              ori  $t0, $at, 0x5678
    /// ```
    fn produce_immediate(
        &mut self,
        expr: &ImmediateExpression,
        target_register: i32,
        value_known: bool,
        value: i32,
    ) {
        if value_known && value & 0xffff == 0 {
            self.i_type(TOKEN_LUI_OPCODE, target_register, 0, &expr.upper_bits());
        } else if value_known && value as u32 & 0xffff_0000 == 0 {
            self.i_type(TOKEN_ORI_OPCODE, target_register, 0, &expr.lower_bits());
        } else {
            self.i_type(TOKEN_LUI_OPCODE, 1, 0, &expr.upper_bits());
            self.i_type(TOKEN_ORI_OPCODE, target_register, 1, &expr.lower_bits());
        }
    }

    /// Build and store a jump (`j_type`).  Only the label of `target` is
    /// used; its constant part is dropped.  A label not defined yet is
    /// recorded as a forward reference.
    ///
    /// # Panics
    ///
    /// Unwinds with `run_error` when the text segment is full.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::{ImmediateExpression, InstRef};
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::TEXT_BOTTOM;
    /// use spimulator::opcodes::TOKEN_J_OPCODE;
    /// use spimulator::symbol_table::LabelId;
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// let main: LabelId = machine.record_label("main", TEXT_BOTTOM, false);
    /// let target: ImmediateExpression = ImmediateExpression {
    ///     symbol: Some(main),
    ///     ..ImmediateExpression::default()
    /// };
    /// machine.j_type(TOKEN_J_OPCODE, &target);
    /// let jump: InstRef = machine.memory_read_instruction(TEXT_BOTTOM).unwrap();
    /// // The target field is the address divided by 4.
    /// assert_eq!(jump.borrow().target(), TEXT_BOTTOM >> 2);
    /// assert_eq!(jump.borrow().encoding, 0x0810_0000);
    /// ```
    pub fn j_type(&mut self, opcode: i32, target: &ImmediateExpression) {
        let target: ImmediateExpression = ImmediateExpression {
            offset: 0,
            program_counter_relative: false,
            ..*target
        };
        let mut instruction: Instruction = Instruction::new(opcode);
        instruction.expr = Some(target);
        let instruction: InstRef = instruction.into_ref();
        match target.symbol {
            Some(id) if !self.symbols.label(id).is_defined() => {
                self.record_inst_uses_symbol(&instruction, id);
            }
            _ => self.resolve_a_label(&instruction),
        }
        self.store_instruction(instruction);
    }

    /// Build and store an R-type instruction (`r_type`).
    ///
    /// # Panics
    ///
    /// Unwinds with `run_error` when the text segment is full.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::InstRef;
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::TEXT_BOTTOM;
    /// use spimulator::opcodes::TOKEN_ADDU_OPCODE;
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// // addu $t2, $t0, $t1
    /// machine.r_type(TOKEN_ADDU_OPCODE, 10, 8, 9);
    /// let addu: InstRef = machine.memory_read_instruction(TEXT_BOTTOM).unwrap();
    /// assert_eq!(addu.borrow().encoding, 0x0109_5021);
    /// assert_eq!(machine.current_text_location(), TEXT_BOTTOM + 4);
    /// ```
    pub fn r_type(
        &mut self,
        opcode: i32,
        destination_register: i32,
        source_register: i32,
        target_register: i32,
    ) {
        self.store_instruction(
            Instruction::r_type(
                opcode,
                destination_register,
                source_register,
                target_register,
            )
            .into_ref(),
        );
    }

    /// Build and store a coprocessor R-type instruction (`r_coprocessor_type`).
    ///
    /// # Panics
    ///
    /// Unwinds with `run_error` when the text segment is full.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::InstRef;
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::TEXT_BOTTOM;
    /// use spimulator::opcodes::TOKEN_ADD_S_OPCODE;
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// // add.s $f2, $f4, $f6
    /// machine.r_coprocessor_type(TOKEN_ADD_S_OPCODE, 2, 4, 6);
    /// let add_s: InstRef = machine.memory_read_instruction(TEXT_BOTTOM).unwrap();
    /// assert_eq!(add_s.borrow().encoding, 0x4606_2080);
    /// ```
    pub fn r_coprocessor_type(
        &mut self,
        opcode: i32,
        floating_point_destination: i32,
        fs: i32,
        floating_point_target: i32,
    ) {
        let mut instruction: Instruction =
            Instruction::r_type(opcode, fs, 0, floating_point_target);
        instruction.set_shift_amount(floating_point_destination);
        self.store_instruction(instruction.into_ref());
    }

    /// Build and store a shift by a constant (`r_shift_amount_type`).  Only
    /// the low 5 bits of `shift_amount` are used.
    ///
    /// # Panics
    ///
    /// Unwinds with `run_error` when the text segment is full.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::InstRef;
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::TEXT_BOTTOM;
    /// use spimulator::opcodes::TOKEN_SLL_OPCODE;
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// // sll $t0, $t1, 4, and again with a shift amount of 32 + 4.
    /// machine.r_shift_amount_type(TOKEN_SLL_OPCODE, 8, 9, 4);
    /// machine.r_shift_amount_type(TOKEN_SLL_OPCODE, 8, 9, 36);
    /// let first: InstRef = machine.memory_read_instruction(TEXT_BOTTOM).unwrap();
    /// let second: InstRef = machine.memory_read_instruction(TEXT_BOTTOM + 4).unwrap();
    /// assert_eq!(first.borrow().encoding, 0x0009_4100);
    /// assert_eq!(second.borrow().encoding, 0x0009_4100);
    /// ```
    pub fn r_shift_amount_type(
        &mut self,
        opcode: i32,
        destination_register: i32,
        target_register: i32,
        shift_amount: i32,
    ) {
        let mut instruction: Instruction =
            Instruction::r_type(opcode, destination_register, 0, target_register);
        instruction.set_shift_amount(shift_amount & 0x1f);
        self.store_instruction(instruction.into_ref());
    }

    /// Build and store a floating-point compare (`r_condition_type`).  The
    /// compare's condition bits say which outcomes (unordered, equal,
    /// less) make it true, and whether NaN operands trap.
    ///
    /// `condition_code` is the number of the condition flag the compare sets
    /// (0 to 7).
    ///
    /// # Panics
    ///
    /// Unwinds with `run_error` when the text segment is full.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::InstRef;
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::TEXT_BOTTOM;
    /// use spimulator::opcodes::TOKEN_C_EQ_D_OPCODE;
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// // c.eq.d $f2, $f4, then the same compare setting condition flag 1.
    /// machine.r_condition_type(TOKEN_C_EQ_D_OPCODE, 2, 4, 0);
    /// machine.r_condition_type(TOKEN_C_EQ_D_OPCODE, 2, 4, 1);
    /// let flag_0: InstRef = machine.memory_read_instruction(TEXT_BOTTOM).unwrap();
    /// let flag_1: InstRef = machine.memory_read_instruction(TEXT_BOTTOM + 4).unwrap();
    /// // The low four bits are the condition: 2 is "equal".
    /// assert_eq!(flag_0.borrow().encoding, 0x4624_1032);
    /// assert_eq!(flag_0.borrow().source_register(), 2);
    /// assert_eq!(flag_1.borrow().encoding, 0x4624_1132);
    /// ```
    pub fn r_condition_type(
        &mut self,
        opcode: i32,
        fs: i32,
        floating_point_target: i32,
        condition_code: i32,
    ) {
        const UN: i32 = 0x1;
        const EQ: i32 = 0x2;
        const LT: i32 = 0x4;
        const IN: i32 = 0x8;
        let mut instruction: Instruction =
            Instruction::r_type(opcode, fs, 0, floating_point_target);
        instruction.set_shift_amount(condition_code << 2);
        let condition: i32 = match opcode {
            TOKEN_C_EQ_D_OPCODE | TOKEN_C_EQ_S_OPCODE => EQ,
            TOKEN_C_LE_D_OPCODE | TOKEN_C_LE_S_OPCODE => IN | LT | EQ,
            TOKEN_C_LT_D_OPCODE | TOKEN_C_LT_S_OPCODE => IN | LT,
            TOKEN_C_NGE_D_OPCODE | TOKEN_C_NGE_S_OPCODE => IN | LT | UN,
            TOKEN_C_NGLE_D_OPCODE | TOKEN_C_NGLE_S_OPCODE => IN | UN,
            TOKEN_C_NGL_D_OPCODE | TOKEN_C_NGL_S_OPCODE => IN | EQ | UN,
            TOKEN_C_NGT_D_OPCODE | TOKEN_C_NGT_S_OPCODE => IN | LT | EQ | UN,
            TOKEN_C_OLT_D_OPCODE | TOKEN_C_OLT_S_OPCODE => LT,
            TOKEN_C_OLE_D_OPCODE | TOKEN_C_OLE_S_OPCODE => LT | EQ,
            TOKEN_C_SEQ_D_OPCODE | TOKEN_C_SEQ_S_OPCODE => IN | EQ,
            TOKEN_C_SF_D_OPCODE | TOKEN_C_SF_S_OPCODE => IN,
            TOKEN_C_F_D_OPCODE | TOKEN_C_F_S_OPCODE => 0,
            TOKEN_C_UEQ_D_OPCODE | TOKEN_C_UEQ_S_OPCODE => EQ | UN,
            TOKEN_C_ULT_D_OPCODE | TOKEN_C_ULT_S_OPCODE => LT | UN,
            TOKEN_C_ULE_D_OPCODE | TOKEN_C_ULE_S_OPCODE => LT | EQ | UN,
            TOKEN_C_UN_D_OPCODE | TOKEN_C_UN_S_OPCODE => UN,
            // Never reached: only FP_CMP_FS_FT_INST rows reach here, and the arms above
            // are all 32 of them (16 conditions, .s and .d).
            _ => crate::machine::fatal_error(&format!(
                "internal error: r_cond_type: not an FP compare: {opcode}\n"
            )),
        };
        instruction.set_source_register(condition);
        self.store_instruction(instruction.into_ref());
    }

    // ----- Filling in labels -----

    /// Fill in the label of an instruction about to be stored at the
    /// current text (or data) address (`resolve_a_label`).
    ///
    /// See [`Machine::resolve_a_label_subtract`].
    fn resolve_a_label(&mut self, instruction: &InstRef) {
        let program_counter: u32 = if self.asm.data_dir {
            self.current_data_location()
        } else {
            self.current_text_location()
        };
        self.resolve_a_label_subtract(instruction, program_counter);
    }

    /// Fill in the immediate or target field of the instruction at
    /// `program_counter` now that its label is known
    /// (`resolve_a_label_subtract`), and compute its encoding.
    ///
    /// A branch gets the distance to its label in words (one less with
    /// `-delayed_branches`), a jump the label's address divided by 4, any
    /// other instruction the value of its expression.  A label still
    /// undefined, a branch or jump out of range and a value too large for the
    /// field are reported on stderr.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::{ImmediateExpression, InstRef, Instruction};
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::TEXT_BOTTOM;
    /// use spimulator::opcodes::TOKEN_BEQ_OPCODE;
    /// use spimulator::symbol_table::LabelId;
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// let done: LabelId = machine.record_label("done", TEXT_BOTTOM + 16, false);
    /// // beq $zero, $zero, done
    /// let mut branch: Instruction = Instruction::new(TOKEN_BEQ_OPCODE);
    /// branch.expr = Some(ImmediateExpression {
    ///     symbol: Some(done),
    ///     program_counter_relative: true,
    ///     ..ImmediateExpression::default()
    /// });
    /// let branch: InstRef = branch.into_ref();
    /// machine.resolve_a_label_subtract(&branch, TEXT_BOTTOM);
    /// // Sixteen bytes ahead is four words.
    /// assert_eq!(branch.borrow().immediate(), 4);
    /// assert_eq!(branch.borrow().encoding, 0x1000_0004);
    /// ```
    pub fn resolve_a_label_subtract(&mut self, instruction: &InstRef, program_counter: u32) {
        let (opcode, mut expr): (i32, ImmediateExpression) = {
            let instruction: Ref<'_, Instruction> = instruction.borrow();
            (instruction.opcode, instruction.expr.unwrap_or_default())
        };
        if expr.program_counter_relative {
            // The instruction may have moved since it was parsed.
            expr.offset = 0i32.wrapping_sub(program_counter as i32);
            instruction.borrow_mut().expr = Some(expr);
        }
        if !self.expression_is_known(&expr) {
            let name: String = expr.symbol.map_or(String::new(), |id: LabelId| {
                self.symbols.label(id).name.clone()
            });
            error(&format!("Resolving undefined symbol: {name}\n"));
            return;
        }
        let (value, field_mask): (i32, i32) = if opcode_is_branch(opcode) {
            // The whole byte offset: asking for the low 16 bits would
            // truncate a branch more than 32 KB away.
            let whole: ImmediateExpression = ImmediateExpression { bits: 0, ..expr };
            // Drop the low two bits: instructions are on word boundaries.
            let mut word_offset: i32 = self.evaluate_immediate_expression(&whole) / 4;
            if self.options.delayed_branches {
                word_offset -= 1;
            }
            if !(-32768..=32767).contains(&word_offset) {
                error(&format!(
                    "Branch target is out of range (more than 128 KB away) at pc 0x{program_counter:x}\n"
                ));
            }
            (word_offset & 0xffff, 0xffff)
        } else if opcode_is_jump(opcode) {
            let value: i32 = self.evaluate_immediate_expression(&expr);
            if value as u32 & 0xf000_0000 != program_counter & 0xf000_0000 {
                error(&format!(
                    "Target of jump differs in high-order 4 bits from instruction pc 0x{program_counter:x}\n"
                ));
            }
            // The top four bits come from the PC, the low two are 0.
            ((value & 0x0fff_ffff) >> 2, -1)
        } else if opcode_is_load_store(opcode) {
            let value: i32 = self.evaluate_immediate_expression(&expr);
            if value & 0x8000 != 0 {
                self.compensate_lui_for_sign_extension(&expr, program_counter);
            }
            (value, 0xffff)
        } else {
            (self.evaluate_immediate_expression(&expr), 0xffff)
        };
        if value & !field_mask != 0 && value & !field_mask != 0xffff_0000u32 as i32 {
            error("Immediate value is too large for field: ");
            self.print_instruction(program_counter);
        }
        let mut instruction: RefMut<'_, Instruction> = instruction.borrow_mut();
        if opcode_is_jump(opcode) {
            instruction.set_target(value as u32);
        } else {
            instruction.set_immediate(value);
        }
        instruction.encoding = instruction.encode();
    }

    /// A load or store sign-extends its 16-bit offset, so when the low half
    /// of a label's address has bit 15 set, the `lui` that loads the high
    /// half must add 1.  Find that `lui` just before the instruction (or
    /// two before, past an `addu` of a base register) and adjust it.
    fn compensate_lui_for_sign_extension(
        &mut self,
        expr: &ImmediateExpression,
        program_counter: u32,
    ) {
        let previous: Option<InstRef> =
            self.memory_read_instruction(program_counter.wrapping_sub(4));
        let before_previous: Option<InstRef> =
            self.memory_read_instruction(program_counter.wrapping_sub(8));
        let is_matching_lui = |candidate: &Option<InstRef>| -> bool {
            candidate.as_ref().is_some_and(|instruction: &InstRef| {
                let instruction: Ref<'_, Instruction> = instruction.borrow();
                instruction.opcode == TOKEN_LUI_OPCODE
                    && instruction.expr.map(|e: ImmediateExpression| e.symbol) == Some(expr.symbol)
                    && instruction.immediate() == 0
            })
        };
        let target: Option<InstRef> = if is_matching_lui(&previous) {
            previous
        } else if is_matching_lui(&before_previous) {
            before_previous
        } else {
            None
        };
        if let Some(lui) = target {
            let mut lui: RefMut<'_, Instruction> = lui.borrow_mut();
            if let Some(lui_expression) = lui.expr.as_mut() {
                lui_expression.offset = lui_expression.offset.wrapping_add(0x10000);
            }
        }
    }

    // ----- Printing instructions -----

    /// Print the listing line of the instruction at `address` on stderr
    /// (`print_instruction`); see [`Machine::instruction_to_string`].
    pub fn print_instruction(&mut self, address: u32) {
        let text: Vec<u8> = self.instruction_to_string(address);
        crate::machine::error_bytes(&text);
    }

    /// The listing line of the instruction at `address`
    /// (`instruction_to_string`), in the form
    /// [`Machine::format_an_instruction`] gives.
    ///
    /// An address outside the text segments is reported on stderr, and the
    /// line is then empty.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::TEXT_BOTTOM;
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// machine.parser_initialize(b"main: addiu $t0, $zero, 7\n".to_vec(), b"example.s");
    /// let errors: i32 = machine.parse_file();
    /// assert_eq!(errors, 0);
    /// let line: Vec<u8> = machine.instruction_to_string(TEXT_BOTTOM);
    /// // The source line starts at byte column 57.
    /// let expected: &str = "[0x00400000]\t0x24080007  addiu $t0, $r0, 7               \
    ///                       ; 1: main: addiu $t0, $zero, 7\n";
    /// assert_eq!(String::from_utf8(line).unwrap(), expected);
    /// ```
    pub fn instruction_to_string(&mut self, address: u32) -> Vec<u8> {
        // A side-effect-free read: showing an instruction must not raise,
        // or clear, the exception the program's own step raised.
        let Some(instruction) = self.memory_peek_instruction(address) else {
            error(&format!(
                "Can't print instruction not in text segment (0x{address:08x})\n"
            ));
            return Vec::new();
        };
        let mut text: Vec<u8> = Vec::new();
        self.format_an_instruction(&mut text, instruction.as_ref(), address);
        text
    }

    /// Append the listing line of `instruction`, stored at `address`
    /// (`format_an_instruction`):
    ///
    /// `[0x00400000]` TAB `0x8fa40000  lw $a0, 0($sp)` ... `; 183: lw $a0 0($sp)`
    ///
    /// The source line starts at byte column 57 (the TAB counts as one)
    /// when the disassembly is shorter.  An instruction whose immediate came
    /// from a label shows the expression in brackets, and `sll $0, $0, 0` is
    /// shown as `nop`.  Where a breakpoint is set, the line starts with `*`
    /// and shows the instruction the breakpoint replaced.
    ///
    /// The token of an assembler directive or of a pseudo-instruction cannot
    /// be shown: it is reported with `fatal_error`, which ends the process.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::{InstRef, Instruction};
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::TEXT_BOTTOM;
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// let mut out: Vec<u8> = Vec::new();
    /// // addu $t2, $t0, $t1, then the canonical nop, then an empty slot.
    /// let addu: InstRef = Instruction::decode(0x0109_5021).into_ref();
    /// machine.format_an_instruction(&mut out, Some(&addu), TEXT_BOTTOM);
    /// let nop: InstRef = Instruction::decode(0).into_ref();
    /// machine.format_an_instruction(&mut out, Some(&nop), TEXT_BOTTOM + 4);
    /// machine.format_an_instruction(&mut out, None, TEXT_BOTTOM + 8);
    /// let expected: &str = "[0x00400000]\t0x01095021  addu $t2, $t0, $t1\n\
    ///                       [0x00400004]\t0x00000000  nop\n\
    ///                       [0x00400008]\t<none>\n";
    /// assert_eq!(String::from_utf8(out).unwrap(), expected);
    /// ```
    pub fn format_an_instruction(
        &mut self,
        out: &mut Vec<u8>,
        instruction: Option<&InstRef>,
        address: u32,
    ) {
        let line_start: usize = out.len();
        if address != 0 && self.instruction_is_breakpoint(address) {
            self.delete_breakpoint(address);
            out.push(b'*');
            let original: Option<InstRef> = self.memory_read_instruction(address);
            self.format_an_instruction(out, original.as_ref(), address);
            self.add_breakpoint(address);
            return;
        }
        bprint!(out, "[0x{address:08x}]\t");
        let Some(instruction) = instruction else {
            out.extend_from_slice(b"<none>\n");
            return;
        };
        let instruction: Instruction = instruction.borrow().clone();
        let Some(row) = token_row(instruction.opcode) else {
            bprint!(out, "<unknown instruction {}>\n", instruction.opcode);
            return;
        };
        let register_number = |n: usize| -> &'static str { REGISTER_NAMES[n & 0x1f] };
        bprint!(out, "0x{:08x}  {}", instruction.encoding as u32, row.name);
        match row.op_type {
            OpType::BranchCoprocessorConditionInstruction => {
                bprint!(
                    out,
                    "{} {}",
                    instruction.condition_code(),
                    instruction.branch_offset()
                )
            }
            OpType::BranchSourceRegisterLabelInstruction => {
                bprint!(
                    out,
                    " ${} {}",
                    register_number(instruction.source_register()),
                    instruction.branch_offset()
                )
            }
            OpType::SourceRegisterImmediateInstruction => {
                bprint!(
                    out,
                    " ${}, {}",
                    register_number(instruction.source_register()),
                    instruction.immediate()
                )
            }
            // The machine zero-extends the immediate of lui, andi, ori and
            // xori: it is a bit pattern, printed in hex.  The others are
            // signed counts.
            OpType::TargetRegisterImmediateInstruction => match instruction.opcode {
                TOKEN_LUI_OPCODE => bprint!(
                    out,
                    " ${}, 0x{:x}",
                    register_number(instruction.target_register()),
                    instruction.immediate() as u16
                ),
                _ => bprint!(
                    out,
                    " ${}, {}",
                    register_number(instruction.target_register()),
                    instruction.immediate()
                ),
            },
            OpType::TargetRegisterSourceRegisterImmediateInstruction => match instruction.opcode {
                TOKEN_ANDI_OPCODE | TOKEN_ORI_OPCODE | TOKEN_XORI_OPCODE => bprint!(
                    out,
                    " ${}, ${}, 0x{:x}",
                    register_number(instruction.target_register()),
                    register_number(instruction.source_register()),
                    instruction.immediate() as u16
                ),
                _ => bprint!(
                    out,
                    " ${}, ${}, {}",
                    register_number(instruction.target_register()),
                    register_number(instruction.source_register()),
                    instruction.immediate()
                ),
            },
            OpType::BranchSourceRegisterTargetRegisterLabelInstruction => bprint!(
                out,
                " ${}, ${}, {}",
                register_number(instruction.source_register()),
                register_number(instruction.target_register()),
                instruction.branch_offset()
            ),
            OpType::TargetRegisterAddressInstruction => {
                bprint!(
                    out,
                    " ${}, {}(${})",
                    register_number(instruction.target_register()),
                    instruction.immediate(),
                    register_number(instruction.source_register())
                )
            }
            OpType::SourceRegisterInstruction => {
                bprint!(out, " ${}", register_number(instruction.source_register()))
            }
            OpType::DestinationRegisterInstruction => bprint!(
                out,
                " ${}",
                register_number(instruction.destination_register())
            ),
            OpType::TargetRegisterCoprocessorRegisterInstruction => {
                bprint!(
                    out,
                    " ${}, ${}",
                    register_number(instruction.target_register()),
                    register_number(instruction.destination_register())
                )
            }
            OpType::SourceRegisterTargetRegisterInstruction => {
                bprint!(
                    out,
                    " ${}, ${}",
                    register_number(instruction.source_register()),
                    register_number(instruction.target_register())
                )
            }
            OpType::DestinationRegisterSourceRegisterInstruction => {
                bprint!(
                    out,
                    " ${}, ${}",
                    register_number(instruction.destination_register()),
                    register_number(instruction.source_register())
                )
            }
            OpType::DestinationRegisterTargetRegisterShiftAmountInstruction => {
                if instruction.destination_register() == 0
                    && instruction.target_register() == 0
                    && instruction.shift_amount() == 0
                {
                    // `sll $0, $0, 0` is the canonical nop.
                    out.truncate(out.len() - 3);
                    out.extend_from_slice(b"nop");
                } else {
                    bprint!(
                        out,
                        " ${}, ${}, {}",
                        register_number(instruction.destination_register()),
                        register_number(instruction.target_register()),
                        instruction.shift_amount()
                    );
                }
            }
            OpType::DestinationRegisterSourceRegisterTargetRegisterInstruction => bprint!(
                out,
                " ${}, ${}, ${}",
                register_number(instruction.destination_register()),
                register_number(instruction.source_register()),
                register_number(instruction.target_register())
            ),
            OpType::DestinationRegisterTargetRegisterSourceRegisterInstruction => bprint!(
                out,
                " ${}, ${}, ${}",
                register_number(instruction.destination_register()),
                register_number(instruction.target_register()),
                register_number(instruction.source_register())
            ),
            OpType::FloatingPointTargetAddressInstruction => {
                bprint!(
                    out,
                    " $f{}, {}(${})",
                    instruction.floating_point_target(),
                    instruction.immediate(),
                    register_number(instruction.source_register())
                )
            }
            OpType::FloatingPointDestinationSourceInstruction => {
                bprint!(
                    out,
                    " $f{}, $f{}",
                    instruction.floating_point_destination(),
                    instruction.fs()
                )
            }
            OpType::FloatingPointTargetRegisterCoprocessorRegisterInstruction => {
                bprint!(
                    out,
                    " ${}, $f{}",
                    register_number(instruction.target_register()),
                    instruction.fs()
                )
            }
            OpType::FloatingPointCompareSourceTargetInstruction => {
                if instruction.floating_point_destination() == 0 {
                    bprint!(
                        out,
                        " $f{}, $f{}",
                        instruction.fs(),
                        instruction.floating_point_target()
                    );
                } else {
                    bprint!(
                        out,
                        " {}, $f{}, $f{}",
                        instruction.floating_point_destination() >> 2,
                        instruction.fs(),
                        instruction.floating_point_target()
                    );
                }
            }
            OpType::FloatingPointDestinationSourceTargetInstruction => {
                bprint!(
                    out,
                    " $f{}, $f{}, $f{}",
                    instruction.floating_point_destination(),
                    instruction.fs(),
                    instruction.floating_point_target()
                )
            }
            OpType::MoveConditionalTypeInstruction => bprint!(
                out,
                " ${}, ${}, {}",
                register_number(instruction.destination_register()),
                register_number(instruction.source_register()),
                instruction.target_register() >> 2
            ),
            OpType::FloatingPointMoveConditionalTypeInstruction => match instruction.opcode {
                TOKEN_MOVN_S_OPCODE | TOKEN_MOVN_D_OPCODE | TOKEN_MOVZ_S_OPCODE
                | TOKEN_MOVZ_D_OPCODE => {
                    // movn/movz test a general register.
                    bprint!(
                        out,
                        " $f{}, $f{}, ${}",
                        instruction.floating_point_destination(),
                        instruction.fs(),
                        register_number(instruction.target_register())
                    )
                }
                _ => bprint!(
                    out,
                    " $f{}, $f{}, {}",
                    instruction.floating_point_destination(),
                    instruction.fs(),
                    instruction.condition_code()
                ),
            },
            OpType::JTypeInstruction => {
                bprint!(out, " 0x{:08x}", instruction.target().wrapping_shl(2))
            }
            OpType::NoArgumentTypeInstruction => {}
            OpType::AssemblerDirective
            | OpType::PseudoOp
            | OpType::FloatingPointDestinationAddendSourceTargetInstruction => {
                crate::machine::fatal_error("Unknown instruction type in print_inst\n")
            }
        }
        if let Some(expr) = instruction
            .expr
            .filter(|e: &ImmediateExpression| e.symbol.is_some())
        {
            out.extend_from_slice(b" [");
            let base: Option<usize> =
                opcode_is_load_store(instruction.opcode).then_some(instruction.source_register());
            self.format_immediate_expression(out, &expr, base);
            out.push(b']');
        }
        if let Some(source) = &instruction.source {
            // The source line starts at byte column 57 of this line.
            let used: usize = out.len() - line_start;
            for _ in used..57 {
                out.push(b' ');
            }
            out.extend_from_slice(b"; ");
            out.extend_from_slice(source);
        }
        out.push(b'\n');
    }

    /// Append `label+offset` for a listing (`format_immediate_expression`).
    ///
    /// An offset from -10 to 10 is not shown.  A larger one is shown in
    /// decimal and in hexadecimal, and then the base register of a load or
    /// store (`base_register`) follows in parentheses.  A branch's expression
    /// shows the address it is relative to.
    ///
    /// ```text
    /// main                           main
    /// buffer + 16                    buffer+16 (0x00000010)
    /// buffer - 16, base $t0          buffer-16 (-0x00000010)($t0)
    /// done, relative to 0x00400000   done-0x00400000
    /// ```
    fn format_immediate_expression(
        &self,
        out: &mut Vec<u8>,
        expr: &ImmediateExpression,
        base_register: Option<usize>,
    ) {
        if let Some(id) = expr.symbol {
            out.extend_from_slice(self.symbols.label(id).name.as_bytes());
        }
        let offset: i32 = expr.offset;
        if expr.program_counter_relative {
            bprint!(out, "-0x{:08x}", offset.wrapping_neg() as u32);
        } else if offset < -10 {
            bprint!(
                out,
                "-{} (-0x{:08x})",
                offset.wrapping_neg(),
                offset.wrapping_neg() as u32
            );
        } else if offset > 10 {
            bprint!(out, "+{} (0x{:08x})", offset, offset as u32);
        }
        if let Some(base) = base_register {
            if expr.symbol.is_some() && !(-10..=10).contains(&offset) {
                bprint!(out, "(${})", REGISTER_NAMES[base & 0x1f]);
            }
        }
    }

    // ----- Breakpoints -----

    /// True if a breakpoint is set at `address`
    /// (`instruction_is_breakpoint`): the text segment holds the machine's
    /// one breakpoint instruction there.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::TEXT_BOTTOM;
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// machine.parser_initialize(b"main: addiu $t0, $zero, 7\n".to_vec(), b"example.s");
    /// let errors: i32 = machine.parse_file();
    /// assert_eq!(errors, 0);
    /// assert!(!machine.instruction_is_breakpoint(TEXT_BOTTOM));
    /// machine.add_breakpoint(TEXT_BOTTOM);
    /// assert!(machine.instruction_is_breakpoint(TEXT_BOTTOM));
    /// ```
    pub fn instruction_is_breakpoint(&mut self, address: u32) -> bool {
        let slot: Option<InstRef> = self.memory_read_instruction(address);
        slot.is_some_and(|instruction: InstRef| Rc::ptr_eq(&instruction, &self.break_instruction))
    }

    /// Put the breakpoint instruction at `address` and return the instruction
    /// it replaced (`set_breakpoint`).  The answer is `None`, and nothing
    /// changes, if a breakpoint is already there, if the address is outside
    /// the text segments, or if the slot holds no instruction.
    ///
    /// This does not add to the machine's list of breakpoints;
    /// [`Machine::add_breakpoint`] does both.
    ///
    /// # Examples
    ///
    /// ```
    /// use spimulator::instruction::InstRef;
    /// use spimulator::machine::Machine;
    /// use spimulator::memory::TEXT_BOTTOM;
    /// use spimulator::opcodes::TOKEN_ADDIU_OPCODE;
    /// let mut machine: Machine = Machine::new();
    /// machine.initialize_world(None, false);
    /// machine.parser_initialize(b"main: addiu $t0, $zero, 7\n".to_vec(), b"example.s");
    /// let errors: i32 = machine.parse_file();
    /// assert_eq!(errors, 0);
    /// let replaced: Option<InstRef> = machine.set_breakpoint(TEXT_BOTTOM);
    /// assert_eq!(replaced.unwrap().borrow().opcode, TOKEN_ADDIU_OPCODE);
    /// assert!(machine.instruction_is_breakpoint(TEXT_BOTTOM));
    /// // A second breakpoint at the same address is refused.
    /// assert!(machine.set_breakpoint(TEXT_BOTTOM).is_none());
    /// // A slot that holds no instruction gets no breakpoint.
    /// assert!(machine.set_breakpoint(TEXT_BOTTOM + 0x100).is_none());
    /// assert!(!machine.instruction_is_breakpoint(TEXT_BOTTOM + 0x100));
    /// ```
    pub fn set_breakpoint(&mut self, address: u32) -> Option<InstRef> {
        self.exception_occurred = false;
        let old: InstRef = self.memory_read_instruction(address)?;
        if Rc::ptr_eq(&old, &self.break_instruction) {
            return None;
        }
        let breakpoint: InstRef = self.break_instruction.clone();
        self.memory_write_instruction(address, Some(breakpoint));
        if self.exception_occurred {
            None
        } else {
            Some(old)
        }
    }
}

/// Unit tests for the private helpers.
#[cfg(test)]
mod tests {
    use super::*;
    use crate::memory::TEXT_BOTTOM;

    /// A machine with its memory set up and no exception handler loaded.
    fn machine() -> Machine {
        let mut machine: Machine = Machine::new();
        machine.initialize_world(None, false);
        machine
    }

    /// The encoding of the instruction stored at `address`.
    fn encoding_at(machine: &mut Machine, address: u32) -> u32 {
        let instruction: InstRef = machine
            .memory_read_instruction(address)
            .expect("an instruction was stored there");
        let encoding: i32 = instruction.borrow().encoding;
        encoding as u32
    }

    /// The decoder's three builders put each field in its slot.
    #[test]
    fn decoded_instruction_builders_fill_their_fields() {
        let r: Instruction = Instruction::make_r(0x0109_5021, TOKEN_ADDU_OPCODE, 8, 9, 10, 0);
        assert_eq!(
            (
                r.source_register(),
                r.target_register(),
                r.destination_register()
            ),
            (8, 9, 10)
        );
        assert_eq!(r.encoding, 0x0109_5021);
        let i: Instruction = Instruction::make_i(0x2408_fff9, TOKEN_ADDIU_OPCODE, 0, 8, 0xfff9);
        assert_eq!(
            (i.source_register(), i.target_register(), i.immediate()),
            (0, 8, -7)
        );
        assert_eq!(i.encoding, 0x2408_fff9);
        let c: Instruction =
            Instruction::make_coprocessor_r(0x4606_2080, TOKEN_ADD_S_OPCODE, 4, 6, 2);
        assert_eq!(
            (
                c.fs(),
                c.floating_point_target(),
                c.floating_point_destination()
            ),
            (4, 6, 2)
        );
        assert_eq!(c.source_register(), 0);
    }

    /// Arithmetic immediates are sign-extended, logical ones are not, and
    /// a load's offset is unless it is one half of a label's address.
    #[test]
    fn is_sign_extended_immediate_by_opcode_and_bits() {
        let whole: ImmediateExpression = ImmediateExpression::constant(4);
        assert!(is_sign_extended_immediate(TOKEN_ADDIU_OPCODE, &whole));
        assert!(!is_sign_extended_immediate(TOKEN_ORI_OPCODE, &whole));
        assert!(is_sign_extended_immediate(TOKEN_LW_OPCODE, &whole));
        assert!(!is_sign_extended_immediate(
            TOKEN_LW_OPCODE,
            &whole.lower_bits()
        ));
    }

    /// Only a small-data label with no base register has a `$gp` offset.
    #[test]
    fn global_pointer_relative_offset_needs_a_small_data_label_and_no_base() {
        let mut machine: Machine = machine();
        let id: LabelId = machine.symbols.lookup("counter");
        machine.symbols.label_mut(id).address = 0x20;
        let expr: ImmediateExpression = ImmediateExpression {
            offset: 4,
            symbol: Some(id),
            ..ImmediateExpression::default()
        };
        assert_eq!(machine.global_pointer_relative_offset(&expr, 0), None);
        machine.symbols.label_mut(id).gp = true;
        assert_eq!(machine.global_pointer_relative_offset(&expr, 0), Some(0x24));
        assert_eq!(machine.global_pointer_relative_offset(&expr, 8), None);
        let constant: ImmediateExpression = ImmediateExpression::constant(4);
        assert_eq!(machine.global_pointer_relative_offset(&constant, 0), None);
    }

    /// A zero half of a known value costs no instruction.
    #[test]
    fn produce_immediate_uses_lui_ori_or_both() {
        let mut machine: Machine = machine();
        let upper_only: ImmediateExpression = ImmediateExpression::constant(0x1234_0000);
        machine.produce_immediate(&upper_only, 8, true, 0x1234_0000);
        let lower_only: ImmediateExpression = ImmediateExpression::constant(0x5678);
        machine.produce_immediate(&lower_only, 8, true, 0x5678);
        let both: ImmediateExpression = ImmediateExpression::constant(0x1234_5678);
        machine.produce_immediate(&both, 8, true, 0x1234_5678);
        // lui $t0, 0x1234
        assert_eq!(encoding_at(&mut machine, TEXT_BOTTOM), 0x3c08_1234);
        // ori $t0, $zero, 0x5678
        assert_eq!(encoding_at(&mut machine, TEXT_BOTTOM + 4), 0x3408_5678);
        // lui $at, 0x1234 and ori $t0, $at, 0x5678
        assert_eq!(encoding_at(&mut machine, TEXT_BOTTOM + 8), 0x3c01_1234);
        assert_eq!(encoding_at(&mut machine, TEXT_BOTTOM + 12), 0x3428_5678);
        assert_eq!(machine.current_text_location(), TEXT_BOTTOM + 16);
    }

    /// Small offsets are not shown; large ones are, with the base register.
    #[test]
    fn format_immediate_expression_shows_large_offsets() {
        let mut machine: Machine = machine();
        let id: LabelId = machine.symbols.lookup("buffer");
        let show = |machine: &Machine, expr: ImmediateExpression, base: Option<usize>| -> String {
            let mut out: Vec<u8> = Vec::new();
            machine.format_immediate_expression(&mut out, &expr, base);
            String::from_utf8(out).expect("the label and the numbers are ASCII")
        };
        let at_label: ImmediateExpression = ImmediateExpression {
            symbol: Some(id),
            ..ImmediateExpression::default()
        };
        assert_eq!(show(&machine, at_label, None), "buffer");
        assert_eq!(show(&machine, at_label.plus(10), Some(8)), "buffer");
        assert_eq!(
            show(&machine, at_label.plus(16), None),
            "buffer+16 (0x00000010)"
        );
        assert_eq!(
            show(&machine, at_label.plus(-16), Some(8)),
            "buffer-16 (-0x00000010)($t0)"
        );
        let relative: ImmediateExpression = ImmediateExpression {
            offset: 0i32.wrapping_sub(TEXT_BOTTOM as i32),
            program_counter_relative: true,
            ..at_label
        };
        assert_eq!(show(&machine, relative, None), "buffer-0x00400000");
    }
}
