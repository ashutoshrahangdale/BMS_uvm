//-----------------------------------------------------------------------------
// i2c_state_bind.sv -- binds the FIFO/interrupt/recovery SVA into i2c_apb_top.
//
// Every connection below is a signal of i2c_apb_top itself or of one of its
// children; scripts/check_consistency.py §[2]/[4] verifies that each one exists
// in the RTL sources, so a renamed signal breaks the check run rather than the
// elaboration of a customer's regression.
//-----------------------------------------------------------------------------
`timescale 1ns/1ps

bind i2c_apb_top i2c_state_sva u_i2c_state_sva (
  .pclk         (pclk_i),
  .presetn      (presetn_i),
  .intr         (intr_o),
  .intr_combined(intr_combined_o),
  .fmt_lvl      (fmt_lvl),
  .rx_lvl       (rx_lvl),
  .tx_lvl       (tx_lvl),
  .acq_lvl      (acq_lvl),
  .fmt_full     (status_fmtfull),
  .fmt_empty    (status_fmtempty),
  .rx_full      (status_rxfull),
  .rx_empty     (status_rxempty),
  .tx_full      (status_txfull),
  .tx_empty     (status_txempty),
  .acq_full     (status_acqfull),
  .acq_empty    (status_acqempty),
  .recovery_state(u_core.u_recovery.state_q),
  .scl_flt      (u_core.scl_flt),
  .sda_flt      (u_core.sda_flt)
);
