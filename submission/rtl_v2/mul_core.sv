// Floating-point multiplication: sign, exponent and mantissa product only.
// Normalization and rounding are done by the shared normalize + rounder blocks.
//   value of the product = prod / 2^46 * 2^(exp - 127)   (binary point after bit 46)
// Special operands (NaN, inf, zero) are handled afterwards by mul_special.
module mul_core
    import fpu_pkg::*;
(
    input  fp_unpacked_t        a,
    input  fp_unpacked_t        b,

    output logic                sign,
    output logic signed [10:0]  exp,    // ea + eb - 127, can be < 1 or > 254
    output logic        [47:0]  prod    // 1.xx * 1.xx = xx.xxxx (bit 47 = carry)
);

    assign sign = a.sign ^ b.sign;
    // unpacker gives exp = 1 for subnormals, so no special case is needed here
    assign exp  = $signed({3'b000, a.exp}) + $signed({3'b000, b.exp}) - 11'sd127;
    // 24x24 -> 48, maps onto the embedded multipliers
    assign prod = a.mant * b.mant;

endmodule
