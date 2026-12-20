`default_nettype none

// Self-checking testbench for fp_alu (signed addition of the aligned mantissas)
//  Part 1: directed tests on small numbers, aligned by hand
//          (5 = 1.25 * 2^2, 3 = 1.5 * 2^1, mantissas {hidden, frac, G, R, S})
//  Part 2: random tests checked against a reference model that works on
//          signed integers: (+/-)mant_a (+/-)mant_b, then sign and magnitude

module tb_alu;
  import fpu_pkg::*;

  fp_unpacked_t a, b;
  logic         op;                   // 0 = add, 1 = sub
  logic [7:0]   exp_out;
  logic [26:0]  mant_a, mant_b;
  logic         result_sign;
  logic [7:0]   result_exp;
  logic [27:0]  result_mant;

  fp_alu dut (
    .a(a), .b(b), .op(op), .exp_out(exp_out), .mant_a(mant_a), .mant_b(mant_b),
    .result_sign(result_sign), .result_exp(result_exp), .result_mant(result_mant)
  );

  int errors  = 0;
  int n_tests = 0;

  // Only the signs of a and b are used by fp_alu
  function automatic fp_unpacked_t mk(input logic s);
    fp_unpacked_t v;
    v         = '0;
    v.sign    = s;
    v.exp     = 8'd127;
    v.mant    = 24'h800000;
    return v;
  endfunction

  // ---------------------------------------------------------------
  // Reference model: signed integer sum, then sign and magnitude
  // ---------------------------------------------------------------
  task automatic ref_alu(input logic sa, sb, op_i, input logic [26:0] ma, mb,
                         output logic s, output logic [27:0] m);
    longint va, vb, sum;
    va  = sa          ? -longint'(ma) : longint'(ma);
    vb  = (sb ^ op_i) ? -longint'(mb) : longint'(mb);
    sum = va + vb;
    s   = (sum < 0);
    m   = 28'(s ? -sum : sum);
  endtask

  // Apply inputs and compare sign, exponent and mantissa
  task automatic check(input logic sa, sb, op_i, input logic [7:0] e,
                       input logic [26:0] ma, mb,
                       input logic exp_s, input logic [27:0] exp_m, input string name);
    a = mk(sa); b = mk(sb); op = op_i; exp_out = e; mant_a = ma; mant_b = mb;
    #1;
    n_tests++;
    if ({result_sign, result_exp, result_mant} !== {exp_s, e, exp_m}) begin
      errors++;
      $display("FAIL %-22s in: sa=%b sb=%b op=%b exp=%3d mant_a=%h mant_b=%h",
               name, sa, sb, op_i, e, ma, mb);
      $display("     got      sign=%b exp=%3d mant=%h", result_sign, result_exp, result_mant);
      $display("     expected sign=%b exp=%3d mant=%h", exp_s, e, exp_m);
    end else if (name != "")
      $display("ok   %-22s -> sign=%b exp=%3d mant=%h", name, result_sign, result_exp, result_mant);
  endtask

  localparam logic [26:0] M5 = {24'hA00000, 3'b000};        // 5 at exp 129
  localparam logic [26:0] M3 = {24'hC00000, 3'b000} >> 1;   // 3 aligned on exp 129

  logic        sa, sb, op_r, s_ref;
  logic [26:0] ma, mb;
  logic [27:0] m_ref;

  initial begin
    $display("=== Directed tests ===");
    //     sa sb op exp   mant_a mant_b   sign mant         name
    check(0, 0, 0, 129, M5, M3,      0, 28'h8000000, "(+5) + (+3) = 8");
    check(0, 0, 1, 129, M5, M3,      0, 28'h2000000, "(+5) - (+3) = 2");
    check(0, 0, 1, 129, M3, M5,      1, 28'h2000000, "(+3) - (+5) = -2");
    check(1, 0, 0, 129, M5, M3,      1, 28'h2000000, "(-5) + (+3) = -2");
    check(1, 0, 1, 129, M5, M3,      1, 28'h8000000, "(-5) - (+3) = -8");
    check(1, 1, 1, 129, M5, M3,      1, 28'h2000000, "(-5) - (-3) = -2");
    check(1, 0, 0, 129, M5, M5,      0, 28'h0000000, "(-5) + (+5) = 0");
    check(0, 0, 0, 129, 27'h7FFFFFF, 27'h7FFFFFF, 0, 28'hFFFFFFE, "largest sum, no overflow");

    $display("=== Random tests against reference model ===");
    repeat (50000) begin
      sa   = $urandom_range(1);
      sb   = $urandom_range(1);
      op_r = $urandom_range(1);
      ma   = 27'($urandom());
      mb   = ($urandom_range(3) == 0) ? ma : 27'($urandom());   // often equal: x - x = 0
      ref_alu(sa, sb, op_r, ma, mb, s_ref, m_ref);
      check(sa, sb, op_r, 8'($urandom()), ma, mb, s_ref, m_ref, "");   // "" = print only on failure
    end

    $display("==============================");
    if (errors == 0) $display("PASS: %0d tests", n_tests);
    else             $display("FAIL: %0d errors out of %0d tests", errors, n_tests);
    $display("==============================");
    $finish;
  end

endmodule
