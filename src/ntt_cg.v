// Integrated clock gate: gclk = clk & en, with en sampled while clk is low,
// so gclk never glitches.  Registers on gclk update exactly on the rising
// clk edges where en was 1, which is what `if (en)` would do, but without a
// mux per flip-flop (the IHP library has no enable flip-flop).
//
// With NTT_IHP_CELLS defined (LibreLane, see src/config.json) this is the
// IHP standard cell; otherwise (simulation, formal, lint) a behavioral model
// of the same cell.

`default_nettype none

module ntt_cg (
		input wire  clk,
		input wire  en,
		output wire gclk
	       );
`ifdef NTT_IHP_CELLS
   sg13cmos5l_lgcp_1 u_icg (.GCLK(gclk), .CLK(clk), .GATE(en));
`else
   reg en_l;
   /* verilator lint_off LATCH */
   always @(*) if (!clk) en_l = en;  // intentional latch, transparent while clk is low
   /* verilator lint_on LATCH */
   assign gclk = clk & en_l;
`endif
endmodule
