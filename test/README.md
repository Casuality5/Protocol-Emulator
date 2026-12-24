# Verification Suite (`tt_um_casuality5_pfsm_emulator`)

All tests program the chip purely over its external Tiny Tapeout pins (`ui_in[7:0]`, `uio_in[7:0]`, `rst_n`, `clk`) and verify protocol outputs on `uo_out[7:0]` and open-drain `uio_out`/`uio_oe[1:0]`.

## Test Coverage (`9` Checks)

1. **`test_uart_tx`** — 8N1 UART TX (`0xA3`), verifying start bit, 8 data bits at 256 clocks/bit, and stop bit.
2. **`test_uart_rx`** — 8N1 UART RX (`0xB4`), half-bit start verification, and readback via `uo_sel = 1` (`uo_out`).
3. **`test_i2c_master`** — I²C Master open-drain `START -> Addr (0xA0) -> Slave ACK -> Data (0x55) -> Slave ACK -> STOP`.
4. **`test_onewire`** — 1-Wire single-wire open-drain Write (`0x6B`) followed by Read (`0x9C`) on `uio[1]`.
5. **`test_ps2`** — PS/2 11-bit open-drain frame (`Start=0, Data=0x1C, Odd Parity=0, Stop=1`).
6. **`test_swd`** — SWD half-duplex 8-bit header (`0xA5`), 1-clock turnaround, and 3-bit slave ACK (`001`).
7. **`test_spi_master`** — Full-duplex SPI Mode 0 (`MOSI = 0xD6`, `MISO = 0x3C`, `CS_n` on `uo[0]`).
8. **`test_jtag`** — JTAG Master walking IEEE 1149.1 TAP (`TMS` on `uo[0]`, `TDI = 0xCA`, `TDO = 0x53`, `DONE` on `uo[1]`).
9. **`test_addr_jump_and_write_protect`** — Verifies `sel = 2'b00` in-place patching of both `Stateram` and `Outputram`, Run-mode write protection (`read_enable = 1`), and active-low reset clear.

## Running Locally

```sh
# 1. Regenerate protocol streams from examples/*.pfsm
python3 ../tools/pfsm_asm.py

# 2. Fast pin-level simulation using Verilator (no cocotb/iverilog needed)
make sim_verilator

# 3. Cocotb RTL simulation (requires cocotb + iverilog)
make -B

# 4. Post-synthesis Gate-Level simulation (requires gate_level_netlist.v + PDK)
make -B GATES=yes
```
