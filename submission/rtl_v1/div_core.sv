// Floating-point division: sign, exponent and mantissa quotient only.
// Iterative restoring division, 1 quotient bit per cycle (26 iterations + 1 load).
// Output uses the same format as mul_core, so it feeds the shared normalize + rounder:
//   value = mant / 2^46 * 2^(exp - 127)
// Special operands (NaN, inf, zero) are handled afterwards by div_special.
module div_core
    import fpu_pkg::*;
(
    input  logic                CLK,
    input  logic                RST,     // active high, same as processing_unit
    input  logic                start,   // 1-cycle pulse, operands valid
    input  fp_unpacked_t        a,       // dividend
    input  fp_unpacked_t        b,       // divisor

    output logic                busy,
    output logic                done,    // 1-cycle pulse, outputs valid
    output logic                sign,
    output logic signed [10:0]  exp,     // ea - eb + 127, can be < 1 or > 254
    output logic        [47:0]  mant
);

    // leading-zero count of a 24-bit mantissa (only != 0 for subnormals)
    function automatic logic [4:0] lzc24(input logic [23:0] m);
        lzc24 = 5'd24;
        for (int i = 0; i < 24; i++)
            if (m[i]) lzc24 = 5'(23 - i);   // last match = highest 1
    endfunction

    logic [4:0]  lza, lzb;
    logic [24:0] R;      // partial remainder, always < 2*D
    logic [23:0] D;      // normalized divisor, D[23] = 1
    logic [25:0] Q;      // quotient: Q[25] = integer bit, 25 fraction bits
    logic [4:0]  cnt;
    logic [25:0] diff;   // R - D, diff[25] = borrow

    assign lza  = lzc24(a.mant);
    assign lzb  = lzc24(b.mant);
    assign diff = {1'b0, R} - {2'b00, D};

    always_ff @(posedge CLK, posedge RST) begin
        if (RST) begin
            busy <= 1'b0;
            done <= 1'b0;
        end else begin
            done <= 1'b0;
            if (start && !busy) begin
                // pre-normalize both mantissas -> both in [1, 2)
                R    <= {1'b0, a.mant << lza};
                D    <= b.mant << lzb;
                Q    <= '0;
                cnt  <= 5'd25;
                sign <= a.sign ^ b.sign;
                exp  <= $signed({3'b000, a.exp}) - $signed({6'b0, lza})
                      - $signed({3'b000, b.exp}) + $signed({6'b0, lzb})
                      + 11'sd127;
                busy <= 1'b1;
            end else if (busy) begin
                Q <= {Q[24:0], ~diff[25]};                 // q_i = (R >= D)
                R <= (diff[25] ? R : diff[24:0]) << 1;     // restore or keep difference
                if (cnt == 5'd0) begin
                    busy <= 1'b0;
                    done <= 1'b1;
                end else
                    cnt <= cnt - 5'd1;
            end
        end
    end

    // Q[25] -> bit 46 (hidden-bit position), remainder != 0 -> sticky in bit 0
    assign mant = {1'b0, Q, 20'b0, |R};

endmodule