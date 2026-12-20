
module cmp_align
    import fpu_pkg::*;
(
    input  fp_unpacked_t a,
    input  fp_unpacked_t b,

    output logic [7:0]  exp_out,
    output logic [26:0] mant_a,   // {hidden, frac[22:0], G, R, S}
    output logic [26:0] mant_b
);

    logic [7:0]  shift_amount;
    logic [26:0] mant_a_ext;
    logic [26:0] mant_b_ext;
    logic [26:0] small_ext;       // mantissa of the operand with the smaller exponent
    logic [26:0] small_shifted;
    logic        sticky;
    logic        a_bigger;

    always_comb begin

        // 3 extra bits (guard, round, sticky) are needed for correct RNE rounding
        // when an effective subtraction needs a 1-bit left normalization shift
        mant_a_ext = {a.mant, 3'b000};
        mant_b_ext = {b.mant, 3'b000};

        a_bigger     = (a.exp > b.exp);
        exp_out      = a_bigger ? a.exp : b.exp;
        shift_amount = a_bigger ? (a.exp - b.exp) : (b.exp - a.exp);
        small_ext    = a_bigger ? mant_b_ext : mant_a_ext;

        // sticky = OR of the bits shifted out. Fixed loop bound -> synthesizable.
        sticky = 1'b0;
        for (int i = 0; i < 27; i++)
            if (i < shift_amount) sticky = sticky | small_ext[i];

        if (shift_amount > 26) small_shifted = 27'b0;
        else                   small_shifted = small_ext >> shift_amount;
        small_shifted[0] = small_shifted[0] | sticky;

        mant_a = a_bigger ? mant_a_ext    : small_shifted;
        mant_b = a_bigger ? small_shifted : mant_b_ext;
    end

endmodule
