`timescale 1ns/1ps
// Board-level test: emulates the Raspberry Pi on the real pins of de0_fpu_top
// (SPI mode 0 at 500 kHz + IRQ line on GPIO_0_PI[21]) with the real FPU.
module tb_de0_fpu;
	logic clk = 0, sclk = 0, cs = 1, mosi = 0, rst = 0;
	wire  [33:0] gpio;
	wire  [7:0]  led;
	wire         miso, irq;

	de0_fpu_top dut(.CLOCK_50(clk), .LED(led), .GPIO_0_PI(gpio));

	assign gpio[1]  = rst;
	assign gpio[9]  = cs;
	assign gpio[11] = sclk;
	assign gpio[15] = mosi;
	assign miso     = gpio[13];
	assign irq      = gpio[21];

	always #10 clk = ~clk;                  // 50 MHz
	localparam HALF = 1000;                 // 500 kHz SCLK, like the Pi

	task automatic xfer(input [7:0] cmd, input [31:0] din, output [31:0] dout);
		logic [39:0] tx, rx;
		tx = {cmd, din}; rx = 0;
		cs = 0; #(HALF);
		for (int i = 39; i >= 0; i--) begin
			mosi = tx[i]; #(HALF);
			sclk = 1; rx = {rx[38:0], miso}; #(HALF);
			sclk = 0;
		end
		#(HALF); cs = 1; #(2*HALF);
		dout = rx[31:0];
	endtask

	int errors = 0, checks = 0;

	function automatic bit is_nan(input [31:0] x);
		return x[30:23] == 8'hFF && x[22:0] != 0;
	endfunction

	task automatic run(input shortreal a, input shortreal b, input [1:0] code);
		logic [31:0] d, ab, bb, exp_v, status;
		shortreal e;
		ab = $shortrealtobits(a); bb = $shortrealtobits(b);
		e  = (code == 2'b00) ? a + b : (code == 2'b01) ? a - b : a * b;
		exp_v = $shortrealtobits(e);
		checks++;

		xfer(8'h82, {30'b0, code}, d);       // op: also clears the IRQ line
		if (irq !== 1'b0) begin errors++; $display("FAIL IRQ not cleared by the write"); end
		xfer(8'h80, ab, d);                  // A
		if (irq !== 1'b0) begin errors++; $display("FAIL IRQ set before B was written"); end
		xfer(8'h81, bb, d);                  // B -> start
		if (irq !== 1'b1) begin errors++; $display("FAIL IRQ not set after the computation"); end
		xfer(8'h00, 0, d);                   // result
		xfer(8'h01, 0, status);              // status
		if (d === exp_v || (is_nan(d) && is_nan(exp_v)))
			$display("ok   %h %s %h = %h  (%g)  seq=%0d", ab, code == 0 ? "+" : code == 1 ? "-" : "*", bb, d,
			         $bitstoshortreal(d), status[31:16]);
		else begin
			errors++;
			$display("FAIL %h %s %h = %h, attendu %h  (%g au lieu de %g)", ab, code == 0 ? "+" : code == 1 ? "-" : "*",
			         bb, d, exp_v, $bitstoshortreal(d), e);
		end
	endtask

	initial begin
		rst = 1; #200; rst = 0; #1000;
		run(1.5,       2.25,     2'b00);
		run(3.0,       1.0,      2'b01);
		run(1.5,       -4.0,     2'b10);
		run(0.1,       0.2,      2'b00);
		run(100.0,     0.001,    2'b01);
		run(-7.5,      -2.5,     2'b00);
		run(3.14159,   2.71828,  2'b10);
		run(1.0e10,    1.0e-10,  2'b10);
		run(5.0,       5.0,      2'b01);
		run(0.0,       42.0,     2'b10);
		run(65504.0,   0.5,      2'b00);
		run(-0.375,    8.0,      2'b10);
		$display("LED = %b (IRQ = %b, %0d operations)", led, led[0], led[7:1]);
		if (errors) $display("*** %0d ERREURS sur %0d operations ***", errors, checks);
		else        $display("TOUT EST OK (%0d operations)", checks);
		$finish;
	end
endmodule
