library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library unisim;
use unisim.vcomponents.all;

use work.matrix_pkg.all;

entity matrix_processor_top is
    port (
        clk100mhz : in  std_logic;
        btnC      : in  std_logic;

        spi_sclk : in  std_logic;
        spi_cs_n : in  std_logic;
        spi_mosi : in  std_logic;
        spi_miso : out std_logic;
        done_gpio : out std_logic;

        led : out std_logic_vector(15 downto 0)
    );
end entity matrix_processor_top;

architecture rtl of matrix_processor_top is
    attribute CLOCK_BUFFER_TYPE : string;

    signal rst         : std_logic;
    signal spi_sclk_io : std_logic;
    signal matrix_size : unsigned(4 downto 0);
    signal core_start  : std_logic;
    signal a_we        : std_logic;
    signal b_we        : std_logic;
    signal a_addr      : addr_t;
    signal b_addr      : addr_t;
    signal a_data      : matrix_elem_t;
    signal b_data      : matrix_elem_t;
    signal result_addr : addr_t;
    signal result_data : result_elem_t;
    signal cycle_count : unsigned(31 downto 0);
    signal result_checksum : unsigned(CHECKSUM_WIDTH - 1 downto 0);
    signal core_busy   : std_logic;
    signal core_done   : std_logic;

    attribute CLOCK_BUFFER_TYPE of spi_sclk_io : signal is "NONE";
begin
    rst <= btnC;

    spi_sclk_input : IBUF
        port map (
            I => spi_sclk,
            O => spi_sclk_io
        );

    spi_frontend : entity work.spi_matrix_slave
        port map (
            clk         => clk100mhz,
            rst         => rst,
            sclk        => spi_sclk_io,
            cs_n        => spi_cs_n,
            mosi        => spi_mosi,
            miso        => spi_miso,
            core_busy   => core_busy,
            core_done   => core_done,
            matrix_size => matrix_size,
            core_start  => core_start,
            a_we        => a_we,
            a_addr      => a_addr,
            a_data      => a_data,
            b_we        => b_we,
            b_addr      => b_addr,
            b_data      => b_data,
            result_addr => result_addr,
            result_data => result_data,
            core_cycles => cycle_count,
            core_checksum => result_checksum
        );

    matrix_accelerator : entity work.matrix_core
        port map (
            clk         => clk100mhz,
            rst         => rst,
            start       => core_start,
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
            busy        => core_busy,
            done        => core_done
        );

    done_gpio <= core_done;
    led(0) <= core_busy;
    led(1) <= core_done;
    led(6 downto 2) <= std_logic_vector(matrix_size);
    led(15 downto 7) <= (others => '0');
end architecture rtl;
