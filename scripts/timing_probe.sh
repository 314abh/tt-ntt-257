#!/usr/bin/env bash
# Fast timing estimate (~6-8 min instead of ~40 for a full harden): run
# LibreLane up to global routing + antenna repair (synthesis, placement, CTS,
# timing/hold repair all done for the target clock), then LibreLane's own
# mid-PnR STA step once per corner (placement-estimated parasitics).
# Detailed routing and the signoff checks are skipped, so this is an estimate:
# use it to compare design variants, and sign off with tt_tool --harden.
#   scripts/timing_probe.sh TAG PERIOD_NS ['{"EXTRA": "config overrides"}']
# Needs src/config_merged.json (made by tt_tool.py --harden / --create-user-config).
# SRC=dir runs a design variant: a folder with its own copies of the sources
# and src/ntt257.sdc (the config's dir:: paths resolve there).
set -euo pipefail
cd "$(dirname "$0")/.."
tag=$1; period=$2; over=${3:-'{}'}
SRC=${SRC:-src}
cfg=$SRC/config_probe_$tag.json
python3 -I - "$period" "$over" "$cfg" "$SRC" <<'PY'
import json, os, sys
period, over, out, src = float(sys.argv[1]), json.loads(sys.argv[2]), sys.argv[3], sys.argv[4]
cfg = json.load(open("src/config_merged.json"))
def fix(v):  # dir:: paths to files the variant folder doesn't have: point them into src/
    if isinstance(v, list): return [fix(x) for x in v]
    if isinstance(v, str) and v.startswith("dir::") and not os.path.exists(os.path.join(src, v[5:])):
        return os.path.abspath(os.path.join("src", v[5:]))
    return v
cfg = {k: fix(v) for k, v in cfg.items()}
cfg["CLOCK_PERIOD"] = period
cfg.update(over)
json.dump(cfg, open(out, "w"), indent=1)
PY
. .venv/bin/activate
LL="python -m librelane --docker-no-tty --dockerized --pdk ihp-sg13cmos5l"
mkdir -p $SRC/runs/probe_logs; log=$SRC/runs/probe_logs/$tag.log
echo "$LL --run-tag probe_$tag --overwrite --to OpenROAD.RepairAntennas $cfg" | newgrp docker > "$log" 2>&1 || true
state=$(ls $SRC/runs/probe_$tag/*-openroad-repairantennas/state_out.json 2>/dev/null || true)
[ -n "$state" ] || { echo "$tag: flow FAILED, see $log"; tail -5 "$log"; rm -f "$cfg"; exit 1; }
area=$(grep -i 'chip area' $SRC/runs/probe_$tag/*-yosys-synthesis/reports/stat.rpt | sed 's/.*: //')
echo "$tag @ ${period} ns: synthesized cell area $area um^2"
for corner in nom_slow_1p08V_125C nom_typ_1p20V_25C nom_fast_1p32V_m40C; do
  c2=$SRC/config_probe_${tag}_$corner.json
  python3 -I -c "import json,sys; c=json.load(open(sys.argv[1])); c['DEFAULT_CORNER']=sys.argv[2]; json.dump(c,open(sys.argv[3],'w'))" "$cfg" "$corner" "$c2"
  echo "$LL --run-tag probe_${tag}_$corner --overwrite --only OpenROAD.STAMidPNR --with-initial-state $state $c2" \
    | newgrp docker >> "$log" 2>&1 || true
  rm -f "$c2"
  python3 -I - "$SRC/runs/probe_${tag}_$corner" "$corner" <<'PY'
import json, sys, glob
f = glob.glob(sys.argv[1] + "/*-openroad-stamidpnr/or_metrics_out.json")
if not f: print(f"  {sys.argv[2]}: STA FAILED"); sys.exit()
m = json.load(open(f[0])); c = sys.argv[2]
g = lambda k: m.get(f"{k}__corner:{c}", float("nan"))
print(f"  {c:22s} setup WS {g('timing__setup__ws'):7.3f}  TNS {g('timing__setup__tns'):8.3f}  "
      f"vios {g('timing__setup_vio__count'):4.0f} | hold WS {g('timing__hold__ws'):6.3f}  vios {g('timing__hold_vio__count'):3.0f}")
PY
done
rm -f "$cfg"
