//-----------------------------------------------------------------------------
// apb_monitor.svh -- passive APB4 monitor.
//
// Publishes exactly one apb_seq_item per completed transfer (access phase with
// PSEL & PENABLE & PREADY).  Handles multi-cycle access phases without
// duplicating transfers.
//-----------------------------------------------------------------------------
`ifndef APB_MONITOR_SVH
`define APB_MONITOR_SVH

class apb_monitor extends uvm_monitor;
  `uvm_component_utils(apb_monitor)

  virtual apb_if                    vif;
  uvm_analysis_port #(apb_seq_item) ap;

  // bookkeeping for coverage / debug
  int unsigned idle_cycles_since_last;
  int unsigned num_transfers;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual apb_if)::get(this, "", "vif", vif))
      `uvm_fatal("APB_MON", "virtual apb_if not set for this agent")
    idle_cycles_since_last = 0;
    num_transfers          = 0;
  endfunction

  task run_phase(uvm_phase phase);
    bit in_access = 1'b0;
    forever begin
      @(vif.mon_cb);
      if (vif.mon_cb.psel === 1'b1 && vif.mon_cb.penable === 1'b1 &&
          vif.mon_cb.pready === 1'b1 && !in_access) begin
        publish();
        in_access = 1'b1;
      end else if (!(vif.mon_cb.psel === 1'b1 && vif.mon_cb.penable === 1'b1)) begin
        in_access = 1'b0;
        idle_cycles_since_last++;
      end
    end
  endtask

  task publish();
    apb_seq_item tr;
    tr          = apb_seq_item::type_id::create("apb_tr");
    tr.dir      = (vif.mon_cb.pwrite === 1'b1) ? apb_seq_item::APB_WRITE
                                               : apb_seq_item::APB_READ;
    tr.addr     = vif.mon_cb.paddr;
    tr.data     = (tr.dir == apb_seq_item::APB_WRITE) ? vif.mon_cb.pwdata : 32'd0;
    tr.strb     = vif.mon_cb.pstrb;
    tr.prot     = vif.mon_cb.pprot;
    tr.rdata    = (tr.dir == apb_seq_item::APB_READ) ? vif.mon_cb.prdata : 32'd0;
    tr.slverr   = vif.mon_cb.pslverr;
    tr.misaligned = (tr.addr[1:0] != 2'b00);
    tr.high_addr  = (tr.addr[11:8] != 4'h0);
    tr.unmapped   = !apb_seq_item::is_mapped(tr.addr);
    tr.pre_idle = idle_cycles_since_last;
    num_transfers++;
    idle_cycles_since_last = 0;
    ap.write(tr);
    `uvm_info("APB_MON", tr.convert2string(), UVM_HIGH)
  endtask

  function void report_phase(uvm_phase phase);
    `uvm_info("APB_MON", $sformatf("published %0d APB transfers", num_transfers), UVM_LOW)
  endfunction

endclass

`endif // APB_MONITOR_SVH
