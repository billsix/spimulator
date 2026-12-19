//! Pseudo-instruction expansions and the parser's error messages
//! (`pseudo-op.c`).
//!
//! A pseudo-instruction is one the assembler accepts but the processor
//! does not have: `rem $t0, $t1, $t2` becomes a check for division by
//! zero, a `div`, and an `mfhi`.  The helpers here append the real
//! instructions to the syntax tree, under the pseudo-instruction's node.

use crate::instruction::ImmediateExpression;
use crate::machine::{error, error_bytes, fatal_error, Machine};
use crate::opcodes::*;

/// The register-register form of an immediate instruction
/// (`immediate_opcode_to_opcode`): `addi` to `add`, `ori` to `or`, ...
///
/// `lui` maps to `addu`, `j` to `jr`, and a constant shift to its variable
/// form.  An opcode with no such form is a bug in the caller: the function
/// prints a message and ends the process through
/// [`fatal_error`](crate::machine::fatal_error).
///
/// # Examples
///
/// ```
/// use spimulator::opcodes::{
///     TOKEN_ADDI_OPCODE, TOKEN_ADD_OPCODE, TOKEN_SLLV_OPCODE, TOKEN_SLL_OPCODE,
/// };
/// use spimulator::pseudo_op::immediate_opcode_to_opcode;
///
/// assert_eq!(immediate_opcode_to_opcode(TOKEN_ADDI_OPCODE), TOKEN_ADD_OPCODE);
/// assert_eq!(immediate_opcode_to_opcode(TOKEN_SLL_OPCODE), TOKEN_SLLV_OPCODE);
/// ```
pub fn immediate_opcode_to_opcode(opcode: i32) -> i32 {
    match opcode {
        TOKEN_ADDI_OPCODE => TOKEN_ADD_OPCODE,
        TOKEN_ADDIU_OPCODE => TOKEN_ADDU_OPCODE,
        TOKEN_ANDI_OPCODE => TOKEN_AND_OPCODE,
        TOKEN_ORI_OPCODE => TOKEN_OR_OPCODE,
        TOKEN_XORI_OPCODE => TOKEN_XOR_OPCODE,
        TOKEN_SLTI_OPCODE => TOKEN_SLT_OPCODE,
        TOKEN_SLTIU_OPCODE => TOKEN_SLTU_OPCODE,
        TOKEN_J_OPCODE => TOKEN_JR_OPCODE,
        TOKEN_LUI_OPCODE => TOKEN_ADDU_OPCODE,
        TOKEN_SLL_OPCODE => TOKEN_SLLV_OPCODE,
        TOKEN_SRA_OPCODE => TOKEN_SRAV_OPCODE,
        TOKEN_SRL_OPCODE => TOKEN_SRLV_OPCODE,
        _ => fatal_error("Can't convert immediate op to op\n"),
    }
}

/// The immediate form of a register-register instruction
/// (`opcode_to_immediate_opcode`): `add` to `addi`, `sllv` to `sll`, ...
///
/// An opcode with no immediate form (`nor`, say) is a bug in the caller:
/// the function prints a message and ends the process through
/// [`fatal_error`](crate::machine::fatal_error).
///
/// # Examples
///
/// ```
/// use spimulator::opcodes::{
///     TOKEN_SLTIU_OPCODE, TOKEN_SLTU_OPCODE, TOKEN_SRAV_OPCODE, TOKEN_SRA_OPCODE,
/// };
/// use spimulator::pseudo_op::opcode_to_immediate_opcode;
///
/// assert_eq!(opcode_to_immediate_opcode(TOKEN_SLTU_OPCODE), TOKEN_SLTIU_OPCODE);
/// assert_eq!(opcode_to_immediate_opcode(TOKEN_SRAV_OPCODE), TOKEN_SRA_OPCODE);
/// ```
pub fn opcode_to_immediate_opcode(opcode: i32) -> i32 {
    match opcode {
        TOKEN_ADD_OPCODE => TOKEN_ADDI_OPCODE,
        TOKEN_ADDU_OPCODE => TOKEN_ADDIU_OPCODE,
        TOKEN_AND_OPCODE => TOKEN_ANDI_OPCODE,
        TOKEN_OR_OPCODE => TOKEN_ORI_OPCODE,
        TOKEN_XOR_OPCODE => TOKEN_XORI_OPCODE,
        TOKEN_SLT_OPCODE => TOKEN_SLTI_OPCODE,
        TOKEN_SLTU_OPCODE => TOKEN_SLTIU_OPCODE,
        TOKEN_SLLV_OPCODE => TOKEN_SLL_OPCODE,
        TOKEN_SRAV_OPCODE => TOKEN_SRA_OPCODE,
        TOKEN_SRLV_OPCODE => TOKEN_SRL_OPCODE,
        _ => fatal_error("Can't convert op to immediate op\n"),
    }
}

