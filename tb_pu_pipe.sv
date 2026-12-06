`timescale 1ns/1ps
// Pipeline test of processing_unit: several operations in flight at the same time.
//
// Every cycle the testbench may launch a new operation (start = 1). The expected
// result of each launched operation is pushed into a queue (the scoreboard).
// Every time done = 1, the result must match the OLDEST entry of the queue,
// exactly LAT cycles after its start.
//
//   1. back-to-back   : one operation EVERY cycle -> throughput must be 1 result / cycle
//   2. random gaps    : start = 1 about 70 % of the cycles, junk on a/b/op when start = 0
//   3. op mixing      : add / sub / mul alternating every cycle on known operands
//   4. reset in flight: reset while the pipeline is full, then restart
//
// Change the random seed in ModelSim with:  vsim -sv_seed <n> ...
module tb_pu_pipe;
	import fpu_pkg::*;

	localparam int          LAT = 3;               // expected latency (cycles)
	localparam logic [1:0]  ADD = 2'b00, SUB = 2'b01, MUL = 2'b10;
	localparam logic [1:0]  PATTERN [6] = '{ADD, MUL, SUB, MUL, ADD, SUB};   // used in phase 3

	logic        clk = 0, rst = 0;
	logic        start = 0;
	logic [1:0]  op = ADD;
	logic [31:0] a = '0, b = '0;
	logic [31:0] result;
	logic        done;
	logic [4:0]  flags;

	processing_unit dut(
		.CLK(clk), .RST(rst), .start(start), .op(op), .a(a), .b(b),
		.result(result), .done(done), .flags(flags)
	);

	always #10 clk = ~clk;                          // 50 MHz

	//----------------------------------------------------------------
	// Reference model: IEEE-754 single precision, computed by the simulator
	//----------------------------------------------------------------
	function automatic logic [31:0] ref_fp(input logic [31:0] x, input logic [31:0] y, input logic [1:0] code);
		shortreal fx, fy, fr;
		fx = $bitstoshortreal(x);
		fy = $bitstoshortreal(y);
		case (code)
			ADD:     fr = fx + fy;
			SUB:     fr = fx - fy;
			default: fr = fx * fy;
		endcase
		return $shortrealtobits(fr);
	endfunction

	function automatic bit is_nan(input logic [31:0] x);
		return x[30:23] == 8'hFF && x[22:0] != 0;
	endfunction

	function automatic string op_str(input logic [1:0] code);
		return code == ADD ? "+" : code == SUB ? "-" : "*";
	endfunction

	//----------------------------------------------------------------
	// Random operands: a mix of normal numbers, special values, subnormals,
	// and pairs with close exponents (cancellation in subtraction)
	//----------------------------------------------------------------
	localparam logic [31:0] SPECIALS [10] = '{
		32'h00000000, 32'h80000000, 32'h7F800000, 32'hFF800000, 32'h7FC00000,
		32'h00000001, 32'h807FFFFF, 32'h7F7FFFFF, 32'h00800000, 32'h3F800000 };

	function automatic logic [31:0] rand_fp();
		int k;
		k = $urandom_range(0, 9);
		if (k == 0)      return SPECIALS[$urandom_range(0, 9)];                              // special value
		else if (k == 1) return {1'($urandom), 8'h00, 23'($urandom)};                         // subnormal
		else if (k <= 7) return {1'($urandom), 8'($urandom_range(100, 154)), 23'($urandom)};  // "everyday" numbers
		else             return $urandom;                                                    // any bit pattern
	endfunction

	task automatic rand_op(output logic [31:0] x, output logic [31:0] y, output logic [1:0] code);
		x    = rand_fp();
		y    = rand_fp();
		code = 2'($urandom_range(0, 2));                // add, sub or mul (11 is reserved)
		if ($urandom_range(0, 3) == 0)                  // 25 %: b close to a -> cancellation
			y = {1'($urandom), x[30:23] + 8'($urandom_range(0, 2)) - 8'd1, x[22:8], 8'($urandom)};
	endtask

	//----------------------------------------------------------------
	// Scoreboard
	//----------------------------------------------------------------
	typedef struct {
		logic [31:0] a, b, expv;
		logic [1:0]  op;
		longint      t;                                  // cycle of the start
	} op_t;

	op_t    exp_q[$];                                   // operations inside the pipeline, oldest first
	op_t    item;
	longint cyc = 0;
	int     n_sent = 0, n_checked = 0, errors = 0;
	longint first_done, last_done;                      // to measure the throughput of a phase
	int     phase_done;

	task automatic fail(input string msg);
		errors++;
		if (errors <= 15) $display("FAIL cycle %0d: %s", cyc, msg);
		if (errors == 15) $display("     (further errors not printed)");
	endtask

	// One clock cycle. On the falling edge (middle of the cycle, no race with the flip-flops):
	//   1. check what the pipeline outputs in this cycle
	//   2. apply the inputs for the next rising edge
	task automatic step(input bit s, input logic [31:0] x, input logic [31:0] y,
	                    input logic [1:0] code, input bit r = 0);
		@(negedge clk);
		cyc++;

		// ---- 1. check the output ----
		if (done === 1'b1) begin
			phase_done++;
			if (phase_done == 1) first_done = cyc;
			last_done = cyc;
			if (exp_q.size() == 0)
				fail($sformatf("done = 1 but no operation in the pipeline (result %h)", result));
			else begin
				item = exp_q.pop_front();
				n_checked++;
				if (cyc - item.t != LAT)
					fail($sformatf("latency %0d cycles instead of %0d", cyc - item.t, LAT));
				if (!(result === item.expv || (is_nan(result) && is_nan(item.expv))))
					fail($sformatf("%h %s %h = %h, expected %h (%g instead of %g)",
					     item.a, op_str(item.op), item.b, result, item.expv,
					     $bitstoshortreal(result), $bitstoshortreal(item.expv)));
			end
		end
		else if (done !== 1'b0)
			fail("done is X");
		else if (exp_q.size() != 0 && cyc - exp_q[0].t >= LAT) begin
			item = exp_q.pop_front();
			fail($sformatf("missing result for %h %s %h (started at cycle %0d)",
			     item.a, op_str(item.op), item.b, item.t));
		end

		// ---- 2. drive the next inputs ----
		rst   = r;
		start = s;
		a = x; b = y; op = code;
		if (r) exp_q.delete();                           // reset: everything in flight is lost
		else if (s) begin
			exp_q.push_back('{a: x, b: y, op: code, expv: ref_fp(x, y, code), t: cyc});
			n_sent++;
		end
	endtask

	// let the pipeline empty itself, with junk on the inputs
	task automatic drain();
		repeat (LAT + 2) step(0, $urandom, $urandom, 2'($urandom));
		if (exp_q.size() != 0) fail($sformatf("%0d operations never came out", exp_q.size()));
	endtask

	task automatic begin_phase(input string name);
		phase_done = 0;
		$display("--- %s ---", name);
	endtask

	task automatic end_phase(input int e0);
		if (errors == e0) $display("ok   %0d results checked", phase_done);
		else              $display("FAIL %0d errors in this phase", errors - e0);
	endtask

	//----------------------------------------------------------------
	// Test sequence
	//----------------------------------------------------------------
	initial begin
		logic [31:0] x, y;
		logic [1:0]  code;
		int          n, e0;

		// reset
		rst = 1; repeat (3) @(negedge clk);
		step(0, 0, 0, ADD, 1);
		step(0, 0, 0, ADD, 0);

		// ---- 1. back-to-back: one operation every cycle ----
		n = 2000; e0 = errors;
		begin_phase("1. back-to-back: 1 operation per cycle");
		repeat (n) begin rand_op(x, y, code); step(1, x, y, code); end
		drain();
		if (phase_done != n || last_done - first_done != n - 1)
			fail($sformatf("throughput: %0d results in %0d cycles, expected %0d in %0d",
			     phase_done, last_done - first_done + 1, n, n));
		else
			$display("ok   %0d results in %0d consecutive cycles -> 1 result / cycle", n, n);
		end_phase(e0);

		// ---- 2. random gaps, junk on the inputs when start = 0 ----
		e0 = errors;
		begin_phase("2. random gaps (start = 1 about 70 % of the cycles)");
		repeat (5000) begin
			rand_op(x, y, code);
			step($urandom_range(0, 9) < 7, x, y, code);
		end
		drain();
		end_phase(e0);

		// ---- 3. add / sub / mul alternating every cycle ----
		// operands also alternate: (3, 2) and (10, 4). Every op gives a different result,
		// so a stage using the op or the operands of the wrong operation is caught at once.
		e0 = errors;
		begin_phase("3. op mixing: add, mul, sub alternating every cycle");
		for (int i = 0; i < 60; i++) begin
			if (i % 2 == 0) step(1, 32'h40400000, 32'h40000000, PATTERN[i % 6]);   // 3, 2
			else            step(1, 32'h41200000, 32'h40800000, PATTERN[i % 6]);   // 10, 4
		end
		drain();
		end_phase(e0);

		// ---- 4. reset while the pipeline is full ----
		e0 = errors;
		begin_phase("4. reset while operations are in flight");
		repeat (20) begin rand_op(x, y, code); step(1, x, y, code); end
		step(1, 32'h3F800000, 32'h3F800000, ADD, 1);    // reset, with a start at the same time (ignored)
		step(1, 32'h3F800000, 32'h3F800000, ADD, 1);
		repeat (LAT + 2) step(0, $urandom, $urandom, ADD);   // nothing may come out now
		repeat (50) begin rand_op(x, y, code); step(1, x, y, code); end   // restart
		drain();
		end_phase(e0);

		// ---- summary ----
		$display("--- summary ---");
		$display("%0d operations sent, %0d results checked, latency %0d cycles", n_sent, n_checked, LAT);
		if (errors) $display("*** %0d ERREURS ***", errors);
		else        $display("TOUT EST OK");
		$finish;
	end
endmodule
