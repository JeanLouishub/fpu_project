
//=======================================================
//  MyARM
//=======================================================

module MyDE0_Nano(

//////////// CLOCK //////////
input logic 		          		CLOCK_50,

//////////// LED //////////
output logic		     [7:0]		LED,

//////////// KEY //////////
input logic 		     [1:0]		KEY,

//////////// SW //////////
input logic 		     [3:0]		SW,

//////////// SDRAM //////////
output logic		    [12:0]		DRAM_ADDR,
output logic		     [1:0]		DRAM_BA,
output logic		          		DRAM_CAS_N,
output logic		          		DRAM_CKE,
output logic		          		DRAM_CLK,
output logic		          		DRAM_CS_N,
inout logic 		    [15:0]		DRAM_DQ,
output logic		     [1:0]		DRAM_DQM,
output logic		          		DRAM_RAS_N,
output logic		          		DRAM_WE_N,

//////////// EPCS //////////
output logic		          		EPCS_ASDO,
input logic 		          		EPCS_DATA0,
output logic		          		EPCS_DCLK,
output logic		          		EPCS_NCSO,

//////////// Accelerometer and EEPROM //////////
output logic		          		G_SENSOR_CS_N,
input logic 		          		G_SENSOR_INT,
output logic		          		I2C_SCLK,
inout logic 		          		I2C_SDAT,

//////////// ADC //////////
output logic		          		ADC_CS_N,
output logic		          		ADC_SADDR,
output logic		          		ADC_SCLK,
input logic 		          		ADC_SDAT,

//////////// 2x13 GPIO Header //////////
inout logic 		    [12:0]		GPIO_2,
input logic 		     [2:0]		GPIO_2_IN,

//////////// GPIO_0, GPIO_0 connect to GPIO Default //////////
inout logic 		    [33:0]		GPIO_0_PI,
input logic 		     [1:0]		GPIO_0_PI_IN,

//////////// GPIO_1, GPIO_1 connect to GPIO Default //////////
inout logic 		    [33:0]		GPIO_1,
input logic 		     [1:0]		GPIO_1_IN
);			 

