//-----------------------------------------------------------------------------
// i2c_fifo.v
// Generic synchronous FIFO used for the FMT / RX / TX / ACQ FIFOs.
// Verilog-2001, synthesizable, single clock.
//   * Parameterizable width / depth, fill level output
//   * Synchronous clear (FIFO_CTRL.*RST)
//   * Overflow / underflow indication pulses
// Functional equivalent of OpenTitan prim_fifo_sync, re-written in
// plain Verilog-2001 for the APB deliverable.
//-----------------------------------------------------------------------------
`timescale 1ns/1ps

module i2c_fifo #(
  parameter WIDTH = 8,
  parameter DEPTH = 64,
  parameter ADDRW = 6                  // ADDRW = log2(DEPTH)
) (
  input  wire             clk_i,
  input  wire             rst_ni,      // active-low async reset
  input  wire             clr_i,       // synchronous clear (flush)
  // write (push) port
  input  wire             wvalid_i,
  input  wire [WIDTH-1:0] wdata_i,
  output wire             wready_o,    // !full
  // read (pop) port
  input  wire             rready_i,
  output wire             rvalid_o,    // !empty
  output wire [WIDTH-1:0] rdata_o,     // first-word fall-through
  // status
  output wire [ADDRW:0]   level_o,
  output wire             full_o,
  output wire             empty_o,
  output reg              overflow_o,  // 1-cycle pulse: push attempted while full
  output reg              underflow_o  // 1-cycle pulse: pop attempted while empty
);

  reg [WIDTH-1:0] mem [0:DEPTH-1];

  reg  [ADDRW:0] wptr_q, rptr_q;
  wire [ADDRW:0] level = wptr_q - rptr_q;

  assign level_o  = level;
  assign full_o   = (level == DEPTH[ADDRW:0]);
  assign empty_o  = (level == {(ADDRW+1){1'b0}});
  assign wready_o = ~full_o;
  assign rvalid_o = ~empty_o;
  assign rdata_o  = mem[rptr_q[ADDRW-1:0]];

  wire push = wvalid_i & ~full_o;
  wire pop  = rready_i & ~empty_o;

  always @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      wptr_q      <= {(ADDRW+1){1'b0}};
      rptr_q      <= {(ADDRW+1){1'b0}};
      overflow_o  <= 1'b0;
      underflow_o <= 1'b0;
    end else if (clr_i) begin
      wptr_q      <= {(ADDRW+1){1'b0}};
      rptr_q      <= {(ADDRW+1){1'b0}};
      overflow_o  <= 1'b0;
      underflow_o <= 1'b0;
    end else begin
      overflow_o  <= wvalid_i & full_o;
      underflow_o <= rready_i & empty_o;
      if (push) wptr_q <= wptr_q + 1'b1;
      if (pop)  rptr_q <= rptr_q + 1'b1;
    end
  end

  always @(posedge clk_i) begin
    if (push) mem[wptr_q[ADDRW-1:0]] <= wdata_i;
  end

endmodule
