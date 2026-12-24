![](../../workflows/gds/badge.svg) ![](../../workflows/docs/badge.svg) ![](../../workflows/test/badge.svg) ![](../../workflows/fpga/badge.svg)

# Protocol Emulator — Programmable FSM (`tt_um_casuality5_pfsm_emulator`)

A modular, non-CPU **Programmable Finite State Machine (PFSM)** protocol emulator targeting Tiny Tapeout IHP 130nm (`CMOS5L` / `ttihp27a`, `8x4` tiles). Protocols are loaded at runtime into reprogrammable state and output RAMs rather than fixed peripheral logic.

- [Read the project documentation](docs/info.md)

---

## Architecture (`src/`)

- **`Stateram.v`** — `256 × 6` next-state RAM addressed by `{done, sr_serial_in, current_state}` with active-low reset and auto-incrementing write counter.
- **`Outputram.v`** — `64 × 10` output word RAM (`[9]` `o2`, `[8]` `o1`, `[7:6]` baud select, `[5]` load, `[4]` shift, `[3:2]` serial out mux, `[1]` `sr_in` mux, `[0]` `o0`) with auto-incrementing write counter.
- **`Baudgen.v`** — 4-rate tick/state-step divider (`256`, `16`, `4`, or `1` clock period per state).
- **`Shiftreg.v`** — 8-bit MSB-first parallel/serial shift register with 3-bit bit counter (`done = &counter`).
- **`Emulator.v`** — Connects all datapath blocks and compresses the interface to **24 user IOs** via an 8-bit shared `ui_in` demux loader (`sel[1:0]`, `out_lo`, `wr_stb`) and 8-bit `uo_out` mux (`uo_sel`).
- **`tt_um_casuality5_pfsm_emulator.v`** — Thin Tiny Tapeout wrapper converting open-drain `o0_oe` and `serial_oe` + `serial_bus_in` to `uio_in` / `uio_out` / `uio_oe`.

---

## Supported Protocols (`examples/*.pfsm`)

- `examples/uart_tx.pfsm` — UART TX (8N1, LSB-first, 256 clocks/bit)
- `examples/uart_rx.pfsm` — UART RX (8N1, half-bit start verify, `uo_out` readback via `uo_sel=1`)
- `examples/i2c_master.pfsm` — I²C Master Open-Drain (START, Address, ACK, Data, ACK, STOP)
- `examples/onewire.pfsm` — 1-Wire Open-Drain Write + Read on shared `uio[1]`
- `examples/ps2.pfsm` — PS/2 11-bit Frame (Start, Data, Odd Parity, Stop)
- `examples/swd.pfsm` — SWD Half-Duplex Header + Turnaround + 3-bit ACK
- `examples/spi_master.pfsm` — SPI Master Mode 0 (full-duplex MOSI + MISO with `CS_n` on `uo[0]`)
- `examples/jtag.pfsm` — JTAG Master walking IEEE 1149.1 TAP FSM (`TMS` on `uo[0]`, `DONE` on `uo[1]`)

---

## Quick Start

1. Assemble protocol bitstreams from `.pfsm` sources (updates `test/generated_programs.*` and `tools/board_programs.py`):
   ```bash
   python3 tools/pfsm_asm.py
   ```
2. Verify the MicroPython board uploader handshake against the compiled programs:
   ```bash
   python3 tools/tt_upload.py
   ```
3. Run standalone Verilator pin-level testbench (tests all 8 protocols via `ui_in` / `wr_stb` / `uo_out`):
   ```bash
   make -C test sim_verilator
   ```
4. Run Cocotb (RTL or Gate-Level `GATES=yes`) in the Tiny Tapeout flow:
   ```bash
   cd test && make
   cd test && make GATES=yes
   ```
