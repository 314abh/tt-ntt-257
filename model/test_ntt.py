# AI-Assisted File Notice
# ========================
# Generation method: LLM-assisted
# Model used: Claude Haiku 4.5
# Generated: 2026-12-13
# Human review: Yes
# Testing status: Complete#

# cocotb tests for the NTT-257 accelerator, checked against model/ntt257.py.
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge, ReadOnly

import ntt as M

N, Q = M.N, M.Q


async def reset(dut):
	cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())   # 50 MHz
	dut.ena.value = 1
	dut.ui_in.value = 0
	dut.uio_in.value = 0
	dut.rst_n.value = 0
	await ClockCycles(dut.clk, 5)
	dut.rst_n.value = 1
	await ClockCycles(dut.clk, 2)


class Collector:
	"""Collects output coefficients into 64-word polynomials using out_first."""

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
			uio = str(dut.uio_out.value)	# MSB first; may hold X before valid
			if uio[7 - 5] != "1":			# out_valid
				continue
			v = int(dut.uo_out.value) | (int(uio[7 - 4]) << 8)
			if uio[7 - 6] == "1":			# out_first
				self.cur = []
			if self.cur is not None:
				self.cur.append(v)
				if len(self.cur) == N:
					self.polys.append(self.cur)
					self.cur = None


async def stream(dut, polys, inverse, rng=None, gap_prob=0.0):
	"""
	Push polynomials, then 2 zero polynomials to flush the pipeline.

	With gap_prob > 0, in_valid randomly drops (stalls) between samples.
	"""
	mode = (1 << 2) if inverse else 0
	for p in list(polys) + [[0] * N] * 2:
		for c in p:
			while rng is not None and rng.random() < gap_prob:
				dut.uio_in.value = mode
				await RisingEdge(dut.clk)
			dut.ui_in.value = c & 0xFF
			dut.uio_in.value = mode | (1 << 1) | ((c >> 8) & 1)
			await RisingEdge(dut.clk)
	dut.uio_in.value = mode
	await ClockCycles(dut.clk, 4)


async def set_mode(dut, inverse):
	dut.uio_in.value = (1 << 2) if inverse else 0
	await ClockCycles(dut.clk, 3)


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

