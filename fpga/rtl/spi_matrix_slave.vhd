library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.matrix_pkg.all;

entity spi_matrix_slave is
    port (
        clk   : in  std_logic;
        rst   : in  std_logic;
        sclk  : in  std_logic;
        cs_n  : in  std_logic;
        mosi  : in  std_logic;
        miso  : out std_logic;

        core_busy : in  std_logic;
        core_done : in  std_logic;
        core_cycles : in unsigned(31 downto 0);
        core_checksum : in unsigned(CHECKSUM_WIDTH - 1 downto 0);

        matrix_size : out unsigned(4 downto 0);
        core_start  : out std_logic;

        a_we   : out std_logic;
        a_addr : out addr_t;
        a_data : out matrix_elem_t;

        b_we   : out std_logic;
        b_addr : out addr_t;
        b_data : out matrix_elem_t;

        result_addr : out addr_t;
        result_data : in  result_elem_t
    );
end entity spi_matrix_slave;

architecture rtl of spi_matrix_slave is
    constant CMD_SET_SIZE    : std_logic_vector(7 downto 0) := x"10";
    constant CMD_WRITE_A     : std_logic_vector(7 downto 0) := x"20";
    constant CMD_WRITE_B     : std_logic_vector(7 downto 0) := x"30";
    constant CMD_START       : std_logic_vector(7 downto 0) := x"40";
    constant CMD_READ_STATUS : std_logic_vector(7 downto 0) := x"50";
    constant CMD_READ_RESULT : std_logic_vector(7 downto 0) := x"60";
    constant CMD_READ_CYCLES : std_logic_vector(7 downto 0) := x"70";
    constant CMD_READ_CHECKSUM : std_logic_vector(7 downto 0) := x"80";

    type parser_state_t is (
        WAIT_CMD,
        LOAD_SIZE,
        STREAM_A,
        STREAM_B,
        STREAM_STATUS,
        PRIME_RESULT,
        STREAM_RESULT,
        STREAM_CYCLES,
        STREAM_CHECKSUM
    );

    signal rx_shift_sclk   : std_logic_vector(7 downto 0) := (others => '0');
    signal tx_shift_sclk   : std_logic_vector(7 downto 0) := (others => '0');
    signal bit_count_sclk  : natural range 0 to 7 := 0;
    signal rx_byte_sclk    : std_logic_vector(7 downto 0) := (others => '0');
    signal rx_toggle_sclk  : std_logic := '0';

    signal tx_byte_clk     : std_logic_vector(7 downto 0) := (others => '0');
    signal tx_toggle_clk   : std_logic := '0';
    signal tx_toggle_meta  : std_logic := '0';
    signal tx_toggle_sync  : std_logic := '0';
    signal tx_seen_sclk    : std_logic := '0';

    signal rx_toggle_meta  : std_logic := '0';
    signal rx_toggle_sync  : std_logic := '0';
    signal rx_seen_clk     : std_logic := '0';
    signal byte_strobe_clk : std_logic := '0';
    signal byte_value_clk  : std_logic_vector(7 downto 0) := (others => '0');

    signal parser_state    : parser_state_t := WAIT_CMD;
    signal configured_dim  : unsigned(4 downto 0) := to_unsigned(3, 5);
    signal matrix_elements : natural range 1 to MAX_ELEMS := 9;
    signal write_count     : natural range 0 to MAX_ELEMS := 0;
    signal result_index    : natural range 0 to MAX_ELEMS := 0;
    signal result_byte_sel : natural range 0 to 1 := 0;
    signal cycle_byte_sel  : natural range 0 to 3 := 0;
    signal checksum_byte_sel : natural range 0 to 3 := 0;
    signal result_addr_reg : addr_t := (others => '0');
