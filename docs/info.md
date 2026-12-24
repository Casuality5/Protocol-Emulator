## How it works

**PFSM (`tt_um_casuality5_pfsm_emulator`)** is a reprogrammable, non-CPU **Programmable Finite State Machine (PFSM)** protocol emulator. Instead of hardcoding dedicated peripherals (UART, SPI, I²C, etc.) in silicon, any 1- to 4-wire digital serial protocol is uploaded at runtime as a pair of compact memory tables (`Stateram` and `Outputram`), backed by a 4-speed baud divider and an 8-bit bidirectional shift register.

### Modular RTL (`src/`)

1. **`Stateram` (`256 × 6`, Next-State Table):**
   - `current_state` is `6` bits (`0..63`), indexed at runtime by `{done, sr_serial_in, current_state}`.
   - `done` (`&Shiftreg.counter`) signals completion of 8 shifted bits; `sr_serial_in` selects either `serial_in` (`uio[2]`) or bidirectional `serial_bus_in` (`uio[1]`).
2. **`Outputram` (`64 × 10`, Per-State Control Word):**
   - `[9]` `o2`: auxiliary status/output (`uo_out[1]` when `uo_sel = 0`).
   - `[8]` `o1`: secondary control output such as SPI `CS_n` or JTAG `TMS` (`uo_out[0]` when `uo_sel = 0`).
   - `[7:6]` `select`: `Baudgen` divider (`00` = `256` clks, `01` = `16` clks, `10` = `4` clks, `11` = `1` clk per state tick).
   - `[5]` `load`: parallel-loads `ui_in[7:0]` into `Shiftreg` and resets the 3-bit shift counter (`load && !shift`).
   - `[4]` `shift`: shifts `Shiftreg` MSB-first (`{shiftreg[6:0], sr_serial_in}`) on each `Baudgen` tick.
   - `[3:2]` serial TX mux: `[2] ? Shiftreg.serial_out : [3]` (dynamic shifter bit vs. static logic level).
   - `[1]` `sr_in_sel`: `0` reads dedicated `serial_in` (`uio[2]`), `1` reads open-drain shared `serial_bus_in` (`uio[1]`).
   - `[0]` `o0`: open-drain clock/control line (`uio[0]`: pulls LOW when `0`, releases Hi-Z when `1`).
3. **`Baudgen` & `Shiftreg`:**
   - `Baudgen` steps `current_state` and pulses `tick` every `256`, `16`, `4`, or `1` system clock(s), resetting cleanly when `read_enable = 0`.
   - `Shiftreg` shifts 8 bits MSB-first and asserts combinational `done` on the 8th bit so the FSM transitions with zero extra wait cycles.
4. **24-User-IO Loader & Output Mux (`Emulator` + `tt_um_casuality5_pfsm_emulator`):**
   - **Program Mode (`read_enable = 0`, `uio_in[3] = 0`):** `ui_in[7:0]` is demultiplexed by `sel[1:0]` (`uio_in[6:5]`) on rising clocks while `wr_stb` (`uio_in[4]`) is `1`: `2'b00` sets the starting write address, `2'b01` writes `Stateram` and auto-increments, `2'b10` latches the low 8 bits into `out_lo`, and `2'b11` commits `{ui_in[1:0], out_lo}` to `Outputram` and auto-increments.
   - **Run Mode (`read_enable = 1`, `uio_in[3] = 1`):** RAM writes are locked out, `ui_in[7:0]` feeds `Shiftreg.parallel_in`, and `uo_sel` (`uio_in[7]`) switches `uo_out[7:0]` between `{6'b0, o2, o1}` (`0`) and `Shiftreg.parallel_out` (`1`).

## How to test

1. Compile all `.pfsm` protocol examples using `python3 tools/pfsm_asm.py` (`examples/*.pfsm`), generating `test/generated_programs.json`, `test/generated_programs.vh`, and `tools/board_programs.py`.
2. Hold `read_enable = 0` (`uio_in[3] = 0`) and pulse `rst_n = 0 -> 1` to clear both RAMs and reset internal write address counters to `0`.
3. Stream `(sel, byte)` writes across `ui_in[7:0]`, `uio_in[6:5]`, and `wr_stb` (`uio_in[4]`, pulsed `1` for 1 rising clock edge per write). `tools/tt_upload.py` automates this on Tiny Tapeout RP2040/RP2350 demo boards.
4. Place any outgoing byte on `ui_in[7:0]` (bit-reversed for LSB-first protocols like UART TX, 1-Wire, PS/2, SWD), set `read_enable = 1`, and pulse `serial_in` (`uio_in[2] = 1`) for trigger-gated protocols.
5. Assert `uo_sel = 1` (`uio_in[7] = 1`) after transfer to read received bytes from `uo_out[7:0]`.

## External hardware

`uio[0]` (`o0`) and `uio[1]` (`serial_out`) are open-drain outputs (`uio_out[1:0] = 2'b00`; `uio_oe` pulls LOW when driving `0` and releases Hi-Z when driving `1`). Connect external pull-up resistors (or enable internal RP2040/RP2350 pull-ups on the Tiny Tapeout demo board) on `uio[0]` and `uio[1]`.
