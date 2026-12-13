//-----------------------------------------------------------------------------
// i2c_reg_model.svh -- RAL model for the 36 registers of i2c_reg_top.v.
//
// Sources: rtl/i2c_reg_top.v (fields, bit positions, storage), the user guide
// section 6/7 (names, access, reset) and docs/04_guide_crosscheck.md (measured
// reset values and side effects).  Nothing here is guessed: every field, bit
// position and reset value is traceable to the RTL, and the reset values were
// confirmed in simulation (scripts/precheck/tb_guide_check.v).
//
// Access policies used
//   RW    plain storage
//   RO    hardware-owned, volatile
//   WO    write-only, reads 0 (volatile: the mirror never holds it)
//   W1C   write 1 clears (event latches)
//   RC    read clears (TARGET_NACK_COUNT)
//
// Volatile fields are never compared by the mirror checks.  Registers with a
// bus side effect (RDATA, ACQDATA, FDATA, TXDATA, FIFO_CTRL, BUS_RECOVERY,
// TARGET_ACK_CTRL, INTR_STATE, INTR_TEST, ALERT_TEST, TARGET_NACK_COUNT) are
// listed in i2c_ral_policy and excluded from generic walks.
//
// Backdoor: HDL paths are added only for registers whose storage is a plain
// flop with a name that exists in rtl/i2c_reg_top.v.  scripts/check_
// consistency.py verifies every path string below against the RTL source, so a
// rename in the RTL breaks the check instead of silently breaking the RAL.
//-----------------------------------------------------------------------------
`ifndef I2C_REG_MODEL_SVH
`define I2C_REG_MODEL_SVH