/// A branch offset of `instruction_count` instructions (`branch_offset`):
/// the constant `4 * instruction_count`, counted from the branch itself.
///
/// # Examples
///
/// ```
/// use spimulator::instruction::ImmediateExpression;
/// use spimulator::pseudo_op::branch_offset;
///
/// assert_eq!(branch_offset(3), ImmediateExpression::constant(12));
/// ```
pub fn branch_offset(instruction_count: i32) -> ImmediateExpression {
    ImmediateExpression::constant(instruction_count << 2)
}

impl Machine {
    /// Report an error with the offending line (`parse_error`); used for
    /// errors found while assembling, such as a label defined twice.
    ///
    /// The message goes to stderr as [`Machine::parse_warn`] prints it, the
    /// file's error count goes up by one, and the current line is marked as
    /// having an error.
    pub fn parse_error(&mut self, message: &str) {
        self.asm.parse_error_occurred = true;
        self.asm.parse_errors_seen += 1;
        self.parse_warn(message);
    }

    /// Print a parser warning with the offending line (`parse_warn`).
    ///
    /// On stderr: `spim: (parser) MESSAGE on line N of file NAME`, then the
    /// source line the scanner is on, indented.
    pub fn parse_warn(&mut self, message: &str) {
        let mut text: Vec<u8> = format!(
            "spim: (parser) {message} on line {} of file ",
            self.scanner.line_no()
        )
        .into_bytes();
        text.extend_from_slice(self.asm.input_file_name.as_deref().unwrap_or(b"(input)"));
        text.push(b'\n');
        text.extend_from_slice(&self.scanner.erroneous_line());
        error_bytes(&text);
    }

    /// Append `nop` to the tree: `sll $0, $0, 0`, the all-zero word.
    ///
    /// # Examples
    ///
    /// No source line was scanned, so every node is stamped line 1 with
    /// no columns.
    ///
    /// ```
    /// use spimulator::machine::Machine;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.parser_initialize(Vec::new(), b"example.s");
    /// machine.nop_instruction();
    /// let mut dump: Vec<u8> = Vec::new();
    /// machine.asm.file.as_ref().unwrap().print(&machine.symbols, &mut dump);
    /// let expected: &str = concat!(
    ///     "[line 1, col 0-0] FILE source=example.s\n",
    ///     "  [line 1, col 0-0] INST_R op=sll rd=0 rs=0 rt=0\n",
    /// );
    /// assert_eq!(String::from_utf8(dump).unwrap(), expected);
    /// ```
    pub fn nop_instruction(&mut self) {
        self.emit_r(TOKEN_SLL_OPCODE, 0, 0, 0);
    }

    /// Append `break 0` to the tree: the trap the expansions take on a
    /// division by zero or an overflow.
    ///
    /// # Examples
    ///
    /// No source line was scanned, so every node is stamped line 1 with
    /// no columns.
    ///
    /// ```
    /// use spimulator::machine::Machine;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.parser_initialize(Vec::new(), b"example.s");
    /// machine.trap_instruction();
    /// let mut dump: Vec<u8> = Vec::new();
    /// machine.asm.file.as_ref().unwrap().print(&machine.symbols, &mut dump);
    /// let expected: &str = concat!(
    ///     "[line 1, col 0-0] FILE source=example.s\n",
    ///     "  [line 1, col 0-0] INST_R op=break rd=0 rs=0 rt=0\n",
    /// );
    /// assert_eq!(String::from_utf8(dump).unwrap(), expected);
    /// ```
    pub fn trap_instruction(&mut self) {
        self.emit_r(TOKEN_BREAK_OPCODE, 0, 0, 0);
    }

