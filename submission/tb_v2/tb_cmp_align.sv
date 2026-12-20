`default_nettype none

// Self-checking testbench for cmp_align (exponent compare and mantissa alignment)
//  Part 1: directed tests (equal exponents, a or b bigger, shift into G/R/S,
//          sticky, shift of 26, 27 and more)
//  Part 2: random tests checked against a reference model that computes the
//          shifted-out bits with a wide integer instead of a bit loop:
//          kept bits = floor(m * 2^-shift), sticky = 1 if anything was dropped

module tb_cmp_align;
  import fpu_pkg::*;

  fp_unpacked_t a, b;
  logic [7:0]   exp_out;
  logic [26:0]  mant_a, mant_b;        // {hidden, frac[22:0], G, R, S}

  cmp_align dut (.a(a), .b(b), .exp_out(exp_out), .mant_a(mant_a), .mant_b(mant_b));

  int errors  = 0;
  int n_tests = 0;

  function automatic fp_unpacked_t mk(input logic [7:0] e, input logic [23:0] m);
    fp_unpacked_t v;
    v      = '0;
    v.exp  = e;
    v.mant = m;
    return v;
  endfunction

  // ---------------------------------------------------------------
  // Reference model
  // ---------------------------------------------------------------
  function automatic logic [26:0] ref_shift(input logic [23:0] m, input int sh);
    logic [127:0] w;
    logic [26:0]  kept;
    // value with 101 fraction bits below S; any shift > 100 drops every bit into the
    // sticky, so it is capped to keep the dropped bits inside w
    w    = {m, 3'b000, 101'b0} >> ((sh > 100) ? 100 : sh);
    kept = w[127:101];
    return {kept[26:1], kept[0] | (|w[100:0])};
  endfunction

  task automatic ref_align(input fp_unpacked_t x, y,
                           output logic [7:0] e, output logic [26:0] mx, my);
    if (x.exp > y.exp) begin                 // x has the bigger exponent
      e  = x.exp;
      mx = {x.mant, 3'b000};
      my = ref_shift(y.mant, x.exp - y.exp);
    end else begin                           // equal exponents: no shift at all
      e  = y.exp;
      mx = ref_shift(x.mant, y.exp - x.exp);
      my = {y.mant, 3'b000};
    end
  endtask

  // Apply inputs and compare the three outputs
  task automatic check(input fp_unpacked_t x, y,
                       input logic [7:0] exp_e, input logic [26:0] exp_a, exp_b,
                       input string name);
    a = x; b = y;
    #1;
    n_tests++;
    if ({exp_out, mant_a, mant_b} !== {exp_e, exp_a, exp_b}) begin
      errors++;
      $display("FAIL %-28s in: a.exp=%3d a.mant=%h b.exp=%3d b.mant=%h",
               name, x.exp, x.mant, y.exp, y.mant);
      $display("     got      exp=%3d mant_a=%h mant_b=%h", exp_out, mant_a, mant_b);
      $display("     expected exp=%3d mant_a=%h mant_b=%h", exp_e, exp_a, exp_b);
    end else if (name != "")
      $display("ok   %-28s -> exp=%3d mant_a=%h mant_b=%h", name, exp_out, mant_a, mant_b);
  endtask

  fp_unpacked_t x, y;
  logic [7:0]   e_ref;
  logic [26:0]  a_ref, b_ref;

  initial begin
    $display("=== Directed tests ===");
    //            a                       b                       exp      mant_a       mant_b       name
    check(mk(10, 24'hC00000), mk(10, 24'hA00000), 8'd10, 27'h6000000, 27'h5000000, "equal exponents");
    check(mk(12, 24'h800000), mk(10, 24'hA00000), 8'd12, 27'h4000000, 27'h1400000, "a bigger by 2");
    check(mk(10, 24'hA00000), mk(12, 24'h800000), 8'd12, 27'h1400000, 27'h4000000, "b bigger by 2");
    check(mk(30, 24'h800000), mk( 5, 24'hFFFFFF), 8'd30, 27'h4000000, 27'h0000003, "shift 25: R and S");
    check(mk(20, 24'h800000), mk(19, 24'h800001), 8'd20, 27'h4000000, 27'h2000004, "shift 1: last bit into G");
    check(mk(20, 24'h800000), mk(17, 24'h800001), 8'd20, 27'h4000000, 27'h0800001, "shift 3: last bit into S");
    check(mk(20, 24'h800000), mk(16, 24'h800003), 8'd20, 27'h4000000, 27'h0400001, "shift 4: 2 bits to sticky");
    check(mk(40, 24'h800000), mk(14, 24'h800000), 8'd40, 27'h4000000, 27'h0000001, "shift 26: hidden bit in S");
    check(mk(40, 24'h800000), mk(13, 24'h800000), 8'd40, 27'h4000000, 27'h0000001, "shift 27: all to sticky");
    check(mk(254,24'h800000), mk( 1, 24'h800000), 8'd254,27'h4000000, 27'h0000001, "shift 253");
    check(mk(40, 24'h800000), mk(13, 24'h000000), 8'd40, 27'h4000000, 27'h0000000, "shift of a zero: no sticky");

    $display("=== Random tests against reference model ===");
    repeat (50000) begin
      x = mk(8'($urandom()), {$urandom_range(1), 23'($urandom())});
      // often close exponents, to cover the G/R/S and sticky bits
      if ($urandom_range(1)) y = mk(8'($urandom()), {$urandom_range(1), 23'($urandom())});
      else                   y = mk(8'(int'(x.exp) + $urandom_range(0, 60) - 30),
                                    {$urandom_range(1), 23'($urandom())});
      ref_align(x, y, e_ref, a_ref, b_ref);
      check(x, y, e_ref, a_ref, b_ref, "");   // "" = print only on failure
    end

    $display("==============================");
    if (errors == 0) $display("PASS: %0d tests", n_tests);
    else             $display("FAIL: %0d errors out of %0d tests", errors, n_tests);
    $display("==============================");
    $finish;
  end

endmodule
