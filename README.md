# NTT-257

A streaming negacyclic NTT and inverse NTT for Z_257[x]/(x^64 + 1), as a
Tiny Tapeout project on IHP 130 nm (sg13cmos5l). See [docs/info.md](docs/info.md)
for how it works and how to use it. The design is parameterized for N = 8 to 128.

    python3 model/ntt.py                 # reference model self-checks
    cd test && make                      # cocotb tests, N = 64 (LOG_N=3..7, LATCH_MIN=1024 for flip-flop delay lines)
    cd test && make GATES=yes PDK_ROOT=… # gate-level test of test/gate_level_netlist.v
    formal/prove_arith.sh                # proof that the mod-257 arithmetic is exact
    ./tt/tt_tool.py --create-user-config --pdk ihp-sg13cmos5l && ./tt/tt_tool.py --harden --pdk ihp-sg13cmos5l
    scripts/timing_probe.sh TAG 15.2     # ~7 min timing estimate (flow to global routing); reads ~1-1.6 ns optimistic at the slow corner
    scripts/sta.sh runs/wokwi 20         # OpenSTA on a finished run at another clock period

Timing closure history and method: [docs/timing_closure_report.md](docs/timing_closure_report.md).
