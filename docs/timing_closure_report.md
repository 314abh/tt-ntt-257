# NTT-257 timing closure: from 40 MHz to 65.8 MHz

Date: 2026-12-16. Design: N = 64 negacyclic NTT / inverse NTT / polynomial
multiply over Z_257, Tiny Tapeout 2x2 tile, IHP sg13cmos5l, LibreLane 3.1.0rc1
(Docker image `ghcr.io/librelane/librelane:3.1.0rc1`, OpenROAD and OpenSTA inside).

## 1. Result

| Design (branch, commit) | Clock | Setup slack, slow / typ / fast (ns) | Hold slack, worst (ns) | Cells / utilization | Signoff |
|---|---|---|---|---|---|
| NTT only, fallback (`dev`, `19709fa`) | 25 ns, 40 MHz | +3.11 / – / – | +0.069 | 74.9k µm² / 59.1% | pass [N] |
| NTT + polymul (`feat/50mhz-polymul`, `dbe44ee`) | 25 ns, 40 MHz | +2.737 / +10.033 / +10.766 | +0.208 | 115.2k µm² / 90.9% | pass [A] |
| same, first try at 50 MHz | 20 ns | **−1.695** / +6.057 / +8.602 | +0.017 | 112.6k µm² / 88.9% | **fail** [A] |
| Phase 1 (`feat/fast-clock`, `d6cd4e1`) | 20 ns, 50 MHz | +3.178 / +7.351 / +8.158 | +0.184 | 114.5k µm² / 90.4% | pass [A] |
| Phase 2 (`feat/fast-clock`) | 15.2 ns, 65.8 MHz | +0.155 / +5.522 / +6.239 | +0.102 | 112.8k µm² / 89.0% | pass [A] |

Every "pass" means LibreLane's full signoff: setup and hold at all three
corners with no violations, routing DRC 0, Magic DRC 0, LVS 0, antenna 0,
max-slew 0 and max-capacitance 0 (the 40 MHz polymul run had 2 max-slew
warnings, which LibreLane does not count as errors).
Tiny Tapeout allows at most 66.5 MHz (15.04 ns), so 15.2 ns (65.8 MHz) is the
target used.

Phase 1 and phase 2 change no function, pin, protocol or latency: the same
cocotb tests, formal proofs and exhaustive basis tests pass before and after
(section 8).

**Where each number comes from.** [A] archived in this repo under
`docs/timing/signoff/` (LibreLane `metrics.csv`, STA summary, worst paths and
the exact `config.json`). [S] read from a run's metrics during this session,
run folder since overwritten. [N] read from the run's metrics the day before
(2026-12-15), recorded in the session notes and the `19709fa` commit message.
[Q] the quick timing check of section 4.3 (an estimate, not signoff).

## 2. Background

**Corners.** LibreLane checks three corners for this PDK:
`nom_slow_1p08V_125C` (slow transistors, 1.08 V, 125 °C),
`nom_typ_1p20V_25C` (1.20 V, 25 °C) and `nom_fast_1p32V_m40C` (1.32 V,
−40 °C). "nom" is nominal wire RC; there are no separate RC corners. Setup is
limited by the slow corner (gates there are about 1.6x slower than typical),
hold by the fast corner.

**Constraints.** The Tiny Tapeout base SDC (via `src/ntt257.sdc`): clock
uncertainty 0.25 ns (applied to both setup and hold), 5 ns input and output
delays, timing derates 0.95 / 1.05. `src/ntt257.sdc` adds one exception: a
setup false path from falling-edge launches to rising-edge captures (latch
write data that is never read in the same cycle; justified in the file and
checked by an assertion in every simulation).

**Architecture.** Six R2SDF stages (spans 32, 16, 8, 4, 2, 1). Each stage
has one butterfly, a delay line (latch ring for spans >= 8, flip-flop shift
register below) and a 9-bit output register `y`. Datapath registers run on
`gclk` (the clock gated by "sample accepted"); control registers ran on the
free-running clock. Twiddles are `c * 2^j` with a small `c` from a table.
Polymul adds a 64-word latch product buffer and a general mod-257 multiplier.

## 3. The first 50 MHz attempts and why they failed

### 3.1 Three attempts at 20 ns