    /// Append `div`/`divu`/`rem`/`remu` with a destination
    /// (`divide_instruction`): a check for a zero divisor (unless
    /// `constant_divisor` says the divisor is a constant, known not to be
    /// zero), the division, and `mflo` (quotient) or `mfhi` (remainder).
    ///
    /// The check is `bne $rt, $0` over a `nop` and a `break 0`.  With
    /// destination `$0` only the division is appended.
    ///
    /// # Examples
    ///
    /// No source line was scanned, so every node is stamped line 1 with
    /// no columns.
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::opcodes::TOKEN_REM_PSEUDO_OP;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.parser_initialize(Vec::new(), b"example.s");
    /// // rem $t0, $t1, $t2
    /// machine.divide_instruction(TOKEN_REM_PSEUDO_OP, 8, 9, 10, false);
    /// let mut dump: Vec<u8> = Vec::new();
    /// machine.asm.file.as_ref().unwrap().print(&machine.symbols, &mut dump);
    /// let expected: &str = concat!(
    ///     "[line 1, col 0-0] FILE source=example.s\n",
    ///     "  [line 1, col 0-0] INST_I op=bne rt=0 rs=10 imm=12\n",
    ///     "  [line 1, col 0-0] INST_R op=sll rd=0 rs=0 rt=0\n",
    ///     "  [line 1, col 0-0] INST_R op=break rd=0 rs=0 rt=0\n",
    ///     "  [line 1, col 0-0] INST_R op=div rd=0 rs=9 rt=10\n",
    ///     "  [line 1, col 0-0] INST_R op=mfhi rd=8 rs=0 rt=0\n",
    /// );
    /// assert_eq!(String::from_utf8(dump).unwrap(), expected);
    /// ```
    pub fn divide_instruction(
        &mut self,
        op: i32,
        destination_register: i32,
        source_register: i32,
        target_register: i32,
        constant_divisor: bool,
    ) {
        if destination_register != 0 && !constant_divisor {
            self.emit_i(TOKEN_BNE_OPCODE, 0, target_register, &branch_offset(3));
            self.nop_instruction();
            self.trap_instruction();
        }
        if op == TOKEN_DIV_OPCODE || op == TOKEN_REM_PSEUDO_OP {
            self.emit_r(TOKEN_DIV_OPCODE, 0, source_register, target_register);
        } else {
            self.emit_r(TOKEN_DIVU_OPCODE, 0, source_register, target_register);
        }
        if destination_register != 0 {
            if op == TOKEN_DIV_OPCODE || op == TOKEN_DIVU_OPCODE {
                self.emit_r(TOKEN_MFLO_OPCODE, destination_register, 0, 0);
            } else {
                self.emit_r(TOKEN_MFHI_OPCODE, destination_register, 0, 0);
            }
        }
    }

