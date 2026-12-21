## How it works

**PFSM (Programmable Finite State Machine)** is a general-purpose, non-CPU protocol emulation engine designed around a compact **Moore FSM** with side datapath helpers. Instead of hardcoding protocol peripherals in silicon, the entire bus protocol lives in SRAM/register tables programmed after reset.

### Core Architecture

1. **`STATERAM` (128 × 6-bit, shrunk 16× via an 8:1 Condition Mux):**
   - `CURRENT_STATE` is 6 bits (64 states).
   - Each state specifies a 3-bit condition selector (`COND_SEL = OUTPUTRAM[8:6]`) choosing one live signal (`BIT_CNT_CARRY`, `EXTIN[0]`, `EXTIN[1]`, `DATA_IN`, `DATA_OUT` pin readback, `O0` pin readback for I²C clock stretching, `SHIFT_REG[7]`, or constant `0`).
   - `STATERAM` is addressed by `{SELECTED_COND, CURRENT_STATE}` (only 128 × 6 = 768 bits instead of 2048 × 6).
2. **`OUTPUTRAM` (64 × 16-bit):**
   - `[15:14]` `BAUD_SEL`: selects `256`, `16`, `4`, or `1` clock(s) per state tick.
   - `[13]` `LOAD`: clears `BIT_CNT` and parallel-loads `ui_in[7:0]` into `SHIFT_REG`.
   - `[12]` `SHIFT_ENABLE`: shifts `SHIFT_REG` left and increments `BIT_CNT` on tick.
   - `[11]` `O11` & `[10]` `O10`: muxes `DATA_OUT` between static `O11` and `SHIFT_REG[7]`.
   - `[9]` `O9`: selects serial RX input (`DATA_IN` vs. bidirectional `DATA_OUT` pad).
   - `[8:6]` `COND_SEL`: selects branch condition feeding `STATERAM`.
   - `[5]` `PUSH_PULL_EN`: `0` = open-drain (`0` / Hi-Z), `1` = push-pull CMOS on `uio[0]` and `uio[1]`.
   - `[4:1]` `O4..O1`: general control/status outputs.
   - `[0]` `O0`: dedicated clock / control wire on `uio[0]`.
3. **IO Demux Loader & Output Mux (50 original IOs -> 24 Tiny Tapeout pins):**
   - When `RE` (`uio_in[3]`) is `0`, `ui_in[7:0]` acts as an 8-bit data port demultiplexed by `WR_STB` (`uio_in[4]`) and `DEMUX_SEL[1:0]` (`uio_in[6:5]`) into `ADDR_REG`, `STATERAM`, `OUTPUTRAM[7:0]`, and `OUTPUTRAM[15:8]` with auto-increment.
   - When `RE` is `1`, `ui_in[7:0]` becomes the live parallel `BIT[7:0]` TX byte input, and `UO_SEL` (`uio_in[7]`) multiplexes `uo_out[7:0]` between `{O8..O1}` (`0`) and captured `SHIFT_REG[7:0]` (`1`).

## How to test

1. Compile any `.pfsm` state program with `python3 tools/pfsm_asm.py` (`examples/*.pfsm`), which generates `test/generated_programs.{json,vh}` and `tools/board_programs.py`.
2. Hold `RE = 0` (`uio_in[3] = 0`) and reset the chip (`rst_n = 0 -> 1`).
3. Stream the `(DEMUX_SEL, BYTE)` commands over `ui_in[7:0]`, `uio_in[6:5]`, and rising edges on `WR_STB` (`uio_in[4]`) — automated on real Tiny Tapeout RP2040/RP2350 demo boards by `tools/tt_upload.py`.
4. Set `ui_in` to the first byte to transmit (if needed), set `RE = 1`, and pulse `EXTIN[0]` (`uio_in[5]`) if the protocol waits on a start trigger.
5. Set `UO_SEL = 1` (`uio_in[7] = 1`) at completion to read received bytes directly from `uo_out[7:0]`.

## External hardware

For **I²C**, **1-Wire**, **PS/2**, or **SWD** (open-drain modes with `O5 = 0`), attach pull-up resistors (or enable internal RP2350/RP2040 pull-ups on the Tiny Tapeout demo board) to `uio[0]` (`O0`) and `uio[1]` (`DATA_OUT`).
