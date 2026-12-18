#!/usr/bin/env python3
"""Reference model of the NTT-257 chip: negacyclic NTT, inverse NTT and
polynomial multiply over Z_257[x]/(x^N + 1), plus the twiddle multiplier
exactly as the RTL builds it.  The cocotb tests (test/test.py) check the
chip against this model; run this file to self-check the model.

N = 2^LOG_N; q = 257 allows negacyclic NTTs up to N = 128.  The size comes
from NTT_LOG_N (the test Makefile sets it for both the RTL and this model).
"""

import os
from random import Random

Q = 257
LOG_N = int(os.environ.get("NTT_LOG_N", "6"))
assert 3 <= LOG_N <= 7, "need 8 <= N <= 128"
N = 1 << LOG_N
# primitive 2N-th root of unity with PSI^(N/8) = 2 (82 has order 256, 82^16 = 2)
PSI = pow(82, 128 >> LOG_N, Q)
LOG_R = LOG_N - 3                       # twiddle table size R = N/8
N_INV = pow(N, -1, Q)


# ---------------------------------------------------------------- transforms

def rev(n: int, bits: int) -> int:
    """Reverse `n` over `bits` bits."""
    assert bits > 0, "zero bit reversal is a nop"
    assert 0 <= n < (1 << bits), "n doesn't fit in given bits"
    return int(f"{n:0{bits}b}"[::-1], 2)


def ntt(a):
    """Forward negacyclic NTT (Cooley-Tukey): natural order in, bit-reversed out."""
    a = [x % Q for x in a]
    k, L = 1, N >> 1
    while L >= 1:
        for start in range(0, N, L << 1):
            z = pow(PSI, rev(k, LOG_N), Q)
            k += 1
            for j in range(start, start + L):
                t = z * a[j + L] % Q
                a[j + L] = (a[j] - t) % Q
                a[j] = (a[j] + t) % Q
        L >>= 1
    return a


def intt(a):
    """Inverse NTT (Gentleman-Sande): bit-reversed in, natural order out, scaled by 1/N."""
    a = [x % Q for x in a]
    L = 1
    while L <= N >> 1:
        s = LOG_N - 1 - (L.bit_length() - 1)
        for blk, start in enumerate(range(0, N, L << 1)):
            w = pow(PSI, -rev((1 << s) + blk, LOG_N), Q)
            for j in range(start, start + L):
                u, v = a[j], a[j + L]
                a[j] = (u + v) % Q
                a[j + L] = (u - v) * w % Q
        L <<= 1
    return [x * N_INV % Q for x in a]


def ntt_mul(a, b):
    """a * b mod (x^N + 1) via the NTT, as the chip's polymul mode computes it."""
    product = [x * y % Q for x, y in zip(ntt(a), ntt(b))]
    return intt(product)


def negacyclic_mul_bf(a, b):
    """a * b mod (x^N + 1), by schoolbook multiplication (bf = brute force)."""
    c = [0] * N
    for i in range(N):
        for j in range(N):
            if i + j < N:
                c[i + j] += a[i] * b[j]
            else:
                c[i + j - N] -= a[i] * b[j]
    return [x % Q for x in c]


# ---------------------------------------------------------------- twiddles
# Each twiddle PSI^e is stored as c * 2^j with a small c: the table holds
# PSI^r = c * 2^t for r < R = N/8, and PSI^(N/8) = 2 supplies the rest.

def nonzero_csd(n: int) -> int:
    """Number of nonzero digits of n in canonical signed-digit form."""
    return ((3 * n) ^ n).bit_count()


def small_rep(v: int):
    """(c, t) with v = c * 2^t mod Q: fewest CSD digits in c, then the smallest c."""
    best = None
    for t in range(16):
        c = v * pow(2, -t, Q) % Q
        key = (nonzero_csd(c), c)
        if not best or key < best[0]:
            best = (key, c, t)
    return best[1], best[2]


TWID_TABLE = [small_rep(pow(PSI, r, Q)) for r in range(1 << LOG_R)]


def twiddle_exponent(stage: int, block: int, inverse: bool) -> int:
    """Exponent of PSI used by `stage` (0..LOG_N-1) on `block` (0..2^stage-1)."""
    e = rev((1 << stage) + block, LOG_N)  # 1..N-1
    return (2 * N - e) % (2 * N) if inverse else e


def twiddle_cj(stage: int, block: int, inverse: bool):
    """(c, j) such that the twiddle equals c * 2^j mod Q, as the RTL builds it."""
    e = twiddle_exponent(stage, block, inverse)
    c, t = TWID_TABLE[e & ((1 << LOG_R) - 1)]
    return c, ((e >> LOG_R) + t) & 15


def mulw(x: int, c: int, j: int) -> int:
    """x * c * 2^j mod Q, computed the way the RTL's ntt_mulw does it."""
    z = (x * c) << (j & 7)
    r = (z & 0xFF) - ((z >> 8) & 0xFF) + (z >> 16)  # 2^8 = -1, 2^16 = 1
    if r < 0:
        r += Q
    elif r >= Q:
        r -= Q
    if j & 8:  # 2^8 = -1: negate
        r = (Q - r) % Q
    return r


# ---------------------------------------------------------------- self-checks

def check_roots():
    assert pow(PSI, N // 8, Q) == 2 and pow(PSI, N, Q) == Q - 1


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


def main():
    rnd = Random(28980)
    check_roots()
    check_roundtrip_and_polymul(rnd)
    check_eval_points(rnd)
    check_hw_twiddles()


if __name__ == "__main__":
    main()
