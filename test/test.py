# SPDX-FileCopyrightText: © 2026 Casuality5
# SPDX-License-Identifier: Apache-2.0

import json
from pathlib import Path
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, Timer

PROGRAMS = json.loads(
    (Path(__file__).resolve().parent / "generated_programs.json").read_text(encoding="utf-8")
)


def rev8(val: int) -> int:
    out = 0
    for i in range(8):
        if (val >> i) & 1:
            out |= 1 << (7 - i)
    return out


class BusHarness:
    """Drives uio_in modeling external pull-ups on open-drain pins uio[0] and uio[1]."""

    def __init__(self, dut):
        self.dut = dut
        self.re = 0
        self.wr_stb = 0
        self.sel = 0
        self.uo_sel = 0
        self.serial_in = 0
        self.ext_o0_low = 0
        self.ext_data_low = 0

    def get_uo(self) -> int:
        return int(self.dut.uo_out.value) if self.dut.uo_out.value.is_resolvable else 0

    def apply(self):
        oe = int(self.dut.uio_oe.value) if self.dut.uio_oe.value.is_resolvable else 0
        out = int(self.dut.uio_out.value) if self.dut.uio_out.value.is_resolvable else 0

        o0_bus = 0 if (self.ext_o0_low or ((oe & 1) and ((out & 1) == 0))) else 1
        data_bus = 0 if (self.ext_data_low or ((oe & 2) and (((out >> 1) & 1) == 0))) else 1

        val = (
            ((self.uo_sel & 1) << 7)
            | ((self.sel & 3) << 5)
            | ((self.wr_stb & 1) << 4)
            | ((self.re & 1) << 3)
            | ((self.serial_in & 1) << 2)
            | (data_bus << 1)
            | o0_bus
        )
        self.dut.uio_in.value = val
        return o0_bus, data_bus

    async def step(self, cycles=1):
        for _ in range(cycles):
            self.apply()
            await RisingEdge(self.dut.clk)
            await FallingEdge(self.dut.clk)
            self.apply()

    async def wait_until(self, pred, max_cycles=20000, msg="timeout"):
        for _ in range(max_cycles):
            if pred():
                return
            await self.step(1)
        raise AssertionError(f"Watchdog {msg} after {max_cycles} cycles")

    async def reset_and_load(self, prog_name: str):
        self.dut.ena.value = 1
        self.dut.ui_in.value = 0
        self.dut.rst_n.value = 0
        self.re = 0
        self.wr_stb = 0
        self.sel = 0
        self.uo_sel = 0
        self.serial_in = 0
        self.ext_o0_low = 0
        self.ext_data_low = 0
        await self.step(4)
        self.dut.rst_n.value = 1
        await self.step(1)

        for sel_val, byte_val in PROGRAMS[prog_name]["stream"]:
            self.sel = sel_val
            self.dut.ui_in.value = byte_val
            self.wr_stb = 1
            await self.step(1)
            self.wr_stb = 0
            await self.step(1)

        self.sel = 0
        self.dut.ui_in.value = 0
        await self.step(1)

    async def write_cmd(self, sel_val: int, byte_val: int):
        self.sel = sel_val
        self.dut.ui_in.value = byte_val
        self.wr_stb = 1
        await self.step(1)
        self.wr_stb = 0
        await self.step(1)

    async def read_shift_reg(self) -> int:
        self.uo_sel = 1
        self.apply()
        await Timer(4, unit="ns")
        val = self.get_uo()
        self.uo_sel = 0
        self.apply()
        await Timer(4, unit="ns")
        return val


@cocotb.test()
async def test_uart_tx(dut):
    cocotb.start_soon(Clock(dut.clk, 40, unit="ns").start())
    bus = BusHarness(dut)
    await bus.reset_and_load("uart_tx")
    bus.dut.ui_in.value = rev8(0xA3)
    bus.re = 1
    await bus.step(1)
    bus.serial_in = 1
    await bus.wait_until(lambda: bus.apply()[1] == 0, msg="UART TX start bit")
    bus.serial_in = 0

    await bus.step(128)
    start_b = bus.apply()[1]
    rx = 0
    for k in range(8):
        await bus.step(256)
        rx |= bus.apply()[1] << k
    await bus.step(256)
    stop_b = bus.apply()[1]
    assert start_b == 0 and rx == 0xA3 and stop_b == 1


