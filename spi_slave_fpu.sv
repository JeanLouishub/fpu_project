//-------------------------------------------------------------
//
// SPI Module  -- course version + direct FPU port
//
// Register map
//   write (Pi -> FPU)              read (FPU -> Pi)
//   0 : operand A (IEEE-754)       0 : result (IEEE-754)
//   1 : operand B (IEEE-754)       1 : STATUS = {22'b0, valid, busy, 3'b0, flags[4:0]}
//   2 : CTRL = {start[8], op[2:0]}
//

module spi_slave(
	input  logic 			SPI_CLK, // clock of the SPI bus
	input  logic			SPI_CS,  // chip select, low during a frame
	input  logic 			SPI_MOSI,
	output logic 			SPI_MISO,
	input  logic 			Data_WE,// not used
	input  logic[31:0] 	Data_Addr,  // not used
	input  logic[31:0] 	Data_Write, // not used
	output logic[31:0] 	Data_Read,  // not used
	input  logic			Clk, // CLOCK
	input  logic			rst, // synchronous reset (active high, already synchronized to Clk)

	output logic[31:0]	    fpu_a,          // operand A
	output logic[31:0]	    fpu_b,          // operand B
	output logic[31:0]	    fpu_op,         // operation : 00 add, 01 sub, 10 mul
	output logic			fpu_start,		// 1-cycle pulse on the rising edge of CTRL.start
	input  logic[31:0]	    fpu_result,     // the result
	input  logic[4:0]		fpu_flags,		// not implemented yet
	input  logic			fpu_done,		// 1-cycle pulse when result valid
	output logic			fpu_valid	    // to the Pi (IRQ): rises when the result is ready
);

	logic [39:0] SPI_reg;


//---Input Registers -(from Pi to FPU) ------------------------

	logic [31:0] mosiRAM[15:0];
	logic 		 mosiRAM_we;

	assign Data_Read = mosiRAM[Data_Addr[5:2]];

	always_ff @(posedge Clk) begin
		if (mosiRAM_we) mosiRAM[SPI_reg[35:32]] <= SPI_reg[31:0];
	end

	// FPU operands come straight out of the registers
	assign fpu_a  = mosiRAM[0];
	assign fpu_b  = mosiRAM[1];
	assign fpu_op = {29'b0, mosiRAM[2][2:0]};

//--- Control and status ----------------------------------------

	logic 		start_lvl, start_d = 1'b0, start_edge;
	logic 		fpu_busy = 1'b0;

	assign start_lvl  = mosiRAM[2][8];
	assign start_edge = start_lvl & ~start_d;

	always_ff @(posedge Clk) begin
		// start_d keeps following start_lvl during reset: if CTRL.start is
		// still 1 when rst is released, no fake rising edge is seen.
		start_d <= start_lvl;

		if (rst) begin
			fpu_start <= 1'b0;		// starts are ignored while in reset
			fpu_busy  <= 1'b0;		// an operation lost in reset can no longer lock the FPU
			fpu_valid <= 1'b0;
		end
		else begin
			fpu_start <= start_edge & ~fpu_busy;

			if (start_edge & ~fpu_busy) fpu_busy <= 1'b1;	// accepted start
			else if (fpu_done)          fpu_busy <= 1'b0;

			if (~start_lvl)         fpu_valid <= 1'b0;		// the Pi lowered start: acknowledge
			else if (fpu_done)      fpu_valid <= 1'b1;		// result ready: rising edge on fpu_valid
		end
	end

//--- Output Registers - (from FPU to Pi)----------------------

	logic [31:0] misoRAM[15:0];
	logic [31:0] misoRAM_read;

	always_comb
		case (SPI_reg[3:0])
			4'd1:    misoRAM_read = {22'b0, fpu_valid, fpu_busy, 3'b0, fpu_flags};	// STATUS
			default: misoRAM_read = misoRAM[SPI_reg[3:0]];
		endcase

	always_ff @(posedge Clk) begin
		if (fpu_done)     misoRAM[0] <= fpu_result;
		else if (Data_WE) misoRAM[Data_Addr[5:2]] <= Data_Write;
	end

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