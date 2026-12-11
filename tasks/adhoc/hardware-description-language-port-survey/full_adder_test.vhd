-- Every input combination against a + b + carry_in.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity full_adder_test is
end entity;

architecture test of full_adder_test is
  signal a, b, carry_in, sum, carry_out : std_logic;
begin
  adder : entity work.full_adder port map (a, b, carry_in, sum, carry_out);
  process
    variable inputs : unsigned(2 downto 0);
    variable expected : unsigned(1 downto 0);
    variable failures : natural := 0;
  begin
    for i in 0 to 7 loop
      inputs := to_unsigned(i, 3);
      a <= inputs(2); b <= inputs(1); carry_in <= inputs(0);
      wait for 1 ns;
      expected := ("0" & inputs(2)) + ("0" & inputs(1)) + ("0" & inputs(0));
      if carry_out /= expected(1) or sum /= expected(0) then
        report "FAIL at " & integer'image(i);
        failures := failures + 1;
      end if;
    end loop;
    report "full_adder: " & natural'image(failures) & " failures";
    wait;
  end process;
end architecture;
