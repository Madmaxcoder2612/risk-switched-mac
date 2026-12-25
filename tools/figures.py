#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Draw docs/figures/tradeoff.svg from the measured results.

Reads results/fault_summary.md (written by run_all), so the figure cannot
contain a number that was not measured. Standard library only.
Run:  python3 tools/figures.py
Written with an AI assistant.
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUILDS = ["never", "always", "rule A", "rule B", "rule C"]
LABELS = ["never protected", "always protected", "rule A", "rule B", "rule C"]
COLOURS = ["#b0b0b0", "#404040", "#1f77b4", "#ff7f0e", "#2ca02c"]
PRODUCTS = [1, 2, 3]   # risk rises in the middle of a run


def table_after(text, heading):
    """Return {build: [cell, ...]} for the first table after the heading."""
    rows = {}
    for line in text[text.index(heading):].splitlines():
        cells = [cell.strip() for cell in line.strip("|").split("|")]
        if line.startswith("|") and cells[0] in BUILDS:
            rows[cells[0]] = cells[1:]
        if len(rows) == len(BUILDS):
            return rows
    raise ValueError(f"table not found after: {heading}")


def panel(left, title, values, top):
    """One bar chart. values[build][i] belongs to PRODUCTS[i]."""
    base, height = 300, 220
    parts = [f'<text x="{left + 195}" y="50" text-anchor="middle" font-size="14">{title}</text>',
             f'<line x1="{left + 20}" y1="{base}" x2="{left + 380}" y2="{base}" stroke="#000"/>']
    for i, product in enumerate(PRODUCTS):
        start = left + 30 + i * 120
        for b, build in enumerate(BUILDS):
            value = values[build][i]
            h = height * value / top
            x = start + b * 20
            parts.append(f'<rect x="{x}" y="{base - h:.1f}" width="18" height="{h:.1f}" '
                         f'fill="{COLOURS[b]}"/>')
            parts.append(f'<text x="{x + 9}" y="{base - h - 4:.1f}" text-anchor="middle" '
                         f'font-size="9">{value:g}</text>')
        parts.append(f'<text x="{start + 49}" y="{base + 18}" text-anchor="middle" '
                     f'font-size="12">product {product}</text>')
    return parts


def main():
    with open(os.path.join(ROOT, "results", "fault_summary.md"), encoding="utf-8") as handle:
        text = handle.read()
    silent_rows = table_after(text, "## Silent share of a single transient")
    cycle_rows = table_after(text, "Risk rises in run 1 and stays high")
    # silent cell: "64/960 (6.7%)"    cycle cell: "7 + 8* = 15"
    silent = {b: [float(re.search(r"\(([\d.]+)%\)", silent_rows[b][p]).group(1))
                  for p in PRODUCTS] for b in BUILDS}
    cycles = {b: [int(cycle_rows[b][p].split("=")[1]) for p in PRODUCTS] for b in BUILDS}

    svg = ['<svg xmlns="http://www.w3.org/2000/svg" width="820" height="380" '
           'viewBox="0 0 820 380" font-family="sans-serif">',
           '<rect width="820" height="380" fill="#ffffff"/>',
           '<text x="410" y="22" text-anchor="middle" font-size="15" font-weight="bold">'
           'Risk rises in the middle of a run and stays high (N = 4, simulation)</text>']
    svg += panel(0, "Silent single transients (%), lower is better", silent, 100)
    svg += panel(410, "Multiply cycles for two runs, lower is faster", cycles, 20)
    for i, label in enumerate(LABELS):
        x = 90 + i * 140
        svg.append(f'<rect x="{x}" y="345" width="12" height="12" fill="{COLOURS[i]}"/>')
        svg.append(f'<text x="{x + 18}" y="355" font-size="12">{label}</text>')
    svg.append("</svg>")

    folder = os.path.join(ROOT, "docs", "figures")
    os.makedirs(folder, exist_ok=True)
    with open(os.path.join(folder, "tradeoff.svg"), "w", encoding="utf-8", newline="\n") as handle:
        handle.write("\n".join(svg) + "\n")
    print("docs/figures/tradeoff.svg written")
    return 0


if __name__ == "__main__":
    sys.exit(main())
