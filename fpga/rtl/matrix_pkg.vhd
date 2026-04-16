library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package matrix_pkg is
    constant DATA_WIDTH : natural := 8;
    constant ACC_WIDTH  : natural := 32;
    constant CHECKSUM_WIDTH : natural := 32;
    constant MAX_DIM    : natural := 16;
    constant MAX_ELEMS  : natural := MAX_DIM * MAX_DIM;
    constant ADDR_WIDTH : natural := 8;

    subtype matrix_elem_t is signed(DATA_WIDTH - 1 downto 0);
    subtype result_elem_t is signed(ACC_WIDTH - 1 downto 0);
    subtype addr_t is unsigned(ADDR_WIDTH - 1 downto 0);

    type matrix_mem_t is array (0 to MAX_ELEMS - 1) of matrix_elem_t;
    type result_mem_t is array (0 to MAX_ELEMS - 1) of result_elem_t;

    function idx(row_idx : natural; col_idx : natural; dim : natural) return natural;
    function clamp_dim(dim_in : natural) return natural;
    function get_result_byte(word : result_elem_t; byte_sel : natural) return std_logic_vector;
    function get_result_byte16(word : result_elem_t; byte_sel : natural) return std_logic_vector;
    function get_result_byte24(word : result_elem_t; byte_sel : natural) return std_logic_vector;
end package;

package body matrix_pkg is
    function idx(row_idx : natural; col_idx : natural; dim : natural) return natural is
    begin
        return (row_idx * dim) + col_idx;
    end function;

    function clamp_dim(dim_in : natural) return natural is
    begin
        if dim_in < 1 then
            return 1;
        elsif dim_in > MAX_DIM then
            return MAX_DIM;
        else
            return dim_in;
        end if;
    end function;

    function get_result_byte(word : result_elem_t; byte_sel : natural) return std_logic_vector is
        variable word_slv : std_logic_vector(ACC_WIDTH - 1 downto 0);
    begin
        word_slv := std_logic_vector(word);
        case byte_sel is
            when 0 =>
                return word_slv(31 downto 24);
            when 1 =>
                return word_slv(23 downto 16);
            when 2 =>
                return word_slv(15 downto 8);
            when others =>
                return word_slv(7 downto 0);
        end case;
    end function;

    function get_result_byte16(word : result_elem_t; byte_sel : natural) return std_logic_vector is
        variable word_slv : std_logic_vector(ACC_WIDTH - 1 downto 0);
    begin
        word_slv := std_logic_vector(word);
        case byte_sel is
            when 0 =>
                return word_slv(15 downto 8);
            when others =>
                return word_slv(7 downto 0);
        end case;
    end function;

    function get_result_byte24(word : result_elem_t; byte_sel : natural) return std_logic_vector is
        variable word_slv : std_logic_vector(ACC_WIDTH - 1 downto 0);
    begin
        word_slv := std_logic_vector(word);
        case byte_sel is
            when 0 =>
                return word_slv(23 downto 16);
            when 1 =>
                return word_slv(15 downto 8);
            when others =>
                return word_slv(7 downto 0);
        end case;
    end function;
end package body;
