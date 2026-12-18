// One radix-2 single-path delay-feedback (R2SDF) stage: the standard cell of
// the pipeline.  An N-point transform (N = 2^LOG_N, 8 <= N <= 128) chains
// LOG_N of these, S = 0 .. LOG_N-1.
//
// Stage S pairs samples L = N/2 >> S apart.  Each 2L-sample block:
//   first L samples  : park the input in the delay line, emit what the delay
//                      line returns (the "bottom" results of the last block)
//   second L samples : butterfly the delayed sample d with the input x,
//                      emit the "top" result now, park the "bottom" result.
// So the stage has one butterfly, L words of storage and latency L + 1
// (the delay line plus the output register).
//
// Forward (inv = 0), Cooley-Tukey:   top = d + w*x,  bottom = d - w*x
// Inverse (inv = 1), Gentleman-Sande: top = d + x,    bottom = (d - x) * w
//
// For timing, the inverse multiply is done when the bottom value leaves the
// delay line (first half of the next block, with the twiddle of the block it
// came from), not before it goes in: so each path has one multiply and at
// most one add.  The forward multiply drops the twiddle's sign (w = -|w| when
// j >= 8) and swaps top and bottom instead, which saves a negation.
//
// Twiddles are powers of PSI, a primitive 2N-th root of unity mod 257 with
// PSI^(N/8) = 2.  Block k of stage S uses w = PSI^e with
//   e = bitreverse_LOG_N(2^S + k)   (forward)   or   2N - e   (inverse).
// Write e = (e >> LOG_R) * R + r with R = N/8.  Then
//   w = PSI^r * 2^(e >> LOG_R) = c_r * 2^(t_r + (e >> LOG_R)),
// where PSI^r = c_r * 2^t_r is an R-entry table, computed at elaboration
// with the smallest c_r (fewest canonical-signed-digit bits).  So a twiddle
// multiply is x * c (c small) and a shift; stages S <= 2 only see r = 0
// (c = 1), so they need no multiplier at all.

