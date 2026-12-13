//-----------------------------------------------------------------------------
// i2c_apb_sva.sv -- implementation-specific SVA bound INTO i2c_apb_top.
//
// Scope: APB4 slave behaviour and register side effects of i2c_reg_top.
// Nothing here modifies the DUT; everything is bound from outside (see
// i2c_apb_bind.sv).
//
// Conventions
//   * All checks are gated on reset.
//   * "access phase" = psel & penable (PREADY is tied high, so no wait states)
//   * Register side effects are registered in the RTL, i.e. they appear one
//     clock AFTER the access phase -> |=> is the correct operator.
//   * Hierarchical references are to signals verified to exist in
//     docs/01_rtl_analysis.md section 3.
//-----------------------------------------------------------------------------
`timescale 1ns/1ps

module i2c_apb_sva (
  input wire        pclk,
  input wire        presetn,
  input wire        psel,
  input wire        penable,
  input wire        pwrite,
  input wire [11:0] paddr,
  input wire [31:0] pwdata,
  input wire [3:0]  pstrb,
  input wire [31:0] prdata,
  input wire        pready,
  input wire        pslverr
);

  //------------------------------------------------------------------ helpers
  wire        access   = psel & penable;
  wire        wr       = access &  pwrite;
  wire        rd       = access & ~pwrite;
  wire [7:0]  offset   = {paddr[7:2], 2'b00};
  wire        in_window = (paddr[11:8] == 4'h0);
  wire        mapped   = in_window && (paddr[7:0] <= 8'h8C);

  function automatic bit [31:0] wmask_of(bit [3:0] s);
    return {{8{s[3]}}, {8{s[2]}}, {8{s[1]}}, {8{s[0]}}};
  endfunction

  // strobe-masked write data, exactly as i2c_reg_top computes it
  wire [31:0] masked_wdata = pwdata & wmask_of(pstrb);
  wire [12:0] fmt_push_exp = masked_wdata[12:0];
  wire [7:0]  tx_push_exp  = masked_wdata[7:0];

  //============================================================== APB4 protocol
  // RTL: assign pready_o = 1'b1;
  A_PREADY_ALWAYS_HIGH : assert property (
    @(posedge pclk) disable iff (!presetn) pready === 1'b1)
    else $error("APB_SVA: PREADY is not permanently high");

  // PSLVERR may only be valid during the access phase.
  A_PSLVERR_ONLY_IN_ACCESS : assert property (
    @(posedge pclk) disable iff (!presetn) pslverr |-> access)
    else $error("APB_SVA: PSLVERR asserted outside the access phase");

  // PSLVERR decode: unmapped offset within the window, or any high address.
  A_PSLVERR_DECODE : assert property (
    @(posedge pclk) disable iff (!presetn)
      access |-> (pslverr === (!mapped)))
    else $error("APB_SVA: PSLVERR does not match the address decode");

  // Misaligned addresses must NOT produce an error (PADDR[1:0] are ignored).
  A_MISALIGNED_NO_ERROR : assert property (
    @(posedge pclk) disable iff (!presetn)
      (access && (paddr[1:0] != 2'b00) && in_window && (paddr[7:0] <= 8'h8C)) |-> !pslverr)
    else $error("APB_SVA: misaligned address raised PSLVERR (should alias)");

  // PRDATA must be known for every mapped READ except the two FIFO windows,
  // whose memory is uninitialised after reset (analysis observation #5).
  A_PRDATA_KNOWN : assert property (
    @(posedge pclk) disable iff (!presetn)
      (rd && mapped && (paddr[7:0] != 8'h18) && (paddr[7:0] != 8'h58))
        |-> !$isunknown(prdata))
    else $error("APB_SVA: PRDATA has X on a deterministic register read");

  // Write-only registers read back as zero.
  A_WO_READS_ZERO : assert property (
    @(posedge pclk) disable iff (!presetn)
      (rd && (paddr[7:0] inside {8'h08, 8'h0C, 8'h1C, 8'h20, 8'h5C}) && in_window)
        |-> (prdata == 32'd0))
    else $error("APB_SVA: write-only register read back non-zero");

  // IP_VERSION is a constant.
  A_IP_VERSION : assert property (
    @(posedge pclk) disable iff (!presetn)
      (rd && (paddr[7:0] == 8'h8C) && in_window) |-> (prdata == 32'h4932_4301))
    else $error("APB_SVA: IP_VERSION mismatch");

  //===================================================== register side effects
  // FDATA (0x1C) -> FMT FIFO push, exactly one cycle later, strobe-masked data.
  A_FMT_PUSH : assert property (
    @(posedge pclk) disable iff (!presetn)
      (wr && in_window && (paddr[7:0] == 8'h1C)) |=>
        (u_reg.fmt_fifo_wvalid_o === 1'b1) &&
        (u_reg.fmt_fifo_wdata_o  === $past(fmt_push_exp)))
    else $error("APB_SVA: FDATA write did not push the FMT FIFO correctly");

  // TXDATA (0x5C) -> TX FIFO push, exactly one cycle later.
  A_TX_PUSH : assert property (
    @(posedge pclk) disable iff (!presetn)
      (wr && in_window && (paddr[7:0] == 8'h5C)) |=>
        (u_reg.tx_fifo_wvalid_o === 1'b1) &&
        (u_reg.tx_fifo_wdata_o  === $past(tx_push_exp)))
    else $error("APB_SVA: TXDATA write did not push the TX FIFO correctly");

  // A zero-strobe write still pushes (documented RTL behaviour, obs #1/#3).
  C_ZERO_STRB_PUSH : cover property (
    @(posedge pclk) disable iff (!presetn)
      (wr && (pstrb == 4'd0) && (paddr[7:0] inside {8'h1C, 8'h5C})));

  // RDATA (0x18) -> RX FIFO pop, exactly one cycle later.
  A_RDATA_POP : assert property (
    @(posedge pclk) disable iff (!presetn)
      (rd && in_window && (paddr[7:0] == 8'h18)) |=> (u_reg.rx_fifo_rready_o === 1'b1))
    else $error("APB_SVA: RDATA read did not pop the RX FIFO");

  // ACQDATA (0x58) -> ACQ FIFO pop, exactly one cycle later.
  A_ACQ_POP : assert property (
    @(posedge pclk) disable iff (!presetn)
      (rd && in_window && (paddr[7:0] == 8'h58)) |=> (u_reg.acq_fifo_rready_o === 1'b1))
    else $error("APB_SVA: ACQDATA read did not pop the ACQ FIFO");

  // FIFO_CTRL (0x20) reset pulses are exactly one cycle wide.
  A_FIFO_RST_PULSE_WIDTH : assert property (
    @(posedge pclk) disable iff (!presetn)
      (wr && in_window && (paddr[7:0] == 8'h20) && pstrb[0] && pwdata[0]) |=>
        (u_reg.fifo_rxrst_o === 1'b1) |=> (u_reg.fifo_rxrst_o === 1'b0))
    else $error("APB_SVA: FIFO_CTRL.RXRST pulse is not one cycle wide");

  // BUS_RECOVERY.TRIG is a one-cycle pulse.
  A_RECOVERY_TRIG_PULSE : assert property (
    @(posedge pclk) disable iff (!presetn)
      (wr && in_window && (paddr[7:0] == 8'h88) && pstrb[0] && pwdata[0]) |=>
        (u_reg.bus_recovery_trig_o === 1'b1) |=> (u_reg.bus_recovery_trig_o === 1'b0))
    else $error("APB_SVA: BUS_RECOVERY trigger is not a one-cycle pulse");

  // FDATA/TXDATA pushes must never be asserted without an APB write behind them
  // (guards against a stuck pulse).
  A_NO_SPURIOUS_PUSH : assert property (
    @(posedge pclk) disable iff (!presetn)
      (u_reg.fmt_fifo_wvalid_o === 1'b1) |-> $past(wr && (paddr[7:0] == 8'h1C)))
    else $error("APB_SVA: spurious FMT FIFO push");

  //=========================================================== interrupt logic
  // intr_o = intr_state & intr_enable  (masked output)
  A_INTR_IS_MASKED : assert property (
    @(posedge pclk) disable iff (!presetn)
      u_reg.intr_o === (u_reg.intr_state & u_reg.intr_enable_q))
    else $error("APB_SVA: intr_o is not (state & enable)");

  // controller_halt is the OR of the four CONTROLLER_EVENTS latches.
  A_CONTROLLER_HALT_OR : assert property (
    @(posedge pclk) disable iff (!presetn)
      u_reg.controller_halt_o === (u_reg.ce_nack_q | u_reg.ce_unhandled_nack_to_q |
                                   u_reg.ce_bus_timeout_q | u_reg.ce_arb_lost_q))
    else $error("APB_SVA: controller_halt is not the OR of CONTROLLER_EVENTS");

  // W1C: writing 1 to a latched event bit clears it next cycle, unless a new
  // event is captured in the same cycle (set-dominant, analysis F1).
  A_W1C_CLEARS : assert property (
    @(posedge pclk) disable iff (!presetn)
      (wr && in_window && (paddr[7:0] == 8'h00) && pstrb[0] && pwdata[3]) |=>
        (!u_reg.intr_event_q[3]) || $past(u_reg.evt_rx_overflow_i))
    else $error("APB_SVA: INTR_STATE[3] was not cleared by W1C");

  //=============================================================== cover bins
  C_PARTIAL_STROBE  : cover property (@(posedge pclk) disable iff (!presetn)
                        (wr && (pstrb != 4'hF) && (pstrb != 4'h0)));
  C_UNMAPPED_ACCESS : cover property (@(posedge pclk) disable iff (!presetn)
                        (access && !mapped));
  C_HIGH_ADDR_ACCESS: cover property (@(posedge pclk) disable iff (!presetn)
                        (access && !in_window));
  C_HIGH_ADDR_WITH_SIDE_EFFECT : cover property (@(posedge pclk) disable iff (!presetn)
                        (wr && !in_window && (paddr[7:0] inside {8'h1C, 8'h5C})) |=>
                          (u_reg.fmt_fifo_wvalid_o || u_reg.tx_fifo_wvalid_o));
  C_BACK_TO_BACK   : cover property (@(posedge pclk) disable iff (!presetn)
                        access && $past(access));
  C_RDATA_EMPTY_X  : cover property (@(posedge pclk) disable iff (!presetn)
                        (rd && in_window && (paddr[7:0] == 8'h18) &&
                         u_core.rx_empty) |-> $isunknown(prdata));

endmodule
