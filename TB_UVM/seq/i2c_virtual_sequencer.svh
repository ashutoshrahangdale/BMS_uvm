//-----------------------------------------------------------------------------
// i2c_virtual_sequencer.svh -- the virtual sequencer.
//
// It owns no driver and no item type: it only carries the handles a virtual
// sequence needs (three physical sequencers, the register model, the config).
// Everything is fetched in build_phase from config_db, so a virtual sequence
// never reaches into the component hierarchy by path.
//-----------------------------------------------------------------------------
`ifndef I2C_VIRTUAL_SEQUENCER_SVH
`define I2C_VIRTUAL_SEQUENCER_SVH

class i2c_virtual_sequencer extends uvm_sequencer;
  `uvm_component_utils(i2c_virtual_sequencer)

  apb_sequencer      apb_sqr;
  i2c_sequencer_xfer ctrl_sqr;
  i2c_sequencer_tgt  tgt_sqr;

  i2c_reg_block ral;
  i2c_env_cfg   cfg;
  i2c_scoreboard sb;
  i2c_coverage coverage;

  // clock only, so a virtual sequence can wait a few cycles without a driver
  virtual apb_if apb_vif;

  function new(string name = "i2c_virtual_sequencer", uvm_component parent = null);
    super.new(name, parent);
  endfunction

  // NOTE ON PHASE ORDER: the sequencer handles are created inside the agents'
  // build_phase, which runs *after* this component's build_phase.  So they
  // cannot be fetched here -- they are wired by i2c_base_test::connect_phase,
  // which is the first phase where every sequencer exists.  Nothing in this
  // class is allowed to uvm_fatal in build_phase for a handle that is wired
  // later: that bug is silent until the first test runs.
  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(i2c_env_cfg)::get(this, "", "cfg", cfg))
      `uvm_info("VSEQR", "i2c_env_cfg not visible yet (wired in the test's connect_phase)",
                UVM_MEDIUM)
    if (!uvm_config_db#(virtual apb_if)::get(this, "", "apb_vif", apb_vif))
      `uvm_info("VSEQR", "apb_vif not visible yet (wired in the test's connect_phase)",
                UVM_MEDIUM)
  endfunction

  // Called by the test once every sequencer exists.
  function void bind_handles(apb_sequencer a, i2c_sequencer_xfer c, i2c_sequencer_tgt t,
                             i2c_reg_block r, i2c_env_cfg cf, i2c_scoreboard s,
                             i2c_coverage cov, virtual apb_if vif);
    apb_sqr  = a;
    ctrl_sqr = c;
    tgt_sqr  = t;
    ral      = r;
    cfg      = cf;
    sb       = s;
    coverage = cov;
    apb_vif  = vif;
  endfunction

  // A virtual sequence must never silently run without the sequencer it needs.
  function void require_ctrl_sqr(string who);
    if (ctrl_sqr == null)
      `uvm_fatal("VSEQR", {who, " needs the external controller agent (MODE_TGT_ONLY)"})
  endfunction

  function void require_tgt_sqr(string who);
    if (tgt_sqr == null)
      `uvm_fatal("VSEQR", {who, " needs the external target agent (MODE_CTRL_ONLY)"})
  endfunction

  function void require_ral(string who);
    if (ral == null)
      `uvm_fatal("VSEQR", {who, " needs the register model (set cfg.has_ral=1)"})
  endfunction

endclass

`endif // I2C_VIRTUAL_SEQUENCER_SVH
