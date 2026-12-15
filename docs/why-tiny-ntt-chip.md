# Why a tiny NTT chip? Finding the real problem

Dec 9, 2026 · @Abhigyan Kumar

## Bottom line

Build a **crypto-agile polynomial co-processor for small RISC-V MCUs**: one datapath that serves ML-KEM (q=3329), ML-DSA (q=8380417) and FN-DSA (q=12289), keeps the secret polynomial resident on chip, and does NTT-domain multiply-accumulate so the host streams each coefficient once. It is pitched as *the second accelerator an MCU needs, after Keccak*, not as a standalone speed-up.

**The why, for the group:** Ashwajit is right that an NTT-only unit barely speeds up ML-KEM today. On a 32-bit RISC-V core, Keccak eats 63 to 75% of Kyber's cycles, so even a 21x faster NTT buys only about 1.4x end to end. But Keccak is a solved, standardized block that MCU vendors already ship or can drop in, and once it is in hardware, the polynomial arithmetic becomes most of what is left. That remaining work is spread across three NIST standards with three different moduli, and an MCU cannot afford three accelerators. So the gap is a unit that covers all three lattice schemes in the area of one, and that is shaped around how the schemes actually use the NTT (resident secret, multiply-accumulate in the NTT domain, one inverse at the end) rather than a fused NTT-to-INTT pipe. The only lattice NTT on Tiny Tapeout so far is a single bit-serial butterfly that moves 15 bytes over the pins per butterfly; ours would be the full transform with on-chip storage, which is what makes it usable as a co-processor.

Runner-up: a side-channel-hardened NTT (hardware shuffling), whose value is security rather than speed and so dodges the Amdahl objection entirely. It can be folded into the recommended design as a cheap option (about 9% area on FPGA in the literature).

## Where the NTT sits in real PQC cost

Hashing, not the NTT, is the largest cost of ML-KEM and FN-DSA on small cores, so an NTT-only accelerator is capped at roughly 1.4x end to end.