//=======================================================
//  MyARM
//=======================================================

	logic 		 	clk, reset;
   logic [31:0] 	WriteDataM, DataAdrM;
	logic 		 	MemWriteM;
	logic [31:0] 	PCF, InstrF, ReadDataM, ReadData_dmem, ReadData_spi;
	
	logic  			cs_dmem, cs_led, cs_spi, cs_irq,cs_fpu;
	logic [7:0] 	led_reg;
	logic 			irq_reg;
	logic [31:0]	spi_data;
	logic [31:0]    fpu_data;
	

	assign clk   = CLOCK_50;
	assign reset = GPIO_0_PI[1];
  
	// Instantiate processor and memories
	arm arm(clk, reset, PCF, InstrF, MemWriteM, DataAdrM, WriteDataM, ReadDataM);
	imem imem(PCF, InstrF);
	dmem dmem(clk, cs_dmem, MemWriteM, DataAdrM, WriteDataM, ReadData_dmem);
	fpumem fpu_mem(clk, reset, MemWriteM, cs_fpu, DataAdrM, WriteDataM, fpu_data);
	
	// Chip Select logic
	
	// Address MAP : 0x0000 - 0x03FF : RAM (255 words of 32 bits)
   //               0x0400 - 0x043F : SPI - 16 reg. of 32 bits
   //               0x0500 :        : LED Reg
   //               0x0600 :        : IRQ Reg (1 bit, to the Pi)
	//               0x0700 - 0x0713 : FPU registers


	assign cs_dmem   = ~DataAdrM[11] & ~DataAdrM[10];											// 0x-0-- to 0x-3--
	assign cs_spi    = ~DataAdrM[11] &  DataAdrM[10] & ~DataAdrM[9] & ~DataAdrM[8];	// 0x-4--
	assign cs_led    = ~DataAdrM[11] &  DataAdrM[10] & ~DataAdrM[9] &  DataAdrM[8];	// 0x-5--
	assign cs_irq    = ~DataAdrM[11] &  DataAdrM[10] &  DataAdrM[9] & ~DataAdrM[8];	// 0x-6--
	assign cs_fpu    = ~DataAdrM[11] &  DataAdrM[10] &  DataAdrM[9] &  DataAdrM[8];	// 0x-7--
	
	// Read Data
	always_comb
		if (cs_dmem) ReadDataM = ReadData_dmem;
		else if (cs_spi) ReadDataM = spi_data;
		else if (cs_led) ReadDataM = {24'h000000, led_reg};
		else if (cs_fpu) ReadDataM = fpu_data;
		else ReadDataM = 32'b0;
	
	// LED logic	
	assign LED = led_reg;	
	always_ff @(posedge clk)
    	if (MemWriteM & cs_led) led_reg <= WriteDataM[7:0];

	// IRQ logic : set by the ARM when the result is ready, cleared by the reset
	always_ff @(posedge clk)
		if (reset) irq_reg <= 1'b0;
		else if (MemWriteM & cs_irq) irq_reg <= WriteDataM[0];

	assign GPIO_0_PI[21] = irq_reg;	// IRQ = BCM17 on the Pi

	// Testbench
	assign GPIO_1[33]    = MemWriteM;
	assign GPIO_1[15:0]  = WriteDataM[15:0];
	assign GPIO_1[31:16] = ReadDataM[15:0];
	assign GPIO_2[12:0]  = DataAdrM[12:0];

//=======================================================
//  SPI
//=======================================================

	logic 			spi_clk, spi_cs, spi_mosi, spi_miso;

	spi_slave spi_slave_instance(
		.SPI_CLK    (spi_clk),
		.SPI_CS     (spi_cs),
		.SPI_MOSI   (spi_mosi),
		.SPI_MISO   (spi_miso),
		.Data_WE    (MemWriteM & cs_spi),
		.Data_Addr  (DataAdrM),
		.Data_Write (WriteDataM),
		.Data_Read  (spi_data),
		.Clk        (clk)
	);
	
	assign spi_clk  		= GPIO_0_PI[11];	// SCLK = pin 16 = GPIO_11
	assign spi_cs   		= GPIO_0_PI[9];	// CE0  = pin 14 = GPIO_9
	assign spi_mosi     	= GPIO_0_PI[15];	// MOSI = pin 20 = GPIO_15
	
	assign GPIO_0_PI[13] = spi_cs ? 1'bz : spi_miso;  // MISO = pin 18 = GPIO_13

//=======================================================
//  Processing Unit
//=======================================================


endmodule

//=======================================================
//  Memory
//=======================================================	

// FPU memory-mapped interface, v2: input and output FIFOs
//
//   0x700  W/R  A
//   0x704  W/R  B         a write PUSHES {op, A, B} into the input FIFO
//   0x708  W/R  CONFIG    [2:1] op (00 add, 01 sub, 10 mul, 11 div), sticky
//   0x70C  R    RESULT    oldest result (head of the output FIFO), reading has no side effect
//          W    ACK       any write POPS the output FIFO (read first, then acknowledge)
//   0x710  R    STATUS    [0] result available, [1] busy, [2] in FIFO full, [3] out FIFO full
//   0x714  R    OUT_COUNT number of results waiting in the output FIFO
//
// The ARM never waits for an operation: it pushes as fast as it can, the issue
// logic feeds processing_unit as soon as it is ready, results queue up in order.
// The ARM core is not modified: it only offers MemWriteM, so every side effect
// (push, pop) is triggered by a store; loads never change any state.
module fpumem(input  logic        clk, rst,
              input  logic        we,   // MemWriteM
              input  logic        cs,
              input  logic [31:0] a, wd,
              output logic [31:0] rd);

  localparam int DEPTH = 8;

  //--------------------------------------------------------------
  // Bus decode
  //--------------------------------------------------------------
  logic wr_a, wr_b, wr_cfg, wr_ack;
  assign wr_a   = cs & we & (a[4:2] == 3'd0);
  assign wr_b   = cs & we & (a[4:2] == 3'd1);   // also the push
  assign wr_cfg = cs & we & (a[4:2] == 3'd2);
  assign wr_ack = cs & we & (a[4:2] == 3'd3);   // the pop

  logic [31:0] reg_a, reg_b;
  logic [1:0]  reg_op;

  always_ff @(posedge clk, posedge rst)
    if (rst) begin
      reg_a <= '0; reg_b <= '0; reg_op <= '0;
    end else begin
      if (wr_a)   reg_a  <= wd;
      if (wr_b)   reg_b  <= wd;
      if (wr_cfg) reg_op <= wd[2:1];
    end

  //--------------------------------------------------------------
  // Input FIFO: one entry = {op, A, B} = 66 bits
  // B comes straight from the bus (reg_b is only written at the same edge)
  //--------------------------------------------------------------
  logic [65:0]              in_dout;
  logic                     in_empty, in_full, issue;
  logic [$clog2(DEPTH):0]   in_count;

  fifo #(.W(66), .DEPTH(DEPTH)) u_in (
    .clk   (clk),
    .rst   (rst),
    .push  (wr_b),
    .din   ({reg_op, reg_a, wd}),
    .pop   (issue),
    .dout  (in_dout),
    .empty (in_empty),
    .full  (in_full),
    .count (in_count)
  );

  //--------------------------------------------------------------
  // Issue logic
  //   - processing_unit must be ready (no division in progress)
  //   - there must be room in the output FIFO for every operation in flight
  //--------------------------------------------------------------
  logic                     pu_ready, pu_done;
  logic [31:0]              pu_result;
  logic [2:0]               inflight;          // operations inside processing_unit
  logic [$clog2(DEPTH):0]   out_count;
  logic                     out_empty, out_full;
  logic [31:0]              out_dout;

  assign issue = !in_empty && pu_ready && (out_count + inflight < DEPTH);

  always_ff @(posedge clk, posedge rst)
    if (rst) inflight <= '0;
    else     inflight <= inflight + issue - pu_done;

  processing_unit u_pu (
    .CLK    (clk),
    .RST    (rst),
    .start  (issue),
    .op     (in_dout[65:64]),
    .a      (in_dout[63:32]),
    .b      (in_dout[31:0]),
    .ready  (pu_ready),
    .result (pu_result),
    .done   (pu_done),
    .flags  ()
  );

  //--------------------------------------------------------------
  // Output FIFO: results, in order
  //--------------------------------------------------------------
  fifo #(.W(32), .DEPTH(DEPTH)) u_out (
    .clk   (clk),
    .rst   (rst),
    .push  (pu_done),
    .din   (pu_result),
    .pop   (wr_ack),
    .dout  (out_dout),
    .empty (out_empty),
    .full  (out_full),
    .count (out_count)
  );

  //--------------------------------------------------------------
  // Read mux
  //--------------------------------------------------------------
  logic busy;
  assign busy = !in_empty || (inflight != 0);

  always_comb
    case (a[4:2])
      3'd0:    rd = reg_a;
      3'd1:    rd = reg_b;
      3'd2:    rd = {29'b0, reg_op, 1'b0};
      3'd3:    rd = out_dout;                       // only meaningful if out_count != 0
      3'd4:    rd = {28'b0, out_full, in_full, busy, !out_empty};
      3'd5:    rd = 32'(out_count);
      default: rd = 32'b0;
    endcase

endmodule

module dmem(input logic clk, we, cs,
				input logic [31:0] a, wd,
            output logic [31:0] rd);
				
  logic [31:0] RAM[255:0];
    
assign rd = RAM[a[31:2]]; // word aligned

always_ff @(posedge clk)
    if (cs & we) RAM[a[31:2]] <= wd;
endmodule

module imem(input  logic [31:0] a,
            output logic [31:0] rd);
				
  logic [31:0] RAM[255:0];
  
initial $readmemh("MyProgram_Pipelined.hex",RAM);
assign rd = RAM[a[31:2]]; // word aligned

endmodule


