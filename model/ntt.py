#!/usr/bin/env python3

from random import Random

### GLOBAL ###

Q, N  = 257, 64
LOG_N, PSI = 6, 42
N_INV = pow(N, -1, Q)

def base_assertions():
	assert pow(PSI, 8, Q) == 2 and pow(PSI, 64, Q) == Q - 1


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


TWID_TABLE = [small_rep(pow(PSI, r, Q)) for r in range(8)]


def twiddle_exponent(stage: int, block: int, inverse: bool) -> int:
	"Exponent of PSI used by `stage` (0..5) on `block` (0..2^stage-1)."
	e = rev((1 << stage) + block, LOG_N)			 # 1..63
	return (128 - e) % 128 if inverse else e


def twiddle_cj(stage: int, block: int, inverse: bool):
	"""(c, j) such that the twiddle equals c * 2^j mod q, as the RTL builds it."""
	e = twiddle_exponent(stage, block, inverse)
	c, t = TWID_TABLE[e & 7]
	return c, ((e >> 3) + t) & 15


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
		assert ntt_mul(a, b) == negacyclic_mul(a, b)


def check_eval_points(rnd):
	a = [rnd.randrange(Q) for _ in range(N)]
	A = ntt(a)
	for i in range(N):
		pt = pow(PSI, brv(i, LOG_N) << 1 + 1, Q)


def check_hw_twiddles():
	for s in range(LOGN):
		for k in range(1 << s):
			for inv in (False, True):
				c, j = twiddle_cj(s, k, inv)
				e = twiddle_exponent(s, k, inv)
				assert c * pow(2, j, Q) % Q == pow(PSI, e, Q)
				for x in range(Q):
					assert mulw(x, c, j) == x * pow(PSI, e, Q) % Q
	assert N_INV == pow(2, 10, Q) and mulw(5, 1, 10) == 5 * N_INV % Q


def do_check():
	check_roundtrip_and_polymul()
	check_eval_points()
	check_hw_twiddles()


def main():
	base_assertions()
	do_check()


if __name__ == "__main__":
	main()


