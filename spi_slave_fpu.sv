//-------------------------------------------------------------
//
// SPI Module  -- course version + direct FPU port
//
// Frame (SPI mode 0, MSB first, 40 bits = 5 bytes, CS low for all 5):
//   MOSI : [ CMD ][ D31..D24 ][ D23..D16 ][ D15..D8 ][ D7..D0 ]
//   MISO : [ 0x00][ misoRAM[CMD[3:0]], MSB first           ]
//   CMD[7]   = 1 -> mosiRAM[CMD[3:0]] <= D  (write)
//   CMD[7]   = 0 -> read only
//   CMD[3:0] = register address (same address for read and write)
//
// Register map
//   mosiRAM (Pi -> FPGA)            misoRAM (FPGA -> Pi)
//   0 : operand A (IEEE-754)        0 : result   (IEEE-754)
//   1 : operand B  (write = START)  1 : status = {seq[15:0], 11'b0, flags[4:0]}
//   2 : op code                     2..15 : free / written by ARM (Data_WE)
//   3..15 : free (ARM can read them through Data_Read)
//
// irq output: goes to 0 on any SPI write, to 1 when the FPU result is stored
//

module spi_slave(
	input  logic 			SPI_CLK,
	input  logic			SPI_CS,
	input  logic 			SPI_MOSI,
	output logic 			SPI_MISO,
	input  logic 			Data_WE,
	input  logic[31:0] 	Data_Addr,
	input  logic[31:0] 	Data_Write,
	output logic[31:0] 	Data_Read,
	input  logic			Clk,

	// ---- FPU side (added) ----
	output logic[31:0]	fpu_a,
	output logic[31:0]	fpu_b,
	output logic[31:0]	fpu_op,
	output logic			fpu_start,		// 1-cycle pulse after B is written
	input  logic[31:0]	fpu_result,
	input  logic[4:0]		fpu_flags,		// e.g. {NV, DZ, OF, UF, NX}
	input  logic			fpu_done,		// 1-cycle pulse when result valid
	output logic			irq				// 1 = result ready, 0 after any write from the Pi
);

	logic [39:0] SPI_reg;


//---Input Registers -(from PI to ARM) ------------------------

	logic [31:0] mosiRAM[15:0];
	logic 		 mosiRAM_we;

	assign Data_Read = mosiRAM[Data_Addr[5:2]];

	always_ff @(posedge Clk) begin
		if (mosiRAM_we) mosiRAM[SPI_reg[35:32]] <= SPI_reg[31:0];
	end

	// FPU operands come straight out of the registers
	assign fpu_a  = mosiRAM[0];
	assign fpu_b  = mosiRAM[1];
	assign fpu_op = mosiRAM[2];

	// START: registered, so it fires the cycle the new B is visible
	always_ff @(posedge Clk)
		fpu_start <= mosiRAM_we & (SPI_reg[35:32] == 4'd1);

//--- Output Registers - (from ARM to PI)----------------------

	logic [31:0] misoRAM[15:0];
	logic [31:0] misoRAM_read;
	logic [15:0] seq = '0;	// counts finished operations (power-up value)

	assign misoRAM_read = misoRAM[SPI_reg[3:0]];

	always_ff @(posedge Clk) begin
		if (fpu_done) begin
			misoRAM[0] <= fpu_result;
			misoRAM[1] <= {seq + 16'd1, 11'b0, fpu_flags};
			seq        <= seq + 16'd1;
		end
		else if (Data_WE) misoRAM[Data_Addr[5:2]] <= Data_Write;
	end

	// IRQ line: cleared by any SPI write, set when the FPU result is stored
	always_ff @(posedge Clk)
		if (mosiRAM_we)    irq <= 1'b0;
		else if (fpu_done) irq <= 1'b1;

//---SPI Sysnchronization -------------------------------------

	logic SPI_CLK_sync;
	logic SPI_CS_sync;

	always_ff @(posedge Clk) begin
		SPI_CLK_sync <= SPI_CLK;
		SPI_CS_sync  <= SPI_CS;
	end

//--- SPI FSM -------------------------------------------------

	typedef enum logic [1:0] {S0,S1,S2,S3} statetype;
	statetype state, nextstate;

	logic [5:0] SPI_cnt;
	logic 		SPI_cnt_reset, SPI_cnt_inc;
	logic			SPI_reg_reset, SPI_reg_shift, SPI_reg_load;
	logic 		MISO_we, MISO_reset;

// State Register & Bit counter & SPI Register & MISO

	always_ff @(posedge Clk) begin

		if (SPI_CS_sync)			state <= S0;
		else 							state <= nextstate;

		if (SPI_cnt_reset) 	 	SPI_cnt <= 6'b0;
		else if (SPI_cnt_inc) 	SPI_cnt <= SPI_cnt + 6'b1;

		if (SPI_reg_reset) 		SPI_reg <= 40'b0;
		else if (SPI_reg_shift)	SPI_reg <= {SPI_reg[38:0], SPI_MOSI};
		else if (SPI_reg_load)	SPI_reg <= {misoRAM_read, SPI_reg[7:0]};

		if (MISO_reset) 			SPI_MISO <= 0;
		else if (SPI_reg_load)	SPI_MISO <= misoRAM_read[31];
		else if (MISO_we)			SPI_MISO <= SPI_reg[39];

	end

// Next State Logic

	always_comb begin

		// Default value
		nextstate = state;
		SPI_cnt_reset = 0; SPI_cnt_inc = 0;
		SPI_reg_reset = 0; SPI_reg_shift = 0; SPI_reg_load = 0;
		MISO_we = 0; MISO_reset = 0;
		mosiRAM_we = 0;

		case (state)
			S0 : if (~SPI_CS_sync) begin 			// negedge of SPI_CS
						SPI_cnt_reset = 1;
						SPI_reg_reset = 1;
						MISO_reset    = 1;
						nextstate = S1;
					end

			S1	: if (SPI_CLK_sync) begin			// posedge of SPI_CLK
						SPI_reg_shift = 1;
						SPI_cnt_inc   = 1;
						nextstate = S2;
					end

			S2 : if (~SPI_CLK_sync) begin			// negedge of SPI_CLK
						MISO_we = 1;
						if (SPI_cnt == 8) SPI_reg_load = 1;
						if (SPI_cnt == 40) begin
							if (SPI_reg[39] == 1) mosiRAM_we = 1;
							nextstate = S3;
						end
						else nextstate = S1;
					end

			S3 : if (SPI_CS_sync) begin 			// posedge of SPI_CS
						nextstate = S0;
					end
		endcase
	end

endmodule

//-------------------------------------------------------------