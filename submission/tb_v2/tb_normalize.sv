`default_nettype none

// Self-checking testbench for normalize (shared normalizer of add/sub and mul)
//  Part 1: directed tests (exact, carry, cancellation, subnormal, mul underflow,
//          overflow, round and sticky bits, zero)
//  Part 2: random tests checked against a reference model that does NOT use a
//          leading-zero count with three cases, but the value of the number:
//          input  = mant * 2^(exp - 127 - 46)
//          output = P    * 2^(e   - 127 - 47), P with its leading 1 at bit 47,
//          e = smallest exponent >= 1 that keeps the value  ->  P = mant * 2^(exp + 1 - e)

module tb_normalize;
  import fpu_pkg::*;

  logic               sign;
  logic signed [10:0] exp;
  logic        [47:0] mant;
  fp_unpacked_t       u_out;
  logic               rnd, stk;

  normalize dut (.u_out(u_out), .rnd(rnd), .stk(stk), .sign(sign), .exp(exp), .mant(mant));

  int errors  = 0;
  int n_tests = 0;

  // Expected outputs
  typedef struct packed {
    fp_unpacked_t u;
    logic         rnd;
    logic         stk;
  } norm_out_t;

  function automatic norm_out_t mk(input logic        s,
                                   input logic [7:0]  e,
                                   input logic [23:0] m,
                                   input logic        z, inf,
                                   input logic        rnd_o, stk_o);
    norm_out_t o;
    o.u.sign    = s;
    o.u.exp     = e;
    o.u.mant    = m;
    o.u.is_zero = z;
    o.u.is_inf  = inf;
    o.u.is_nan  = 1'b0;
    o.rnd       = rnd_o;
    o.stk       = stk_o;
    return o;
  endfunction

  // ---------------------------------------------------------------
  // Reference model, written from the value of the number
  // ---------------------------------------------------------------
  function automatic norm_out_t ref_norm(input logic s, input int e_in, input logic [47:0] m);
    norm_out_t   o;
    int          p, e, k;
    logic [95:0] w;          // {P, 48 bits shifted out to the right}
    o = mk(s, 8'd0, 24'h0, 1'b0, 1'b0, 1'b0, 1'b0);

    if (m == 48'b0) begin    // exact zero: the exponent does not matter
      o.u.is_zero = 1'b1;
      return o;
    end

    p = 47;                  // position of the leading 1
    while (!m[p]) p--;

    e = e_in - 46 + p;       // exponent with the leading 1 at bit 47
    if (e < 1) e = 1;        // too small: stay at exp 1 (subnormal)

    k = e_in + 1 - e;        // P = m * 2^k
    if (k >= 0) w = {m << k, 48'b0};
    else        w = (-k >= 96) ? 96'b0 : ({m, 48'b0} >> -k);

    if (e >= 255) begin      // too big: infinity
      o.u.is_inf = 1'b1;
      o.u.exp    = 8'hFF;
      return o;
    end
    o.u.exp  = e[7:0];
    o.u.mant = w[95:72];
    o.rnd    = w[71];
    o.stk    = |w[70:0] | ((-k >= 96) && (m != 0));
    return o;
  endfunction

  // Apply inputs and compare with the expected outputs.
  // For an exact zero the exponent is not checked (it has no meaning).
  task automatic check(input logic s, input int e_in, input logic [47:0] m,
                       input norm_out_t expected, input string name);
    logic ok;
    sign = s; exp = e_in[10:0]; mant = m;
    #1;
    n_tests++;
    if (expected.u.is_zero)
      ok = (u_out.is_zero === 1'b1) && (u_out.sign === s) && (u_out.mant === 24'h0)
        && (u_out.is_inf === 1'b0) && (u_out.is_nan === 1'b0) && (rnd === 1'b0) && (stk === 1'b0);
    else
      ok = ({u_out, rnd, stk} === expected);
    if (!ok) begin
      errors++;
      $display("FAIL %-30s in: s=%b exp=%0d mant=%h", name, s, e_in, m);
      $display("     got      s=%b exp=%3d mant=%h z=%b i=%b n=%b rnd=%b stk=%b",
               u_out.sign, u_out.exp, u_out.mant, u_out.is_zero, u_out.is_inf, u_out.is_nan, rnd, stk);
      $display("     expected s=%b exp=%3d mant=%h z=%b i=%b n=%b rnd=%b stk=%b",
               expected.u.sign, expected.u.exp, expected.u.mant, expected.u.is_zero,
               expected.u.is_inf, expected.u.is_nan, expected.rnd, expected.stk);
    end else if (name != "")
      $display("ok   %-30s -> exp=%3d mant=%h rnd=%b stk=%b inf=%b zero=%b",
               name, u_out.exp, u_out.mant, rnd, stk, u_out.is_inf, u_out.is_zero);
  endtask

  int          e_r;
  logic [47:0] m_r;

  initial begin
    $display("=== Directed tests ===");
    //     s  exp   mant                         expected: s  exp      mant        z  inf rnd stk  name
    // add/sub: mant = {result_mant[27:0], 20'b0}, bit 46 = hidden bit
    check(0, 127, 48'h4000_0000_0000,       mk(0, 8'd127, 24'h800000, 0, 0, 0, 0), "1.0, already normalized");
    check(0, 127, 48'h8000_0000_0000,       mk(0, 8'd128, 24'h800000, 0, 0, 0, 0), "carry: 2.0 -> exp+1");
    check(1, 127, 48'hC000_0000_0000,       mk(1, 8'd128, 24'hC00000, 0, 0, 0, 0), "carry, negative: -3.0");
    check(0, 127, 48'h0000_0010_0000,       mk(0, 8'd101, 24'h800000, 0, 0, 0, 0), "cancellation: shift left 26");
    check(0, 127, 48'h4000_0040_0000,       mk(0, 8'd127, 24'h800000, 0, 0, 1, 0), "round bit only (tie)");
    check(0, 127, 48'h4000_0040_0001,       mk(0, 8'd127, 24'h800000, 0, 0, 1, 1), "round and sticky bits");
    check(0, 127, 48'h4000_0000_0001,       mk(0, 8'd127, 24'h800000, 0, 0, 0, 1), "sticky bit only");
    check(0, 128, 48'h8000_0080_0000,       mk(0, 8'd129, 24'h800000, 0, 0, 1, 0), "carry moves bit 23 to rnd");
    check(0, 127, 48'h0000_0000_0000,       mk(0, 8'd0,   24'h000000, 1, 0, 0, 0), "exact zero (x - x)");

    // subnormal results
    check(0,   0, 48'h4000_0000_0000,       mk(0, 8'd1,   24'h400000, 0, 0, 0, 0), "exp 0 -> subnormal");
    check(0,   5, 48'h0100_0000_0000,       mk(0, 8'd1,   24'h200000, 0, 0, 0, 0), "cancellation stops at exp 1");

    // mul: mant = a.mant * b.mant, exp = ea + eb - 127 (can be < 1 or > 254)
    check(0,  -1, 48'h4000_0000_0000,       mk(0, 8'd1,   24'h200000, 0, 0, 0, 0), "mul underflow: shift right 1");
    check(0, -22, 48'h4000_0000_0001,       mk(0, 8'd1,   24'h000001, 0, 0, 0, 1), "mul underflow: sticky");
    check(0, -60, 48'h4000_0000_0000,       mk(0, 8'd1,   24'h000000, 0, 0, 0, 1), "mul underflow: all to sticky");
    check(0, 254, 48'h8000_0000_0000,       mk(0, 8'hFF,  24'h000000, 0, 1, 0, 0), "overflow -> inf");
    check(1, 400, 48'h4000_0000_0000,       mk(1, 8'hFF,  24'h000000, 0, 1, 0, 0), "mul overflow -> -inf");
    check(0, 253, 48'h8000_0000_0000,       mk(0, 8'd254, 24'h800000, 0, 0, 0, 0), "largest exponent, no inf");

    $display("=== Random tests against reference model ===");
    repeat (50000) begin
      // exponent: normal range most of the time, sometimes mul underflow / overflow
      case ($urandom_range(3))
        0:       e_r = $urandom_range(0, 80) - 60;     // around exp 1 and below
        1:       e_r = $urandom_range(240, 300);       // around overflow
        default: e_r = $urandom_range(1, 254);
      endcase
      // mantissa: random, with a random number of leading zeros
      m_r = {$urandom(), $urandom()} >> $urandom_range(0, 48);
      sign = $urandom_range(1);
      check(sign, e_r, m_r, ref_norm(sign, e_r, m_r), "");   // "" = print only on failure
    end

    $display("==============================");
    if (errors == 0) $display("PASS: %0d tests", n_tests);
    else             $display("FAIL: %0d errors out of %0d tests", errors, n_tests);
    $display("==============================");
    $finish;
  end

endmodule
