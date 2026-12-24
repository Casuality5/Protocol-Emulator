"""
MicroPython RP2040 / RP2350 uploader for the Tiny Tapeout Demo Board.

Copy `tools/board_programs.py` and `tools/tt_upload.py` onto the Tiny Tapeout
demo board filesystem alongside `ttboard`, then run from REPL:

    import tt_upload
    tt = tt_upload.init_board()
    tt_upload.run_protocol(tt, "uart_tx", tx_byte=tt_upload.rev8(0xA3), clk_hz=2_457_600)

Running `python3 tools/tt_upload.py` on a host PC executes a bit-level
dry-run against a mock DemoBoard to validate the pin handshake.
"""

try:
    from machine import Pin  # type: ignore
except ImportError:
    Pin = None

from board_programs import PROGRAMS

# uio pin bit masks (ASIC side)
BIT_O0 = 0          # uio[0]: Open-drain clock / control output (o0)
BIT_SERIAL_OUT = 1  # uio[1]: Open-drain bidirectional serial (serial_out / serial_bus_in)
BIT_SERIAL_IN = 2   # uio[2]: Dedicated RX / MISO / TDO / start trigger (serial_in)
BIT_RE = 3          # uio[3]: read_enable (0 = Program Mode, 1 = Run Mode)
BIT_WR_STB = 4      # uio[4]: wr_stb (writes on posedge clk when read_enable = 0)
BIT_SEL0 = 5        # uio[5]: sel[0] (00=addr, 01=Stateram, 10=out_lo, 11=Outputram)
BIT_SEL1 = 6        # uio[6]: sel[1]
BIT_UO_SEL = 7      # uio[7]: uo_sel (0 = {6'b0, o2, o1}, 1 = parallel_out[7:0])

DEFAULT_PROJECT = "tt_um_casuality5_pfsm_emulator"


def rev8(val):
    out = 0
    for i in range(8):
        if (val >> i) & 1:
            out |= 1 << (7 - i)
    return out


def _pack_uio(uo_sel=0, sel=0, wr_stb=0, re=0, serial_in=0):
    return (
        ((uo_sel & 1) << BIT_UO_SEL)
        | ((sel & 3) << BIT_SEL0)
        | ((wr_stb & 1) << BIT_WR_STB)
        | ((re & 1) << BIT_RE)
        | ((serial_in & 1) << BIT_SERIAL_IN)
    )


def init_board(project_name=DEFAULT_PROJECT):
    from ttboard.demoboard import DemoBoard  # type: ignore
    from ttboard.mode import RPMode  # type: ignore

    tt = DemoBoard.get()
    tt.mode = RPMode.ASIC_RP_CONTROL
    getattr(tt.shuttle, project_name).enable()

    if Pin is not None and hasattr(tt, "pins"):
        tt.pins.uio0.pull = Pin.PULL_UP
        tt.pins.uio1.pull = Pin.PULL_UP
    return tt


def upload_stream(tt, stream, external_serial_in=True):
    """Load compiled (sel, byte) commands into Emulator over physical pins."""
    tt.clock_project_stop()

    # Pico drives uio[7:3] always; drives uio[2] (serial_in) when triggering/driving RX internally.
    # Leave uio[1:0] (serial_out, o0) as inputs with PULL_UP for open-drain ASIC outputs.
    oe_mask = 0xF8 if external_serial_in else 0xFC
    tt.uio_oe_pico.value = oe_mask

    tt.ui_in.value = 0
    tt.uio_in.value = _pack_uio(re=0, wr_stb=0, serial_in=0)
    tt.reset_project(True)
    tt.clock_project_once()
    tt.clock_project_once()
    tt.reset_project(False)
    tt.clock_project_once()

    for sel_val, byte_val in stream:
        tt.ui_in.value = byte_val & 0xFF
        tt.uio_in.value = _pack_uio(sel=sel_val, wr_stb=1, re=0, serial_in=0)
        tt.clock_project_once()
        tt.uio_in.value = _pack_uio(sel=sel_val, wr_stb=0, re=0, serial_in=0)
        tt.clock_project_once()

    tt.ui_in.value = 0
    tt.uio_in.value = _pack_uio(sel=0, wr_stb=0, re=0, serial_in=0)
    tt.clock_project_once()


def run_protocol(
    tt,
    name,
    tx_byte=0x00,
    clk_hz=2_457_600,
    trigger=True,
    external_serial_in=True,
):
    """Upload a named protocol from board_programs.py and start running it on silicon."""
    if name not in PROGRAMS:
        raise ValueError("Unknown protocol: " + name)

    upload_stream(tt, PROGRAMS[name], external_serial_in=external_serial_in)
    tt.ui_in.value = tx_byte & 0xFF
    if trigger:
        tt.uio_in.value = _pack_uio(re=1, serial_in=1)
        tt.clock_project_once()
    tt.uio_in.value = _pack_uio(re=1, serial_in=0)
    tt.clock_project_PWM(clk_hz)


def read_shift_reg(tt, re=1, serial_in=0):
    """Switch uo_sel=1 on uio[7] to read captured Shiftreg parallel_out[7:0] from uo_out."""
    tt.uio_in.value = _pack_uio(uo_sel=1, re=re, serial_in=serial_in)
    val = int(tt.uo_out.value)
    tt.uio_in.value = _pack_uio(uo_sel=0, re=re, serial_in=serial_in)
    return val


def _host_dry_run():
    class _Reg:
        def __init__(self):
            self.value = 0

    class _MockBoard:
        def __init__(self):
            self.ui_in = _Reg()
            self.uio_in = _Reg()
            self.uo_out = _Reg()
            self.uio_oe_pico = _Reg()
            self.clocks = 0
            self.pwm_hz = 0
            self.resets = []
            self.writes = []
            self.triggered = False

        def reset_project(self, state):
            self.resets.append(bool(state))

        def clock_project_stop(self):
            self.pwm_hz = 0

        def clock_project_once(self):
            self.clocks += 1
            re = (self.uio_in.value >> BIT_RE) & 1
            wr = (self.uio_in.value >> BIT_WR_STB) & 1
            sel_val = (self.uio_in.value >> BIT_SEL0) & 3
            sin = (self.uio_in.value >> BIT_SERIAL_IN) & 1
            if not re and wr:
                self.writes.append((sel_val, self.ui_in.value))
            elif re and sin:
                self.triggered = True

        def clock_project_PWM(self, hz):
            self.pwm_hz = hz

    for proto_name, expected in PROGRAMS.items():
        mock = _MockBoard()
        do_trig = proto_name != "uart_rx"
        run_protocol(mock, proto_name, tx_byte=0xA3, clk_hz=1_000_000, trigger=do_trig)
        assert tuple(mock.writes) == expected, f"Stream mismatch for {proto_name}"
        assert mock.resets == [True, False]
        assert mock.uio_oe_pico.value == 0xF8
        assert (mock.uio_in.value >> BIT_RE) & 1 == 1
        assert ((mock.uio_in.value >> BIT_SERIAL_IN) & 1) == 0
        assert mock.triggered == do_trig
        assert mock.pwm_hz == 1_000_000
    print(f"Dry-run OK: verified upload handshakes for {len(PROGRAMS)} protocols")


if __name__ == "__main__":
    _host_dry_run()
