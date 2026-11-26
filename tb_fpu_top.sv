// Top-level testbench: drives fpu_top through its register interface
// (load_a, load_b, start, wait for the result, clear) with the same vector files.
`timescale 1ns/1ps
module tb_fpu_top;
  logic        CLK = 0, RST = 1;
  logic [31:0] input_data_reg = '0;
  logic [7:0]  input_ctrl_reg1 = '0, input_config_reg2 = '0;
  logic [31:0] output_data_reg;

  fpu_top dut (.*);
  always #10 CLK = ~CLK;

  localparam LOAD_A = 8'h01, LOAD_B = 8'h02, START = 8'h04, CLEAR = 8'h08;

  string vec_file;
  int fd, n, errors, vop, timeout;
  logic [31:0] va, vb, vexp;

  function automatic bit is_nan(logic [31:0] x);
    return (x[30:23] == 8'hFF) && (x[22:0] != 0);
  endfunction

  task automatic write_ctrl(input logic [7:0] c, input logic [31:0] d);
    @(negedge CLK); input_ctrl_reg1 = c; input_data_reg = d;
    @(negedge CLK); input_ctrl_reg1 = '0;
  endtask

  initial begin
    if (!$value$plusargs("VEC=%s", vec_file)) vec_file = "vectors.txt";
    fd = $fopen(vec_file, "r");
    repeat (2) @(negedge CLK); RST = 0;
    while ($fscanf(fd, "%d %h %h %h\n", vop, va, vb, vexp) == 4) begin
      input_config_reg2 = {6'b0, vop[1:0]};
      write_ctrl(LOAD_A, va);
      write_ctrl(LOAD_B, vb);
      write_ctrl(START, '0);
      timeout = 0;
      // wait for the FSM to reach DONE (state encoding: 0 IDLE, 1 BUSY, 2 DONE)
      while (dut.state !== 2'd2 && timeout < 50) begin @(negedge CLK); timeout++; end
      n++;
      if (is_nan(vexp) ? !is_nan(output_data_reg) : (output_data_reg !== vexp)) begin
        errors++;
        if (errors <= 10) $display("MISMATCH op=%0d a=%h b=%h got=%h exp=%h", vop, va, vb, output_data_reg, vexp);
      end
      write_ctrl(CLEAR, '0);
    end
    $display("fpu_top %s: %0d vectors, %0d errors", vec_file, n, errors);
    $finish;
  end
endmodule
