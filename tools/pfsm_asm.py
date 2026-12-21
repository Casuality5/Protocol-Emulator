#!/usr/bin/env python3
"""
PFSM Assembler & Tiny Tapeout Bitstream Compiler
Compiles human-readable .pfsm state tables into:
  - Byte stream commands for ui_in[7:0] + DEMUX_SEL[1:0] programming
  - Raw STATERAM (128 x 6) and OUTPUTRAM (64 x 16) images
  - test/generated_programs.json (for cocotb)
  - test/generated_programs.vh   (for Verilog testbenches)
  - tools/board_programs.py      (for MicroPython RP2040/RP2350 upload)
"""

import argparse
import json
import os
import re
from pathlib import Path

BAUD_MAP = {"256": 0, "16": 1, "4": 2, "1": 3}
COND_MAP = {
    "CARRY": 0,
    "EXT0": 1,
    "EXT1": 2,
    "DATAIN": 3,
    "DATAOUT": 4,
    "O0": 5,
    "MSB": 6,
    "ZERO": 7,
}


def assemble_file(path: Path):
    text = path.read_text(encoding="utf-8")
    stateram = [0] * 128
    outputram = [0] * 64
    used_states = []

    for lineno, raw_line in enumerate(text.splitlines(), 1):
        line = raw_line.split("#", 1)[0].strip()
        if not line:
            continue

        if "->" not in line:
            raise ValueError(f"{path}:{lineno}: missing '->' transition")
        lhs, rhs = [part.strip() for part in line.split("->", 1)]

        m_state = re.match(r"^state\s+(\d+)\s*:\s*(.*)$", lhs)
        if not m_state:
            raise ValueError(f"{path}:{lineno}: expected 'state <N>: ...'")
        sid = int(m_state.group(1))
        if not (0 <= sid < 64):
            raise ValueError(f"{path}:{lineno}: state id {sid} out of range 0..63")
        if sid in used_states:
            raise ValueError(f"{path}:{lineno}: duplicate definition for state {sid}")
        used_states.append(sid)

        opts_str = m_state.group(2).strip()
        tokens = opts_str.split() if opts_str else []

        baud = 3
        load = 0
        shift = 0
        o11 = 0
        o10 = 0
        o9 = 0
        pp = 0
        o4 = 0
        o3 = 0
        o2 = 0
        o1 = 0
        o0 = 0

        for tok in tokens:
            if tok.startswith("baud="):
                val = tok.split("=", 1)[1]
                if val not in BAUD_MAP:
                    raise ValueError(f"{path}:{lineno}: bad baud={val}")
                baud = BAUD_MAP[val]
            elif tok == "load":
                load = 1
            elif tok == "shift":
                shift = 1
            elif tok == "o9":
                o9 = 1
            elif tok == "pp":
                pp = 1
            elif tok == "o4":
                o4 = 1
            elif tok == "o3":
                o3 = 1
            elif tok == "o2":
                o2 = 1
            elif tok == "o1":
                o1 = 1
            elif tok.startswith("o0="):
                o0 = int(tok.split("=", 1)[1]) & 1
            elif tok.startswith("out="):
                val = tok.split("=", 1)[1]
                if val == "0":
                    o10, o11 = 0, 0
                elif val == "1":
                    o10, o11 = 0, 1
                elif val == "sr":
                    o10, o11 = 1, 0
                else:
                    raise ValueError(f"{path}:{lineno}: bad out={val}")
            else:
                raise ValueError(f"{path}:{lineno}: unknown token '{tok}'")

        m_cond = re.match(r"^cond\(\s*([A-Za-z0-9_]+)\s*,\s*(\d+)\s*,\s*(\d+)\s*\)$", rhs)
        if m_cond:
            cname = m_cond.group(1).upper()
            if cname not in COND_MAP:
                raise ValueError(f"{path}:{lineno}: unknown cond '{cname}'")
            cond = COND_MAP[cname]
            n0 = int(m_cond.group(2))
            n1 = int(m_cond.group(3))
        elif re.match(r"^\d+$", rhs):
            cond = COND_MAP["ZERO"]
            n0 = int(rhs)
            n1 = n0
        else:
            raise ValueError(f"{path}:{lineno}: bad transition '{rhs}'")

        if not (0 <= n0 < 64 and 0 <= n1 < 64):
            raise ValueError(f"{path}:{lineno}: next state out of range 0..63")

        out_word = (
            (baud << 14)
            | (load << 13)
            | (shift << 12)
            | (o11 << 11)
            | (o10 << 10)
            | (o9 << 9)
            | (cond << 6)
            | (pp << 5)
            | (o4 << 4)
            | (o3 << 3)
            | (o2 << 2)
            | (o1 << 1)
            | o0
        )
        outputram[sid] = out_word
        stateram[sid] = n0
        stateram[64 + sid] = n1

    # Emit exact DEMUX stream commands: list of (demux_sel, byte)
    # 0 = SET_ADDR, 1 = WR_STATE(+1), 2 = WR_OUT_LO, 3 = WR_OUT_HI(+1)
    max_state = max(used_states) if used_states else 0
    stream = []

    # Load OUTPUTRAM 0..max_state
    stream.append((0, 0))
    for s in range(max_state + 1):
        w = outputram[s]
        stream.append((2, w & 0xFF))
        stream.append((3, (w >> 8) & 0xFF))

    # Load STATERAM cond=0 (0..max_state)
    stream.append((0, 0))
    for s in range(max_state + 1):
        stream.append((1, stateram[s] & 0x3F))

    # Load STATERAM cond=1 (64..64+max_state)
    stream.append((0, 64))
    for s in range(max_state + 1):
        stream.append((1, stateram[64 + s] & 0x3F))

    return {
        "name": path.stem,
        "states": len(used_states),
        "max_state": max_state,
        "stateram": stateram,
        "outputram": outputram,
        "stream": stream,
    }


