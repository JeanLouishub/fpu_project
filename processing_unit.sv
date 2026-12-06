module processing_unit
import fpu_pkg::*;
(
  input  logic        CLK,
  input  logic        RST,
  input  logic        start,      // 1-cycle pulse from fpumem
  input  logic [1:0]  op,         // 00 add, 01 sub, 10 mul, 11 reserved
  input  logic [31:0] a,
  input  logic [31:0] b,
  output logic [31:0] result,
  output logic        done,       // 1-cycle pulse when result is valid
  output logic [4:0]  flags       // optional: invalid, div0, overflow, underflow, inexact
);

localparam logic [1:0] OP_MUL = 2'b10;

logic is_mul;
assign is_mul = (op == OP_MUL);

//signals between stages
fp_unpacked_t ua, ub; //unpacker --> cmp + align, alu, mux, mul

logic [7:0]  exp_out;         //cmp + align -> alu
logic [26:0] mant_a, mant_b;  //cmp + align -> alu

logic        result_sign;     //alu -> normalizer
logic [7:0]  result_exp;      //alu -> normalizer
logic [27:0] result_mant;     //alu -> normalizer

logic               mul_sign;  //mul_core -> normalizer
logic signed [10:0] mul_exp;   //mul_core -> normalizer
logic        [47:0] mul_prod;  //mul_core -> normalizer

logic               norm_sign; //operation mux -> shared normalizer
logic signed [10:0] norm_exp;
logic        [47:0] norm_mant;

fp_unpacked_t u_norm;   //normalizer -> rounder
logic rnd, stk;         //normalizer -> rounder

fp_unpacked_t u_rounded; //rounder -> muxes

fp_unpacked_t u_final_add, u_final_mul, u_final; //muxes -> packer

logic [31:0] packed_result; //packer -> output

always_ff @(posedge CLK, posedge RST)
    if (RST) done <= 0; else done <= start;
always_ff @(posedge CLK)
    if (start) result <= packed_result;

assign flags = '0; //not implemented yet

//data Path
// 1. Unpacker
unpacker u_unpack_a (.x (a), .u (ua));
unpacker u_unpack_b (.x (b), .u (ub));

//2. cmp + align (add/sub)
cmp_align u_cmp_align (
    .a (ua),
    .b (ub),
    .exp_out (exp_out),
    .mant_a (mant_a),
    .mant_b (mant_b)
);

//3. ALU (add/sub)
fp_alu u_alu (
    .a (ua),
    .b (ub),
    .op (op[0]),
    .exp_out (exp_out),
    .mant_a (mant_a),
    .mant_b (mant_b),
    .result_sign (result_sign),
    .result_exp (result_exp),
    .result_mant (result_mant)
);

//3 bis. Multiplication: sign, exponent, mantissa product
mul_core u_mul (
    .a (ua),
    .b (ub),
    .sign (mul_sign),
    .exp (mul_exp),
    .prod (mul_prod)
);

// select the operation before the shared normalizer
// both paths use the same format: [47] carry, [46] hidden bit, exp = exponent of bit 46
always_comb begin
    if (is_mul) begin
        norm_sign = mul_sign;
        norm_exp  = mul_exp;
        norm_mant = mul_prod;
    end else begin
        norm_sign = result_sign;
        norm_exp  = $signed({3'b000, result_exp});
        norm_mant = {result_mant, 20'b0};
    end
end

//4. Normalize (shared)
normalize u_norm_stage (
    .u_out (u_norm),
    .rnd (rnd),
    .stk (stk),
    .sign (norm_sign),
    .exp (norm_exp),
    .mant (norm_mant)
);

//5. Round (shared)
rounder u_round (
    .u_in (u_norm),
    .rnd (rnd),
    .stk (stk),
    .u_out (u_rounded)
);

//5.5 result mux (special cases: NaN, Inf, zero)
result_mux u_mux (
    .a (ua),
    .b (ub),
    .op (op[0]),
    .result (u_rounded),
    .final_result (u_final_add)
);

mul_special u_mul_special (
    .a (ua),
    .b (ub),
    .result (u_rounded),
    .final_result (u_final_mul)
);

assign u_final = is_mul ? u_final_mul : u_final_add;

//6. packer (shared)
packer u_pack (
    .u (u_final),
    .result (packed_result)
);

endmodule
