//-----------------------------------------------------------------------------
// apb_agent.svh -- reusable active/passive APB4 agent (master side).
//-----------------------------------------------------------------------------
`ifndef APB_AGENT_SVH
`define APB_AGENT_SVH

class apb_agent extends uvm_agent;
  `uvm_component_utils(apb_agent)

  apb_sequencer                 sqr;
  apb_driver                    drv;
  apb_monitor                   mon;
  virtual apb_if                vif;
  uvm_active_passive_enum       is_active_e;
  uvm_analysis_port #(apb_seq_item) ap;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual apb_if)::get(this, "", "vif", vif))
      `uvm_fatal("APB_AGENT", "virtual apb_if not set")

    mon = apb_monitor::type_id::create("mon", this);
    uvm_config_db#(virtual apb_if)::set(this, "mon", "vif", vif);

    if (!uvm_config_db#(uvm_active_passive_enum)::get(this, "", "is_active", is_active_e))
      is_active_e = UVM_ACTIVE;

    if (is_active_e == UVM_ACTIVE) begin
      sqr = apb_sequencer::type_id::create("sqr", this);
      drv = apb_driver::type_id::create("drv", this);
      uvm_config_db#(virtual apb_if)::set(this, "drv", "vif", vif);
    end
  endfunction

  function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    ap = mon.ap;
    if (is_active_e == UVM_ACTIVE)
      drv.seq_item_port.connect(sqr.seq_item_export);
  endfunction

endclass

`endif // APB_AGENT_SVH
