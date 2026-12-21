"""
MicroPython RP2040 / RP2350 uploader for the Tiny Tapeout Demo Board.

Copy `tools/board_programs.py` and `tools/tt_upload.py` onto the Tiny Tapeout
demo board filesystem alongside `ttboard`, then run from REPL:

    import tt_upload
    tt = tt_upload.init_board()
    tt_upload.run_protocol(tt, "uart_tx", tx_byte=tt_upload.rev8(0xA3), clk_hz=2_457_600)

Running `python3 tools/tt_upload.py --verify` on a host PC executes a
bit-level dry-run against a mock DemoBoard to validate the pin handshake.
"""

try:
    from machine import Pin  # type: ignore
except ImportError:
    Pin = None

from board_programs import PROGRAMS

# uio pin bit masks (ASIC side)
BIT_O0 = 0        # uio[0]: Open-drain / clock output (board pull-up)
BIT_DATA_OUT = 1  # uio[1]: Open-drain / data out (board pull-up)
BIT_DATA_IN = 2   # uio[2]: Serial RX / MISO / TDO
BIT_RE = 3        # uio[3]: 0 = Program Mode, 1 = Run Mode
BIT_WR_STB = 4    # uio[4]: Rising edge latches ui_in[7:0] into Demux target
BIT_EXT0 = 5      # uio[5]: DEMUX_SEL[0] (RE=0) / EXTIN[0] (RE=1)
BIT_EXT1 = 6      # uio[6]: DEMUX_SEL[1] (RE=0) / EXTIN[1] (RE=1)
BIT_UO_SEL = 7    # uio[7]: 0 = {O8..O1}, 1 = SHIFT_REG[7:0]

DEFAULT_PROJECT = "tt_um_casuality5_pfsm_emulator"


def rev8(val):
    out = 0
    for i in range(8):
        if (val >> i) & 1:
            out |= 1 << (7 - i)
    return out


def _pack_uio(uo_sel=0, extin=0, wr_stb=0, re=0, data_in=1):
    return (
        ((uo_sel & 1) << BIT_UO_SEL)
        | ((extin & 3) << BIT_EXT0)
        | ((wr_stb & 1) << BIT_WR_STB)
        | ((re & 1) << BIT_RE)
        | ((data_in & 1) << BIT_DATA_IN)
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


def upload_stream(tt, stream, external_data_in=True):
    """Load compiled (demux_sel, byte) commands into PFSM over physical pins."""
    tt.clock_project_stop()

    # Pico drives uio[7:3] always; drives uio[2] (DATA_IN) only if external sensor isn't attached.
    # Leave uio[1:0] (O0, DATA_OUT) as inputs with PULL_UP for open-drain ASIC outputs.
    oe_mask = 0xF8 if external_data_in else 0xFC
    tt.uio_oe_pico.value = oe_mask

    tt.ui_in.value = 0
    tt.uio_in.value = _pack_uio(re=0, wr_stb=0, data_in=1)
    tt.reset_project(True)
    tt.clock_project_once()
    tt.clock_project_once()
    tt.reset_project(False)
    tt.clock_project_once()

    for sel, byte_val in stream:
        tt.ui_in.value = byte_val & 0xFF
        tt.uio_in.value = _pack_uio(extin=sel, wr_stb=1, re=0, data_in=1)
        tt.clock_project_once()
        tt.uio_in.value = _pack_uio(extin=sel, wr_stb=0, re=0, data_in=1)
        tt.clock_project_once()

    tt.ui_in.value = 0
    tt.uio_in.value = _pack_uio(extin=0, wr_stb=0, re=0, data_in=1)
    tt.clock_project_once()


def run_protocol(
    tt,
    name,
    tx_byte=0x00,
    clk_hz=2_457_600,
    trigger=True,
    external_data_in=True,
):
    """Upload a named protocol from board_programs.py and start running it on silicon."""
    if name not in PROGRAMS:
        raise ValueError("Unknown protocol: " + name)

    upload_stream(tt, PROGRAMS[name], external_data_in=external_data_in)
    tt.ui_in.value = tx_byte & 0xFF
    if trigger:
        tt.uio_in.value = _pack_uio(extin=1, re=1, data_in=1)
        tt.clock_project_once()
    tt.uio_in.value = _pack_uio(extin=0, re=1, data_in=1)
    tt.clock_project_PWM(clk_hz)


def read_shift_reg(tt, extin=0, re=1, data_in=1):
    """Switch UO_SEL=1 on uio[7] to read captured SHIFT_REG[7:0] from uo_out."""
    tt.uio_in.value = _pack_uio(uo_sel=1, extin=extin, re=re, data_in=data_in)
    val = int(tt.uo_out.value)
    tt.uio_in.value = _pack_uio(uo_sel=0, extin=extin, re=re, data_in=data_in)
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
            sel = (self.uio_in.value >> BIT_EXT0) & 3
            if not re and wr:
                self.writes.append((sel, self.ui_in.value))
            elif re and (sel & 1):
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
        assert ((mock.uio_in.value >> BIT_EXT0) & 1) == 0
        assert mock.triggered == do_trig
        assert mock.pwm_hz == 1_000_000
    print(f"Dry-run OK: verified upload handshakes for {len(PROGRAMS)} protocols")


if __name__ == "__main__":
    _host_dry_run()