@cocotb.test()
async def test_uart_rx(dut):
    cocotb.start_soon(Clock(dut.clk, 40, unit="ns").start())
    bus = BusHarness(dut)
    await bus.reset_and_load("uart_rx")
    bus.serial_in = 1
    bus.re = 1
    await bus.step(10)

    bus.serial_in = 0
    await bus.step(256)
    stim = 0xB4
    for k in range(8):
        bus.serial_in = (stim >> k) & 1
        await bus.step(256)
    bus.serial_in = 1

    await bus.wait_until(lambda: bus.apply()[0] == 0, msg="UART RX o0=0 DONE")
    sr = await bus.read_shift_reg()
    assert rev8(sr) == 0xB4


@cocotb.test()
async def test_i2c_master(dut):
    cocotb.start_soon(Clock(dut.clk, 40, unit="ns").start())
    bus = BusHarness(dut)
    await bus.reset_and_load("i2c_master")
    bus.dut.ui_in.value = 0xA0
    bus.re = 1
    await bus.step(1)
    bus.serial_in = 1

    await bus.wait_until(lambda: bus.apply()[1] == 0, msg="I2C START SDA=0")
    bus.serial_in = 0
    assert bus.apply()[0] == 1
    await bus.wait_until(lambda: bus.apply()[0] == 0, msg="I2C post-START SCL=0")

    addr_rx = 0
    for ibit in range(7, -1, -1):
        await bus.wait_until(lambda: bus.apply()[0] == 1, msg=f"I2C addr bit {ibit} SCL=1")
        addr_rx |= bus.apply()[1] << ibit
        await bus.wait_until(lambda: bus.apply()[0] == 0, msg=f"I2C addr bit {ibit} SCL=0")

    bus.ext_data_low = 1
    await bus.wait_until(lambda: bus.apply()[0] == 1, msg="I2C ACK1 SCL=1")
    await bus.wait_until(lambda: bus.apply()[0] == 0, msg="I2C ACK1 SCL=0")
    bus.ext_data_low = 0
    bus.dut.ui_in.value = 0x55

    data_rx = 0
    for ibit in range(7, -1, -1):
        await bus.wait_until(lambda: bus.apply()[0] == 1, msg=f"I2C data bit {ibit} SCL=1")
        data_rx |= bus.apply()[1] << ibit
        await bus.wait_until(lambda: bus.apply()[0] == 0, msg=f"I2C data bit {ibit} SCL=0")

    bus.ext_data_low = 1
    await bus.wait_until(lambda: bus.apply()[0] == 1, msg="I2C ACK2 SCL=1")
    await bus.wait_until(lambda: bus.apply()[0] == 0, msg="I2C ACK2 SCL=0")
    bus.ext_data_low = 0

    await bus.wait_until(lambda: bus.apply()[0] == 1, msg="I2C STOP pre-rise SCL=1")
    await bus.wait_until(lambda: bus.apply()[1] == 1, msg="I2C STOP SDA=1")
    assert addr_rx == 0xA0 and data_rx == 0x55 and bus.apply()[0] == 1


@cocotb.test()
async def test_onewire(dut):
    cocotb.start_soon(Clock(dut.clk, 40, unit="ns").start())
    bus = BusHarness(dut)
    await bus.reset_and_load("onewire")
    bus.dut.ui_in.value = rev8(0x6B)
    bus.re = 1
    await bus.step(1)
    bus.serial_in = 1

    ow_wr = 0
    for obit in range(8):
        await bus.wait_until(lambda: bus.apply()[1] == 0, msg=f"1-Wire wr bit {obit} start")
        bus.serial_in = 0
        await bus.step(10)
        ow_wr |= bus.apply()[1] << obit
        await bus.wait_until(lambda: bus.apply()[1] == 1, msg=f"1-Wire wr bit {obit} recovery")

    await bus.wait_until(lambda: bus.apply()[0] == 0, msg="1-Wire read phase o0=0")
    ow_slave_tx = 0x9C
    for obit in range(8):
        await bus.wait_until(lambda: bus.apply()[1] == 0, msg=f"1-Wire rd bit {obit} start")
        if ((ow_slave_tx >> obit) & 1) == 0:
            bus.ext_data_low = 1
            await bus.step(21)
            bus.ext_data_low = 0
        else:
            await bus.wait_until(lambda: bus.apply()[1] == 1, msg=f"1-Wire rd bit {obit} release")

    await bus.wait_until(lambda: bus.apply()[0] == 0, msg="1-Wire done o0=0")
    sr = await bus.read_shift_reg()
    assert ow_wr == 0x6B and rev8(sr) == 0x9C


