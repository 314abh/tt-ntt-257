/*
 * NTT-257: streaming negacyclic NTT / inverse NTT for Z_257[x]/(x^N + 1).
 *
 * N = 2^LOG_N, 8 <= N <= 128 (q = 257 allows negacyclic NTTs up to N = 128);
 * this chip is built with N = 64.  LOG_N identical R2SDF stages (ntt_stage,
 * delays N/2, N/4, ..., 1).  Forward mode streams through stages
 * 0 -> LOG_N-1 (natural order in, bit-reversed order out).  Inverse mode
 * streams the *same* stages LOG_N-1 -> 0 (bit-reversed in, natural out), so
 * the delay lines line up with no extra storage, and scales by
 * N^-1 = 2^(16 - LOG_N).
 *
 * Pins
 *   ui_in[7:0]   coefficient in, bits 7:0
 *   uio_in[0]    coefficient in, bit 8   (coefficients are 0..256)
 *   uio_in[1]    in_valid: accept one coefficient this cycle
 *   uio_in[2]    inverse: 0 = NTT, 1 = inverse NTT (changing it re-frames)
 *   uio_in[3]    polymul: 1 = multiply polynomials on chip (inverse is ignored;
 *                changing it re-frames)
 *   uo_out[7:0]  coefficient out, bits 7:0
 *   uio_out[4]   coefficient out, bit 8
 *   uio_out[5]   out_valid: a new output coefficient is on the pins
 *   uio_out[6]   out_first: it is coefficient 0 of a polynomial
 *   uio_out[7]   reserved, 0
 *
 * Stream polynomials of N coefficients back to back.  A polynomial comes out
 * LAT = N - 1 + LOG_N accepted samples after its first coefficient went in,
 * so push the next polynomial (or N zeros) to flush the last one.
 *
 * Polymul mode: push a, then b (N coefficients each, natural order), then
 * keep pushing (the data is ignored) until c = a * b mod (x^N + 1) has come
 * out, in natural order; outputs are flagged only for c.  One product takes
 * K_END = 3N + 2 LAT + 1 accepted samples (331 for N = 64), after which the
 * next product starts.  Schedule, in accepted samples k since the product
 * started:
 *   k = 0 .. 2N-1           a, b enter the pipeline (forward)
 *   k = LAT + i             NTT(a)[i] leaves it, is stored in the buffer
 *   k = LAT + N + i         NTT(b)[i] leaves it, meets NTT(a)[i] coming out of
 *                           the buffer (an N-sample delay line); the product
 *                           is stored in its place
 *   k = K_INV + i           the product comes out of the buffer (plus one
 *                           register) into the pipeline, now inverse;
 *                           K_INV = 2N + LAT + 1
 *   k = K_INV + LAT + i     c[i] goes out
 *
 * Clocking: `en` (in_valid, registered) gates the clock of the whole
 * datapath through one clock gate, so datapath registers need no enable mux.
 */

`default_nettype none

`ifndef NTT_LATCH_MIN
   `define NTT_LATCH_MIN 8
`endif
`ifndef NTT_LOG_N
   `define NTT_LOG_N 6
