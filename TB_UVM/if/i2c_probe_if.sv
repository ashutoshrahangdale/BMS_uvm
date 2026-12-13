//-----------------------------------------------------------------------------
// i2c_probe_if.sv -- OPTIONAL internal observation port
//
// Every signal below was verified to exist in the elaborated hierarchy; the
// top level drives this interface with continuous assignments to those paths:
//
//   fmt_lvl   <= i2c_apb_top.u_core.fmt_lvl           (12b)
//   rx_lvl    <= i2c_apb_top.u_core.rx_lvl
//   tx_lvl    <= i2c_apb_top.u_core.tx_lvl
//   acq_lvl   <= i2c_apb_top.u_core.acq_lvl
//   *_full/*_empty <= u_core.u_<fifo>.full_o / .empty_o
//   ctrl_state<= i2c_apb_top.u_core.u_controller.state_q   (4b)
//   tgt_state <= i2c_apb_top.u_core.u_target.state_q       (4b)
//   scl_flt/sda_flt <= i2c_apb_top.u_core.scl_flt / sda_flt
//   bus_free  <= i2c_apb_top.u_core.bus_free
//
// No checker *requires* this interface: the scoreboard reaches the same
// verdict from APB + bus activity.  It exists to accelerate debug and to feed
// the FSM-state coverage.
//-----------------------------------------------------------------------------
`timescale 1ns/1ps

interface i2c_probe_if (input logic clk);

  logic [11:0] fmt_lvl, rx_lvl, tx_lvl, acq_lvl;
  logic        fmt_full, fmt_empty;
  logic        rx_full,  rx_empty;
  logic        tx_full,  tx_empty;
  logic        acq_full, acq_empty;
  logic [3:0]  ctrl_state;
  logic [3:0]  tgt_state;
  logic        scl_flt, sda_flt;
  logic        bus_free;

  clocking mon_cb @(posedge clk);
    default input #1step;
    input fmt_lvl, rx_lvl, tx_lvl, acq_lvl;
    input fmt_full, fmt_empty, rx_full, rx_empty;
    input tx_full, tx_empty, acq_full, acq_empty;
    input ctrl_state, tgt_state, scl_flt, sda_flt, bus_free;
  endclocking

  //----------------------------------------------------------------- assertions
  // FIFO level vs full/empty agreement, depth 64 (observation: level is 7 bits)
  property p_fmt_level_sane;
    @(posedge clk) (fmt_lvl inside {[12'd0:12'd64]}) && (fmt_full === (fmt_lvl == 12'd64)) &&
                   (fmt_empty === (fmt_lvl == 12'd0));
  endproperty
  property p_rx_level_sane;
    @(posedge clk) (rx_lvl inside {[12'd0:12'd64]}) && (rx_full === (rx_lvl == 12'd64)) &&
                   (rx_empty === (rx_lvl == 12'd0));
  endproperty
  property p_tx_level_sane;
    @(posedge clk) (tx_lvl inside {[12'd0:12'd64]}) && (tx_full === (tx_lvl == 12'd64)) &&
                   (tx_empty === (tx_lvl == 12'd0));
  endproperty
  property p_acq_level_sane;
    @(posedge clk) (acq_lvl inside {[12'd0:12'd64]}) && (acq_full === (acq_lvl == 12'd64)) &&
                   (acq_empty === (acq_lvl == 12'd0));
  endproperty

  A_FMT_LEVEL : assert property (p_fmt_level_sane) else $error("PROBE: FMT level/full/empty mismatch");
  A_RX_LEVEL  : assert property (p_rx_level_sane)  else $error("PROBE: RX level/full/empty mismatch");
  A_TX_LEVEL  : assert property (p_tx_level_sane)  else $error("PROBE: TX level/full/empty mismatch");
  A_ACQ_LEVEL : assert property (p_acq_level_sane) else $error("PROBE: ACQ level/full/empty mismatch");

  // Controller FSM must never leave its legal 4-bit encodings 0..14.
  property p_ctrl_state_legal;
    @(posedge clk) ctrl_state inside {4'd0,4'd1,4'd2,4'd3,4'd4,4'd5,4'd6,4'd7,
                                      4'd8,4'd9,4'd10,4'd11,4'd12,4'd13,4'd14};
  endproperty
  property p_tgt_state_legal;
    @(posedge clk) tgt_state inside {[4'd0:4'd10]};
  endproperty

  A_CTRL_STATE_LEGAL : assert property (p_ctrl_state_legal) else $error("PROBE: illegal controller FSM state");
  A_TGT_STATE_LEGAL  : assert property (p_tgt_state_legal)  else $error("PROBE: illegal target FSM state");

endinterface