@cocotb.test()
async def test_ps2(dut):
    cocotb.start_soon(Clock(dut.clk, 40, unit="ns").start())
    bus = BusHarness(dut)
    await bus.reset_and_load("ps2")
    bus.dut.ui_in.value = rev8(0x1C)
    bus.re = 1
    await bus.step(1)
    bus.serial_in = 1
    frame = 0
    for pbit in range(11):
        await bus.wait_until(lambda: bus.apply()[0] == 0, msg=f"PS2 bit {pbit} CLK=0")
        bus.serial_in = 0
        frame |= bus.apply()[1] << pbit
        if pbit < 10:
            await bus.wait_until(lambda: bus.apply()[0] == 1, msg=f"PS2 bit {pbit} CLK=1")
    assert (frame & 1) == 0 and ((frame >> 1) & 0xFF) == 0x1C and ((frame >> 9) & 1) == 0 and ((frame >> 10) & 1) == 1


@cocotb.test()
async def test_swd(dut):
    cocotb.start_soon(Clock(dut.clk, 40, unit="ns").start())
    bus = BusHarness(dut)
    await bus.reset_and_load("swd")
    bus.dut.ui_in.value = rev8(0xA5)
    bus.re = 1
    await bus.step(1)
    bus.serial_in = 1

    hdr = 0
    for wbit in range(8):
        await bus.wait_until(lambda: bus.apply()[0] == 1, msg=f"SWD hdr bit {wbit} SWCLK=1")
        bus.serial_in = 0
        hdr |= bus.apply()[1] << wbit
        await bus.wait_until(lambda: bus.apply()[0] == 0, msg=f"SWD hdr bit {wbit} SWCLK=0")
    await bus.wait_until(lambda: bus.apply()[0] == 1, msg="SWD turn SWCLK=1")
    await bus.wait_until(lambda: bus.apply()[0] == 0, msg="SWD turn SWCLK=0")

    ack_tx = 0b001
    for wbit in range(3):
        bus.ext_data_low = 1 if (((ack_tx >> wbit) & 1) == 0) else 0
        await bus.wait_until(lambda: bus.apply()[0] == 1, msg=f"SWD ack bit {wbit} SWCLK=1")
        await bus.wait_until(lambda: bus.apply()[0] == 0, msg=f"SWD ack bit {wbit} SWCLK=0")
    bus.ext_data_low = 0

    await bus.step(8)
    sr = await bus.read_shift_reg()
    ack_cap = ((sr & 1) << 2) | (sr & 2) | ((sr >> 2) & 1)
    assert hdr == 0xA5 and ack_cap == 0b001


@cocotb.test()
async def test_spi_master(dut):
    cocotb.start_soon(Clock(dut.clk, 40, unit="ns").start())
    bus = BusHarness(dut)
    await bus.reset_and_load("spi_master")
    bus.dut.ui_in.value = 0xD6
    bus.re = 1
    await bus.step(1)
    bus.serial_in = 1
    await bus.wait_until(lambda: (bus.get_uo() & 1) == 0, msg="SPI CS_n=0")
    bus.serial_in = 0

    slave_tx = 0x3C
    slave_rx = 0
    for sbit in range(7, -1, -1):
        bus.serial_in = (slave_tx >> sbit) & 1
        await bus.wait_until(lambda: bus.apply()[0] == 1, msg=f"SPI bit {sbit} SCLK=1")
        slave_rx |= bus.apply()[1] << sbit
        await bus.wait_until(lambda: bus.apply()[0] == 0, msg=f"SPI bit {sbit} SCLK=0")

    await bus.wait_until(lambda: (bus.get_uo() & 1) == 1, msg="SPI CS_n=1")
    await bus.step(1)
    master_rx = await bus.read_shift_reg()
    assert slave_rx == 0xD6 and master_rx == 0x3C


