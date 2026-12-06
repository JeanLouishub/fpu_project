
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

module fpumem(input  logic        clk, rst, we, cs,
              input  logic [31:0] a, wd,
              output logic [31:0] rd);


  logic [31:0] fpu_a, fpu_b, fpu_result;
  logic [15:0] fpu_config_input, fpu_config_output;
  logic        fpu_start, fpu_done, fpu_busy, fpu_ready;
  logic [4:0]  fpu_flags;
  logic        start_write;
  logic [1:0]  start_delay;

  // writing CONFIG with bit 0 = 1 launches a computation
  assign start_write = cs & we & (a[4:2] == 3'd2) & wd[0];

  always_ff @(posedge clk, posedge rst)
    if (rst) begin
      fpu_a <= 0; fpu_b <= 0; fpu_config_input <= 0;
      start_delay <= 0; fpu_start <= 0; fpu_busy <= 0; fpu_ready <= 0;
    end else begin
      if (cs & we)
        case (a[4:2])
          3'd0: fpu_a            <= wd;
          3'd1: fpu_b            <= wd;
          3'd2: fpu_config_input <= wd[15:0];
        endcase

      // 1-cycle pulse, delayed by 2 cycles: the combinational datapath (~35 ns) gets
      // 3 clock cycles from the last register write to the capture of the result.
      // Declared as a multicycle path in MyDE0_Nano.sdc.
      start_delay <= {start_delay[0], start_write};
      fpu_start   <= start_delay[1];

      if (start_write) begin               // new computation: old result no longer valid
        fpu_busy  <= 1'b1;
        fpu_ready <= 1'b0;
      end else if (fpu_done) begin         // done is a 1-cycle pulse: keep it sticky
        fpu_busy  <= 1'b0;
        fpu_ready <= 1'b1;
      end
    end

  assign fpu_config_output = {14'b0, fpu_busy, fpu_ready};

  // result is registered inside processing_unit (captured on start)
  processing_unit u_pu(
    .CLK    (clk),
    .RST    (rst),
    .start  (fpu_start),
    .op     (fpu_config_input[2:1]),
    .a      (fpu_a),
    .b      (fpu_b),
    .result (fpu_result),
    .done   (fpu_done),
    .flags  (fpu_flags)
  );

  always_comb
    case (a[4:2])
      3'd0:    rd = fpu_a;
      3'd1:    rd = fpu_b;
      3'd2:    rd = {16'b0, fpu_config_input};
      3'd3:    rd = fpu_result;
      3'd4:    rd = {16'b0, fpu_config_output};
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


