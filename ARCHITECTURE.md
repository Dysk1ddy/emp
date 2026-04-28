# Embedded Matrix Processor Architecture

## FPGA Architecture

```mermaid
flowchart LR
    PI["Raspberry Pi SPI"] <--> SPI["SPI Slave<br/>spi_matrix_slave.vhd"]
    SPI <--> CORE["Matrix Core<br/>matrix_core.vhd"]
    CORE --> OUT["LEDs + done_gpio"]
```

## Matrix Core Architecture

```mermaid
flowchart LR
    START["Start + Matrix Size"] --> FSM["Control FSM<br/>IDLE, PRIME, CALC"]
    FSM --> ADDR["Address Counters<br/>row, col, k"]
    ADDR --> A_MEM["Matrix A Memory"]
    ADDR --> B_MEM["Matrix B Memory"]
    A_MEM --> MAC["Multiply-Accumulate"]
    B_MEM --> MAC
    MAC --> R_MEM["Result Memory"]
    MAC --> SUM["Checksum"]
    FSM --> COUNT["Cycle Counter"]
    FSM --> STATUS["Busy / Done"]
```

## Entire Project Architecture

```mermaid
flowchart LR
    PI["Raspberry Pi<br/>Host C Program"] --> SPI_BUS["SPI Bus<br/>SCLK, CS, MOSI, MISO"]
    SPI_BUS --> FPGA["Basys3 FPGA<br/>Matrix Accelerator"]
    FPGA --> SPI_BUS
    SPI_BUS --> PI

    PI --> CPU["CPU Matrix Multiply<br/>Baseline Timing"]
    PI --> VERIFY["Compare FPGA Result<br/>or Checksum"]
    FPGA --> DONE["Optional done_gpio"]
    DONE --> PI

    VERIFY --> REPORT["Print CPU Time,<br/>FPGA Cycles,<br/>End-to-End Time"]
```
