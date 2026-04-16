library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

use work.matrix_pkg.all;

entity matrix_core_tb is
end entity matrix_core_tb;

architecture tb of matrix_core_tb is
    constant CLK_PERIOD : time := 10 ns;

    signal clk         : std_logic := '0';
    signal rst         : std_logic := '1';
    signal start       : std_logic := '0';
    signal matrix_size : unsigned(4 downto 0) := to_unsigned(3, 5);

    signal a_we   : std_logic := '0';
    signal a_addr : addr_t := (others => '0');
    signal a_data : matrix_elem_t := (others => '0');

    signal b_we   : std_logic := '0';
    signal b_addr : addr_t := (others => '0');
    signal b_data : matrix_elem_t := (others => '0');

    signal result_addr : addr_t := (others => '0');
    signal result_data : result_elem_t;
    signal cycle_count : unsigned(31 downto 0);
    signal result_checksum : unsigned(CHECKSUM_WIDTH - 1 downto 0);
    signal busy        : std_logic;
    signal done        : std_logic;

    type small_matrix_t is array (0 to 8) of integer;

    constant A_MATRIX : small_matrix_t := (
        1, 2, 3,
        4, 5, 6,
        7, 8, 9
    );

    constant B_MATRIX : small_matrix_t := (
        9, 8, 7,
        6, 5, 4,
        3, 2, 1
    );

    constant EXPECTED : small_matrix_t := (
        30, 24, 18,
        84, 69, 54,
        138, 114, 90
    );
begin
    clk <= not clk after CLK_PERIOD / 2;

    dut : entity work.matrix_core
        port map (
            clk         => clk,
            rst         => rst,
            start       => start,
            matrix_size => matrix_size,
            a_we        => a_we,
            a_addr      => a_addr,
            a_data      => a_data,
            b_we        => b_we,
            b_addr      => b_addr,
            b_data      => b_data,
            result_addr => result_addr,
            result_data => result_data,
            cycle_count => cycle_count,
            result_checksum => result_checksum,
            busy        => busy,
            done        => done
        );

    stimulus : process
    begin
        wait for 50 ns;
        rst <= '0';

        for i in 0 to 8 loop
            a_we <= '1';
            a_addr <= to_unsigned(i, a_addr'length);
            a_data <= to_signed(A_MATRIX(i), DATA_WIDTH);
            wait until rising_edge(clk);
        end loop;
        a_we <= '0';

        for i in 0 to 8 loop
            b_we <= '1';
            b_addr <= to_unsigned(i, b_addr'length);
            b_data <= to_signed(B_MATRIX(i), DATA_WIDTH);
            wait until rising_edge(clk);
        end loop;
        b_we <= '0';

        wait until rising_edge(clk);
        start <= '1';
        wait until rising_edge(clk);
        start <= '0';

        wait until done = '1';
        wait until rising_edge(clk);

        for i in 0 to 8 loop
            result_addr <= to_unsigned(i, result_addr'length);
            wait until rising_edge(clk);
            wait until rising_edge(clk);
            assert result_data = to_signed(EXPECTED(i), ACC_WIDTH)
                report "Unexpected result at index " & integer'image(i)
                severity failure;
        end loop;

        report "matrix_core_tb passed" severity note;
        stop;
        wait;
    end process;
end architecture tb;
