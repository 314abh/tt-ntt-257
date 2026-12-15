# Feasibility check: FIFO pipeline + NTT-SAA, and the case for "why"

Dec 10, 2026 · @Abhigyan Kumar

The plan is feasible, but one piece needs changing: NTT-SAA is not a fix for the arithmetic, and Ashwajit is right that it is a poor fit for Tiny Tapeout. Keep the FIFO streaming pipeline, take the arithmetic from special-prime shift-add reduction (q = 257), borrow only NTT-SAA's on-the-fly twiddle generation, and shine on throughput per area.

| Question | Verdict |
| --- | --- |
| 1. Is "math vs architecture" a sound split? | Partly. It misses the number of operations and, above all, off-chip I/O, which dominates on Tiny Tapeout (section 1) |
| 2. Does FIFO fix architecture and NTT-SAA fix math? | FIFO, yes. NTT-SAA, no: it is a dataflow paper whose arithmetic is the same shift-add Barrett trick the FIFO paper uses (section 2) |
| 3. Is NTT-SAA the best way to fix the math? | No. It needs about 5.7× to 8× more multiplies, and its high-clock payoff cannot be used under Tiny Tapeout's \~66 MHz cap. Special-prime reduction is cheaper (section 3) |
| 4. Can the two be combined? | Not as two full architectures. Yes as FIFO pipeline + special-prime arithmetic + NTT-SAA's twiddle generator (section 4) |
| 5. How to prove value without on-chip memory? | Roofline model plus cycle-accurate simulation of the same RTL in streamed and preloaded modes. Model gain: 2.25× (section 5) |
| 6. Which metric to shine on? | Throughput per area (NTTs per second per tile), with energy per NTT as support. Not Fmax (section 6) |

Everything marked "verified" was checked against the papers or the Tiny Tapeout site today. Everything marked "inferred", "model" or "estimate" is my reasoning and needs synthesis or simulation to confirm.

## 1. The "math vs architecture" split

The split is a fair first cut, but it is too coarse, and on Tiny Tapeout the biggest bottleneck is neither of the two: it is getting data on and off the chip. A sounder breakdown has four costs, and every NTT design trades one against another.

