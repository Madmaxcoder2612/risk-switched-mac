# Design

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

## States

`IDLE -> MUL1 -> (MUL2 if the product is checked) -> ... -> DONE -> IDLE`.

## Signals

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