`endif

module tt_um_ntt257 (
   input  wire [7:0] ui_in,
   output wire [7:0] uo_out,
   input  wire [7:0] uio_in,
   output wire [7:0] uio_out,
   output wire [7:0] uio_oe,
   input  wire       ena,
   input  wire       clk,
   input  wire       rst_n
);
   parameter LOG_N = `NTT_LOG_N;          // N = 2^LOG_N, 3 <= LOG_N <= 7
   parameter LATCH_MIN = `NTT_LATCH_MIN;  // delay lines this long or longer use latches

   localparam N = 1 << LOG_N;
   localparam LAT = N - 1 + LOG_N;        // sum over stages of (delay + 1 output register)
   localparam SEEN_W = LOG_N + 1;         // LAT < 2N
   localparam [SEEN_W-1:0] LAT_S = LAT;
   localparam K_INV = 2 * N + LAT + 1;    // polymul: first sample of the inverse pass
   localparam K_END = K_INV + LAT + N;    // polymul: accepted samples per product

   // Same value as $clog2, but kept: swapping in $clog2 changes the netlist
   // Yosys produces (same logic, different mapping), so the signoff would no
   // longer apply.
   function integer clog2(input integer v);
      begin
         clog2 = 0;
         while ((1 << clog2) < v) clog2 = clog2 + 1;
      end
   endfunction
   localparam K_W = clog2(K_END);
   localparam [K_W-1:0] K_INV_K = K_INV;
   localparam [K_W-1:0] K_LAST = K_END - 1;
   localparam [K_W-1:0] K_PROD = LAT + N;    // from here the buffer stores products

   // ---------------- input registers and control (control clock cclk, below)
   reg [8:0]        in_q;
   reg              en;                   // pipeline advances when a sample is accepted
   reg              ipin, pm;             // the INVERSE and POLYMUL pins, registered
   reg              inv;                  // pipeline direction
   reg [LOG_N-1:0]  n;                    // sample counter = position in polynomial
   reg [SEEN_W-1:0] seen;                 // saturates at LAT: pipeline primed
   reg [K_W-1:0]    k;                    // polymul: accepted samples since the product started

   // The values the control takes at the next edge.  The stages register
   // their twiddle control from n_next and inv_next one cycle ahead, keeping
   // the counter and the twiddle lookup off the datapath's critical path.
   wire             mode_chg = {uio_in[3], uio_in[2]} != {pm, ipin};
   wire             pm_next  = rst_n & uio_in[3];
   wire [K_W-1:0]   k_inc    = (k == K_LAST) ? {K_W{1'b0}} : k + 1'b1;  // next k, no restart
   wire [K_W-1:0]   k_next   = (!rst_n || mode_chg) ? {K_W{1'b0}} : !en ? k : k_inc;
   wire             inv_next = rst_n & (pm_next ? (k_next >= K_INV_K) : uio_in[2]);
   wire             restart  = !rst_n || mode_chg || (inv_next != inv);  // new framing
   wire [LOG_N-1:0] n_inc    = n + 1'b1;
   wire [LOG_N-1:0] n_next   = restart ? {LOG_N{1'b0}} : en ? n_inc : n;

   // Control clock: clk through a clock gate that is always on.  The datapath
   // runs on gclk, clk through the enable clock gate; giving the control
   // registers the same kind of clock path keeps the two clocks' arrival
   // times close, so the short control -> datapath paths need no hold fixing
   // (which would add delay cells on the datapath's long paths too).
   wire cclk;
   ntt_cg u_ccg (.clk(clk), .en(1'b1), .gclk(cclk));

   always @(posedge cclk) begin
      ipin <= rst_n & uio_in[2];
      pm   <= pm_next;
      inv  <= inv_next;
      k    <= k_next;
      n    <= n_next;
      if (!rst_n) begin
         en   <= 1'b0;
         seen <= {SEEN_W{1'b0}};
      end else begin
         in_q <= {uio_in[0], ui_in};
         en   <= uio_in[1] & !mode_chg;
         if (restart)
            seen <= {SEEN_W{1'b0}};
         else if (en && seen != LAT_S)
            seen <= seen + 1'b1;
      end
   end

   // ---------------- datapath clock: clk on the edges where a sample is accepted
   wire gclk;
   ntt_cg u_cg (.clk(clk), .en(en), .gclk(gclk));

   // ---------------- the stages
   // offset of each stage's input from the chip input, in samples
   //   forward: stage s sees sample n - sum_{i<s}(L_i + 1)
   //   inverse: stage s sees sample n - sum_{i>s}(L_i + 1)
   // with L_i = N/2 >> i.
   function integer stage_off(input integer s, input integer iv);
      integer i;
      begin
         stage_off = 0;
         for (i = 0; i < LOG_N; i = i + 1)
            if ((iv == 0 && i < s) || (iv != 0 && i > s))
               stage_off = stage_off + (N >> (i + 1)) + 1;
         stage_off = stage_off % N;
      end
   endfunction

   wire [8:0] y [0:LOG_N-1];
   wire [8:0] x [0:LOG_N-1];
   reg  [8:0] buf_q;                     // polymul: product buffer output, registered
   genvar     s;
   generate
      for (s = 0; s < LOG_N; s = s + 1) begin : g_st
         localparam [31:0] OFF_F32 = stage_off(s, 0);
         localparam [31:0] OFF_I32 = stage_off(s, 1);
         localparam [LOG_N-1:0] OFF_F = OFF_F32[LOG_N-1:0];
         localparam [LOG_N-1:0] OFF_I = OFF_I32[LOG_N-1:0];
         // A copy of inv per stage: one register driving all stages' direction
         // muxes was the critical path (its buffer tree alone took ~3.7 ns).
         // ntt_dup_ff stops synthesis from merging the copies back into one.
         wire inv_s;
         ntt_dup_ff u_inv (.clk(cclk), .d(inv_next), .q(inv_s));
         if (s == 0) begin : g_x
            assign x[s] = inv_s ? y[1] : in_q;
         end else if (s == LOG_N - 1) begin : g_x
            assign x[s] = inv_s ? (pm ? buf_q : in_q) : y[s-1];
         end else begin : g_x
            assign x[s] = inv_s ? y[s+1] : y[s-1];
         end
         ntt_stage #(.LOG_N(LOG_N), .S(s), .LATCH_MIN(LATCH_MIN)) u_stage (
            .clk(clk), .cclk(cclk), .gclk(gclk), .rst_n(rst_n), .en(en), .inv(inv_s),
            .idx_next(n_next - (inv_next ? OFF_I : OFF_F)), .inv_next(inv_next),
            .ptr(n), .ptr_rd(n_inc),
            .x(x[s]), .y(y[s]));
      end
   endgenerate

   // ---------------- output: inverse mode multiplies by N^-1 = 2^(16 - LOG_N)
   localparam [31:0] J_NINV32 = 16 - LOG_N;
   localparam [3:0] J_NINV = J_NINV32[3:0];
   wire [8:0] last = inv ? y[0] : y[LOG_N-1];
   wire [8:0] scaled, scaled_u;
   ntt_mulw #(.HAS_C(0), .C_W(1)) u_ninv (
      .x(last), .c(1'b1), .j(inv ? J_NINV : 4'd0), .y(scaled), .yu(scaled_u));

   // ---------------- polymul: product buffer, an N-sample delay line (see top)
   wire [8:0] buf_out, prod;
   ntt_mulq u_pmul (.a(last), .b(buf_out), .y(prod));
   ntt_delay #(.LOG_DEPTH(LOG_N), .LATCH_MIN(LATCH_MIN)) u_buf (
      .clk(clk), .gclk(gclk), .rst_n(rst_n), .en(en),
      .ptr(k[LOG_N-1:0]), .ptr_rd(k_inc[LOG_N-1:0]),
      .din((k < K_PROD) ? last : prod), .dout(buf_out));
   always @(posedge gclk) buf_q <= buf_out;

   localparam [LOG_N-1:0] FIRST_N = LAT % N;   // n when coefficient 0 reaches the output register
   reg [8:0] out_q;
   reg       out_first;
   always @(posedge gclk) begin
      out_q     <= scaled;
      out_first <= (n == FIRST_N);
   end

   reg out_valid;
   always @(posedge cclk) begin
      if (!rst_n) out_valid <= 1'b0;
      else        out_valid <= en && (seen == LAT_S) && (!pm || inv);  // polymul: only c
   end

   assign uo_out  = out_q[7:0];
   assign uio_out = {1'b0, out_first, out_valid, out_q[8], 4'b0000};
   assign uio_oe  = 8'b1111_0000;

   wire _unused = &{ena, uio_in[7:4], scaled_u, 1'b0};
endmodule
