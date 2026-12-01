`timescale 1ns/1ps
// Board-level test of the PIPELINED FPU.
// Emulates the Raspberry Pi on the real pins of de0_fpu_top (SPI mode 0 at 500 kHz
// + IRQ line on GPIO_0_PI[21]) and, in parallel, watches the pipeline inside the
// design (start -> v1 -> v2 -> done) to check its latency.
//
//   1. arithmetic through the Pi interface (add, sub, mul)
//   2. IEEE-754 corner cases (inf, NaN, overflow, subnormals, signed zero)
//   3. start written twice at 1: no new operation
//   4. start received while the FPGA is in reset: ignored, FPU still usable
//   5. reset while an operation is inside the pipeline: FPU not stuck
module tb_de0_pipe;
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

	localparam logic [1:0]  ADD = 2'b00, SUB = 2'b01, MUL = 2'b10;
	localparam logic [31:0] START = 32'h100;	// CTRL[8]
	localparam int          LAT   = 3;      // expected pipeline latency (clock cycles)

	//----------------------------------------------------------------
	// SPI transfer: 1 command byte + 32 data bits, full duplex
	//----------------------------------------------------------------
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

	task automatic check(input bit cond, input string msg);
		checks++;
		if (!cond) begin errors++; $display("FAIL %s", msg); end
	endtask

	function automatic bit is_nan(input [31:0] x);
		return x[30:23] == 8'hFF && x[22:0] != 0;
	endfunction

	function automatic string op_str(input [1:0] code);
		return code == ADD ? "+" : code == SUB ? "-" : "*";
	endfunction

	//----------------------------------------------------------------
	// Pipeline monitor
	// Samples on the falling edge (middle of the cycle): no race with the flip-flops.
	// Every start is timestamped; every done must come exactly LAT cycles later.
	//----------------------------------------------------------------
	longint cyc = 0;
	longint t_start[$];                     // start cycle of each operation still in the pipeline
	longint t0;
	int     n_start = 0, n_done = 0, lat_errors = 0, x_errors = 0;
	bit     armed = 0;                      // X check enabled once CTRL has been written

	always @(negedge clk) begin
		cyc++;
		if (armed && $isunknown({dut.u_pu.start, dut.u_pu.done})) begin
			x_errors++;
			if (x_errors <= 5) $display("FAIL X on start/done at cycle %0d", cyc);
		end
		if (dut.rst === 1'b1)
			t_start.delete();               // a reset empties the pipeline
		else begin
			if (dut.u_pu.start === 1'b1) begin
				n_start++;
				t_start.push_back(cyc);
			end
			if (dut.u_pu.done === 1'b1) begin
				n_done++;
				if (t_start.size() == 0) begin
					lat_errors++;
					$display("FAIL done without a matching start (cycle %0d)", cyc);
				end
				else begin
					t0 = t_start.pop_front();
					if (cyc - t0 != LAT) begin
						lat_errors++;
						$display("FAIL latency = %0d cycles, expected %0d", cyc - t0, LAT);
					end
				end
			end
		end
	end

	//----------------------------------------------------------------
	// One operation, exactly like the Pi does it
	//----------------------------------------------------------------
	task automatic run_bits(input [31:0] ab, input [31:0] bb, input [1:0] code,
	                        input [31:0] exp_v, input string name);
		logic [31:0] d, status, ctrl;
		int n0;
		ctrl = {30'b0, code};

		xfer(8'h82, ctrl, d);                // CTRL: op, start = 0 -> valid = 0
		check(irq === 1'b0, {name, ": IRQ still at 1 after start = 0"});
		xfer(8'h80, ab, d);                  // A
		xfer(8'h81, bb, d);                  // B: no computation yet
		check(irq === 1'b0, {name, ": IRQ set before the rising edge of start"});
		n0 = n_done;
		xfer(8'h82, ctrl | START, d);        // CTRL: start = 1 -> rising edge -> computation
		check(irq === 1'b1, {name, ": IRQ not set after the computation"});
		check(n_done == n0 + 1, $sformatf("%s: %0d results produced instead of 1", name, n_done - n0));
		xfer(8'h00, 0, d);                   // result
		xfer(8'h01, 0, status);              // status
		check(status[9:8] == 2'b10, $sformatf("%s: STATUS %h, expected valid=1 busy=0", name, status));

		checks++;
		if (d === exp_v || (is_nan(d) && is_nan(exp_v)))
			$display("ok   %h %s %h = %h  (%g)  %s", ab, op_str(code), bb, d, $bitstoshortreal(d), name);
		else begin
			errors++;
			$display("FAIL %h %s %h = %h, attendu %h  (%g au lieu de %g)  %s", ab, op_str(code), bb, d,
			         exp_v, $bitstoshortreal(d), $bitstoshortreal(exp_v), name);
		end
	endtask

	// expected value computed by the simulator (operands first rounded to single precision)
	task automatic run(input shortreal a, input shortreal b, input [1:0] code);
		logic [31:0] ab, bb;
		shortreal    af, bf, e;
		ab = $shortrealtobits(a);      bb = $shortrealtobits(b);
		af = $bitstoshortreal(ab);     bf = $bitstoshortreal(bb);
		e  = (code == ADD) ? af + bf : (code == SUB) ? af - bf : af * bf;
		run_bits(ab, bb, code, $shortrealtobits(e), "");
	endtask

	//----------------------------------------------------------------
	// Test sequence
	//----------------------------------------------------------------
	initial begin
		logic [31:0] d, s;
		int n0, d0;

		rst = 1; #200; rst = 0; #1000;

		$display("--- 1. arithmetic through the Pi interface ---");
		run(1.5,       2.25,     ADD);
		armed = 1;                           // CTRL written: no X allowed from now on
		run(3.0,       1.0,      SUB);
		run(1.5,       -4.0,     MUL);
		run(0.1,       0.2,      ADD);
		run(100.0,     0.001,    SUB);
		run(-7.5,      -2.5,     ADD);
		run(3.14159,   2.71828,  MUL);
		run(1.0e10,    1.0e-10,  MUL);
		run(5.0,       5.0,      SUB);
		run(0.0,       42.0,     MUL);
		run(65504.0,   0.5,      ADD);
		run(-0.375,    8.0,      MUL);

		$display("--- 2. IEEE-754 corner cases ---");
		run_bits(32'h7F800000, 32'h3F800000, ADD, 32'h7F800000, "inf + 1 = inf");
		run_bits(32'h7F800000, 32'h7F800000, SUB, 32'h7FC00000, "inf - inf = NaN");
		run_bits(32'h00000000, 32'h7F800000, MUL, 32'h7FC00000, "0 * inf = NaN");
		run_bits(32'h7FC00000, 32'h3F800000, ADD, 32'h7FC00000, "NaN + 1 = NaN");
		run_bits(32'h7F7FFFFF, 32'h40000000, MUL, 32'h7F800000, "max * 2 = inf (overflow)");
		run_bits(32'h7F7FFFFF, 32'h7F7FFFFF, ADD, 32'h7F800000, "max + max = inf (overflow)");
		run_bits(32'h3F800000, 32'h3F800000, SUB, 32'h00000000, "1 - 1 = +0");
		run_bits(32'h80000000, 32'h40A00000, MUL, 32'h80000000, "-0 * 5 = -0");
		run_bits(32'hC0000000, 32'h40400000, MUL, 32'hC0C00000, "-2 * 3 = -6");
		run_bits(32'h00800000, 32'h3F000000, MUL, 32'h00400000, "min normal * 0.5 = subnormal");
		run_bits(32'h00000001, 32'h00000001, ADD, 32'h00000002, "subnormal + subnormal");
		run_bits(32'h00800000, 32'h00000001, SUB, 32'h007FFFFF, "normal - subnormal = subnormal");
		run_bits(32'h1E3CE508, 32'h1E3CE508, MUL, 32'h000116C2, "1e-20 * 1e-20 = 1e-40 (underflow)");
		run_bits(32'h00000001, 32'h3F000000, MUL, 32'h00000000, "min subnormal * 0.5 = 0 (tie to even)");
		run_bits(32'h00000003, 32'h3F000000, MUL, 32'h00000002, "3 ulp * 0.5 = 2 ulp (tie to even)");

		$display("--- 3. start written twice at 1 ---");
		n0 = n_start;
		xfer(8'h82, START | MUL, d);         // start was already 1: no rising edge
		check(n_start == n0 && irq === 1'b1, "start written twice at 1 restarted the FPU");
		$display("ok   no new operation (%0d starts before, %0d after)", n0, n_start);

		$display("--- 4. start received during reset ---");
		xfer(8'h82, ADD, d);                 // start = 0
		xfer(8'h80, 32'h3F800000, d);        // A = 1.0
		xfer(8'h81, 32'h40000000, d);        // B = 2.0
		rst = 1; #200;
		n0 = n_start;
		xfer(8'h82, START | ADD, d);         // rising edge of start while in reset
		rst = 0; #1000;
		check(n_start == n0, "a start reached the FPU during reset");
		check(irq === 1'b0, "IRQ set by a start received during reset");
		xfer(8'h01, 0, s);
		check(s[9:8] == 2'b00, $sformatf("STATUS %h after reset, expected valid=0 busy=0", s));
		$display("ok   start ignored during reset, and no fake start when reset is released");
		run(2.0, 3.0, MUL);                  // the FPU must still work

		$display("--- 5. reset while an operation is inside the pipeline ---");
		xfer(8'h82, ADD, d);
		xfer(8'h80, 32'h40400000, d);        // A = 3.0
		xfer(8'h81, 32'h40800000, d);        // B = 4.0
		d0 = n_done;
		fork
			xfer(8'h82, START | ADD, d);     // launches the operation...
			begin                            // ...and the reset arrives 1 cycle later
				@(posedge dut.u_spi.fpu_start);
				@(negedge clk);
				rst = 1;
			end
		join
		#200; rst = 0; #1000;
		check(irq === 1'b0, "IRQ set after reset during an operation");
		xfer(8'h01, 0, s);
		check(s[9:8] == 2'b00, $sformatf("STATUS %h after reset, expected valid=0 busy=0 (FPU stuck?)", s));
		$display("ok   operation cancelled by the reset (%0d result), FPU not stuck", n_done - d0);
		run(-1.25, 0.5, SUB);                // the FPU must still work

		$display("--- pipeline ---");
		$display("%0d starts, %0d results, latency checked at %0d cycles", n_start, n_done, LAT);
		errors += lat_errors + x_errors;
		if (errors) $display("*** %0d ERREURS sur %0d verifications ***", errors, checks);
		else        $display("TOUT EST OK (%0d verifications)", checks);
		$finish;
	end
endmodule
