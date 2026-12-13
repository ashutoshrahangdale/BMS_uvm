//-----------------------------------------------------------------------------
// i2c_env.svh -- the environment: agents, monitors, RAL, scoreboard, coverage.
//
// Build order follows the dependency order, connect order follows the data
// flow.  Three things here are decisions rather than plumbing:
//
//  1. The register model is built by the ENV, not by the test, and the
//     predictor is bound to the APB monitor here.  A test that wants the RAL
//     only has to set cfg.has_ral = 1 and use `env.ral`.
//  2. `set_auto_predict(0)` is called before any register access.  Auto
//     prediction updates the mirror inside the sequence that issued the
//     access, which is wrong for every access the bus monitor sees from a
//     *different* sequencer (the raw APB items used by the PSTRB/alias tests)
//     and for read-to-clear registers.  The explicit predictor sees the same
//     transactions and is the only writer of the mirror.
//  3. The scoreboard is always built when cfg.has_scoreboard is set, and its
//     three stages are independent: an APB-only test (no I2C agents) still gets
//     stage 1 and stage 3, and reports the other stages as zero rather than
//     silently passing.
//-----------------------------------------------------------------------------
`ifndef I2C_ENV_SVH
`define I2C_ENV_SVH

class i2c_env extends uvm_env;
  `uvm_component_utils(i2c_env)

  //------------------------------------------------------------ configuration
  i2c_env_cfg cfg;

  //------------------------------------------------------ virtual interfaces
  virtual apb_if        apb_vif;
  virtual i2c_if        i2c_vif;
  virtual i2c_probe_if  probe_vif;

  //------------------------------------------------------------- components
  apb_agent            apb_h;
  i2c_controller_agent ctrl_h;
  i2c_target_agent     tgt_h;
  i2c_bus_monitor      bus_mon;
  i2c_probe_monitor    probe_mon;

  //--------------------------------------------------------------- register
  i2c_reg_block     ral;
  i2c_reg_adapter   adapter;
  i2c_reg_predictor predictor;

  //----------------------------------------------------------------- checking
  i2c_scoreboard sb;
  i2c_coverage   cov;

  //------------------------------------------ sequencer handles for vseqs
  apb_sequencer      apb_sqr;
  i2c_sequencer_xfer ctrl_sqr;
  i2c_sequencer_tgt  tgt_sqr;

  function new(string name = "i2c_env", uvm_component parent = null);
    super.new(name, parent);
  endfunction

  //================================================================= build
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);

    //------------------------------------------------------ configuration
    if (!uvm_config_db#(i2c_env_cfg)::get(this, "", "cfg", cfg)) begin
      cfg = i2c_env_cfg::type_id::create("cfg");
      cfg.configure_for_mode(MODE_LOOPBACK);
      uvm_config_db#(i2c_env_cfg)::set(this, "*", "cfg", cfg);
      `uvm_info("ENV", "no i2c_env_cfg supplied -- defaulting to MODE_LOOPBACK", UVM_LOW)
    end
    if (cfg.ctrl_cfg == null) cfg.ctrl_cfg = i2c_ctrl_cfg::type_id::create("ctrl_cfg");
    if (cfg.tgt_cfg  == null) cfg.tgt_cfg  = i2c_tgt_cfg ::type_id::create("tgt_cfg");

    // the cfg object is needed by the scoreboard and by every test component
    uvm_config_db#(i2c_env_cfg)::set(this, "*", "cfg", cfg);

    //--------------------------------------------------- interface plumbing
    // The top publishes apb_vif / i2c_vif / probe_vif (top/i2c_tb_top.sv) while
    // every agent reads the key "vif" at its own instance path.  This is the one
    // place that translates between the two, and a missing interface is fatal
    // here instead of 40 lines deep inside an agent's build_phase.
    if (!uvm_config_db#(virtual apb_if)::get(this, "", "apb_vif", apb_vif))
      `uvm_fatal("ENV", "apb_vif was not set by the top/test -- nothing can drive the DUT")

    if (cfg.has_ctrl_agent || cfg.has_tgt_agent || cfg.has_bus_monitor) begin
      if (!uvm_config_db#(virtual i2c_if)::get(this, "", "i2c_vif", i2c_vif))
        `uvm_fatal("ENV", "i2c_vif was not set by the top/test -- the I2C side is invisible")
    end
    if (cfg.has_probe_monitor) begin
      if (!uvm_config_db#(virtual i2c_probe_if)::get(this, "", "probe_vif", probe_vif))
        `uvm_fatal("ENV", "probe_vif was not set by the top/test -- set has_probe_monitor=0 to run without it")
    end

    //---------------------------------------------------------- APB master
    apb_h = apb_agent::type_id::create("apb_h", this);
    uvm_config_db#(virtual apb_if)::set(this, "apb_h", "vif", apb_vif);
    uvm_config_db#(uvm_active_passive_enum)::set(this, "apb_h", "is_active", UVM_ACTIVE);

    //----------------------------------------------------- external I2C end
    if (cfg.has_ctrl_agent) begin
      ctrl_h = i2c_controller_agent::type_id::create("ctrl_h", this);
      uvm_config_db#(uvm_active_passive_enum)::set(this, "ctrl_h", "is_active", UVM_ACTIVE);
      uvm_config_db#(i2c_ctrl_cfg)::set(this, "ctrl_h", "cfg", cfg.ctrl_cfg);
      uvm_config_db#(virtual i2c_if)::set(this, "ctrl_h", "vif", i2c_vif);
    end
    if (cfg.has_tgt_agent) begin
      tgt_h = i2c_target_agent::type_id::create("tgt_h", this);
      uvm_config_db#(uvm_active_passive_enum)::set(this, "tgt_h", "is_active", UVM_ACTIVE);
      uvm_config_db#(i2c_tgt_cfg)::set(this, "tgt_h", "cfg", cfg.tgt_cfg);
      uvm_config_db#(virtual i2c_if)::set(this, "tgt_h", "vif", i2c_vif);
    end

    //-------------------------------------------------- passive observers
    if (cfg.has_bus_monitor) begin
      bus_mon = i2c_bus_monitor::type_id::create("bus_mon", this);
      uvm_config_db#(virtual i2c_if)::set(this, "bus_mon", "vif", i2c_vif);
    end
    if (cfg.has_probe_monitor) begin
      probe_mon = i2c_probe_monitor::type_id::create("probe_mon", this);
      uvm_config_db#(virtual i2c_probe_if)::set(this, "probe_mon", "vif", probe_vif);
      uvm_config_db#(bit)::set(this, "probe_mon", "enabled", cfg.has_probe_monitor);
    end

    //------------------------------------------------------ register layer
    if (cfg.has_ral) begin
      ral = i2c_reg_block::type_id::create("ral", this);
      ral.build();
      adapter = i2c_reg_adapter::type_id::create("adapter");
      predictor = i2c_reg_predictor::type_id::create("predictor", this);
      predictor.bind_to(ral, adapter);
    end

    //----------------------------------------------------- checking layers
    if (cfg.has_scoreboard) begin
      sb = i2c_scoreboard::type_id::create("sb", this);
      uvm_config_db#(time)::set(this, "sb", "pclk_period", cfg.pclk_period);
      // The scoreboard observes asynchronous reset so its independent models
      // follow the same reset that clears the DUT register/FIFO state.
      uvm_config_db#(virtual apb_if)::set(this, "sb", "apb_vif", apb_vif);
    end
    if (cfg.has_coverage)
      cov = i2c_coverage::type_id::create("cov", this);
  endfunction

  //=============================================================== connect
  function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);

    //------------------------------------------------- sequencer handles
    if (apb_h != null && apb_h.is_active_e == UVM_ACTIVE) begin
      apb_sqr = apb_h.sqr;
      uvm_config_db#(apb_sequencer)::set(this, "*", "apb_sqr", apb_sqr);
    end
    if (ctrl_h != null && ctrl_h.is_active_e == UVM_ACTIVE) begin
      ctrl_sqr = ctrl_h.sqr;
      uvm_config_db#(i2c_sequencer_xfer)::set(this, "*", "ctrl_sqr", ctrl_sqr);
    end
    if (tgt_h != null && tgt_h.is_active_e == UVM_ACTIVE) begin
      tgt_sqr = tgt_h.sqr;
      uvm_config_db#(i2c_sequencer_tgt)::set(this, "*", "tgt_sqr", tgt_sqr);
    end

    //----------------------------------------------------- RAL predictor
    if (cfg.has_ral) begin
      // Route RAL frontdoor requests through the typed APB sequencer and adapter.
      // Without this binding, UVM can submit a generic reg item to apb_sqr and
      // the sequencer fails to cast it to apb_seq_item at send_request().
      ral.default_map.set_sequencer(apb_h.sqr, adapter);
      // the predictor, not the map, owns the mirror (see the file header)
      ral.default_map.set_auto_predict(0);
      apb_h.ap.connect(predictor.bus_in);
      uvm_config_db#(i2c_reg_block)::set(this, "*", "ral", ral);
    end

    //------------------------------------------------------- scoreboard
    if (sb != null) begin
      apb_h.ap.connect(sb.apb_imp);
      if (bus_mon   != null) bus_mon.ap.connect(sb.bus_imp);
      if (probe_mon != null) probe_mon.ap.connect(sb.probe_imp);
    end

    //--------------------------------------------------------- coverage
    if (cov != null) begin
      apb_h.ap.connect(cov.apb_cov.analysis_export);
      if (bus_mon   != null) bus_mon.ap.connect(cov.bus_cov.analysis_export);
      if (probe_mon != null) probe_mon.ap.connect(cov.probe_cov.analysis_export);
    end
  endfunction

  //=============================================================== helpers
  // Tests use these instead of reaching into the hierarchy.
  function i2c_reg_block get_ral();
    return ral;
  endfunction

  function void set_known_bug_mode(bit on, string reason);
    cfg.allow_known_bug   = on;
    cfg.known_bug_reason  = reason;
    if (sb != null) begin
      sb.allow_known_bug  = on;
      sb.known_bug_reason = reason;
    end
  endfunction

  function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("ENV", $sformatf("mode=%s apb=%0b ctrl=%0b tgt=%0b bus_mon=%0b probe=%0b ral=%0b sb=%0b cov=%0b",
              cfg.mode_name(), cfg.has_apb_agent, cfg.has_ctrl_agent, cfg.has_tgt_agent,
              cfg.has_bus_monitor, cfg.has_probe_monitor, cfg.has_ral,
              cfg.has_scoreboard, cfg.has_coverage), UVM_LOW)
    if (adapter != null) adapter.report_stats();
  endfunction

endclass

`endif // I2C_ENV_SVH
