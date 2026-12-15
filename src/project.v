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
 *   uio_in[3]    reserved (preload mode, later)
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
		      input wire [7:0]	ui_in,
		      output wire [7:0]	uo_out,
		      input wire [7:0]	uio_in,
		      output wire [7:0]	uio_out,
		      output wire [7:0]	uio_oe,
		      input wire ena,
		      input wire clk,
		      input wire rst_n
		     );
   parameter LOG_N = `NTT_LOG_N;          // N = 2^LOG_N, 3 <= LOG_N <= 7
   parameter LATCH_MIN = `NTT_LATCH_MIN;  // delay lines this long or longer use latches

   localparam N = 1 << LOG_N;
   localparam LAT = N - 1 + LOG_N;        // sum over stages of (delay + 1 output register)
   localparam SEEN_W = LOG_N + 1;         // LAT < 2N
   localparam [SEEN_W-1:0] LAT_S = LAT;

   // ---------------- input registers and control (free-running clock)
   reg [8:0]	    in_q;
   reg		    en;                   // pipeline advances when a sample is accepted
   reg		    inv;
   reg [LOG_N-1:0]  n;                    // sample counter = position in polynomial
   reg [SEEN_W-1:0] seen;                 // saturates at LAT: pipeline primed

   always @(posedge clk) begin
      if (!rst_n) begin
	 en   <= 1'b0;
	 inv  <= 1'b0;
	 n    <= {LOG_N{1'b0}};
	 seen <= {SEEN_W{1'b0}};
      end else begin
	 in_q <= {uio_in[0], ui_in};
	 en   <= uio_in[1];
	 if (uio_in[2] != inv) begin  // mode change: restart framing
            inv  <= uio_in[2];
            n    <= {LOG_N{1'b0}};
            seen <= {SEEN_W{1'b0}};
            en   <= 1'b0;
	 end else if (en) begin
            n <= n + 1'b1;
            if (seen != LAT_S) seen <= seen + 1'b1;
	 end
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
   genvar     s;
   generate
      for (s = 0; s < LOG_N; s = s + 1) begin : g_st
	 localparam [31:0] OFF_F32 = stage_off(s, 0);
	 localparam [31:0] OFF_I32 = stage_off(s, 1);
	 localparam [LOG_N-1:0] OFF_F = OFF_F32[LOG_N-1:0];
	 localparam [LOG_N-1:0] OFF_I = OFF_I32[LOG_N-1:0];
	 if (s == 0) begin : g_x
            assign x[s] = inv ? y[1] : in_q;
	 end else if (s == LOG_N - 1) begin : g_x
            assign x[s] = inv ? in_q : y[s-1];
	 end else begin : g_x
            assign x[s] = inv ? y[s+1] : y[s-1];
	 end
	 ntt_stage #(.LOG_N(LOG_N), .S(s), .LATCH_MIN(LATCH_MIN)) u_stage (
									    .clk(clk), .gclk(gclk), .rst_n(rst_n), .en(en), .inv(inv),
									    .idx(n - (inv ? OFF_I : OFF_F)), .ptr(n),
									    .x(x[s]), .y(y[s]));
      end
   endgenerate

   // ---------------- output: inverse mode multiplies by N^-1 = 2^(16 - LOG_N)
   localparam [31:0] J_NINV32 = 16 - LOG_N;
   localparam [3:0] J_NINV = J_NINV32[3:0];
   wire [8:0] last = inv ? y[0] : y[LOG_N-1];
   wire [8:0] scaled;
   ntt_mulw #(.HAS_C(0), .C_W(1)) u_ninv (.x(last), .c(1'b1), .j(inv ? J_NINV : 4'd0), .y(scaled));

   localparam [LOG_N-1:0] FIRST_N = LAT % N;   // n when coefficient 0 reaches the output register
   reg [8:0] out_q;
   reg	     out_first;
   always @(posedge gclk) begin
      out_q     <= scaled;
      out_first <= (n == FIRST_N);
   end

   reg out_valid;
   always @(posedge clk) begin
      if (!rst_n) out_valid <= 1'b0;
      else        out_valid <= en && (seen == LAT_S);
   end

   assign uo_out  = out_q[7:0];
   assign uio_out = {1'b0, out_first, out_valid, out_q[8], 4'b0000};
   assign uio_oe  = 8'b1111_0000;

   wire _unused = &{ena, uio_in[7:3], 1'b0};
endmodule