    /// Append `mulo`/`mulou` (`multiply_instruction`): multiply, and trap
    /// if the product does not fit in 32 bits.
    ///
    /// `mulou` traps unless HI is zero.  `mulo` traps unless HI equals the
    /// sign of LO spread over a word (`sra` by 31).  Either way `$at` holds
    /// HI, and the destination ends with LO.
    ///
    /// # Examples
    ///
    /// No source line was scanned, so every node is stamped line 1 with
    /// no columns.
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::opcodes::TOKEN_MULOU_PSEUDO_OP;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.parser_initialize(Vec::new(), b"example.s");
    /// // mulou $t0, $t1, $t2
    /// machine.multiply_instruction(TOKEN_MULOU_PSEUDO_OP, 8, 9, 10);
    /// let mut dump: Vec<u8> = Vec::new();
    /// machine.asm.file.as_ref().unwrap().print(&machine.symbols, &mut dump);
    /// let expected: &str = concat!(
    ///     "[line 1, col 0-0] FILE source=example.s\n",
    ///     "  [line 1, col 0-0] INST_R op=multu rd=0 rs=9 rt=10\n",
    ///     "  [line 1, col 0-0] INST_R op=mfhi rd=1 rs=0 rt=0\n",
    ///     "  [line 1, col 0-0] INST_I op=beq rt=0 rs=1 imm=12\n",
    ///     "  [line 1, col 0-0] INST_R op=sll rd=0 rs=0 rt=0\n",
    ///     "  [line 1, col 0-0] INST_R op=break rd=0 rs=0 rt=0\n",
    ///     "  [line 1, col 0-0] INST_R op=mflo rd=8 rs=0 rt=0\n",
    /// );
    /// assert_eq!(String::from_utf8(dump).unwrap(), expected);
    /// ```
    pub fn multiply_instruction(
        &mut self,
        op: i32,
        destination_register: i32,
        source_register: i32,
        target_register: i32,
    ) {
        if op == TOKEN_MULOU_PSEUDO_OP {
            self.emit_r(TOKEN_MULTU_OPCODE, 0, source_register, target_register);
        } else {
            self.emit_r(TOKEN_MULT_OPCODE, 0, source_register, target_register);
        }
        if op == TOKEN_MULOU_PSEUDO_OP && destination_register != 0 {
            self.emit_r(TOKEN_MFHI_OPCODE, 1, 0, 0);
            self.emit_i(TOKEN_BEQ_OPCODE, 0, 1, &branch_offset(3));
            self.nop_instruction();
            self.trap_instruction();
        } else if op == TOKEN_MULO_PSEUDO_OP && destination_register != 0 {
            self.emit_r(TOKEN_MFHI_OPCODE, 1, 0, 0);
            self.emit_r(TOKEN_MFLO_OPCODE, destination_register, 0, 0);
            self.emit_r_shift(
                TOKEN_SRA_OPCODE,
                destination_register,
                destination_register,
                31,
            );
            self.emit_i(TOKEN_BEQ_OPCODE, destination_register, 1, &branch_offset(3));
            self.nop_instruction();
            self.trap_instruction();
        }
        if destination_register != 0 {
            self.emit_r(TOKEN_MFLO_OPCODE, destination_register, 0, 0);
        }
    }

    /// Append `sle`/`sleu` (`set_less_or_equal_instruction`): the
    /// destination becomes 1 if the operands are equal, and otherwise the
    /// result of `slt`/`sltu` on them.
    ///
    /// # Examples
    ///
    /// No source line was scanned, so every node is stamped line 1 with
    /// no columns.
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::opcodes::TOKEN_SLE_PSEUDO_OP;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.parser_initialize(Vec::new(), b"example.s");
    /// // sle $t0, $t1, $t2
    /// machine.set_less_or_equal_instruction(TOKEN_SLE_PSEUDO_OP, 8, 9, 10);
    /// let mut dump: Vec<u8> = Vec::new();
    /// machine.asm.file.as_ref().unwrap().print(&machine.symbols, &mut dump);
    /// let expected: &str = concat!(
    ///     "[line 1, col 0-0] FILE source=example.s\n",
    ///     "  [line 1, col 0-0] INST_I op=bne rt=9 rs=10 imm=12\n",
    ///     "  [line 1, col 0-0] INST_I op=ori rt=8 rs=0 imm=1\n",
    ///     "  [line 1, col 0-0] INST_I op=beq rt=0 rs=0 imm=12\n",
    ///     "  [line 1, col 0-0] INST_R op=sll rd=0 rs=0 rt=0\n",
    ///     "  [line 1, col 0-0] INST_R op=slt rd=8 rs=9 rt=10\n",
    /// );
    /// assert_eq!(String::from_utf8(dump).unwrap(), expected);
    /// ```
    pub fn set_less_or_equal_instruction(
        &mut self,
        op: i32,
        destination_register: i32,
        source_register: i32,
        target_register: i32,
    ) {
        self.emit_i(
            TOKEN_BNE_OPCODE,
            source_register,
            target_register,
            &branch_offset(3),
        );
        self.emit_i(
            TOKEN_ORI_OPCODE,
            destination_register,
            0,
            &ImmediateExpression::constant(1),
        );
        self.emit_i(TOKEN_BEQ_OPCODE, 0, 0, &branch_offset(3));
        self.nop_instruction();
        let slt: i32 = if op == TOKEN_SLE_PSEUDO_OP {
            TOKEN_SLT_OPCODE
        } else {
            TOKEN_SLTU_OPCODE
        };
        self.emit_r(slt, destination_register, source_register, target_register);
    }

