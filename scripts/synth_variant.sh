#!/bin/sh
# Synthesis-only LibreLane run of a design variant, to compare cell area.
#   scripts/synth_variant.sh TAG '{"SYNTH_STRATEGY": "AREA 0", "VERILOG_DEFINES": ["NTT_LATCH_MIN=64"]}'
# Needs src/config_merged.json (made by tt_tool.py --harden or --create-user-config).
# Prints the synthesized cell area from runs/TAG.
set -e
cd "$(dirname "$0")/.."
tag=$1; over=${2:-'{}'}
python3 -I - "$tag" "$over" <<'PY'
import json, sys
tag, over = sys.argv[1], json.loads(sys.argv[2])
cfg = json.load(open("src/config_merged.json"))
cfg.update(over)
json.dump(cfg, open(f"src/config_{tag}.json", "w"), indent=1)
PY
. .venv/bin/activate
echo "python -m librelane --docker-no-tty --dockerized --pdk ihp-sg13cmos5l --run-tag $tag --overwrite --to Yosys.Synthesis src/config_$tag.json" \
  | newgrp docker > "src/runs_$tag.log" 2>&1 || true
rm -f "src/config_$tag.json"
stat=$(ls src/runs/$tag/*-yosys-synthesis/reports/stat.rpt 2>/dev/null || true)
if [ -n "$stat" ]; then
  echo "$tag: $(grep -i 'chip area' "$stat" | sed 's/.*: //') um^2"
else
  echo "$tag: FAILED, see src/runs_$tag.log"; tail -5 "src/runs_$tag.log"
fi