| Measurement | Platform | Finding |
| --- | --- | --- |
| [Greconici, Kyber on RISC-V](https://cs.ru.nl/masters-theses/2020/D_Greconici___KYBER_on_RISC-V.pdf) | VexRiscv RV32, optimized | Keccak is 63 to 75% of Kyber-512 KeyGen, Encaps, Decaps cycles |
| [Urquhart and Stajano, OTBN](https://www.cl.cam.ac.uk/~fms27/papers/2024-UrquhartStajano-acceleration.pdf) | OpenTitan OTBN | NTT sped up 21x (10.7x vs Ibex), estimated whole-Kyber gain only about 1.43x. Profile: Keccak 26 to 33%, NTT plus Montgomery reduce 26 to 33% |
| [Falcon on Cortex-M7 (ePrint 2022/405)](https://eprint.iacr.org/2022/405.pdf) | STM32F767 | Falcon-512 verify: hash-to-point 55%, the rest (polynomial check) 41% |
| [ML-KEM/ML-DSA on RP2040](https://arxiv.org/pdf/2603.19340) | Cortex-M0+ 125 MHz | Authors say Keccak dominates; multiplies estimated at only 1.6% of ML-KEM-512 KeyGen |

Two things follow.

1. **The speed case only works paired with Keccak hardware.** If Keccak is removed (63 to 75%), the polynomial arithmetic and sampling are most of what remains. A Keccak-f\[1600\] core is about 5.5 kGE with its state memory ([Pessl and Hutter, CHES 2013](https://eprint.iacr.org/2013/439)), which is a standard IP block. The NTT unit is the piece that is scheme-specific and therefore where design effort pays. *Guess:* the post-Keccak share of polynomial arithmetic is 60 to 80%; no source I opened measures it directly.
2. **The schemes stay in the NTT domain, so design for that.** ML-KEM samples the matrix A directly in NTT form and computes sums of pointwise products against NTT(s), then one inverse NTT per output polynomial. ML-DSA does the same with its matrix. So the useful primitive is "forward NTT once, multiply-accumulate many times against a resident operand, inverse once", not a fused NTT-then-INTT multiplier. This is exactly where Ashwajit's objection to the FIFO multiplier paper lands, and it changes the architecture rather than killing the project.

## Candidate niches

Eight candidates were checked against three tests: is there a real gap, does the NTT matter in it, and can a 24-pin, roughly 8 to 16 tile chip show it.

### 1. Crypto-agile lattice PQC co-processor for MCUs (recommended)

- **Gap:** ML-KEM, ML-DSA and FN-DSA use q = 3329, 8380417 and 12289. Published accelerators are mostly single-scheme, or are fixed-constant designs like [@NTT](https://arxiv.org/html/2601.17806v1), whose savings come from hard-wiring q and twiddles, the opposite of agility. RISC-V ISA extensions ([ePrint 2023/1505](https://eprint.iacr.org/2023/1505)) cut NTT cycles over 80% but need a custom core, which our off-chip host rules out.
- **Prior art on TT:** [TT SKY26c #718, Crypto-Agile NTT Butterfly](https://tinytapeout.com/chips/ttsky26c/718) already does one Montgomery butterfly for all three moduli in 1 tile, bit-serial, 17 to 28 cycles per butterfly, with 9 bytes in and 6 bytes out per butterfly. For N=256 that is 1,024 butterflies and about 15 kB of pin traffic per transform, so it is IO-bound and is a building block, not a co-processor.
- **Architecture implication:** full transform on chip, N=256, resident operand memory, multiply-accumulate in the NTT domain, modulus select at run time.
- **TT demo:** an RP2040 host runs ML-KEM-512 end to end with the chip doing every polynomial operation, and passes the NIST known-answer tests. Measured: cycles per NTT, bytes crossing the pins per operation, and the area cost of adding each modulus.

### 2. Side-channel-hardened NTT

- **Gap:** the NTT, pointwise multiply and INTT are documented leakage points for Kyber ([shuffling countermeasure, arXiv 2407.02452](https://arxiv.org/html/2407.02452v5), citing attacks on both software and hardware). Hardware shuffling cost about 8.7% efficiency on FPGA in that paper, much cheaper than masking in software on an MCU (*guess*: software masking is commonly reported at 2x or more).
- **Why it is strong:** the value is security, so the Keccak-dominates argument does not apply.
- **Weakness on TT:** proving resistance needs clean power traces, and TT shares supply rails across hundreds of designs. *Guess:* trace capture is impractical, so the chip shows the mechanism, not the security claim.
- **Verdict:** add as an option to candidate 1 (random butterfly order inside each stage, an LFSR, a few hundred gates).

### 3. Multiplier-free Fermat number transform (q=257 or 65537)

- **Gap:** with q = 2^8+1 or 2^16+1, the twiddles are powers of 2, so every multiply is a shift and a subtract. This gives exact integer convolution and O(n log n) Reed-Solomon erasure coding ([FNT RS codes, arXiv 0907.1788](https://arxiv.org/pdf/0907.1788): distributed storage, multicast, deep space). It is the cheapest NTT there is, and it matches the earlier N=64, q=257 sizing.
- **Weakness:** the gap is thin. Software already reaches 150 Mbps encoding, and production erasure coding uses GF(2^m), not prime fields. Not a cryptographic standard.
- **Verdict:** good fallback if area turns out tight, and a clean teaching chip, but a weak why.

### 4. Client-side FHE encryption on IoT devices

- **Gap:** real and current. [CHOCO-TACO](https://arxiv.org/pdf/2103.06743) shows encryption and decryption are over 99% of client time; [Zeppelin](https://arxiv.org/pdf/2610.08301) runs BFV on a Cortex-M55 at 4.8 to 8.8 ms per encryption.
- **Weakness:** N=4096 with four 27-bit primes is about 440 kbit per polynomial, roughly 100 times what TT latch memory holds, and NTT plus multiply is only about 50% of encryption cost.
- **Verdict:** right problem, wrong silicon budget.

### 5. ZK prover NTTs

- **Gap:** real (provers spend heavily on NTT and MSM) but at N = 2^20 and above, 64-bit fields, memory-bandwidth bound.
- **Verdict:** nothing about it scales down to 24 pins. Not a fit.

### 6. Big-integer multiplication

- **Gap:** NTT multiplication beats Karatsuba only at thousands of digits. RSA and ECC on MCUs work at 256 to 4096 bits, where it loses. *Guess* based on standard crossover points; not checked against a source here.
- **Verdict:** no real gap at TT scale.

### 7. Reed-Solomon and coding in general

- **Gap:** standard RS decoders use GF(2^8) syndrome and Berlekamp-Massey hardware, not prime-field NTTs. Covered by candidate 3 for the prime-field case.

### 8. Exact DSP filtering over finite fields

- **Gap:** historical (1970s Fermat-transform filtering). Modern DSP uses fixed-point FFTs and accepts rounding. Some recent optical-comms work revisits FNT equalization ([arXiv 2405.04253](https://arxiv.org/pdf/2405.04253)), but at data rates TT cannot approach.
- **Verdict:** interesting history, no TT-scale gap.

## Ranking

Candidate 1 ranks first because it is the only one where the gap is real, the NTT matters once Keccak is handled, and the chip fits Tiny Tapeout.

| Rank | Candidate | Real gap | NTT is the cost that matters | Fits TT (N, q, memory, pins) | Demo strength |
| --- | --- | --- | --- | --- | --- |
| 1 | Crypto-agile PQC co-processor | Yes, three standards, no shared small unit | Yes, after Keccak is in hardware | Yes, about 12 to 18 tiles at N=256 | Strong: ML-KEM KATs pass end to end |
| 2 | Side-channel-hardened NTT | Yes | Not needed, value is security | Yes, small add-on | Weak on TT: shared power rails |
| 3 | Multiplier-free FNT | Thin | Yes, it is the whole job | Easily, about 4 tiles at N=64 | Clean but not compelling |
| 4 | Client-side FHE encryption | Yes | Partly, about 50% | No, about 100x too little memory | Only a toy-parameter demo |
| 5 | Reed-Solomon over prime fields | Thin | Yes | Yes | Same as 3 |
| 6 | Exact DSP filtering | Historical | Yes | Yes | Weak |
| 7 | Big-integer multiply | No at MCU sizes | No | Yes | Weak |
| 8 | ZK provers | Yes, at large scale | Yes | No | None |

## Architecture the use case implies

The use case asks for a full on-chip transform with a resident operand and a multiply-accumulate path, sized so that pin streaming and compute take about the same time. Area figures are guesses carried over from the earlier [sizing study](https://claude.ai/artifact/FazeRUc3pWeH3vmsHWbcgE) (plus or minus 50%) until a butterfly is synthesized.

| Design choice | Recommendation | Reason |
| --- | --- | --- |
| Ring size N | 256 at full scale; 64 if area forces a scaled-down tapeout | ML-KEM and ML-DSA both use N=256. FN-DSA's N=512 to 1024 cannot be resident on TT, so FN-DSA support means its modulus only |
| Moduli | 3329, 8380417, 12289, selected per command | One generic Montgomery or Barrett reducer with a modulus register, as #718 shows is cheap |
| Multiplier | One 24x12 multiplier: 1 pass for ML-KEM and FN-DSA, 2 passes for ML-DSA | *Guess:* a full 24x24 array costs too many tiles; this keeps ML-KEM at 1 butterfly per cycle |
| Twiddles | Generated on the fly from a few per-stage roots per modulus | A 128-entry ROM per modulus would cost more than the datapath |
| Memory | 2 to 3 coefficient banks: resident secret, accumulator, working | About 3 kbit per bank at ML-KEM width (about 6 latch tiles each); 5.9 kbit at ML-DSA width, which likely needs IHP SRAM macros |
| Ops on chip | LOAD, NTT, INTT, pointwise MAC against the resident bank (including ML-KEM's degree-2 base multiply), ADD/SUB, READ | Matches the NTT-domain dataflow; the host never re-sends the secret |
| Ops on host | Keccak/SHAKE, sampling, compression, encoding | Standard IP or software; out of scope for this chip |
| IO | 8 in, 8 out, 8 bidirectional for command and handshake | 256 coefficients at 2 bytes each take about 512 cycles; one 7-layer ML-KEM NTT at 1 butterfly per cycle takes 896 cycles, so the two are balanced |
| Optional | Shuffled butterfly order inside each layer, driven by an LFSR | Candidate 2 for a few hundred gates (*guess*) |

What the TT chip would measure, in order of importance:

1. ML-KEM-512 KeyGen, Encaps and Decaps pass the NIST known-answer tests with an RP2040 host and every polynomial operation on chip.
2. Cycles per NTT and per MAC pass, against about 46,500 cycles for the NTT on an Ibex core ([OTBN paper](https://www.cl.cam.ac.uk/~fms27/papers/2024-UrquhartStajano-acceleration.pdf)). *Guess:* 30 to 50x per NTT at 1 butterfly per cycle.
3. Bytes over the pins per ML-KEM operation, against #718's butterfly-at-a-time interface.
4. The extra area for each added modulus, which is the number that answers "what does agility cost".

If N=256 does not fit, tape out N=64 with all three moduli. It still demonstrates the agility and the MAC dataflow; full-size ML-KEM is then shown on FPGA from the same RTL.

## Open questions and sources

The recommendation rests on one unmeasured number: the share of ML-KEM and ML-DSA cycles that is polynomial arithmetic once Keccak is in hardware.

- [ ] Measure the post-Keccak profile: run ML-KEM-512 and ML-DSA-44 from pqm4 or pqriscv with Keccak stubbed to a fixed cost, and record the poly-arithmetic share. This single number is the strongest answer to Ashwajit.
- [ ] Check which RISC-V MCUs ship a SHA-3/Keccak engine today. *Guess:* several secure MCUs do; I did not verify a list.
- [ ] Synthesize a 24x12 modular butterfly on the target PDK to replace the area guesses.
- [ ] Confirm IHP SRAM macro sizes on the next open shuttle, since ML-DSA width needs about 6 kbit per bank.
- [ ] Read the #718 repository to see whether it can be reused or compared directly.

Sources opened for this doc (as of 9 Dec 2026):

- [Greconici, Kyber on RISC-V (MSc thesis, 2020)](https://cs.ru.nl/masters-theses/2020/D_Greconici___KYBER_on_RISC-V.pdf)
- [Urquhart and Stajano, NTT acceleration on OpenTitan OTBN (2024)](https://www.cl.cam.ac.uk/~fms27/papers/2024-UrquhartStajano-acceleration.pdf)
- [Fast Falcon on Cortex-M (ePrint 2022/405)](https://eprint.iacr.org/2022/405.pdf)
- [ML-KEM and ML-DSA on Cortex-M0+ RP2040 (arXiv 2603.19340)](https://arxiv.org/pdf/2603.19340)
- [ML-KEM system-level optimization on Cortex-M7 (arXiv 2610.01960)](https://arxiv.org/pdf/2610.01960)
- [@NTT, design-time constant NTT (arXiv 2601.17806)](https://arxiv.org/html/2601.17806v1)
- [RISC-V NTT instruction extension (ePrint 2023/1505)](https://eprint.iacr.org/2023/1505)
- [Tiny Tapeout SKY26c #718, Crypto-Agile NTT Butterfly](https://tinytapeout.com/chips/ttsky26c/718)
- [Hardware-friendly shuffling for Kyber (arXiv 2407.02452)](https://arxiv.org/html/2407.02452v5)
- [Pessl and Hutter, low-area SHA-3 (ePrint 2013/439)](https://eprint.iacr.org/2013/439)
- [FNT-based Reed-Solomon erasure codes (arXiv 0907.1788)](https://arxiv.org/pdf/0907.1788)
- [CHOCO-TACO, client-side HE (arXiv 2103.06743)](https://arxiv.org/pdf/2103.06743)
- [Zeppelin, BFV on Cortex-M55 (arXiv 2610.08301)](https://arxiv.org/pdf/2610.08301)
