-- The one-bit full adder of Patterson & Hennessy, as gates.
library ieee;
use ieee.std_logic_1164.all;

entity full_adder is
  port (a, b, carry_in : in std_logic;
        sum, carry_out : out std_logic);
end entity;

architecture gates of full_adder is
  signal a_xor_b : std_logic;
begin
  a_xor_b <= a xor b;
  sum <= a_xor_b xor carry_in;
  carry_out <= (a and b) or (a and carry_in) or (b and carry_in);
end architecture;
