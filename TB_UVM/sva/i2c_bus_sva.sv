//-----------------------------------------------------------------------------
// i2c_bus_sva.sv -- open-drain / pad-priority / bus-behaviour SVA bound into
// i2c_apb_top.
//
// Scope (all internal signals verified against the RTL):
//   * the IP must never drive a line high (open-drain contract)
//   * pad output priority: OVRD > bus-recovery > (controller AND target)
//   * line loopback isolates the pad input
//   * idle FSMs must release the bus
//   * cover: START/STOP seen on the pads, arbitration loss, recovery, override
//-----------------------------------------------------------------------------
`timescale 1ns/1ps

module i2c_bus_sva (
  input wire pclk,
  input wire presetn,
  input wire scl_i,
  input wire sda_i,
  input wire scl_o,
  input wire sda_o
);

  //--------------------------------------------------------------- de-asserting
  wire core_idle = (u_core.u_controller.state_q == 4'd0) &&
                   (u_core.u_target.state_q     == 4'd0);

  //===================================================== open-drain contract
  // The pad model drives 0 or releases; the IP must never output a hard 1 on a
  // tri-state line and must never output X.
  A_PADS_NEVER_X : assert property (
    @(posedge pclk) disable iff (!presetn) !$isunknown({scl_o, sda_o}))
    else $error("BUS_SVA: unknown value on scl_o/sda_o");

  A_PADS_NEVER_Z : assert property (
    @(posedge pclk) disable iff (!presetn)
      (scl_o !== 1'bz) && (sda_o !== 1'bz))
    else $error("BUS_SVA: scl_o/sda_o driven to z by the IP (pad cell owns that)");

  // Idle: both engines idle, no override, no recovery -> both lines released.
  A_IDLE_BUS_RELEASED : assert property (
    @(posedge pclk) disable iff (!presetn)
      (core_idle && !u_core.ovrd_txovrden_i && !u_core.rec_active)
        |-> (scl_o === 1'b1) && (sda_o === 1'b1))
    else $error("BUS_SVA: bus not released while both engines are idle");

  //=================================================== pad output priority mux
  // scl_pad_o = ovrd ? val : (recovery ? rec : (ctrl & tgt))
  A_PAD_PRIORITY_SCL : assert property (
    @(posedge pclk) disable iff (!presetn)
      u_core.scl_pad_o === (u_core.ovrd_txovrden_i ? u_core.ovrd_sclval_i :
                            u_core.rec_active      ? u_core.rec_scl    :
                                                     u_core.scl_out_int))
    else $error("BUS_SVA: SCL pad priority mux mismatch");

  A_PAD_PRIORITY_SDA : assert property (
    @(posedge pclk) disable iff (!presetn)
      u_core.sda_pad_o === (u_core.ovrd_txovrden_i ? u_core.ovrd_sdaval_i :
                            u_core.rec_active      ? u_core.rec_sda    :
                                                     u_core.sda_out_int))
    else $error("BUS_SVA: SDA pad priority mux mismatch");

  // Wired-AND: if either engine pulls low (and nothing overrides), the pad is low.
  A_WIRED_AND_LOW : assert property (
    @(posedge pclk) disable iff (!presetn)
      ((u_core.ctrl_scl === 1'b0) || (u_core.tgt_scl === 1'b0)) &&
      !u_core.ovrd_txovrden_i && !u_core.rec_active |-> (scl_o === 1'b0))
    else $error("BUS_SVA: wired-AND violation on SCL");

  // OVRD wins over everything, including an active recovery.
  A_OVRD_WINS : assert property (
    @(posedge pclk) disable iff (!presetn)
      u_core.ovrd_txovrden_i |-> (scl_o === u_core.ovrd_sclval_i) &&
                                 (sda_o === u_core.ovrd_sdaval_i))
    else $error("BUS_SVA: OVRD did not take priority over the pad value");

  // Recovery takes over the pads while active (unless OVRD is set).
  A_RECOVERY_TAKEOVER : assert property (
    @(posedge pclk) disable iff (!presetn)
      (u_core.rec_active && !u_core.ovrd_txovrden_i) |-> (scl_o === u_core.rec_scl))
    else $error("BUS_SVA: bus recovery did not take over SCL");

  // Line loopback: the input path must see the pad output, not the pin.
  A_LLPBK_ISOLATES_PAD : assert property (
    @(posedge pclk) disable iff (!presetn)
      u_core.ctrl_llpbk_i |-> (u_core.scl_in_raw === u_core.scl_pad_o) &&
                               (u_core.sda_in_raw === u_core.sda_pad_o))
    else $error("BUS_SVA: line loopback did not isolate the pad input");

  // bus_free is registered by the bus monitor. Once monitoring has been
  // active for a cycle, a sampled low SCL must be reflected as busy on the
  // following clock, not in the same sample. The $past guard excludes the
  // monitor-enable transition, whose initialization intentionally sets its
  // initial free/busy state from the host/target enables.
  A_BUSY_WHILE_SCL_LOW : assert property (
    @(posedge pclk) disable iff (!presetn)
      (u_core.ctrl_multi_controller_monitor_en_i &&
       $past(u_core.ctrl_multi_controller_monitor_en_i) &&
       (u_core.scl_flt === 1'b0)) |=> (u_core.bus_free === 1'b0))
    else $error("BUS_SVA: bus did not report busy one cycle after SCL went low");

  //=============================================================== cover bins
  C_START_ON_PADS : cover property (@(posedge pclk) disable iff (!presetn)
                      $fell(sda_i) && (scl_i === 1'b1) && (u_core.scl_flt === 1'b1));
  C_STOP_ON_PADS  : cover property (@(posedge pclk) disable iff (!presetn)
                      $rose(sda_i) && (scl_i === 1'b1) && (u_core.scl_flt === 1'b1));
  C_ARB_LOST      : cover property (@(posedge pclk) disable iff (!presetn)
                      u_core.evt_ctrl_arb_lost_o);
  C_BUS_TIMEOUT   : cover property (@(posedge pclk) disable iff (!presetn)
                      u_core.evt_ctrl_bus_timeout_o);
  C_RECOVERY      : cover property (@(posedge pclk) disable iff (!presetn)
                      u_core.rec_active);
  C_OVRD_ACTIVE   : cover property (@(posedge pclk) disable iff (!presetn)
                      u_core.ovrd_txovrden_i);
  C_LLPBK         : cover property (@(posedge pclk) disable iff (!presetn)
                      u_core.ctrl_llpbk_i);
  C_STRETCH_TIMEOUT : cover property (@(posedge pclk) disable iff (!presetn)
                      u_core.evt_stretch_timeout_o);

endmodule
