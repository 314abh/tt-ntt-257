# Sizing an NTT accelerator for Tiny Tapeout

Dec 9, 2026 · @Abhigyan Kumar

## Summary

Build an N = 64, q = 257 negacyclic NTT (polynomial multiply mod x^64 + 1) with one pipelined butterfly and in-place latch memory, and plan for about 4 Tiny Tapeout tiles, budgeting up to 8. It is a real Kyber-shaped design at a quarter of the size, and it fits with margin. Kyber's own N = 256, q = 3329 is a stretch goal at roughly 12 to 18 tiles on SkyWater, or about 8 on IHP using its SRAM macro.

The papers' FPGA designs do not transfer as-is. Both buy speed with many multipliers and lots of flip-flops, which FPGAs give you for free but Tiny Tapeout charges for by area. Tiny Tapeout's 24 IO pins also feed data in far slower than those designs can consume it. Every area figure below comes from my own rough model (marked as a guess), good to about plus or minus 50%. Synthesis will give the real number.

## Primer: how chip area is measured

A chip's cost is set mostly by its area. Everything you design gets turned into small standard pieces, laid out flat, and wired together, so "will it fit" means "is the total area of those pieces plus their wiring smaller than the space I paid for".

- **Standard cell.** A pre-drawn building block from the foundry's library, such as a NAND gate, an inverter, a full adder or a flip-flop. Your Verilog is synthesized into a list of these cells (the netlist), then placed and routed. You never draw transistors yourself.
- **Gate count or cell count.** The number of standard cells in your design. "Gate equivalents" normalises this to the size of a 2-input NAND, so a flip-flop counts as about 5 to 6 gates. Tiny Tapeout quotes about 1,000 gates per tile.
- **um^2 (square micrometres).** The real unit of area. One micrometre is a thousandth of a millimetre. On SkyWater 130 nm, a 2-input NAND is about 3.75 um^2, a full adder about 20 to 24 um^2 and a flip-flop about 20 um^2.
- **Tile.** Tiny Tapeout's unit of purchase: a rectangle about 160 x 100 um, so about 16,000 um^2. You can buy several tiles joined into one larger block, such as 2x2 or 8x2.
- **Utilization.** The share of your tile actually covered by cells. The rest is needed for wires to route between cells. Real designs land around 40% to 70%; push past that and the router fails. This model assumes 60%, so about 9,600 um^2 of cells per tile.
- **Flip-flop (DFF) storage.** Each stored bit is one flip-flop, plus multiplexers to read it out. It is fast and simple but large: Tiny Tapeout's rule of thumb is about 320 flip-flops per tile, or around 300 usable bits once you add the read logic.
- **Latch storage.** A latch is roughly half a flip-flop, so latch-based RAM holds more: up to about 512 bits per tile has been reported.
- **SRAM macro.** A pre-made, densely packed memory block. It is 5 to 15 times denser than flip-flops, but only IHP shuttles offer one that is usable in Tiny Tapeout today. SkyWater's macros are much less dense.
- **ROM in logic.** Constants such as twiddle factors can be synthesized straight into gates. This is usually cheaper than storing them in flip-flops, because the tools simplify the logic. I assume about 3 times denser than flip-flops (a guess).
- **IO pins.** The wires that connect your design to the outside world. Tiny Tapeout gives each project 8 inputs, 8 outputs and 8 bidirectional pins, plus clock and reset. Every coefficient must squeeze through these.
- **Clock.** How many steps per second your circuit takes. A design must finish its slowest path (the critical path) within one clock period. Tiny Tapeout designs run up to about 50 to 66 MHz. A 12 x 12 multiplier plus reduction needs 2 to 3 pipeline stages to meet that (a guess).

### Why a full NTT may not fit

An NTT needs three things: multipliers, memory for N coefficients, and twiddle factors. The multiplier dominates logic area and grows with the square of the bit width. Memory grows linearly with N times the bit width, and at Kyber size (256 x 12 = 3,072 bits) memory alone needs 6 to 10 tiles. FPGAs hide both costs because they ship with free DSP multiplier blocks and block RAM, which is why papers report "0 BRAM" or "8 DSP" as if they cost little. On Tiny Tapeout, every multiplier bit and every stored bit is paid for in tiles.

