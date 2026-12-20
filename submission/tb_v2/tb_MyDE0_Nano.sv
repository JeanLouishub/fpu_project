`timescale 1ns / 1ps

// System testbench for the FPU v2 (FIFOs in fpumem + batch driver on the ARM).
// The testbench plays the Raspberry Pi, exactly like the Python driver:
//   1. hold the ARM in reset and load one batch over SPI
//        index 0   : header  [3:0] N (>= 1), [4] mode (0 single-op, 1 mixed-op)
//        single-op : index 1 = op, then A_k = 2+2k, B_k = 3+2k          (N <= 7)
//        mixed-op  : op_k = 1+3k, A_k = 2+3k, B_k = 3+3k                 (N <= 5)
//   2. release the reset: the ARM pushes the batch, waits, pops the results
//   3. wait for the IRQ (GPIO_0_PI[21] = BCM17)
//   4. read result k at SPI index k and compare it to the expected value
//
// 9 directed tests, 1 directed mixed-op batch (N = 5) and 314 random operations
// in batches of 1, 5 and 7 (328 checks).
// Expected values for random tests come from the simulator's own IEEE-754
// single precision (shortreal), so operands are kept normal (no NaN payloads).
// Needs MyProgram_Pipelined.hex (v2 driver) in the simulation directory.

module tb_MyDE0_Nano;

  logic clk, reset;
  logic spi_clk, spi_cs, spi_mosi;
  wire  spi_miso, irq;

  wire [33:0] GPIO_0_PI;
  wire [33:0] GPIO_1;
  wire [12:0] GPIO_2;
  logic [7:0] LED;

  int n_pass = 0, n_fail = 0;

  MyDE0_Nano dut(
    .CLOCK_50  (clk),
    .LED       (LED),
    .GPIO_0_PI (GPIO_0_PI),
    .GPIO_1    (GPIO_1),
    .GPIO_2    (GPIO_2)
  );

  // Pi side of the connector (same pins as in the .qsf / Python code)
  assign GPIO_0_PI[1]  = reset;      // BCM19
  assign GPIO_0_PI[11] = spi_clk;    // SCLK
  assign GPIO_0_PI[9]  = spi_cs;     // CE0
  assign GPIO_0_PI[15] = spi_mosi;   // MOSI
  assign spi_miso      = GPIO_0_PI[13];
  assign irq           = GPIO_0_PI[21];

  // 50 MHz board clock (CLOCK_50 drives the ARM directly, no PLL)
  initial clk = 0;
  always #10 clk = ~clk;

  //----------------------------------------------------------------
  // SPI (unchanged)
  //----------------------------------------------------------------
  // One SPI mode-0 frame of 40 bits (header + 32-bit data), 5 MHz SCLK.
  // MOSI changes on the falling edge, MISO is sampled on the rising edge.
  task automatic spi_xfer(input logic [7:0] header, input logic [31:0] data_out,
                          output logic [31:0] data_in);
    logic [39:0] tx, rx;
    tx = {header, data_out};
    spi_cs = 0;
    #200;
    for (int i = 39; i >= 0; i--) begin
      spi_mosi = tx[i];
      #100 spi_clk = 1;
      rx[i] = spi_miso;
      #100 spi_clk = 0;
    end
    #200 spi_cs = 1;
    #400;
    data_in = rx[31:0];
  endtask

  task automatic spi_write(input logic [3:0] idx, input logic [31:0] data);
    logic [31:0] unused;
    spi_xfer({4'b1000, idx}, data, unused);
  endtask

  task automatic spi_read(input logic [3:0] idx, output logic [31:0] data);
    spi_xfer({4'b0000, idx}, 32'b0, data);
  endtask

  //----------------------------------------------------------------
  // Reference model and random operands
  //----------------------------------------------------------------
  function automatic logic [31:0] ref_fp(input logic [1:0] op, input logic [31:0] a, b);
    shortreal x, y;
    x = $bitstoshortreal(a);
    y = $bitstoshortreal(b);
    case (op)
      2'b00:   return $shortrealtobits(x + y);
      2'b01:   return $shortrealtobits(x - y);
      2'b10:   return $shortrealtobits(x * y);
      default: return $shortrealtobits(x / y);
    endcase
  endfunction

  // random normal number: random sign, exponent 2^-27 .. 2^27, random mantissa
  function automatic logic [31:0] rnd_fp();
    return {1'($urandom), 8'($urandom_range(100, 154)), 23'($urandom)};
  endfunction

  //----------------------------------------------------------------
  // Batch buffers (what the Pi sends) and fill helpers
  //----------------------------------------------------------------
  logic [1:0]  bop  [7];
  logic [31:0] ba   [7], bb [7], bexp [7];

  task automatic fill_single(input logic [1:0] op, input int n);
    for (int k = 0; k < n; k++) begin
      bop[k]  = op;
      ba[k]   = rnd_fp();
      bb[k]   = rnd_fp();
      bexp[k] = ref_fp(op, ba[k], bb[k]);
    end
  endtask

  task automatic fill_mixed(input int n);
    for (int k = 0; k < n; k++) begin
      bop[k]  = 2'($urandom);
      ba[k]   = rnd_fp();
      bb[k]   = rnd_fp();
      bexp[k] = ref_fp(bop[k], ba[k], bb[k]);
    end
  endtask

  task automatic set_entry(input int k, input logic [1:0] op,
                           input logic [31:0] a, b, expected);
    bop[k] = op; ba[k] = a; bb[k] = b; bexp[k] = expected;
  endtask

  //----------------------------------------------------------------
  // Cycle measurements (cycle 0 = first cycle after the ARM leaves reset)
  //   t_push : first push of the batch (STR to FPU B, 0x704)
  //   t_res  : last result written back to the SPI (STR to 0x4xx)
  //----------------------------------------------------------------
  int cyc, t_push, t_res;
  bit first_push;

  always @(posedge clk)
    if (reset) cyc <= 0;
    else       cyc <= cyc + 1;

  always @(posedge clk)
    if (!reset && dut.MemWriteM) begin
      if (dut.cs_fpu && dut.DataAdrM[4:2] == 3'd1 && !first_push) begin
        t_push     = cyc;
        first_push = 1;
      end
      if (dut.cs_spi) t_res = cyc;
    end

  //----------------------------------------------------------------
  // One batch: load over SPI, run the ARM, wait for the IRQ, check all results
  //----------------------------------------------------------------
  task automatic run_batch(input string name, input bit mixed, input int n,
                           output int cycles);
    logic [31:0] r;
    int errs;
    errs = 0;

    // 1. ARM held in reset while the Pi loads the batch
    reset = 1;
    spi_write(0, {27'b0, mixed, 4'(n)});
    if (!mixed) begin
      spi_write(1, {30'b0, bop[0]});
      for (int k = 0; k < n; k++) begin
        spi_write(4'(2 + 2*k), ba[k]);
        spi_write(4'(3 + 2*k), bb[k]);
      end
    end else begin
      for (int k = 0; k < n; k++) begin
        spi_write(4'(1 + 3*k), {30'b0, bop[k]});
        spi_write(4'(2 + 3*k), ba[k]);
        spi_write(4'(3 + 3*k), bb[k]);
      end
    end

    // 2. release the reset
    first_push = 0;
    @(negedge clk) reset = 0;
    if (irq !== 1'b0) $display("  ERROR: IRQ not cleared by the reset");

    // 3. wait for the IRQ (timeout: 2000 cycles = 40 us)
    cycles = 0;
    while (irq !== 1'b1 && cycles < 2000) begin
      @(posedge clk);
      cycles++;
    end
    if (irq !== 1'b1) begin
      $display("FAIL %-26s N=%0d  no IRQ after %0d cycles", name, n, cycles);
      n_fail += n;
      return;
    end

    // 4. read and check every result
    for (int k = 0; k < n; k++) begin
      spi_read(4'(k), r);
      if (r !== bexp[k]) begin
        errs++;
        $display("  FAIL #%0d: %h op%0d %h = %h, expected %h",
                 k, ba[k], mixed ? bop[k] : bop[0], bb[k], r, bexp[k]);
      end
    end
    n_pass += n - errs;
    n_fail += errs;
    $display("%s %-26s N=%0d  IRQ after %3d cycles | first push -> last result: %3d cycles",
             (errs == 0) ? "OK  " : "FAIL", name, n, cycles, t_res - t_push);
  endtask

  // one directed operation = single-op batch with N = 1
  task automatic run_test(input string name, input logic [31:0] a, b,
                          input logic [1:0] op, input logic [31:0] expected);
    int c;
    set_entry(0, op, a, b, expected);
    run_batch(name, 0, 1, c);
  endtask

  //----------------------------------------------------------------
  // Test sequence
  //----------------------------------------------------------------
  int c, c1, c7;

  initial begin
    reset = 1; spi_cs = 1; spi_clk = 0; spi_mosi = 0;
    #2000;

    $display("--- 1. directed tests (single-op, N = 1) ---");
    //        name                    A             B             op    expected
    run_test("1.5 + 2.25 = 3.75",     32'h3FC00000, 32'h40100000, 2'b00, 32'h40700000);
    run_test("1.5 - 2.25 = -0.75",    32'h3FC00000, 32'h40100000, 2'b01, 32'hBF400000);
    run_test("1.5 * 2.25 = 3.375",    32'h3FC00000, 32'h40100000, 2'b10, 32'h40580000);
    run_test("-3 * 0.5 = -1.5",       32'hC0400000, 32'h3F000000, 2'b10, 32'hBFC00000);
    run_test("0.1 + 0.2",             32'h3DCCCCCD, 32'h3E4CCCCD, 2'b00, 32'h3E99999A);
    run_test("100 - 100 = 0",         32'h42C80000, 32'h42C80000, 2'b01, 32'h00000000);
    run_test("3 / 1.5 = 2",           32'h40400000, 32'h3FC00000, 2'b11, 32'h40000000);
    run_test("1.33 / 2 = 0.665",      32'h3FAA3D71, 32'h40000000, 2'b11, 32'h3F2A3D71);
    run_test("inf * 0 = NaN",         32'h7F800000, 32'h00000000, 2'b10, 32'h7FC00000);

    $display("--- 2. directed mixed-op batch (N = 5, div in the middle) ---");
    set_entry(0, 2'b00, 32'h3FC00000, 32'h40100000, 32'h40700000);   // 1.5 + 2.25
    set_entry(1, 2'b11, 32'h40400000, 32'h3FC00000, 32'h40000000);   // 3 / 1.5
    set_entry(2, 2'b10, 32'h7F800000, 32'h00000000, 32'h7FC00000);   // inf * 0
    set_entry(3, 2'b01, 32'h42C80000, 32'h42C80000, 32'h00000000);   // 100 - 100
    set_entry(4, 2'b10, 32'hC0400000, 32'h3F000000, 32'hBFC00000);   // -3 * 0.5
    run_batch("mixed directed", 1, 5, c1);

    $display("--- 3. random single-op batches (per op: 1 x N = 1, 10 x N = 7) ---");
    // the first two batches of each operation also give the throughput:
    // (IRQ cycles at N = 7 - at N = 1) / 6 = ARM cycles per extra operation
    for (int op = 0; op < 4; op++) begin
      fill_single(2'(op), 1);
      run_batch($sformatf("random op%0d", op), 0, 1, c1);
      for (int i = 0; i < 10; i++) begin
        fill_single(2'(op), 7);
        run_batch($sformatf("random op%0d", op), 0, 7, c);
        if (i == 0) c7 = c;
      end
      $display("  => op%0d: %0.1f cycles per extra operation", op, (c7 - c1) / 6.0);
    end

    $display("--- 4. random mixed-op batches (N = 5) ---");
    repeat (6) begin
      fill_mixed(5);
      run_batch("random mixed", 1, 5, c);
    end

    $display("--------------------------------------------------");
    $display("%0d results passed, %0d failed", n_pass, n_fail);
    $stop;
  end

endmodule