`timescale 1ns / 1ps

// System testbench: the testbench plays the Raspberry Pi.
// For each test it does exactly what the Python driver does:
//   1. hold the ARM in reset and send A, B, op over SPI (indexes 0, 1, 2)
//   2. release the reset: the ARM program runs the FPU
//   3. wait for the IRQ (GPIO_0_PI[21] = BCM17)
//   4. read the result over SPI (index 2) and compare it to the expected value
// Needs MyProgram_Pipelined.hex in the simulation directory.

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

  // 50 MHz board clock (CLOCK_50)
  initial clk = 0;
  always #10 clk = ~clk;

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

  task automatic run_test(input string name, input logic [31:0] a, b,
                          input logic [1:0] op, input logic [31:0] expected);
    logic [31:0] result;
    int cycles;

    // 1. ARM held in reset while the Pi loads the operands
    reset = 1;
    spi_write(0, a);
    spi_write(1, b);
    spi_write(2, {30'b0, op});

    // 2. release the reset: the program starts at address 0
    @(negedge clk) reset = 0;
    if (irq !== 1'b0) $display("  ERROR: IRQ not cleared by the reset");

    // 3. wait for the IRQ (timeout after 1000 cycles of CLOCK_50 = 20 us)
    cycles = 0;
    while (irq !== 1'b1 && cycles < 1000) begin
      @(posedge clk);
      cycles++;
    end

    // 4. read the result
    if (irq !== 1'b1) begin
      $display("FAIL %-22s no IRQ after %0d ns", name, cycles * 20);
      n_fail++;
      return;
    end
    spi_read(2, result);
    if (result === expected) begin
      $display("OK   %-22s %h op%0d %h = %h  (IRQ after %0d ns)",
               name, a, op, b, result, cycles * 20);
      n_pass++;
    end else begin
      $display("FAIL %-22s %h op%0d %h = %h, expected %h",
               name, a, op, b, result, expected);
      n_fail++;
    end
  endtask

  initial begin
    reset = 1; spi_cs = 1; spi_clk = 0; spi_mosi = 0;
    #2000;                             // let the PLL start (system clock = 27.78 MHz)

    //        name                    A             B             op    expected
    run_test("1.5 + 2.25 = 3.75",     32'h3FC00000, 32'h40100000, 2'b00, 32'h40700000);
    run_test("1.5 - 2.25 = -0.75",    32'h3FC00000, 32'h40100000, 2'b01, 32'hBF400000);
    run_test("1.5 * 2.25 = 3.375",    32'h3FC00000, 32'h40100000, 2'b10, 32'h40580000);
    run_test("-3 * 0.5 = -1.5",       32'hC0400000, 32'h3F000000, 2'b10, 32'hBFC00000);
    run_test("0.1 + 0.2",             32'h3DCCCCCD, 32'h3E4CCCCD, 2'b00, 32'h3E99999A);
    run_test("100 - 100 = 0",         32'h42C80000, 32'h42C80000, 2'b01, 32'h00000000);
    run_test("inf * 0 = NaN",         32'h7F800000, 32'h00000000, 2'b10, 32'h7FC00000);

    $display("--------------------------------------------------");
    $display("%0d passed, %0d failed", n_pass, n_fail);
    $stop;
  end

endmodule
