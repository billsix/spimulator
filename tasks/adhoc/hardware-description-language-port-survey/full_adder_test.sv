// Every input combination against a + b + carry_in.
module full_adder_test;
  logic a, b, carry_in, sum, carry_out;
  int failures = 0;
  full_adder adder (.a(a), .b(b), .carry_in(carry_in), .sum(sum), .carry_out(carry_out));
  initial begin
    for (int i = 0; i < 8; i++) begin
      {a, b, carry_in} = i[2:0];
      #1;
      if ({carry_out, sum} != a + b + carry_in) begin
        $display("FAIL a=%0d b=%0d carry_in=%0d", a, b, carry_in);
        failures++;
      end
    end
    $display("full_adder: %0d failures", failures);
    $finish;
  end
endmodule
