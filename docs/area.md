# Area

Cell counts from Yosys 0.33 at N = 8, without the fault logic. iCE40 is the named
target, with DSP mapping off. Copied from
[`results/area_summary.md`](../results/area_summary.md):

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
