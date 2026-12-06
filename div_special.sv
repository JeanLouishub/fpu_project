// Special cases of the division (sign = sa ^ sb in every case):
//   NaN / x = NaN     0 / 0   = NaN     inf / inf = NaN
//   x / 0   = +/-inf  inf / x = +/-inf
//   0 / x   = +/-0    x / inf = +/-0
module div_special
    import fpu_pkg::*;
(
    input  fp_unpacked_t a,
    input  fp_unpacked_t b,
    input  fp_unpacked_t result,       // rounded result of div_core
    output fp_unpacked_t final_result,
    output logic         div_by_zero   // IEEE flag: finite non-zero / 0
);

    logic sign;

    always_comb begin
        sign         = a.sign ^ b.sign;
        final_result = result;
        div_by_zero  = 1'b0;

        if (a.is_nan || b.is_nan ||
            (a.is_zero && b.is_zero) || (a.is_inf && b.is_inf)) begin
            final_result         = '0;
            final_result.exp     = 8'hFF;
            final_result.mant    = 24'h1;
            final_result.is_nan  = 1'b1;
        end
        else if (a.is_inf || b.is_zero) begin
            final_result         = '0;
            final_result.sign    = sign;
            final_result.exp     = 8'hFF;
            final_result.is_inf  = 1'b1;
            div_by_zero          = b.is_zero && !a.is_inf;
        end
        else if (a.is_zero || b.is_inf) begin
            final_result         = '0;
            final_result.sign    = sign;
            final_result.is_zero = 1'b1;
        end
    end

endmodule
