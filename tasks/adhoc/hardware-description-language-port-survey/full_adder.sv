// The one-bit full adder of Patterson & Hennessy, as gates.
module full_adder (
    input  logic a,
    input  logic b,
    input  logic carry_in,
    output logic sum,
    output logic carry_out
);
  logic a_xor_b;
  assign a_xor_b = a ^ b;
  assign sum = a_xor_b ^ carry_in;
  assign carry_out = (a & b) | (a & carry_in) | (b & carry_in);
endmodule
