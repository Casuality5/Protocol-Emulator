![](../../workflows/gds/badge.svg) ![](../../workflows/docs/badge.svg) ![](../../workflows/test/badge.svg) ![](../../workflows/fpga/badge.svg)

# Protocol Emulator — Programmable FSM (`tt_um_casuality5_pfsm_emulator`)

A general-purpose, non-CPU **Programmable Finite State Machine (PFSM)** protocol emulator targeting the **Jane Street Protocol Emulator ASIC Competition** on **Tiny Tapeout IHP 130nm (`CMOS5L` / `ttihp27a`, `8x4` tiles)**.

All bus protocols reside entirely in reprogrammable state and output RAM tables rather than fixed hardware blocks.

- [Read the documentation for project](docs/info.md)

---

## Architecture Highlights

- **16× Shrunk State Memory:** An `8:1` condition multiplexer (`COND_SEL`) feeds `{SELECTED_COND, CURRENT_STATE}` into `STATERAM`, shrinking transition storage from `2048 × 6` (**12,288 bits**) down to `128 × 6` (**768 bits**) plus `64 × 16` (**1,024 bits**) `OUTPUTRAM` (**1,792 storage bits total**).
- **IO Demux Loader + Output Mux (50 Original IOs -> 24 Tiny Tapeout Pins):**
  - **Program Mode (`RE=0`):** `ui_in[7:0]` demultiplexes via `DEMUX_SEL[1:0]` (`uio_in[6:5]`) + rising `WR_STB` (`uio_in[4]`) into `ADDR_REG`, `STATERAM`, `OUTPUTRAM[7:0]`, and `OUTPUTRAM[15:8]` with auto-increment.
  - **Run Mode (`RE=1`):** `ui_in[7:0]` supplies `BIT[7:0]`, `uio[0]` (`O0`) and `uio[1]` (`DATA_OUT`) operate open-drain (`O5=0`) or push-pull (`O5=1`) with native line readback (`COND_SEL=5/4`) for I²C clock stretching and ACK/NACK, and `UO_SEL` (`uio_in[7]`) switches `uo_out[7:0]` between live `{O8..O1}` and `SHIFT_REG[7:0]`.

---

## Supported Protocols (`examples/*.pfsm`)

- `examples/uart_tx.pfsm` — UART TX (8N1, LSB-first, 256 clocks/bit)
- `examples/uart_rx.pfsm` — UART RX (8N1, half-start glitch rejection, `SHIFT_REG` readback)
- `examples/spi_master.pfsm` — SPI Master Mode 0 (full-duplex MOSI + MISO)
- `examples/i2c_master.pfsm` — I²C Master Open-Drain (START, Address, ACK, native `O0` clock stretching, Data, ACK, STOP)
- `examples/onewire.pfsm` — 1-Wire Open-Drain Write + Read on shared `DATA_OUT`
- `examples/ps2.pfsm` — PS/2 11-bit Frame (Start, Data, Odd Parity, Stop)
- `examples/swd.pfsm` — SWD Half-Duplex Header + Turnaround + 3-bit ACK
- `examples/jtag.pfsm` — JTAG Master walking IEEE 1149.1 TAP FSM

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
3. Run standalone Verilator pin-level testbench (tests all 8 protocols via external `ui_in`/`WR_STB` programming and `uo_out` readback):
   ```bash
   make -C test sim_verilator
   ```
4. Run Cocotb (RTL or Gate-Level `GATES=yes`) in the Tiny Tapeout flow:
   ```bash
   cd test && make
   cd test && make GATES=yes
   ```

## Uploading onto Real Silicon (Tiny Tapeout Demo Board RP2040/RP2350)

Copy `tools/tt_upload.py` and `tools/board_programs.py` onto your Tiny Tapeout demo board filesystem and run from the MicroPython REPL:

```python
import tt_upload

tt = tt_upload.init_board()
# Example 1: Send 0xA3 over 9600-baud UART TX (9600 * 256 clks/bit = 2,457,600 Hz)
tt_upload.run_protocol(tt, "uart_tx", tx_byte=tt_upload.rev8(0xA3), clk_hz=2_457_600)

# Example 2: Start SPI Master Mode 0 transfer (MOSI=0xD6), then read captured MISO via UO_SEL=1
tt_upload.run_protocol(tt, "spi_master", tx_byte=0xD6, clk_hz=1_000_000)
miso = tt_upload.read_shift_reg(tt)
```

- `tt_upload.py` stops the PWM clock, holds `RE=0`, resets `rst_n`, streams `(demux_sel, byte)` pairs over `ui_in[7:0]` + `WR_STB` (`uio[4]`), sets internal RP2040/RP2350 pull-ups on open-drain `uio[0]`/`uio[1]`, sets `RE=1`, clocks a deterministic trigger cycle on `EXTIN[0]`, and enables `clock_project_PWM(clk_hz)`.