@cocotb.test()
async def test_jtag(dut):
    cocotb.start_soon(Clock(dut.clk, 40, unit="ns").start())
    bus = BusHarness(dut)
    await bus.reset_and_load("jtag")
    bus.dut.ui_in.value = 0xCA
    tap_state = 0
    tap_dr = 0x53
    bus.re = 1
    await bus.step(1)
    bus.serial_in = 1

    for jclk in range(14):
        await bus.wait_until(lambda: bus.apply()[0] == 1, msg=f"JTAG TCK=1 clk {jclk}")
        bus.serial_in = (tap_dr >> 7) & 1
        tms = bus.get_uo() & 1
        tdi = bus.apply()[1]
        if tap_state == 0:
            tap_state = 0 if tms else 1
        elif tap_state == 1:
            tap_state = 2 if tms else 1
        elif tap_state == 2:
            tap_state = 0 if tms else 3
        elif tap_state == 3:
            tap_state = 5 if tms else 4
        elif tap_state == 4:
            tap_dr = ((tap_dr << 1) | tdi) & 0xFF
            tap_state = 5 if tms else 4
        elif tap_state == 5:
            tap_state = 6 if tms else 4
        elif tap_state == 6:
            tap_state = 2 if tms else 1
        await bus.wait_until(lambda: bus.apply()[0] == 0, msg=f"JTAG TCK=0 clk {jclk}")
        bus.serial_in = (tap_dr >> 7) & 1

    await bus.wait_until(lambda: ((bus.get_uo() >> 1) & 1) == 1, msg="JTAG DONE o2=1")
    tdo = await bus.read_shift_reg()
    assert tap_state == 1 and tap_dr == 0xCA and tdo == 0x53


@cocotb.test()
async def test_addr_jump_and_write_protect(dut):
    cocotb.start_soon(Clock(dut.clk, 40, unit="ns").start())
    bus = BusHarness(dut)
    await bus.reset_and_load("spi_master")

    # Patch state 1 -> state 2 and Outputram[2] via sel=2'b00 without full erase:
    # Actually verify sel=2'b00 jumps both Stateram and Outputram and write-protect blocks Run-mode writes.
    bus.dut.ena.value = 1
    bus.dut.rst_n.value = 0
    bus.re = 0
    bus.wr_stb = 0
    bus.serial_in = 0
    await bus.step(4)
    bus.dut.rst_n.value = 1
    await bus.step(1)

    # Program state 0 (wait serial_in=1 -> 1), state 1 (load, wrong next=3), state 2 (o2=0 initially), state 3 (o1=1)
    for addr_q in (0, 64, 128, 192):
        await bus.write_cmd(0, addr_q)
        await bus.write_cmd(1, 0 if (addr_q & 64) == 0 else 1)
        await bus.write_cmd(1, 3)
        await bus.write_cmd(1, 2)
        await bus.write_cmd(1, 3)

    await bus.write_cmd(0, 0)
    await bus.write_cmd(2, 0xC9)  # state 0: baud=1, o0=1, out=1
    await bus.write_cmd(3, 0x00)
    await bus.write_cmd(2, 0xE0)  # state 1: baud=1, load, o0=0
    await bus.write_cmd(3, 0x00)
    await bus.write_cmd(2, 0xC0)  # state 2 (wrong o2=0)
    await bus.write_cmd(3, 0x00)
    await bus.write_cmd(2, 0xC1)  # state 3 (wrong o1=1)
    await bus.write_cmd(3, 0x01)

    # Patch Stateram[1] across all 4 quadrants to jump to state 2, and Outputram[2] to o2=1, o1=0
    for s_addr in (0x01, 0x41, 0x81, 0xC1):
        await bus.write_cmd(0, s_addr)
        await bus.write_cmd(1, 2)
    await bus.write_cmd(0, 2)
    await bus.write_cmd(2, 0xC1)
    await bus.write_cmd(3, 0x02)

    bus.sel = 0
    bus.dut.ui_in.value = 0x5A
    bus.re = 1
    await bus.step(1)
    bus.serial_in = 1
    await bus.step(4)
    assert (bus.get_uo() & 0x03) == 0b10
    assert await bus.read_shift_reg() == 0x5A

    # Run-mode write protect: toggling wr_stb while re=1 must not corrupt state 2 output
    bus.sel = 3
    bus.dut.ui_in.value = 0x00
    bus.wr_stb = 1
    await bus.step(3)
    bus.wr_stb = 0
    assert (bus.get_uo() & 0x03) == 0b10

    # Active-low reset clears RAMs back to 0
    bus.re = 0
    bus.dut.rst_n.value = 0
    await bus.step(2)
    bus.dut.rst_n.value = 1
    bus.re = 1
    await bus.step(1)
    assert (bus.get_uo() & 0x03) == 0b00
