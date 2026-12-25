# Risk-switched MAC study

A small multiply-accumulate (MAC) unit in Verilog, tested in simulation only.
It computes `result = a[0]*b[0] + ... + a[N-1]*b[N-1]` with signed 8-bit numbers.
It can protect a run by computing each product twice and comparing.

The question: when the risk level rises in the middle of a run, what should the
unit do with the products it has not checked?

## Who wrote this

All code in this folder (Verilog, scripts, synthesis files) and this README were
written and debugged by an AI assistant (Claude). The repository owner is to review
and analyse them. **analysis: pending**

## State

| Part | State |
|---|---|
| Five builds (never, always, rules A, B, C) | built, tested in simulation |
| Fault campaign, N=4 | run, results in `results/fault_summary.md` |
| Area with Yosys | cell counts after synthesis, in `results/area_summary.md`; no place-and-route |
| Power, timing, real hardware, neural network stage | not done |

## Run it

Needs Icarus Verilog 12 inside WSL Ubuntu. In this folder:

    powershell -ExecutionPolicy Bypass -File run_all.ps1

Exit code 0 means everything passed. It takes well under a minute on the
PC it was developed on. It rewrites `results/fault_summary.md`; other output goes to
`build/`.

`synth_area.ps1` is separate. It needs Yosys in WSL Ubuntu (run with 0.33) and
rewrites `results/area_summary.md`. Without Yosys it says so and exits with 1.

## Files

| File | What it is |
|---|---|
| `mac_tr.v` | the design |
| `tb_mac_basic.v` | function, timing, reset, one transient and stuck-at faults (`MODE` 0 and 1) |
| `tb_mac_faults.v` | more fault cases (`MODE` 0 and 1) |
| `tb_mac_modes.v` | when each of the five builds switches protection on |
| `tb_mac_campaign.v` | exhaustive fault campaign, writes CSV and tables |
| `mac_harness.vh` | signals and helper tasks shared by `tb_mac_basic.v` and `tb_mac_faults.v` |
| `run_all.ps1` | compiles with `-g2005 -Wall` (a warning counts as a failure), runs all checks, writes the summary |
| `synth.ys`, `synth_area.ps1` | area measurement with Yosys |
| `results/fault_summary.md`, `results/area_summary.md` | generated results, to be kept in the repository |
| `LICENSE` | MIT licence |
| `.gitignore` | keeps `build/` out of version control |
| `.gitattributes` | keeps LF line endings |

## The five builds

| `MODE` | Build | What happens when `risk` is seen at product k (k = 0, 1, ...) | Multiply cycles of that run |
|---|---|---|---|
| 0 | never protected | nothing | N |
| 1 | always protected | every product is always checked | 2N |
| 2 | rule A | check from product k on | 2N - k |
| 3 | rule B | k = 0: check this run. k > 0: finish unchecked, check the next run | 2N if k = 0, else N |
| 4 | rule C | k = 0: check this run. k > 0: clear the sum and restart, checked | 2N if k = 0, else k + 1 + 2N |

A run also takes one clock edge to accept `start` and one `DONE` cycle. Without
risk, rules A, B and C take N cycles, except rule B's run after a remembered
risk, which takes 2N. Rule B remembers a risk only when it is seen in an
unprotected run. The `+ 1` of rule C is the cycle in which risk is seen; its
product is not used.

Choice made for rule B at k = 0: nothing has been added unchecked yet, so the
run is protected at once (2N cycles).

`MODE` defaults to 2. Any value outside 0 to 4 stops the simulation with an
error; this check does not exist after synthesis.

States: `IDLE -> MUL1 -> (MUL2 if the product is checked) -> ... -> DONE -> IDLE`.

Signals:

- `start` begins a run. It is ignored while `busy` is high (`busy` includes the
  `DONE` cycle).
- `risk` is **looked at only in `MUL1`**. Once a run is protected it stays
  protected until it ends.
- `idx` asks the source for operand pair number `idx`. `a` and `b` must follow
  `idx` **in the same clock cycle** (combinational read). A registered source
  that delivers the pair one cycle late is not supported. `a` and `b` must stay
  stable until `idx` changes, and the pair for the last `idx` until `done`.
  Rule C asks for the pairs a second time.
