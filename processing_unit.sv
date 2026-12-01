// Pipelined floating-point unit: add, sub, mul
//
//   Stage 1 : unpack -> cmp_align                                   -> R1
//   Stage 2 : alu (add/sub) | mul_core (mul) -> operation mux       -> R2
//   Stage 3 : normalize -> rounder -> special cases -> packer       -> result
//
// Latency: 3 cycles (done = start delayed by 3). A new operation can enter every cycle.
// Each operation carries a valid bit (v1, v2, done) that moves forward with its data.
// Only the valid bits are reset: junk in the data registers is ignored when valid = 0.
module processing_unit
import fpu_pkg::*;
(
  input  logic        CLK,
  input  logic        RST,
  input  logic        start,      // 1-cycle pulse: a, b, op are sampled in this cycle
  input  logic [1:0]  op,         // 00 add, 01 sub, 10 mul, 11 reserved
  input  logic [31:0] a,
  input  logic [31:0] b,
  output logic [31:0] result,
  output logic        done,       // 1-cycle pulse, 3 cycles after start
  output logic [4:0]  flags       // optional: invalid, div0, overflow, underflow, inexact
);

localparam logic [1:0] OP_MUL = 2'b10;

assign flags = '0; //not implemented yet

//==============================================================
// Valid bits: a 3-bit shift register that follows the data
//==============================================================
logic v1, v2;   // R1 / R2 hold a real operation

always_ff @(posedge CLK, posedge RST)
    if (RST) {v1, v2, done} <= '0;
    else     {v1, v2, done} <= {start, v1, v2};


//==============================================================
// Stage 1: unpack + cmp/align
//==============================================================
fp_unpacked_t ua, ub;         //unpacker --> cmp + align, R1

logic [7:0]  exp_out;         //cmp + align -> R1
logic [26:0] mant_a, mant_b;  //cmp + align -> R1

// 1. Unpacker
unpacker u_unpack_a (.x (a), .u (ua));
unpacker u_unpack_b (.x (b), .u (ub));

// 2. cmp + align (add/sub)
cmp_align u_cmp_align (
    .a       (ua),
    .b       (ub),
    .exp_out (exp_out),
    .mant_a  (mant_a),
    .mant_b  (mant_b)
);

//---- R1 ------------------------------------------------------
fp_unpacked_t r1_ua, r1_ub;   // needed by alu, mul_core, and carried to the special cases
logic [1:0]   r1_op;
logic [7:0]   r1_exp_out;
logic [26:0]  r1_mant_a, r1_mant_b;

always_ff @(posedge CLK) begin
    r1_ua      <= ua;
    r1_ub      <= ub;
    r1_op      <= op;
    r1_exp_out <= exp_out;
    r1_mant_a  <= mant_a;
    r1_mant_b  <= mant_b;
end


//==============================================================
// Stage 2: ALU (add/sub) or multiplier, then operation mux
//==============================================================
logic        result_sign;     //alu -> mux
logic [7:0]  result_exp;
logic [27:0] result_mant;

logic               mul_sign; //mul_core -> mux
logic signed [10:0] mul_exp;
logic        [47:0] mul_prod;

logic               norm_sign; //mux -> R2
logic signed [10:0] norm_exp;
logic        [47:0] norm_mant;

// 3. ALU (add/sub)
alu u_alu (
    .a           (r1_ua),
    .b           (r1_ub),
    .op          (r1_op[0]),
    .exp_out     (r1_exp_out),
    .mant_a      (r1_mant_a),
    .mant_b      (r1_mant_b),
    .result_sign (result_sign),
    .result_exp  (result_exp),
    .result_mant (result_mant)
);

// 3 bis. Multiplication: sign, exponent, mantissa product
// inputs come straight from R1, so Quartus can pack R1 into the embedded multiplier
mul_core u_mul (
    .a    (r1_ua),
    .b    (r1_ub),
    .sign (mul_sign),
    .exp  (mul_exp),
    .prod (mul_prod)
);

// select the operation before the shared normalizer
// both paths use the same format: [47] carry, [46] hidden bit, exp = exponent of bit 46
always_comb begin
    if (r1_op == OP_MUL) begin
        norm_sign = mul_sign;
        norm_exp  = mul_exp;
        norm_mant = mul_prod;
    end else begin
        norm_sign = result_sign;
        norm_exp  = $signed({3'b000, result_exp});
        norm_mant = {result_mant, 20'b0};
    end
end

//---- R2 ------------------------------------------------------
logic               r2_sign;
logic signed [10:0] r2_exp;
logic        [47:0] r2_mant;
fp_unpacked_t       r2_ua, r2_ub;   // for the special-case detection in stage 3
logic [1:0]         r2_op;

always_ff @(posedge CLK) begin
    r2_sign <= norm_sign;
    r2_exp  <= norm_exp;
    r2_mant <= norm_mant;
    r2_ua   <= r1_ua;
    r2_ub   <= r1_ub;
    r2_op   <= r1_op;
end


//==============================================================
// Stage 3: normalize -> round -> special cases -> pack
//==============================================================
fp_unpacked_t u_norm;   //normalizer -> rounder
logic rnd, stk;         //normalizer -> rounder

fp_unpacked_t u_rounded; //rounder -> muxes

fp_unpacked_t u_final_add, u_final_mul, u_final; //muxes -> packer

logic [31:0] packed_result; //packer -> output

// 4. Normalize (shared)
normalize u_norm_stage (
    .u_out (u_norm),
    .rnd   (rnd),
    .stk   (stk),
    .sign  (r2_sign),
    .exp   (r2_exp),
    .mant  (r2_mant)
);

// 5. Round (shared)
rounder u_round (
    .u_in  (u_norm),
    .rnd   (rnd),
    .stk   (stk),
    .u_out (u_rounded)
);

// 5.5 special cases (NaN, Inf, zero), detected from the operands carried in R2
result_mux u_mux (
    .a            (r2_ua),
    .b            (r2_ub),
    .op           (r2_op[0]),
    .result       (u_rounded),
    .final_result (u_final_add)
);

mul_special u_mul_special (
    .a            (r2_ua),
    .b            (r2_ub),
    .result       (u_rounded),
    .final_result (u_final_mul)
);

assign u_final = (r2_op == OP_MUL) ? u_final_mul : u_final_add;

// 6. packer (shared)
packer u_pack (
    .u      (u_final),
    .result (packed_result)
);

//---- output register (end of stage 3) ------------------------
// only loaded by a real operation, so result keeps the last value between operations
always_ff @(posedge CLK)
    if (v2) result <= packed_result;

endmodule