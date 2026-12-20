`timescale 1ns/1ps
// Pipeline test of processing_unit: add / sub / mul pipelined, div multi-cycle.
//
// Every cycle the testbench may launch a new operation (start = 1). The expected
// result of each launched operation is pushed into a queue (the scoreboard).
// Every time done = 1, the result must match the OLDEST entry of the queue,
// exactly LAT (add/sub/mul) or LAT_DIV (div) cycles after its start.
//
// Rule followed by the testbench (same as fpumem): after a division is launched,
// no new operation starts until the division result has come out.
// Operations launched BEFORE a division may still be in flight.
//
//   1. back-to-back     : add/sub/mul EVERY cycle -> throughput must be 1 result / cycle
//   2. random gaps      : all 4 ops, start = 1 about 70 % of the cycles, junk when start = 0
//   3. op mixing        : add / sub / mul alternating every cycle on known operands
//   4. directed div     : corner cases (exact, rounding, specials, subnormals, overflow, underflow)
//   5. random div       : many random divisions, specials and subnormals included
//   6. div + full pipe  : 3 ops back-to-back, then a div right behind them, next op
//                         launched in the very cycle the div result comes out
//   7. reset in flight  : reset while the pipeline is full, then restart
//   8. reset during div : reset while the divider is busy, nothing may come out
//
// Change the random seed in ModelSim with:  vsim -sv_seed <n> ...
module tb_pu_pipe;
	import fpu_pkg::*;

	localparam int          LAT     = 3;            // add / sub / mul latency (cycles)
	localparam int          LAT_DIV = 30;           // div latency (cycles)
	localparam logic [1:0]  ADD = 2'b00, SUB = 2'b01, MUL = 2'b10, DIV = 2'b11;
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
	// Helpers
	//----------------------------------------------------------------
	function automatic bit is_nan (input logic [31:0] x); return x[30:23] == 8'hFF && x[22:0] != 0; endfunction
	function automatic bit is_inf (input logic [31:0] x); return x[30:23] == 8'hFF && x[22:0] == 0; endfunction
	function automatic bit is_zero(input logic [31:0] x); return x[30:0] == 0;                      endfunction

	function automatic string op_str(input logic [1:0] code);
		case (code)
			ADD:     return "+";
			SUB:     return "-";
			MUL:     return "*";
			default: return "/";
		endcase
	endfunction

	function automatic int lat_of(input logic [1:0] code);
		return (code == DIV) ? LAT_DIV : LAT;
	endfunction

	//----------------------------------------------------------------
	// Reference model: IEEE-754 single precision, computed by the simulator.
	// Division special cases are written out, so the simulator never divides by 0.
	//----------------------------------------------------------------
	function automatic logic [31:0] ref_fp(input logic [31:0] x, input logic [31:0] y, input logic [1:0] code);
		shortreal fx, fy, fr;
		logic     s;
		if (code == DIV) begin
			s = x[31] ^ y[31];
			if (is_nan(x) || is_nan(y) || (is_inf(x) && is_inf(y)) || (is_zero(x) && is_zero(y)))
				return 32'h7FC00000;                    // NaN
			if (is_inf(x) || is_zero(y)) return {s, 8'hFF, 23'h0};   // +/-inf
			if (is_zero(x) || is_inf(y)) return {s, 31'h0};          // +/-0
		end
		fx = $bitstoshortreal(x);
		fy = $bitstoshortreal(y);
		case (code)
			ADD:     fr = fx + fy;
			SUB:     fr = fx - fy;
			MUL:     fr = fx * fy;
			default: fr = fx / fy;
		endcase
		return $shortrealtobits(fr);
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

	// code = force_op if force_op >= 0, else random (div only if allow_div)
	task automatic rand_op(output logic [31:0] x, output logic [31:0] y, output logic [1:0] code,
	                       input bit allow_div = 0, input int force_op = -1);
		x = rand_fp();
		y = rand_fp();
		if (force_op >= 0)  code = 2'(force_op);
		else if (allow_div) code = 2'($urandom_range(0, 3));
		else                code = 2'($urandom_range(0, 2));
		if ($urandom_range(0, 3) == 0)                  // 25 %: b close to a -> cancellation / quotient near 1
			y = {1'($urandom), x[30:23] + 8'($urandom_range(0, 2)) - 8'd1, x[22:8], 8'($urandom)};
	endtask

	//----------------------------------------------------------------
	// Scoreboard
	//----------------------------------------------------------------
	typedef struct {
		logic [31:0] a, b, expv;
		logic [1:0]  op;
		longint      t;                                  // cycle of the start
		int          lat;                                // expected latency
	} op_t;

	op_t    exp_q[$];                                   // operations inside the pipeline, oldest first
	op_t    item;
	longint cyc = 0;
	int     n_sent = 0, n_checked = 0, n_div = 0, errors = 0;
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
				if (cyc - item.t != item.lat)
					fail($sformatf("%h %s %h: latency %0d cycles instead of %0d",
					     item.a, op_str(item.op), item.b, cyc - item.t, item.lat));
				if (!(result === item.expv || (is_nan(result) && is_nan(item.expv))))
					fail($sformatf("%h %s %h = %h, expected %h (%g instead of %g)",
					     item.a, op_str(item.op), item.b, result, item.expv,
					     $bitstoshortreal(result), $bitstoshortreal(item.expv)));
			end
		end
		else if (done !== 1'b0)
			fail("done is X");
		else if (exp_q.size() != 0 && cyc - exp_q[0].t >= exp_q[0].lat) begin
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
			exp_q.push_back('{a: x, b: y, op: code, expv: ref_fp(x, y, code), t: cyc, lat: lat_of(code)});
			n_sent++;
			if (code == DIV) n_div++;
		end
	endtask

	// one cycle without operation, junk on the inputs (op = 11 included: must be ignored)
	task automatic idle();
		step(0, $urandom, $urandom, 2'($urandom));
	endtask

	// wait until every operation in flight has come out
	task automatic wait_empty();
		while (exp_q.size() != 0) idle();
	endtask

	// launch one operation; after a division, wait for its result (fpumem rule)
	task automatic send(input logic [31:0] x, input logic [31:0] y, input logic [1:0] code);
		step(1, x, y, code);
		if (code == DIV) wait_empty();
	endtask

	// let the pipeline empty itself, then check that nothing else comes out
	task automatic drain();
		wait_empty();
		repeat (LAT + 2) idle();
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
	// Directed division vectors {a, b}: expected values come from ref_fp
	//----------------------------------------------------------------
	localparam int N_DIR = 28;
	localparam logic [31:0] DIV_VEC [N_DIR][2] = '{
		'{32'h40C00000, 32'h3FC00000},   //  6 / 1.5          = 4 (exact, remainder 0)
		'{32'h3F800000, 32'h40400000},   //  1 / 3            = 0x3EAAAAAB (round up)
		'{32'h3F800000, 32'h3FC00000},   //  1 / 1.5          quotient < 1 -> normalize shift
		'{32'h40000000, 32'h40400000},   //  2 / 3
		'{32'h3F800000, 32'h40E00000},   //  1 / 7
		'{32'hC0E00000, 32'h40000000},   // -7 / 2            = -3.5
		'{32'h40E00000, 32'hC0000000},   //  7 / -2           = -3.5
		'{32'hC0E00000, 32'hC0000000},   // -7 / -2           = 3.5
		'{32'h3F800000, 32'h3F800000},   //  1 / 1            = 1
		'{32'h3FFFFFFF, 32'h3F800001},   //  max mantissa / min mantissa
		'{32'h3F800001, 32'h3FFFFFFF},   //  min mantissa / max mantissa
		'{32'h12345678, 32'h12345678},   //  x / x            = 1
		'{32'h3F800000, 32'h00000000},   //  1 / +0           = +inf
		'{32'h3F800000, 32'h80000000},   //  1 / -0           = -inf
		'{32'h00000000, 32'h00000000},   //  0 / 0            = NaN
		'{32'h7F800000, 32'hFF800000},   //  inf / -inf       = NaN
		'{32'h7F800000, 32'h40000000},   //  inf / 2          = inf
		'{32'h40000000, 32'hFF800000},   //  2 / -inf         = -0
		'{32'h80000000, 32'h40A00000},   // -0 / 5            = -0
		'{32'h7FC00000, 32'h3F800000},   //  NaN / 1          = NaN
		'{32'h00000001, 32'h3F800000},   //  min subnormal / 1 (exact subnormal result)
		'{32'h007FFFFF, 32'h00000001},   //  subnormal / subnormal = 8388607 (both pre-normalized)
		'{32'h03800000, 32'h00000001},   //  2^-120 / 2^-149  = 2^29 (subnormal divisor)
		'{32'h00000003, 32'h00E00000},   //  subnormal / small normal -> normal result
		'{32'h3F800000, 32'h00000001},   //  1 / 2^-149       -> overflow, +inf
		'{32'h7F7FFFFF, 32'h3F000000},   //  max / 0.5        -> overflow, +inf
		'{32'h00800000, 32'h40400000},   //  min normal / 3   -> subnormal result, rounded
		'{32'h00800000, 32'h7F7FFFFF}    //  min normal / max -> underflow to 0
	};

	//----------------------------------------------------------------
	// Test sequence
	//----------------------------------------------------------------
	initial begin
		logic [31:0] x, y;
		logic [1:0]  code;
		int          n, e0;
		longint      t_div;

		// reset
		rst = 1; repeat (3) @(negedge clk);
		step(0, 0, 0, ADD, 1);
		step(0, 0, 0, ADD, 0);

		// ---- 1. back-to-back: one add/sub/mul every cycle ----
		n = 2000; e0 = errors;
		begin_phase("1. back-to-back: 1 add/sub/mul per cycle");
		repeat (n) begin rand_op(x, y, code); step(1, x, y, code); end
		drain();
		if (phase_done != n || last_done - first_done != n - 1)
			fail($sformatf("throughput: %0d results in %0d cycles, expected %0d in %0d",
			     phase_done, last_done - first_done + 1, n, n));
		else
			$display("ok   %0d results in %0d consecutive cycles -> 1 result / cycle", n, n);
		end_phase(e0);

		// ---- 2. random gaps, all 4 operations ----
		e0 = errors;
		begin_phase("2. random gaps, add/sub/mul/div (start = 1 about 70 % of the cycles)");
		repeat (5000) begin
			rand_op(x, y, code, 1);
			if ($urandom_range(0, 9) < 7) send(x, y, code);
			else                          idle();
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

		// ---- 4. directed divisions ----
		e0 = errors;
		begin_phase("4. directed divisions (rounding, specials, subnormals, over/underflow)");
		for (int i = 0; i < N_DIR; i++) send(DIV_VEC[i][0], DIV_VEC[i][1], DIV);
		drain();
		end_phase(e0);

		// ---- 5. random divisions ----
		e0 = errors;
		begin_phase("5. random divisions");
		repeat (5000) begin rand_op(x, y, code, 1, DIV); send(x, y, code); end
		drain();
		end_phase(e0);

		// ---- 6. division behind a full pipeline, tight restart ----
		// 3 ops back-to-back, a div right behind them, then the next op is launched
		// in the cycle the div result comes out (done = 1).
		e0 = errors;
		begin_phase("6. div entering a full pipeline, restart in the done cycle");
		repeat (300) begin
			repeat (3) begin rand_op(x, y, code); step(1, x, y, code); end
			rand_op(x, y, code, 1, DIV);
			step(1, x, y, code);
			t_div = cyc;
			while (cyc < t_div + LAT_DIV - 1) idle();   // the next step() is the done cycle
		end
		drain();
		end_phase(e0);

		// ---- 7. reset while the pipeline is full ----
		e0 = errors;
		begin_phase("7. reset while operations are in flight");
		repeat (20) begin rand_op(x, y, code); step(1, x, y, code); end
		step(1, 32'h3F800000, 32'h3F800000, ADD, 1);    // reset, with a start at the same time (ignored)
		step(1, 32'h3F800000, 32'h3F800000, ADD, 1);
		repeat (LAT + 2) step(0, $urandom, $urandom, ADD);   // nothing may come out now
		repeat (50) begin rand_op(x, y, code); step(1, x, y, code); end   // restart
		drain();
		end_phase(e0);

		// ---- 8. reset while the divider is busy ----
		e0 = errors;
		begin_phase("8. reset during a division");
		repeat (20) begin
			rand_op(x, y, code, 1, DIV);
			step(1, x, y, code);
			repeat ($urandom_range(1, LAT_DIV - 3)) idle();   // reset somewhere in the division
			step(0, 0, 0, DIV, 1);
			step(0, 0, 0, DIV, 1);
			repeat (LAT_DIV + 2) idle();                // nothing may come out now
			rand_op(x, y, code, 1, DIV);                // the divider must work again
			send(x, y, code);
		end
		drain();
		end_phase(e0);

		// ---- summary ----
		$display("--- summary ---");
		$display("%0d operations sent (%0d divisions), %0d results checked", n_sent, n_div, n_checked);
		$display("latency %0d cycles (add/sub/mul), %0d cycles (div)", LAT, LAT_DIV);
		if (errors) $display("*** %0d ERREURS ***", errors);
		else        $display("TOUT EST OK");
		$finish;
	end
endmodule