    /// Append `sgt`/`sgtu` (`set_greater_than_instruction`): `slt`/`sltu`
    /// with the operands swapped.
    ///
    /// # Examples
    ///
    /// No source line was scanned, so every node is stamped line 1 with
    /// no columns.
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::opcodes::TOKEN_SGT_PSEUDO_OP;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.parser_initialize(Vec::new(), b"example.s");
    /// // sgt $t0, $t1, $t2
    /// machine.set_greater_than_instruction(TOKEN_SGT_PSEUDO_OP, 8, 9, 10);
    /// let mut dump: Vec<u8> = Vec::new();
    /// machine.asm.file.as_ref().unwrap().print(&machine.symbols, &mut dump);
    /// let expected: &str = concat!(
    ///     "[line 1, col 0-0] FILE source=example.s\n",
    ///     "  [line 1, col 0-0] INST_R op=slt rd=8 rs=10 rt=9\n",
    /// );
    /// assert_eq!(String::from_utf8(dump).unwrap(), expected);
    /// ```
    pub fn set_greater_than_instruction(
        &mut self,
        op: i32,
        destination_register: i32,
        source_register: i32,
        target_register: i32,
    ) {
        let slt: i32 = if op == TOKEN_SGT_PSEUDO_OP {
            TOKEN_SLT_OPCODE
        } else {
            TOKEN_SLTU_OPCODE
        };
        self.emit_r(slt, destination_register, target_register, source_register);
    }

    /// Append `sge`/`sgeu` (`set_greater_or_equal_instruction`): the
    /// destination becomes 1 if the operands are equal, and otherwise the
    /// result of `slt`/`sltu` with the operands swapped.
    ///
    /// # Examples
    ///
    /// No source line was scanned, so every node is stamped line 1 with
    /// no columns.
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::opcodes::TOKEN_SGEU_PSEUDO_OP;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.parser_initialize(Vec::new(), b"example.s");
    /// // sgeu $t0, $t1, $t2
    /// machine.set_greater_or_equal_instruction(TOKEN_SGEU_PSEUDO_OP, 8, 9, 10);
    /// let mut dump: Vec<u8> = Vec::new();
    /// machine.asm.file.as_ref().unwrap().print(&machine.symbols, &mut dump);
    /// let expected: &str = concat!(
    ///     "[line 1, col 0-0] FILE source=example.s\n",
    ///     "  [line 1, col 0-0] INST_I op=bne rt=9 rs=10 imm=12\n",
    ///     "  [line 1, col 0-0] INST_I op=ori rt=8 rs=0 imm=1\n",
    ///     "  [line 1, col 0-0] INST_I op=beq rt=0 rs=0 imm=12\n",
    ///     "  [line 1, col 0-0] INST_R op=sll rd=0 rs=0 rt=0\n",
    ///     "  [line 1, col 0-0] INST_R op=sltu rd=8 rs=10 rt=9\n",
    /// );
    /// assert_eq!(String::from_utf8(dump).unwrap(), expected);
    /// ```
    pub fn set_greater_or_equal_instruction(
        &mut self,
        op: i32,
        destination_register: i32,
        source_register: i32,
        target_register: i32,
    ) {
        self.emit_i(
            TOKEN_BNE_OPCODE,
            source_register,
            target_register,
            &branch_offset(3),
        );
        self.emit_i(
            TOKEN_ORI_OPCODE,
            destination_register,
            0,
            &ImmediateExpression::constant(1),
        );
        self.emit_i(TOKEN_BEQ_OPCODE, 0, 0, &branch_offset(3));
        self.nop_instruction();
        let slt: i32 = if op == TOKEN_SGE_PSEUDO_OP {
            TOKEN_SLT_OPCODE
        } else {
            TOKEN_SLTU_OPCODE
        };
        self.emit_r(slt, destination_register, target_register, source_register);
    }

