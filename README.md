![](../../workflows/gds/badge.svg) ![](../../workflows/docs/badge.svg) ![](../../workflows/test/badge.svg) ![](../../workflows/fpga/badge.svg)

# PFSM Protocol Emulator (`tt_um_casuality5_pfsm_emulator`)

A reprogrammable, non-CPU **Programmable Finite State Machine (PFSM)** protocol emulator built for the **Tiny Tapeout / Jane Street Protocol Emulator Challenge** (`ihp-sg13cmos5l`, `ttihp27a`, `4x4` tiles at `25 MHz`).

Instead of hardcoding fixed peripherals, **every serial bus protocol lives in runtime-loaded state and output tables** (`256 × 6` `Stateram` + `64 × 10` `Outputram`). Reset the chip, stream a compiled protocol table over `ui_in[7:0]` + `sel[1:0]`, flip `read_enable = 1`, and the same silicon emulates **UART, I²C Master, 1-Wire, PS/2, SWD, SPI Master Mode 0, or JTAG Master** one protocol at a time—all fitting cleanly inside Tiny Tapeout's **24 user IOs**.

- [Detailed Datasheet & Pin Timing (`docs/info.md`)](docs/info.md)
- [Verification Guide (`test/README.md`)](test/README.md)

---

## Architecture at a Glance

```text
                    read_enable=0 (Program)                 read_enable=1 (Run)
  ui_in[7:0] ----+---> 1:4 Demux (sel[1:0], wr_stb) ----> +-------------------+
                 |                                        |  Stateram (256x6) |
                 +---> Shiftreg.parallel_in ------------->|  Outputram (64x10)|
                                                          |  Baudgen (4 rates)|---> uo_out[7:0] (uo_sel ? SR : {6'b0,o2,o1})
  uio[2] serial_in -------------------------------------->|  Shiftreg (8-bit) |---> uio[0] o0_oe        (open-drain clock/ctrl)
  uio[1] serial_bus_in <----------------------------------|                   |---> uio[1] serial_oe    (open-drain bidir data)
                                                          +-------------------+
```

### RTL Modules (`src/`)

| File | Size | Purpose |
| :--- | :--- | :--- |
| [`tt_um_casuality5_pfsm_emulator.v`](src/tt_um_casuality5_pfsm_emulator.v) | Top Wrapper | Maps `ui_in`, `uo_out`, `uio_in`, `uio_out`, `uio_oe`, `ena`, `clk`, `rst_n` to `Emulator` |
| [`Emulator.v`](src/Emulator.v) | Core Top | 1:4 program demux (`out_lo` latch), `uo_sel` output mux, serial I/O routing, open-drain `o0_oe`/`serial_oe` |
| [`Stateram.v`](src/Stateram.v) | `256 × 6` bits | Next-state table indexed at runtime by `{done, sr_serial_in, current_state}` |
| [`Outputram.v`](src/Outputram.v) | `64 × 10` bits | Per-state control/output word with auto-incrementing write counter |
| [`Baudgen.v`](src/Baudgen.v) | `4` rates | Divides `clk` by `256`, `16`, `4`, or `1` cycle(s) per FSM state step |
| [`Shiftreg.v`](src/Shiftreg.v) | `8`-bit + `3`-bit cnt | MSB-first TX/RX shift register; asserts `done` on the 8th bit |

---

## Pin Map (`24` Physical User IOs)

| Tiny Tapeout Pin(s) | Direction | Program Mode (`read_enable = 0`) | Run Mode (`read_enable = 1`) |
| :--- | :--- | :--- | :--- |
| `ui_in[7:0]` | Input | Data / Start address byte | `Shiftreg.parallel_in[7:0]` TX payload |
| `uo_out[7:0]` | Output | `0` (inactive) | `uo_sel = 0`: `{6'b0, o2, o1}` / `uo_sel = 1`: captured `Shiftreg[7:0]` |
| `uio[0]` | Open-Drain Out | Hi-Z (`o0_oe = 0`) | `o0` (`SCL`, `SCLK`, `SWCLK`, `TCK`, `PS/2 CLK`, UART RX ready) |
| `uio[1]` | Open-Drain Bidir | Hi-Z (`serial_oe = 0`) | `serial_out` / `serial_bus_in` (`TX`, `MOSI`, `SDA`, `DQ`, `SWDIO`, `TDI`) |
| `uio[2]` | Input | — | `serial_in` (`UART RX`, `SPI MISO`, `JTAG TDO`, start trigger) |
| `uio[3]` | Input | `read_enable = 0` | `read_enable = 1` |
| `uio[4]` | Input | `wr_stb` (active on `posedge clk`) | Ignored (RAM write-protected) |
| `uio[6:5]` | Input | `sel[1:0]`: `00` addr, `01` State, `10` OutLo, `11` OutHi+commit | — |
| `uio[7]` | Input | `uo_sel` | `uo_sel` (`0` = `{o2, o1}`, `1` = `parallel_out[7:0]`) |

