//-----------------------------------------------------------------------------
// i2c_apb_top.v
// Top level of the I2C IP with APB4 system interface.  Verilog-2001.
//
//   * APB4 slave programming interface (replaces OpenTitan TL-UL)
//   * I2C bus pins as open-drain enable pairs:
//        scl_o / sda_o : 1 = release line (pad high-Z), 0 = drive low
//     Integrator pad cells:  assign SCL = scl_o ? 1'bz : 1'b0;
//   * 15 individual interrupt lines + combined interrupt
//   * TX / RX DMA request lines
//-----------------------------------------------------------------------------
`timescale 1ns/1ps

module i2c_apb_top (
  // clock / reset
  input  wire        pclk_i,
  input  wire        presetn_i,

  // APB4 slave
  input  wire        psel_i,
  input  wire        penable_i,
  input  wire        pwrite_i,
  input  wire [11:0] paddr_i,
  input  wire [31:0] pwdata_i,
  input  wire [3:0]  pstrb_i,
  input  wire [2:0]  pprot_i,
  output wire [31:0] prdata_o,
  output wire        pready_o,
  output wire        pslverr_o,

  // I2C bus (open-drain: 1 = release, 0 = drive low)
  input  wire        scl_i,
  input  wire        sda_i,
  output wire        scl_o,
  output wire        sda_o,

  // interrupts
  output wire [14:0] intr_o,
  output wire        intr_combined_o,

  // DMA requests
  output wire        dma_tx_req_o,
  output wire        dma_rx_req_o
);

  // register block <-> core wiring
  wire        ctrl_enablehost, ctrl_enabletarget, ctrl_llpbk;
  wire        ctrl_nack_addr_after_timeout, ctrl_ack_ctrl_en;
  wire        ctrl_multi_controller_monitor_en, ctrl_tx_stretch_ctrl_en;
  wire        status_fmtfull, status_rxfull, status_fmtempty;
  wire        status_hostidle, status_targetidle, status_rxempty;
  wire        status_txfull, status_acqfull, status_txempty, status_acqempty;
  wire        status_ack_ctrl_stretch;
  wire [7:0]  rx_fifo_rdata;
  wire        rx_fifo_rready;
  wire        fmt_fifo_wvalid;
  wire [12:0] fmt_fifo_wdata;
  wire [10:0] acq_fifo_rdata;
  wire        acq_fifo_rready;
  wire        tx_fifo_wvalid;
  wire [7:0]  tx_fifo_wdata;
  wire        fifo_rxrst, fifo_fmtrst, fifo_acqrst, fifo_txrst;
  wire [11:0] host_fifo_rx_thresh, host_fifo_fmt_thresh;
  wire [11:0] target_fifo_tx_thresh, target_fifo_acq_thresh;
  wire [11:0] fmt_lvl, rx_lvl, tx_lvl, acq_lvl;
  wire        ovrd_txovrden, ovrd_sclval, ovrd_sdaval;
  wire [15:0] val_scl_rx, val_sda_rx;
  wire [12:0] timing_thigh, timing_tlow;
  wire [9:0]  timing_t_r;
  wire [8:0]  timing_t_f;
  wire [12:0] timing_tsu_sta, timing_thd_sta;
  wire [8:0]  timing_tsu_dat;
  wire [12:0] timing_thd_dat, timing_tsu_sto, timing_t_buf;
  wire        timeout_ctrl_en, timeout_ctrl_mode;
  wire [29:0] timeout_ctrl_val;
  wire [19:0] host_timeout_ctrl;
  wire        target_timeout_en;
  wire [30:0] target_timeout_val;
  wire        host_nack_timeout_en;
  wire [30:0] host_nack_timeout_val;
  wire [6:0]  target_address0, target_mask0, target_address1, target_mask1;
  wire        target_nack_inc;
  wire        ack_ctrl_nack, ack_ctrl_nbytes_we;
  wire [8:0]  ack_ctrl_nbytes_w, ack_ctrl_nbytes_r;
  wire [7:0]  acq_next_data;
  wire        evt_ctrl_nack, evt_ctrl_unhandled_nack_timeout;
  wire        evt_ctrl_bus_timeout, evt_ctrl_arb_lost;
  wire        controller_halt;
  wire        evt_tgt_tx_pending, evt_tgt_bus_timeout, evt_tgt_arb_lost;
  wire        target_events_pending;
  wire        ext_gc_en, ext_addr10_en;
  wire [2:0]  ext_filter_sel;
  wire        ext_dma_tx_en, ext_dma_rx_en;
  wire [9:0]  target_id10;
  wire        bus_recovery_trig, bus_recovery_busy;
  wire        sda_stuck_low, scl_stuck_low;
  wire        sts_fmt_threshold, sts_rx_threshold, sts_acq_threshold;
  wire        sts_tx_stretch, sts_tx_threshold, sts_acq_stretch;
  wire        evt_rx_overflow, evt_scl_interference, evt_sda_interference;
  wire        evt_stretch_timeout, evt_sda_unstable, evt_cmd_complete;
  wire        evt_unexp_stop, evt_host_timeout;

  i2c_reg_top u_reg (
    .pclk_i(pclk_i), .presetn_i(presetn_i),
    .psel_i(psel_i), .penable_i(penable_i), .pwrite_i(pwrite_i),
    .paddr_i(paddr_i), .pwdata_i(pwdata_i), .pstrb_i(pstrb_i), .pprot_i(pprot_i),
    .prdata_o(prdata_o), .pready_o(pready_o), .pslverr_o(pslverr_o),
    .sts_fmt_threshold_i(sts_fmt_threshold),
    .sts_rx_threshold_i(sts_rx_threshold),
    .sts_acq_threshold_i(sts_acq_threshold),
    .sts_controller_halt_i(controller_halt),
    .sts_tx_stretch_i(sts_tx_stretch),
    .sts_tx_threshold_i(sts_tx_threshold),
    .sts_acq_stretch_i(sts_acq_stretch),
    .evt_rx_overflow_i(evt_rx_overflow),
    .evt_scl_interference_i(evt_scl_interference),
    .evt_sda_interference_i(evt_sda_interference),
    .evt_stretch_timeout_i(evt_stretch_timeout),
    .evt_sda_unstable_i(evt_sda_unstable),
    .evt_cmd_complete_i(evt_cmd_complete),
    .evt_unexp_stop_i(evt_unexp_stop),
    .evt_host_timeout_i(evt_host_timeout),
    .intr_o(intr_o),
    .ctrl_enablehost_o(ctrl_enablehost),
    .ctrl_enabletarget_o(ctrl_enabletarget),
    .ctrl_llpbk_o(ctrl_llpbk),
    .ctrl_nack_addr_after_timeout_o(ctrl_nack_addr_after_timeout),
    .ctrl_ack_ctrl_en_o(ctrl_ack_ctrl_en),
    .ctrl_multi_controller_monitor_en_o(ctrl_multi_controller_monitor_en),
    .ctrl_tx_stretch_ctrl_en_o(ctrl_tx_stretch_ctrl_en),
    .status_fmtfull_i(status_fmtfull),
    .status_rxfull_i(status_rxfull),
    .status_fmtempty_i(status_fmtempty),
    .status_hostidle_i(status_hostidle),
    .status_targetidle_i(status_targetidle),
    .status_rxempty_i(status_rxempty),
    .status_txfull_i(status_txfull),
    .status_acqfull_i(status_acqfull),
    .status_txempty_i(status_txempty),
    .status_acqempty_i(status_acqempty),
    .status_ack_ctrl_stretch_i(status_ack_ctrl_stretch),
    .rx_fifo_rdata_i(rx_fifo_rdata),
    .rx_fifo_rready_o(rx_fifo_rready),
    .fmt_fifo_wvalid_o(fmt_fifo_wvalid),
    .fmt_fifo_wdata_o(fmt_fifo_wdata),
    .acq_fifo_rdata_i(acq_fifo_rdata),
    .acq_fifo_rready_o(acq_fifo_rready),
    .tx_fifo_wvalid_o(tx_fifo_wvalid),
    .tx_fifo_wdata_o(tx_fifo_wdata),
    .fifo_rxrst_o(fifo_rxrst), .fifo_fmtrst_o(fifo_fmtrst),
    .fifo_acqrst_o(fifo_acqrst), .fifo_txrst_o(fifo_txrst),
    .host_fifo_rx_thresh_o(host_fifo_rx_thresh),
    .host_fifo_fmt_thresh_o(host_fifo_fmt_thresh),
    .target_fifo_tx_thresh_o(target_fifo_tx_thresh),
    .target_fifo_acq_thresh_o(target_fifo_acq_thresh),
    .fmt_lvl_i(fmt_lvl), .rx_lvl_i(rx_lvl),
    .tx_lvl_i(tx_lvl), .acq_lvl_i(acq_lvl),
    .ovrd_txovrden_o(ovrd_txovrden),
    .ovrd_sclval_o(ovrd_sclval), .ovrd_sdaval_o(ovrd_sdaval),
    .val_scl_rx_i(val_scl_rx), .val_sda_rx_i(val_sda_rx),
    .timing_thigh_o(timing_thigh), .timing_tlow_o(timing_tlow),
    .timing_t_r_o(timing_t_r), .timing_t_f_o(timing_t_f),
    .timing_tsu_sta_o(timing_tsu_sta), .timing_thd_sta_o(timing_thd_sta),
    .timing_tsu_dat_o(timing_tsu_dat), .timing_thd_dat_o(timing_thd_dat),
    .timing_tsu_sto_o(timing_tsu_sto), .timing_t_buf_o(timing_t_buf),
    .timeout_ctrl_en_o(timeout_ctrl_en),
    .timeout_ctrl_mode_o(timeout_ctrl_mode),
    .timeout_ctrl_val_o(timeout_ctrl_val),
    .host_timeout_ctrl_o(host_timeout_ctrl),
    .target_timeout_en_o(target_timeout_en),
    .target_timeout_val_o(target_timeout_val),
    .host_nack_timeout_en_o(host_nack_timeout_en),
    .host_nack_timeout_val_o(host_nack_timeout_val),
    .target_address0_o(target_address0), .target_mask0_o(target_mask0),
    .target_address1_o(target_address1), .target_mask1_o(target_mask1),
    .target_nack_inc_i(target_nack_inc),
    .ack_ctrl_nack_o(ack_ctrl_nack),
    .ack_ctrl_nbytes_we_o(ack_ctrl_nbytes_we),
    .ack_ctrl_nbytes_o(ack_ctrl_nbytes_w),
    .ack_ctrl_nbytes_i(ack_ctrl_nbytes_r),
    .acq_next_data_i(acq_next_data),
    .evt_ctrl_nack_i(evt_ctrl_nack),
    .evt_ctrl_unhandled_nack_timeout_i(evt_ctrl_unhandled_nack_timeout),
    .evt_ctrl_bus_timeout_i(evt_ctrl_bus_timeout),
    .evt_ctrl_arb_lost_i(evt_ctrl_arb_lost),
    .controller_halt_o(controller_halt),
    .evt_tgt_tx_pending_i(evt_tgt_tx_pending),
    .evt_tgt_bus_timeout_i(evt_tgt_bus_timeout),
    .evt_tgt_arb_lost_i(evt_tgt_arb_lost),
    .target_events_pending_o(target_events_pending),
    .ext_gc_en_o(ext_gc_en),
    .ext_addr10_en_o(ext_addr10_en),
    .ext_filter_sel_o(ext_filter_sel),
    .ext_dma_tx_en_o(ext_dma_tx_en),
    .ext_dma_rx_en_o(ext_dma_rx_en),
    .target_id10_o(target_id10),
    .bus_recovery_trig_o(bus_recovery_trig),
    .bus_recovery_busy_i(bus_recovery_busy),
    .sda_stuck_low_i(sda_stuck_low),
    .scl_stuck_low_i(scl_stuck_low)
  );

  i2c_core #(.FIFO_DEPTH(64), .FIFO_ADDRW(6)) u_core (
    .clk_i(pclk_i), .rst_ni(presetn_i),
    .scl_pad_i(scl_i), .sda_pad_i(sda_i),
    .scl_pad_o(scl_o), .sda_pad_o(sda_o),
    .ctrl_enablehost_i(ctrl_enablehost),
    .ctrl_enabletarget_i(ctrl_enabletarget),
    .ctrl_llpbk_i(ctrl_llpbk),
    .ctrl_nack_addr_after_timeout_i(ctrl_nack_addr_after_timeout),
    .ctrl_ack_ctrl_en_i(ctrl_ack_ctrl_en),
    .ctrl_multi_controller_monitor_en_i(ctrl_multi_controller_monitor_en),
    .ctrl_tx_stretch_ctrl_en_i(ctrl_tx_stretch_ctrl_en),
    .status_fmtfull_o(status_fmtfull),
    .status_rxfull_o(status_rxfull),
    .status_fmtempty_o(status_fmtempty),
    .status_hostidle_o(status_hostidle),
    .status_targetidle_o(status_targetidle),
    .status_rxempty_o(status_rxempty),
    .status_txfull_o(status_txfull),
    .status_acqfull_o(status_acqfull),
    .status_txempty_o(status_txempty),
    .status_acqempty_o(status_acqempty),
    .status_ack_ctrl_stretch_o(status_ack_ctrl_stretch),
    .rx_fifo_rdata_o(rx_fifo_rdata),
    .rx_fifo_rready_i(rx_fifo_rready),
    .fmt_fifo_wvalid_i(fmt_fifo_wvalid),
    .fmt_fifo_wdata_i(fmt_fifo_wdata),
    .acq_fifo_rdata_o(acq_fifo_rdata),
    .acq_fifo_rready_i(acq_fifo_rready),
    .tx_fifo_wvalid_i(tx_fifo_wvalid),
    .tx_fifo_wdata_i(tx_fifo_wdata),
    .fifo_rxrst_i(fifo_rxrst), .fifo_fmtrst_i(fifo_fmtrst),
    .fifo_acqrst_i(fifo_acqrst), .fifo_txrst_i(fifo_txrst),
    .host_fifo_rx_thresh_i(host_fifo_rx_thresh),
    .host_fifo_fmt_thresh_i(host_fifo_fmt_thresh),
    .target_fifo_tx_thresh_i(target_fifo_tx_thresh),
    .target_fifo_acq_thresh_i(target_fifo_acq_thresh),
    .fmt_lvl_o(fmt_lvl), .rx_lvl_o(rx_lvl),
    .tx_lvl_o(tx_lvl), .acq_lvl_o(acq_lvl),
    .ovrd_txovrden_i(ovrd_txovrden),
    .ovrd_sclval_i(ovrd_sclval), .ovrd_sdaval_i(ovrd_sdaval),
    .val_scl_rx_o(val_scl_rx), .val_sda_rx_o(val_sda_rx),
    .timing_thigh_i(timing_thigh), .timing_tlow_i(timing_tlow),
    .timing_t_r_i(timing_t_r), .timing_t_f_i(timing_t_f),
    .timing_tsu_sta_i(timing_tsu_sta), .timing_thd_sta_i(timing_thd_sta),
    .timing_tsu_dat_i(timing_tsu_dat), .timing_thd_dat_i(timing_thd_dat),
    .timing_tsu_sto_i(timing_tsu_sto), .timing_t_buf_i(timing_t_buf),
    .timeout_ctrl_en_i(timeout_ctrl_en),
    .timeout_ctrl_mode_i(timeout_ctrl_mode),
    .timeout_ctrl_val_i(timeout_ctrl_val),
    .host_timeout_ctrl_i(host_timeout_ctrl),
    .target_timeout_en_i(target_timeout_en),
    .target_timeout_val_i(target_timeout_val),
    .host_nack_timeout_en_i(host_nack_timeout_en),
    .host_nack_timeout_val_i(host_nack_timeout_val),
    .target_address0_i(target_address0), .target_mask0_i(target_mask0),
    .target_address1_i(target_address1), .target_mask1_i(target_mask1),
    .target_nack_inc_o(target_nack_inc),
    .ack_ctrl_nack_i(ack_ctrl_nack),
    .ack_ctrl_nbytes_we_i(ack_ctrl_nbytes_we),
    .ack_ctrl_nbytes_i(ack_ctrl_nbytes_w),
    .ack_ctrl_nbytes_o(ack_ctrl_nbytes_r),
    .acq_next_data_o(acq_next_data),
    .evt_ctrl_nack_o(evt_ctrl_nack),
    .evt_ctrl_unhandled_nack_timeout_o(evt_ctrl_unhandled_nack_timeout),
    .evt_ctrl_bus_timeout_o(evt_ctrl_bus_timeout),
    .evt_ctrl_arb_lost_o(evt_ctrl_arb_lost),
    .controller_halt_i(controller_halt),
    .evt_tgt_tx_pending_o(evt_tgt_tx_pending),
    .evt_tgt_bus_timeout_o(evt_tgt_bus_timeout),
    .evt_tgt_arb_lost_o(evt_tgt_arb_lost),
    .target_events_pending_i(target_events_pending),
    .ext_gc_en_i(ext_gc_en),
    .ext_addr10_en_i(ext_addr10_en),
    .ext_filter_sel_i(ext_filter_sel),
    .ext_dma_tx_en_i(ext_dma_tx_en),
    .ext_dma_rx_en_i(ext_dma_rx_en),
    .target_id10_i(target_id10),
    .bus_recovery_trig_i(bus_recovery_trig),
    .bus_recovery_busy_o(bus_recovery_busy),
    .sda_stuck_low_o(sda_stuck_low),
    .scl_stuck_low_o(scl_stuck_low),
    .sts_fmt_threshold_o(sts_fmt_threshold),
    .sts_rx_threshold_o(sts_rx_threshold),
    .sts_acq_threshold_o(sts_acq_threshold),
    .sts_tx_stretch_o(sts_tx_stretch),
    .sts_tx_threshold_o(sts_tx_threshold),
    .sts_acq_stretch_o(sts_acq_stretch),
    .evt_rx_overflow_o(evt_rx_overflow),
    .evt_scl_interference_o(evt_scl_interference),
    .evt_sda_interference_o(evt_sda_interference),
    .evt_stretch_timeout_o(evt_stretch_timeout),
    .evt_sda_unstable_o(evt_sda_unstable),
    .evt_cmd_complete_o(evt_cmd_complete),
    .evt_unexp_stop_o(evt_unexp_stop),
    .evt_host_timeout_o(evt_host_timeout),
    .dma_tx_req_o(dma_tx_req_o),
    .dma_rx_req_o(dma_rx_req_o)
  );

  assign intr_combined_o = |intr_o;

  // pprot is accepted but not used for access control in this deliverable
  wire unused_pprot = &{1'b0, pprot_i};

endmodule
