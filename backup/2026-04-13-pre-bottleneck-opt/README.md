# Embedded Matrix Processor

Starter project for an ECE 350 matrix accelerator that offloads matrix multiplication from a Raspberry Pi to a Basys3 FPGA over SPI.

## Project Layout

- `pi/pi_matrix_host.c`: Raspberry Pi C host application for loading matrices, starting the accelerator, reading back results, and timing CPU vs FPGA runs.
- `fpga/rtl/matrix_pkg.vhd`: Shared constants, types, and helpers.
- `fpga/rtl/matrix_mac.vhd`: Multiply-accumulate building block.
- `fpga/rtl/matrix_core.vhd`: Parameterized matrix multiply engine for sizes up to 16x16.
- `fpga/rtl/spi_matrix_slave.vhd`: Simple SPI command front end that feeds the matrix core.
- `fpga/rtl/matrix_processor_top.vhd`: Basys3-oriented top-level wrapper.
- `fpga/tb/matrix_core_tb.vhd`: VHDL testbench for a 3x3 multiply.

## SPI Command Protocol

The Pi host and FPGA use single-byte commands:

- `0x10`: Set matrix size, followed by one byte (`3` or `16`).
- `0x20`: Stream matrix A as `size * size` signed bytes.
- `0x30`: Stream matrix B as `size * size` signed bytes.
- `0x40`: Start matrix multiplication.
- `0x50`: Read status. Clock two extra bytes; the second dummy byte returns the status byte.
- `0x60`: Read result stream. Clock one dummy byte, then `size * size * 3` bytes to receive 24-bit signed results in big-endian order.
- `0x70`: Read compute cycle count. Clock one dummy byte, then 4 bytes of big-endian cycle count.

Status bits:

- Bit 0: core busy
- Bit 1: result valid / done
- Bits 6:2: current matrix size

## Build Notes

Compile the Pi host with:

```sh
gcc -O2 -Wall -Wextra -std=c11 -o pi_matrix_host pi/pi_matrix_host.c
```

Run it with:

```sh
./pi_matrix_host /dev/spidev0.0 12000000
```

Set `MATRIX_DEBUG_SPI=1` if you want verbose SPI debug prints during bring-up.

## Performance Direction

The FPGA core now computes an entire output row in parallel, so a 16x16 multiply takes roughly `16 * 16` accumulation cycles instead of `16 * 16 * 16` cycles in the original single-MAC baseline.

Start with an SPI rate around `5 MHz` to `8 MHz` on short wires. Rates around `20 MHz` or higher are likely to become unstable with the current architecture, because the SPI slave is still bridged into the FPGA fabric clock domain rather than being fully clocked from SCLK. A production `20-50 MHz` link would need a dedicated SCLK-domain SPI front end plus clock-domain-crossing buffers.

The Pi host currently runs three benchmark cases by default:

- Small: `3x3`
- Medium: `8x8`
- Large: `16x16`

The matrices are generated internally with a deterministic signed 8-bit pattern, so CPU and FPGA always receive the same data for each benchmark.

The host now reports both:

- FPGA compute-only time from the on-chip cycle counter
- FPGA end-to-end time including SPI transfer and readback