| Cost | What it means | Who pays it on Tiny Tapeout |
| --- | --- | --- |
| A. Cost per operation ("math") | Area, delay and energy of one modular multiply plus reduction | Moderate. A 9-bit to 12-bit multiplier is small, and timing is easy at a 66 MHz cap |
| B. Number of operations ("algorithm") | How many multiplies a transform needs. Radix-2 butterflies need (N/2)·log2(N); a 2-D matrix-multiply form needs about N·(N1+N2) | Matters for energy and cycles |
| C. Data movement and storage on chip ("architecture") | Reordering data between stages, buffering it, storing twiddle factors | High. Every stored bit costs flip-flops or latches, and tiles are tiny |
| D. Off-chip I/O ("the bus") | Moving coefficients in and out through the pins | Highest. 8 inputs, 8 outputs, 8 bidirectional pins; inputs rated to 66 MHz, outputs to 33 MHz ([TT GPIO spec](https://tinytapeout.com/specs/gpio)) |

Your mentor's two buckets map onto A ("calculations") and C ("architecture"). B is missing, and it is exactly where NTT-SAA pays its price. D is missing too, and it decides which design wins when you stream data over the bus. The pitch is stronger if it names all four and says which one the design attacks.

## 2. What each paper actually fixes

The FIFO paper does address architecture. NTT-SAA does not address the math: it is also an architecture paper, and its arithmetic is the same trick the FIFO paper already uses. So the planned mapping "FIFO = architecture, NTT-SAA = math" does not hold as stated.

### Heidarpur et al., FIFO pipelined NTT multiplier (2501.11867v1.pdf)

- **What it is (verified):** one butterfly unit per NTT stage (log2 N units), with shift-register FIFOs between stages so each stage starts as soon as its operand pair exists (pp. 4–6, Fig. 4). Two coefficients enter per clock (p. 5).
- **What it fixes:** cost C. No RAM bank conflicts and no address logic; after the pipeline fills, one N-point polynomial multiply finishes every N/2 cycles (p. 6; 128 cycles at N=256, Table 2, p. 11).
- **What it costs (verified):** three NTT pipelines (two forward, one inverse, Fig. 1) plus multipliers for weighting and pointwise steps; 116 DSPs, 8,093 slices, 9 BRAMs on a Spartan-6 (Table 2). Stage buffers hold about N words per NTT (128 + 64 + … + 1 for N=256, pp. 9–10).
- **Its arithmetic (verified):** Karatsuba multiply plus a Barrett reduction specialised for M = 2^20 + 2^9 + 1, done with shifts and adds (pp. 7–8, Fig. 6).
- **Cautions:** this is an arXiv preprint, not peer reviewed. Table 2 has typos (q printed as "1,049,0890"). The register-count formula (Eq. 16) gives 22 for N=16 but the text counts 18 (p. 6). Two coefficients per cycle means the design needs about 42 bits of input per clock at q=1,049,089. The FIFO-between-stages idea is the classic pipelined FFT (delay-commutator) structure, so its novelty for your pitch is limited.

### Singh, Xu, Prasanna, NTT-SAA (10643295.pdf, HPEC 2025)

- **What it is (verified):** it rewrites an N-point NTT as a 2-D transform N = N1·N2, which becomes two matrix multiplications with a twiddle scaling between them, and runs them on a small systolic array (Sec. II-B, III, Fig. 1–3).
- **What it fixes:** cost C again. No long wires or shufflers between stages, so the clock goes up: 550 MHz in every configuration (Sec. VI-B, Table I).
- **What it costs:** cost B. A matrix multiply does far more multiplies than butterflies. For Kyber (N=256, 16×16) that is about N·(N1+N2) = 8,192 multiply-accumulates plus 256 scalings, against 1,024 butterfly multiplies for a full radix-2 NTT (896 for Kyber's 7-layer NTT). That is roughly 8× more multiplies (my arithmetic from Eq. 4 and 9). The cycle count shows it: 1,102 cycles versus 896 to 904 for two comparison designs (Table I). This is Ashwajit's "more cycles" point, and it is correct.
- **Its arithmetic (verified):** Barrett reduction with q and the Barrett constant written as sums of powers of two, so reduction is shifts and adds with no DSP blocks (Sec. IV-C). That is the same idea as Heidarpur's reduction. It is cited prior work, not the paper's contribution.
- **A genuinely reusable idea:** on-the-fly twiddle generation. Each cell keeps five registers and makes every twiddle it needs by multiplying, instead of reading a table (Sec. III-B). On Tiny Tapeout, where a twiddle ROM costs real area, this is worth borrowing.
- **Cautions:** NTT-SAA ran on a Virtex UltraScale+ while most competitors in Table I ran on older Virtex-7, Artix-7 and Spartan parts, so part of the 550 MHz lead comes from the newer chip family (inferred; the paper does not normalise for it). Its ATP lead for Kyber is 3,043 versus 3,269, about 7% (Table I). Kyber's prime 3329 has no 512th root of unity (3328 = 2^8·13), so a full 256-point negacyclic NTT is impossible for it; the paper says it folds negacyclic pre/post factors into the twiddle matrices (Sec. II-B) but does not say how it handles this for Kyber. Ask Ashwajit, since Ashwajit is the first author.

## 3. Is NTT-SAA the best way to fix the math?

No. Ashwajit's doubt is justified. On an ASIC capped at 66 MHz, NTT-SAA's only real gain (higher clock) is unusable, while its cost (about 5× to 8× more multipliers) stays. The real "math" lever is the modular reduction circuit, and the best choice there depends on the prime.

| Option | How it works | Hardware cost on ASIC | Best fit |
| --- | --- | --- | --- |
| Fermat-prime reduction (q = 257 = 2^8 + 1) | 256 ≡ −1 mod 257, so x mod 257 = (low 8 bits) − (high bits), then one correction | Cheapest: a subtractor and a mux, no multiplier for the reduction | Your recommended N=64, q=257 core |
| Shift-add Barrett for a sparse prime | Barrett, but q and the constant T are sums of a few powers of two, so the two extra multiplies become shifts and adds. Kyber: T = 5039 = 2^12 + 2^10 − 2^6 − 2^4 − 1 | Low: a handful of adders | One fixed prime such as 3329. This is what NTT-SAA and Heidarpur both use |
| K-RED (Longa and Naehrig 2016) | For q = k·2^m + 1 (3329 = 13·2^8 + 1), reduce with shifts and a small multiply by k; the extra factor k is folded into the twiddles | Low, similar to shift-add Barrett | Kyber-type primes; cited as \[10\] in the Heidarpur paper |
| Generic Barrett | Two extra full multiplies with constants loaded at run time | High: roughly 3 multipliers per modular multiply (NTT-SAA Sec. IV-C says up to 3× the DSPs) | Several moduli on one datapath |
| Generic Montgomery | Two extra multiplies; values live in "Montgomery form", and the conversion can hide inside the twiddles | High, similar to generic Barrett | Several moduli; common in software |
| Bit-serial Montgomery | One adder reused once per bit | Smallest area, but k+5 cycles per butterfly | Area-minimal multi-modulus; this is Tiny Tapeout #718 |
| NTT-SAA (systolic array) | Not a reduction method: a dataflow. Uses shift-add Barrett inside | More multipliers and about 5× to 8× more multiply operations per NTT | High-clock FPGAs |

**Checked facts for q = 257 (computed in Python):** 2 has order 16 mod 257, so for a 16-point cyclic NTT every twiddle is a shift. √2 ≡ 60 = 2^6 − 2^2 has order 32, so a 32-point cyclic NTT needs only shifts and one subtract. A 64-point cyclic NTT needs an order-64 root and a 64-point negacyclic one needs an order-128 root (for example 9 = 2^3 + 1), and most powers of those are not sparse. So at N = 64 you still need a small 9×9 constant or general multiplier for some twiddles; only every 8th twiddle (the powers of 2) is free.

**Which is better on ASIC (inferred, needs synthesis to confirm):** for one fixed prime, special-form reduction (Fermat for 257, shift-add Barrett or K-RED for 3329) beats generic Barrett or Montgomery, because it replaces two multipliers with a few adders. Generic Barrett or Montgomery only pays off if you need several moduli on one datapath. A one-day synthesis run of three reduction circuits in sky130 would turn this into a measured number, and that table would itself be good evidence for Suchet.

**Consequence for the pitch:** say "special-prime shift-add arithmetic" for the math side, not "NTT-SAA". Credit NTT-SAA for the on-the-fly twiddle idea instead.

## 4. Can the two papers be combined?

Not as "FIFO for architecture plus NTT-SAA for math": both are complete dataflows for the same job, so you would be running two architectures, not one architecture with better arithmetic. Three combinations do make sense.

1. **Recommended: FIFO streaming pipeline + special-prime arithmetic + NTT-SAA's on-the-fly twiddles.** Keep Heidarpur's "start each stage as soon as data arrives" pipeline, use Fermat or shift-add reduction in every butterfly, and replace twiddle ROMs with NTT-SAA-style generators (a few registers and a multiply per stage). Every piece is borrowed and credited, but the combination, sized for a bus-starved ASIC, is yours. This matches what Suchet described.
2. **ASIC-specific twist on the FIFO.** Heidarpur's FIFOs are shift registers, so every stored word moves every clock. A ring buffer in latch RAM with read and write pointers stores the same data, moves only the words in use, and latches are smaller than flip-flops. This should cut both area and switching energy (inferred; measure it).
3. **2-D ("four-step") NTT built from small pipelined NTTs.** Split N = N1·N2 like NTT-SAA, but do each small NTT with a butterfly pipeline instead of a matrix multiply. This keeps butterfly operation counts, but needs a transpose buffer of N words between the halves, which is the on-chip memory you are trying to avoid. It is also well-known in FFT literature, so it is weaker as a novelty claim.

One more design point falls out of section 5: Heidarpur's pipeline takes two coefficients per clock, but the Tiny Tapeout bus delivers under one 9-bit coefficient per clock. So, streamed, that pipeline sits idle more than half the time. There are two ways to respond. (a) Keep it: streamed, it is no slower than any alternative, and it is the design whose full speed on-chip memory unlocks (2.25×, section 5). (b) Use a pipeline that takes one coefficient per clock (a "single-path delay feedback", SDF, pipeline): same streamed speed, probably less area, but its peak is only 3 butterflies per clock, so on-chip memory would add just 1.1×. Which wins on throughput per area is a synthesis question; for the "value of on-chip memory" story, (a) is stronger. If you pick (b), its radix-2² form should need general multipliers in only about half the stages (inferred from the FFT case); the other stages multiply by a 4th root of unity, which for q = 257 is 16 = 2^4, a plain shift (checked: 16² = 256 ≡ −1 mod 257).

## 5. Proving value without on-chip memory

Suchet's request can be met with a standard tool called a roofline model, backed by a cycle-accurate simulation. The argument is: the chip as taped out is limited by the bus, the model shows exactly how much faster it would run if data stayed on chip, and the simulation proves the model's cycle counts are real.

**Bus facts (verified):** 8 input pins, 8 output pins, 8 bidirectional pins. Inputs are rated to 66 MHz and outputs to 33 MHz ([GPIO spec](https://tinytapeout.com/specs/gpio), [clock spec](https://tinytapeout.com/specs/clock/)). The model below assumes a 33 MHz clock and one byte in plus one byte out per clock. That is an assumption: the real rate depends on how the demo board's RP2040 feeds the pins, which you should measure.

**Model results for N = 64, q = 257** (one NTT = 192 butterflies; one polynomial = 72 bytes packed, so 72 clocks to load):

| Design | Butterfly units | Clocks per NTT, compute only | Clocks per NTT, streamed over bus | NTTs per second, streamed | NTTs per second, data on chip | Butterfly units busy when streamed |
| --- | --- | --- | --- | --- | --- | --- |
| Iterative, 1 butterfly | 1 | 192 | 192 | 172,000 | 172,000 | 100% |
| NTT-SAA, 2×4 array | 8 multiply cells | 156 | 156 or worse | 212,000 | 212,000 | 15% (useful work) |
| SDF pipeline, 1 coefficient per clock | 6 | 64 | 72 | 458,000 | 516,000 | 44% |
| FIFO pipeline (Heidarpur-style), 2 per clock | 6 | 32 | 72 | 458,000 | 1,031,000 | 44% |

NTT-SAA's 156 clocks come from its own Eq. 10 with N1 = N2 = 8 and a 4-stage cell (the same formula reproduces its 1,102-clock Kyber figure exactly). It is "or worse" when streamed because its tiled mode reads the input more than once and streams the middle result out and back (Sec. III-B), which on Tiny Tapeout means extra bus traffic (inferred).

*Chart: Over the bus, the pipeline is held to 2.7 of its 6 butterflies per clock; keeping data on chip frees it (Model computed for this doc (Python), N = 64, q = 257; bus rate assumes 8 input pins at 1 byte per clock)*

**How to read it.** A design can never go above its own flat line (its compute peak) or above the sloped bus line. Streaming single NTTs gives 2.67 butterflies per byte, so any design that can do more than 2.67 per clock is wasted. If one operand stays on chip, as the secret does in ML-KEM, a polynomial multiply does 6.2 butterfly-equivalents per byte and the FIFO pipeline reaches its full 6. That 2.25× gap (6 ÷ 2.67) is the mathematical value of on-chip memory for this design.

**How to make it credible.**

1. Write the RTL so it can run in both modes: data streamed over the pins, and data preloaded into a simulated on-chip buffer.
2. Simulate both with Verilator or cocotb and report clock counts from the simulation, not from formulas. The table above becomes measured.
3. Check every output against a Python reference NTT, so correctness is shown too.
4. Take area from the OpenLane/LibreLane report of the real Tiny Tapeout build. Add the area of the missing buffer from the latch-RAM figure you measure, or from an IHP SRAM macro if you target IHP.
5. Plot the measured points on this roofline. If silicon comes back, measure the streamed mode on the board and show it lands on the bus line.

**One honest limit.** For ML-KEM's matrix-vector step, the public matrix A is fresh data each time. If A comes over the bus, the work per byte stays low (only a pointwise multiply per coefficient), and on-chip memory for s alone does not fix that. Only generating A on chip, which needs Keccak, does. This matches the earlier use-case note that the NTT unit is a second accelerator after Keccak.

## 6. Which metric to shine on

Shine on throughput per area: NTTs per second per tile, at the Tiny Tapeout clock. Both halves of it can be measured exactly before silicon (clocks from simulation, area from the layout report), and it rewards the right thing for a tiny, bus-starved chip. Report it in two regimes, streamed (what silicon does) and data-on-chip (emulated).

| Metric | Verdict | Why |
| --- | --- | --- |
| Fmax (top clock speed) | Weakest | Tiny Tapeout caps inputs at about 66 MHz and outputs at 33 MHz ([clock spec](https://tinytapeout.com/specs/clock/)). A 9-bit butterfly meets that easily in sky130, so a higher internal Fmax buys nothing. This was NTT-SAA's main win, which is why it does not transfer |
| Area alone | Weak | Tiny Tapeout #718 already fits a full multi-modulus butterfly in 1 tile ([project page](https://tinytapeout.com/chips/ttsky26c/718)). Being small is not new |
| Energy or performance per watt | Medium, simulation only | I could not confirm a way to measure one design's power on a shared Tiny Tapeout chip, so this would rest on tool estimates. The operation-count argument is solid, though: at N = 64 a 2-D matrix-multiply NTT does about 1,088 multiplies against 192 butterflies, so roughly 5.7× the arithmetic energy (computed from NTT-SAA Eq. 4) |
| Throughput per area | Strongest | Exact inputs, fair across designs in the same flow, and it is where a streaming pipeline should beat the iterative baseline. Use energy per NTT as the supporting second metric |

**Rough numbers (estimates, not measured):**

- Tiny Tapeout #718, same process: per butterfly it loads 9 bytes, computes 17 clocks (ML-KEM), and unloads 6 bytes, so at least about 32 clocks. At its 28 MHz that is at most about 875,000 butterflies per second, or about 4,600 64-point NTTs per second in 1 tile. It handles 24-bit multi-modulus values, so the comparison is not like for like; say so if you use it.
- Your streamed pipeline (section 5): about 458,000 NTTs per second at 33 MHz. If it takes 5 to 8 tiles (a guess with ±50% error; the sizing note put the iterative design near 4 tiles), that is about 57,000 to 92,000 NTTs per second per tile.
- The iterative baseline: about 172,000 NTTs per second in about 4 tiles, so about 43,000 per tile.

**The key point to verify by synthesis.** An iterative NTT and a FIFO pipeline both need about N words of storage (Heidarpur makes the same observation, p. 11). Storage dominates area on Tiny Tapeout, so the pipeline's extra butterflies may cost little while giving 2.7× the streamed throughput. If synthesis confirms that, it is your "shines" result. If the butterflies turn out to dominate area, the claim weakens, and you will know before committing.

**How to phrase the novelty honestly.** Not "fastest NTT" (FPGA designs at 550 MHz beat any Tiny Tapeout design in absolute speed). Instead: "the highest throughput per area for an NTT on an open-source 130 nm flow, with a model showing what on-chip memory adds". This is a Pareto point: no other design you compare against is both smaller and faster. Before claiming it, search for published sky130 or GF180 NTT designs; I only checked Tiny Tapeout #718.

## 7. Glossary

| Term | Plain meaning |
| --- | --- |
| FFT | Fast Fourier Transform: a fast way to turn a list of N numbers into its frequency components, in about N·log2(N) steps instead of N² |
| NTT | Number Theoretic Transform: the same algorithm, but all arithmetic is done with whole numbers modulo a prime q instead of complex numbers. No rounding error |
| Modulus q, prime | The number you wrap around at (like a clock wraps at 12). Example: in mod 257 arithmetic, 256 + 2 = 1 |
| Fermat prime | A prime of the form 2^k + 1, such as 257. Arithmetic mod these is cheap in hardware because 2^k ≡ −1 |
| Root of unity | A number ω with ω^N ≡ 1 mod q, and no smaller power equal to 1. The NTT needs one for its size N |
| Twiddle factor | The powers of ω that the transform multiplies by. Stored in a table or generated on the fly |
| Butterfly | The basic NTT step: take two values a and b and a twiddle w, output a + w·b and a − w·b (mod q). A 64-point NTT has 192 of them |
| Stage (layer) | One pass of N/2 butterflies. An N-point NTT has log2(N) stages |
| Cyclic vs negacyclic | Two ways polynomial products wrap around. Crypto uses negacyclic (x^N = −1), which needs a root of order 2N |
| Polynomial multiplication | The real job: NTT both inputs, multiply pointwise, inverse NTT. Turns N² work into about N·log2(N) |
| Modular reduction | Turning a big product back into the range 0 to q−1. The expensive part of modular math |
| Barrett reduction | Reduction using a precomputed constant so division becomes multiply and shift |
| Montgomery reduction | Reduction that works on numbers kept in a scaled form, trading division for multiplies and shifts |
| K-RED | A reduction trick for primes of the form k·2^m + 1, like 3329 = 13·2^8 + 1 |
| Shift-add (sparse constant) | Multiplying by a constant like 2^12 + 2^10 − 2^6 with wiring and adders instead of a multiplier |
| Karatsuba | Splitting one big multiply into three smaller ones; used by Heidarpur to shorten the critical path |
| Datapath / dataflow | The hardware the numbers flow through, and the order in which they move |
| Pipelining | Splitting work into stages with registers in between, like an assembly line. Each stage works on a different item at once |
| FIFO | First-in, first-out buffer. Here, a delay line that holds values until their butterfly partner arrives |
| Shift register vs ring buffer | Two ways to build a FIFO: move every value each clock, or leave values in place and move read/write pointers |
| SDF / MDC pipeline | Classic pipelined FFT layouts. SDF takes 1 value per clock; MDC (multi-path delay commutator) takes 2 or more. Heidarpur's is MDC-like |
| Systolic array | A grid of identical small cells, each passing data to its neighbour every clock. Good wires, regular layout. NTT-SAA uses one |
| 2-D (four-step) NTT | Splitting an N-point NTT into small row and column NTTs, N = N1·N2 |
| Critical path | The slowest chain of logic between two registers. It sets Fmax |
| Fmax | The highest clock frequency the circuit can run at |
| Clock cycle (clock) | One tick of the clock. At 33 MHz, about 30 ns |
| Latency | Time from first input to last output for one job |
| Throughput | Jobs finished per second once the pipeline is full |
| ATP (area-time product) | Area times latency. Smaller is better. NTT-SAA's main comparison metric |
| Area, cells, tiles | Chip area. Cells are standard logic gates and flip-flops; a Tiny Tapeout tile is about 160 × 100 µm |
| Flip-flop vs latch | Two kinds of 1-bit storage cell. Latches are smaller; flip-flops are easier to time |
| SRAM | Dense memory built from a special macro block. Much smaller per bit than flip-flops. Most Tiny Tapeout designs build memory from flip-flops or latches instead; the earlier sizing note says IHP shuttles offer SRAM macros (not rechecked today) |
| On-chip vs off-chip memory | Data kept inside your design vs fetched over the pins each time |
| LUT, DSP, BRAM, slice | FPGA resources: lookup tables (logic), hard multiplier blocks, block RAM, and a group of LUTs. FPGA counts cannot be compared directly with ASIC area |
| FPGA vs ASIC | Reprogrammable chip vs a chip whose circuit is fixed when made. Tiny Tapeout is ASIC |
| I/O bound vs compute bound | Waiting on data to arrive vs waiting on arithmetic to finish |
| Bandwidth | Bytes per clock or per second the pins can move |
| Arithmetic intensity | Work done per byte moved. Low means I/O bound |
| Roofline | A chart of the two limits (compute peak and bandwidth × intensity); the lower one is what you get |
| Pareto point (frontier) | A design that no other design beats on every metric at once |
| Cycle-accurate model / emulation | A simulation that reproduces exactly how many clocks the hardware takes |
| Verilator, cocotb | Free tools: a fast Verilog simulator, and a Python testbench framework |
| ML-KEM, ML-DSA, FN-DSA | The NIST post-quantum standards for key exchange and signatures; all use NTTs (q = 3329, 8380417, 12289) |
| Keccak | The hash function inside SHA-3; it dominates ML-KEM run time on small CPUs |

## 8. Draft one-pager for Suchet

This is a starting draft in your voice. Numbers marked "model" become measured once the RTL simulates. Edit freely.

**Why build a streaming, special-prime NTT unit for Tiny Tapeout?**

**Problem.** Post-quantum standards (ML-KEM, ML-DSA, FN-DSA) all rely on the Number Theoretic Transform, and small RISC-V microcontrollers spend real time on it. On a tiny chip, an NTT accelerator faces four costs: the cost of each modular multiply, the number of multiplies, moving and storing data between stages, and moving data on and off the chip. On Tiny Tapeout the last two dominate: storage is expensive per bit, and the pins deliver about one byte per clock.

**Idea.** Combine three published ideas into a design sized for this setting:

1. A FIFO streaming pipeline, after Heidarpur et al. (2025), so each NTT stage starts as soon as its data arrives, with no memory conflicts and roughly the same storage as a simple one-butterfly design.
2. Special-prime arithmetic: with q = 257 = 2^8 + 1, modular reduction is one subtraction and many twiddles are plain shifts, so the arithmetic is nearly multiplier-free.
3. On-the-fly twiddle generation, after Singh et al. (NTT-SAA, HPEC 2025), so no twiddle ROM is needed.

The pipeline keeps Heidarpur's two coefficients per clock: streamed over the bus it is limited like any design, but with data on chip it runs at full speed, which is what makes the on-chip memory argument below work.

**Why not simply use NTT-SAA?** NTT-SAA's systolic array wins on FPGA by raising the clock to 550 MHz, but it does about 5.7× more multiplies than butterflies at N = 64. Tiny Tapeout caps the clock near 66 MHz, so the gain disappears and the extra work stays.

**Where it shines.** Throughput per area, in NTTs per second per tile. Model: about 458,000 64-point NTTs per second streamed at 33 MHz, 2.7× a one-butterfly design with similar storage. Target: beat the iterative baseline and Tiny Tapeout #718 on NTTs per second per tile, measured in the same sky130 flow.

**What on-chip memory would add, proven without it.** A roofline model shows that streaming one NTT gives 2.67 butterflies of work per byte, so the bus holds the pipeline to 2.7 of its 6 butterflies per clock. Keeping one operand on chip (as ML-KEM does with its secret) raises this to 6.2 per byte and frees the full 6, a 2.25× gain. We will show this with a cycle-accurate simulation that runs the same RTL in both modes, checked against a Python reference.

**Deliverables.** RTL with streamed and preloaded modes; simulation results and area from the Tiny Tapeout flow; a roofline plot of measured points; a taped-out streamed version if area allows.

**Risks.** If butterflies, not storage, dominate area, the throughput-per-area lead shrinks; a first synthesis run settles this early. Bus speed depends on the demo board and must be measured.

## 8b. Contributions section (for Ashwajit)

Paste-ready, about a third of a page, in the PQShield paper's format (choice, then the bottleneck it removes and the metric it moves). The opening sentence is the link Ashwajit asked for between "maximise throughput" and the design choices.

**Contributions.** On Tiny Tapeout, the pins cap a streamed NTT at about 2.7 butterflies per clock whatever the compute. We therefore maximise NTTs per second per tile by removing area the bus cap would leave idle, while keeping compute headroom that on-chip memory could use.

- **One unified streaming pipeline instead of three.** We cut the FIFO multiplier of Heidarpur et al. (two forward NTT pipelines and one inverse) down to a single radix-2 delay-commutator pipeline. Following Kundi et al. (PQShield, 2024), one Cooley-Tukey-only butterfly per stage serves both the forward and the inverse NTT. Since the bus cannot feed more than one pipeline, this removes about two thirds of the butterfly and buffer area (estimate) with no loss of streamed throughput.
- **Fermat-prime arithmetic (q = 257).** Because 2^8 ≡ −1 mod 257, modular reduction becomes one subtraction and a correction, replacing the Barrett chains used by both reference designs. One in eight twiddles becomes a plain shift. This attacks cost per operation and shrinks every butterfly.
- **ROM-free twiddle factors.** We adapt NTT-SAA's on-the-fly twiddle generation from systolic cells to pipeline stages: each late stage keeps a running twiddle and its step, while small early stages keep a few constants. This removes the twiddle tables (eight ROMs in PQShield's design; about 576 bits at N = 64, as much as the data buffers).
- **Latch ring buffers for the delay lines.** We build the commutator buffers (about N words in total) as latch-based ring buffers with pointers, not shift registers. Latches are smaller than flip-flops, and only the words being written or read switch, so area per stored bit and switching energy both fall.
- **A preload mode for evaluating on-chip memory.** The same RTL runs streamed (as taped out) or with operands preloaded (on-chip memory emulated). This turns the modelled 2.25× on-chip-memory gain into a measured, cycle-accurate number.

**What is borrowed and what is new (for you, not for the page):** the pipeline is the classic delay-commutator design (Heidarpur; PQShield's unified version), Fermat reduction is a long-standing number-theoretic-transform trick, and twiddle generation comes from NTT-SAA. What is new is sizing all of them for a bus-capped 130 nm tile budget, carrying twiddle generation over to a pipeline, and the latch ring buffer. Three claims still need synthesis before you state them as fact:

1. "About two thirds" assumes the three pipelines are about equal in size.
2. A constant twiddle table synthesises to logic, not stored bits, and may come out smaller than a generator with its own multiplier. Compare both; that is why the bullet keeps constants in the small stages.
3. A ring buffer needs a read multiplexer, so it only beats a shift register in the larger stages.

**Small fixes for the current one-pager:**

- "Streaming NTTs gives us 2.7 butterflies per byte" should read "Streaming one NTT gives 2.67 butterflies of work per byte, which holds the pipeline to about 2.7 butterflies per clock."
- The last sentence should say the pipeline reaches its full 6 butterflies per clock only when one operand is kept on chip, and that this is shown in simulation.
- "Bus delays cannot be overcome via any means" is too strong. Keeping data on chip overcomes them; that is the point of the roofline.
- Cite the PQShield paper as prior art for the pipeline, so the FIFO architecture itself is not read as your claimed novelty.

## 9. Open questions and sources

**Open questions, in order of impact:**

- [ ] Synthesize one q = 257 butterfly and a 64-word latch buffer in sky130 to learn whether storage or butterflies dominate area. This decides the main claim.
- [ ] Measure the real bus rate from the demo board's RP2040 into the design.
- [ ] Ask Ashwajit how NTT-SAA handles Kyber's missing 512th root of unity, and whether the 550 MHz figure was compared on the same FPGA family.
- [ ] Search for published sky130 or GF180 NTT designs before claiming a Pareto point.
- [ ] Confirm whether per-design power can be measured on a Tiny Tapeout chip; if not, keep energy as a simulation estimate.

**Sources:**

- Singh, Xu, Prasanna, "NTT-SAA: Exploring NTT Acceleration with 2-D Systolic Array Architecture on FPGAs", IEEE HPEC 2025, DOI 10.1109/HPEC67600.2025.11196564 (project file 10643295.pdf)
- Heidarpur, Mirhassani, Chang, "A Fully Pipelined FIFO Based Polynomial Multiplication Hardware Architecture Based On Number Theoretic Transform", arXiv:2501.11867v1, 2025 (project file 2501.11867v1.pdf). Kundi, Bermudo Mera, Strub, Hutter, "High-Performance NTT Hardware Accelerator to Support ML-KEM and ML-DSA", ASHES 2024, DOI 10.1145/3689939.3695785 (PQShield; shared by Ashwajit)
- Longa and Naehrig, "Speeding up the Number Theoretic Transform for Faster Ideal Lattice-Based Cryptography", CANS 2016 (K-RED; reference \[10\] in the Heidarpur paper; not opened directly)
- [Tiny Tapeout GPIO spec](https://tinytapeout.com/specs/gpio)
- [Tiny Tapeout clock spec](https://tinytapeout.com/specs/clock/)
- [Tiny Tapeout SKY26c #718, Crypto-Agile NTT Butterfly](https://tinytapeout.com/chips/ttsky26c/718)
- Modular-arithmetic facts (root orders for 257 and 3329, √2 ≡ 60, Barrett constant 5039) and the cycle model: computed in Python for this doc
