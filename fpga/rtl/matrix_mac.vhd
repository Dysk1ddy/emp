library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.matrix_pkg.all;

entity matrix_mac is
    port (
        a_in    : in  matrix_elem_t;
        b_in    : in  matrix_elem_t;
        acc_in  : in  result_elem_t;
        acc_out : out result_elem_t
    );
end entity matrix_mac;

architecture rtl of matrix_mac is
begin
    acc_out <= acc_in + resize(a_in * b_in, ACC_WIDTH);
end architecture rtl;