| | 1st (Dec 15): fallback + twiddle control registered one sample ahead | 2nd (Dec 15): + polymul | 3rd (Dec 16): + one direction flag register per stage |
|---|---|---|---|
| Setup, slow corner | −1.692 ns, 41 endpoints [S] | −2.348 ns, 54 endpoints [S] | −1.695 ns, 45 endpoints, TNS −25.226 ns [A] |
| Setup, typical / fast | +6.173 / +8.566 [S] | +5.700 / +8.573 [S] | +6.057 / +8.602 [A] |
| Hold, slow / typ / fast | +0.436 / +0.189 / +0.034 [S] | +0.478 / +0.227 / +0.077 [S] | +0.382 / +0.146 / +0.017 [A] |
| Cells / utilization | 76.4k µm² / 60.3% [S] | 113.0k µm² / 89.2% [S] | 112.6k µm² / 88.9% [A] |
| Worst path starts at | the single direction flag (`inv`) | the same flag | stage 4's own flag copy |

Only the slow corner failed in all three; the run logs list
`nom_slow_1p08V_125C` as the only corner with setup violations.

The 1st attempt's worst path [S]: the clock reaches the `inv` flip-flop at
0.68 ns; its output passes one hold-delay cell (0.62 ns) and eight `buf_1`
fanout buffers, reaching 4.68 ns before any arithmetic, because one register
drove the direction multiplexers of all six stages. The 3rd attempt gave each
stage its own copy (`ntt_dup_ff`, a library flip-flop so synthesis cannot
merge the copies); the slack did not improve (−1.695 ns), which showed the
fanout was not the main problem.

### 3.2 All 45 failing paths of the 3rd attempt

The 3rd attempt's run folder had been overwritten, so it was rebuilt from
commit `dbe44ee` with its exact settings (`CLOCK_PERIOD` 20,
`PL_RESIZER_HOLD_SLACK_MARGIN` 0.1) in a separate worktree. The rebuild is
identical: setup WNS −1.6945823002245204 ns, 45 endpoints, 112,636 µm²,
utilization 0.889104. OpenSTA on the routed netlist and SPEF (`scripts/sta.sh`)
gives the same WNS, TNS (−25.226 ns) and count. The full table is in
`docs/timing/signoff/polymul_50mhz_failed/failing_paths.txt`.

Start flip-flops (only four):

