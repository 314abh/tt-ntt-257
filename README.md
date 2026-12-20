# NTT-257

A streaming negacyclic NTT, inverse NTT and polynomial multiplier for
Z_257[x]/(x^64 + 1), as a Tiny Tapeout project on IHP 130 nm (sg13cmos5l),
2x2 tiles, signed off at 65.8 MHz. See [docs/info.md](docs/info.md) for how it
works and how to use it. The design is parameterized for N = 8 to 128.

## Repository layout

| Path | Contents |
|---|---|
| `src/` | RTL (`project.v` top level, `ntt_stage.v`, `ntt_delay.v`, `ntt_arith.v`, `ntt_cg.v`), LibreLane config and timing constraints |
| `test/` | cocotb testbench, checked against the Python model |
| `model/ntt.py` | Python reference model |
| `formal/` | Exhaustive proof that the mod-257 arithmetic is exact |
| `scripts/` | Timing tools: quick timing estimate and standalone OpenSTA |
| `docs/info.md` | Datasheet (how it works, how to test) |
| `docs/timing_closure_report.md` | How timing was closed from 40 to 65.8 MHz, with verified numbers |
| `docs/timing/` | Archived signoff and quick-check data behind the report |
| `docs/audit_2026-12-18.md` | Repository audit and cleanup: what changed, what was removed, what stayed |
| `docs/notes/` | Pre-design research notes |

## Commands

    python3 model/ntt.py                      # reference model self-checks
    cd test && make                           # cocotb tests, N = 64, latch delay lines
    cd test && make LOG_N=7                   # another size (LOG_N = 3..7)
    cd test && make LATCH_MIN=1024            # flip-flop delay lines only
    cd test && NTT_FULL_BASIS=1 make TESTCASE=test_polymul_basis   # all 4096 polymul basis pairs (~15 min)
    cd test && make GATES=yes PDK_ROOT=…      # gate-level test of test/gate_level_netlist.v
    formal/prove_arith.sh                     # proof that the mod-257 arithmetic is exact
    ./tt/tt_tool.py --create-user-config --pdk ihp-sg13cmos5l && ./tt/tt_tool.py --harden --pdk ihp-sg13cmos5l
    scripts/timing_probe.sh TAG 15.2          # ~7 min timing estimate (reads 0.7-1.6 ns optimistic at the slow corner)
    scripts/sta.sh runs/wokwi 20              # OpenSTA on a finished run at another clock period
