//-----------------------------------------------------------------------------
// i2c_bus_monitor.svh -- passive decoder of the RESOLVED bus.
//
// This is the environment's independent view of what happened on the wire.  It
// knows nothing about the DUT's configuration, its FIFOs or its FSM state: it
// only samples i2c_if.scl / i2c_if.sda (the wired-AND result of every
// participant) and decodes START / repeated START / STOP / address / data /
// ACK / NACK / clock-stretch.
//
// It also records SCL high/low timing so the timing and glitch-filter tests can
// be checked against the DUT's TIMING registers.
//-----------------------------------------------------------------------------
`ifndef I2C_BUS_MONITOR_SVH
`define I2C_BUS_MONITOR_SVH

class i2c_bus_monitor extends uvm_monitor;
  `uvm_component_utils(i2c_bus_monitor)

  virtual i2c_if                vif;
  uvm_analysis_port #(i2c_item) ap;

  // knobs
  int unsigned stretch_threshold_cycles = 100;   // SCL low longer than this = stretch

  // statistics for coverage / report
  int unsigned n_start, n_rstart, n_stop, n_addr, n_data, n_nack, n_stretch;
  int unsigned min_scl_high, max_scl_high;
  int unsigned min_scl_low,  max_scl_low;
  bus_dir_e current_dir = BUS_WRITE;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual i2c_if)::get(this, "", "vif", vif))
      `uvm_fatal("I2C_BUS_MON", "virtual i2c_if not set")
    n_start = 0; n_rstart = 0; n_stop = 0; n_addr = 0;
    n_data  = 0; n_nack   = 0; n_stretch = 0;
    min_scl_high = 32'hFFFF_FFFF; max_scl_high = 0;
    min_scl_low  = 32'hFFFF_FFFF; max_scl_low  = 0;
  endfunction

  task run_phase(uvm_phase phase);
    bit scl_p, sda_p, scl_n, sda_n;
    bit scl_rise, scl_fall, start_det, stop_det;
    bit             in_xfer;
    bit             first_byte;
    bit [8:0]       shift;     // [8:1] = byte, [0] = ACK bit
    int             bit_cnt;
    int unsigned    low_cycles, high_cycles;
    bit             stretched;

    scl_p = 1'b1; sda_p = 1'b1;
    in_xfer = 1'b0; first_byte = 1'b1; shift = 9'd0; bit_cnt = 0;
    low_cycles = 0; high_cycles = 0; stretched = 1'b0;

    forever begin
      @(posedge vif.clk);
      scl_n = vif.scl;
      sda_n = vif.sda;

      scl_rise  =  scl_n & ~scl_p;
      scl_fall  = ~scl_n &  scl_p;
      start_det =  scl_n & scl_p & ~sda_n &  sda_p;
      stop_det  =  scl_n & scl_p &  sda_n & ~sda_p;

      //-------------------------------------------------- bus timing statistics
      if (scl_n) begin
        high_cycles++;
        if (high_cycles > max_scl_high) max_scl_high = high_cycles;
      end else begin
        if (high_cycles > 0 && high_cycles < min_scl_high) min_scl_high = high_cycles;
        high_cycles = 0;
      end
      if (!scl_n) begin
        low_cycles++;
        if (low_cycles > max_scl_low) max_scl_low = low_cycles;
        //--------------------------------------- possible clock stretch
        if ((low_cycles == stretch_threshold_cycles + 1) && in_xfer) begin
          stretched = 1'b1;
        end
      end else begin
        if (low_cycles > 0 && low_cycles < min_scl_low) min_scl_low = low_cycles;
        if (stretched) begin
          publish_stretch(low_cycles);
          stretched = 1'b0;
        end
        low_cycles = 0;
      end

      //--------------------------------------------------------------- symbols
      if (start_det) begin
        publish_sym(in_xfer ? SYM_RSTART : SYM_START);
        in_xfer    = 1'b1;
        first_byte = 1'b1;
        bit_cnt    = 0;
        shift      = 9'd0;
      end else if (stop_det) begin
        publish_sym(SYM_STOP);
        in_xfer    = 1'b0;
        first_byte = 1'b1;
        bit_cnt    = 0;
        shift      = 9'd0;
      end else begin
        if (scl_rise && in_xfer) begin
          shift = {shift[7:0], sda_n};      // sample only while SCL is high
          bit_cnt++;
        end
        // 8 data bits + 1 ACK bit, both captured high: byte = shift[8:1], ACK = shift[0]
        if (scl_fall && in_xfer && (bit_cnt == 9)) begin
          publish_byte(shift[8:1], (shift[0] === 1'b0), first_byte);
          first_byte = 1'b0;
          bit_cnt    = 0;
          shift      = 9'd0;
        end
      end

      scl_p = scl_n;
      sda_p = sda_n;
    end
  endtask

  //=============================================================== publishing
  function void publish_sym(bus_sym_e s);
    i2c_item it;
    it = i2c_item::type_id::create("bus_sym");
    it.sym     = s;
    it.t_stamp = $time;
    it.source  = "bus_monitor";
    ap.write(it);
    case (s)
      SYM_START  : n_start++;
      SYM_RSTART : n_rstart++;
      SYM_STOP   : n_stop++;
      default    : ;
    endcase
    `uvm_info("I2C_BUS_MON", it.convert2string(), UVM_HIGH)
  endfunction

  function void publish_byte(bit [7:0] d, bit ack, bit is_addr);
    i2c_item it;
    it = i2c_item::type_id::create("bus_byte");
    it.sym     = is_addr ? SYM_ADDR : SYM_DATA;
    it.data    = d;
    it.ack     = ack;
    it.t_stamp = $time;
    it.source  = "bus_monitor";
    if (is_addr) begin
      it.addr       = {3'd0, d[7:1]};
      current_dir   = d[0] ? BUS_READ : BUS_WRITE;
      it.rw         = current_dir;
      it.byte_index = 0;
      n_addr++;
    end else begin
      // The direction is encoded only in the address byte. Preserve it on
      // subsequent data items so FIFO accounting can distinguish TX from RX.
      it.rw = current_dir;
      n_data++;
    end
    if (!ack) n_nack++;
    ap.write(it);
    `uvm_info("I2C_BUS_MON", it.convert2string(), UVM_HIGH)
  endfunction

  function void publish_stretch(int unsigned cycles);
    i2c_item it;
    it = i2c_item::type_id::create("bus_stretch");
    it.sym            = SYM_STRETCH;
    it.stretch_cycles = cycles;
    it.t_stamp        = $time;
    it.source         = "bus_monitor";
    n_stretch++;
    ap.write(it);
    `uvm_info("I2C_BUS_MON", it.convert2string(), UVM_MEDIUM)
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("I2C_BUS_MON",
      $sformatf({"decoded: START=%0d RSTART=%0d STOP=%0d ADDR=%0d DATA=%0d NACK=%0d STRETCH=%0d | ",
                 "SCL high %0d..%0d cyc, low %0d..%0d cyc"},
                n_start, n_rstart, n_stop, n_addr, n_data, n_nack, n_stretch,
                min_scl_high, max_scl_high, min_scl_low, max_scl_low), UVM_LOW)
  endfunction

endclass

`endif // I2C_BUS_MONITOR_SVH
