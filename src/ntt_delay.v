// Delay line: dout = the din value from DEPTH accepted samples ago.
// A sample is accepted on each rising edge of gclk (clk gated by `en`).
//
// Short delays (DEPTH < LATCH_MIN) are plain flip-flop shift registers on
// gclk.  Long delays are a ring buffer of latches: each accepted sample we
// read the word at `ptr` and, in the clock-low phase that follows, write the
// new word to the same address.  The write strobe of each word comes from a
// clock gate on ~clk, so it is glitch-free; its enable (wpend and the
// address decode) settles while clk is high.  The data comes from a register
// on the falling edge, which opens the write: it stays stable until half a
// cycle after the latch closes again (the rising edge), so the latches need
// no hold fixing.  (A register on the rising edge would change just as the
// latch closes.)
//
// The ring is read one sample early: each accepted sample, a register takes
// the word at ptr_rd, the address of the next sample (ptr + 1, or 0 after the
// last word of the polymul buffer).  So dout comes from a flip-flop, and the
// read mux is off the datapath's timing paths.  The value is the one a direct
// read of word ptr would give one sample later, because the only write in
// between goes to word ptr - 1.  After a restart (ptr jumps to 0) the first
// sample gets a different word, but a direct read would also return data
// from before the restart, which no valid output depends on.  Both facts are
// checked in every simulation (below).
//
// `ptr` is the global sample counter's low bits, shared by every stage; it
// advances by one per accepted sample.

`default_nettype none

module ntt_delay #(
   parameter LOG_DEPTH = 5,
   parameter LATCH_MIN = 8
) (
   input  wire                                      clk,     // free-running clock
   input  wire                                      gclk,    // clk gated by en
   input  wire                                      rst_n,
   input  wire                                      en,      // a sample is accepted at the next edge
   input  wire [((LOG_DEPTH>0)?LOG_DEPTH:1)-1:0]    ptr,
   input  wire [((LOG_DEPTH>0)?LOG_DEPTH:1)-1:0]    ptr_rd,  // address of the next sample
   input  wire [8:0]                                din,
   output wire [8:0]                                dout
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
         wire _unused = &{1'b0, clk, rst_n, en, ptr, ptr_rd};
      end else begin : g_ring
         // ---------------- latch ring buffer
         reg [8:0]           wdata;
         reg [LOG_DEPTH-1:0] waddr;
         reg                 wpend;     // a write is due in this clock-low phase
         always @(posedge gclk) begin
            wdata <= din;
            waddr <= ptr;
         end
         always @(posedge clk) wpend <= rst_n & en;

         wire       nclk = ~clk;
         reg  [8:0] wdata_n;   // wdata, moved to the falling edge
         always @(posedge nclk) wdata_n <= wdata;
         wire [8:0] word [0:DEPTH-1];
         genvar     k;
         for (k = 0; k < DEPTH; k = k + 1) begin : g_word
            localparam [LOG_DEPTH-1:0] K = k;
            wire wclk;     // high during the clock-low phase in which word k is written
            ntt_cg u_wcg (.clk(nclk), .en(wpend && (waddr == K)), .gclk(wclk));
            reg [8:0] m;
            /* verilator lint_off LATCH */
            always @(*) if (wclk) m = wdata_n;  // intentional latch
            /* verilator lint_on LATCH */
            assign word[k] = m;
         end
         reg [8:0] rdata;
         always @(posedge gclk) rdata <= word[ptr_rd];
         assign dout = rdata;

         // A ring buffer needs >= 8 words: the word written in a clock-low phase
         // must differ from the one read at the next edge (see src/ntt257.sdc).
         // Normally they are ptr - 1 and ptr + 1 (>= 4 words); but when polymul
         // switches to the inverse pass, ptr jumps from LOG_N - 1 to 0 on an
         // accepted sample, and the next edge reads word 1 (LOG_N - 1 <= 6 < 8).
         if (LOG_DEPTH < 3) begin : g_bad
            latch_min_must_be_at_least_8 u_bad ();  // no such module: stops elaboration
         end
`ifndef SYNTHESIS
         reg [LOG_DEPTH-1:0] raddr;   // the address rdata was read from
         always @(posedge gclk) begin
            // The timing exception in src/ntt257.sdc relies on this: an edge that
            // reads the delay line never reads the word written just before it.
            if (wpend && ptr_rd == waddr) begin
               $display("%m: read of word %0d right after it was written", ptr_rd);
               $fatal(1);
            end
            // The early read gives this sample the word a direct read would,
            // except for the first sample after a restart (ptr = 0).
            if (raddr !== ptr && ptr != 0) begin
               $display("%m: early read of word %0d, but the sample is at %0d", raddr, ptr);
               $fatal(1);
            end
            if (raddr === ptr && rdata !== word[ptr]) begin
               $display("%m: word %0d changed after it was read early", ptr);
               $fatal(1);
            end
            raddr <= ptr_rd;
         end
`endif
      end
   endgenerate
endmodule