## Tiny Tapeout limits (as of December 2026)

The numbers below come from Tiny Tapeout's own pages. The tile size and gate figure are stated for TT04 to TT10 on SkyWater 130 nm. Later shuttles may differ, so check the datasheet for the shuttle you pick.

| Limit | Value | Source |
| --- | --- | --- |
| Tile size | About 160 x 100 um (about 16,000 um^2) | [FAQ](https://tinytapeout.com/faq/) |
| Logic per tile | About 1,000 gates | [FAQ](https://tinytapeout.com/faq/) |
| Flip-flops per tile | About 320 (fewer if logic shares the tile) | [Memory](https://tinytapeout.com/specs/memory/) |
| Latch RAM per tile | Up to about 512 bits | [Memory](https://tinytapeout.com/specs/memory/) |
| IHP SRAM macro | 1024 x 8 in 2 tiles; 256 x 8 in 2 tiles (IHP only) | [Memory](https://tinytapeout.com/specs/memory/) |
| IO pins | 8 in, 8 out, 8 bidirectional, plus clk and rst\_n | [GPIO](https://tinytapeout.com/specs/gpio/) |
| IO speed | Inputs 66 MHz, outputs 33 MHz (SkyWater) | [GPIO](https://tinytapeout.com/specs/gpio/) |
| Core clock | About 50 to 66 MHz | [Clock](https://tinytapeout.com/specs/clock/), [FAQ](https://tinytapeout.com/faq/) |
| Design height | Up to 4 tiles high since TTSKY25a | [News](https://tinytapeout.com/news/sky130-confirmed/) |
| Price | About 50 EUR per tile on TTIHP25b; current prices vary by shuttle | [Customer FAQ](https://docs.google.com/document/d/12KPutDPBst7FF0ncB1qyxErDYeATmXoQLGjRq38dfjU/mobilebasic) |

The open shuttles listed on [tinytapeout.com](https://tinytapeout.com/) today are GF26c and GF26e on GlobalFoundries 180 nm. A 180 nm process makes cells roughly twice the area of 130 nm ones, so the tile counts below would grow unless GF tiles are larger. I could not confirm GF tile size or current prices from the pages; the [calculator](https://app.tinytapeout.com/calculator) has them.

## Area estimates by N and modulus

At N = 64 a whole polynomial multiplier fits in about 4.5 tiles; at N = 256 memory alone takes over half the budget. All figures are my guesses from a simple model on SkyWater 130 nm, good to about plus or minus 50%.

Model assumptions (all guesses): a w x w multiplier costs 25 x w^2 um^2; reduction for a low-weight prime (257, 3329, 7681) done with shifts and adds costs 150 x w um^2; a generic Barrett reduction costs two more multipliers; each modular add or subtract costs 70 x w um^2; storage uses Tiny Tapeout's per-tile rules (about 300 DFF bits, 500 latch bits, 900 ROM bits per tile); control and the bus to the RISC-V add 1 tile.

### Building blocks

- **One butterfly** (modular multiply, modular add, modular subtract, pipeline registers): 0.26 tiles at 5 bits, 0.56 at 9 bits, 0.84 at 12 bits (q = 3329 with shift-add Barrett). With a generic Barrett reduction at 12 bits it grows to about 1.5 tiles, which is why picking a low-weight prime matters.
- **Twiddle factors as ROM:** N x w bits, from 0.09 tiles at N = 16 to 3.4 tiles at N = 256. Kyber needs only 128 twiddles, about 1.7 tiles. Generating them on the fly with one extra multiplier costs about 0.6 to 0.8 tiles regardless of N.

### Whole designs in tiles

| N | q (bits) | Negacyclic? | Coefficient bits | Iterative, 1 bank (one NTT) | Iterative, 2 banks (full a x b) | Same, flip-flop RAM | Butterfly ops per NTT |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 16 | 17 (5) | No, cyclic only | 80 | 1.5 | 1.7 | 1.9 | 32 |
| 32 | 97 (7) | No (N = 16 is) | 224 | 2.1 | 2.5 | 3.1 | 80 |
| 64 | 257 (9) | Yes | 576 | 3.3 | 4.5 | 6.0 | 192 |
| 128 | 257 (9) | Yes | 1,152 | 5.1 | 7.4 | 10.5 | 448 |
| 256 | 3329 (12) | Kyber's 7-layer form | 3,072 | 11.4 | 17.5 | 25.7 | 896 |
| 256 | 7681 (13) | Yes | 3,328 | 12.3 | 19.0 | 27.8 | 1,024 |

"Iterative" means one butterfly reused for every stage, with coefficients read from and written back to the same memory. One bank holds one polynomial; two banks let the chip compute NTT(a), NTT(b), the pointwise product and the inverse NTT without shipping data back out. "Negacyclic" (multiplication mod x^N + 1, as in Kyber) needs 2N to divide q - 1; q = 257 allows it up to N = 128.

On IHP, two 256 x 8 SRAM macros (4 tiles) could replace the 6 tiles of latch RAM at N = 256, bringing a one-bank Kyber NTT to about 8 tiles. Integrating those macros is not trivial, per Tiny Tapeout's own notes.

### Time and IO

One butterfly per clock at 50 MHz takes 3.8 us for an N = 64 NTT and about 18 us for Kyber's 896 butterflies. Loading the data costs about the same: 64 coefficients of 9 bits is 128 bytes over an 8-bit bus, or 64 cycles if you use both the 8 input and 8 bidirectional pins. So a single butterfly already keeps pace with the pins; more butterflies would mostly wait for data.

## How the two papers map to an ASIC

Neither paper's full architecture is a good fit for Tiny Tapeout, but each has one idea worth keeping. Both use many multipliers to go fast, and both assume data arrives far faster than 24 pins can deliver it.

### NTT-SAA (Singh, Xu, Prasanna, HPEC 2025)

This is 10643295.pdf. It splits N = N1 x N2 and computes the NTT as two matrix multiplications on a grid of identical cells (a systolic array). Each cell holds a modular multiplier, a modular adder, an accumulator, a result register and five twiddle registers.

- **Their Kyber result:** a 2 x 4 array (8 cells) at 550 MHz, using 8 DSPs, 1,804 LUTs, 2,144 flip-flops and no BRAM, with an NTT in 1,102 cycles (2.0 us). The 2,144 flip-flops alone would fill about 7 tiles by Tiny Tapeout's 320-per-tile rule.
- **On Tiny Tapeout:** the same 8-cell array plus a coefficient buffer comes to about 20 tiles at N = 256 (guess). A full 16 x 16 array (Case I) would be over 200 tiles.
- **Why it costs more here:** the matrix form does about N x (N1 + N2) multiplies, 8,192 at N = 256, against 1,024 for a butterfly NTT. On an FPGA those multiplies run on spare DSP blocks at high clock rates. On an ASIC each one costs area, and the clock is capped near 50 to 66 MHz.
- **Keep:** the shift-and-add Barrett reduction for q = 3329 (q = 2^11 + 2^10 + 2^8 + 1), which removes two of the three multipliers in reduction. Also keep their on-the-fly twiddle generation, which stores five values instead of a whole table.

### Fully pipelined FIFO multiplier (Heidarpur, Mirhassani, Chang, 2025)

This is 2501.11867v1.pdf. It chains log2 N butterflies, one per stage, with shift-register FIFOs between stages holding coefficients until their partner arrives. That is a single-path delay-feedback style pipeline. Each NTT needs N + 2 log2 N - 2 registers, and a full multiplier uses three NTT engines (two forward, one inverse).

- **Their result:** N = 256, a 21-bit modulus (1,049,089), on a Spartan-6: 8,093 slices, 116 DSPs and 9 BRAMs, one polynomial product every 128 cycles at 234 MHz (0.56 us).
- **On Tiny Tapeout:** one NTT engine at N = 256, q = 3329 is about 18 tiles (guess); the three-engine multiplier is three times that. It also wants two coefficients per clock, 24 bits for q = 3329, against 16 input pins. So the pipeline would sit idle about a third of the time waiting for data.
- **Keep:** the FIFO idea itself. Shift registers need no address decoder, so they are the cheapest flip-flop storage. A scaled-down version (N = 16, q = 97, negacyclic, 7-bit) is about 3 tiles and is a faithful small copy of this paper if you want to replicate a published design.

### What fits instead

The area-efficient choice on an IO-limited chip is the classic iterative design: one pipelined butterfly, coefficients in latch RAM, twiddles in ROM. It does the minimum number of multiplies, and its speed already matches what the pins can deliver.

## Recommendation

Target N = 64, q = 257, negacyclic, iterative with one butterfly, on 4 tiles (2x2), with 8 tiles (4x2) as the fallback if routing fails.

- **Why q = 257.** It is a Fermat prime (2^8 + 1), so reducing a product is one subtraction: split x into high and low bytes and compute low - high. That makes the butterfly about half a tile. It supports negacyclic NTTs up to N = 128, so the design does the same kind of math as Kyber (multiplication mod x^N + 1). Its primitive root is 3.
- **Why N = 64.** Two coefficient banks (576 bits each) fit in latch RAM, so the chip can do a full polynomial product on its own: load a and b, run two NTTs, multiply pointwise, run the inverse NTT and read out c. That is about 4.5 tiles in my model, so 4 tiles is tight and 8 is comfortable.
- **Speed.** About 3.8 us per NTT at 50 MHz, and roughly 20 us (about 1,000 cycles) for a full product including load and unload. That is fast enough to beat a software NTT on a small RISC-V core, which is the demonstration that matters.
- **Interface to the off-chip RISC-V.** An 8-bit parallel bus with a handshake on the bidirectional pins, plus a few command bits on the inputs (load, start NTT, start INTT, pointwise, read). Coefficients go in as two bytes each. SPI would save pins but is about 8 times slower.

### Tradeoffs between the options

| Option | Tiles (guess) | What it shows | Main risk |
| --- | --- | --- | --- |
| N = 16, q = 97, Heidarpur-style FIFO pipeline | 3 | A faithful scaled copy of a published design | Too small to look like real cryptography |
| **N = 64, q = 257, iterative, 2 banks (recommended)** | 4 to 8 | Full negacyclic polynomial multiply on chip | 4 tiles may not route; Fermat-prime reduction does not carry over to q = 3329 |
| N = 128, q = 257, iterative, 2 banks | 8 | Same, at half of Kyber size | Memory is 60% of the area |
| N = 256, q = 3329, iterative, 1 bank (Kyber) | 12 to 18 on SkyWater, about 8 on IHP with SRAM | Real Kyber NTT | Cost, routing, and SRAM integration on IHP |

If you want the design to grow into Kyber later, use q = 3329 with the NTT-SAA shift-add Barrett reduction even at small N. Kyber's q works for a cyclic NTT up to N = 256, and the butterfly (0.84 tiles) would carry straight over. The price is about 0.3 tiles more than q = 257.

## Open questions and next steps

- [ ] Pick a shuttle. The open ones today are GF180 (GF26c, GF26e), where cells are bigger; IHP is the only one with a usable SRAM macro.
- [ ] Check the per-tile price and allowed sizes for that shuttle in the [calculator](https://app.tinytapeout.com/calculator).
- [ ] Decide q = 257 (smallest) or q = 3329 (carries over to Kyber).
- [ ] Write the butterfly in Verilog and synthesize it with the Tiny Tapeout flow to replace these guesses with real cell counts. This is the single most useful next step.
- [ ] Decide how the RISC-V reaches the chip: through the demo board's RP2040, a separate microcontroller, or an FPGA soft core.

## Sources

- Singh, Xu, Prasanna, "NTT-SAA: Exploring NTT Acceleration with 2-D Systolic Array Architecture on FPGAs", HPEC 2025: 10643295.pdf
- Heidarpur, Mirhassani, Chang, "A Fully Pipelined FIFO Based Polynomial Multiplication Hardware Architecture Based On Number Theoretic Transform", 2025: 2501.11867v1.pdf
- Tiny Tapeout [FAQ](https://tinytapeout.com/faq/), [Memory](https://tinytapeout.com/specs/memory/), [GPIO](https://tinytapeout.com/specs/gpio/), [Clock](https://tinytapeout.com/specs/clock/), [4-tile-high designs](https://tinytapeout.com/news/sky130-confirmed/), [Customer FAQ](https://docs.google.com/document/d/12KPutDPBst7FF0ncB1qyxErDYeATmXoQLGjRq38dfjU/mobilebasic)
