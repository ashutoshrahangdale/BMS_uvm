//-----------------------------------------------------------------------------
// i2c_reg_top.v
// APB4 (AMBA 5 APB) register block for the I2C IP.  Verilog-2001.
//
// Replaces the OpenTitan TL-UL i2c_reg_top with an APB4 slave interface.
// Register map is offset-compatible with OpenTitan i2c (0x00 - 0x7C) plus
// extension registers (0x80 - 0x8C) for the additional delivered features.
//
//   0x00 INTR_STATE    0x04 INTR_ENABLE  0x08 INTR_TEST     0x0C ALERT_TEST
//   0x10 CTRL          0x14 STATUS       0x18 RDATA         0x1C FDATA
//   0x20 FIFO_CTRL     0x24 HOST_FIFO_CONFIG  0x28 TARGET_FIFO_CONFIG
//   0x2C HOST_FIFO_STATUS  0x30 TARGET_FIFO_STATUS  0x34 OVRD  0x38 VAL
//   0x3C TIMING0  0x40 TIMING1  0x44 TIMING2  0x48 TIMING3  0x4C TIMING4
//   0x50 TIMEOUT_CTRL  0x54 TARGET_ID    0x58 ACQDATA       0x5C TXDATA
//   0x60 HOST_TIMEOUT_CTRL  0x64 TARGET_TIMEOUT_CTRL  0x68 TARGET_NACK_COUNT
//   0x6C TARGET_ACK_CTRL    0x70 ACQ_FIFO_NEXT_DATA
//   0x74 HOST_NACK_HANDLER_TIMEOUT  0x78 CONTROLLER_EVENTS  0x7C TARGET_EVENTS
//   0x80 EXT_CTRL      0x84 TARGET_ID10  0x88 BUS_RECOVERY  0x8C IP_VERSION
//
// APB4: PSEL/PENABLE/PWRITE/PADDR/PWDATA/PSTRB/PPROT -> PRDATA/PREADY/PSLVERR
// Zero-wait-state slave: PREADY is tied high.  PSLVERR flags unmapped offsets.
//-----------------------------------------------------------------------------
`timescale 1ns/1ps

module i2c_reg_top (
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
  output reg  [31:0] prdata_o,
  output wire        pready_o,
  output reg         pslverr_o,

  //--- interrupt interface --------------------------------------------------
  // status (level) inputs
  input  wire        sts_fmt_threshold_i,
  input  wire        sts_rx_threshold_i,
  input  wire        sts_acq_threshold_i,
  input  wire        sts_controller_halt_i,
  input  wire        sts_tx_stretch_i,
  input  wire        sts_tx_threshold_i,
  input  wire        sts_acq_stretch_i,
  // event (pulse) inputs
  input  wire        evt_rx_overflow_i,
  input  wire        evt_scl_interference_i,
  input  wire        evt_sda_interference_i,
  input  wire        evt_stretch_timeout_i,
  input  wire        evt_sda_unstable_i,
  input  wire        evt_cmd_complete_i,
  input  wire        evt_unexp_stop_i,
  input  wire        evt_host_timeout_i,
  output wire [14:0] intr_o,             // masked interrupt outputs

  //--- CTRL -------------------------------------------------------------------
  output reg         ctrl_enablehost_o,
  output reg         ctrl_enabletarget_o,
  output reg         ctrl_llpbk_o,
  output reg         ctrl_nack_addr_after_timeout_o,
  output reg         ctrl_ack_ctrl_en_o,
  output reg         ctrl_multi_controller_monitor_en_o,
  output reg         ctrl_tx_stretch_ctrl_en_o,

  //--- STATUS inputs ----------------------------------------------------------
  input  wire        status_fmtfull_i,
  input  wire        status_rxfull_i,
  input  wire        status_fmtempty_i,
  input  wire        status_hostidle_i,
  input  wire        status_targetidle_i,
  input  wire        status_rxempty_i,
  input  wire        status_txfull_i,
  input  wire        status_acqfull_i,
  input  wire        status_txempty_i,
  input  wire        status_acqempty_i,
  input  wire        status_ack_ctrl_stretch_i,

  //--- FIFO windows -------------------------------------------------------------
  input  wire [7:0]  rx_fifo_rdata_i,     // RDATA
  output reg         rx_fifo_rready_o,    // pop pulse on read
  output reg         fmt_fifo_wvalid_o,   // FDATA push pulse
  output reg  [12:0] fmt_fifo_wdata_o,
  input  wire [10:0] acq_fifo_rdata_i,    // ACQDATA
  output reg         acq_fifo_rready_o,
  output reg         tx_fifo_wvalid_o,    // TXDATA push pulse
  output reg  [7:0]  tx_fifo_wdata_o,

  // FIFO_CTRL reset pulses
  output reg         fifo_rxrst_o,
  output reg         fifo_fmtrst_o,
  output reg         fifo_acqrst_o,
  output reg         fifo_txrst_o,

  // FIFO config / status
  output reg  [11:0] host_fifo_rx_thresh_o,
  output reg  [11:0] host_fifo_fmt_thresh_o,
  output reg  [11:0] target_fifo_tx_thresh_o,
  output reg  [11:0] target_fifo_acq_thresh_o,
  input  wire [11:0] fmt_lvl_i,
  input  wire [11:0] rx_lvl_i,
  input  wire [11:0] tx_lvl_i,
  input  wire [11:0] acq_lvl_i,

  //--- OVRD / VAL ----------------------------------------------------------------
  output reg         ovrd_txovrden_o,
  output reg         ovrd_sclval_o,
  output reg         ovrd_sdaval_o,
  input  wire [15:0] val_scl_rx_i,
  input  wire [15:0] val_sda_rx_i,

  //--- TIMING ---------------------------------------------------------------------
  output reg  [12:0] timing_thigh_o,
  output reg  [12:0] timing_tlow_o,
  output reg  [9:0]  timing_t_r_o,
  output reg  [8:0]  timing_t_f_o,
  output reg  [12:0] timing_tsu_sta_o,
  output reg  [12:0] timing_thd_sta_o,
  output reg  [8:0]  timing_tsu_dat_o,
  output reg  [12:0] timing_thd_dat_o,
  output reg  [12:0] timing_tsu_sto_o,
  output reg  [12:0] timing_t_buf_o,

  //--- timeouts ----------------------------------------------------------------------
  output reg         timeout_ctrl_en_o,
  output reg         timeout_ctrl_mode_o,
  output reg  [29:0] timeout_ctrl_val_o,
  output reg  [19:0] host_timeout_ctrl_o,
  output reg         target_timeout_en_o,
  output reg  [30:0] target_timeout_val_o,
  output reg         host_nack_timeout_en_o,
  output reg  [30:0] host_nack_timeout_val_o,

  //--- TARGET_ID -----------------------------------------------------------------------
  output reg  [6:0]  target_address0_o,
  output reg  [6:0]  target_mask0_o,
  output reg  [6:0]  target_address1_o,
  output reg  [6:0]  target_mask1_o,

  //--- TARGET_NACK_COUNT / TARGET_ACK_CTRL ----------------------------------------------
  input  wire        target_nack_inc_i,
  output reg         ack_ctrl_nack_o,       // pulse: TARGET_ACK_CTRL.NACK
  output reg         ack_ctrl_nbytes_we_o,
  output reg  [8:0]  ack_ctrl_nbytes_o,
  input  wire [8:0]  ack_ctrl_nbytes_i,
  input  wire [7:0]  acq_next_data_i,

  //--- CONTROLLER_EVENTS (set pulses in, rw1c) -------------------------------------------
  input  wire        evt_ctrl_nack_i,
  input  wire        evt_ctrl_unhandled_nack_timeout_i,
  input  wire        evt_ctrl_bus_timeout_i,
  input  wire        evt_ctrl_arb_lost_i,
  output wire        controller_halt_o,     // any controller event latched

  //--- TARGET_EVENTS ----------------------------------------------------------------------
  input  wire        evt_tgt_tx_pending_i,
  input  wire        evt_tgt_bus_timeout_i,
  input  wire        evt_tgt_arb_lost_i,
  output wire        target_events_pending_o,

  //--- extensions -----------------------------------------------------------------------
  output reg         ext_gc_en_o,
  output reg         ext_addr10_en_o,
  output reg  [2:0]  ext_filter_sel_o,
  output reg         ext_dma_tx_en_o,
  output reg         ext_dma_rx_en_o,
  output reg  [9:0]  target_id10_o,
  output reg         bus_recovery_trig_o,   // pulse
  input  wire        bus_recovery_busy_i,
  input  wire        sda_stuck_low_i,
  input  wire        scl_stuck_low_i
);

  localparam [31:0] IP_VERSION = 32'h49324301;   // "I2C" + v0.1

  //---------------------------------------------------------------------------
  // APB access decode (zero wait state)
  //---------------------------------------------------------------------------
  assign pready_o = 1'b1;
  wire apb_wr = psel_i & penable_i & pwrite_i;
  wire apb_rd = psel_i & penable_i & ~pwrite_i;
  wire [7:0] addr = {paddr_i[7:2], 2'b00};

  // byte-lane write mask from PSTRB (APB4)
  wire [31:0] wmask = {{8{pstrb_i[3]}}, {8{pstrb_i[2]}}, {8{pstrb_i[1]}}, {8{pstrb_i[0]}}};
  wire [31:0] wdata = pwdata_i & wmask;

  //---------------------------------------------------------------------------
  // interrupt state
  //   event bits     : 3,5,6,7,8,9,13,14  (latched, rw1c, INTR_TEST settable)
  //   status bits    : 0,1,2,4,10,11,12   (live level | test latch)
  //---------------------------------------------------------------------------
  reg  [14:0] intr_event_q;     // latched event interrupts
  reg  [14:0] intr_test_q;      // sticky test latch for status interrupts
  reg  [14:0] intr_enable_q;

  wire [14:0] intr_status_live = {
      1'b0,                       // 14 host_timeout      (event)
      1'b0,                       // 13 unexp_stop        (event)
      sts_acq_stretch_i,          // 12
      sts_tx_threshold_i,         // 11
      sts_tx_stretch_i,           // 10
      1'b0,                       // 9  cmd_complete      (event)
      1'b0,                       // 8  sda_unstable      (event)
      1'b0,                       // 7  stretch_timeout   (event)
      1'b0,                       // 6  sda_interference  (event)
      1'b0,                       // 5  scl_interference  (event)
      sts_controller_halt_i,      // 4
      1'b0,                       // 3  rx_overflow       (event)
      sts_acq_threshold_i,        // 2
      sts_rx_threshold_i,         // 1
      sts_fmt_threshold_i         // 0
  };

  wire [14:0] intr_event_set = {
      evt_host_timeout_i,         // 14
      evt_unexp_stop_i,           // 13
      1'b0, 1'b0, 1'b0,           // 12,11,10 status
      evt_cmd_complete_i,         // 9
      evt_sda_unstable_i,         // 8
      evt_stretch_timeout_i,      // 7
      evt_sda_interference_i,     // 6
      evt_scl_interference_i,     // 5
      1'b0,                       // 4 status
      evt_rx_overflow_i,          // 3
      1'b0, 1'b0, 1'b0            // 2,1,0 status
  };

  localparam [14:0] INTR_EVENT_MASK  = 15'b110_0011_1110_1000;
  localparam [14:0] INTR_STATUS_MASK = ~INTR_EVENT_MASK & 15'h7FFF;

  wire [14:0] intr_state = (intr_event_q & INTR_EVENT_MASK) |
                           ((intr_status_live | intr_test_q) & INTR_STATUS_MASK);
  assign intr_o = intr_state & intr_enable_q;

  //---------------------------------------------------------------------------
  // CONTROLLER_EVENTS / TARGET_EVENTS latches
  //---------------------------------------------------------------------------
  reg ce_nack_q, ce_unhandled_nack_to_q, ce_bus_timeout_q, ce_arb_lost_q;
  reg te_tx_pending_q, te_bus_timeout_q, te_arb_lost_q;

  assign controller_halt_o       = ce_nack_q | ce_unhandled_nack_to_q |
                                   ce_bus_timeout_q | ce_arb_lost_q;
  assign target_events_pending_o = te_tx_pending_q | te_bus_timeout_q | te_arb_lost_q;

  //---------------------------------------------------------------------------
  // TARGET_NACK_COUNT (read-to-clear, saturating)
  //---------------------------------------------------------------------------
  reg [7:0] target_nack_count_q;
  reg       target_nack_clr_q;   // delayed read-to-clear (PRDATA already sampled)

  //---------------------------------------------------------------------------
  // write / side-effect logic
  //---------------------------------------------------------------------------
  always @(posedge pclk_i or negedge presetn_i) begin
    if (!presetn_i) begin
      intr_event_q  <= 15'd0;
      intr_test_q   <= 15'd0;
      intr_enable_q <= 15'd0;
      ctrl_enablehost_o   <= 1'b0;
      ctrl_enabletarget_o <= 1'b0;
      ctrl_llpbk_o        <= 1'b0;
      ctrl_nack_addr_after_timeout_o <= 1'b0;
      ctrl_ack_ctrl_en_o  <= 1'b0;
      ctrl_multi_controller_monitor_en_o <= 1'b0;
      ctrl_tx_stretch_ctrl_en_o <= 1'b0;
      rx_fifo_rready_o  <= 1'b0;
      fmt_fifo_wvalid_o <= 1'b0;
      fmt_fifo_wdata_o  <= 13'd0;
      acq_fifo_rready_o <= 1'b0;
      tx_fifo_wvalid_o  <= 1'b0;
      tx_fifo_wdata_o   <= 8'd0;
      fifo_rxrst_o  <= 1'b0;
      fifo_fmtrst_o <= 1'b0;
      fifo_acqrst_o <= 1'b0;
      fifo_txrst_o  <= 1'b0;
      host_fifo_rx_thresh_o    <= 12'd0;
      host_fifo_fmt_thresh_o   <= 12'd0;
      target_fifo_tx_thresh_o  <= 12'd0;
      target_fifo_acq_thresh_o <= 12'd0;
      ovrd_txovrden_o <= 1'b0;
      ovrd_sclval_o   <= 1'b0;
      ovrd_sdaval_o   <= 1'b0;
      timing_thigh_o   <= 13'd0;
      timing_tlow_o    <= 13'd0;
      timing_t_r_o     <= 10'd0;
      timing_t_f_o     <= 9'd0;
      timing_tsu_sta_o <= 13'd0;
      timing_thd_sta_o <= 13'd0;
      timing_tsu_dat_o <= 9'd0;
      timing_thd_dat_o <= 13'd0;
      timing_tsu_sto_o <= 13'd0;
      timing_t_buf_o   <= 13'd0;
      timeout_ctrl_en_o   <= 1'b0;
      timeout_ctrl_mode_o <= 1'b0;
      timeout_ctrl_val_o  <= 30'd0;
      host_timeout_ctrl_o <= 20'd0;
      target_timeout_en_o  <= 1'b0;
      target_timeout_val_o <= 31'd0;
      host_nack_timeout_en_o  <= 1'b0;
      host_nack_timeout_val_o <= 31'd0;
      target_address0_o <= 7'd0;
      target_mask0_o    <= 7'd0;
      target_address1_o <= 7'd0;
      target_mask1_o    <= 7'd0;
      target_nack_count_q  <= 8'd0;
      target_nack_clr_q    <= 1'b0;
      ack_ctrl_nack_o      <= 1'b0;
      ack_ctrl_nbytes_we_o <= 1'b0;
      ack_ctrl_nbytes_o    <= 9'd0;
      ce_nack_q              <= 1'b0;
      ce_unhandled_nack_to_q <= 1'b0;
      ce_bus_timeout_q       <= 1'b0;
      ce_arb_lost_q          <= 1'b0;
      te_tx_pending_q  <= 1'b0;
      te_bus_timeout_q <= 1'b0;
      te_arb_lost_q    <= 1'b0;
      ext_gc_en_o      <= 1'b0;
      ext_addr10_en_o  <= 1'b0;
      ext_filter_sel_o <= 3'd0;
      ext_dma_tx_en_o  <= 1'b0;
      ext_dma_rx_en_o  <= 1'b0;
      target_id10_o    <= 10'd0;
      bus_recovery_trig_o <= 1'b0;
    end else begin
      // default pulses
      rx_fifo_rready_o  <= 1'b0;
      fmt_fifo_wvalid_o <= 1'b0;
      acq_fifo_rready_o <= 1'b0;
      tx_fifo_wvalid_o  <= 1'b0;
      fifo_rxrst_o  <= 1'b0;
      fifo_fmtrst_o <= 1'b0;
      fifo_acqrst_o <= 1'b0;
      fifo_txrst_o  <= 1'b0;
      ack_ctrl_nack_o      <= 1'b0;
      ack_ctrl_nbytes_we_o <= 1'b0;
      bus_recovery_trig_o  <= 1'b0;

      // hardware event capture
      intr_event_q <= (intr_event_q | intr_event_set) & INTR_EVENT_MASK;
      if (evt_ctrl_nack_i)                  ce_nack_q              <= 1'b1;
      if (evt_ctrl_unhandled_nack_timeout_i) ce_unhandled_nack_to_q <= 1'b1;
      if (evt_ctrl_bus_timeout_i)           ce_bus_timeout_q       <= 1'b1;
      if (evt_ctrl_arb_lost_i)              ce_arb_lost_q          <= 1'b1;
      if (evt_tgt_tx_pending_i)             te_tx_pending_q        <= 1'b1;
      if (evt_tgt_bus_timeout_i)            te_bus_timeout_q       <= 1'b1;
      if (evt_tgt_arb_lost_i)               te_arb_lost_q          <= 1'b1;
      if (target_nack_clr_q)
        target_nack_count_q <= target_nack_inc_i ? 8'd1 : 8'd0;
      else if (target_nack_inc_i && (target_nack_count_q != 8'hFF))
        target_nack_count_q <= target_nack_count_q + 8'd1;
      target_nack_clr_q <= 1'b0;

      //--- register writes ----------------------------------------------------
      if (apb_wr) begin
        case (addr)
          8'h00: begin // INTR_STATE rw1c (event bits); clears test latch too
            intr_event_q <= (intr_event_q | intr_event_set) & ~wdata[14:0] & INTR_EVENT_MASK;
            intr_test_q  <= intr_test_q & ~wdata[14:0];
          end
          8'h04: intr_enable_q <= wdata[14:0];
          8'h08: begin // INTR_TEST (wo)
            intr_event_q <= (intr_event_q | intr_event_set |
                             (wdata[14:0] & INTR_EVENT_MASK)) & INTR_EVENT_MASK;
            intr_test_q  <= intr_test_q | (wdata[14:0] & INTR_STATUS_MASK);
          end
          8'h0C: ; // ALERT_TEST: no alert sender in APB deliverable (stub)
          8'h10: begin
            ctrl_enablehost_o   <= wdata[0];
            ctrl_enabletarget_o <= wdata[1];
            ctrl_llpbk_o        <= wdata[2];
            ctrl_nack_addr_after_timeout_o <= wdata[3];
            ctrl_ack_ctrl_en_o  <= wdata[4];
            ctrl_multi_controller_monitor_en_o <= wdata[5];
            ctrl_tx_stretch_ctrl_en_o <= wdata[6];
          end
          8'h1C: begin // FDATA: push FMT FIFO
            fmt_fifo_wvalid_o <= 1'b1;
            fmt_fifo_wdata_o  <= wdata[12:0];
          end
          8'h20: begin // FIFO_CTRL
            fifo_rxrst_o  <= wdata[0];
            fifo_fmtrst_o <= wdata[1];
            fifo_acqrst_o <= wdata[7];
            fifo_txrst_o  <= wdata[8];
          end
          8'h24: begin
            host_fifo_rx_thresh_o  <= wdata[11:0];
            host_fifo_fmt_thresh_o <= wdata[27:16];
          end
          8'h28: begin
            target_fifo_tx_thresh_o  <= wdata[11:0];
            target_fifo_acq_thresh_o <= wdata[27:16];
          end
          8'h34: begin
            ovrd_txovrden_o <= wdata[0];
            ovrd_sclval_o   <= wdata[1];
            ovrd_sdaval_o   <= wdata[2];
          end
          8'h3C: begin
            timing_thigh_o <= wdata[12:0];
            timing_tlow_o  <= wdata[28:16];
          end
          8'h40: begin
            timing_t_r_o <= wdata[9:0];
            timing_t_f_o <= wdata[24:16];
          end
          8'h44: begin
            timing_tsu_sta_o <= wdata[12:0];
            timing_thd_sta_o <= wdata[28:16];
          end
          8'h48: begin
            timing_tsu_dat_o <= wdata[8:0];
            timing_thd_dat_o <= wdata[28:16];
          end
          8'h4C: begin
            timing_tsu_sto_o <= wdata[12:0];
            timing_t_buf_o   <= wdata[28:16];
          end
          8'h50: begin
            timeout_ctrl_val_o  <= wdata[29:0];
            timeout_ctrl_mode_o <= wdata[30];
            timeout_ctrl_en_o   <= wdata[31];
          end
          8'h54: begin
            target_address0_o <= wdata[6:0];
            target_mask0_o    <= wdata[13:7];
            target_address1_o <= wdata[20:14];
            target_mask1_o    <= wdata[27:21];
          end
          8'h5C: begin // TXDATA: push TX FIFO
            tx_fifo_wvalid_o <= 1'b1;
            tx_fifo_wdata_o  <= wdata[7:0];
          end
          8'h60: host_timeout_ctrl_o <= wdata[19:0];
          8'h64: begin
            target_timeout_val_o <= wdata[30:0];
            target_timeout_en_o  <= wdata[31];
          end
          8'h6C: begin // TARGET_ACK_CTRL
            if (pstrb_i[0] || pstrb_i[1]) begin
              ack_ctrl_nbytes_we_o <= 1'b1;
              ack_ctrl_nbytes_o    <= wdata[8:0];
            end
            if (wdata[31]) ack_ctrl_nack_o <= 1'b1;
          end
          8'h74: begin
            host_nack_timeout_val_o <= wdata[30:0];
            host_nack_timeout_en_o  <= wdata[31];
          end
          8'h78: begin // CONTROLLER_EVENTS rw1c
            if (wdata[0]) ce_nack_q              <= evt_ctrl_nack_i;
            if (wdata[1]) ce_unhandled_nack_to_q <= evt_ctrl_unhandled_nack_timeout_i;
            if (wdata[2]) ce_bus_timeout_q       <= evt_ctrl_bus_timeout_i;
            if (wdata[3]) ce_arb_lost_q          <= evt_ctrl_arb_lost_i;
          end
          8'h7C: begin // TARGET_EVENTS rw1c
            if (wdata[0]) te_tx_pending_q  <= evt_tgt_tx_pending_i;
            if (wdata[1]) te_bus_timeout_q <= evt_tgt_bus_timeout_i;
            if (wdata[2]) te_arb_lost_q    <= evt_tgt_arb_lost_i;
          end
          8'h80: begin // EXT_CTRL
            ext_gc_en_o      <= wdata[0];
            ext_addr10_en_o  <= wdata[1];
            ext_filter_sel_o <= wdata[4:2];
            ext_dma_tx_en_o  <= wdata[5];
            ext_dma_rx_en_o  <= wdata[6];
          end
          8'h84: target_id10_o <= wdata[9:0];
          8'h88: if (wdata[0]) bus_recovery_trig_o <= 1'b1;
          default: ;
        endcase
      end

      //--- read side effects ----------------------------------------------------
      if (apb_rd) begin
        case (addr)
          8'h18: rx_fifo_rready_o  <= 1'b1;   // RDATA pops RX FIFO
          8'h58: acq_fifo_rready_o <= 1'b1;   // ACQDATA pops ACQ FIFO
          8'h68: target_nack_clr_q <= 1'b1;   // read-to-clear (delayed 1 cycle)
          default: ;
        endcase
      end
    end
  end

  //---------------------------------------------------------------------------
  // read mux (combinational; PRDATA valid during the access phase)
  //---------------------------------------------------------------------------
  always @(*) begin
    prdata_o  = 32'd0;
    pslverr_o = 1'b0;
    case (addr)
      8'h00: prdata_o = {17'd0, intr_state};
      8'h04: prdata_o = {17'd0, intr_enable_q};
      8'h08: prdata_o = 32'd0;                       // wo
      8'h0C: prdata_o = 32'd0;                       // wo
      8'h10: prdata_o = {25'd0,
                         ctrl_tx_stretch_ctrl_en_o,
                         ctrl_multi_controller_monitor_en_o,
                         ctrl_ack_ctrl_en_o,
                         ctrl_nack_addr_after_timeout_o,
                         ctrl_llpbk_o,
                         ctrl_enabletarget_o,
                         ctrl_enablehost_o};
      8'h14: prdata_o = {21'd0,
                         status_ack_ctrl_stretch_i,   // 10
                         status_acqempty_i,           // 9
                         status_txempty_i,            // 8
                         status_acqfull_i,            // 7
                         status_txfull_i,             // 6
                         status_rxempty_i,            // 5
                         status_targetidle_i,         // 4
                         status_hostidle_i,           // 3
                         status_fmtempty_i,           // 2
                         status_rxfull_i,             // 1
                         status_fmtfull_i};           // 0
      8'h18: prdata_o = {24'd0, rx_fifo_rdata_i};
      8'h1C: prdata_o = 32'd0;                       // wo
      8'h20: prdata_o = 32'd0;                       // wo
      8'h24: prdata_o = {4'd0, host_fifo_fmt_thresh_o, 4'd0, host_fifo_rx_thresh_o};
      8'h28: prdata_o = {4'd0, target_fifo_acq_thresh_o, 4'd0, target_fifo_tx_thresh_o};
      8'h2C: prdata_o = {4'd0, rx_lvl_i, 4'd0, fmt_lvl_i};
      8'h30: prdata_o = {4'd0, acq_lvl_i, 4'd0, tx_lvl_i};
      8'h34: prdata_o = {29'd0, ovrd_sdaval_o, ovrd_sclval_o, ovrd_txovrden_o};
      8'h38: prdata_o = {val_sda_rx_i, val_scl_rx_i};
      8'h3C: prdata_o = {3'd0, timing_tlow_o, 3'd0, timing_thigh_o};
      8'h40: prdata_o = {7'd0, timing_t_f_o, 6'd0, timing_t_r_o};
      8'h44: prdata_o = {3'd0, timing_thd_sta_o, 3'd0, timing_tsu_sta_o};
      8'h48: prdata_o = {3'd0, timing_thd_dat_o, 7'd0, timing_tsu_dat_o};
      8'h4C: prdata_o = {3'd0, timing_t_buf_o, 3'd0, timing_tsu_sto_o};
      8'h50: prdata_o = {timeout_ctrl_en_o, timeout_ctrl_mode_o, timeout_ctrl_val_o};
      8'h54: prdata_o = {4'd0, target_mask1_o, target_address1_o,
                         target_mask0_o, target_address0_o};
      8'h58: prdata_o = {21'd0, acq_fifo_rdata_i};
      8'h5C: prdata_o = 32'd0;                       // wo
      8'h60: prdata_o = {12'd0, host_timeout_ctrl_o};
      8'h64: prdata_o = {target_timeout_en_o, target_timeout_val_o};
      8'h68: prdata_o = {24'd0, target_nack_count_q};
      8'h6C: prdata_o = {23'd0, ack_ctrl_nbytes_i};
      8'h70: prdata_o = {24'd0, acq_next_data_i};
      8'h74: prdata_o = {host_nack_timeout_en_o, host_nack_timeout_val_o};
      8'h78: prdata_o = {28'd0, ce_arb_lost_q, ce_bus_timeout_q,
                         ce_unhandled_nack_to_q, ce_nack_q};
      8'h7C: prdata_o = {29'd0, te_arb_lost_q, te_bus_timeout_q, te_tx_pending_q};
      8'h80: prdata_o = {25'd0, ext_dma_rx_en_o, ext_dma_tx_en_o,
                         ext_filter_sel_o, ext_addr10_en_o, ext_gc_en_o};
      8'h84: prdata_o = {22'd0, target_id10_o};
      8'h88: prdata_o = {28'd0, scl_stuck_low_i, sda_stuck_low_i,
                         bus_recovery_busy_i, 1'b0};
      8'h8C: prdata_o = IP_VERSION;
      default: begin
        prdata_o  = 32'd0;
        pslverr_o = psel_i & penable_i;   // unmapped offset
      end
    endcase
    // accesses beyond the register window
    if (paddr_i[11:8] != 4'd0) pslverr_o = psel_i & penable_i;
  end

endmodule
