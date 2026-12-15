#!/usr/bin/env python3

import os
from random import Random

### GLOBAL ###

# N = 2^LOG_N; q = 257 allows negacyclic NTTs up to N = 128.  The size comes
# from NTT_LOG_N (the test Makefile sets it for both the RTL and this model).
Q = 257
LOG_N = int(os.environ.get("NTT_LOG_N", "6"))
assert 3 <= LOG_N <= 7, "need 8 <= N <= 128"
N = 1 << LOG_N
# primitive 2N-th root of unity with PSI^(N/8) = 2 (82 has order 256, 82^16 = 2)
PSI = pow(82, 128 >> LOG_N, Q)
LOG_R = LOG_N - 3                       # twiddle table size R = N/8
N_INV = pow(N, -1, Q)

def base_assertions():
	assert pow(PSI, N // 8, Q) == 2 and pow(PSI, N, Q) == Q - 1


def powq(base, exp):
	return pow(base, exp, Q)

### NTT PARTS ###

def rev(n: int, bits: int) -> int:
	"""
	Reverse `n' over `bits' bits.
	"""

	assert bits > 0, "zero bit reversal is a nop"
	assert 0 <= n < (1 << bits), "n doesn't fit in given bits"

	n = ((n & 0x55555555) << 1) | ((n >> 1) & 0x55555555)
	n = ((n & 0x33333333) << 2) | ((n >> 2) & 0x33333333)
	n = ((n & 0x0F0F0F0F) << 4) | ((n >> 4) & 0x0F0F0F0F)
	n = ((n & 0x00FF00FF) << 8) | ((n >> 8) & 0x00FF00FF)
	n = ((n & 0x0000FFFF) << 16) | ((n >> 16) & 0x0000FFFF)
	return n >> (32 - bits)


def ntt(a):
	a = [x % Q for x in a]
	k, L = 1, (N >> 1)

	while L >= 1:
		for start in range(0, N, L << 1):
			z = pow(PSI, rev(k, LOG_N), Q)
			k = k + 1

			for j in range(start, start + L):
				t = z * a[j + L] % Q
				a[j + L] = (a[j] - t) % Q
				a[j] = (a[j] + t) % Q
		L = L >> 1
	return a


def intt(a):
	a = [x % Q for x in a]
	L = 1

	while L <= (N >> 1):
		s = LOG_N - 1 - (L.bit_length() - 1)
		for blk, start in enumerate(range(0, N, L << 1)):
			w = powq(PSI, -rev((1 << s) + blk, LOG_N))
			for j in range(start, start + L):
				u, v = a[j], a[j + L]
				a[j]	 = (u + v) % Q
				a[j + L] = (u - v) * w % Q

		L = L << 1
	return [x * N_INV % Q for x in a]


def ntt_mul(a, b):
	ac, bc = ntt(a), ntt(b)
	product = [x * y % Q for x, y in zip(ac, bc)]
	return intt(product)


def negacyclic_mul_bf(a, b):
	"""
	here, bf = brute force
	"""
	c = [0] * N
	for i in range(N):
		for j in range(N):
			if i + j < N:
				c[i + j] += a[i] * b[j]
			else:
				c[i + j - N] -= a[i] * b[j]
	return [x % Q for x in c]

### TWIDDLE PARTS ###
###
### Generating tables for the twiddles. Basically, calculating psi^r for r in
### [0..7] with the help of the trick v = (c * 2^t). twiddle_cj reads from the
### TWID_TABLE we made.

def nonzero_csd(n: int) -> int:
	"Returns the nonzero digits in CSD form."
	n = abs(n)
	return ((3 * n) ^ n).bit_count()

def small_rep(v: int):
	"v = (c * 2^t) (mod q) with c being the lowest for that v's pair."
	best = None
	for t in range(16):
		c = v * pow(2, -t, Q) % Q
		key = (nonzero_csd(c), c)
		if not best or key < best[0]:
			best = (key, c, t)
	return best[1], best[2]


TWID_TABLE = [small_rep(pow(PSI, r, Q)) for r in range(1 << LOG_R)]


def twiddle_exponent(stage: int, block: int, inverse: bool) -> int:
	"Exponent of PSI used by `stage` (0..LOG_N-1) on `block` (0..2^stage-1)."
	e = rev((1 << stage) + block, LOG_N)			 # 1..N-1
	return (2 * N - e) % (2 * N) if inverse else e


def twiddle_cj(stage: int, block: int, inverse: bool):
	"""(c, j) such that the twiddle equals c * 2^j mod q, as the RTL builds it."""
	e = twiddle_exponent(stage, block, inverse)
	c, t = TWID_TABLE[e & ((1 << LOG_R) - 1)]
	return c, ((e >> LOG_R) + t) & 15


def mulw(x: int, c: int, j: int) -> int:
	"RTL copy-cat model for the twiddle multiplier. It's doing x * c * 2^j (mod Q)."
	y = x * c
	y1 = (y & 0xFF) - (y >> 8) # 2^8 == -1 (evaluates to lo - hi bits)
	if y1 < 0:
		y1 += Q
	z = y1 << (j & 7)
	z1 = (z & 0xFF) - (z >> 8)
	if z1 < 0:
		z1 += Q
	if j & 8: # 2^8 == -1 (negate wraps around -1)
		z1 = (Q - z1) % Q
	return z1

### TESTS ###

def check_roundtrip_and_polymul(rnd):
	"""intt(ntt(a)) == a, and NTT-based multiply matches schoolbook."""
	for _ in range(50):
		a = [rnd.randrange(Q) for _ in range(N)]
		b = [rnd.randrange(Q) for _ in range(N)]
		assert intt(ntt(a)) == a
		assert ntt_mul(a, b) == negacyclic_mul_bf(a, b)


def check_eval_points(rnd):
	a = [rnd.randrange(Q) for _ in range(N)]
	A = ntt(a)
	for i in range(N):
		# output i (bit-reversed order) is a evaluated at PSI^(2*rev(i) + 1)
		pt = pow(PSI, (rev(i, LOG_N) << 1) + 1, Q)
		assert A[i] == sum(c * pow(pt, j, Q) for j, c in enumerate(a)) % Q


def check_hw_twiddles():
	for s in range(LOG_N):
		for k in range(1 << s):
			for inv in (False, True):
				c, j = twiddle_cj(s, k, inv)
				e = twiddle_exponent(s, k, inv)
				assert c * pow(2, j, Q) % Q == pow(PSI, e, Q)
				for x in range(Q):
					assert mulw(x, c, j) == x * pow(PSI, e, Q) % Q
	assert N_INV == pow(2, 16 - LOG_N, Q) and mulw(5, 1, 16 - LOG_N) == 5 * N_INV % Q


def do_check():
	rnd = Random(420 * 69)
	check_roundtrip_and_polymul(rnd)
	check_eval_points(rnd)
	check_hw_twiddles()


def main():
	base_assertions()
	do_check()


if __name__ == "__main__":
	main()