| Start | What it is | Failing paths |
|---|---|---|
| `g_st[4].u_inv.u_ff` | stage 4 direction flag | 17 |
| `g_st[0].u_stage.ptr[1]` | bit 1 of the sample counter `n` (named after stage 0's port), the stage 0 latch ring's read address | 13 |
| `g_st[5].u_inv.u_ff` | stage 5 direction flag | 9 |
| `g_st[3].u_inv.u_ff` | stage 3 direction flag | 6 |

End flip-flops (9-bit datapath registers):

| Stage (span, delay line) | output `y` | delay-line input | Total |
|---|---|---|---|
| 0 (32, latches) | 7 bits | 6 bits of `wdata` (latch write data) | 13 |
| 1 (16, latches) | – | – | 0 |
| 2 (8, latches) | – | – | 0 |
| 3 (4, shift register) | 3 bits | 3 bits of `sr[0..8]` (newest word) | 6 |
| 4 (2, shift register) | 8 bits | all 9 bits of `sr[0..8]` | 17 |
| 5 (1, one register) | 8 bits | 1 bit of `d` | 9 |

Worst path, `g_st[4].u_inv.u_ff` to `g_st[4].u_stage.u_dly.g_sr.sr[2]`:

| Part | ns |
|---|---|
| clock arrival at the start flip-flop | 0.67 |
| 3 hold-delay cells | 2.00 |
| 4 fanout buffers | 1.36 |
| butterfly logic: inverse subtract, twiddle multiply (5x9-bit product, mod-257 fold, shift by 2^j, second fold, negate), forward subtract, multiplexers | about 18.1 |
| arrival | 22.14 |
| required: 20 + 0.90 (capture clock) − 0.25 (uncertainty) − 0.20 (setup) | 20.45 |

Over the 45 paths there are 70 hold-delay cells, 1.04 ns per path on
average, and 1.77 ns of fanout buffers per path on average. As an accounting
check only (not a fix: removing them breaks hold or drive): without the hold
cells 1 path would still fail (by 0.045 ns), without the fanout buffers 1,
without both none.

### 3.3 Root cause

1. **One cycle for the whole butterfly.** Each stage did subtract, multiply
   (two folds, shift, negate) and subtract in one cycle: about 18 ns of gates
   at the slow corner, in a 20.45 ns budget. STA also counts the chain
   inverse-subtract -> multiply -> forward-subtract, which no mode uses but
   which exists in the wiring (the multiplexers are controlled by a register,
   not a constant).
2. **Hold-delay cells and fanout buffers on the same paths** took the rest:
   on average 2.8 ns of each failing path.
3. **Stage 0 had its own problem:** its paths start at the sample counter and
   go through the 32-to-1 read multiplexer of the latch ring (2.23 ns of
   fanout plus the multiplexer) before the arithmetic. Stages 1 and 2 (16- and
   8-to-1) passed.

## 4. Method and tools

### 4.1 OpenSTA directly (`scripts/sta.sh`)

Loads a finished run's netlist, SPEF and resolved SDC into OpenSTA, with only
the clock period replaced, and reports WNS, TNS, violating endpoints and the
worst paths (plus any extra Tcl, used here to list every failing path and
per-stage slack). It takes about 5 s. **Validated:** on the 40 MHz polymul
run at 25 ns it gives setup +2.737 and hold +0.841 at the slow corner, versus
LibreLane's +2.7365 and +0.8407; on the rebuilt 50 MHz run, WNS, TNS and
endpoint count match exactly.

Used to re-time the routed 40 MHz layout at 20 ns (−2.263 ns, 70 endpoints;
this layout was optimized for 25 ns, so it is worse than a real 20 ns run):

| Stage | 0 | 1 | 2 | 3 | 4 | 5 |
|---|---|---|---|---|---|---|
| worst slack to `y` (ns) | −1.276 | +0.586 | +0.991 | −1.819 | −1.866 | −1.379 |
| worst slack to delay-line input (ns) | −1.746 | +1.095 | +0.693 | −1.739 | −2.263 | −0.670 |

### 4.2 Rebuilding a run

A detached worktree at the run's commit, with the run's config values, gives
the same result bit for bit (section 3.2). This is how the failed run's data
was recovered.

### 4.3 Quick timing check (`scripts/timing_probe.sh`)

A full harden takes about 40 minutes at this density (detailed routing and
Magic DRC take about 85% of it). The quick check runs LibreLane only up to
global routing and antenna repair (synthesis, placement, clock tree, setup and
hold repair all done for the target clock), then LibreLane's mid-flow STA once
per corner, using parasitics estimated from placement. It takes 6–8 minutes
and can run on a copy of the sources (`SRC=folder`), so variants can be
compared side by side.

It is an estimate. Calibration against signoff of the same design and config:

| Design, clock | Slow setup, quick / signoff | Typical setup, quick / signoff | Fast hold, quick / signoff |
|---|---|---|---|
| polymul, 25 ns | +4.331 / +2.737 (1.59 optimistic) | +10.157 / +10.033 | +0.203 / +0.208 |
| phase 1, 20 ns | +4.242 / +3.178 (1.06) | +7.541 / +7.351 | +0.193 / +0.184 |
| phase 2, 15.2 ns | +0.883 / +0.155 (0.73) | +5.870 / +5.522 | +0.102 / +0.102 |

So the quick check reads 0.7–1.6 ns optimistic at the slow corner (real wires
after detailed routing are longer than estimated) and is close for typical
setup and fast hold. It was used to rank variants; only full signoff counts.

## 5. Phase 1: 50 MHz (commit `d6cd4e1`)

### 5.1 Changes

All in the stage datapath and arithmetic; same function and latency.

- **C. One fold in the twiddle multiplier** (`src/ntt_arith.v`, `ntt_mulw`).
  Before: `x*c`, fold (lo − hi), correct, shift by `2^(j mod 8)`, fold,
  correct, negate if `j >= 8`. After: `z = (x*c) << (j mod 8)`, one fold by
  bytes using 2^8 = −1 and 2^16 = 1, `z = b0 − b1 + b2` in [−255, 255 + 2^C_W),
  one correction by ±257. Also a new output `yu` (product without the sign).
- **B. No negation in the forward butterfly** (`src/ntt_stage.v`). A twiddle
  with `j >= 8` is −|w|: d + (−|w|x) = d − |w|x. So the stage uses `yu` and
  swaps its sum and difference outputs (`swp`, registered with the other
  twiddle control).
- **D. Inverse multiply moved to the delay-line output** (`src/ntt_stage.v`).
  Gentleman-Sande computes bottom = (d − x)·w. The stage now stores d − x and
  multiplies it when it leaves the delay line, in the first half of the next
  block, with the twiddle of the block it came from (`blk − 1`). Every path
  then has one multiply and at most one add: the subtract -> multiply ->
  subtract chain is gone from the wiring, and one subtractor is removed.
- **A. Latch rings read one sample early** (`src/ntt_delay.v`). A register
  (`rdata`, on `gclk`) takes the word at `ptr_rd` = the next sample's address,
  so the read multiplexer is off the datapath path. Same value as a direct
  read, except the first sample after a restart, where both read data from
  before the restart that no valid output uses. Two simulation assertions
  check both facts on every accepted sample. Rings now need >= 8 words (a
  4-word ring would read the word just written when polymul switches to its
  inverse pass; found by the assertion in a `LATCH_MIN=4` test, now an
  elaboration error).

### 5.2 Measured effect of each change

Quick check, slow corner, 20 ns; each row adds one change (folders under
`src/runs/variants/`):

| Variant | Setup slack | Change | Synthesized cells |
|---|---|---|---|
| baseline (`dbe44ee`) | −0.651 | – | 99,007 µm² |
| + C, one fold | +0.897 | **+1.55** | 99,150 µm² |
| + B + D, butterfly | +4.478 | **+3.58** | 95,241 µm² |
| + A, early read (= phase 1) | +4.242 | −0.24 | 97,483 µm² |

A did not improve the quick-check slack at 20 ns (nor at 15.2 ns: −0.321
without, −0.558 with) and costs 2.2k µm² of synthesized area. It removes the
polymul buffer's counter -> read multiplexer -> multiplier path (the
second-worst path without it) and stage 0's read multiplexer. It was kept
because the phase 1 and 2 signoffs and all verification were done with it;
it is the first thing to remove if area is needed, and that would need its
own signoff.

