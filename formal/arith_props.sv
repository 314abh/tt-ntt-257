// Formal properties: the mod-257 arithmetic is exact for all in-range inputs.
`default_nettype none
`ifndef C_W
 `define C_W 5
`endif
module arith_props (
    input wire [8:0] a, b, x,
    input wire [`C_W-1:0] c,
    input wire [3:0] j
);
  wire [8:0] y_add, y_sub, y_mul, y_shf, y_mq, yu_mul, yu_shf;
  ntt_addq u_add (.a(a), .b(b), .y(y_add));
  ntt_subq u_sub (.a(a), .b(b), .y(y_sub));
  ntt_mulw #(.HAS_C(1), .C_W(`C_W)) u_mul (.x(x), .c(c), .j(j), .y(y_mul), .yu(yu_mul));
  ntt_mulw #(.HAS_C(0), .C_W(`C_W)) u_shf (.x(x), .c(c), .j(j), .y(y_shf), .yu(yu_shf));
  ntt_mulq u_mq (.a(a), .b(b), .y(y_mq));

  // reference values, computed in 32 bits (x*c*2^15 < 2^32 for c < 2^8)
  wire [31:0] ref_add = ({23'd0, a} + {23'd0, b}) % 32'd257;
  wire [31:0] ref_sub = ({23'd0, a} + 32'd257 - {23'd0, b}) % 32'd257;
  wire [31:0] ref_mul = (({23'd0, x} * {{(32-`C_W){1'b0}}, c}) << j) % 32'd257;
  wire [31:0] ref_shf = ({23'd0, x} << j) % 32'd257;
  wire [31:0] ref_mulu = (({23'd0, x} * {{(32-`C_W){1'b0}}, c}) << j[2:0]) % 32'd257;  // sign dropped
  wire [31:0] ref_shfu = ({23'd0, x} << j[2:0]) % 32'd257;
  wire [31:0] ref_mq  = ({23'd0, a} * {23'd0, b}) % 32'd257;

  always @(*) begin
    assume (a <= 9'd256);
    assume (b <= 9'd256);
    assume (x <= 9'd256);
`ifdef CHECK_ADD
    assert ({23'd0, y_add} == ref_add);
`endif
`ifdef CHECK_SUB
    assert ({23'd0, y_sub} == ref_sub);
`endif
`ifdef CHECK_MUL
    assert ({23'd0, y_mul} == ref_mul);
    assert ({23'd0, yu_mul} == ref_mulu);
`endif
`ifdef CHECK_SHF
    assert ({23'd0, y_shf} == ref_shf);
    assert ({23'd0, yu_shf} == ref_shfu);
`endif
`ifdef CHECK_MULQ
    assert ({23'd0, y_mq} == ref_mq);
`endif
  end
endmodule
