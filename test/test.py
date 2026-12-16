# cocotb tests for the NTT-257 accelerator, checked against model/ntt.py.
import os
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge, ReadOnly

import ntt as M

N, Q = M.N, M.Q
LAT = N - 1 + M.LOG_N                 # pipeline latency, in accepted samples
K_END = 3 * N + 2 * LAT + 1           # polymul: accepted samples per product


async def reset(dut):
    cocotb.start_soon(Clock(dut.clk, 15.2, unit="ns").start())   # 65.8 MHz
    dut.ena.value = 1
    dut.ui_in.value = 0
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 5)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 2)


class Collector:
    """Collects output coefficients into N-word polynomials using out_first."""

    def __init__(self, dut):
        self.dut = dut
        self.polys = []
        self.cur = None
        cocotb.start_soon(self.run())

    async def run(self):
        dut = self.dut
        while True:
            await RisingEdge(dut.clk)
            await ReadOnly()
            uio = str(dut.uio_out.value)    # MSB first; may hold X before valid
            if uio[7 - 5] != "1":           # out_valid
                continue
            v = int(dut.uo_out.value) | (int(uio[7 - 4]) << 8)
            if uio[7 - 6] == "1":           # out_first
                self.cur = []
            if self.cur is not None:
                self.cur.append(v)
                if len(self.cur) == N:
                    self.polys.append(self.cur)
                    self.cur = None


async def stream(dut, polys, inverse, rng=None, gap_prob=0.0):
    """Push polynomials, then 2 zero polynomials to flush the pipeline.

    With gap_prob > 0, in_valid randomly drops (stalls) between samples.
    """
    mode = (1 << 2) if inverse else 0
    for p in list(polys) + [[0] * N] * 2:
        await push(dut, p, inverse, rng, gap_prob)
    dut.uio_in.value = mode
    await ClockCycles(dut.clk, 4)


def mode_bits(inverse, polymul=False):
    return ((1 << 2) if inverse else 0) | ((1 << 3) if polymul else 0)


async def push(dut, coeffs, inverse, rng=None, gap_prob=0.0, polymul=False):
    """Push coefficients with in_valid high, leaving the inputs driven."""
    mode = mode_bits(inverse, polymul)
    for c in coeffs:
        while rng is not None and rng.random() < gap_prob:
            dut.uio_in.value = mode
            await RisingEdge(dut.clk)
        dut.ui_in.value = c & 0xFF
        dut.uio_in.value = mode | (1 << 1) | ((c >> 8) & 1)
        await RisingEdge(dut.clk)


async def set_mode(dut, inverse, polymul=False):
    dut.uio_in.value = mode_bits(inverse, polymul)
    await ClockCycles(dut.clk, 3)


async def polymul(dut, pairs, rng=None, gap_prob=0.0):
    """Polymul mode (already set): per product push a, b, then dummy samples
    (random data, which must be ignored) up to K_END accepted samples."""
    rng = rng or random.Random(0)
    for a, b in pairs:
        filler = [rng.randrange(Q) for _ in range(K_END - 2 * N)]
        await push(dut, list(a) + list(b) + filler, False, rng if gap_prob else None,
                   gap_prob, polymul=True)
    dut.uio_in.value = mode_bits(False, True)
    await ClockCycles(dut.clk, 4)


def rand_poly(rng, special=False):
    if special:
        return [rng.choice([0, 1, 255, 256]) for _ in range(N)]
    return [rng.randrange(Q) for _ in range(N)]


@cocotb.test()
async def test_forward_impulse(dut):
    """NTT of the constant polynomial 1 is all ones; NTT of x is PSI^(odd)."""
    await reset(dut)
    col = Collector(dut)
    one = [1] + [0] * (N - 1)
    x = [0, 1] + [0] * (N - 2)
    await stream(dut, [one, x], inverse=False)
    assert col.polys[0] == M.ntt(one) == [1] * N
    assert col.polys[1] == M.ntt(x)