### 5.3 Signoff at 20 ns [A]

Setup +3.178 / +7.351 / +8.158 ns, hold +0.834 / +0.407 / +0.184 ns, no
violations; all checks 0; 114,509 µm², 90.4%. The same design family that
failed by −1.695 ns now passes with +3.178 ns.

## 6. Phase 2: 65.8 MHz (15.2 ns)

### 6.1 Finding: hold repair, not logic, was in the way

At 15.2 ns the phase 1 design missed by −0.558 ns [Q], exactly 4.8 ns less
than at 20 ns: the tools changed nothing for the tighter clock. The post-CTS
repair step (`OpenROAD.ResizerTimingPostCTS`, all three corners) first repairs
setup and found "no setup violations"; it then repairs hold and found 1,329
endpoints and inserted **580 hold-delay cells** (about 9% of the cell area)
with the 0.2 ns hold margin set for the 40 MHz signoff. Five of them were on
the worst path, about 3.1 ns. Hold repair runs after setup repair, so the
delay it adds to shared pins lands on paths already judged fine.

Fast-corner hold violations after clock-tree synthesis and before any repair
(margin 0, 713 endpoints), grouped by start and end register:

| Start -> end | Endpoints | Worst |
|---|---|---|
| stage latch-ring `wdata` -> latch words | 373 | −0.187 ns |
| polymul buffer `wdata` -> latch words | 136 | −0.163 ns |
| twiddle/control registers (`second`, `swp`, `j`, flag) -> stage registers | 92 | −0.199 ns |
| other (input register, counters, shift registers, ...) | 112 | −0.282 ns |

Two causes:
- **Latch write race (509, 71%).** The write-data register changes on the
  rising edge, the same edge on which the latch closes; with the 0.25 ns
  uncertainty this always needs hold delay.
- **Clock skew between domains (92).** Control registers on the free-running
  clock launch earlier than the gated clock reaches the datapath (one clock
  gate plus its tree); short control -> datapath paths (multiplexer selects)
  need delay at datapath pins that the long arithmetic paths also use.

### 6.2 Changes

