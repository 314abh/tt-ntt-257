# Quick timing checks

Output of `scripts/timing_probe.sh TAG PERIOD` (LibreLane up to global routing,
then mid-flow STA per corner; see section 4.3 of
[../../timing_closure_report.md](../../timing_closure_report.md)).
Estimates, not signoff: the slow-corner setup slack reads 0.7-1.6 ns optimistic.
File name = tag; the number after `_` is the clock period (20 = 20 ns, 25 = 25 ns, 15 = 15.2 ns).

| Tag | Design | Settings |
|---|---|---|
| base20, base25 | `dbe44ee` (40 MHz polymul) | hold margin 0.2 |
| v1_20 | base + one-fold multiplier (C) | hold margin 0.2 |
| v2_15, v2_20 | + butterfly changes (B + D) | hold margin 0.2 |
| p1_15, p1_20 | + early latch read (A) = phase 1, `d6cd4e1` | hold margin 0.2 |
| s1_15 | phase 1 + falling-edge latch write data | hold margin 0.2 |
| s2_15 | + control registers on gated clock | hold margin 0.2 |
| s2m10_15 | same = phase 2 as signed off | hold margin 0.1 |
| s2m05_15 | same | hold margin 0.05 |
| s2sm_15 | same as s2m10_15 | + PL_RESIZER_SETUP_SLACK_MARGIN 1.5 |
| s2grt_15 | same as s2m10_15 | + RUN_POST_GRT_RESIZER_TIMING true |
| s2pc_15 | same as s2_15 | PNR_CORNERS = all three (flow fails, STA-0103) |
