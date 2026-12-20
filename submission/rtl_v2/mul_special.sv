// Special cases of the multiplication:
//   NaN * x      = NaN        inf * 0 = NaN
//   inf * x      = +/-inf     0 * x   = +/-0     (sign = sa ^ sb in every case)
module mul_special
    import fpu_pkg::*;
(
    input  fp_unpacked_t a,
    input  fp_unpacked_t b,
    input  fp_unpacked_t result,       // rounded result of mul_core
    output fp_unpacked_t final_result
);

    logic sign;

    always_comb begin
        sign         = a.sign ^ b.sign;
        final_result = result;

        if (a.is_nan || b.is_nan ||
            (a.is_inf && b.is_zero) || (a.is_zero && b.is_inf)) begin
            final_result         = '0;
            final_result.exp     = 8'hFF;
            final_result.mant    = 24'h1;
            final_result.is_nan  = 1'b1;
        end
        else if (a.is_inf || b.is_inf) begin
            final_result         = '0;
            final_result.sign    = sign;
            final_result.exp     = 8'hFF;
            final_result.is_inf  = 1'b1;
        end
        else if (a.is_zero || b.is_zero) begin
            final_result         = '0;
            final_result.sign    = sign;
            final_result.is_zero = 1'b1;
        end
    end

endmodule
