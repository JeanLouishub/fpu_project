// Shared normalizer for add/sub and mul.
//
// Input format (same for both operations):
//   mant[47]    : carry bit   (result >= 2)
//   mant[46]    : hidden bit position (value = mant / 2^46 * 2^(exp - 127))
//   mant[45:0]  : fraction + guard/round/sticky bits
//   exp         : signed biased exponent of bit 46 (can be < 1 or > 254 for mul)
//
//   add/sub : mant = {result_mant[27:0], 20'b0},  exp = result_exp
//   mul     : mant = a.mant * b.mant (48 bits),   exp = ea + eb - 127
//
// Output: same format as before (24 kept bits + rnd + stk) for the shared rounder.
module normalize
    import fpu_pkg::*;
(
    output fp_unpacked_t        u_out,
    output logic                rnd,
    output logic                stk,

    input  logic                sign,
    input  logic signed [10:0]  exp,
    input  logic        [47:0]  mant
);

    logic signed [10:0] e1;       // exponent if the leading 1 were at bit 47
    logic        [5:0]  lz;       // leading zeros of mant (48 if mant == 0)
    logic        [5:0]  lshift;
    logic        [6:0]  rshift;
    logic        [95:0] wide;     // {mant, 48'b0} >> rshift, lower half -> sticky
    logic        [47:0] p;        // normalized mantissa, leading 1 at bit 47
    logic signed [10:0] e_n;      // final exponent
    logic               sticky_r;

    always_comb begin
        // Step 1: leading-zero count (priority encoder)
        lz = 6'd48;
        for (int i = 0; i < 48; i++)
            if (mant[i]) lz = 6'(47 - i);

        // Step 2: choose the shift. Goal: leading 1 at bit 47, exponent >= 1.
        e1       = exp + 11'sd1;
        lshift   = '0;
        rshift   = '0;
        e_n      = e1;
        if (e1 - $signed({5'b0, lz}) >= 11'sd1) begin
            // normal result (also covers the carry case: lz = 0 -> exp + 1)
            lshift = lz;
            e_n    = e1 - $signed({5'b0, lz});
        end else if (e1 >= 11'sd1) begin
            // full shift would give exp < 1: stop at exp = 1 -> subnormal result
            lshift = 6'(e1 - 11'sd1);
            e_n    = 11'sd1;
        end else begin
            // exponent already < 1 (mul underflow): shift right into the subnormal range
            rshift = (11'sd1 - e1 > 11'sd50) ? 7'd50 : 7'(11'sd1 - e1);
            e_n    = 11'sd1;
        end

        // Step 3: shift and extract kept bits, round bit, sticky bit
        wide     = {mant, 48'b0} >> rshift;
        sticky_r = |wide[47:0];
        p        = (rshift != 0) ? wide[95:48] : (mant << lshift);

        u_out.sign    = sign;
        u_out.is_nan  = 1'b0;
        u_out.is_zero = (mant == 48'b0);          // exact zero (x - x)
        u_out.is_inf  = (e_n >= 11'sd255);        // overflow -> +/-inf
        u_out.exp     = u_out.is_inf ? 8'hFF : e_n[7:0];
        u_out.mant    = u_out.is_inf ? 24'h0 : p[47:24];
        rnd           = u_out.is_inf ? 1'b0  : p[23];
        stk           = u_out.is_inf ? 1'b0  : (|p[22:0]) | sticky_r;
    end

endmodule
