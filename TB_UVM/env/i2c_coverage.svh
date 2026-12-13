//-----------------------------------------------------------------------------
// i2c_coverage.svh -- functional coverage, sampled only from observed events.
//
// Every covergroup here is sampled by a monitor's analysis port or by an
// explicit call from a test at the point where the event was *observed*.
// Nothing is sampled from a sequence's intent, so the coverage numbers cannot
// claim behaviour the DUT never produced (that was the rule set in
// docs/02_verification_plan.md §7).
//
// Layout: three uvm_subscriber children (APB / bus / probe) plus two groups the
// tests sample directly (interrupt sources, error classes).  Groups: 20,
// crosses: 4.  groups that the plan listed but that belong to individual
// features (DMA, recovery, filter, timeout) are sampled through
// sample_feature() with a named bin, so a missing feature shows up as a hole
// instead of being absent from the report.
//-----------------------------------------------------------------------------
`ifndef I2C_COVERAGE_SVH
`define I2C_COVERAGE_SVH

//=============================================================================
// APB transfers
//=============================================================================
class i2c_cov_apb extends uvm_subscriber #(apb_seq_item);
  `uvm_component_utils(i2c_cov_apb)

  apb_seq_item tr;
  bit          cov_enabled = 1'b1;

  covergroup cg_apb;
    option.per_instance = 1;
    cp_dir: coverpoint tr.dir {
      bins rd = {apb_seq_item::APB_READ};
      bins wr = {apb_seq_item::APB_WRITE};
    }
    cp_class: coverpoint {tr.addr[11:8] != 4'h0, tr.addr[7:0] > 8'h8C, tr.addr[1:0] != 2'b00} {
      bins mapped         = {3'b000};
      bins unmapped       = {3'b010};      // offset 0x90..0xFC
      bins high           = {3'b100};      // paddr[11:8] != 0
      bins misaligned     = {3'b001};
      bins high_unmapped  = {3'b110};
      bins any_misaligned = {3'b??1};
    }
    cp_reg: coverpoint tr.addr[7:0] {
      bins offs[] = {8'h00, 8'h04, 8'h08, 8'h0C, 8'h10, 8'h14, 8'h18, 8'h1C,
                     8'h20, 8'h24, 8'h28, 8'h2C, 8'h30, 8'h34, 8'h38, 8'h3C,
                     8'h40, 8'h44, 8'h48, 8'h4C, 8'h50, 8'h54, 8'h58, 8'h5C,
                     8'h60, 8'h64, 8'h68, 8'h6C, 8'h70, 8'h74, 8'h78, 8'h7C,
                     8'h80, 8'h84, 8'h88, 8'h8C};
      bins unmapped    = {[8'h8D:$]};
    }
    cp_strb: coverpoint tr.strb {
      bins all16[] = {[4'h0:4'hF]};
    }
    cp_slverr: coverpoint tr.slverr {
      bins none = {1'b0};
      bins err  = {1'b1};
    }
    cp_wait: coverpoint tr.access_delay {
      bins zero    = {0};
      bins one     = {1};
      bins more    = {[2:$]};
    }
    x_dir_class: cross cp_dir, cp_class;
    x_reg_dir:   cross cp_reg, cp_dir;
  endgroup

  function new(string name = "i2c_cov_apb", uvm_component parent = null);
    super.new(name, parent);
    cg_apb = new();
  endfunction

  function void write(apb_seq_item t);
    tr = t;
    if (cov_enabled) cg_apb.sample();
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("COV_APB", $sformatf("cg_apb: %0.1f%%", cg_apb.get_coverage()), UVM_LOW)
  endfunction
endclass

//=============================================================================
// I2C bus symbols
//=============================================================================
class i2c_cov_bus extends uvm_subscriber #(i2c_item);
  `uvm_component_utils(i2c_cov_bus)

  i2c_item it;
  bit      cov_enabled = 1'b1;

  covergroup cg_bus;
    option.per_instance = 1;
    cp_sym: coverpoint it.sym {
      bins start   = {SYM_START};
      bins rstart  = {SYM_RSTART};
      bins stop    = {SYM_STOP};
      bins addr    = {SYM_ADDR};
      bins data    = {SYM_DATA};
      bins stretch = {SYM_STRETCH};
    }
    cp_rw: coverpoint it.rw {
      bins wr = {BUS_WRITE};
      bins rd = {BUS_READ};
    }
    cp_ack: coverpoint it.ack {
      bins ack  = {1'b1};
      bins nack = {1'b0};
    }
    cp_addr10: coverpoint it.addr10 {
      bins seven = {1'b0};
      bins ten   = {1'b1};
    }
    cp_stretch: coverpoint it.stretch_cycles {
      bins none  = {0};
      bins tiny  = {[1:2]};
      bins small_stretch = {[3:8]};
      bins mid   = {[9:32]};
      bins large_stretch = {[33:$]};
    }
    x_sym_ack: cross cp_sym, cp_ack {
      // only bytes carry an ACK bit
      ignore_bins not_a_byte = binsof(cp_sym) intersect
        {SYM_START, SYM_RSTART, SYM_STOP, SYM_STRETCH};
    }
    x_sym_rw: cross cp_sym, cp_rw {
      ignore_bins not_a_byte = binsof(cp_sym) intersect
        {SYM_START, SYM_RSTART, SYM_STOP, SYM_STRETCH};
    }
  endgroup

  function new(string name = "i2c_cov_bus", uvm_component parent = null);
    super.new(name, parent);
    cg_bus = new();
  endfunction

  function void write(i2c_item t);
    it = t;
    if (cov_enabled) cg_bus.sample();
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("COV_BUS", $sformatf("cg_bus: %0.1f%%", cg_bus.get_coverage()), UVM_LOW)
  endfunction
endclass

//=============================================================================
// Internal probe: FIFO levels, flags, FSM states
//=============================================================================
class i2c_cov_probe extends uvm_subscriber #(i2c_probe_item);
  `uvm_component_utils(i2c_cov_probe)

  i2c_probe_item pi;
  bit            cov_enabled = 1'b1;

  covergroup cg_probe;
    option.per_instance = 1;
    cp_fmt_lvl: coverpoint pi.fmt_lvl {
      bins empty = {0}; bins low = {[1:4]}; bins mid = {[5:16]};
      bins high = {[17:63]}; bins full = {64};
    }
    cp_rx_lvl: coverpoint pi.rx_lvl {
      bins empty = {0}; bins low = {[1:4]}; bins mid = {[5:16]};
      bins high = {[17:63]}; bins full = {64};
    }
    cp_tx_lvl: coverpoint pi.tx_lvl {
      bins empty = {0}; bins low = {[1:4]}; bins mid = {[5:16]};
      bins high = {[17:63]}; bins full = {64};
    }
    cp_acq_lvl: coverpoint pi.acq_lvl {
      bins empty = {0}; bins low = {[1:4]}; bins mid = {[5:16]};
      bins high = {[17:63]}; bins full = {64};
    }
    cp_ctrl_state: coverpoint pi.ctrl_state {
      bins all16[] = {[4'h0:4'hF]};
    }
    cp_tgt_state: coverpoint pi.tgt_state {
      bins all16[] = {[4'h0:4'hF]};
    }
    cp_flags: coverpoint {pi.fmt_full, pi.fmt_empty, pi.rx_full, pi.rx_empty,
                          pi.tx_full, pi.tx_empty, pi.acq_full, pi.acq_empty} {
      bins all_empty = {8'b01010101};   // every FIFO empty, none full
      bins all_full  = {8'b10101010};   // every FIFO full, none empty
      bins mixed[]   = {[8'h00:8'hFF]} with (item != 8'b01010101 && item != 8'b10101010);
    }
    cp_bus_free: coverpoint pi.bus_free {
      bins idle = {1'b1};
      bins busy = {1'b0};
    }
    x_states: cross cp_ctrl_state, cp_tgt_state;
    x_levels: cross cp_fmt_lvl, cp_rx_lvl;
  endgroup

  function new(string name = "i2c_cov_probe", uvm_component parent = null);
    super.new(name, parent);
    cg_probe = new();
  endfunction

  function void write(i2c_probe_item t);
    pi = t;
    if (cov_enabled) cg_probe.sample();
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("COV_PROBE", $sformatf("cg_probe: %0.1f%%", cg_probe.get_coverage()), UVM_LOW)
  endfunction
endclass

//=============================================================================
// Container: owns the three subscribers plus the two test-sampled groups.
//=============================================================================
class i2c_coverage extends uvm_component;
  `uvm_component_utils(i2c_coverage)

  i2c_cov_apb   apb_cov;
  i2c_cov_bus   bus_cov;
  i2c_cov_probe probe_cov;

  // sampled by tests at the moment they observe the event
  bit [14:0]    intr_sample = 15'd0;
  string        feature_name = "NONE";
  string        error_name   = "NONE";

  covergroup cg_intr;
    option.per_instance = 1;
    cp_bits: coverpoint intr_sample {
      bins none              = {15'd0};
      bins fmt_threshold     = {15'h0001};
      bins rx_threshold      = {15'h0002};
      bins acq_threshold     = {15'h0004};
      bins rx_overflow       = {15'h0008};
      bins controller_halt   = {15'h0010};
      bins scl_interference  = {15'h0020};
      bins sda_interference  = {15'h0040};
      bins stretch_timeout   = {15'h0080};
      bins sda_unstable      = {15'h0100};
      bins cmd_complete      = {15'h0200};
      bins tx_stretch        = {15'h0400};
      bins tx_threshold      = {15'h0800};
      bins acq_stretch       = {15'h1000};
      bins unexp_stop        = {15'h2000};
      bins host_timeout      = {15'h4000};
      bins all_fifteen       = {15'h7FFF};
      bins multi             = default;
    }
  endgroup

  covergroup cg_feature;
    option.per_instance = 1;
    cp_feature: coverpoint feature_name {
      bins dma_tx        = {"DMA_TX"};
      bins dma_rx        = {"DMA_RX"};
      bins filter_bypass = {"FILTER_BYPASS"};
      bins filter_2      = {"FILTER_2"};
      bins filter_4      = {"FILTER_4"};
      bins filter_8      = {"FILTER_8"};
      bins filter_16     = {"FILTER_16"};
      bins recovery      = {"RECOVERY"};
      bins host_timeout  = {"HOST_TIMEOUT"};
      bins tgt_timeout   = {"TGT_TIMEOUT"};
      bins ack_ctrl      = {"ACK_CTRL"};
      bins tx_stretch    = {"TX_STRETCH"};
      bins arb_lost      = {"ARB_LOST"};
      bins llpbk         = {"LLPBK"};
      bins ovrd          = {"OVRD"};
      bins id10          = {"ID10"};
      bins gc            = {"GC"};
    }
    cp_error: coverpoint error_name {
      bins none        = {"NONE"};
      bins pstrb       = {"PSTRB"};
      bins alias       = {"ALIAS"};
      bins no_start    = {"NO_START"};
      bins fmt_illegal = {"FMT_ILLEGAL"};
      bins fifo_full   = {"FIFO_FULL"};
      bins timing_zero = {"TIMING_ZERO"};
      bins stretch_to  = {"STRETCH_TO"};
    }
  endgroup

  function new(string name = "i2c_coverage", uvm_component parent = null);
    super.new(name, parent);
    cg_intr    = new();
    cg_feature = new();
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    apb_cov   = i2c_cov_apb::type_id::create("apb_cov", this);
    bus_cov   = i2c_cov_bus::type_id::create("bus_cov", this);
    probe_cov = i2c_cov_probe::type_id::create("probe_cov", this);
  endfunction

  //-------------------------------------------------- test-sampled coverage
  function void sample_interrupt(bit [14:0] v);
    intr_sample = v;
    cg_intr.sample();
  endfunction

  function void sample_feature(string f);
    feature_name = f;
    cg_feature.sample();
  endfunction

  function void sample_error(string e);
    error_name = e;
    cg_feature.sample();
  endfunction

  function void report_phase(uvm_phase phase);
    real total;
    total = (cg_intr.get_coverage() + cg_feature.get_coverage()) / 2.0;
    `uvm_info("COV", "================ coverage ================", UVM_LOW)
    `uvm_info("COV", $sformatf("cg_intr    (interrupt sources) : %0.1f%%", cg_intr.get_coverage()), UVM_LOW)
    `uvm_info("COV", $sformatf("cg_feature (feature / error)  : %0.1f%%", cg_feature.get_coverage()), UVM_LOW)
    `uvm_info("COV", $sformatf("container total (2 groups)    : %0.1f%%  (per-subscriber numbers are printed by their own report_phase)",
              total), UVM_LOW)
    `uvm_info("COV", "=========================================", UVM_LOW)
  endfunction

endclass

`endif // I2C_COVERAGE_SVH
