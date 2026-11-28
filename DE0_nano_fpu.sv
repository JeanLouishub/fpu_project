//-------------------------------------------------------------
// DE0-Nano top level for the FPU accelerator
//-------------------------------------------------------------
module de0_fpu_top(
	input  logic        CLOCK_50,		   // FPGA clock (50MHz)
	output logic [7:0]  LED,	           // LED's (not used)
	inout  logic [33:0] GPIO_0_PI          // GPIO ports
);

	logic        rst;
	logic        spi_clk, spi_cs, spi_mosi, spi_miso;
	logic [31:0] fpu_a, fpu_b, fpu_op, fpu_result;
	logic        fpu_start, fpu_done, fpu_valid;
	logic [2:0]  start_sr = '0;
	logic [4:0]  fpu_flags;

	// Pins (same as the lab5)
	assign rst      = GPIO_0_PI[1];        // RESET SIGNAL
	assign spi_clk  = GPIO_0_PI[11];       // SCLK 
	assign spi_cs   = GPIO_0_PI[9];        // CS
	assign spi_mosi = GPIO_0_PI[15];       // MOSI  = BCM10
	assign GPIO_0_PI[13] = spi_cs ? 1'bz : spi_miso;   // MISO = BCM9, driven only while selected

	// adding a valid signal
	assign GPIO_0_PI[21] = fpu_valid;          // valid signal used as an interruption by the Pi

	// modified module of spi_slave from lab5
	spi_slave u_spi(
		.SPI_CLK    (spi_clk),
		.SPI_CS     (spi_cs),
		.SPI_MOSI   (spi_mosi),
		.SPI_MISO   (spi_miso),
		.Clk        (CLOCK_50),
		.Data_WE    (1'b0),                // no ARM in this design
		.Data_Addr  (32'b0),			   // no ARM in this design
		.Data_Write (32'b0),               // no ARM in this design
		.Data_Read  (),                    // no ARM in this design
		.fpu_a      (fpu_a),
		.fpu_b      (fpu_b),
		.fpu_op     (fpu_op),
		.fpu_start  (fpu_start),
		.fpu_result (fpu_result),
		.fpu_flags  (fpu_flags),
		.fpu_done   (fpu_done),
		.fpu_valid  (fpu_valid)
	);


	// processing point unit (single cycle implementation) takes at least 3 clock cycles to be stable
	always_ff @(posedge CLOCK_50)
		start_sr <= {start_sr[1:0], fpu_start};

	// Floating point unit: add, sub, mul
	processing_unit u_pu(
		.CLK    (CLOCK_50),
		.RST    (rst),
		.start  (start_sr[2]),
		.op     (fpu_op[1:0]),             
		.a      (fpu_a),
		.b      (fpu_b),
		.result (fpu_result),
		.done   (fpu_done),
		.flags  (fpu_flags)
	);


endmodule
