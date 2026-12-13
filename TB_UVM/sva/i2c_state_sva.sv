//-----------------------------------------------------------------------------
// i2c_state_sva.sv -- FIFO / interrupt / recovery SVA, bound into i2c_apb_top.
//
// These are the properties that hold for *every* test, so they belong in
// assertions rather than in a test: FIFO bookkeeping, the interrupt OR tree, the
// recovery state machine, and the filtered inputs never going unknown.
//
// Everything here is a property of the RTL as delivered.  Where the RTL has a
// documented deviation the property is written around it instead of pretending
// it is not there (for example: HOSTIDLE is NOT asserted to imply an empty FMT
// FIFO, because finding N2 shows it stays low after a NACK).
//-----------------------------------------------------------------------------
`timescale 1ns/1ps

module i2c_state_sva (
  input wire        pclk,
  input wire        presetn,
  input wire [14:0] intr,
  input wire        intr_combined,
  input wire [11:0] fmt_lvl,
  input wire [11:0] rx_lvl,
  input wire [11:0] tx_lvl,
  input wire [11:0] acq_lvl,
  input wire        fmt_full,
  input wire        fmt_empty,
  input wire        rx_full,
  input wire        rx_empty,
  input wire        tx_full,
  input wire        tx_empty,
  input wire        acq_full,
  input wire        acq_empty,
  input wire [2:0]  recovery_state,
  input wire        scl_flt,
  input wire        sda_flt
);

  localparam int unsigned DEPTH = 64;

  //================================================================= FIFO depth
  // A FIFO that reports more than its depth is a pointer bug, and it is the one
  // failure that makes every downstream level check meaningless.
  A_FMT_DEPTH : assert property (@(posedge pclk) disable iff (!presetn)
                                 fmt_lvl <= DEPTH)
    else $error("STATE_SVA: FMT level %0d exceeds the depth", fmt_lvl);
  A_RX_DEPTH : assert property (@(posedge pclk) disable iff (!presetn)
                                rx_lvl <= DEPTH)
    else $error("STATE_SVA: RX level %0d exceeds the depth", rx_lvl);
  A_TX_DEPTH : assert property (@(posedge pclk) disable iff (!presetn)
                                tx_lvl <= DEPTH)
    else $error("STATE_SVA: TX level %0d exceeds the depth", tx_lvl);
  A_ACQ_DEPTH : assert property (@(posedge pclk) disable iff (!presetn)
                                 acq_lvl <= DEPTH)
    else $error("STATE_SVA: ACQ level %0d exceeds the depth", acq_lvl);

  //============================================================ flags vs level
  // full/empty are pure functions of the level; a stale flag would make every
  // STATUS read look correct while the FIFO is not.
  A_FMT_FLAGS : assert property (@(posedge pclk) disable iff (!presetn)
      (fmt_full == (fmt_lvl >= DEPTH)) && (fmt_empty == (fmt_lvl == 0)))
    else $error("STATE_SVA: FMT full/empty flags disagree with the level %0d", fmt_lvl);
  A_RX_FLAGS : assert property (@(posedge pclk) disable iff (!presetn)
      (rx_full == (rx_lvl >= DEPTH)) && (rx_empty == (rx_lvl == 0)))
    else $error("STATE_SVA: RX full/empty flags disagree with the level %0d", rx_lvl);
  A_TX_FLAGS : assert property (@(posedge pclk) disable iff (!presetn)
      (tx_full == (tx_lvl >= DEPTH)) && (tx_empty == (tx_lvl == 0)))
    else $error("STATE_SVA: TX full/empty flags disagree with the level %0d", tx_lvl);
  A_ACQ_FLAGS : assert property (@(posedge pclk) disable iff (!presetn)
      (acq_full == (acq_lvl >= DEPTH)) && (acq_empty == (acq_lvl == 0)))
    else $error("STATE_SVA: ACQ full/empty flags disagree with the level %0d", acq_lvl);

  //=============================================================== interrupt OR
  // intr_o is already masked by INTR_ENABLE inside i2c_reg_top, and
  // i2c_apb_top asserts intr_combined_o = |intr_o.  If that tree ever changes,
  // every interrupt test becomes meaningless.
  A_INTR_COMBINED : assert property (@(posedge pclk) disable iff (!presetn)
                                     intr_combined == (|intr))
    else $error("STATE_SVA: intr_combined (%0b) is not the OR of intr (0x%04h)",
                intr_combined, intr);

  //=========================================================== recovery engine
  // i2c_bus_recovery uses 5 states; anything above that is a corrupted FSM.
  A_RECOVERY_STATE : assert property (@(posedge pclk) disable iff (!presetn)
                                      recovery_state <= 3'd4)
    else $error("STATE_SVA: recovery state %0d is out of range", recovery_state);

  //=========================================================== filtered inputs
  // The glitch filter must always produce a defined value: it is the only thing
  // between the pads and the FSMs.
  A_FILTER_DEFINED : assert property (@(posedge pclk) disable iff (!presetn)
                                      !$isunknown({scl_flt, sda_flt}))
    else $error("STATE_SVA: filtered SCL/SDA went unknown");

  //=================================================================== covers
  C_FIFO_FULL : cover property (@(posedge pclk) disable iff (!presetn)
                                fmt_full || rx_full || tx_full || acq_full);
  C_ALL_FIFOS_EMPTY : cover property (@(posedge pclk) disable iff (!presetn)
                                      fmt_empty && rx_empty && tx_empty && acq_empty);
  C_ACQ_NONEMPTY : cover property (@(posedge pclk) disable iff (!presetn)
                                   acq_lvl != 0);
  C_INTR_LIVE : cover property (@(posedge pclk) disable iff (!presetn)
                                intr_combined);
  C_ALL_INTR : cover property (@(posedge pclk) disable iff (!presetn)
                               intr == 15'h7FFF);
  C_RECOVERY_ACTIVE : cover property (@(posedge pclk) disable iff (!presetn)
                                      recovery_state != 3'd0);

endmodule
