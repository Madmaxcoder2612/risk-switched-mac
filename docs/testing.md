# Tests and fault campaign

## Testbenches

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
- `tb_mac_waveforms.v`: short runs of rules A, B, C and one transient with N = 4,
  checked and dumped to `build/waveforms.vcd` for the README figures.
- `tb_mac_campaign.v`: see below. It also checks itself: the transient counts
  must equal the numbers that follow from the rules (for pulse trials, in each
  run separately), and stuck-at and sum faults must never be detected.

## Fault campaign

N = 4, 4 seeded operand sets, 259920 trials: 149112 with risk held or never and
110808 with a one-cycle pulse. One trial is two back-to-back runs on the same
operands with one fault. Risk rises at product 0, 1, 2, 3 or never. Once it
rises, it either stays high through run 2, or is high for one cycle of run 1
only (a pulse). With risk held, rule B's run 2 is protected by its own risk too, so
within this campaign only the pulse trials test rule B's memory
(`tb_mac_modes.v` tests it too).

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

### Single transient: silent share, by the product at which risk rises (risk stays high)

| Build | product 0 | product 1 | product 2 | product 3 | never |
|---|---|---|---|---|---|
| never | 100.0% | 100.0% | 100.0% | 100.0% | 100.0% |
| always | 0.0% | 0.0% | 0.0% | 0.0% | 0.0% |
| rule A | 0.0% | 6.7% | 14.3% | 23.1% | 100.0% |
| rule B | 0.0% | 33.3% | 33.3% | 33.3% | 100.0% |
| rule C | 0.0% | 0.0% | 0.0% | 0.0% | 100.0% |

### Single transient with a one-cycle risk pulse: silent share, by the run that has the fault

The pulse is in run 1 only, so run 2 has no risk.

| Build | run with the fault | product 0 | product 1 | product 2 | product 3 |
|---|---|---|---|---|---|
| never | 1 | 100.0% | 100.0% | 100.0% | 100.0% |
| never | 2 | 100.0% | 100.0% | 100.0% | 100.0% |
| always | 1 | 0.0% | 0.0% | 0.0% | 0.0% |
| always | 2 | 0.0% | 0.0% | 0.0% | 0.0% |
| rule A | 1 | 0.0% | 14.3% | 33.3% | 60.0% |
| rule A | 2 | 100.0% | 100.0% | 100.0% | 100.0% |
| rule B | 1 | 0.0% | 100.0% | 100.0% | 100.0% |
| rule B | 2 | 100.0% | 0.0% | 0.0% | 0.0% |
| rule C | 1 | 0.0% | 0.0% | 0.0% | 0.0% |
| rule C | 2 | 100.0% | 100.0% | 100.0% | 100.0% |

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

The trade-off when risk rises at product 1 to 3 and stays high (the case in
the README table), in cycles over two back-to-back runs: rule A takes 13 to 15
and leaves 6.7% to 23.1% of single transients silent. Rule B takes 12 and leaves
33.3% silent. Rule C takes 18 to 20, more than always protected (16), and leaves
none silent.

Half of the detected single transients still give a wrong result: the fault is
flagged, not corrected. Counts, pooled numbers, the other fault kinds and
latency are in [`results/fault_summary.md`](../results/fault_summary.md). There,
the other fault kinds, the pooled numbers and the latency tables cover held or
never risk only.

The full list of trials is `build/fault_campaign.csv` (not kept in version
control; `run_all.ps1` and `run_all.py` recreate it).
