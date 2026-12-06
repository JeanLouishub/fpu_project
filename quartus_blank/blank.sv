// Empty design: all 8 LEDs off, every other pin left as a tri-stated input.
module blank(output logic [7:0] LED);
  assign LED = 8'b0;
endmodule
