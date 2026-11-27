//-------------------------------------------------------------
// DE0-Nano top level for the FPU accelerator
//   Raspberry Pi --SPI--> spi_slave --> processing_unit
//   IRQ line on GPIO_0_PI[21] (BCM17 on the Pi) = STATUS.valid: rising edge = result ready
// Pin names match the lab 5 .qsf, so its pin assignments can be reused.
//-------------------------------------------------------------
module de0_fpu_top(
	input  logic        CLOCK_50,
	output logic [7:0]  LED,
	inout  logic [33:0] GPIO_0_PI          // connector to the Raspberry Pi bridge
);

	logic        rst;
	logic        spi_clk, spi_cs, spi_mosi, spi_miso;
	logic [31:0] fpu_a, fpu_b, fpu_op, fpu_result;
	logic        fpu_start, fpu_done, irq;
	logic [2:0]  start_sr = '0;
	logic [4:0]  fpu_flags;
	logic [6:0]  op_count = '0;

	// Pins (same mapping as the lab)
	assign rst      = GPIO_0_PI[1];        // BCM19 : reset from the Pi
	assign spi_clk  = GPIO_0_PI[11];       // SCLK  = BCM11
	assign spi_cs   = GPIO_0_PI[9];        // CE0   = BCM8
	assign spi_mosi = GPIO_0_PI[15];       // MOSI  = BCM10
	assign GPIO_0_PI[13] = spi_cs ? 1'bz : spi_miso;   // MISO = BCM9, driven only while selected
	assign GPIO_0_PI[21] = irq;            // IRQ   = BCM17

	// SPI slave: A, B, CTRL (op + start) from the Pi; result, STATUS and ID back to the Pi
	spi_slave u_spi(
		.SPI_CLK    (spi_clk),
		.SPI_CS     (spi_cs),
		.SPI_MOSI   (spi_mosi),
		.SPI_MISO   (spi_miso),
		.Clk        (CLOCK_50),
		.Data_WE    (1'b0),                // no ARM in this design
		.Data_Addr  (32'b0),
		.Data_Write (32'b0),
		.Data_Read  (),
		.fpu_a      (fpu_a),
		.fpu_b      (fpu_b),
		.fpu_op     (fpu_op),
		.fpu_start  (fpu_start),
		.fpu_result (fpu_result),
		.fpu_flags  (fpu_flags),
		.fpu_done   (fpu_done),
		.irq        (irq)
	);

	// The combinational FPU path is longer than one 20 ns cycle (about 35 ns):
	// delay start by 3 cycles so that A, B and op have been stable for 4 cycles
	// when the result is captured (multicycle constraint in quartus/fpu.sdc).
	always_ff @(posedge CLOCK_50)
		start_sr <= {start_sr[1:0], fpu_start};

	// Floating point unit: add, sub, mul
	processing_unit u_pu(
		.CLK    (CLOCK_50),
		.RST    (rst),
		.start  (start_sr[2]),
		.op     (fpu_op[1:0]),             // 00 add, 01 sub, 10 mul
		.a      (fpu_a),
		.b      (fpu_b),
		.result (fpu_result),
		.done   (fpu_done),
		.flags  (fpu_flags)
	);

	// LEDs for debugging: LED[0] = IRQ line, LED[7:1] = number of finished operations
	always_ff @(posedge CLOCK_50)
		if (fpu_done) op_count <= op_count + 7'd1;

	assign LED = {op_count, irq};

endmodule