- `done` is high for one cycle. `result`, `err` and `checked` are then valid and
  stay until the next accepted `start` (or a reset).
- `err` means a comparison failed. The run still finishes and keeps the first
  product: detection only, no correction.
- `checked` means every product in the sum was compared. It does not mean the
  result is correct.
- `rst` is synchronous. It also makes rule B forget a remembered risk.

## Tests

- `tb_mac_basic.v`: `MODE` 0 and 1 with N = 8 and 1, `MODE` 1 also with N = 5.
  Signed extremes, zeros, 200 seeded random runs back to back, `start` while
  busy, reset at every point of a run, cycle counts, one transient (detected by
  `MODE` 1, silent in `MODE` 0; the result is wrong in both), stuck-at faults
  (missed by `MODE` 1).
- `tb_mac_faults.v`: the transient in every cycle, every product bit, the same
  transient twice, a flipped sum register, a wrong operand, a flipped stored
  first product (detected, result still wrong), an operand that changes between
  the two multiplications (detected in the tested case).
- `tb_mac_modes.v`: all five builds with N = 1, 5 and 8. Risk rising at every
  product (one cycle, two cycles, held), over back-to-back runs; risk only with
  `start` or in `DONE`; reset after rule B has remembered a risk; reset during a
  run; `start` while busy.
- `tb_mac_campaign.v`: see below. It also checks itself: the transient counts
  must equal the numbers that follow from the rules, and stuck-at and sum faults
  must never be detected.

## Fault campaign

N = 4, 4 seeded operand sets, 149112 trials. One trial is two back-to-back runs
on the same operands with one fault. Risk rises at product 0, 1, 2, 3 or never,
and then stays high through run 2. Run 2 is therefore protected under rule B by
its own risk too: the campaign does **not** test rule B's memory
(`tb_mac_modes.v` does).

| Fault | Meaning |
|---|---|
| transient | one multiplier output bit flipped for one cycle |
| double_transient | the same bit flipped in two consecutive cycles |
| stuck_at | a multiplier output bit stuck at 0 or 1 for both runs |
| sum_flip | one bit of the sum register flipped once |
| operand_flip | one bit of a stored operand flipped, from one cycle until that run ends |

Faults are tried in every bit and in every multiply cycle of both runs, with two
exceptions: stuck_at is present the whole time, and double_transient never
starts in the last cycle of a run, because it needs two cycles of that run.
Outcomes: detected (`err`, result wrong or right), silent (wrong,
no `err`), masked (right, no `err`), discarded (rule C's restart cleared its
effect). Latency is the number of multiply cycles from the first damaged cycle
until `err` is high, for detected trials only.

Every percentage is a share of that build's own trials for that case. The
denominator differs from build to build (longer runs give more trials), so equal
percentages do not mean equal counts.

### Single transient: silent share, by the product at which risk rises

| Build | product 0 | product 1 | product 2 | product 3 | never |
|---|---|---|---|---|---|
| never | 100.0% | 100.0% | 100.0% | 100.0% | 100.0% |
| always | 0.0% | 0.0% | 0.0% | 0.0% | 0.0% |
| rule A | 0.0% | 6.7% | 14.3% | 23.1% | 100.0% |
| rule B | 0.0% | 33.3% | 33.3% | 33.3% | 100.0% |
| rule C | 0.0% | 0.0% | 0.0% | 0.0% | 100.0% |

### Multiply cycles of two back-to-back runs without a fault

Risk rises in run 1 and stays high through run 2:

| Build | product 0 | product 1 | product 2 | product 3 | never |
|---|---|---|---|---|---|
| never | 8 | 8 | 8 | 8 | 8 |
| always | 16 | 16 | 16 | 16 | 16 |
| rule A | 16 | 15 | 14 | 13 | 8 |
| rule B | 16 | 12 | 12 | 12 | 8 |
| rule C | 16 | 18 | 19 | 20 | 8 |

Risk is high for one cycle of run 1 only:

