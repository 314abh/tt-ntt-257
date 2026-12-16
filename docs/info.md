<!---

This file is used to generate your project datasheet. Please fill in the information below and delete any unused
sections.

You can also include images in this folder and reference them in the markdown. Each image must be less than
512 kb in size, and the combined size of all images must be less than 1 MB.
-->

## How it works

NTT-257 is a streaming number-theoretic transform (NTT) for polynomials in
Z_257[x]/(x^64 + 1), the kind of arithmetic used in lattice-based cryptography.
Coefficients are 9-bit values 0..256.

- **Forward mode** takes the 64 coefficients of a polynomial in natural order
  and returns its negacyclic NTT (the polynomial evaluated at the odd powers of
  psi = 42) in bit-reversed order.
- **Inverse mode** takes the bit-reversed NTT and returns the polynomial in
  natural order, already scaled by 1/64.
- **Polymul mode** takes two polynomials a and b and returns their product
  a * b mod (x^64 + 1). On chip it computes `inverse(forward(a) * forward(b))`:
  the NTT of a waits in a 64-word buffer until the NTT of b meets it, a
  mod-257 multiplier forms the pointwise products, and the same pipeline then
  runs the inverse on them.

The datapath is six identical radix-2 single-path delay-feedback stages (delay
lines of 32, 16, 8, 4, 2 and 1 words). Forward mode runs through the stages
first to last (Cooley-Tukey) and inverse mode last to first (Gentleman-Sande),
so both share the same storage. Every twiddle factor is stored as `c * 2^t` with a
small constant c (at most 25), and 2^8 = -1 mod 257, so a twiddle multiply is a
5-bit constant multiply plus a shift, with no general multiplier or modular
reduction. The long delay lines are latch ring buffers written through
integrated clock gates, and the whole datapath runs on a gated clock that ticks
only when an input coefficient is accepted.

The design is parameterized for N = 8 to 128 (`NTT_LOG_N`). This chip is built with N = 64.

## How to test

Run the clock at up to 65.8 MHz (timing is signed off at 15.2 ns, slow corner).

Hold `rst_n` low for a few clocks, then:

1. Set `uio_in[2]` (INVERSE) to 0 for the NTT or 1 for the inverse. Changing it
   restarts the framing; wait 3 clocks afterwards.
2. Each clock, put a coefficient on `ui_in[7:0]` (bits 7:0) and `uio_in[0]`
   (bit 8) and raise `uio_in[1]` (IN_VALID). Send polynomials back to back, 64
   coefficients each. IN_VALID may drop at any time to pause.
3. Each accepted coefficient moves one result out: when `uio_out[5]`
   (OUT_VALID) is high, a result is on `uo_out[7:0]` with bit 8 on `uio_out[4]`;
   `uio_out[6]` (OUT_FIRST) marks result 0 of a polynomial.

Polymul mode: set `uio_in[3]` (POLYMUL) to 1 (INVERSE is then ignored) and wait
3 clocks. For each product, push the 64 coefficients of a, then the 64 of b,
then keep IN_VALID high (the data is ignored) for 203 more coefficients: 331
accepted coefficients per product in all. The 64 coefficients of a * b come
out during the last 64, in natural order, flagged by OUT_VALID and OUT_FIRST;
the next product can start right after. IN_VALID may drop at any time to pause.

A polynomial comes out 69 accepted coefficients after its first coefficient
went in, so push the next polynomial (or 64 zeros) to flush the last one.

Quick checks: the NTT of the constant polynomial 1 is 64 ones, and the inverse
of 64 ones is the constant polynomial 1.

## External hardware

None. Any microcontroller (for example the RP2040 on the Tiny Tapeout demo
board) can drive the pins.
