//-----------------------------------------------------------------------------
// i2c_probe_monitor.svh -- OPTIONAL passive monitor over i2c_probe_if.
//
// Publishes a snapshot whenever any internal state changes: FIFO levels,
// full/empty flags, both FSM states, filtered bus inputs and bus_free.
//
// Nothing in the scoreboard's pass/fail decision depends on this monitor; it
// exists for debug, for FSM/level coverage, and to give the checker a cheap
// cross-check of FIFO levels against the APB-visible status registers.
//-----------------------------------------------------------------------------
`ifndef I2C_PROBE_MONITOR_SVH
`define I2C_PROBE_MONITOR_SVH

class i2c_probe_item extends uvm_sequence_item;
  bit [11:0] fmt_lvl, rx_lvl, tx_lvl, acq_lvl;
  bit [3:0]  ctrl_state, tgt_state;
  bit        fmt_full, fmt_empty, rx_full, rx_empty;
  bit        tx_full, tx_empty, acq_full, acq_empty;
  bit        bus_free;
  bit [1:0]  what;      // 0 = levels changed, 1 = FSM changed, 2 = flags changed

  `uvm_object_utils_begin(i2c_probe_item)
    `uvm_field_int(fmt_lvl,    UVM_ALL_ON | UVM_DEC)
    `uvm_field_int(rx_lvl,     UVM_ALL_ON | UVM_DEC)
    `uvm_field_int(tx_lvl,     UVM_ALL_ON | UVM_DEC)
    `uvm_field_int(acq_lvl,    UVM_ALL_ON | UVM_DEC)
    `uvm_field_int(ctrl_state, UVM_ALL_ON | UVM_DEC)
    `uvm_field_int(tgt_state,  UVM_ALL_ON | UVM_DEC)
    `uvm_field_int(bus_free,   UVM_ALL_ON)
  `uvm_object_utils_end

  function new(string name = "i2c_probe_item");
    super.new(name);
  endfunction

  function string convert2string();
    return $sformatf("fmt=%0d rx=%0d tx=%0d acq=%0d | ctrl_st=%0d tgt_st=%0d | bus_free=%0b",
                     fmt_lvl, rx_lvl, tx_lvl, acq_lvl, ctrl_state, tgt_state, bus_free);
  endfunction
endclass

class i2c_probe_monitor extends uvm_monitor;
  `uvm_component_utils(i2c_probe_monitor)

  virtual i2c_probe_if          vif;
  uvm_analysis_port #(i2c_probe_item) ap;

  i2c_probe_item                last;
  bit                           enabled = 1'b1;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual i2c_probe_if)::get(this, "", "vif", vif))
      `uvm_fatal("I2C_PROBE_MON", "virtual i2c_probe_if not set")
    if (!uvm_config_db#(bit)::get(this, "", "enabled", enabled))
      enabled = 1'b1;
  endfunction

  task run_phase(uvm_phase phase);
    i2c_probe_item cur;
    if (!enabled) begin
      `uvm_info("I2C_PROBE_MON", "probe monitor disabled by config", UVM_LOW)
      return;
    end
    forever begin
      @(vif.mon_cb);
      cur = i2c_probe_item::type_id::create("probe");
      cur.fmt_lvl   = vif.mon_cb.fmt_lvl;
      cur.rx_lvl    = vif.mon_cb.rx_lvl;
      cur.tx_lvl    = vif.mon_cb.tx_lvl;
      cur.acq_lvl   = vif.mon_cb.acq_lvl;
      cur.fmt_full  = vif.mon_cb.fmt_full;  cur.fmt_empty = vif.mon_cb.fmt_empty;
      cur.rx_full   = vif.mon_cb.rx_full;   cur.rx_empty  = vif.mon_cb.rx_empty;
      cur.tx_full   = vif.mon_cb.tx_full;   cur.tx_empty  = vif.mon_cb.tx_empty;
      cur.acq_full  = vif.mon_cb.acq_full;  cur.acq_empty = vif.mon_cb.acq_empty;
      cur.ctrl_state = vif.mon_cb.ctrl_state;
      cur.tgt_state  = vif.mon_cb.tgt_state;
      cur.bus_free   = vif.mon_cb.bus_free;

      if (last == null ||
          cur.fmt_lvl   !== last.fmt_lvl   || cur.rx_lvl  !== last.rx_lvl ||
          cur.tx_lvl    !== last.tx_lvl    || cur.acq_lvl !== last.acq_lvl) begin
        cur.what = 2'd0;
        ap.write(cur);
        `uvm_info("I2C_PROBE_MON", cur.convert2string(), UVM_HIGH)
      end else if (cur.ctrl_state !== last.ctrl_state || cur.tgt_state !== last.tgt_state ||
                   cur.bus_free !== last.bus_free) begin
        cur.what = 2'd1;
        ap.write(cur);
        `uvm_info("I2C_PROBE_MON", {"state change: ", cur.convert2string()}, UVM_HIGH)
      end
      last = cur;
    end
  endtask

endclass

`endif // I2C_PROBE_MONITOR_SVH
