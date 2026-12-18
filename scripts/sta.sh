#!/usr/bin/env bash
# Standalone OpenSTA on a finished LibreLane run, at any clock period:
# "what if this routed layout ran at P ns?". Uses the run's own netlist,
# extracted parasitics and resolved SDC (with only the period replaced).
#   scripts/sta.sh [run_dir] [period_ns] [corner] [paths]
#   e.g. scripts/sta.sh runs/wokwi 20 nom_slow_1p08V_125C 5
# Output: summary + the worst setup paths, in <run_dir>/sta_<corner>_<period>ns.rpt
# PDK_ROOT: folder holding ihp-sg13cmos5l (default: the version tt_tool installs).
# The Docker image must match the LibreLane version that made the run.
set -euo pipefail
cd "$(dirname "$0")/.."
RUN=$(realpath "${1:-runs/wokwi}")
PERIOD=${2:-20}
CORNER=${3:-nom_slow_1p08V_125C}
NPATHS=${4:-5}
PDK=${PDK_ROOT:-$HOME/.ciel/ciel/ihp-sg13/versions/e73adb4045731ddec21634146d536380057f6a26}/ihp-sg13cmos5l
LIB=$PDK/libs.ref/sg13cmos5l_stdcell/lib/sg13cmos5l_stdcell_${CORNER#nom_}.lib
STA_DIR=$(ls -d "$RUN"/*-openroad-stapostpnr | tail -1)
NL=$RUN/final/nl/tt_um_ntt257.nl.v
SPEF=$RUN/final/spef/nom/tt_um_ntt257.nom.spef
OUT=$RUN/sta_${CORNER}_${PERIOD}ns.rpt
for f in "$LIB" "$NL" "$SPEF" "$STA_DIR/$CORNER/resolved.sdc"; do [ -f "$f" ] || { echo "missing $f" >&2; exit 1; }; done

TMP=$(mktemp -d "$RUN/.sta.XXXX")
trap 'cp "$TMP/vio.txt" "${OUT%.rpt}_endpoints.txt" 2>/dev/null; rm -rf "$TMP"' EXIT
sed -E "s/^create_clock -name clk -period [0-9.]+/create_clock -name clk -period $PERIOD/" \
    "$STA_DIR/$CORNER/resolved.sdc" > "$TMP/clk.sdc"
grep -q "period $PERIOD " "$TMP/clk.sdc" || { echo "period not set in SDC" >&2; exit 1; }
cat > "$TMP/run.tcl" <<EOF
read_liberty $LIB
read_verilog $NL
link_design tt_um_ntt257
read_spef $SPEF
read_sdc $TMP/clk.sdc
puts "run=$RUN corner=$CORNER period=$PERIOD ns"
puts "setup_wns [format %.3f [sta::worst_slack -max]]  setup_tns [format %.3f [sta::total_negative_slack -max]]"
puts "hold_wns  [format %.3f [sta::worst_slack -min]]"
report_checks -path_delay max -group_path_count 100000 -endpoint_path_count 1 -slack_max 0 -format end > $TMP/vio.txt
puts "vio_file_done"
${STA_EXTRA:+source $STA_EXTRA}
report_checks -path_delay max -group_path_count $NPATHS -format full -fields {fanout cap slew} -digits 3
EOF
echo "docker run --rm -u $(id -u):$(id -g) -v $HOME:$HOME -w $TMP ghcr.io/librelane/librelane:3.1.0rc1 sta -no_splash -exit $TMP/run.tcl" \
    | newgrp docker > "$OUT" 2>&1
grep -E '^(run=|setup_|hold_)' "$OUT"
echo "setup_violating_endpoints $(grep -c VIOLATED "$TMP/vio.txt" || true)" | tee -a "$OUT"
echo "full report: $OUT"
