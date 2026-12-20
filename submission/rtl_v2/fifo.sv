// Synchronous FIFO, first-word fall-through:
//   dout always shows the oldest entry (valid when empty = 0),
//   pop = 1 removes it at the next rising edge.
// DEPTH must be a power of 2 so the pointers wrap around by themselves.
// Push when full and pop when empty are ignored.
module fifo #(
    parameter int W     = 32,   // width of one entry
    parameter int DEPTH = 8     // number of entries (power of 2)
)(
    input  logic                   clk,
    input  logic                   rst,     // active high, asynchronous
    input  logic                   push,
    input  logic [W-1:0]           din,
    input  logic                   pop,
    output logic [W-1:0]           dout,
    output logic                   empty,
    output logic                   full,
    output logic [$clog2(DEPTH):0] count    // 0 .. DEPTH
);

    localparam int AW = $clog2(DEPTH);

    logic [W-1:0]  mem [DEPTH];   // storage: a small register file
    logic [AW-1:0] wr_ptr;        // next free slot
    logic [AW-1:0] rd_ptr;        // oldest entry
    logic          do_push, do_pop;

    assign empty   = (count == 0);
    assign full    = (count == DEPTH);
    assign do_push = push && !full;
    assign do_pop  = pop  && !empty;
    assign dout    = mem[rd_ptr];          // combinational read: head is always visible

    // data: no reset needed (count says what is valid)
    always_ff @(posedge clk)
        if (do_push) mem[wr_ptr] <= din;

    // pointers and count
    always_ff @(posedge clk, posedge rst)
        if (rst) begin
            wr_ptr <= '0;
            rd_ptr <= '0;
            count  <= '0;
        end else begin
            if (do_push) wr_ptr <= wr_ptr + 1'b1;   // wraps DEPTH-1 -> 0
            if (do_pop)  rd_ptr <= rd_ptr + 1'b1;
            count <= count + do_push - do_pop;      // push + pop in the same cycle: unchanged
        end

endmodule
