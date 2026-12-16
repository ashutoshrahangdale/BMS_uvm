//-----------------------------------------------------------------------------
// i2c_base_test.svh -- base class for every test.
//
// A derived test overrides up to four things and nothing else:
//
//   dut_mode()        which topology the environment builds (before build_phase)
//   configure_cfg()   tweak the environment/agent configuration
//   configure_dut()   register setup that must happen before any traffic
//   run_scenario()    the actual stimulus
//
// run_phase does the same four things in the same order for every test:
//   reset -> settle -> configure_dut -> run_scenario -> drain
//
// The drain at the end matters: it gives the DUT time to finish whatever the
// scenario started, so the scoreboard's "predicted but never seen" check fires
// only for real mismatches, not for a test that ended one clock too early.
//-----------------------------------------------------------------------------
`ifndef I2C_BASE_TEST_SVH
`define I2C_BASE_TEST_SVH

class i2c_base_test extends uvm_test;
  `uvm_component_utils(i2c_base_test)

  i2c_env               env;
  i2c_env_cfg           cfg;
  i2c_virtual_sequencer vsqr;

  // interfaces the test itself needs (reset control and a clock)
  virtual apb_if       apb_vif;
  virtual i2c_if       i2c_vif;
  virtual i2c_reset_if rst_vif;
  virtual i2c_ctrl_if  ctl_vif;      // interrupt / DMA pins (optional)

  int unsigned reset_cycles = 8;
  int unsigned settle_cycles = 20;
  int unsigned drain_cycles  = 500;

  function new(string name = "i2c_base_test", uvm_component parent = null);
    super.new(name, parent);
  endfunction

  //=========================================================== test hooks
  virtual function i2c_test_mode_e dut_mode();
    return MODE_LOOPBACK;
  endfunction

  virtual function void configure_cfg();
    // nothing by default
  endfunction

  virtual task configure_dut();
    // nothing by default
  endtask

  virtual task run_scenario();
    `uvm_info("TEST", "no scenario in the base test", UVM_LOW)
  endtask

  //=========================================================== build
  function void build_phase(uvm_phase phase);
    realtime period_ns;
    super.build_phase(phase);

    //---- interfaces published by the top
    if (!uvm_config_db#(virtual apb_if)::get(this, "", "apb_vif", apb_vif))
      `uvm_fatal("TEST", "apb_vif not set by top/i2c_tb_top.sv")
    if (!uvm_config_db#(virtual i2c_if)::get(this, "", "i2c_vif", i2c_vif))
      `uvm_fatal("TEST", "i2c_vif not set by top/i2c_tb_top.sv")
    if (!uvm_config_db#(virtual i2c_reset_if)::get(this, "", "rst_vif", rst_vif))
      `uvm_fatal("TEST", "rst_vif not set by top/i2c_tb_top.sv")
    if (!uvm_config_db#(virtual i2c_ctrl_if)::get(this, "", "ctl_vif", ctl_vif))
      `uvm_info("TEST", "ctl_vif not available: interrupt pins are not sampled", UVM_MEDIUM)

    //---- configuration, then the environment
    cfg = i2c_env_cfg::type_id::create("cfg");
    cfg.configure_for_mode(dut_mode());
    // Derived tests customize nested agent settings in configure_cfg(); those
    // handles must exist before the hook runs, not later in env.build_phase.
    if (cfg.ctrl_cfg == null) cfg.ctrl_cfg = i2c_ctrl_cfg::type_id::create("ctrl_cfg");
    if (cfg.tgt_cfg  == null) cfg.tgt_cfg  = i2c_tgt_cfg ::type_id::create("tgt_cfg");
    if (!uvm_config_db#(realtime)::get(this, "", "clk_period_ns", period_ns))
      period_ns = 10.0;
    cfg.pclk_period = period_ns * 1ns;
    configure_cfg();
    uvm_config_db#(i2c_env_cfg)::set(this, "*", "cfg", cfg);

    env  = i2c_env::type_id::create("env", this);
    vsqr = i2c_virtual_sequencer::type_id::create("vsqr", this);

    `uvm_info("TEST", $sformatf("%s: topology %s, pclk %0.1f ns",
              get_type_name(), cfg.mode_name(), period_ns), UVM_LOW)
  endfunction

  //=========================================================== connect
  // The virtual sequencer gets its handles here and not in its own
  // build_phase: the agents create their sequencers after the vsqr is built.
  function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    if (vsqr == null) `uvm_fatal("TEST", "virtual sequencer was not created")
    vsqr.bind_handles(env.apb_sqr, env.ctrl_sqr, env.tgt_sqr, env.ral, cfg, env.sb, env.cov, apb_vif);
    if (env.apb_sqr  == null) `uvm_fatal("TEST", "the APB sequencer was not created")
    if (env.ral      == null) `uvm_info("TEST", "running without the register model (cfg.has_ral=0)",
                                        UVM_MEDIUM)
  endfunction

  //=========================================================== run
  task run_phase(uvm_phase phase);
    phase.raise_objection(this, "i2c_base_test scenario running");

    // 1. reset (the top asserts presetn from time 0 and waits for us to release)
    rst_vif.apply_reset(reset_cycles);
    repeat (settle_cycles) @(posedge apb_vif.pclk);

    // 2. register setup, then the scenario
    configure_dut();
    run_scenario();

    // 3. drain: let the DUT finish and the scoreboard resolve its predictions
    repeat (drain_cycles) @(posedge apb_vif.pclk);
    sample_passed_scenario_features();

    phase.drop_objection(this, "i2c_base_test scenario complete");
  endtask

  // Feature bins are sampled only after the corresponding directed scenario
  // completed without UVM errors. Each mapped test contains an explicit DUT
  // observation/check for the feature; unsupported or untested bins remain
  // uncovered rather than being inferred from sequence intent.
  function void sample_passed_scenario_features();
    uvm_report_server svr;
    string test_name;
    if (env == null || env.cov == null) return;
    svr = uvm_report_server::get_server();
    if (svr.get_severity_count(UVM_ERROR) != 0 ||
        svr.get_severity_count(UVM_FATAL) != 0) return;

    test_name = get_type_name();
    case (test_name)
      "i2c_filter_test": begin
        env.cov.sample_feature("FILTER_2");
        env.cov.sample_feature("FILTER_4");
        env.cov.sample_feature("FILTER_8");
        env.cov.sample_feature("FILTER_16");
      end
      "i2c_recovery_test":       env.cov.sample_feature("RECOVERY");
      "i2c_host_timeout_test":   env.cov.sample_feature("HOST_TIMEOUT");
      "i2c_tgt_timeout_test":    env.cov.sample_feature("TGT_TIMEOUT");
      "i2c_ack_ctrl_test":       env.cov.sample_feature("ACK_CTRL");
      "i2c_tx_stretch_ctrl_test": env.cov.sample_feature("TX_STRETCH");
      "i2c_ovrd_llpbk_test": begin
        env.cov.sample_feature("OVRD");
        env.cov.sample_feature("LLPBK");
      end
      "i2c_gc_10bit_test": begin
        env.cov.sample_feature("GC");
        env.cov.sample_feature("ID10");
      end
      default: ; // no feature mapping; its dedicated coverage stays open
    endcase

    // These scenarios explicitly check the corresponding condition. Sample
    // only after the scenario has completed without UVM errors/fatals.
    case (test_name)
      "i2c_apb_strobe_test": env.cov.sample_error("PSTRB");
      "i2c_apb_err_test":     env.cov.sample_error("ALIAS");
      "i2c_rx_overflow_test": env.cov.sample_error("FIFO_FULL");
      "i2c_tgt_timeout_test":  env.cov.sample_error("STRETCH_TO");
      default: ; // unobserved error classes remain uncovered
    endcase
  endfunction

  //=========================================================== helpers
  task automatic wait_clocks(int unsigned n);
    repeat (n) @(posedge apb_vif.pclk);
  endtask

  // Raw APB access (bypasses the RAL on purpose: the error/strobe tests need
  // addresses and strobes the register model refuses to generate).
  task automatic apb_write_raw(bit [11:0] a, bit [31:0] d, bit [3:0] strb = 4'hF);
    apb_write_seq s;
    s = apb_write_seq::type_id::create("raw_wr");
    s.addr = a; s.data = d; s.strb = strb; s.idle = 0;
    s.start(env.apb_sqr);
  endtask

  task automatic apb_read_raw(bit [11:0] a, output bit [31:0] d, output bit slverr);
    apb_read_seq s;
    s = apb_read_seq::type_id::create("raw_rd");
    s.addr = a; s.idle = 0;
    s.start(env.apb_sqr);
    d = s.rdata;
    slverr = s.slverr;
  endtask

  task automatic dut_pop_rx(output bit [7:0] d);
    uvm_reg_data_t v;
    dut_read("RDATA", v);
    d = v[7:0];
  endtask

  // Push one FMT command without a virtual sequence (used by the tests that
  // only need one command to provoke a condition).
  task automatic push_fmt_cmd(fmt_entry_s e);
    dut_write("FDATA", {19'd0, fmt_to_bits(e)});
  endtask

  // Start a virtual sequence on the virtual sequencer and wait for it.
  task automatic run_vseq(i2c_base_vseq v);
    v.start(vsqr);
  endtask

  // A register write/read for configure_dut() before the scenarios exist.
  task automatic dut_write(string reg_name, uvm_reg_data_t v);
    i2c_ral_wr_seq s;
    if (env == null || env.ral == null) `uvm_fatal("TEST", "no register model")
    s = i2c_ral_wr_seq::type_id::create("cfg_wr");
    s.set_ral(env.ral);
    s.reg_name = reg_name;
    s.value    = v;
    s.start(env.apb_sqr);
  endtask

  task automatic dut_read(string reg_name, output uvm_reg_data_t v);
    i2c_ral_rd_seq s;
    if (env == null || env.ral == null) `uvm_fatal("TEST", "no register model")
    s = i2c_ral_rd_seq::type_id::create("cfg_rd");
    s.set_ral(env.ral);
    s.reg_name = reg_name;
    s.start(env.apb_sqr);
    v = s.value;
  endtask

  // Wait for a live register bit while another sequence is driving the bus.
  task automatic wait_reg_bit(string reg_name, int unsigned bit_idx,
                              int unsigned max_polls, output bit found);
    uvm_reg_data_t v;
    found = 1'b0;
    for (int unsigned i = 0; i < max_polls; i++) begin
      dut_read(reg_name, v);
      if (v[bit_idx] === 1'b1) begin
        found = 1'b1;
        return;
      end
      wait_clocks(1);
    end
  endtask

  //=========================================================== report
  function void report_phase(uvm_phase phase);
    uvm_report_server svr;
    int unsigned n_err, n_fatal;
    super.report_phase(phase);
    svr     = uvm_report_server::get_server();
    n_err   = svr.get_severity_count(UVM_ERROR);
    n_fatal = svr.get_severity_count(UVM_FATAL);

    `uvm_info("TEST", "--------------------------------------------------", UVM_LOW)
    if (n_err == 0 && n_fatal == 0)
      `uvm_info("TEST", $sformatf("*** %s : PASS (0 UVM_ERROR, 0 UVM_FATAL) ***",
                get_type_name()), UVM_LOW)
    else
      `uvm_info("TEST", $sformatf("*** %s : FAIL (%0d UVM_ERROR, %0d UVM_FATAL) ***",
                get_type_name(), n_err, n_fatal), UVM_LOW)
    if (env != null && env.sb != null && env.sb.errors != 0)
      `uvm_info("TEST", $sformatf("scoreboard reported %0d mismatch(es)", env.sb.errors), UVM_LOW)
    `uvm_info("TEST", $sformatf("seed: +ntb_random_seed / -sv_seed; topology: %s",
              cfg == null ? "?" : cfg.mode_name()), UVM_LOW)
    `uvm_info("TEST", "--------------------------------------------------", UVM_LOW)
  endfunction

endclass

`endif // I2C_BASE_TEST_SVH
