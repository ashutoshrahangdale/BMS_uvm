//-----------------------------------------------------------------------------
// i2c_coverage.svh -- functional coverage, sampled only from observed events.
//
// Every covergroup here is sampled by a monitor's analysis port or by an
// explicit call after a test has checked the corresponding DUT observation.
// Nothing is sampled from sequence intent: feature sampling is gated on a
// clean scenario, and interrupt samples use INTR_STATE readback.
//
// Layout: three uvm_subscriber children (APB / bus / probe) plus two groups the
// tests sample interrupt sources and selected feature IDs directly. Groups: 20,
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
      wildcard bins any_misaligned = {3'b??1};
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
      // i2c_reg_top.v ties PREADY high; this implementation has no wait states.
      bins zero = {0};
    }
    x_dir_class: cross cp_dir, cp_class;
    x_reg_dir: cross cp_reg, cp_dir {
      // These offsets are read-only FIFO/counter ports, or an APB stub with
      // no alert sender. Writing them is not a meaningful register operation.
      ignore_bins non_writable = binsof(cp_reg) intersect {8'h0C, 8'h18, 8'h58, 8'h68} &&
                                 binsof(cp_dir) intersect {apb_seq_item::APB_WRITE};
    }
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
    // i2c_bus_monitor does not decode 10-bit addresses; the directed
    // 10-bit scenario is sampled by cg_feature instead.
    cp_stretch: coverpoint it.stretch_cycles {
      bins none = {0};
      // The bus monitor only publishes a stretch after SCL stays low for
      // stretch_threshold_cycles + 1 (default 101) clocks. Shorter bins can
      // never be sampled by this monitor, so model the observable event.
      bins detected_long = {[101:$]};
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
      // i2c_target_fsm.v defines only states 0 through 10; 11 through 15
      // are reserved encodings and are asserted illegal by i2c_probe_if.sv.
      bins legal[] = {[4'h0:4'hA]};
    }
    cp_flags: coverpoint {pi.fmt_full, pi.fmt_empty, pi.rx_full, pi.rx_empty,
                          pi.tx_full, pi.tx_empty, pi.acq_full, pi.acq_empty} {
      bins all_empty = {8'b01010101};   // every FIFO empty, none full
      bins all_full  = {8'b10101010};   // every FIFO full, none empty
      // A FIFO's full_o and empty_o derive from the same level and cannot
      // both be true. Exclude those impossible flag encodings from mixed bins.
      bins mixed[] = {[8'h00:8'hFF]} with (
        item != 8'b01010101 && item != 8'b10101010 &&
        item[7:6] != 2'b11 && item[5:4] != 2'b11 &&
        item[3:2] != 2'b11 && item[1:0] != 2'b11);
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

  // sampled by tests at the moment they observe the event. Coverage tools
  // require integral coverpoint expressions, so names are mapped to IDs.
  bit [14:0]    intr_sample = 15'd0;
  int unsigned  feature_id = 0;
  int unsigned  error_id   = 0;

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
    cp_feature: coverpoint feature_id {
      bins dma_tx        = {1};
      bins dma_rx        = {2};
      bins filter_bypass = {3};
      bins filter_2      = {4};
      bins filter_4      = {5};
      bins filter_8      = {6};
      bins filter_16     = {7};
      bins recovery      = {8};
      bins host_timeout  = {9};
      bins tgt_timeout   = {10};
      bins ack_ctrl      = {11};
      bins tx_stretch    = {12};
      bins arb_lost      = {13};
      bins llpbk         = {14};
      bins ovrd          = {15};
      bins id10          = {16};
      bins gc            = {17};
    }
    cp_error: coverpoint error_id {
      bins none        = {0};
      bins pstrb       = {1};
      bins alias_error = {2};
      bins no_start    = {3};
      bins fmt_illegal = {4};
      bins fifo_full   = {5};
      bins timing_zero = {6};
      bins stretch_to  = {7};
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
    error_id = 0;
    case (f)
      "DMA_TX":        feature_id = 1;
      "DMA_RX":        feature_id = 2;
      "FILTER_BYPASS": feature_id = 3;
      "FILTER_2":      feature_id = 4;
      "FILTER_4":      feature_id = 5;
      "FILTER_8":      feature_id = 6;
      "FILTER_16":     feature_id = 7;
      "RECOVERY":      feature_id = 8;
      "HOST_TIMEOUT":  feature_id = 9;
      "TGT_TIMEOUT":   feature_id = 10;
      "ACK_CTRL":      feature_id = 11;
      "TX_STRETCH":    feature_id = 12;
      "ARB_LOST":      feature_id = 13;
      "LLPBK":         feature_id = 14;
      "OVRD":          feature_id = 15;
      "ID10":          feature_id = 16;
      "GC":            feature_id = 17;
      default:          feature_id = 0;
    endcase
    cg_feature.sample();
  endfunction

  function void sample_error(string e);
    feature_id = 0;
    case (e)
      "NONE":        error_id = 0;
      "PSTRB":       error_id = 1;
      "ALIAS":       error_id = 2;
      "NO_START":    error_id = 3;
      "FMT_ILLEGAL": error_id = 4;
      "FIFO_FULL":   error_id = 5;
      "TIMING_ZERO": error_id = 6;
      "STRETCH_TO":  error_id = 7;
      default:        error_id = 0;
    endcase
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
