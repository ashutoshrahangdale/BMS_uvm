//-----------------------------------------------------------------------------
// i2c_tb_top.sv -- testbench top: clock/reset, interfaces, DUT, SVA bind.
//
// Hierarchy of the verification environment (created by UVM inside run_test):
//   uvm_test_top (= i2c_base_test and children)
//     .env            i2c_env
//       .apb_agent          apb_agent        (active, APB4 master)
//       .i2c_ctrl_agent     i2c_controller_agent (external controller)
//       .i2c_tgt_agent      i2c_target_agent     (external target)
//       .bus_monitor        i2c_bus_monitor   (passive)
//       .probe_monitor      i2c_probe_monitor (passive, optional)
//       .reg_model          i2c_reg_model
//       .scoreboard         i2c_scoreboard
//       .coverage           i2c_coverage
//
// Runtime plusargs
//   +UVM_TESTNAME=<test>   (standard UVM)
//   +PCLK_MHZ=<n>          APB clock, default 100 MHz (25/50/100/200 are the
//                          matrix points in tests.list)
//   +WAVE                  VCD dump to waves/i2c_tb.vcd
//   +TIMEOUT_NS=<n>        watchdog, default 20 ms
//-----------------------------------------------------------------------------
`timescale 1ns/1ps

module i2c_tb_top;

  import uvm_pkg::*;
  `include "uvm_macros.svh"
  import i2c_uvm_pkg::*;

  //----------------------------------------------------------------- clock
  // The period is a *runtime* value: +PCLK_MHZ=<n> sweeps the clock without a
  // TB edit.  p_clk waits for clk_go so the plusarg is read before the first
  // half-period is computed -- otherwise the first edge races the plusarg and
  // a 25 MHz run would silently start with a 5 ns half-period.
  realtime clk_period_ns = 10.0;              // 100 MHz default
  logic    pclk   = 1'b0;
  logic    clk_go = 1'b0;

  initial begin : p_clk
    wait (clk_go);
    forever #(clk_period_ns/2.0) pclk = ~pclk;
  end

  //------------------------------------------------------------ interfaces
  i2c_reset_if  rst (.clk(pclk));
  apb_if        apb (.pclk(pclk), .presetn(rst.presetn));
  i2c_if        i2c (.clk(pclk));
  i2c_ctrl_if   ctl (.clk(pclk), .presetn(rst.presetn));
  i2c_probe_if  prb (.clk(pclk));

  //--------------------------------------------------------------------- DUT
  wire dut_scl_o, dut_sda_o;

  i2c_apb_top dut (
    .pclk_i          (pclk),
    .presetn_i       (rst.presetn),

    .psel_i          (apb.psel),
    .penable_i       (apb.penable),
    .pwrite_i        (apb.pwrite),
    .paddr_i         (apb.paddr),
    .pwdata_i        (apb.pwdata),
    .pstrb_i         (apb.pstrb),
    .pprot_i         (apb.pprot),
    .prdata_o        (apb.prdata),
    .pready_o        (apb.pready),
    .pslverr_o       (apb.pslverr),

    // open-drain pad contract: *_o = 1 releases the line
    .scl_i           (i2c.scl),
    .sda_i           (i2c.sda),
    .scl_o           (dut_scl_o),
    .sda_o           (dut_sda_o),

    .intr_o          (ctl.intr),
    .intr_combined_o (ctl.intr_combined),
    .dma_tx_req_o    (ctl.dma_tx_req),
    .dma_rx_req_o    (ctl.dma_rx_req)
  );

  // DUT is participant 0 of the wired-AND bus
  assign i2c.scl_low_dut = ~dut_scl_o;
  assign i2c.sda_low_dut = ~dut_sda_o;

  //------------------------------------------------- internal probes (read-only)
  // FIFO levels are exposed as wires at the i2c_apb_top boundary.
  assign prb.fmt_lvl    = dut.fmt_lvl;
  assign prb.rx_lvl     = dut.rx_lvl;
  assign prb.tx_lvl     = dut.tx_lvl;
  assign prb.acq_lvl    = dut.acq_lvl;
  assign prb.fmt_full   = dut.u_core.u_fmt_fifo.full_o;
  assign prb.fmt_empty  = dut.u_core.u_fmt_fifo.empty_o;
  assign prb.rx_full    = dut.u_core.u_rx_fifo.full_o;
  assign prb.rx_empty   = dut.u_core.u_rx_fifo.empty_o;
  assign prb.tx_full    = dut.u_core.u_tx_fifo.full_o;
  assign prb.tx_empty   = dut.u_core.u_tx_fifo.empty_o;
  assign prb.acq_full   = dut.u_core.u_acq_fifo.full_o;
  assign prb.acq_empty  = dut.u_core.u_acq_fifo.empty_o;
  assign prb.ctrl_state = dut.u_core.u_controller.state_q;
  assign prb.tgt_state  = dut.u_core.u_target.state_q;
  assign prb.scl_flt    = dut.u_core.scl_flt;
  assign prb.sda_flt    = dut.u_core.sda_flt;
  assign prb.bus_free   = dut.u_core.bus_free;

  //------------------------------------------------------------- waveforms
  // This is a separate module-scope process; it must not be nested inside
  // p_run (SystemVerilog initial blocks are module items, not statements).
  initial begin : p_waveforms
    if ($test$plusargs("WAVE")) begin
      $dumpfile("waves/i2c_tb.vcd");
      $dumpvars(0, i2c_tb_top);
      $display("[TB] VCD dump enabled -> waves/i2c_tb.vcd");
    end
  end

  //--------------------------------------------------------------- watchdog
  initial begin : p_watchdog
    longint unsigned timeout_ns;
    if (!$value$plusargs("TIMEOUT_NS=%d", timeout_ns)) timeout_ns = 20_000_000; // 20 ms
    #(timeout_ns * 1ns);
    `uvm_fatal("TB_WATCHDOG", $sformatf("simulation exceeded %0t ns", timeout_ns))
  end

  //----------------------------------------------------------- config + run
  // Everything that must happen before the environment is built sits in ONE
  // initial block, in order: plusarg -> clock release -> config_db -> run_test.
  // Keeping the config_db writes and run_test together avoids a race with the
  // UVM build phase.
  initial begin : p_run
    string       test_name;
    int unsigned mhz;

    if ($value$plusargs("PCLK_MHZ=%d", mhz) && mhz > 0) begin
      clk_period_ns = 1000.0 / mhz;
      $display("[TB] +PCLK_MHZ=%0d -> clock period %0.2f ns", mhz, clk_period_ns);
    end
    clk_go = 1'b1;

    uvm_config_db#(virtual apb_if)::set        (null, "*", "apb_vif",   apb);
    uvm_config_db#(virtual i2c_if)::set        (null, "*", "i2c_vif",   i2c);
    uvm_config_db#(virtual i2c_ctrl_if)::set   (null, "*", "ctl_vif",   ctl);
    uvm_config_db#(virtual i2c_probe_if)::set  (null, "*", "probe_vif", prb);
    uvm_config_db#(virtual i2c_reset_if)::set  (null, "*", "rst_vif",   rst);
    uvm_config_db#(realtime)::set              (null, "*", "clk_period_ns", clk_period_ns);

    if (!$value$plusargs("UVM_TESTNAME=%s", test_name)) test_name = "i2c_smoke_test";
    $display("[TB] starting test '%s' at %0t", test_name, $realtime);
    run_test(test_name);
  end

endmodule
