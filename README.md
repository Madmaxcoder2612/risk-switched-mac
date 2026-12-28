# Risk-switched MAC: when should protection start?

[![CI](https://github.com/Madmaxcoder2612/risk-switched-mac/actions/workflows/ci.yml/badge.svg)](https://github.com/Madmaxcoder2612/risk-switched-mac/actions/workflows/ci.yml)
[![Verilog-2005](https://img.shields.io/badge/Verilog-2005-blue)](mac_tr.v)
[![License: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)
[![Status: complete (simulation study)](https://img.shields.io/badge/status-complete%20%28simulation%20study%29-brightgreen)](#limitations)

A small multiply-accumulate (MAC) unit in Verilog that can protect a run by computing each product twice and comparing the two. It computes `result = a[0]*b[0] + ... + a[N-1]*b[N-1]` with signed 8-bit numbers.

The question: **when the risk level rises in the middle of a run, what should the unit do with the products it has not checked?** Three rules are compared with two baselines, never protected and always protected.

> **Simulation only. Not certified.** Nothing here has run on real hardware or been reviewed by a safety engineer. Faults are simulated bit changes. This is a study exercise, not a safety product, and it is not claimed as new.

## Contents

- [The idea](#the-idea)
- [Results at a glance](#results-at-a-glance)
- [Waveforms](#waveforms)
- [Quick start](#quick-start)
- [How it works](#how-it-works)
- [Repository layout](#repository-layout)
- [Limitations](#limitations)
- [Next steps](#next-steps)
- [AI use](#ai-use)
- [License](#license)

## The idea

Each product is computed once (unchecked) or twice and compared (checked). A `risk` input, looked at in state `MUL1`, decides which.

```mermaid
flowchart LR
    I["IDLE"] -- start --> M1["MUL1<br/>multiply, look at risk"]
    M1 -- "checked" --> M2["MUL2<br/>multiply again, compare"]
    M2 -- "next pair" --> M1
    M1 -- "unchecked: next pair<br/>rule C, risk rose: clear sum, restart" --> M1
    M1 -- "last pair, unchecked" --> D["DONE"]
    M2 -- "last pair" --> D
    D --> I
```

| Build (`MODE`) | When risk rises in the middle of a run |
|---|---|
| never protected (0) | nothing happens |
| always protected (1) | every product is checked anyway |
| rule A (2) | check from this product on |
| rule B (3) | finish unchecked, check the next run |
| rule C (4) | clear the sum and start the run again, checked |

Risk seen at the very first product protects the whole run in rules A, B and C. Details: [design notes](docs/design.md).

## Results at a glance

Risk rises at product 1, 2 or 3 of 4 and stays high. Cycles are for **two back-to-back runs**, so that rule B's cost in the next run is counted.

| Build | Multiply cycles, two runs | Silent single transients | Flip-flops (N = 8) |
|---|---|---|---|
| never protected | 8 | 100% | 24 |
| always protected | 16 | 0% | 42 |
| rule A | 13 to 15 | 6.7% to 23.1% | 44 |
| rule B | 12 | 33.3% | 45 |
| rule C | 18 to 20 | 0% | 44 |

*Silent* means the result is wrong and no error is reported.

![Silent transients and cycles for each build when risk rises at product 1, 2 or 3](docs/figures/tradeoff.svg)

- When risk stays high, rule C leaves no single transient silent here, but takes more cycles than always being protected.
- When risk stays high, rule B is the fastest of the three rules and leaves the most silent.
- With a risk pulse of one cycle the order changes: rule A takes 9 to 11 cycles, rule B 12 and rule C 14 to 16. Then A is the fastest, and C no longer exceeds always protected (16) ([cycle tables](docs/testing.md)).
- With such a pulse at product 1, 2 or 3, rule B leaves every single transient in the run with the risk (run 1) silent and none in the next run. Rules A and C leave every one in the next run silent, because that run had no risk. In the run with the risk, rule A leaves 14.3% to 60.0% silent and rule C none ([fault summary](results/fault_summary.md)). These shares are per run; the table above counts both runs together.
- **Detection is not correction:** half of the detected single transients still give a wrong result.
- The percentages of different builds have different denominators, because longer runs give more trials.

Fault campaign: N = 4, 4 seeded operand sets, 259920 trials (149112 with risk held or never, 110808 with a one-cycle pulse). For pulses, only single transients are tabulated; the other fault kinds are in the CSV that `run_all` creates. All tables: [fault summary](results/fault_summary.md), [tests and campaign](docs/testing.md), [area](docs/area.md). The area counts do **not** give a cost of protection; see the area notes.

## Waveforms

Drawn by [tools/waveforms.py](tools/waveforms.py) from the simulator's own VCD file (N = 4, pairs 3x2, 4x2, 5x2, 6x2, sum 36). The numbers along the top count rising clock edges. In the three rule figures, `risk` rises at product 2 of the first run and stays high; they share one time axis. Run 2 starts at the same moment in all three, so rules A and B wait in `IDLE` for rule C. That gap is only the testbench and is not part of their cost.

![Waveform of rule A](docs/figures/waveform_rule_a.svg)

*Rule A: the first two products are added unchecked, then every product is computed twice. `checked` stays low for that run.*

![Waveform of rule B](docs/figures/waveform_rule_b.svg)

*Rule B: the first run finishes unchecked and fast, and the second run is checked. Here `risk` is still high in run 2; that rule B also remembers a short pulse is tested in `tb_mac_modes.v` and in the fault campaign.*

![Waveform of rule C](docs/figures/waveform_rule_c.svg)

*Rule C: when `risk` rises, the sum goes back to 0 and the run starts again with every product checked, so this run takes longest.*

![Waveform of a transient fault](docs/figures/waveform_transient.svg)

*One bit of one product is flipped (8 becomes 24). The second computation disagrees and `err` goes high, but the stored wrong value is still added: the result is 52 instead of 36. `product` reads 8, 24, 8 within one pair because the testbench switches the fault on and off at the falling clock edge.*

To look at the signals yourself, run the checks and open the file in [GTKWave](https://gtkwave.sourceforge.net/):

```bash
gtkwave build/waveforms.vcd
```

### The same runs in GTKWave

These are screenshots from GTKWave, taken by the repository owner from `build/waveforms.vcd` and cropped. The drawn figures above are annotated versions of the same simulation. In GTKWave, `result` is shown in hexadecimal (`00024` = 36) and `idx` in binary, and the red at the start is the undefined value before reset. In run 1 rule A takes 6 multiply cycles, rule B 4 and rule C 11; run 2 takes 8 in all three. The PNG files are manual captures, so CI does not regenerate or check them.

![GTKWave screenshot of rule A](docs/figures/gtkwave_rule_a.png)

*Rule A in GTKWave: run 1 takes 6 multiply cycles and ends with `checked` low; run 2 is checked.*

<br>

![GTKWave screenshot of rule B](docs/figures/gtkwave_rule_b.png)

*Rule B in GTKWave: run 1 finishes unchecked after 4 multiply cycles; run 2 takes 8 and is checked.*

<br>

![GTKWave screenshot of rule C](docs/figures/gtkwave_rule_c.png)

*Rule C in GTKWave: `idx` and `result` go back to 0 when the run restarts, so run 1 takes 11 multiply cycles.*

## Quick start

```bash
git clone https://github.com/Madmaxcoder2612/risk-switched-mac.git
cd risk-switched-mac
```

**Linux** (needs Icarus Verilog and Python 3; CI uses Ubuntu 24.04 with Icarus 12):

```bash
sudo apt-get install iverilog
python3 run_all.py
```

**Windows** (needs Icarus Verilog inside WSL Ubuntu):

```powershell
powershell -ExecutionPolicy Bypass -File run_all.ps1
```

Both run the same checks and end with:

```text
ALL PASS (13/13)
```

They rewrite `results/fault_summary.md`; other output goes to `build/`. To redraw the figures from the results and the waveforms:

```bash
python3 tools/figures.py
python3 tools/waveforms.py
```

Optional area count on Windows, with Yosys in WSL (run with 0.33):

```powershell
powershell -ExecutionPolicy Bypass -File synth_area.ps1
```

## How it works

| File | Role |
|---|---|
| [mac_tr.v](mac_tr.v) | The design, five builds chosen with `MODE` |
| [tb_mac_basic.v](tb_mac_basic.v) | Function, timing, reset, one transient and stuck-at faults (`MODE` 0 and 1) |
| [tb_mac_faults.v](tb_mac_faults.v) | More fault cases (`MODE` 0 and 1) |
| [tb_mac_modes.v](tb_mac_modes.v) | When each of the five builds switches protection on |
| [tb_mac_campaign.v](tb_mac_campaign.v) | Fault campaign over all five builds, writes a CSV and the tables |
| [tb_mac_waveforms.v](tb_mac_waveforms.v) | Short runs of rules A, B, C and one transient, dumps the VCD |
| [mac_harness.vh](mac_harness.vh) | Signals and helper tasks shared by two testbenches |
| [run_all.py](run_all.py), [run_all.ps1](run_all.ps1) | Compile with `-g2005 -Wall` (a warning fails), run all checks, write the summary |
| [tools/figures.py](tools/figures.py) | Draws the figure from the fault summary |
| [tools/waveforms.py](tools/waveforms.py) | Draws the waveform figures from the VCD |
| [docs/figures/](docs/figures) `gtkwave_rule_*.png` | GTKWave screenshots, captured by hand |
| [synth.ys](synth.ys), [synth_area.ps1](synth_area.ps1) | Area count with Yosys, writes the area summary |

GitHub Actions runs `run_all.py`, `tools/figures.py` and `tools/waveforms.py` on every push to `main` and on pull requests, and fails if the committed fault summary or figures are out of date. It does not run Yosys.

## Repository layout

```text
.
├── mac_tr.v               The design
├── tb_mac_*.v             Five testbenches
├── mac_harness.vh         Shared testbench code
├── run_all.py, .ps1       Run all checks (Linux, Windows)
├── synth.ys, synth_area.ps1   Area count with Yosys
├── tools/                 Figure scripts
├── results/               Generated fault and area summaries
├── docs/                  Design, tests, area, related work
│   └── figures/           Generated SVG figures, GTKWave screenshots
└── .github/workflows/     CI
```

## Limitations

- **Simulation only.** No real hardware, no place-and-route, no simulation of the synthesised netlist, no timing or power figure.
- **`risk` is assumed to be given and correct.** A pulse outside `MUL1` (with `start`, during `MUL2`, in `DONE`) is not seen.
- **Permanent faults are missed:** the same multiplier repeats the error.
- **Only the multiplication is checked.** The comparator, state machine, index, sum register, `risk` input and the protection flags are not protected.
- The same transient in both multiplications of one product is silent.
- A flipped bit in the sum register is silent (unless rule C discards it).
- A wrong operand that is the same in both multiplications is silent.
- A flipped bit in the stored first product is detected, but the damaged value is added.
- **Narrow campaign:** N = 4, 4 operand sets, one fault per trial, masking depends on the data. Risk either stays high once it has risen or is one pulse of one cycle in run 1; other shapes are not in the campaign.
- The storage that holds the N operand pairs belongs to the source, outside the design and outside the area counts.
- **The area counts give no cost of protection** ([why](docs/area.md)).
- Much of the behaviour can be predicted by hand; the simulation checks it.

Repeating a computation to detect faults, and switching protection at run time, are existing work. See [related work](docs/related-work.md).

## Next steps

Ideas, none of them built:

1. Simulate the synthesised netlist.
2. Find out why the area counts do not follow the amount of protection.
3. Repeat the campaign for other values of N.

## AI use

Topic direction (context-aware, risk-based hardware protection) by Abhishek Vijay Potekar. The code,
tests and documentation were written by an AI assistant, which also helped shape the design.

## License

[MIT](LICENSE). It covers this repository's own files, not the related work.
