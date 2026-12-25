#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Draw docs/figures/waveform_*.svg from the simulation's VCD file.

Reads build/waveforms.vcd (written by tb_mac_waveforms.v through run_all), so
every edge and value in the pictures comes from the simulator.
Standard library only. Run:  python3 tools/waveforms.py
Written with an AI assistant.
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
STATES = ["IDLE", "MUL1", "MUL2", "DONE"]
LABEL_WIDTH, CYCLE_WIDTH, ROW_HEIGHT = 120, 40, 30
PERIOD = 10000   # one clock cycle in VCD time units (10 ns in ps)


def read_vcd(path):
    """Return {signal name: (width, [(time, value), ...])}. value None = unknown."""
    ids, changes, scope, time = {}, {}, [], 0
    with open(path, encoding="ascii") as handle:
        lines = handle.read().split("\n")
    for line in lines:
        words = line.split()
        if not words:
            continue
        if words[0] == "$scope":
            scope.append(words[2])
        elif words[0] == "$upscope":
            scope.pop()
        elif words[0] == "$var":   # $var type width id name [range] $end
            ids[".".join(scope[1:] + [words[4]])] = (int(words[2]), words[3])
            changes.setdefault(words[3], [])
        elif line[0] == "#":
            time = int(line[1:])
        elif line[0] in "01xz":
            changes[line[1:]].append((time, int(line[0]) if line[0] in "01" else None))
        elif line[0] == "b":
            bits, key = words[0][1:], words[1]
            changes[key].append((time, int(bits, 2) if set(bits) <= set("01") else None))
    return {name: (width, changes[key]) for name, (width, key) in ids.items()}


def segments(points, start, end):
    """Cut a change list into (from, to, value) pieces inside [start, end]."""
    value, since, pieces = None, start, []
    for time, new in points:
        if time <= start:
            value = new
        elif time < end and new != value:
            pieces.append((since, time, value))
            value, since = new, time
    pieces.append((since, end, value))
    return pieces


def x_of(time, start):
    return LABEL_WIDTH + (time - start) * CYCLE_WIDTH / PERIOD


def draw_bit(pieces, start, top, colour):
    path, previous = [], None
    for begin, end, value in pieces:
        y = top + (4 if value else 22)
        path.append(f"M{x_of(begin, start):g} {y}" if previous is None
                    else f"L{x_of(begin, start):g} {y}")
        path.append(f"L{x_of(end, start):g} {y}")
        previous = value
    return [f'<path d="{" ".join(path)}" fill="none" stroke="{colour}" stroke-width="2"/>']


def draw_bus(pieces, start, top, text):
    parts = []
    for begin, end, value in pieces:
        left, right = x_of(begin, start), x_of(end, start)
        parts.append(f'<path d="M{left:g} {top + 13} L{left + 3:g} {top + 4} '
                     f'L{right - 3:g} {top + 4} L{right:g} {top + 13} '
                     f'L{right - 3:g} {top + 22} L{left + 3:g} {top + 22} Z" '
                     f'fill="#f4f4f4" stroke="#555"/>')
        if right - left >= 16:
            parts.append(f'<text x="{(left + right) / 2:g}" y="{top + 17}" '
                         f'text-anchor="middle" font-size="10">{text(value)}</text>')
    return parts


def as_number(width, signed):
    def text(value):
        if value is None:
            return "x"
        if signed and value >= 1 << (width - 1):
            value -= 1 << width
        return str(value)
    return text


def figure(signals, unit, rows, start, end, title, filename):
    width = int(x_of(end, start)) + 15
    height = 58 + len(rows) * ROW_HEIGHT
    svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" '
           f'viewBox="0 0 {width} {height}" font-family="sans-serif">',
           f'<rect width="{width}" height="{height}" fill="#ffffff"/>',
           f'<text x="10" y="20" font-size="14" font-weight="bold">{title}</text>']

    # A thin line and a number at every rising clock edge.
    number = 0
    for time, value in signals[f"{unit}.dut.clk"][1]:
        if value == 1 and start <= time < end:
            x = x_of(time, start)
            number += 1
            svg.append(f'<line x1="{x:g}" y1="42" x2="{x:g}" y2="{height - 6}" stroke="#dddddd"/>')
            svg.append(f'<text x="{x:g}" y="38" text-anchor="middle" font-size="9" '
                       f'fill="#777">{number}</text>')

    for row, (label, name, kind) in enumerate(rows):
        top = 46 + row * ROW_HEIGHT
        bits, points = signals[f"{unit}.{name}"]
        pieces = segments(points, start, end)
        svg.append(f'<text x="10" y="{top + 17}" font-size="12">{label}</text>')
        if kind == "bit":
            colour = "#d62728" if label in ("risk", "err") else "#1f4e79"
            svg += draw_bit(pieces, start, top, colour)
        elif kind == "state":
            svg += draw_bus(pieces, start, top,
                            lambda v: "x" if v is None else STATES[v])
        elif kind == "mask":
            svg += draw_bus(pieces, start, top,
                            lambda v: "-" if not v else f"bit {v.bit_length() - 1}")
        else:
            svg += draw_bus(pieces, start, top, as_number(bits, kind == "signed"))
    svg.append("</svg>")

    folder = os.path.join(ROOT, "docs", "figures")
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, filename), "w", encoding="utf-8", newline="\n") as handle:
        handle.write("\n".join(svg) + "\n")
    print(f"docs/figures/{filename} written")


def window(signals, units):
    """From one cycle before the first start to one cycle after the last done."""
    first = min(next(t for t, v in signals[f"{u}.start"][1] if v == 1) for u in units)
    last = max(max(t for t, v in signals[f"{u}.done"][1] if v == 1) for u in units)
    return first - PERIOD, last + 2 * PERIOD


def main():
    path = os.path.join(ROOT, "build", "waveforms.vcd")
    if not os.path.exists(path):
        print("build/waveforms.vcd is missing: run run_all first.")
        return 1
    signals = read_vcd(path)

    rows = [("clk", "dut.clk", "bit"), ("start", "start", "bit"), ("risk", "risk", "bit"),
            ("state", "dut.state", "state"), ("idx (pair)", "idx", "number"),
            ("product", "dut.product", "signed"), ("result (sum)", "result", "signed"),
            ("done", "done", "bit"), ("checked", "checked", "bit"), ("err", "err", "bit")]
    # The three rule figures share one time axis, so they can be compared.
    start, end = window(signals, ["rule_a", "rule_b", "rule_c"])
    for unit, title, filename in [
            ("rule_a", "Rule A: check from this product on", "waveform_rule_a.svg"),
            ("rule_b", "Rule B: finish unchecked, check the next run", "waveform_rule_b.svg"),
            ("rule_c", "Rule C: clear the sum and restart, checked", "waveform_rule_c.svg")]:
        figure(signals, unit, rows, start, end, title, filename)

    rows = [("clk", "dut.clk", "bit"), ("start", "start", "bit"),
            ("state", "dut.state", "state"), ("idx (pair)", "idx", "number"),
            ("injected fault", "dut.fi_flip", "mask"),
            ("product", "dut.product", "signed"), ("first (stored)", "dut.first", "signed"),
            ("result (sum)", "result", "signed"), ("done", "done", "bit"),
            ("err", "err", "bit")]
    start, end = window(signals, ["transient"])
    figure(signals, "transient", rows, start, end,
           "One transient fault in a protected run", "waveform_transient.svg")
    return 0


if __name__ == "__main__":
    sys.exit(main())