//=============================================================================
// i2c_reg -- one 32-bit register with named fields.
//=============================================================================
class i2c_reg extends uvm_reg;
  `uvm_object_utils(i2c_reg)

  // field name -> HDL path slice, relative to the block HDL root.
  // Used by the backdoor sequence, which checks each path individually.
  string hdl_path_of[string];

  function new(string name = "i2c_reg");
    super.new(name, 32, UVM_NO_COVERAGE);
  endfunction

  function bit has_field(uvm_reg_field q[$], uvm_reg_field f);
    foreach (q[i]) if (q[i] == f) return 1'b1;
    return 1'b0;
  endfunction

  //------------------------------------------------------------------
  // Add one field.  `hdl` is the backdoor path of the storage, relative to
  // the block HDL root ("" = no backdoor, documented in docs/05_ral.md).
  //------------------------------------------------------------------
  function uvm_reg_field add_field_ext(string name,
                                       int unsigned size,
                                       int unsigned lsb,
                                       string access,
                                       bit is_volatile,
                                       uvm_reg_data_t reset_val,
                                       string hdl = "",
                                       bit is_rand = 0);
    uvm_reg_field f;
    uvm_reg_field existing[$];
    f = new(name);
    f.configure(this, size, lsb, access, is_volatile, reset_val, 1, is_rand, 1);
    // uvm_reg_field::configure() registers the field with its parent in some
    // UVM releases and not in others.  Add it only if it is really missing, so
    // this model builds on any 1.2 implementation without double registration.
    existing.delete();
    get_fields(existing);
    if (!has_field(existing, f)) add_field(f);
    if (hdl != "") begin
      // Each field is stored in its own RTL signal.  Register-level HDL path
      // slices map that signal into the matching model bit range; start a new
      // path list for the first slice, then append subsequent field slices.
      this.add_hdl_path_slice(hdl, lsb, size, (hdl_path_of.num() == 0));
      hdl_path_of[name] = hdl;
    end
    return f;
  endfunction

  // HDL path of one field ("" when the register has no verified path).
  function string field_path(string field_name);
    if (hdl_path_of.exists(field_name)) return hdl_path_of[field_name];
    return "";
  endfunction

endclass

//=============================================================================
// i2c_reg_block -- the 36 registers, the default map and the field handles.
//=============================================================================
class i2c_reg_block extends uvm_reg_block;
  `uvm_object_utils(i2c_reg_block)

  //----------------------------------------------------------- register handles
  i2c_reg intr_state, intr_enable, intr_test, alert_test, ctrl, status;
  i2c_reg rdata, fdata, fifo_ctrl, host_fifo_config, target_fifo_config;
  i2c_reg host_fifo_status, target_fifo_status, ovrd, r_val;
  i2c_reg timing0, timing1, timing2, timing3, timing4;
  i2c_reg timeout_ctrl, target_id, acqdata, txdata, host_timeout_ctrl;
  i2c_reg target_timeout_ctrl, target_nack_count, target_ack_ctrl;
  i2c_reg acq_fifo_next_data, host_nack_handler_timeout;
  i2c_reg controller_events, target_events, ext_ctrl, target_id10;
  i2c_reg bus_recovery, ip_version;

  //------------------------------------------------------------ field handles
  // Only the fields that sequences, tests and coverage touch by name.
  uvm_reg_field f_ctrl_enablehost, f_ctrl_enabletarget, f_ctrl_llpbk;
  uvm_reg_field f_ctrl_nack_addr_after_timeout, f_ctrl_ack_ctrl_en;
  uvm_reg_field f_ctrl_multi_controller_monitor_en, f_ctrl_tx_stretch_ctrl_en;
  uvm_reg_field f_status_fmtfull, f_status_rxfull, f_status_fmtempty;
  uvm_reg_field f_status_hostidle, f_status_targetidle, f_status_rxempty;
  uvm_reg_field f_status_txfull, f_status_acqfull, f_status_txempty;
  uvm_reg_field f_status_acqempty, f_status_ack_ctrl_stretch;
  uvm_reg_field f_intr_enable;       // 15 bits
  uvm_reg_field f_intr_test;         // 15 bits
  uvm_reg_field f_fdata_start, f_fdata_stop, f_fdata_readb, f_fdata_rcont;
  uvm_reg_field f_fdata_nakok, f_fdata_fbyte;
  uvm_reg_field f_fifo_ctrl_rxrst, f_fifo_ctrl_fmtrst;
  uvm_reg_field f_fifo_ctrl_acqrst, f_fifo_ctrl_txrst;
  uvm_reg_field f_timing0_thigh, f_timing0_tlow;
  uvm_reg_field f_timing1_t_r, f_timing1_t_f;
  uvm_reg_field f_timing2_tsu_sta, f_timing2_thd_sta;
  uvm_reg_field f_timing3_tsu_dat, f_timing3_thd_dat;
  uvm_reg_field f_timing4_tsu_sto, f_timing4_t_buf;
  uvm_reg_field f_timeout_val, f_timeout_mode, f_timeout_en;
  uvm_reg_field f_target_id_address0, f_target_id_mask0;
  uvm_reg_field f_target_id_address1, f_target_id_mask1;
  uvm_reg_field f_ext_gc_en, f_ext_addr10_en, f_ext_filter_sel;
  uvm_reg_field f_ext_dma_tx_en, f_ext_dma_rx_en;
  uvm_reg_field f_target_id10;
  uvm_reg_field f_ctrl_events_nack, f_ctrl_events_unhandled_timeout;
  uvm_reg_field f_ctrl_events_bus_timeout, f_ctrl_events_arb_lost;
  uvm_reg_field f_tgt_events_tx_pending, f_tgt_events_bus_timeout;
  uvm_reg_field f_tgt_events_arb_lost;
  uvm_reg_field f_target_nack_count, f_acq_next_data, f_acqdata_byte;
  uvm_reg_field f_rdata, f_txdata, f_bus_recovery_trigger;
  uvm_reg_field f_ip_version;

  //----------------------------------------------------------------- bookkeeping
  string        reg_names[$];      // in offset order, for iteration
  bit [7:0]     reg_offsets[string];
  string        hdl_root = "i2c_tb_top.dut";   // DUT instance in top/i2c_tb_top.sv

  function new(string name = "i2c_reg_block");
    super.new(name, UVM_NO_COVERAGE);
  endfunction

  //----------------------------------------------------------------------------
  // Helpers
  //----------------------------------------------------------------------------
  protected function i2c_reg mk_reg(string name, bit [7:0] offset);
    i2c_reg r;
    r = i2c_reg::type_id::create(name);
    if (r == null) `uvm_fatal("RAL", {"cannot create register ", name})
    r.configure(this, null, "");
    default_map.add_reg(r, offset, "RW");
    reg_names.push_back(name);
    reg_offsets[name] = offset;
    return r;
  endfunction

  // Register by name as i2c_reg (null when unknown).
  function i2c_reg get_i2c_reg(string name);
    uvm_reg  r;
    i2c_reg  ir;
    r = get_reg_by_name(name);
    if (r == null) return null;
    if (!$cast(ir, r)) begin
      `uvm_error("RAL", {"register ", name, " is not an i2c_reg"})
      return null;
    end
    return ir;
  endfunction

  // Read the expected reset value of a register out of the model.
  function uvm_reg_data_t expected_reset(string name);
    i2c_reg  r;
    uvm_reg_data_t v;
    r = get_i2c_reg(name);
    if (r == null) return 32'h0;
    v = r.get_reset();
    return v;
  endfunction

  // Absolute HDL path of one field ("" when the register has no path).
  function string full_field_path(string reg_name, string field_name);
    i2c_reg r;
    string  p;
    r = get_i2c_reg(reg_name);
    if (r == null) return "";
    p = r.field_path(field_name);
    if (p == "") return "";
    return {hdl_root, ".", p};
  endfunction

  // Address of a register as the APB bus sees it.
  function bit [11:0] addr_of(string name);
    return {4'h0, reg_offsets[name]};
  endfunction

  //----------------------------------------------------------------------------
  // build(): registers, fields, HDL paths, map, lock.
  //----------------------------------------------------------------------------
  virtual function void build();
    default_map = create_map("default_map", 'h0, 4, UVM_LITTLE_ENDIAN, 1);
    // Backdoor root: the DUT instance in top/i2c_tb_top.sv.
    set_hdl_path_root(hdl_root);

    //================================================================ INTR_STATE
    intr_state = mk_reg("INTR_STATE", R_INTR_STATE);
    //  status sources (live, not clearable)
    void'(intr_state.add_field_ext("fmt_threshold",   1, 0,  "RO",  1, 1'b0));
    void'(intr_state.add_field_ext("rx_threshold",    1, 1,  "RO",  1, 1'b0));
    void'(intr_state.add_field_ext("acq_threshold",   1, 2,  "RO",  1, 1'b0));
    //  event sources (latched, write 1 to clear)
    void'(intr_state.add_field_ext("rx_overflow",     1, 3,  "W1C", 1, 1'b0));
    void'(intr_state.add_field_ext("controller_halt", 1, 4,  "RO",  1, 1'b0));
    void'(intr_state.add_field_ext("scl_interference",1, 5,  "W1C", 1, 1'b0));
    void'(intr_state.add_field_ext("sda_interference",1, 6,  "W1C", 1, 1'b0));
    void'(intr_state.add_field_ext("stretch_timeout", 1, 7,  "W1C", 1, 1'b0));
    void'(intr_state.add_field_ext("sda_unstable",    1, 8,  "W1C", 1, 1'b0));
    void'(intr_state.add_field_ext("cmd_complete",    1, 9,  "W1C", 1, 1'b0));
    void'(intr_state.add_field_ext("tx_stretch",      1, 10, "RO",  1, 1'b0));
    void'(intr_state.add_field_ext("tx_threshold",    1, 11, "RO",  1, 1'b0));
    void'(intr_state.add_field_ext("acq_stretch",     1, 12, "RO",  1, 1'b0));
    void'(intr_state.add_field_ext("unexp_stop",      1, 13, "W1C", 1, 1'b0));
    void'(intr_state.add_field_ext("host_timeout",    1, 14, "W1C", 1, 1'b0));

    //=============================================================== INTR_ENABLE
    intr_enable = mk_reg("INTR_ENABLE", R_INTR_ENABLE);
    f_intr_enable = intr_enable.add_field_ext("enable", 15, 0, "RW", 0, 15'h0,
                                              "u_reg.intr_enable_q", 1);

    //================================================================= INTR_TEST
    intr_test = mk_reg("INTR_TEST", R_INTR_TEST);
    f_intr_test = intr_test.add_field_ext("test", 15, 0, "WO", 1, 15'h0);

    //================================================================ ALERT_TEST
    alert_test = mk_reg("ALERT_TEST", R_ALERT_TEST);
    void'(alert_test.add_field_ext("trigger", 1, 0, "WO", 1, 1'b0));

    //====================================================================== CTRL
    ctrl = mk_reg("CTRL", R_CTRL);
    f_ctrl_enablehost   = ctrl.add_field_ext("enablehost",   1, 0, "RW", 0, 1'b0,
                                             "u_reg.ctrl_enablehost_o", 1);
    f_ctrl_enabletarget = ctrl.add_field_ext("enabletarget", 1, 1, "RW", 0, 1'b0,
                                             "u_reg.ctrl_enabletarget_o", 1);
    f_ctrl_llpbk        = ctrl.add_field_ext("llpbk",        1, 2, "RW", 0, 1'b0,
                                             "u_reg.ctrl_llpbk_o", 1);
    f_ctrl_nack_addr_after_timeout = ctrl.add_field_ext(
        "nack_addr_after_timeout", 1, 3, "RW", 0, 1'b0,
        "u_reg.ctrl_nack_addr_after_timeout_o", 1);
    f_ctrl_ack_ctrl_en  = ctrl.add_field_ext("ack_ctrl_en",  1, 4, "RW", 0, 1'b0,
                                             "u_reg.ctrl_ack_ctrl_en_o", 1);
    f_ctrl_multi_controller_monitor_en = ctrl.add_field_ext(
        "multi_controller_monitor_en", 1, 5, "RW", 0, 1'b0,
        "u_reg.ctrl_multi_controller_monitor_en_o", 1);
    f_ctrl_tx_stretch_ctrl_en = ctrl.add_field_ext(
        "tx_stretch_ctrl_en", 1, 6, "RW", 0, 1'b0,
        "u_reg.ctrl_tx_stretch_ctrl_en_o", 1);

    //==================================================================== STATUS
    status = mk_reg("STATUS", R_STATUS);
    f_status_fmtfull = status.add_field_ext("fmtfull", 1, 0, "RO", 1, 1'b0);
    f_status_rxfull  = status.add_field_ext("rxfull",  1, 1, "RO", 1, 1'b0);
    f_status_fmtempty= status.add_field_ext("fmtempty",1, 2, "RO", 1, 1'b1);
    f_status_hostidle= status.add_field_ext("hostidle",1, 3, "RO", 1, 1'b1);
    f_status_targetidle = status.add_field_ext("targetidle", 1, 4, "RO", 1, 1'b1);
    f_status_rxempty = status.add_field_ext("rxempty", 1, 5, "RO", 1, 1'b1);
    f_status_txfull  = status.add_field_ext("txfull",  1, 6, "RO", 1, 1'b0);
    f_status_acqfull = status.add_field_ext("acqfull", 1, 7, "RO", 1, 1'b0);
    f_status_txempty = status.add_field_ext("txempty", 1, 8, "RO", 1, 1'b1);
    f_status_acqempty= status.add_field_ext("acqempty",1, 9, "RO", 1, 1'b1);
    f_status_ack_ctrl_stretch = status.add_field_ext("ack_ctrl_stretch", 1, 10,
                                                     "RO", 1, 1'b0);

    //===================================================================== RDATA
    //  read pops the RX FIFO; X in hardware before the first push (O6)
    rdata = mk_reg("RDATA", R_RDATA);
    f_rdata = rdata.add_field_ext("data", 8, 0, "RO", 1, 8'h00);

    //===================================================================== FDATA
    fdata = mk_reg("FDATA", R_FDATA);
    f_fdata_nakok = fdata.add_field_ext("nakok", 1, 12, "WO", 1, 1'b0);
    f_fdata_rcont = fdata.add_field_ext("rcont", 1, 11, "WO", 1, 1'b0);
    f_fdata_readb = fdata.add_field_ext("readb", 1, 10, "WO", 1, 1'b0);
    f_fdata_stop  = fdata.add_field_ext("stop",  1,  9, "WO", 1, 1'b0);
    f_fdata_start = fdata.add_field_ext("start", 1,  8, "WO", 1, 1'b0);
    f_fdata_fbyte = fdata.add_field_ext("fbyte", 8,  0, "WO", 1, 8'h00);

    //================================================================= FIFO_CTRL
    fifo_ctrl = mk_reg("FIFO_CTRL", R_FIFO_CTRL);
    f_fifo_ctrl_rxrst  = fifo_ctrl.add_field_ext("rxrst",  1, 0, "WO", 1, 1'b0);
    f_fifo_ctrl_fmtrst = fifo_ctrl.add_field_ext("fmtrst", 1, 1, "WO", 1, 1'b0);
    f_fifo_ctrl_acqrst = fifo_ctrl.add_field_ext("acqrst", 1, 7, "WO", 1, 1'b0);
    f_fifo_ctrl_txrst  = fifo_ctrl.add_field_ext("txrst",  1, 8, "WO", 1, 1'b0);

    //========================================================== HOST_FIFO_CONFIG
    host_fifo_config = mk_reg("HOST_FIFO_CONFIG", R_HOST_FIFO_CONFIG);
    void'(host_fifo_config.add_field_ext("rx_thresh",  12, 0,  "RW", 0, 12'h0,
                                   "u_reg.host_fifo_rx_thresh_o", 1));
    void'(host_fifo_config.add_field_ext("fmt_thresh", 12, 16, "RW", 0, 12'h0,
                                   "u_reg.host_fifo_fmt_thresh_o", 1));

    //======================================================== TARGET_FIFO_CONFIG
    target_fifo_config = mk_reg("TARGET_FIFO_CONFIG", R_TARGET_FIFO_CONFIG);
    void'(target_fifo_config.add_field_ext("tx_thresh",  12, 0,  "RW", 0, 12'h0,
                                     "u_reg.target_fifo_tx_thresh_o", 1));
    void'(target_fifo_config.add_field_ext("acq_thresh", 12, 16, "RW", 0, 12'h0,
                                     "u_reg.target_fifo_acq_thresh_o", 1));

    //======================================================== HOST_FIFO_STATUS
    host_fifo_status = mk_reg("HOST_FIFO_STATUS", R_HOST_FIFO_STATUS);
    void'(host_fifo_status.add_field_ext("fmt_lvl", 12, 0,  "RO", 1, 12'h0));
    void'(host_fifo_status.add_field_ext("rx_lvl",  12, 16, "RO", 1, 12'h0));

    //====================================================== TARGET_FIFO_STATUS
    target_fifo_status = mk_reg("TARGET_FIFO_STATUS", R_TARGET_FIFO_STATUS);
    void'(target_fifo_status.add_field_ext("tx_lvl",  12, 0,  "RO", 1, 12'h0));
    void'(target_fifo_status.add_field_ext("acq_lvl", 12, 16, "RO", 1, 12'h0));

    //====================================================================== OVRD
    ovrd = mk_reg("OVRD", R_OVRD);
    void'(ovrd.add_field_ext("txovrden", 1, 0, "RW", 0, 1'b0, "u_reg.ovrd_txovrden_o", 1));
    void'(ovrd.add_field_ext("sclval",   1, 1, "RW", 0, 1'b0, "u_reg.ovrd_sclval_o",   1));
    void'(ovrd.add_field_ext("sdaval",   1, 2, "RW", 0, 1'b0, "u_reg.ovrd_sdaval_o",   1));

    //======================================================================= VAL
    //  16-deep oversampled pin history, resets to all ones
    r_val = mk_reg("VAL", R_VAL);
    void'(r_val.add_field_ext("scl_rx", 16, 0,  "RO", 1, 16'hFFFF));
    void'(r_val.add_field_ext("sda_rx", 16, 16, "RO", 1, 16'hFFFF));

    //=================================================================== TIMING0
    timing0 = mk_reg("TIMING0", R_TIMING0);
    f_timing0_thigh = timing0.add_field_ext("thigh", 13, 0,  "RW", 0, 13'h0,
                                            "u_reg.timing_thigh_o", 1);
    f_timing0_tlow  = timing0.add_field_ext("tlow",  13, 16, "RW", 0, 13'h0,
                                            "u_reg.timing_tlow_o", 1);

    //=================================================================== TIMING1
    timing1 = mk_reg("TIMING1", R_TIMING1);
    f_timing1_t_r = timing1.add_field_ext("t_r", 10, 0,  "RW", 0, 10'h0,
                                          "u_reg.timing_t_r_o", 1);
    f_timing1_t_f = timing1.add_field_ext("t_f",  9, 16, "RW", 0, 9'h0,
                                          "u_reg.timing_t_f_o", 1);

    //=================================================================== TIMING2
    timing2 = mk_reg("TIMING2", R_TIMING2);
    f_timing2_tsu_sta = timing2.add_field_ext("tsu_sta", 13, 0,  "RW", 0, 13'h0,
                                              "u_reg.timing_tsu_sta_o", 1);
    f_timing2_thd_sta = timing2.add_field_ext("thd_sta", 13, 16, "RW", 0, 13'h0,
                                              "u_reg.timing_thd_sta_o", 1);

    //=================================================================== TIMING3
    timing3 = mk_reg("TIMING3", R_TIMING3);
    f_timing3_tsu_dat = timing3.add_field_ext("tsu_dat", 9,  0,  "RW", 0, 9'h0,
                                              "u_reg.timing_tsu_dat_o", 1);
    f_timing3_thd_dat = timing3.add_field_ext("thd_dat", 13, 16, "RW", 0, 13'h0,
                                              "u_reg.timing_thd_dat_o", 1);

    //=================================================================== TIMING4
    timing4 = mk_reg("TIMING4", R_TIMING4);
    f_timing4_tsu_sto = timing4.add_field_ext("tsu_sto", 13, 0,  "RW", 0, 13'h0,
                                              "u_reg.timing_tsu_sto_o", 1);
    f_timing4_t_buf   = timing4.add_field_ext("t_buf",   13, 16, "RW", 0, 13'h0,
                                              "u_reg.timing_t_buf_o", 1);

    //============================================================== TIMEOUT_CTRL
    timeout_ctrl = mk_reg("TIMEOUT_CTRL", R_TIMEOUT_CTRL);
    f_timeout_val  = timeout_ctrl.add_field_ext("val",  30, 0,  "RW", 0, 30'h0,
                                                "u_reg.timeout_ctrl_val_o", 1);
    f_timeout_mode = timeout_ctrl.add_field_ext("mode", 1,  30, "RW", 0, 1'b0,
                                                "u_reg.timeout_ctrl_mode_o", 1);
    f_timeout_en   = timeout_ctrl.add_field_ext("en",   1,  31, "RW", 0, 1'b0,
                                                "u_reg.timeout_ctrl_en_o", 1);

    //================================================================== TARGET_ID
    target_id = mk_reg("TARGET_ID", R_TARGET_ID);
    f_target_id_address0 = target_id.add_field_ext("address0", 7, 0,  "RW", 0, 7'h0,
                                                   "u_reg.target_address0_o", 1);
    f_target_id_mask0    = target_id.add_field_ext("mask0",    7, 7,  "RW", 0, 7'h0,
                                                   "u_reg.target_mask0_o", 1);
    f_target_id_address1 = target_id.add_field_ext("address1", 7, 14, "RW", 0, 7'h0,
                                                   "u_reg.target_address1_o", 1);
    f_target_id_mask1    = target_id.add_field_ext("mask1",    7, 21, "RW", 0, 7'h0,
                                                   "u_reg.target_mask1_o", 1);

    //==================================================================== ACQDATA
    acqdata = mk_reg("ACQDATA", R_ACQDATA);
    f_acqdata_byte = acqdata.add_field_ext("abyte",  8, 0, "RO", 1, 8'h00);
    void'(acqdata.add_field_ext("signal", 3, 8, "RO", 1, 3'h0));

    //==================================================================== TXDATA
    txdata = mk_reg("TXDATA", R_TXDATA);
    f_txdata = txdata.add_field_ext("data", 8, 0, "WO", 1, 8'h00);

    //=========================================================== HOST_TIMEOUT_CTRL
    host_timeout_ctrl = mk_reg("HOST_TIMEOUT_CTRL", R_HOST_TIMEOUT_CTRL);
    void'(host_timeout_ctrl.add_field_ext("val", 20, 0, "RW", 0, 20'h0,
                                    "u_reg.host_timeout_ctrl_o", 1));

    //========================================================= TARGET_TIMEOUT_CTRL
    target_timeout_ctrl = mk_reg("TARGET_TIMEOUT_CTRL", R_TARGET_TIMEOUT_CTRL);
    void'(target_timeout_ctrl.add_field_ext("val", 31, 0,  "RW", 0, 31'h0,
                                      "u_reg.target_timeout_val_o", 1));
    void'(target_timeout_ctrl.add_field_ext("en",  1,  31, "RW", 0, 1'b0,
                                      "u_reg.target_timeout_en_o", 1));

    //=========================================================== TARGET_NACK_COUNT
    target_nack_count = mk_reg("TARGET_NACK_COUNT", R_TARGET_NACK_COUNT);
    f_target_nack_count = target_nack_count.add_field_ext(
        "count", 8, 0, "RC", 1, 8'h00, "u_reg.target_nack_count_q");

    //============================================================= TARGET_ACK_CTRL
    target_ack_ctrl = mk_reg("TARGET_ACK_CTRL", R_TARGET_ACK_CTRL);
    //  readback is the live counter in the target, not a CSR -> volatile RW
    void'(target_ack_ctrl.add_field_ext("nbytes", 9, 0, "RW", 1, 9'h0,
                                  "u_reg.ack_ctrl_nbytes_o"));
    void'(target_ack_ctrl.add_field_ext("nack", 1, 31, "WO", 1, 1'b0));

    //========================================================= ACQ_FIFO_NEXT_DATA
    acq_fifo_next_data = mk_reg("ACQ_FIFO_NEXT_DATA", R_ACQ_FIFO_NEXT_DATA);
    f_acq_next_data = acq_fifo_next_data.add_field_ext("data", 8, 0, "RO", 1, 8'h00);

    //===================================================== HOST_NACK_HANDLER_TIMEOUT
    host_nack_handler_timeout = mk_reg("HOST_NACK_HANDLER_TIMEOUT",
                                       R_HOST_NACK_HANDLER_TMO);
    void'(host_nack_handler_timeout.add_field_ext("val", 31, 0,  "RW", 0, 31'h0,
                                            "u_reg.host_nack_timeout_val_o", 1));
    void'(host_nack_handler_timeout.add_field_ext("en",  1,  31, "RW", 0, 1'b0,
                                            "u_reg.host_nack_timeout_en_o", 1));

    //========================================================== CONTROLLER_EVENTS
    controller_events = mk_reg("CONTROLLER_EVENTS", R_CONTROLLER_EVENTS);
    f_ctrl_events_nack = controller_events.add_field_ext("nack", 1, 0, "W1C", 1, 1'b0);
    f_ctrl_events_unhandled_timeout = controller_events.add_field_ext(
        "unhandled_nack_timeout", 1, 1, "W1C", 1, 1'b0);
    f_ctrl_events_bus_timeout = controller_events.add_field_ext(
        "bus_timeout", 1, 2, "W1C", 1, 1'b0);
    f_ctrl_events_arb_lost = controller_events.add_field_ext(
        "arbitration_lost", 1, 3, "W1C", 1, 1'b0);

    //============================================================== TARGET_EVENTS
    target_events = mk_reg("TARGET_EVENTS", R_TARGET_EVENTS);
    f_tgt_events_tx_pending = target_events.add_field_ext("tx_pending", 1, 0,
                                                          "W1C", 1, 1'b0);
    f_tgt_events_bus_timeout = target_events.add_field_ext("bus_timeout", 1, 1,
                                                           "W1C", 1, 1'b0);
    f_tgt_events_arb_lost = target_events.add_field_ext("arbitration_lost", 1, 2,
                                                        "W1C", 1, 1'b0);

    //================================================================== EXT_CTRL
    ext_ctrl = mk_reg("EXT_CTRL", R_EXT_CTRL);
    f_ext_gc_en     = ext_ctrl.add_field_ext("gc_en",      1, 0, "RW", 0, 1'b0,
                                             "u_reg.ext_gc_en_o", 1);
    f_ext_addr10_en = ext_ctrl.add_field_ext("addr10_en",  1, 1, "RW", 0, 1'b0,
                                             "u_reg.ext_addr10_en_o", 1);
    f_ext_filter_sel= ext_ctrl.add_field_ext("filter_sel", 3, 2, "RW", 0, 3'h0,
                                             "u_reg.ext_filter_sel_o", 1);
    f_ext_dma_tx_en = ext_ctrl.add_field_ext("dma_tx_en",  1, 5, "RW", 0, 1'b0,
                                             "u_reg.ext_dma_tx_en_o", 1);
    f_ext_dma_rx_en = ext_ctrl.add_field_ext("dma_rx_en",  1, 6, "RW", 0, 1'b0,
                                             "u_reg.ext_dma_rx_en_o", 1);

    //=============================================================== TARGET_ID10
    target_id10 = mk_reg("TARGET_ID10", R_TARGET_ID10);
    f_target_id10 = target_id10.add_field_ext("address", 10, 0, "RW", 0, 10'h0,
                                              "u_reg.target_id10_o", 1);

    //============================================================== BUS_RECOVERY
    bus_recovery = mk_reg("BUS_RECOVERY", R_BUS_RECOVERY);
    f_bus_recovery_trigger = bus_recovery.add_field_ext("trigger", 1, 0, "WO", 1, 1'b0);
    void'(bus_recovery.add_field_ext("busy",          1, 1, "RO", 1, 1'b0));
    void'(bus_recovery.add_field_ext("sda_stuck_low", 1, 2, "RO", 1, 1'b0));
    void'(bus_recovery.add_field_ext("scl_stuck_low", 1, 3, "RO", 1, 1'b0));

    //=============================================================== IP_VERSION
    ip_version = mk_reg("IP_VERSION", R_IP_VERSION);
    f_ip_version = ip_version.add_field_ext("version", 32, 0, "RO", 0,
                                            32'h4932_4301);

    //------------------------------------------------------------------ finalise
    lock_model();
    `uvm_info("RAL", $sformatf("i2c_reg_block built: %0d registers, map 0x000-0x%03h",
              reg_names.size(), 8'h8C), UVM_LOW)
  endfunction

  //----------------------------------------------------------------------------
  // Mirror maintenance helpers used by the sequences.
  //----------------------------------------------------------------------------
  // Reset every mirror to its reset value (no bus traffic).
  function void reset_mirrors();
    string n;
    foreach (reg_names[i]) begin
      n = reg_names[i];
      get_i2c_reg(n).reset("HARD");
    end
  endfunction

  // Total number of modelled fields (sanity/coverage of the model itself).
  function int unsigned count_fields();
    int unsigned n = 0;
    uvm_reg_field f[$];
    string name;
    foreach (reg_names[i]) begin
      name = reg_names[i];
      f.delete();
      get_i2c_reg(name).get_fields(f);
      n += f.size();
    end
    return n;
  endfunction

endclass

`endif // I2C_REG_MODEL_SVH
