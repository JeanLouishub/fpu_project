`timescale 1ns/1ps
// Protocol test: emulates the Raspberry Pi (SPI mode 0, 1 MHz) and a
// dummy 3-cycle FPU (integer add/sub, just to check the plumbing).
module fpu(input logic clk, input logic [31:0] a, b, input logic [1:0] op,
           input logic valid_in, output logic [31:0] y, output logic [4:0] flags,
           output logic valid_out);
	logic [31:0] r[2:0]; logic [2:0] v;
	always_ff @(posedge clk) begin
		r[0] <= (op == 2'b01) ? a - b : a + b;  r[1] <= r[0]; r[2] <= r[1];
		v    <= {v[1:0], valid_in};
	end
	assign y = r[2]; assign valid_out = v[2]; assign flags = 5'b00001;
	initial v = 0;
endmodule

module tb;
	logic clk = 0, sclk = 0, cs = 1, mosi = 0, miso;
	always #10 clk = ~clk;                  // 50 MHz
	localparam HALF = 500;                  // 1 MHz SCLK

	top_fpu dut(.CLOCK_50(clk), .SPI_CLK(sclk), .SPI_CS(cs), .SPI_MOSI(mosi), .SPI_MISO(miso));

	task automatic xfer(input [7:0] cmd, input [31:0] din, output [31:0] dout);
		logic [39:0] tx, rx;
		tx = {cmd, din}; rx = 0;
		cs = 0; #(HALF);
		for (int i = 39; i >= 0; i--) begin
			mosi = tx[i]; #(HALF);
			sclk = 1; rx = {rx[38:0], miso}; #(HALF);   // sample on rising edge
			sclk = 0;
		end
		#(HALF); cs = 1; #(4*HALF);
		dout = rx[31:0];
	endtask

	logic [31:0] d; int errors = 0;
	task automatic op(input [31:0] a, b, input [1:0] code, input [31:0] exp_v);
		xfer(8'h82, {30'b0, code}, d);   // op
		xfer(8'h80, a, d);               // A
		xfer(8'h81, b, d);               // B -> start
		xfer(8'h00, 0, d);               // read result
		if (d !== exp_v) begin errors++; $display("FAIL %h %h op%0d -> %h (exp %h)", a, b, code, d, exp_v); end
		else $display("ok   %h %s %h = %h", a, code ? "-" : "+", b, d);
		xfer(8'h01, 0, d);               // read status
		$display("     status = %h (seq=%0d flags=%b)", d, d[31:16], d[4:0]);
	endtask

	initial begin
		#1000;
		op(32'h1234_5678, 32'h1111_1111, 2'b00, 32'h2345_6789);
		op(32'hDEAD_BEEF, 32'h0000_00EF, 2'b01, 32'hDEAD_BE00);
		op(32'h8000_0001, 32'h7FFF_FFFF, 2'b00, 32'h0000_0000);
		// pipelined trick: writing A (addr 0) returns misoRAM[0] = previous result
		xfer(8'h80, 32'h5, d);
		if (d !== 32'h0) begin errors++; $display("FAIL pipelined read %h", d); end
		else $display("ok   write-A also returned previous result %h", d);
		if (errors) $display("*** %0d ERRORS ***", errors); else $display("ALL PASSED");
		$finish;
	end
endmodule