`default_nettype none

module ntt_stage #(
   parameter LOG_N     = 6,
   parameter S         = 0,
   parameter LATCH_MIN = 8
) (
   input  wire             clk,       // free-running clock
   input  wire             cclk,      // clk through an always-on clock gate (control)
   input  wire             gclk,      // clk gated by en
   input  wire             rst_n,
   input  wire             en,        // a sample is accepted at the next edge
   input  wire             inv,
   input  wire [LOG_N-1:0] idx_next,  // position of the next input sample in its polynomial
   input  wire             inv_next,  // mode for the next input sample
   input  wire [LOG_N-1:0] ptr,       // global sample counter (ring-buffer address)
   input  wire [LOG_N-1:0] ptr_rd,    // ring-buffer address of the next sample
   input  wire [8:0]       x,
   output reg  [8:0]       y
);
   localparam LOG_L = LOG_N - 1 - S;  // log2 of the butterfly span L
   localparam LOG_R = LOG_N - 3;      // log2 of the twiddle table size R = N/8
   localparam R = 1 << LOG_R;

   // ---------------- twiddle table, computed at elaboration time
   function integer powmod(input integer b, input integer e);
      integer i;
      begin
         powmod = 1;
         for (i = 0; i < e; i = i + 1) powmod = (powmod * b) % 257;
      end
   endfunction

   // number of nonzero digits of n in canonical signed-digit form
   function integer csd_digits(input integer n);
      integer i, v;
      begin
         v = (3 * n) ^ n;
         csd_digits = 0;
         for (i = 0; i < 16; i = i + 1) csd_digits = csd_digits + ((v >> i) & 1);
      end
   endfunction

   // table entry r: PSI^r = c * 2^t (mod 257), the fewest CSD digits in c,
   // then the smallest c.  Returns c * 16 + t.
   function integer tw_entry(input integer log_n, input integer r);
      integer psi, w, t, c, key, best, best_key;
      begin
         psi = powmod(82, 128 >> log_n);   // 82 has order 256 and 82^16 = 2
         w = powmod(psi, r);
         best = 0;
         best_key = 1 << 30;
         for (t = 0; t < 16; t = t + 1) begin
            c = (w * powmod(2, 16 - t)) % 257;   // w * 2^-t, as 2^16 = 1
            key = csd_digits(c) * 512 + c;
            if (key < best_key) begin
               best_key = key;
               best = c * 16 + t;
            end
         end
         tw_entry = best;
      end
   endfunction

   // bits needed for the largest c in the table
   function integer c_width(input integer log_n);
      integer r, m, w;
      begin
         m = 1;
         for (r = 0; r < (1 << (log_n - 3)); r = r + 1)
            if (tw_entry(log_n, r) / 16 > m) m = tw_entry(log_n, r) / 16;
         w = 1;
         while ((1 << w) <= m) w = w + 1;
         c_width = w;
      end
   endfunction

   localparam C_W = c_width(LOG_N);
   localparam HAS_C = (S >= 3);

   // ---------------- control from the sample position, computed for the next
   // sample and registered on every clock edge (it follows n, which can also
   // change on edges where no sample is accepted), so the datapath starts from
   // flip-flops
   wire             second_n = idx_next[LOG_L];  // in second half of block?
   // block k of the twiddle: the current block, except in the first half of an
   // inverse block, which multiplies the bottom values of the block before
   wire [LOG_N-1:0] blk = (idx_next >> (LOG_L + 1)) - {{(LOG_N-1){1'b0}}, inv_next & !second_n};
   localparam [31:0] KMASK32 = (1 << S) - 1;
   localparam [LOG_N-1:0] KMASK = KMASK32[LOG_N-1:0];
   wire [LOG_N-1:0] v = ({{(LOG_N-1){1'b0}}, 1'b1} << S) | (blk & KMASK);  // 2^S + k
   wire [LOG_N-1:0] e;
   genvar           b;
   for (b = 0; b < LOG_N; b = b + 1) begin : g_brv
      assign e[LOG_N-1-b] = v[b];
   end
   wire [LOG_N:0]   ee = inv_next ? ({(LOG_N+1){1'b0}} - {1'b0, e}) : {1'b0, e};  // (2N - e) mod 2N

   // ---------------- twiddle = c * 2^j
   wire [C_W+3:0]   rom [0:R-1];    // {c, t}
   genvar           r;
   for (r = 0; r < R; r = r + 1) begin : g_rom
      localparam [31:0] TE = tw_entry(LOG_N, r);
      assign rom[r] = {TE[C_W+3:4], TE[3:0]};
   end
   wire [C_W+3:0]   ct;
   if (LOG_R > 0) begin : g_idx
      assign ct = rom[ee[LOG_R-1:0]];
   end else begin : g_one
      assign ct = rom[0];
   end
   wire [3:0]       j_n = ee[LOG_N:LOG_R] + ct[3:0];   // (e >> LOG_R) + t, mod 16
   reg              second;
   reg              swp;    // forward with a negative twiddle: swap top and bottom
   reg [C_W-1:0]    c;
   reg [3:0]        j;
   always @(posedge cclk) begin
      second <= second_n;
      swp    <= !inv_next & j_n[3];
      c      <= ct[C_W+3:4];
      j      <= j_n;
   end

   // ---------------- datapath
   wire [8:0]       d;              // delay-line output
   wire [8:0]       mul_s, mul_u, sum, diff;
   ntt_mulw #(.HAS_C(HAS_C), .C_W(C_W)) u_mul (
      .x(inv ? d : x), .c(c), .j(j), .y(mul_s), .yu(mul_u));
   wire [8:0]       bop = inv ? x : mul_u;   // butterfly operand
   ntt_addq u_add (.a(d), .b(bop), .y(sum));
   ntt_subq u_sub (.a(d), .b(bop), .y(diff));

   wire [8:0]       top    = swp ? diff : sum;
   wire [8:0]       bottom = swp ? sum  : diff;
   wire [8:0]       din    = second ? bottom : x;
   wire [8:0]       out    = second ? top    : (inv ? mul_s : d);

   localparam PTR_W = (LOG_L > 0) ? LOG_L : 1;
   ntt_delay #(.LOG_DEPTH(LOG_L), .LATCH_MIN(LATCH_MIN)) u_dly (
      .clk(clk), .gclk(gclk), .rst_n(rst_n), .en(en),
      .ptr(ptr[PTR_W-1:0]), .ptr_rd(ptr_rd[PTR_W-1:0]),
      .din(din), .dout(d));

   always @(posedge gclk) y <= out;

   wire _unused = &{1'b0, ptr, ptr_rd};  // high bits are for wider stages
endmodule
