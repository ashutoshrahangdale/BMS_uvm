//-----------------------------------------------------------------------------
// i2c_input_filter.v
// Input conditioning for SCL / SDA:
//   * 2-stage flop synchronizer (metastability protection)
//   * Programmable digital glitch filter: pulses shorter than the selected
//     number of clk cycles are suppressed.
//       filter_sel_i : 0 -> bypass (sync only)
//                      1 -> 2 cycles, 2 -> 4 cycles,
//                      3 -> 8 cycles, 4..7 -> 16 cycles
// Equivalent of OpenTitan prim_flop_2sync + prim_filter_ctr, in Verilog-2001.
//-----------------------------------------------------------------------------
`timescale 1ns/1ps

module i2c_input_filter (
  input  wire       clk_i,
  input  wire       rst_ni,
  input  wire       in_i,          // raw asynchronous input
  input  wire [2:0] filter_sel_i,  // glitch filter length select
  output reg        out_o,         // filtered output
  output wire       sync_o         // synchronized (unfiltered) output
);

  // 2-flop synchronizer
  reg sync1_q, sync2_q;
  always @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      sync1_q <= 1'b1;             // I2C lines idle high
      sync2_q <= 1'b1;
    end else begin
      sync1_q <= in_i;
      sync2_q <= sync1_q;
    end
  end
  assign sync_o = sync2_q;

  // glitch filter: count stable cycles
  reg  [4:0] cnt_q;
  wire [4:0] thresh = (filter_sel_i == 3'd0) ? 5'd0  :
                      (filter_sel_i == 3'd1) ? 5'd1  :
                      (filter_sel_i == 3'd2) ? 5'd3  :
                      (filter_sel_i == 3'd3) ? 5'd7  : 5'd15;

  always @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      cnt_q <= 5'd0;
      out_o <= 1'b1;
    end else begin
      if (sync2_q == out_o) begin
        cnt_q <= 5'd0;                       // input agrees with output
      end else if (cnt_q >= thresh) begin
        out_o <= sync2_q;                    // stable long enough: accept
        cnt_q <= 5'd0;
      end else begin
        cnt_q <= cnt_q + 5'd1;               // counting stability
      end
    end
  end

endmodule