@cocotb.test()
async def test_forward_random(dut):
    """Back-to-back random polynomials (one coefficient per clock)."""
    rng = random.Random(1234)
    await reset(dut)
    col = Collector(dut)
    ins = [rand_poly(rng) for _ in range(6)] + [rand_poly(rng, True) for _ in range(2)]
    await stream(dut, ins, inverse=False)
    for i, a in enumerate(ins):
        assert col.polys[i] == M.ntt(a), f"forward mismatch in poly {i}"


@cocotb.test()
async def test_inverse_random(dut):
    rng = random.Random(99)
    await reset(dut)
    await set_mode(dut, True)
    col = Collector(dut)
    ins = [rand_poly(rng) for _ in range(6)] + [[256] * N]
    await stream(dut, ins, inverse=True)
    for i, A in enumerate(ins):
        assert col.polys[i] == M.intt(A), f"inverse mismatch in poly {i}"


@cocotb.test()
async def test_stalls(dut):
    """Random gaps in in_valid must not change the result."""
    rng = random.Random(7)
    await reset(dut)
    col = Collector(dut)
    ins = [rand_poly(rng) for _ in range(3)]
    await stream(dut, ins, inverse=False, rng=rng, gap_prob=0.3)
    for i, a in enumerate(ins):
        assert col.polys[i] == M.ntt(a)
    await set_mode(dut, True)
    col2 = Collector(dut)
    await stream(dut, ins, inverse=True, rng=rng, gap_prob=0.3)
    for i, a in enumerate(ins):
        assert col2.polys[i] == M.intt(a)


@cocotb.test()
async def test_polymul_roundtrip(dut):
    """Full polynomial multiply using the chip twice: NTT, pointwise (host), iNTT."""
    rng = random.Random(42)
    await reset(dut)
    pairs = [(rand_poly(rng), rand_poly(rng)) for _ in range(3)]
    col = Collector(dut)
    await stream(dut, [p for ab in pairs for p in ab], inverse=False)
    hats = col.polys
    prods = [[x * y % Q for x, y in zip(hats[2 * i], hats[2 * i + 1])] for i in range(len(pairs))]
    await set_mode(dut, True)
    col2 = Collector(dut)
    await stream(dut, prods, inverse=True)
    for i, (a, b) in enumerate(pairs):
        assert col2.polys[i] == M.negacyclic_mul_bf(a, b), f"polymul mismatch {i}"



@cocotb.test()
async def test_impulse_basis(dut):
    """Every unit vector e_k, in both modes, back to back, then zeros.

    Each stage only adds, subtracts and multiplies by constants mod 257 (proven
    exact in formal/), and its control depends only on the sample position,
    never on the data.  So the chip computes a Z_257-linear map, and matching
    the model on the N unit vectors (plus all-zero input giving all-zero
    output, which rules out an offset or leakage between polynomials) shows it
    matches on every input.
    """
    await reset(dut)
    basis = [[int(i == k) for i in range(N)] for k in range(N)]
    for inverse, ref in ((False, M.ntt), (True, M.intt)):
        await set_mode(dut, inverse)
        col = Collector(dut)
        await stream(dut, basis + [[0] * N], inverse=inverse)
        assert len(col.polys) >= N + 1, f"got {len(col.polys)} polynomials"
        for k in range(N):
            assert col.polys[k] == ref(basis[k]), f"inverse={inverse} e_{k}"
        assert col.polys[N] == [0] * N, "zero input must give zero output"