def write_verilog_header(programs, out_vh: Path):
    max_len = max(len(p["stream"]) for p in programs)
    lines = [
        "// Auto-generated by tools/pfsm_asm.py - DO NOT EDIT BY HAND",
        f"localparam integer NUM_PROGS = {len(programs)};",
        f"localparam integer MAX_STREAM_LEN = {max_len};",
    ]
    for idx, p in enumerate(programs):
        uname = p["name"].upper()
        lines.append(f"localparam integer PROG_{uname} = {idx};")
        lines.append(f"localparam integer LEN_{uname}  = {len(p['stream'])};")

    lines.append(f"reg [9:0] prog_streams [0:{len(programs)-1}][0:{max_len-1}];")
    lines.append(f"integer prog_lengths [0:{len(programs)-1}];")
    lines.append("task init_compiled_programs;")
    lines.append("    integer pi, wi;")
    lines.append("begin")
    lines.append(f"    for (pi = 0; pi < {len(programs)}; pi = pi + 1)")
    lines.append(f"        for (wi = 0; wi < {max_len}; wi = wi + 1)")
    lines.append("            prog_streams[pi][wi] = 10'd0;")
    for idx, p in enumerate(programs):
        lines.append(f"    prog_lengths[{idx}] = {len(p['stream'])}; // {p['name']} ({len(p['stream'])} demux writes)")
        for wi, (sel, val) in enumerate(p["stream"]):
            packed = (sel << 8) | val
            lines.append(f"    prog_streams[{idx}][{wi}] = 10'h{packed:03X};")
    lines.append("end")
    lines.append("endtask")
    out_vh.write_text("\n".join(lines) + "\n", encoding="utf-8")


def write_board_python(programs, out_py: Path):
    lines = [
        "# Auto-generated by tools/pfsm_asm.py - copy to RP2040/RP2350 flash",
        "PROGRAMS = {",
    ]
    for p in programs:
        pairs = ", ".join(f"({s}, 0x{v:02X})" for s, v in p["stream"])
        lines.append(f"    {p['name']!r}: ({pairs}),")
    lines.append("}")
    out_py.write_text("\n".join(lines) + "\n", encoding="utf-8")


def main():
    root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(description="Compile .pfsm protocol programs")
    parser.add_argument(
        "files",
        nargs="*",
        help="Optional .pfsm files (default: all files in examples/)",
    )
    parser.add_argument(
        "--out-dir",
        default=str(root / "test"),
        help="Output directory for generated_programs.json and generated_programs.vh",
    )
    args = parser.parse_args()

    if args.files:
        inputs = [Path(f) for f in args.files]
    else:
        inputs = sorted((root / "examples").glob("*.pfsm"))

    if not inputs:
        raise SystemExit("No .pfsm input files found")

    programs = [assemble_file(p) for p in inputs]
    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)

    json_path = out_dir / "generated_programs.json"
    json_path.write_text(
        json.dumps(
            {p["name"]: {"stream": p["stream"], "states": p["states"]} for p in programs},
            indent=2,
        )
        + "\n",
        encoding="utf-8",
    )

    vh_path = out_dir / "generated_programs.vh"
    write_verilog_header(programs, vh_path)

    py_path = Path(__file__).resolve().parent / "board_programs.py"
    write_board_python(programs, py_path)

    for p in programs:
        print(
            f"Compiled {p['name']:14s}: {p['states']:2d} states -> "
            f"{len(p['stream']):3d} demux bytes"
        )
    print(f"Wrote {json_path}, {vh_path}, and {py_path}")


if __name__ == "__main__":
    main()
