/* 
 * -- arithmetic.v
 * 
 * SPDX-License-Identifier: MIT
 * 
 * Modulo arithmetic for Z/q (q = 257) finite integral field. Operates
 * on 9-bit width values with all final reductions ot [0, 256].
 */

// 2^8 = 256 = -1 (mod 257) is equivalent to lo_byte - hi_part

`default_nettype none

// a + b mod 257
module ntt_addq (
		  input wire [8:0]  a,
		  input wire [8:0]  b,
		  output wire [8:0] y
		 );
   wire [9:0] s  = a + b;
   wire [9:0] sr = s - 10'd257;
   assign y = sr[9] ? s[8:0] : sr[8:0];      // subtract 257 if s >= 257
endmodule // ntt_addq

// a - b mod 257
module ntt_subq (
		  input wire [8:0]  a,
		  input wire [8:0]  b,
		  output wire [8:0] y
		 );
   wire [9:0] d  = {1'b0, a} - {1'b0, b};
   wire [9:0] dr = d + 10'd257;
   assign y = d[9] ? dr[8:0] : d[8:0];       // add 257 if negative
endmodule // ntt_subq

// Twiddle multiplier: y = x * c * 2^j mod 257.
// c is a small constant (<= 25), j is 0..15.  Because 2^8 = -1, j >= 8 means
// "negate".  No general 9x9 multiplier and no Barrett/Montgomery reduction.
module ntt_mulw #(
		   parameter HAS_C = 1 // 0: c is always 1, drop the small multiplier
		  ) (
		      input wire [8:0]	x,
		      input wire [4:0]	c,
		      input wire [3:0]	j,
		      output wire [8:0]	y
		     );
   // step 1: x * c, then fold: lo - hi
   wire [13:0] p  = HAS_C ? x * c : {5'd0, x};
   wire [9:0]  p1 = {2'b0, p[7:0]} - {4'b0, p[13:8]};
   wire [8:0]  y1 = p1[9] ? (p1[8:0] + 9'd257) : p1[8:0];
   // step 2: shift by j[2:0], fold again
   wire [15:0] z  = {7'd0, y1} << j[2:0];
   wire [9:0]  z1 = {2'b0, z[7:0]} - {1'b0, z[15:8]};
   wire [8:0]  y2 = z1[9] ? (z1[8:0] + 9'd257) : z1[8:0];
   // step 3: 2^8 = -1
   wire [8:0]  yn = (y2 == 9'd0) ? 9'd0 : (9'd257 - y2);
   assign y = j[3] ? yn : y2;
endmodule // ntt_mulw