@cocotb.test()
async def test_mode_change_and_reset_mid_stream(dut):
    """Toggling INVERSE, or pulsing rst_n, halfway through a polynomial
    restarts the framing: the next full polynomials come out right."""
    rng = random.Random(5)
    await reset(dut)
    ins = [rand_poly(rng) for _ in range(2)]

    await push(dut, rand_poly(rng)[: N // 2], inverse=False)
    await set_mode(dut, True)                   # mid-polynomial mode change
    col = Collector(dut)
    await stream(dut, ins, inverse=True)
    assert col.polys[:2] == [M.intt(a) for a in ins]

    await push(dut, rand_poly(rng)[: N // 2 + 1], inverse=True)
    dut.rst_n.value = 0                         # reset mid-polynomial, in_valid still high
    await ClockCycles(dut.clk, 2)
    dut.rst_n.value = 1
    dut.uio_in.value = 0                        # reset leaves forward mode
    await ClockCycles(dut.clk, 2)
    col = Collector(dut)
    await stream(dut, ins, inverse=False)
    assert col.polys[:2] == [M.ntt(a) for a in ins]


@cocotb.test()
async def test_polymul_random(dut):
    """On-chip a*b: random and edge-value pairs, back to back, then a zero
    product after nonzero ones (nothing may leak from one product to the next)."""
    rng = random.Random(11)
    await reset(dut)
    await set_mode(dut, False, polymul=True)
    pairs = [(rand_poly(rng), rand_poly(rng)) for _ in range(3)]
    pairs += [(rand_poly(rng, True), rand_poly(rng, True)), ([256] * N, [256] * N)]
    pairs += [([0] * N, [0] * N)]
    col = Collector(dut)
    await polymul(dut, pairs, rng)
    assert len(col.polys) == len(pairs), f"got {len(col.polys)} products"
    for i, (a, b) in enumerate(pairs):
        assert col.polys[i] == M.negacyclic_mul_bf(a, b), f"product {i}"


@cocotb.test()
async def test_polymul_stalls_and_interruptions(dut):
    """Stalls inside products; leaving polymul mode, or a reset, in the middle
    of a product; the plain NTT still works afterwards."""
    rng = random.Random(12)
    await reset(dut)
    pairs = [(rand_poly(rng), rand_poly(rng)) for _ in range(2)]
    await set_mode(dut, False, polymul=True)
    col = Collector(dut)
    await polymul(dut, pairs, rng, gap_prob=0.3)
    assert col.polys == [M.negacyclic_mul_bf(a, b) for a, b in pairs]

    await push(dut, pairs[0][0] + pairs[0][1][: N // 2], False, polymul=True)
    await set_mode(dut, False)                  # leave polymul mid-product
    col = Collector(dut)
    await stream(dut, [pairs[1][0]], inverse=False)
    assert col.polys[:1] == [M.ntt(pairs[1][0])]

    await set_mode(dut, False, polymul=True)
    await push(dut, pairs[0][0] + [5] * (N + 7), False, polymul=True)
    dut.rst_n.value = 0                         # reset mid-product
    await ClockCycles(dut.clk, 2)
    dut.rst_n.value = 1
    await set_mode(dut, False, polymul=True)
    col = Collector(dut)
    await polymul(dut, pairs, rng)
    assert col.polys == [M.negacyclic_mul_bf(a, b) for a, b in pairs]


@cocotb.test(skip=os.environ.get("NTT_FULL_BASIS") != "1")
async def test_polymul_basis(dut):
    """All N*N basis pairs (e_i, e_j); run with NTT_FULL_BASIS=1 (minutes).

    With exact arithmetic (formal/) and data-independent control, each product
    is a bilinear function of (a, b), so matching x^i * x^j for every i, j
    shows the chip multiplies every pair correctly.  test_polymul_random
    checks that nothing leaks between products.
    """
    await reset(dut)
    await set_mode(dut, False, polymul=True)
    basis = [[int(i == k) for i in range(N)] for k in range(N)]
    pairs = [(basis[i], basis[j]) for i in range(N) for j in range(N)]
    col = Collector(dut)
    await polymul(dut, pairs)
    assert len(col.polys) == len(pairs)
    for (i, j), got in zip(((i, j) for i in range(N) for j in range(N)), col.polys):
        assert got == M.negacyclic_mul_bf(basis[i], basis[j]), f"x^{i} * x^{j}"