    /// Append `seq`/`sne` (`set_equal_instruction`): a `beq` on the
    /// operands chooses between two `ori`s, one loading 0 and one loading
    /// 1.
    ///
    /// # Examples
    ///
    /// No source line was scanned, so every node is stamped line 1 with
    /// no columns.
    ///
    /// ```
    /// use spimulator::machine::Machine;
    /// use spimulator::opcodes::TOKEN_SEQ_PSEUDO_OP;
    ///
    /// let mut machine: Machine = Machine::new();
    /// machine.parser_initialize(Vec::new(), b"example.s");
    /// // seq $t0, $t1, $t2
    /// machine.set_equal_instruction(TOKEN_SEQ_PSEUDO_OP, 8, 9, 10);
    /// let mut dump: Vec<u8> = Vec::new();
    /// machine.asm.file.as_ref().unwrap().print(&machine.symbols, &mut dump);
    /// let expected: &str = concat!(
    ///     "[line 1, col 0-0] FILE source=example.s\n",
    ///     "  [line 1, col 0-0] INST_I op=beq rt=9 rs=10 imm=12\n",
    ///     "  [line 1, col 0-0] INST_I op=ori rt=8 rs=0 imm=0\n",
    ///     "  [line 1, col 0-0] INST_I op=beq rt=0 rs=0 imm=12\n",
    ///     "  [line 1, col 0-0] INST_R op=sll rd=0 rs=0 rt=0\n",
    ///     "  [line 1, col 0-0] INST_I op=ori rt=8 rs=0 imm=1\n",
    /// );
    /// assert_eq!(String::from_utf8(dump).unwrap(), expected);
    /// ```
    pub fn set_equal_instruction(
        &mut self,
        op: i32,
        destination_register: i32,
        source_register: i32,
        target_register: i32,
    ) {
        let (if_eq, if_neq): (i32, i32) = if op == TOKEN_SEQ_PSEUDO_OP {
            (1, 0)
        } else {
            (0, 1)
        };
        self.emit_i(
            TOKEN_BEQ_OPCODE,
            source_register,
            target_register,
            &branch_offset(3),
        );
        self.emit_i(
            TOKEN_ORI_OPCODE,
            destination_register,
            0,
            &ImmediateExpression::constant(if_neq),
        );
        self.emit_i(TOKEN_BEQ_OPCODE, 0, 0, &branch_offset(3));
        self.nop_instruction();
        self.emit_i(
            TOKEN_ORI_OPCODE,
            destination_register,
            0,
            &ImmediateExpression::constant(if_eq),
        );
    }

    /// Warn on stderr if a known immediate is outside `min..=max`
    /// (`check_immediate_range`).
    ///
    /// The warning names `line`, the instruction's line: the scanner's line
    /// can already be the next one, as reading past the immediate scans the
    /// newline.  An immediate on a label that is not defined yet is not
    /// checked.  The warning is not counted as an error.
    pub fn check_immediate_range(
        &mut self,
        expr: &ImmediateExpression,
        min: i32,
        max: i32,
        line: i32,
    ) {
        if self.expression_is_known(expr) {
            let value: i32 = self.evaluate_immediate_expression(expr);
            if value < min || max < value {
                error(&format!(
                    "spim: (parser) immediate value ({value}) out of range ({min} .. {max}) on line {line}\n"
                ));
            }
        }
    }

    /// Warn on stderr if a known immediate is outside `min..=max` as an
    /// unsigned number (`check_unsigned_immediate_range`).
    ///
    /// The warning names `line`, as [`Machine::check_immediate_range`]
    /// does, and prints the three numbers as signed.
    pub fn check_unsigned_immediate_range(
        &mut self,
        expr: &ImmediateExpression,
        min: u32,
        max: u32,
        line: i32,
    ) {
        if self.expression_is_known(expr) {
            let value: u32 = self.evaluate_immediate_expression(expr) as u32;
            if value < min || max < value {
                error(&format!(
                    "spim: (parser) immediate value ({}) out of range ({} .. {}) on line {line}\n",
                    value as i32, min as i32, max as i32,
                ));
            }
        }
    }
}
