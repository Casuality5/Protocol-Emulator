## How it works

**PFSM (Programmable Finite State Machine)** is a general-purpose, non-CPU protocol emulator built around a compact modular architecture (`Stateram`, `Outputram`, `Baudgen`, and `Shiftreg`) wired inside `Emulator` and exposed through `tt_um_casuality5_pfsm_emulator`. Instead of hardcoding protocol peripherals in silicon, each protocol runs from SRAM/register tables loaded after reset.

### Core Modules & Architecture

1. **`Stateram` (`256 × 6`, Next-State Table):**
   - `current_state` is `6` bits (`0..63`), indexed at runtime by `{done, sr_serial_in, current_state}`.
   - `done` comes from `&Shiftreg.counter` (high on the 8th shifted bit), and `sr_serial_in` selects either dedicated `serial_in` (`uio[2]`) or bidirectional `serial_bus_in` (`uio[1]`).
2. **`Outputram` (`64 × 10`, Per-State Output Word):**
   - `[9]` `o2`: auxiliary output (`uo_out[1]` when `uo_sel = 0`).
   - `[8]` `o1`: chip-select / TMS / control output (`uo_out[0]` when `uo_sel = 0`).
   - `[7:6]` `select`: `Baudgen` divider (`00` = `256` clks, `01` = `16` clks, `10` = `4` clks, `11` = `1` clk per state tick).
   - `[5]` `load`: parallel-loads `ui_in[7:0]` into `Shiftreg` and resets the 3-bit shift counter (`load && !shift`).
   - `[4]` `shift`: shifts `Shiftreg` MSB-first on each `Baudgen` tick.
   - `[3:2]` serial output mux (`[2] ? Shiftreg.serial_out : [3]` static level).
   - `[1]` `sr_in_sel` (`0` = read `serial_in` on `uio[2]`, `1` = read `serial_bus_in` on `uio[1]`).
   - `[0]` `o0`: open-drain clock/control signal driven out via `o0_oe = read_enable && !o0` on `uio[0]`.
3. **24-User-IO Demux Loader & Output Mux:**
   - **Program Mode (`read_enable = 0`, `uio_in[3] = 0`):** `wr_stb` (`uio_in[4]`) + `sel[1:0]` (`uio_in[6:5]`) write `ui_in[7:0]` into auto-incrementing counters: `2'b00` loads starting `address`, `2'b01` writes `Stateram` (`ui_in[5:0]`), `2'b10` latches low byte `out_lo`, and `2'b11` commits `{ui_in[1:0], out_lo}` to `Outputram`.
   - **Run Mode (`read_enable = 1`, `uio_in[3] = 1`):** `ui_in[7:0]` supplies `Shiftreg.parallel_in`, RAM writes are locked out, and `uo_sel` (`uio_in[7]`) switches `uo_out[7:0]` between `{6'b0, o2, o1}` (`0`) and `Shiftreg.parallel_out` (`1`).

## How to test

1. Assemble all `.pfsm` examples with `python3 tools/pfsm_asm.py` (`examples/*.pfsm`), generating `test/generated_programs.json`, `test/generated_programs.vh`, and `tools/board_programs.py`.
2. Hold `read_enable = 0` (`uio_in[3] = 0`) and reset the chip (`rst_n = 0 -> 1`).
3. Stream `(sel, byte)` pairs across `ui_in[7:0]`, `uio_in[6:5]`, and `wr_stb` (`uio_in[4]`, 1 rising clock edge per write). On real Tiny Tapeout demo boards, run `tools/tt_upload.py`.
4. Put any initial TX byte on `ui_in[7:0]` (bit-reversed for LSB-first protocols like UART, 1-Wire, PS/2, SWD), set `read_enable = 1`, and pulse `serial_in` (`uio_in[2] = 1`) for trigger-gated protocols.
5. Switch `uo_sel = 1` (`uio_in[7] = 1`) after reception to read captured bytes from `uo_out[7:0]`.

## External hardware

`uio[0]` (`o0`) and `uio[1]` (`serial_out`) are open-drain outputs (`uio_out = 0`, `uio_oe` pulls low when driving `0` and releases Hi-Z when releasing `1`). Attach external pull-up resistors (or enable RP2040/RP2350 internal pull-ups on the Tiny Tapeout demo board) on `uio[0]` and `uio[1]`.
