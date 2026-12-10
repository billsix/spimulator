#!/usr/bin/env python3
"""Route run.c's integer instructions through include/alu.h's arithmetic_*.

Replaces each listed ``case`` block of the execute switch (from its ``case``
label to the blank line before the next ``case``) with a body that calls the ALU,
adds the operand helpers, and removes the host multiply helpers.  Idempotent:
a block already calling ``arithmetic_`` is left alone.
"""

import pathlib
import re

ROOT: pathlib.Path = pathlib.Path(__file__).resolve().parents[3]
RUN_C: pathlib.Path = ROOT / "src" / "run.c"

GPR: str = "general_purpose_registers"
RD: str = f"{GPR}[DESTINATION_REGISTER(instruction)]"
RT: str = f"{GPR}[TARGET_REGISTER(instruction)]"
RS_BITS: str = "register_bits(SOURCE_REGISTER(instruction))"
RT_BITS: str = "register_bits(TARGET_REGISTER(instruction))"
SIGN_IMM: str = "sign_extended_immediate(instruction)"
ZERO_IMM: str = "zero_extended_immediate(instruction)"


def simple(label: str, destination: str, expression: str) -> str:
    """A case that stores one ALU result."""
    return (
        f"        case TOKEN_{label}_OPCODE:\n"
        f"          {destination} = (register_word){expression};\n"
        f"          break;\n"
    )


def overflow(label: str, destination: str, call: str) -> str:
    """A case that traps on signed overflow (add, addi, sub)."""
    return (
        f"        case TOKEN_{label}_OPCODE: {{\n"
        f"          const alu_sum result = {call};\n"
        f"          if (result.overflow)\n"
        f"            RAISE_EXCEPTION(EXCEPTION_CODE_ARITHMETIC_OVERFLOW, break);\n"
        f"          {destination} = (register_word)result.value;\n"
        f"          break;\n"
        f"        }}\n"
    )


def fixed_shift(label: str, function: str) -> str:
    """A shift by the shamt field; an out-of-range amount leaves rt as is."""
    return (
        f"        case TOKEN_{label}_OPCODE:\n"
        f"          if (SHIFT_AMOUNT(instruction) < 32)\n"
        f"            {RD} = (register_word){function}(\n"
        f"                {RT_BITS}, SHIFT_AMOUNT(instruction));\n"
        f"          else\n"
        f"            {RD} = {RT};\n"
        f"          break;\n"
    )


def multiply_accumulate(label: str, multiply: str, combine: str, carry: str) -> str:
    """madd/maddu/msub/msubu: HI:LO plus or minus the product, 64 bits wide."""
    return (
        f"        case TOKEN_{label}_OPCODE:\n"
        f"        case TOKEN_{label}U_OPCODE: {{\n"
        f"          const alu_pair product =\n"
        f"              OPCODE(instruction) == TOKEN_{label}_OPCODE\n"
        f"                  ? arithmetic_{multiply}({RS_BITS}, {RT_BITS})\n"
        f"                  : arithmetic_{multiply}_unsigned({RS_BITS}, {RT_BITS});\n"
        f"          const alu_sum low = arithmetic_{combine}_with_carry(\n"
        f"              (unsigned_register_word)MULTIPLY_DIVIDE_LOW, product.low, {carry});\n"
        f"          const alu_sum high = arithmetic_{combine}_with_carry(\n"
        f"              (unsigned_register_word)MULTIPLY_DIVIDE_HIGH,\n"
        f"              product.high,\n"
        f"              low.carry_out);\n"
        f"          set_multiply_divide((alu_pair){{.high = high.value, .low = low.value}});\n"
        f"          break;\n"
        f"        }}\n"
    )


