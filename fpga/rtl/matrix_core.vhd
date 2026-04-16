library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.matrix_pkg.all;

entity matrix_core is
    port (
        clk         : in  std_logic;
        rst         : in  std_logic;
        start       : in  std_logic;
        matrix_size : in  unsigned(4 downto 0);

        a_we   : in  std_logic;
        a_addr : in  addr_t;
        a_data : in  matrix_elem_t;

        b_we   : in  std_logic;
        b_addr : in  addr_t;
        b_data : in  matrix_elem_t;

        result_addr : in  addr_t;
        result_data : out result_elem_t;
        cycle_count : out unsigned(31 downto 0);
        result_checksum : out unsigned(CHECKSUM_WIDTH - 1 downto 0);

        busy : out std_logic;
        done : out std_logic
    );
end entity matrix_core;

architecture rtl of matrix_core is
    type core_state_t is (IDLE, PRIME, CALC);

    signal state      : core_state_t := IDLE;
    signal a_mem      : matrix_mem_t := (others => (others => '0'));
    signal b_mem      : matrix_mem_t := (others => (others => '0'));
    signal result_mem : result_mem_t := (others => (others => '0'));

    attribute ram_style : string;
    attribute ram_style of a_mem : signal is "block";
    attribute ram_style of b_mem : signal is "block";
    attribute ram_style of result_mem : signal is "block";

    signal dim_reg      : natural range 1 to MAX_DIM := 3;
    signal row_reg      : natural range 0 to MAX_DIM - 1 := 0;
    signal col_reg      : natural range 0 to MAX_DIM - 1 := 0;
    signal k_reg        : natural range 0 to MAX_DIM - 1 := 0;
    signal acc_reg      : result_elem_t := (others => '0');
    signal busy_reg     : std_logic := '0';
    signal done_reg     : std_logic := '0';

    signal a_rd_addr    : addr_t := (others => '0');
    signal b_rd_addr    : addr_t := (others => '0');
    signal a_rd_data    : matrix_elem_t := (others => '0');
    signal b_rd_data    : matrix_elem_t := (others => '0');
    signal result_q_reg : result_elem_t := (others => '0');
    signal cycle_reg    : unsigned(31 downto 0) := (others => '0');
    signal checksum_reg : unsigned(CHECKSUM_WIDTH - 1 downto 0) := (others => '0');
begin
    result_data <= result_q_reg;
    cycle_count <= cycle_reg;
    result_checksum <= checksum_reg;
    busy <= busy_reg;
    done <= done_reg;

    process (clk)
        variable next_dim      : natural range 1 to MAX_DIM;
        variable prod_value    : result_elem_t;
        variable next_acc      : result_elem_t;
        variable current_index : natural range 0 to MAX_ELEMS - 1;
    begin
        if rising_edge(clk) then
            if rst = '1' then
                state        <= IDLE;
                dim_reg      <= 3;
                row_reg      <= 0;
                col_reg      <= 0;
                k_reg        <= 0;
                acc_reg      <= (others => '0');
                busy_reg     <= '0';
                done_reg     <= '0';
                a_rd_addr    <= (others => '0');
                b_rd_addr    <= (others => '0');
                a_rd_data    <= (others => '0');
                b_rd_data    <= (others => '0');
                result_q_reg <= (others => '0');
                cycle_reg    <= (others => '0');
                checksum_reg <= (others => '0');
                result_mem   <= (others => (others => '0'));
            else
                if a_we = '1' then
                    a_mem(to_integer(a_addr)) <= a_data;
                end if;

                if b_we = '1' then
                    b_mem(to_integer(b_addr)) <= b_data;
                end if;

                a_rd_data <= a_mem(to_integer(a_rd_addr));
                b_rd_data <= b_mem(to_integer(b_rd_addr));
                result_q_reg <= result_mem(to_integer(result_addr));

                case state is
                    when IDLE =>
                        busy_reg <= '0';
                        if start = '1' then
                            next_dim := clamp_dim(to_integer(matrix_size));
                            dim_reg <= next_dim;
                            row_reg <= 0;
                            col_reg <= 0;
                            k_reg <= 0;
                            acc_reg <= (others => '0');
                            busy_reg <= '1';
                            done_reg <= '0';
                            cycle_reg <= (others => '0');
                            checksum_reg <= (others => '0');
                            a_rd_addr <= to_unsigned(idx(0, 0, next_dim), a_rd_addr'length);
                            b_rd_addr <= to_unsigned(idx(0, 0, next_dim), b_rd_addr'length);
                            state <= PRIME;
                        end if;

                    when PRIME =>
                        cycle_reg <= cycle_reg + 1;
                        state <= CALC;

                    when CALC =>
                        cycle_reg <= cycle_reg + 1;
                        prod_value := resize(a_rd_data * b_rd_data, ACC_WIDTH);
                        next_acc := acc_reg + prod_value;

                        if k_reg = dim_reg - 1 then
                            current_index := idx(row_reg, col_reg, dim_reg);
                            result_mem(current_index) <= next_acc;
                            checksum_reg <= checksum_reg + unsigned(next_acc);
                            acc_reg <= (others => '0');
                            k_reg <= 0;

                            if col_reg = dim_reg - 1 then
                                if row_reg = dim_reg - 1 then
                                    busy_reg <= '0';
                                    done_reg <= '1';
                                    state <= IDLE;
                                else
                                    row_reg <= row_reg + 1;
                                    col_reg <= 0;
                                    a_rd_addr <= to_unsigned(idx(row_reg + 1, 0, dim_reg), a_rd_addr'length);
                                    b_rd_addr <= to_unsigned(idx(0, 0, dim_reg), b_rd_addr'length);
                                    state <= PRIME;
                                end if;
                            else
                                col_reg <= col_reg + 1;
                                a_rd_addr <= to_unsigned(idx(row_reg, 0, dim_reg), a_rd_addr'length);
                                b_rd_addr <= to_unsigned(idx(0, col_reg + 1, dim_reg), b_rd_addr'length);
                                state <= PRIME;
                            end if;
                        else
                            acc_reg <= next_acc;
                            k_reg <= k_reg + 1;
                            a_rd_addr <= to_unsigned(idx(row_reg, k_reg + 1, dim_reg), a_rd_addr'length);
                            b_rd_addr <= to_unsigned(idx(k_reg + 1, col_reg, dim_reg), b_rd_addr'length);
                            state <= PRIME;
                        end if;
                end case;
            end if;
        end if;
    end process;
end architecture rtl;
