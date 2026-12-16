// Arithmetic mod q = 257 for the NTT accelerator.
// Values are 9 bits, always fully reduced to [0, 256].
// Key fact: 2^8 = 256 = -1 (mod 257), so "reduce" is lo_byte - hi_part.

`default_nettype none

// a + b mod 257
module ntt_addq (
		  input wire [8:0]  a,
		  input wire [8:0]  b,
		  output wire [8:0] y
		 );
   wire [9:0] s  = {1'b0, a} + {1'b0, b};
   wire [9:0] sr = s - 10'd257;
   assign y = sr[9] ? s[8:0] : sr[8:0];      // subtract 257 if s >= 257
endmodule

// a - b mod 257
module ntt_subq (
		  input wire [8:0]  a,
		  input wire [8:0]  b,
		  output wire [8:0] y
		 );
   wire [9:0] d = {1'b0, a} - {1'b0, b};
   // if negative (d >= -256), d + 257 is in [1, 256]: compute it in 9 bits
   assign y = d[9] ? (d[8:0] + 9'd257) : d[8:0];
endmodule

// Twiddle multiplier: y = x * c * 2^j mod 257.
// c is a small constant (< 2^C_W, C_W <= 6), j is 0..15.  Because 2^8 = -1,
// j >= 8 means "negate".  No general 9x9 multiplier and no Barrett/Montgomery
// reduction.  yu is the product without the sign (j[3] ignored): the forward
// butterfly applies the sign by swapping its sum and difference instead.
module ntt_mulw #(
		   parameter HAS_C = 1, // 0: c is always 1, drop the small multiplier
		   parameter C_W = 5    // width of c
		  ) (
		      input wire [8:0]	   x,
		      input wire [C_W-1:0] c,
		      input wire [3:0]	   j,
		      output wire [8:0]	   y,   // x * c * 2^j mod 257
		      output wire [8:0]	   yu   // x * c * 2^(j mod 8) mod 257
		     );
   localparam P_W = 9 + C_W;
   // z = x * c * 2^(j mod 8) < 2^(16 + C_W): one fold by bytes, as
   // 2^8 = -1 and 2^16 = 1:  z = b0 - b1 + b2 (mod 257), in [-255, 255 + 2^C_W)
   wire [P_W-1:0]   p  = HAS_C ? ({{C_W{1'b0}}, x} * {9'd0, c}) : {{C_W{1'b0}}, x};
   wire [P_W+6:0]   z  = {7'd0, p} << j[2:0];
   wire [10:0]	    r  = {3'd0, z[7:0]} + {{(11-(P_W-9)){1'b0}}, z[P_W+6:16]} - {3'd0, z[15:8]};
   wire [8:0]	    rp = r[8:0] + 9'd257;  // r < 0 (low 9 bits suffice)
   wire [10:0]	    rm = r - 11'd257;    // r >= 257
   assign yu = r[10] ? rp : !rm[10] ? rm[8:0] : r[8:0];
   assign y  = (j[3] && yu != 9'd0) ? 9'd257 - yu : yu;
   wire	_unused_rm = rm[9];  // rm[10] is the sign
   if (!HAS_C) begin : g_noc
      wire _unused = &{1'b0, c};
   end
endmodule

// General multiply: y = a * b mod 257, for a, b in [0, 256].
// 256 = -1, so an 8 x 8 multiply covers everything: with a, b < 256,
// p = hi * 256 + lo = lo - hi (mod 257), and 256 operands just negate.
module ntt_mulq (
		  input wire [8:0]  a,
		  input wire [8:0]  b,
		  output wire [8:0] y
		 );
   wire [15:0] p  = a[7:0] * b[7:0];
   wire [9:0]  d  = {2'b0, p[7:0]} - {2'b0, p[15:8]};
   wire [8:0]  r  = d[9] ? (d[8:0] + 9'd257) : d[8:0];
   wire [8:0]  v  = a[8] ? b : a;                          // the operand to negate
   wire [8:0]  nv = (v == 9'd0) ? 9'd0 : (9'd257 - v);
   assign y = (a[8] & b[8]) ? 9'd1 : (a[8] | b[8]) ? nv : r;
endmodule
