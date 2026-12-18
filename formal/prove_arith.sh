#!/bin/sh
# Exhaustive SAT proof that ntt_addq, ntt_subq, ntt_mulw and ntt_mulq are exact mod 257
# for every in-range input (yosys only, no ABC/SMT solver needed).
# The twiddle constant is C_W bits wide: 4 for N = 16, 5 for N = 32 and 64 (this
# chip), 6 for N = 128 (N = 8 has no constant multiplier).
cd "$(dirname "$0")"
fail=0
for cw in 4 5 6; do
  chks="ADD SUB MUL SHF"; [ $cw = 5 ] && chks="$chks MULQ"  # MULQ has no c
  for chk in $chks; do
    if yosys -q -p "read_verilog -sv ../src/ntt_arith.v; read_verilog -formal -DC_W=$cw -DCHECK_$chk arith_props.sv; prep -top arith_props; flatten; chformal -lower; opt -fast; sat -prove-asserts -set-assumes -verify" > /dev/null 2>&1
    then echo "PASS $chk (C_W=$cw)"; else echo "FAIL $chk (C_W=$cw)"; fail=1; fi
  done
done
exit $fail