- **Step 1. Latch data from a falling-edge register** (`src/ntt_delay.v`):
  `wdata_n` takes `wdata` on the falling edge, which opens the write, and
  feeds the latches. It stays stable until half a cycle after the latch
  closes. 36 flip-flops (four rings x 9 bits), about 1.8k µm². The SDC
  comment documents that these are now falling-edge launches too; their only
  loads are the latches, so the existing exception's argument covers them.
- **Step 2. Control registers on an always-on clock gate** (`src/project.v`,
  `src/ntt_stage.v`): `cclk` = `clk` through a clock gate with enable 1, so
  control registers have the same kind of clock path as the datapath.
- **Hold margin** back to the template's 0.1 ns
  (`PL_RESIZER_HOLD_SLACK_MARGIN`). The 0.2 ns was added for a 3 ps miss at
  40 MHz on a product-buffer latch write, a path step 1 removes.

### 6.3 Measured effect at 15.2 ns [Q]

| Variant | Slow setup | Fast hold | Hold endpoints found / delay cells added |
|---|---|---|---|
| phase 1, margin 0.2 | −0.558 | +0.193 | 1,329 / 580 |
| + step 1 | −0.338 | +0.197 | 265 / 468 |
| + step 2 | −0.577 | +0.195 | 245 / 447 |
| + margin 0.1 (= phase 2) | **+0.883** | +0.102 | 213 / 298 |
| margin 0.05 instead | +0.816 | +0.051 | 193 / 242 |

Before any repair, steps 1 and 2 reduce the fast-corner hold violations from
713 to 134; the latch-write group disappears and the control group drops from
92 to 12. Step 2 alone made the quick-check setup slack slightly worse
(−0.577 vs −0.338); its value is the hold reduction, which is what let the
lower margin work (with margin 0.1 both steps are in the signed-off design;
margin 0.1 without them was not measured separately).

Tried and not used:
- `PL_RESIZER_SETUP_SLACK_MARGIN` 1.5: identical result; the repair step still
  saw no setup violation before hold repair.
- `RUN_POST_GRT_RESIZER_TIMING` true: identical result; the step did not run
  within the quick check's step range, so this test is inconclusive.
- `PNR_CORNERS` with all three corners: LibreLane 3.1.0rc1's mid-flow STA step
  fails (`STA-0103: -scene keyword required with multi-scene analysis`).

### 6.4 Signoff at 15.2 ns [A]

Setup +0.155 / +5.522 / +6.239 ns, hold +0.601 / +0.282 / +0.102 ns, no
violations; routing DRC, Magic DRC, LVS, antenna, slew, capacitance all 0;
112,765 µm², 89.0%; 298 hold-delay cells.

Worst path: `g_st[4].u_inv.u_ff` -> `g_st[4].u_stage.y[4]`: flag output
at 1.42 ns, 3 fanout buffers to 2.29 ns, butterfly logic to 14.90 ns, one hold
cell (0.63 ns), arrival 15.535 ns, required 15.691 ns.

## 7. Comparison

| | 40 MHz polymul | Phase 1 | Phase 2 |
|---|---|---|---|
| Clock | 25 ns | 20 ns | 15.2 ns |
| Slow setup slack | +2.737 | +3.178 | +0.155 |
| Logic on worst path (approx.) | ~18 ns (at 20 ns, 3rd attempt) | not extracted | ~12.6 ns |
| Hold-delay cells | – | 580 [Q] | 298 |
| Cells / utilization | 115.2k / 90.9% | 114.5k / 90.4% | 112.8k / 89.0% |
| Throughput (samples/s) | 40 M | 50 M | 65.8 M |

(Phase 1's hold-cell count is from the quick check, whose steps up to that
point are identical to signoff; its signoff run folder was overwritten.)

## 8. Verification

| Check | 40 MHz polymul | Phase 1 | Phase 2 |
|---|---|---|---|
| Formal: mod-257 add, sub, twiddle multiply (signed and new unsigned output), shift, general multiply; exhaustive SAT (`formal/prove_arith.sh`) | 9/9 | 9/9 | 9/9 (arithmetic unchanged) |
| Model self-checks, N = 8..128 (`model/ntt.py`, updated to the one-fold multiplier) | pass | pass | pass |
| RTL cocotb, 7 configurations (N = 8..128, latch and flip-flop delay lines) | pass | pass | pass |
| Gate-level cocotb on the signed-off netlist | 9 pass, 1 opt-in skip | 9 pass, 1 skip | 9 pass, 1 skip |
| Polymul basis test, all 4,096 (x^i, x^j) pairs | pass | pass | pass (775 s) |
| Delay-line assertions fire on a deliberate fault (read address = `n` instead of `n + 1`) | – | yes | – |