---

## Output Word (`64 × 10` `Outputram`)

| Bit(s) | Field | Meaning |
| :---: | :--- | :--- |
| `[9]` | `o2` | Auxiliary status/control output (`uo_out[1]` when `uo_sel = 0`) |
| `[8]` | `o1` | Secondary control output (`CS_n`, `TMS`, `uo_out[0]` when `uo_sel = 0`) |
| `[7:6]` | `baud_sel` | Cycles per state tick: `00` = `256`, `01` = `16`, `10` = `4`, `11` = `1` |
| `[5]` | `load` | Parallel-load `ui_in[7:0]` into `Shiftreg` and clear bit counter |
| `[4]` | `shift` | Enable MSB-first shift on each `Baudgen` tick |
| `[3:2]` | `out_mux` | `bit[2] ? Shiftreg.serial_out : bit[3]` static output |
| `[1]` | `sr_in_sel` | Condition/RX source: `0` = `uio[2]` (`serial_in`), `1` = `uio[1]` (`serial_bus_in`) |
| `[0]` | `o0` | Open-drain `uio[0]` level (`0` pulls LOW, `1` releases Hi-Z) |

---

## Verified Protocols & Tests (`9 / 9` Cocotb + Verilator)

| Protocol | Program File | Cocotb Test | What Is Verified |
| :--- | :--- | :--- | :--- |
| **UART TX (8N1)** | [`examples/uart_tx.pfsm`](examples/uart_tx.pfsm) | `test_uart_tx` | Sends `0xA3` LSB-first at 256 clks/bit (Start=`0`, Byte=`0xA3`, Stop=`1`) |
| **UART RX (8N1)** | [`examples/uart_rx.pfsm`](examples/uart_rx.pfsm) | `test_uart_rx` | Samples half-start bit, captures `0xB4`, reads back via `uo_sel=1` |
| **I²C Master** | [`examples/i2c_master.pfsm`](examples/i2c_master.pfsm) | `test_i2c_master` | Open-drain `START -> 0xA0 -> ACK -> 0x55 -> ACK -> STOP` |
| **1-Wire Master** | [`examples/onewire.pfsm`](examples/onewire.pfsm) | `test_onewire` | Single-wire Write (`0x6B`) followed by Slave Read (`0x9C`) |
| **PS/2** | [`examples/ps2.pfsm`](examples/ps2.pfsm) | `test_ps2` | 11-bit open-drain frame (`Start=0, Data=0x1C, Odd Parity=0, Stop=1`) |
| **SWD** | [`examples/swd.pfsm`](examples/swd.pfsm) | `test_swd` | Half-duplex 8-bit header (`0xA5`) -> turnaround -> 3-bit slave ACK (`001`) |
| **SPI Master Mode 0** | [`examples/spi_master.pfsm`](examples/spi_master.pfsm) | `test_spi_master` | Simultaneous `MOSI=0xD6` / `MISO=0x3C` with `CS_n` on `uo[0]` |
| **JTAG Master** | [`examples/jtag.pfsm`](examples/jtag.pfsm) | `test_jtag` | Walks IEEE 1149.1 TAP FSM (`TDI=0xCA -> TDO=0x53 -> RTI`) |
| **RAM Loader & Safety** | — | `test_addr_jump_and_write_protect` | `sel=2'b00` address jump, Run-mode write lock, and `!rst_n` RAM clear |

---

## Repository Guide & Local Commands

```text
├── src/          # 6-module Verilog RTL + LibreLane config.json
├── examples/     # Human-readable .pfsm protocol programs (8 protocols)
├── tools/        # pfsm_asm.py assembler, board_programs.py, RP2040/RP2350 tt_upload.py
├── test/         # cocotb (test.py, tb.v) + standalone Verilator (tb_all_protocols.v)
├── docs/         # Tiny Tapeout datasheet (info.md)
└── info.yaml     # Tiny Tapeout manifest & pinout
```

```bash
# 1. Recompile .pfsm examples -> test/generated_programs.* & tools/board_programs.py
python3 tools/pfsm_asm.py

# 2. Verify Tiny Tapeout RP2040/RP2350 board upload handshake
python3 tools/tt_upload.py

# 3. Run standalone Verilator verification across all 9 checks
make -C test sim_verilator

# 4. Run Cocotb (RTL or post-GDS Gate-Level)
cd test && make -B
cd test && make -B GATES=yes
```
