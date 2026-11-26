//-------------------------------------------------------------
// Top level: Raspberry Pi --SPI--> spi_slave --> FPU
// Rename the FPU instance/ports to match your own module.
//-------------------------------------------------------------
module top_fpu(
	input  logic CLOCK_50,
	input  logic SPI_CLK, SPI_CS, SPI_MOSI,
	output logic SPI_MISO
);
	logic [31:0] a, b, op, y;
	logic        start, done;
	logic [4:0]  flags;

	spi_slave u_spi(
		.SPI_CLK, .SPI_CS, .SPI_MOSI, .SPI_MISO,
		.Clk       (CLOCK_50),
		.Data_WE   (1'b0),        // no ARM on the bus: tie off
		.Data_Addr (32'b0),
		.Data_Write(32'b0),
		.Data_Read (),
		.fpu_a(a), .fpu_b(b), .fpu_op(op),
		.fpu_start(start),
		.fpu_result(y), .fpu_flags(flags), .fpu_done(done)
	);

	fpu_top u_fpu(                    // <-- your FPU
		.clk      (CLOCK_50),
		.a        (a),
		.b        (b),
		.op       (op[1:0]),      // 00 add, 01 sub, 10 mul ...
		.valid_in (start),
		.y        (y),
		.flags    (flags),
		.valid_out(done)
	);
endmodule