The design is linear (NTT) and bilinear (polymul) with formally exact
arithmetic and data-independent control, so the impulse and basis tests cover
every input. The gate-level simulation is functional (no SDF timing); timing
is covered by STA.

## 9. Mistakes and problems along the way

- **A waiter that never ended.** The script that waits for a harden searched
  for a pattern that matched its own command line, so it never reported the
  first 50 MHz polymul run (which had finished). Fixed by a pattern that
  cannot match itself, later by waiting on the process ID.
- **A setting with no effect.** The first fix for the 3 ps hold miss raised
  `GRT_RESIZER_HOLD_SLACK_MARGIN`; that step is disabled in the Tiny Tapeout
  flow (`RUN_POST_GRT_RESIZER_TIMING` false), so the 40-minute run changed
  nothing. The right setting was `PL_RESIZER_HOLD_SLACK_MARGIN`.
- **Run folders overwritten.** `tt_tool` always writes `runs/wokwi`, so early
  runs were lost; the failed 50 MHz run was recovered by rebuilding it. Every
  signoff is now archived in `docs/timing/signoff/`.
- **Editing a running script.** `scripts/timing_probe.sh` was edited while a
  check was running; bash reads scripts as it goes, so that check failed and
  was rerun.
- **A wrong conclusion, corrected.** From one line of LibreLane's source I
  first concluded that timing repair saw only the typical corner; the resizer
  steps actually override that with all three corners (`RSZ_CORNERS` or
  `STA_CORNERS`). The correction came before any change was based on it.
- **A hazard found by an assertion.** With a 4-word latch ring the early read
  reads the word just written when polymul switches to the inverse pass.
  No build uses 4-word rings; they are now rejected at elaboration.

## 10. Open items and limits

- **Phase 2's slow-corner margin is small** (+0.155 ns, after the 0.25 ns
  uncertainty). Any later change to the design must be signed off again; 15.4
  or 15.6 ns would add margin if wanted.
- **The SDC false path** relies on the delay-line assertion holding in every
  case; it is checked in all simulations, not proven formally.
- **KLayout DRC** is reported as skipped by LibreLane in all runs (Magic DRC
  is clean). Tiny Tapeout's precheck should be run before submission.
- **I/O timing** is only checked against the base SDC's 5 ns input and output
  delays; Tiny Tapeout's own limit of 66.5 MHz is taken as given.
- **No SDF (timing) gate-level simulation** was run.
- **Area.** 89–91% utilization; the router still closes at 0 DRC errors, but
  there is little room for more logic in 2x2.
- **Quick check calibration** comes from three pairs only.

## 11. Reproducing

    git checkout feat/fast-clock
    ./tt/tt_tool.py --create-user-config --pdk ihp-sg13cmos5l && ./tt/tt_tool.py --harden --pdk ihp-sg13cmos5l
    scripts/sta.sh runs/wokwi 15.2              # OpenSTA on the finished run
    scripts/timing_probe.sh mytag 15.2          # quick check, ~7 min
    formal/prove_arith.sh
    cd test && make && make LOG_N=7 && make LATCH_MIN=1024
    cd test && NTT_FULL_BASIS=1 make TESTCASE=test_polymul_basis   # ~15 min

Archived signoff data: `docs/timing/signoff/` (`polymul_40mhz_signoff`,
`polymul_50mhz_failed` with `failing_paths.txt`, `p1_50mhz_signoff`,
`p2_66mhz_signoff`).
Area: each run's `metrics.csv` (`design__instance__area__stdcell`, `design__core__area`,
`design__instance__utilization`, and per cell class); per-cell-type breakdown after synthesis
(`synthesis_area.rpt`) and after routing (`final_cells.rpt`) for `p2_66mhz_signoff` and
`polymul_50mhz_failed` only (the other run folders were overwritten).
Quick-check results ([Q]): `docs/timing/quick_checks/` (one file per tag, key in its README).
