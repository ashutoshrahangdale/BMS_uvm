//-----------------------------------------------------------------------------
// i2c_core.v
// I2C IP core: input conditioning, FIFOs, controller FSM, target FSM,
// bus monitor, bus recovery, override mux, interrupt/DMA assembly.
// Verilog-2001.  (OpenTitan i2c_core equivalent.)
//-----------------------------------------------------------------------------
`timescale 1ns/1ps

module i2c_core #(
  parameter FIFO_DEPTH = 64,
  parameter FIFO_ADDRW = 6
) (
  input  wire        clk_i,
  input  wire        rst_ni,

  // pads (1 = released / high)
  input  wire        scl_pad_i,
  input  wire        sda_pad_i,
  output wire        scl_pad_o,         // 1 = release, 0 = drive low
  output wire        sda_pad_o,

  //--- register block interface (mirrors i2c_reg_top ports) ---
  input  wire        ctrl_enablehost_i,
  input  wire        ctrl_enabletarget_i,
  input  wire        ctrl_llpbk_i,
  input  wire        ctrl_nack_addr_after_timeout_i,
  input  wire        ctrl_ack_ctrl_en_i,
  input  wire        ctrl_multi_controller_monitor_en_i,
  input  wire        ctrl_tx_stretch_ctrl_en_i,

  output wire        status_fmtfull_o,
  output wire        status_rxfull_o,
  output wire        status_fmtempty_o,
  output wire        status_hostidle_o,
  output wire        status_targetidle_o,
  output wire        status_rxempty_o,
  output wire        status_txfull_o,
  output wire        status_acqfull_o,
  output wire        status_txempty_o,
  output wire        status_acqempty_o,
  output wire        status_ack_ctrl_stretch_o,

  // FIFO windows
  output wire [7:0]  rx_fifo_rdata_o,
  input  wire        rx_fifo_rready_i,
  input  wire        fmt_fifo_wvalid_i,
  input  wire [12:0] fmt_fifo_wdata_i,
  output wire [10:0] acq_fifo_rdata_o,
  input  wire        acq_fifo_rready_i,
  input  wire        tx_fifo_wvalid_i,
  input  wire [7:0]  tx_fifo_wdata_i,

  input  wire        fifo_rxrst_i,
  input  wire        fifo_fmtrst_i,
  input  wire        fifo_acqrst_i,
  input  wire        fifo_txrst_i,

  input  wire [11:0] host_fifo_rx_thresh_i,
  input  wire [11:0] host_fifo_fmt_thresh_i,
  input  wire [11:0] target_fifo_tx_thresh_i,
  input  wire [11:0] target_fifo_acq_thresh_i,
  output wire [11:0] fmt_lvl_o,
  output wire [11:0] rx_lvl_o,
  output wire [11:0] tx_lvl_o,
  output wire [11:0] acq_lvl_o,

  input  wire        ovrd_txovrden_i,
  input  wire        ovrd_sclval_i,
  input  wire        ovrd_sdaval_i,
  output reg  [15:0] val_scl_rx_o,
  output reg  [15:0] val_sda_rx_o,

  input  wire [12:0] timing_thigh_i,
  input  wire [12:0] timing_tlow_i,
  input  wire [9:0]  timing_t_r_i,
  input  wire [8:0]  timing_t_f_i,
  input  wire [12:0] timing_tsu_sta_i,
  input  wire [12:0] timing_thd_sta_i,
  input  wire [8:0]  timing_tsu_dat_i,
  input  wire [12:0] timing_thd_dat_i,
  input  wire [12:0] timing_tsu_sto_i,
  input  wire [12:0] timing_t_buf_i,

  input  wire        timeout_ctrl_en_i,
  input  wire        timeout_ctrl_mode_i,
  input  wire [29:0] timeout_ctrl_val_i,
  input  wire [19:0] host_timeout_ctrl_i,
  input  wire        target_timeout_en_i,
  input  wire [30:0] target_timeout_val_i,
  input  wire        host_nack_timeout_en_i,
  input  wire [30:0] host_nack_timeout_val_i,

  input  wire [6:0]  target_address0_i,
  input  wire [6:0]  target_mask0_i,
  input  wire [6:0]  target_address1_i,
  input  wire [6:0]  target_mask1_i,

  output wire        target_nack_inc_o,
  input  wire        ack_ctrl_nack_i,
  input  wire        ack_ctrl_nbytes_we_i,
  input  wire [8:0]  ack_ctrl_nbytes_i,
  output wire [8:0]  ack_ctrl_nbytes_o,
  output wire [7:0]  acq_next_data_o,

  output wire        evt_ctrl_nack_o,
  output wire        evt_ctrl_unhandled_nack_timeout_o,
  output wire        evt_ctrl_bus_timeout_o,
  output wire        evt_ctrl_arb_lost_o,
  input  wire        controller_halt_i,

  output wire        evt_tgt_tx_pending_o,
  output wire        evt_tgt_bus_timeout_o,
  output wire        evt_tgt_arb_lost_o,
  input  wire        target_events_pending_i,

  input  wire        ext_gc_en_i,
  input  wire        ext_addr10_en_i,
  input  wire [2:0]  ext_filter_sel_i,
  input  wire        ext_dma_tx_en_i,
  input  wire        ext_dma_rx_en_i,
  input  wire [9:0]  target_id10_i,
  input  wire        bus_recovery_trig_i,
  output wire        bus_recovery_busy_o,
  output wire        sda_stuck_low_o,
  output wire        scl_stuck_low_o,

  // interrupt sources to the register block
  output wire        sts_fmt_threshold_o,
  output wire        sts_rx_threshold_o,
  output wire        sts_acq_threshold_o,
  output wire        sts_tx_stretch_o,
  output wire        sts_tx_threshold_o,
  output wire        sts_acq_stretch_o,
  output wire        evt_rx_overflow_o,
  output wire        evt_scl_interference_o,
  output wire        evt_sda_interference_o,
  output wire        evt_stretch_timeout_o,
  output wire        evt_sda_unstable_o,
  output wire        evt_cmd_complete_o,
  output wire        evt_unexp_stop_o,
  output wire        evt_host_timeout_o,

  // DMA requests
  output wire        dma_tx_req_o,
  output wire        dma_rx_req_o
);

  //---------------------------------------------------------------------------
  // output combine (open-drain wired-AND) + line loopback + override + recovery
  //---------------------------------------------------------------------------
  wire ctrl_scl, ctrl_sda, tgt_scl, tgt_sda, rec_scl, rec_sda, rec_active;

  wire scl_out_int = ctrl_scl & tgt_scl;
  wire sda_out_int = ctrl_sda & tgt_sda;

  assign scl_pad_o = ovrd_txovrden_i ? ovrd_sclval_i :
                     rec_active      ? rec_scl       : scl_out_int;
  assign sda_pad_o = ovrd_txovrden_i ? ovrd_sdaval_i :
                     rec_active      ? rec_sda       : sda_out_int;

  // line loopback: the IP observes its own driven values instead of the pads
  wire scl_in_raw = ctrl_llpbk_i ? scl_pad_o : scl_pad_i;
  wire sda_in_raw = ctrl_llpbk_i ? sda_pad_o : sda_pad_i;

  //---------------------------------------------------------------------------
  // input synchronization + programmable glitch filtering
  //---------------------------------------------------------------------------
  wire scl_sync, sda_sync, scl_flt, sda_flt;

  i2c_input_filter u_filter_scl (
    .clk_i(clk_i), .rst_ni(rst_ni), .in_i(scl_in_raw),
    .filter_sel_i(ext_filter_sel_i), .out_o(scl_flt), .sync_o(scl_sync)
  );
  i2c_input_filter u_filter_sda (
    .clk_i(clk_i), .rst_ni(rst_ni), .in_i(sda_in_raw),
    .filter_sel_i(ext_filter_sel_i), .out_o(sda_flt), .sync_o(sda_sync)
  );

  // VAL register: oversampled history, most recent in bit 0
  always @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      val_scl_rx_o <= 16'hFFFF;
      val_sda_rx_o <= 16'hFFFF;
    end else begin
      val_scl_rx_o <= {val_scl_rx_o[14:0], scl_sync};
      val_sda_rx_o <= {val_sda_rx_o[14:0], sda_sync};
    end
  end

  //---------------------------------------------------------------------------
  // FIFOs
  //---------------------------------------------------------------------------
  wire        fmt_rvalid, fmt_rready;
  wire [12:0] fmt_rdata;
  wire [FIFO_ADDRW:0] fmt_lvl_n, rx_lvl_n, tx_lvl_n, acq_lvl_n;
  wire        fmt_full, fmt_empty, rx_full, rx_empty;
  wire        tx_full, tx_empty, acq_full, acq_empty;
  wire        rx_wvalid;
  wire [7:0]  rx_wdata;
  wire        tx_rvalid, tx_rready;
  wire [7:0]  tx_rdata;
  wire        acq_wvalid;
  wire [10:0] acq_wdata;
  wire        rx_overflow;

  i2c_fifo #(.WIDTH(13), .DEPTH(FIFO_DEPTH), .ADDRW(FIFO_ADDRW)) u_fmt_fifo (
    .clk_i(clk_i), .rst_ni(rst_ni), .clr_i(fifo_fmtrst_i),
    .wvalid_i(fmt_fifo_wvalid_i), .wdata_i(fmt_fifo_wdata_i), .wready_o(),
    .rready_i(fmt_rready), .rvalid_o(fmt_rvalid), .rdata_o(fmt_rdata),
    .level_o(fmt_lvl_n), .full_o(fmt_full), .empty_o(fmt_empty),
    .overflow_o(), .underflow_o()
  );

  i2c_fifo #(.WIDTH(8), .DEPTH(FIFO_DEPTH), .ADDRW(FIFO_ADDRW)) u_rx_fifo (
    .clk_i(clk_i), .rst_ni(rst_ni), .clr_i(fifo_rxrst_i),
    .wvalid_i(rx_wvalid), .wdata_i(rx_wdata), .wready_o(),
    .rready_i(rx_fifo_rready_i), .rvalid_o(), .rdata_o(rx_fifo_rdata_o),
    .level_o(rx_lvl_n), .full_o(rx_full), .empty_o(rx_empty),
    .overflow_o(rx_overflow), .underflow_o()
  );

  i2c_fifo #(.WIDTH(8), .DEPTH(FIFO_DEPTH), .ADDRW(FIFO_ADDRW)) u_tx_fifo (
    .clk_i(clk_i), .rst_ni(rst_ni), .clr_i(fifo_txrst_i),
    .wvalid_i(tx_fifo_wvalid_i), .wdata_i(tx_fifo_wdata_i), .wready_o(),
    .rready_i(tx_rready), .rvalid_o(tx_rvalid), .rdata_o(tx_rdata),
    .level_o(tx_lvl_n), .full_o(tx_full), .empty_o(tx_empty),
    .overflow_o(), .underflow_o()
  );

  i2c_fifo #(.WIDTH(11), .DEPTH(FIFO_DEPTH), .ADDRW(FIFO_ADDRW)) u_acq_fifo (
    .clk_i(clk_i), .rst_ni(rst_ni), .clr_i(fifo_acqrst_i),
    .wvalid_i(acq_wvalid), .wdata_i(acq_wdata), .wready_o(),
    .rready_i(acq_fifo_rready_i), .rvalid_o(), .rdata_o(acq_fifo_rdata_o),
    .level_o(acq_lvl_n), .full_o(acq_full), .empty_o(acq_empty),
    .overflow_o(), .underflow_o()
  );

  localparam [11:0] LVL_PAD = 12'd0;
  assign fmt_lvl_o = LVL_PAD | {{(11-FIFO_ADDRW){1'b0}}, fmt_lvl_n};
  assign rx_lvl_o  = LVL_PAD | {{(11-FIFO_ADDRW){1'b0}}, rx_lvl_n};
  assign tx_lvl_o  = LVL_PAD | {{(11-FIFO_ADDRW){1'b0}}, tx_lvl_n};
  assign acq_lvl_o = LVL_PAD | {{(11-FIFO_ADDRW){1'b0}}, acq_lvl_n};

  wire acq_space2 = (acq_lvl_n <= (FIFO_DEPTH[FIFO_ADDRW:0] - 2));

  //---------------------------------------------------------------------------
  // bus monitor
  //---------------------------------------------------------------------------
  wire bus_free;

  i2c_bus_monitor u_monitor (
    .clk_i(clk_i), .rst_ni(rst_ni),
    .scl_i(scl_flt), .sda_i(sda_flt),
    .monitor_enable_i(ctrl_multi_controller_monitor_en_i),
    .host_or_target_en_i(ctrl_enablehost_i | ctrl_enabletarget_i),
    .t_buf_i(timing_t_buf_i),
    .host_timeout_i(host_timeout_ctrl_i),
    .timeout_enable_i(timeout_ctrl_en_i),
    .timeout_val_i(timeout_ctrl_val_i),
    .bus_free_o(bus_free),
    .start_det_o(), .stop_det_o(),
    .sda_stuck_low_o(sda_stuck_low_o),
    .scl_stuck_low_o(scl_stuck_low_o)
  );

  //---------------------------------------------------------------------------
  // bus recovery sequencer
  //---------------------------------------------------------------------------
  i2c_bus_recovery u_recovery (
    .clk_i(clk_i), .rst_ni(rst_ni),
    .trigger_i(bus_recovery_trig_i),
    .sda_i(sda_flt),
    .thigh_i(timing_thigh_i), .tlow_i(timing_tlow_i), .tsu_sto_i(timing_tsu_sto_i),
    .active_o(rec_active), .scl_o(rec_scl), .sda_o(rec_sda), .done_o()
  );
  assign bus_recovery_busy_o = rec_active;

  //---------------------------------------------------------------------------
  // controller FSM
  //---------------------------------------------------------------------------
  wire host_idle, host_halted;
  wire host_cmd_complete;

  i2c_controller_fsm u_controller (
    .clk_i(clk_i), .rst_ni(rst_ni),
    .scl_i(scl_flt), .sda_i(sda_flt),
    .scl_o(ctrl_scl), .sda_o(ctrl_sda),
    .host_enable_i(ctrl_enablehost_i),
    .halt_i(controller_halt_i),
    .bus_free_i(bus_free),
    .fmt_fifo_rvalid_i(fmt_rvalid),
    .fmt_fifo_rdata_i(fmt_rdata),
    .fmt_fifo_rready_o(fmt_rready),
    .rx_fifo_wvalid_o(rx_wvalid),
    .rx_fifo_wdata_o(rx_wdata),
    .thigh_i(timing_thigh_i), .tlow_i(timing_tlow_i),
    .t_r_i(timing_t_r_i), .t_f_i(timing_t_f_i),
    .thd_sta_i(timing_thd_sta_i), .tsu_sta_i(timing_tsu_sta_i),
    .tsu_sto_i(timing_tsu_sto_i),
    .thd_dat_i(timing_thd_dat_i), .tsu_dat_i(timing_tsu_dat_i),
    .t_buf_i(timing_t_buf_i),
    .timeout_enable_i(timeout_ctrl_en_i),
    .timeout_mode_i(timeout_ctrl_mode_i),
    .timeout_val_i(timeout_ctrl_val_i),
    .nack_timeout_en_i(host_nack_timeout_en_i),
    .nack_timeout_val_i(host_nack_timeout_val_i),
    .host_idle_o(host_idle),
    .host_halted_o(host_halted),
    .event_nack_o(evt_ctrl_nack_o),
    .event_unhandled_nack_timeout_o(evt_ctrl_unhandled_nack_timeout_o),
    .event_bus_timeout_o(evt_ctrl_bus_timeout_o),
    .event_arb_lost_o(evt_ctrl_arb_lost_o),
    .intr_stretch_timeout_o(evt_stretch_timeout_o),
    .intr_sda_interference_o(evt_sda_interference_o),
    .intr_scl_interference_o(evt_scl_interference_o),
    .intr_sda_unstable_o(evt_sda_unstable_o),
    .intr_cmd_complete_o(host_cmd_complete)
  );

  //---------------------------------------------------------------------------
  // target FSM
  //---------------------------------------------------------------------------
  wire target_idle;
  wire tgt_cmd_complete;

  i2c_target_fsm u_target (
    .clk_i(clk_i), .rst_ni(rst_ni),
    .scl_i(scl_flt), .sda_i(sda_flt),
    .scl_o(tgt_scl), .sda_o(tgt_sda),
    .target_enable_i(ctrl_enabletarget_i),
    .target_address0_i(target_address0_i), .target_mask0_i(target_mask0_i),
    .target_address1_i(target_address1_i), .target_mask1_i(target_mask1_i),
    .gc_en_i(ext_gc_en_i),
    .addr10_en_i(ext_addr10_en_i), .addr10_i(target_id10_i),
    .tx_fifo_rvalid_i(tx_rvalid), .tx_fifo_rdata_i(tx_rdata),
    .tx_fifo_rready_o(tx_rready),
    .acq_fifo_wvalid_o(acq_wvalid), .acq_fifo_wdata_o(acq_wdata),
    .acq_fifo_full_i(acq_full), .acq_fifo_space2_i(acq_space2),
    .stretch_timeout_en_i(target_timeout_en_i),
    .stretch_timeout_val_i(target_timeout_val_i),
    .nack_addr_after_timeout_i(ctrl_nack_addr_after_timeout_i),
    .host_timeout_ctrl_i(host_timeout_ctrl_i),
    .ack_ctrl_en_i(ctrl_ack_ctrl_en_i),
    .sw_nack_i(ack_ctrl_nack_i),
    .sw_nbytes_we_i(ack_ctrl_nbytes_we_i),
    .sw_nbytes_i(ack_ctrl_nbytes_i),
    .ack_ctrl_nbytes_o(ack_ctrl_nbytes_o),
    .acq_next_data_o(acq_next_data_o),
    .ack_ctrl_stretch_o(status_ack_ctrl_stretch_o),
    .tx_stretch_ctrl_en_i(ctrl_tx_stretch_ctrl_en_i),
    .target_events_pending_i(target_events_pending_i),
    .tx_pending_set_o(evt_tgt_tx_pending_o),
    .target_idle_o(target_idle),
    .tx_stretch_o(sts_tx_stretch_o),
    .acq_stretch_o(sts_acq_stretch_o),
    .intr_cmd_complete_o(tgt_cmd_complete),
    .intr_unexp_stop_o(evt_unexp_stop_o),
    .intr_host_timeout_o(evt_host_timeout_o),
    .target_nack_pulse_o(target_nack_inc_o)
  );

  // target-side mirrors of controller events
  assign evt_tgt_bus_timeout_o = evt_ctrl_bus_timeout_o;
  assign evt_tgt_arb_lost_o    = evt_ctrl_arb_lost_o;

  //---------------------------------------------------------------------------
  // status / interrupt assembly
  //---------------------------------------------------------------------------
  assign status_fmtfull_o    = fmt_full;
  assign status_rxfull_o     = rx_full;
  assign status_fmtempty_o   = fmt_empty;
  assign status_hostidle_o   = host_idle & ~host_halted;
  assign status_targetidle_o = target_idle;
  assign status_rxempty_o    = rx_empty;
  assign status_txfull_o     = tx_full;
  assign status_acqfull_o    = acq_full;
  assign status_txempty_o    = tx_empty;
  assign status_acqempty_o   = acq_empty;

  assign sts_fmt_threshold_o = ({{(11-FIFO_ADDRW){1'b0}}, fmt_lvl_n} < host_fifo_fmt_thresh_i);
  assign sts_rx_threshold_o  = ({{(11-FIFO_ADDRW){1'b0}}, rx_lvl_n}  > host_fifo_rx_thresh_i);
  assign sts_tx_threshold_o  = ({{(11-FIFO_ADDRW){1'b0}}, tx_lvl_n}  < target_fifo_tx_thresh_i);
  assign sts_acq_threshold_o = ({{(11-FIFO_ADDRW){1'b0}}, acq_lvl_n} > target_fifo_acq_thresh_i);

  assign evt_rx_overflow_o  = rx_overflow;
  assign evt_cmd_complete_o = host_cmd_complete | tgt_cmd_complete;

  //---------------------------------------------------------------------------
  // DMA requests (programmable thresholds re-use the FIFO threshold CSRs)
  //---------------------------------------------------------------------------
  assign dma_tx_req_o = ext_dma_tx_en_i &
                        (ctrl_enablehost_i ? sts_fmt_threshold_o : sts_tx_threshold_o);
  assign dma_rx_req_o = ext_dma_rx_en_i &
                        (ctrl_enablehost_i ? sts_rx_threshold_o  : sts_acq_threshold_o);

endmodule
