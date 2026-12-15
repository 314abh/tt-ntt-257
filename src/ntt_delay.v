// Delay line: dout = the din value from DEPTH accepted samples ago.
// A sample is accepted on each rising edge of gclk (clk gated by `en`).
//
// Short delays (DEPTH < LATCH_MIN) are plain flip-flop shift registers on
// gclk.  Long delays are a ring buffer of latches: each accepted sample we
// read the word at `ptr` and, in the clock-low phase that follows, write the
// new word to the same address.  The write strobe of each word comes from a
// clock gate on ~clk, so it is glitch-free; its enable (wpend and the
// address decode) settles while clk is high.
//
// `ptr` is the global sample counter's low bits, shared by every stage; it
// advances by one per accepted sample.

`default_nettype none

module ntt_delay #(
		    parameter LOG_DEPTH = 5,
		    parameter LATCH_MIN = 8
		   ) (
		       input wire				    clk,   // free-running clock
		       input wire				    gclk,  // clk gated by en
		       input wire				    rst_n,
		       input wire				    en,    // a sample is accepted at the next edge
		       input wire [((LOG_DEPTH>0)?LOG_DEPTH:1)-1:0] ptr,
		       input wire [8:0]				    din,
		       output wire [8:0]			    dout
		      );
   localparam DEPTH = 1 << LOG_DEPTH;

   generate
      if (DEPTH < LATCH_MIN) begin : g_sr
	 // ---------------- flip-flop shift register
	 reg [9*DEPTH-1:0] sr;
	 if (DEPTH == 1) begin : g_one
	    always @(posedge gclk) sr <= din;
	 end else begin : g_many
	    always @(posedge gclk) sr <= {sr[9*(DEPTH-1)-1:0], din};
	 end
	 assign dout = sr[9*DEPTH-1 -: 9];
	 wire _unused = &{1'b0, clk, rst_n, en, ptr};
      end else begin : g_ring
	 // ---------------- latch ring buffer
	 reg [8:0]	     wdata;
	 reg [LOG_DEPTH-1:0] waddr;
	 reg		     wpend;     // a write is due in this clock-low phase
	 always @(posedge gclk) begin
	    wdata <= din;
	    waddr <= ptr;
	 end
	 always @(posedge clk) wpend <= rst_n & en;

	 wire	    nclk = ~clk;
	 wire [8:0] word [0:DEPTH-1];
	 genvar	    k;
	 for (k = 0; k < DEPTH; k = k + 1) begin : g_word
	    localparam [LOG_DEPTH-1:0] K = k;
	    wire wclk;     // high during the clock-low phase in which word k is written
	    ntt_cg u_wcg (.clk(nclk), .en(wpend && (waddr == K)), .gclk(wclk));
	    reg [8:0] m;
	    /* verilator lint_off LATCH */
	    always @(*) if (wclk) m = wdata;  // intentional latch
	    /* verilator lint_on LATCH */
	    assign word[k] = m;
	 end
	 assign dout = word[ptr];

	 // A ring buffer needs >= 2 words: the word written in a clock-low phase
	 // must differ from the one read at the next edge (see src/ntt257.sdc).
	 if (LOG_DEPTH < 1) begin : g_bad
	    latch_min_must_be_at_least_2 u_bad ();  // no such module: stops elaboration
	 end
`ifndef SYNTHESIS
	 // The timing exception in src/ntt257.sdc relies on this: an edge that
	 // reads the delay line never reads the word written just before it.
	 always @(posedge gclk)
	   if (wpend && ptr == waddr) begin
	      $display("%m: read of word %0d right after it was written", ptr);
	      $fatal(1);
	   end
`endif
      end
   endgenerate
endmodule
