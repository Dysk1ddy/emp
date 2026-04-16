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
- `0x50`: Read status. The host clocks extra recovery bytes and decodes the returned status byte.
- `0x60`: Read result stream. The host clocks one dummy byte plus one recovery byte, then receives `size * size * 2` bytes of 16-bit signed result data.
- `0x70`: Read compute cycle count. The host clocks one recovery byte beyond the 4-byte payload.
- `0x80`: Read the 32-bit rolling checksum of the computed matrix.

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
./pi_matrix_host /dev/spidev0.0 20000000
```

Set `MATRIX_DEBUG_SPI=1` if you want verbose SPI debug prints during bring-up.
Set `MATRIX_FULL_READBACK=1` if you want the Pi to read back the full result matrix for every benchmark.
Set `MATRIX_DONE_GPIO=<gpio>` after wiring Basys3 `JA7` to a Pi GPIO input if you want completion to use a dedicated `done` wire instead of SPI polling.

## Performance Direction

The FPGA core now computes an entire output row in parallel, so a 16x16 multiply takes roughly `16 * 16` accumulation cycles instead of `16 * 16 * 16` cycles in the original single-MAC baseline.

The default host speed is now `20 MHz`, but if your jumper wiring is marginal you can still pass a lower speed on the command line. The medium and large benchmarks now verify via a 32-bit FPGA checksum by default, which cuts result-readback traffic substantially.

The Pi host currently runs three benchmark cases by default:

- Small: `3x3`
- Medium: `8x8`
- Large: `16x16`

The matrices are generated internally with a deterministic signed 8-bit pattern, so CPU and FPGA always receive the same data for each benchmark.

The host now reports both:

- FPGA compute-only time from the on-chip cycle counter
- FPGA end-to-end time including SPI transfer and readback
