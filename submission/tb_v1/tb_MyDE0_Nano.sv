`timescale 1ns/1ps

module tb_MyDE0_Nano;

  logic        CLOCK_50;
  logic        reset;
  logic        spi_clk, spi_cs, spi_mosi;
  logic        spi_miso, irq;
  logic [31:0] result;
  wire  [33:0] GPIO_0_PI;

  assign GPIO_0_PI[1]  = reset;
  assign GPIO_0_PI[11] = spi_clk;
  assign GPIO_0_PI[9]  = spi_cs;
  assign GPIO_0_PI[15] = spi_mosi;
  assign spi_miso      = GPIO_0_PI[13];
  assign irq           = GPIO_0_PI[21];

  MyDE0_Nano dut (
    .CLOCK_50  (CLOCK_50),
    .GPIO_0_PI (GPIO_0_PI)
  );

  initial CLOCK_50 = 0;
  always #10 CLOCK_50 = ~CLOCK_50;

  task automatic spi_send(input logic [3:0] addr, input logic [31:0] data);
    logic [39:0] frame;
    frame = {1'b1, 3'b000, addr, data};
    spi_cs = 0;
    #200;
    for (int i = 39; i >= 0; i--) begin
      spi_mosi = frame[i];
      #100 spi_clk = 1;
      #100 spi_clk = 0;
    end
    #200;
    spi_cs = 1;
    #200;
  endtask

  task automatic spi_read(input logic [3:0] addr, output logic [31:0] data);
    logic [39:0] frame;
    frame = {1'b0, 3'b000, addr, 32'b0};
    spi_cs = 0;
    #200;
    for (int i = 39; i >= 0; i--) begin
      spi_mosi = frame[i];
      #100 spi_clk = 1;
      if (i < 32) data[i] = spi_miso;
      #100 spi_clk = 0;
    end
    #200;
    spi_cs = 1;
    #200;
  endtask

  initial begin
    spi_cs   = 1;
    spi_clk  = 0;
    spi_mosi = 0;
    reset    = 1;
    #100;
    spi_send(4'd0, 32'h3F800000);
    spi_send(4'd1, 32'h40000000);
    spi_send(4'd2, 32'd0);
    reset = 0;
    wait (irq == 1);
    spi_read(4'd2, result);
    $display("1 + 2 = %f  [%h]", $bitstoshortreal(result), result);
    $stop;
  end

endmodule
