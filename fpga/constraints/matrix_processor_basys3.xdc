## Embedded Matrix Processor constraints for Digilent Basys3
## Top level: matrix_processor_top
## SPI is mapped to PMOD JA for connection to a Raspberry Pi SPI master.
##
## Suggested wiring:
## Pi GPIO11 / SCLK  -> Basys3 JA1 / spi_sclk
## Pi GPIO8  / CE0   -> Basys3 JA2 / spi_cs_n
## Pi GPIO10 / MOSI  -> Basys3 JA3 / spi_mosi
## Pi GPIO9  / MISO  -> Basys3 JA4 / spi_miso
## Pi GPIO25 / done  -> Basys3 JA7 / done_gpio
## Pi GND            -> Basys3 GND
##
## Both boards use 3.3 V logic. Do not connect 5 V signals to the FPGA pins.

## 100 MHz onboard clock
set_property -dict { PACKAGE_PIN W5 IOSTANDARD LVCMOS33 } [get_ports clk100mhz]
create_clock -add -name sys_clk_pin -period 10.000 -waveform {0 5} [get_ports clk100mhz]

## Reset button
set_property -dict { PACKAGE_PIN U18 IOSTANDARD LVCMOS33 } [get_ports btnC]

## LEDs
set_property -dict { PACKAGE_PIN U16 IOSTANDARD LVCMOS33 } [get_ports {led[0]}]
set_property -dict { PACKAGE_PIN E19 IOSTANDARD LVCMOS33 } [get_ports {led[1]}]
set_property -dict { PACKAGE_PIN U19 IOSTANDARD LVCMOS33 } [get_ports {led[2]}]
set_property -dict { PACKAGE_PIN V19 IOSTANDARD LVCMOS33 } [get_ports {led[3]}]
set_property -dict { PACKAGE_PIN W18 IOSTANDARD LVCMOS33 } [get_ports {led[4]}]
set_property -dict { PACKAGE_PIN U15 IOSTANDARD LVCMOS33 } [get_ports {led[5]}]
set_property -dict { PACKAGE_PIN U14 IOSTANDARD LVCMOS33 } [get_ports {led[6]}]
set_property -dict { PACKAGE_PIN V14 IOSTANDARD LVCMOS33 } [get_ports {led[7]}]
set_property -dict { PACKAGE_PIN V13 IOSTANDARD LVCMOS33 } [get_ports {led[8]}]
set_property -dict { PACKAGE_PIN V3 IOSTANDARD LVCMOS33 } [get_ports {led[9]}]
set_property -dict { PACKAGE_PIN W3 IOSTANDARD LVCMOS33 } [get_ports {led[10]}]
set_property -dict { PACKAGE_PIN U3 IOSTANDARD LVCMOS33 } [get_ports {led[11]}]
set_property -dict { PACKAGE_PIN P3 IOSTANDARD LVCMOS33 } [get_ports {led[12]}]
set_property -dict { PACKAGE_PIN N3 IOSTANDARD LVCMOS33 } [get_ports {led[13]}]
set_property -dict { PACKAGE_PIN P1 IOSTANDARD LVCMOS33 } [get_ports {led[14]}]
set_property -dict { PACKAGE_PIN L1 IOSTANDARD LVCMOS33 } [get_ports {led[15]}]

## PMOD JA pins used for SPI
set_property -dict { PACKAGE_PIN J1 IOSTANDARD LVCMOS33 } [get_ports spi_sclk]
set_property -dict { PACKAGE_PIN L2 IOSTANDARD LVCMOS33 PULLUP true } [get_ports spi_cs_n]
set_property -dict { PACKAGE_PIN J2 IOSTANDARD LVCMOS33 } [get_ports spi_mosi]
set_property -dict { PACKAGE_PIN G2 IOSTANDARD LVCMOS33 SLEW FAST DRIVE 12 } [get_ports spi_miso]
set_property -dict { PACKAGE_PIN H1 IOSTANDARD LVCMOS33 SLEW FAST DRIVE 8 } [get_ports done_gpio]

## The SPI shifter now runs in the external SCLK domain.
## Keep the SCLK on local routing instead of promoting it to a global clock buffer.
set_property CLOCK_BUFFER_TYPE NONE [get_ports spi_sclk]
set_property CLOCK_DEDICATED_ROUTE FALSE [get_nets -hier -filter {NAME =~ *spi_sclk_io*}]