| Build | product 0 | product 1 | product 2 | product 3 | never |
|---|---|---|---|---|---|
| never | 8 | 8 | 8 | 8 | 8 |
| always | 16 | 16 | 16 | 16 | 16 |
| rule A | 12 | 11 | 10 | 9 | 8 |
| rule B | 12 | 12 | 12 | 12 | 8 |
| rule C | 12 | 14 | 15 | 16 | 8 |

The trade-off when risk rises at product 1 to 3 and stays high (the case the
campaign measures), in cycles over two back-to-back runs: rule A takes 13 to 15 and leaves 6.7% to 23.1% of
single transients silent. Rule B takes 12 and leaves 33.3% silent. Rule C takes
18 to 20 over two back-to-back runs, more than always protected (16), and leaves
none silent.

Half of the detected single transients still give a wrong result: the fault is
flagged, not corrected. Counts, pooled numbers, the other fault kinds and
latency are in [`results/fault_summary.md`](results/fault_summary.md).

The full list of trials is `build/fault_campaign.csv` (not kept in version
control; `run_all.ps1` recreates it).

## Area

Cell counts from Yosys 0.33 at N = 8, without the fault logic. iCE40 is the named
target, with DSP mapping off. Copied from
[`results/area_summary.md`](results/area_summary.md):

| Build | Generic cells | Flip-flops | iCE40 cells | iCE40 LUT4 |
|---|---|---|---|---|
| never | 730 | 24 | 304 | 264 |
| always | 695 | 42 | 296 | 224 |
| rule A | 748 | 44 | 378 | 285 |
| rule B | 759 | 45 | 368 | 275 |
| rule C | 952 | 44 | 366 | 274 |

These counts do **not** give a cost of protection. The never-protected build
comes out with more logic cells than the always-protected one, and rule C stands
out in the generic flow but not on iCE40. Small differences are not meaningful:
totals moved when the synthesis script was changed (a one-off manual observation,
not reproduced by the script).
The reason for the larger differences has not been investigated. The flip-flop
count is the steadier figure.

## Limits

- `risk` is assumed to be given and correct. A pulse outside `MUL1` (with
  `start`, during `MUL2`, in `DONE`) is not seen.
- Permanent faults are missed: the same multiplier repeats the error.
- Only the multiplication is checked. The comparator, state machine, index, sum
  register, `risk` input and the protection flags are not protected.
- The same transient in both multiplications of one product is silent.
- A flipped bit in the sum register is silent (unless rule C discards it).
- A wrong operand that is the same in both multiplications is silent.
- A flipped bit in the stored first product is detected, but the damaged value is
  added.
- Faults are simulated bit changes, not real physics. One fault per trial.
- The campaign covers N = 4 and 4 operand sets. Masking depends on the data.
- In the campaign risk stays high once it has risen. One-cycle pulses are tested
  for timing only, not with faults.
- The storage that holds the N operand pairs belongs to the source, outside the
  design. It must be left out of, or stated with, any area figure.
- The campaign does not test rule B's memory of a risk.
- Area is a cell count after synthesis only: no place-and-route, no simulation of
  the synthesised netlist, no timing or power figure.
- Much of the behaviour can be predicted by hand; the simulation checks it.

## Not claimed as new

Repeating a computation to detect faults, and switching protection at run time,
are existing work. This is a study exercise.

## Related work (not read by the owner)

Not read, except arXiv 2408.05810, which the AI assistant read only in part.
The repository owner has not read it.

- FORTALESA, arXiv 2503.04426
- Hybrid Modular Redundancy, arXiv 2303.08706
- Safe-NEureka, arXiv 2602.04803
- ProWAFT, arXiv 2607.01602
- RedMulE-FT, arXiv 2504.14399
- Papadopoulos, Giannoula et al., arXiv 2408.05810 (read in part by the assistant)

## Name

A search for `risk-switched-mac` on GitHub, PyPI, npm, DNS and the web on
24 December 2026 found no match. This is a search, not legal clearance.

## Licence

MIT, see [`LICENSE`](LICENSE). The licence covers this repository's own files;
the related work listed above is not included.
