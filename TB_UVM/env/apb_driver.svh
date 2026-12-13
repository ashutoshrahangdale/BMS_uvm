//-----------------------------------------------------------------------------
// apb_driver.svh -- APB4 master BFM.
//
// Timing (zero wait-state slave, PREADY tied high in the RTL):
//   cycle N   : setup   PSEL=1 PENABLE=0  (address/control valid)
//   cycle N+1 : access  PSEL=1 PENABLE=1  -> sampled with PREADY=1
//   cycle N+2 : idle    PSEL=0
// Every output is driven through apb_if.master_cb, so the driver can never
// race the DUT's posedge sampling.
//-----------------------------------------------------------------------------
`ifndef APB_DRIVER_SVH
`define APB_DRIVER_SVH

class apb_driver extends uvm_driver #(apb_seq_item);
  `uvm_component_utils(apb_driver)

  virtual apb_if vif;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual apb_if)::get(this, "", "vif", vif))
      `uvm_fatal("APB_DRV", "virtual apb_if not set for this agent")
  endfunction

  task run_phase(uvm_phase phase);
    apb_seq_item req;
    idle_bus();
    @(posedge vif.pclk);
    wait (vif.presetn === 1'b1);
    forever begin
      seq_item_port.get_next_item(req);
      drive_transfer(req);
      seq_item_port.item_done();
    end
  endtask

  //----------------------------------------------------------------- helpers
  task idle_bus();
    vif.master_cb.psel    <= 1'b0;
    vif.master_cb.penable <= 1'b0;
    vif.master_cb.pwrite  <= 1'b0;
    vif.master_cb.paddr   <= 12'd0;
    vif.master_cb.pwdata  <= 32'd0;
    vif.master_cb.pstrb   <= 4'd0;
    vif.master_cb.pprot   <= 3'd0;
  endtask

  task drive_transfer(apb_seq_item req);
    int unsigned waits;

    //------------------------------------------------ idle gap before transfer
    repeat (req.pre_idle) @(vif.master_cb);

    //------------------------------------------------------------ setup phase N
    vif.master_cb.psel    <= 1'b1;
    vif.master_cb.penable <= 1'b0;
    vif.master_cb.pwrite  <= (req.dir == apb_seq_item::APB_WRITE);
    vif.master_cb.paddr   <= req.addr;
    vif.master_cb.pwdata  <= (req.dir == apb_seq_item::APB_WRITE) ? req.data : 32'd0;
    vif.master_cb.pstrb   <= (req.dir == apb_seq_item::APB_WRITE) ? req.strb : 4'd0;
    vif.master_cb.pprot   <= req.prot;
    @(vif.master_cb);                       // setup phase sampled by the DUT

    //----------------------------------------------------------- access phase N+1
    vif.master_cb.penable <= 1'b1;
    @(vif.master_cb);
    waits = 0;
    while (vif.master_cb.pready !== 1'b1) begin   // generic: supports wait states
      waits++;
      if (waits > 1024) begin
        `uvm_error("APB_DRV", $sformatf("PREADY stuck low: %s", req.convert2string()))
        break;
      end
      @(vif.master_cb);
    end
    req.rdata        = vif.master_cb.prdata;
    req.slverr       = vif.master_cb.pslverr;
    req.access_delay = waits;

    //---------------------------------------------------------------- idle state
    vif.master_cb.psel    <= 1'b0;
    vif.master_cb.penable <= 1'b0;
    vif.master_cb.pwrite  <= 1'b0;
    vif.master_cb.pstrb   <= 4'd0;
    @(vif.master_cb);

    `uvm_info("APB_DRV", req.convert2string(), UVM_HIGH)
  endtask

endclass

`endif // APB_DRIVER_SVH