begin
    miso <= tx_shift_sclk(7) when cs_n = '0' else '0';
    matrix_size <= configured_dim;
    result_addr <= result_addr_reg;

    process (sclk, rst)
    begin
        if rst = '1' then
            rx_shift_sclk  <= (others => '0');
            tx_shift_sclk  <= (others => '0');
            bit_count_sclk <= 0;
            rx_byte_sclk   <= (others => '0');
            rx_toggle_sclk <= '0';
            tx_toggle_meta <= '0';
            tx_toggle_sync <= '0';
            tx_seen_sclk   <= '0';
        elsif rising_edge(sclk) then
            tx_toggle_meta <= tx_toggle_clk;
            tx_toggle_sync <= tx_toggle_meta;

            if cs_n = '1' then
                rx_shift_sclk  <= (others => '0');
                tx_shift_sclk  <= (others => '0');
                bit_count_sclk <= 0;
                tx_seen_sclk   <= tx_toggle_sync;
            else
                if bit_count_sclk = 0 and tx_seen_sclk /= tx_toggle_sync then
                    tx_shift_sclk <= tx_byte_clk;
                    tx_seen_sclk <= tx_toggle_sync;
                else
                    tx_shift_sclk <= tx_shift_sclk(6 downto 0) & '0';
                end if;

                rx_shift_sclk <= rx_shift_sclk(6 downto 0) & mosi;
                if bit_count_sclk = 7 then
                    rx_byte_sclk <= rx_shift_sclk(6 downto 0) & mosi;
                    rx_toggle_sclk <= not rx_toggle_sclk;
                    bit_count_sclk <= 0;
                else
                    bit_count_sclk <= bit_count_sclk + 1;
                end if;
            end if;
        end if;
    end process;

    process (clk)
        variable status_word : std_logic_vector(7 downto 0);
        variable dim_value   : natural range 1 to MAX_DIM;
        variable cycle_slv   : std_logic_vector(31 downto 0);
        variable have_byte   : boolean;
    begin
        if rising_edge(clk) then
            if rst = '1' then
                rx_toggle_meta <= '0';
                rx_toggle_sync <= '0';
                rx_seen_clk <= '0';
                byte_strobe_clk <= '0';
                byte_value_clk <= (others => '0');
                parser_state <= WAIT_CMD;
                configured_dim <= to_unsigned(3, 5);
                matrix_elements <= 9;
                write_count <= 0;
                result_index <= 0;
                result_byte_sel <= 0;
                cycle_byte_sel <= 0;
                checksum_byte_sel <= 0;
                result_addr_reg <= (others => '0');
                tx_byte_clk <= (others => '0');
                tx_toggle_clk <= '0';
                core_start <= '0';
                a_we <= '0';
                b_we <= '0';
                a_addr <= (others => '0');
                b_addr <= (others => '0');
                a_data <= (others => '0');
                b_data <= (others => '0');
            else
                rx_toggle_meta <= rx_toggle_sclk;
                rx_toggle_sync <= rx_toggle_meta;
                byte_strobe_clk <= '0';
                core_start <= '0';
                a_we <= '0';
                b_we <= '0';
                have_byte := false;

                if rx_seen_clk /= rx_toggle_sync then
                    rx_seen_clk <= rx_toggle_sync;
                    byte_value_clk <= rx_byte_sclk;
                    byte_strobe_clk <= '1';
                    have_byte := true;
                end if;

                if have_byte then
                    status_word := '0' & std_logic_vector(configured_dim) & "00";
                    status_word(0) := core_busy;
                    status_word(1) := core_done;
                    cycle_slv := std_logic_vector(core_cycles);

                    case parser_state is
                        when WAIT_CMD =>
                            case rx_byte_sclk is
                                when CMD_SET_SIZE =>
                                    parser_state <= LOAD_SIZE;
                                    tx_byte_clk <= x"A1";
                                    tx_toggle_clk <= not tx_toggle_clk;

                                when CMD_WRITE_A =>
                                    parser_state <= STREAM_A;
                                    write_count <= 0;
                                    tx_byte_clk <= x"A2";
                                    tx_toggle_clk <= not tx_toggle_clk;

                                when CMD_WRITE_B =>
                                    parser_state <= STREAM_B;
                                    write_count <= 0;
                                    tx_byte_clk <= x"A3";
                                    tx_toggle_clk <= not tx_toggle_clk;

                                when CMD_START =>
                                    core_start <= '1';
                                    tx_byte_clk <= x"A4";
                                    tx_toggle_clk <= not tx_toggle_clk;

                                when CMD_READ_STATUS =>
                                    parser_state <= STREAM_STATUS;
                                    tx_byte_clk <= status_word;
                                    tx_toggle_clk <= not tx_toggle_clk;

                                when CMD_READ_RESULT =>
                                    parser_state <= PRIME_RESULT;
                                    result_index <= 0;
                                    result_byte_sel <= 0;
                                    result_addr_reg <= (others => '0');
                                    tx_byte_clk <= x"00";
                                    tx_toggle_clk <= not tx_toggle_clk;

                                when CMD_READ_CYCLES =>
                                    parser_state <= STREAM_CYCLES;
                                    cycle_byte_sel <= 0;
                                    tx_byte_clk <= cycle_slv(31 downto 24);
                                    tx_toggle_clk <= not tx_toggle_clk;

                                when CMD_READ_CHECKSUM =>
                                    parser_state <= STREAM_CHECKSUM;
                                    checksum_byte_sel <= 0;
                                    tx_byte_clk <= std_logic_vector(core_checksum(31 downto 24));
                                    tx_toggle_clk <= not tx_toggle_clk;

                                when others =>
                                    tx_byte_clk <= x"EE";
                                    tx_toggle_clk <= not tx_toggle_clk;
                            end case;

                        when LOAD_SIZE =>
                            dim_value := clamp_dim(to_integer(unsigned(rx_byte_sclk)));
                            configured_dim <= to_unsigned(dim_value, configured_dim'length);
                            matrix_elements <= dim_value * dim_value;
                            tx_byte_clk <= x"55";
                            tx_toggle_clk <= not tx_toggle_clk;
                            parser_state <= WAIT_CMD;

                        when STREAM_A =>
                            if write_count < matrix_elements then
                                a_we <= '1';
                                a_addr <= to_unsigned(write_count, a_addr'length);
                                a_data <= signed(rx_byte_sclk);
                                write_count <= write_count + 1;
                            end if;
                            tx_byte_clk <= x"5A";
                            tx_toggle_clk <= not tx_toggle_clk;

                        when STREAM_B =>
                            if write_count < matrix_elements then
                                b_we <= '1';
                                b_addr <= to_unsigned(write_count, b_addr'length);
                                b_data <= signed(rx_byte_sclk);
                                write_count <= write_count + 1;
                            end if;
                            tx_byte_clk <= x"5B";
                            tx_toggle_clk <= not tx_toggle_clk;

                        when STREAM_STATUS =>
                            tx_byte_clk <= status_word;
                            tx_toggle_clk <= not tx_toggle_clk;

                        when PRIME_RESULT =>
                            tx_byte_clk <= get_result_byte16(result_data, 0);
                            tx_toggle_clk <= not tx_toggle_clk;
                            result_byte_sel <= 1;
                            parser_state <= STREAM_RESULT;

                        when STREAM_RESULT =>
                            tx_byte_clk <= get_result_byte16(result_data, result_byte_sel);
                            tx_toggle_clk <= not tx_toggle_clk;

                            if result_byte_sel = 1 then
                                result_byte_sel <= 0;
                                if result_index + 1 < matrix_elements then
                                    result_index <= result_index + 1;
                                    result_addr_reg <= to_unsigned(result_index + 1, result_addr_reg'length);
                                end if;
                            else
                                result_byte_sel <= result_byte_sel + 1;
                            end if;

                        when STREAM_CYCLES =>
                            case cycle_byte_sel is
                                when 0 =>
                                    tx_byte_clk <= cycle_slv(23 downto 16);
                                    cycle_byte_sel <= 1;
                                when 1 =>
                                    tx_byte_clk <= cycle_slv(15 downto 8);
                                    cycle_byte_sel <= 2;
                                when 2 =>
                                    tx_byte_clk <= cycle_slv(7 downto 0);
                                    cycle_byte_sel <= 3;
                                when others =>
                                    tx_byte_clk <= x"00";
                            end case;
                            tx_toggle_clk <= not tx_toggle_clk;

                        when STREAM_CHECKSUM =>
                            case checksum_byte_sel is
                                when 0 =>
                                    tx_byte_clk <= std_logic_vector(core_checksum(23 downto 16));
                                    checksum_byte_sel <= 1;
                                when 1 =>
                                    tx_byte_clk <= std_logic_vector(core_checksum(15 downto 8));
                                    checksum_byte_sel <= 2;
                                when 2 =>
                                    tx_byte_clk <= std_logic_vector(core_checksum(7 downto 0));
                                    checksum_byte_sel <= 3;
                                when others =>
                                    tx_byte_clk <= x"00";
                            end case;
                            tx_toggle_clk <= not tx_toggle_clk;
                    end case;
                elsif cs_n = '1' then
                    parser_state <= WAIT_CMD;
                    write_count <= 0;
                    result_index <= 0;
                    result_byte_sel <= 0;
                    cycle_byte_sel <= 0;
                    checksum_byte_sel <= 0;
                    result_addr_reg <= (others => '0');
                    tx_byte_clk <= (others => '0');
                end if;
            end if;
        end if;
    end process;
end architecture rtl;
