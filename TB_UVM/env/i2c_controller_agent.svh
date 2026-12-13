//-----------------------------------------------------------------------------
// i2c_controller_agent.svh -- external I2C controller (master) BFM.
//
// Drives i2c_if participant 1 (scl_low_c / sda_low_c).
//
// Capabilities required by the test plan:
//   START, repeated START, STOP, 7-bit and 10-bit addressing, write, read,
//   ACK/NACK control on the last read byte, transfer without STOP, abandon a
//   transfer, configurable clock-quantised timing, and correct support for a
//   peer that stretches SCL (every SCL release waits for the *observed* high).
//
// All pin changes go through i2c_if.ctrl_cb, so the driver cannot race the
// posedge sampling in the DUT or in the bus monitor.
//-----------------------------------------------------------------------------
`ifndef I2C_CONTROLLER_AGENT_SVH
`define I2C_CONTROLLER_AGENT_SVH

class i2c_controller_driver extends uvm_driver #(i2c_xfer);
  `uvm_component_utils(i2c_controller_driver)

  virtual i2c_if             vif;
  i2c_ctrl_cfg               cfg;
  uvm_analysis_port #(i2c_item) ap;

  int unsigned stretch_cycles_total;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual i2c_if)::get(this, "", "vif", vif))
      `uvm_fatal("I2C_CTRL_DRV", "virtual i2c_if not set")
    if (!uvm_config_db#(i2c_ctrl_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("I2C_CTRL_DRV", "i2c_ctrl_cfg not set")
  endfunction

  task run_phase(uvm_phase phase);
    release_bus();
    wait (vif.clk === 1'b1);
    forever begin
      seq_item_port.get_next_item(req);
      execute(req);
      seq_item_port.item_done();
    end
  endtask

  //============================================================= pin helpers
  task automatic wait_cycles(int unsigned n);
    repeat (n) @(vif.ctrl_cb);
  endtask

  task automatic release_bus();
    vif.ctrl_cb.scl_low_c <= 1'b0;
    vif.ctrl_cb.sda_low_c <= 1'b0;
    @(vif.ctrl_cb);
  endtask

  // Wait for the observed bus to go high; returns how many cycles it took, so
  // clock stretching by the DUT target (or a third party) is measured, not lost.
  task automatic wait_scl_high_count(output int unsigned cycles);
    cycles = 0;
    while (vif.scl !== 1'b1) begin
      @(vif.ctrl_cb);
      cycles++;
      if (cycles > cfg.wait_timeout_cycles) begin
        `uvm_error("I2C_CTRL_DRV", "SCL never released -> peer is holding the bus")
        break;
      end
    end
  endtask

  // One complete SCL clock. drive_sda selects master-transmit vs master-receive.
  task automatic one_clock(output bit sampled, input bit drive_sda, input bit sda_val);
    int unsigned cyc;
    if (drive_sda) vif.ctrl_cb.sda_low_c <= ~sda_val;   // 1 released, 0 pulled low
    else           vif.ctrl_cb.sda_low_c <= 1'b0;
    wait_cycles(cfg.t_su_dat);
    vif.ctrl_cb.scl_low_c <= 1'b0;                      // release SCL -> rises
    wait_scl_high_count(cyc);
    stretch_cycles_total += cyc;
    wait_cycles(cfg.t_high);
    sampled = vif.sda;                                  // sample at end of tHIGH
    vif.ctrl_cb.scl_low_c <= 1'b1;                      // SCL low
    wait_cycles(cfg.t_hd_dat);
  endtask

  //================================================================== symbols
  task automatic do_start();
    bit dummy;
    vif.ctrl_cb.scl_low_c <= 1'b0;
    vif.ctrl_cb.sda_low_c <= 1'b0;
    wait_scl_high_count(dummy);
    wait_cycles(cfg.t_su_sta);
    vif.ctrl_cb.sda_low_c <= 1'b1;                      // SDA falls, SCL high
    publish(SYM_START);
    wait_cycles(cfg.t_hd_sta);
    vif.ctrl_cb.scl_low_c <= 1'b1;
    wait_cycles(cfg.t_low);
  endtask

  task automatic do_rstart();
    bit dummy;
    vif.ctrl_cb.scl_low_c <= 1'b1;
    vif.ctrl_cb.sda_low_c <= 1'b0;                      // release SDA while SCL low
    wait_cycles(cfg.t_low);
    vif.ctrl_cb.scl_low_c <= 1'b0;                      // SCL high
    wait_scl_high_count(dummy);
    wait_cycles(cfg.t_su_sta);
    vif.ctrl_cb.sda_low_c <= 1'b1;                      // SDA falls, SCL high
    publish(SYM_RSTART);
    wait_cycles(cfg.t_hd_sta);
    vif.ctrl_cb.scl_low_c <= 1'b1;
    wait_cycles(cfg.t_low);
  endtask

  task automatic do_stop();
    bit dummy;
    vif.ctrl_cb.sda_low_c <= 1'b1;                      // SDA low
    vif.ctrl_cb.scl_low_c <= 1'b1;                      // SCL low
    wait_cycles(cfg.t_low);
    vif.ctrl_cb.scl_low_c <= 1'b0;                      // SCL high
    wait_scl_high_count(dummy);
    wait_cycles(cfg.t_su_sto);
    vif.ctrl_cb.sda_low_c <= 1'b0;                      // SDA rises, SCL high
    publish(SYM_STOP);
    wait_cycles(cfg.t_buf);
    release_bus();
  endtask

  // Send one byte, then the receiver's ACK bit. Returns 1 when acknowledged.
  task automatic send_byte(bit [7:0] d, output bit acked, input int idx);
    bit s;
    for (int i = 7; i >= 0; i--) one_clock(s, 1'b1, d[i]);
    one_clock(s, 1'b0, 1'b0);            // release SDA: receiver drives ACK
    acked = (s === 1'b0);                // low == ACK
    publish_byte(SYM_DATA, d, acked, idx);
  endtask

  // Receive one byte; `ack_out` = 1 -> this master ACKs (drives SDA low).
  task automatic recv_byte(output bit [7:0] d, input bit ack_out, input int idx);
    bit s;
    for (int i = 7; i >= 0; i--) begin
      one_clock(s, 1'b0, 1'b0);
      d[i] = s;
    end
    one_clock(s, 1'b1, ~ack_out);        // ack_out=1 -> drive low, else release
    publish_byte(SYM_DATA, d, ack_out, idx);
  endtask

  //=========================================================== main execution
  task automatic execute(i2c_xfer req);
    bit        acked;
    bit [7:0]  b;
    int        idx = 0;

    stretch_cycles_total = 0;
    repeat (req.pre_idle) @(vif.ctrl_cb);

    if (req.rstart_before) do_rstart(); else do_start();

    //------------------------------------------------------------ 10-bit address
    if (req.addr10) begin
      b = {5'b11110, req.addr[9:8], 1'b0};
      send_byte(b, acked, 0);
      publish_addr(req.addr, 1'b0, acked, 1'b1);
      if (!acked) begin
        req.addr_acked = 1'b0;
        if (req.stop_after) do_stop();
        `uvm_info("I2C_CTRL_DRV", {"addr NACK (10b head): ", req.convert2string()}, UVM_MEDIUM)
        return;
      end
      if (req.dir == XFER_READ) begin
        do_rstart();
        b = {5'b11110, req.addr[9:8], 1'b1};
        send_byte(b, acked, 0);
        publish_addr(req.addr, 1'b1, acked, 1'b1);
      end else begin
        b = req.addr[7:0];
        send_byte(b, acked, 0);
      end
      if (!acked) begin
        req.addr_acked = 1'b0;
        if (req.stop_after) do_stop();
        return;
      end
      req.addr_acked = 1'b1;
    end
    //------------------------------------------------------------- 7-bit address
    else begin
      b = {req.addr[6:0], (req.dir == XFER_READ)};
      send_byte(b, acked, 0);
      publish_addr(req.addr, (req.dir == XFER_READ), acked, 1'b0);
      req.addr_acked = acked;
      if (!acked) begin
        if (req.stop_after) do_stop();
        `uvm_info("I2C_CTRL_DRV", {"addr NACK: ", req.convert2string()}, UVM_MEDIUM)
        return;
      end
    end

    //------------------------------------------------------------------- payload
    if (req.dir == XFER_WRITE) begin
      foreach (req.wdata[i]) begin
        send_byte(req.wdata[i], acked, i + 1);
        if (!acked) begin
          `uvm_info("I2C_CTRL_DRV", $sformatf("data NACK at byte %0d", i), UVM_MEDIUM)
          break;
        end
        repeat (req.inter_byte_gap) @(vif.ctrl_cb);
      end
    end else begin
      req.rdata.delete();
      for (int i = 0; i < req.num_rd; i++) begin
        bit last = (i == req.num_rd - 1);
        recv_byte(b, last ? !req.nack_last : 1'b1, i + 1);
        req.rdata.push_back(b);
        repeat (req.inter_byte_gap) @(vif.ctrl_cb);
      end
    end

    //---------------------------------------------------------------- termination
    if (req.stop_after) begin
      do_stop();
      req.completed = 1'b1;
    end else begin
      // abandon the transfer: release both lines, no STOP (illegal by design,
      // used to verify bus-timeout / recovery behaviour)
      release_bus();
      req.completed = 1'b0;
    end
    req.stretch_cycles_observed = stretch_cycles_total;
    `uvm_info("I2C_CTRL_DRV", req.convert2string(), UVM_MEDIUM)
  endtask

  //=============================================================== publishing
  function void publish(bus_sym_e s);
    i2c_item it;
    it = i2c_item::type_id::create("ctrl_sym");
    it.sym     = s;
    it.t_stamp = $time;
    it.source  = "ext_ctrl";
    if (s == SYM_START || s == SYM_RSTART) it.addr = '0;
    ap.write(it);
  endfunction

  function void publish_byte(bus_sym_e s, bit [7:0] d, bit ack, int idx);
    i2c_item it;
    it = i2c_item::type_id::create("ctrl_byte");
    it.sym        = s;
    it.data       = d;
    it.ack        = ack;
    it.byte_index = idx;
    it.t_stamp    = $time;
    it.source     = "ext_ctrl";
    ap.write(it);
  endfunction

  function void publish_addr(bit [9:0] a, bit rd, bit ack, bit ten);
    i2c_item it;
    it = i2c_item::type_id::create("ctrl_addr");
    it.sym        = SYM_ADDR;
    it.addr       = a;
    it.rw         = rd ? BUS_READ : BUS_WRITE;
    it.addr10     = ten;
    it.ack        = ack;
    it.byte_index = 0;
    it.t_stamp    = $time;
    it.source     = "ext_ctrl";
    ap.write(it);
  endfunction

endclass

//=============================================================================
class i2c_controller_agent extends uvm_agent;
  `uvm_component_utils(i2c_controller_agent)

  i2c_sequencer_xfer                 sqr;
  i2c_controller_driver              drv;
  virtual i2c_if                     vif;
  i2c_ctrl_cfg                       cfg;
  uvm_active_passive_enum            is_active_e;
  uvm_analysis_port #(i2c_item)      ap;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual i2c_if)::get(this, "", "vif", vif))
      `uvm_fatal("I2C_CTRL_AGENT", "virtual i2c_if not set")
    if (!uvm_config_db#(i2c_ctrl_cfg)::get(this, "", "cfg", cfg)) begin
      cfg = i2c_ctrl_cfg::type_id::create("cfg");
      uvm_config_db#(i2c_ctrl_cfg)::set(this, "*", "cfg", cfg);
    end
    if (!uvm_config_db#(uvm_active_passive_enum)::get(this, "", "is_active", is_active_e))
      is_active_e = UVM_PASSIVE;       // external controller is passive by default

    if (is_active_e == UVM_ACTIVE) begin
      sqr = i2c_sequencer_xfer::type_id::create("sqr", this);
      drv = i2c_controller_driver::type_id::create("drv", this);
      uvm_config_db#(virtual i2c_if)::set(this, "drv", "vif", vif);
      uvm_config_db#(i2c_ctrl_cfg)::set(this, "drv", "cfg", cfg);
    end
  endfunction

  function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    if (is_active_e == UVM_ACTIVE) begin
      drv.seq_item_port.connect(sqr.seq_item_export);
      ap = drv.ap;
    end
  endfunction

endclass

`endif // I2C_CONTROLLER_AGENT_SVH