def divide(label: str, function: str, guard: str, comment: str) -> str:
    """div/divu: MIPS leaves HI and LO undefined on a zero divisor (or overflow)."""
    return (
        f"        case TOKEN_{label}_OPCODE:\n"
        f"          /* {comment} */\n"
        f"          if ({guard})\n"
        f"            set_multiply_divide({function}({RS_BITS}, {RT_BITS}));\n"
        f"          break;\n"
    )


REPLACEMENTS: dict[str, str] = {
    "ADD": overflow("ADD", RD, f"arithmetic_add({RS_BITS}, {RT_BITS})"),
    "ADDI": overflow("ADDI", RT, f"arithmetic_add({RS_BITS}, {SIGN_IMM})"),
    "ADDIU": simple("ADDIU", RT, f"arithmetic_add({RS_BITS}, {SIGN_IMM}).value"),
    "ADDU": simple("ADDU", RD, f"arithmetic_add({RS_BITS}, {RT_BITS}).value"),
    "AND": simple("AND", RD, f"arithmetic_and({RS_BITS}, {RT_BITS})"),
    "ANDI": simple("ANDI", RT, f"arithmetic_and({RS_BITS}, {ZERO_IMM})"),
    "DIV": divide(
        "DIV",
        "arithmetic_divide",
        f"{RT} != 0 &&\n              !({GPR}[SOURCE_REGISTER(instruction)] == "
        f"(register_word)0x80000000 &&\n                {RT} == (register_word)0xffffffff)",
        "The behavior of this instruction is undefined on divide by\n"
        "             zero or overflow.",
    ),
    "DIVU": divide(
        "DIVU",
        "arithmetic_divide_unsigned",
        f"{RT} != 0",
        "The behavior of this instruction is undefined on divide by\n"
        "             zero.  Unsigned division cannot overflow.",
    ),
    "LUI": simple("LUI", RT, f"arithmetic_shift_left_logical({ZERO_IMM}, 16)"),
    "MADD": multiply_accumulate("MADD", "multiply", "add", "false"),
    "MSUB": multiply_accumulate("MSUB", "multiply", "subtract", "true"),
    "MUL": (
        "        case TOKEN_MUL_OPCODE:\n"
        f"          set_multiply_divide(arithmetic_multiply({RS_BITS}, {RT_BITS}));\n"
        f"          {RD} = MULTIPLY_DIVIDE_LOW;\n"
        "          break;\n"
    ),
    "MULT": (
        "        case TOKEN_MULT_OPCODE:\n"
        f"          set_multiply_divide(arithmetic_multiply({RS_BITS}, {RT_BITS}));\n"
        "          break;\n"
    ),
    "MULTU": (
        "        case TOKEN_MULTU_OPCODE:\n"
        "          set_multiply_divide(\n"
        f"              arithmetic_multiply_unsigned({RS_BITS}, {RT_BITS}));\n"
        "          break;\n"
    ),
    "NOR": simple("NOR", RD, f"arithmetic_nor({RS_BITS}, {RT_BITS})"),
    "OR": simple("OR", RD, f"arithmetic_or({RS_BITS}, {RT_BITS})"),
    "ORI": simple("ORI", RT, f"arithmetic_or({RS_BITS}, {ZERO_IMM})"),
    "SLL": fixed_shift("SLL", "arithmetic_shift_left_logical"),
    "SLLV": simple(
        "SLLV", RD, f"arithmetic_shift_left_logical({RT_BITS}, {RS_BITS})"
    ),
    "SLT": simple(
        "SLT", RD, f"(arithmetic_set_on_less_than({RS_BITS}, {RT_BITS}) ? 1 : 0)"
    ),
    "SLTI": simple(
        "SLTI", RT, f"(arithmetic_set_on_less_than({RS_BITS}, {SIGN_IMM}) ? 1 : 0)"
    ),
    "SLTIU": simple(
        "SLTIU",
        RT,
        f"(arithmetic_set_on_less_than_unsigned({RS_BITS}, {SIGN_IMM}) ? 1 : 0)",
    ),
    "SLTU": simple(
        "SLTU",
        RD,
        f"(arithmetic_set_on_less_than_unsigned({RS_BITS}, {RT_BITS}) ? 1 : 0)",
    ),
    "SRA": fixed_shift("SRA", "arithmetic_shift_right_arithmetic"),
    "SRAV": simple(
        "SRAV", RD, f"arithmetic_shift_right_arithmetic({RT_BITS}, {RS_BITS})"
    ),
    "SRL": fixed_shift("SRL", "arithmetic_shift_right_logical"),
    "SRLV": simple(
        "SRLV", RD, f"arithmetic_shift_right_logical({RT_BITS}, {RS_BITS})"
    ),
    "SUB": overflow("SUB", RD, f"arithmetic_subtract({RS_BITS}, {RT_BITS})"),
    "SUBU": simple("SUBU", RD, f"arithmetic_subtract({RS_BITS}, {RT_BITS}).value"),
    "XOR": simple("XOR", RD, f"arithmetic_xor({RS_BITS}, {RT_BITS})"),
    "XORI": simple("XORI", RT, f"arithmetic_xor({RS_BITS}, {ZERO_IMM})"),
}

HELPERS: str = """
/* A general-purpose register's bits, as the ALU takes them. */
static inline unsigned_register_word register_bits(int number) {
  return (unsigned_register_word)general_purpose_registers[number];
}

/* The 16-bit immediate, sign-extended to a word (addi, slti, ...). */
static inline unsigned_register_word sign_extended_immediate(
    const mips_instruction* instruction) {
  return (unsigned_register_word)(register_word)IMMEDIATE(instruction);
}

/* The 16-bit immediate, zero-extended to a word (andi, ori, xori, lui). */
static inline unsigned_register_word zero_extended_immediate(
    const mips_instruction* instruction) {
  return (unsigned_register_word)(uint16_t)IMMEDIATE(instruction);
}

/* Store a product, or a remainder and quotient, in HI and LO. */
static inline void set_multiply_divide(alu_pair result) {
  MULTIPLY_DIVIDE_HIGH = (register_word)result.high;
  MULTIPLY_DIVIDE_LOW = (register_word)result.low;
}
"""


def main() -> None:
    """Rewrite src/run.c in place."""
    text: str = RUN_C.read_text()
    changed: int = 0
    for label, body in REPLACEMENTS.items():
        pattern: re.Pattern[str] = re.compile(
            rf"^        case TOKEN_{label}_OPCODE:.*?\n(?=\n        case TOKEN_|\n          /\* FPA)",
            re.DOTALL | re.MULTILINE,
        )
        match: re.Match[str] | None = pattern.search(text)
        if match is None:
            raise SystemExit(f"no case for {label}")
        if "arithmetic_" in match.group(0):
            continue
        text = text[: match.start()] + body + text[match.end() :]
        changed += 1
    if '#include "alu.h"' not in text:
        text = text.replace('#include "explain.h"\n', '#include "explain.h"\n#include "alu.h"\n', 1)
        anchor: str = "/* True when delayed_branches is true"
        text = text.replace(anchor, HELPERS.lstrip("\n") + "\n" + anchor, 1)
        for name in ("signed_multiply", "unsigned_multiply"):
            text = re.sub(
                rf"^static void {name}\(register_word multiplicand,\n\s+register_word multiplier\);\n",
                "",
                text,
                flags=re.MULTILINE,
            )
        start: int = text.index("/* Multiply two 32-bit numbers, V1 and V2")
        end_marker: str = "static void signed_multiply(register_word multiplicand,"
        signed_start: int = text.index(end_marker)
        signed_end: int = text.index("\n}\n", signed_start) + 3
        text = text[:start] + text[signed_end:].lstrip("\n")
        changed += 1
    RUN_C.write_text(text)
    print(f"changed {changed} blocks")


if __name__ == "__main__":
    main()
