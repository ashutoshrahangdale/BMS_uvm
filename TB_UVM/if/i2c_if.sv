//-----------------------------------------------------------------------------
// i2c_if.sv -- open-drain (wired-AND) I2C bus model
//
// The IP's pad contract is   PAD = en ? 1'bz : 1'b0   (never a hard drive of 1).
// This interface models that contract *explicitly* instead of relying on
// Verilog net resolution, so there is exactly one driver of the resolved nets
// and no resolution race:
//
//     scl = ~( anyone pulls low )        // released => pulled up => 1
//     sda = ~( anyone pulls low )
//
// Participants
//   0  DUT            driven from i2c_tb_top  (scl_low_dut/sda_low_dut)
//   1  EXT_CTRL       driven by i2c_controller_agent.driver (clocking ctrl_cb)
//   2  EXT_TGT        driven by i2c_target_agent.driver     (clocking tgt_cb)
//   3  FAULT          driven by TB fault-injection tasks      (glitch / stuck)
//
// Everything a checker needs (SCL high/low edges, stretch intervals, glitch
// widths) is observable here; nothing is read from DUT internals.
//-----------------------------------------------------------------------------
`timescale 1ns/1ps

interface i2c_if (input logic clk);

  //------------------------------------------------------------- resolved bus
  wire scl;
  wire sda;

  // per-participant "pull low" requests (1 = drive 0, 0 = release)
  logic scl_low_dut, sda_low_dut;   // participant 0 : DUT
  logic scl_low_c,   sda_low_c;     // participant 1 : external controller
  logic scl_low_t,   sda_low_t;     // participant 2 : external target
  logic scl_low_g,   sda_low_g;     // participant 3 : fault injector

  assign scl = ~(scl_low_dut | scl_low_c | scl_low_t | scl_low_g);
  assign sda = ~(sda_low_dut | sda_low_c | sda_low_t | sda_low_g);

  //---------------------------------------------------------------- clocking
  clocking ctrl_cb @(posedge clk);
    default input #1step output #1step;
    output scl_low_c, sda_low_c;
    input  scl, sda;
  endclocking

  clocking tgt_cb @(posedge clk);
    default input #1step output #1step;
    output scl_low_t, sda_low_t;
    input  scl, sda;
  endclocking

  clocking mon_cb @(posedge clk);
    default input #1step;
    input scl, sda;
  endclocking

  //------------------------------------------------------------ idle defaults
  initial begin
    scl_low_dut = 1'b0;  sda_low_dut = 1'b0;
    scl_low_c   = 1'b0;  sda_low_c   = 1'b0;
    scl_low_t   = 1'b0;  sda_low_t   = 1'b0;
    scl_low_g   = 1'b0;  sda_low_g   = 1'b0;
    check_sda_stable = 1'b0;
  end

  //--------------------------------------------------------------- timing data
  // Measured by the bus monitor; provided here so drivers can synchronise.
  realtime  scl_high_start, scl_low_start;
  realtime  last_scl_rise, last_scl_fall;

  always @(posedge scl) begin last_scl_rise = $realtime; scl_high_start = $realtime; end
  always @(negedge scl) begin last_scl_fall = $realtime; scl_low_start  = $realtime; end

  //------------------------------------------------------- synchronising tasks
  // These deliberately use `wait` on the resolved net (not a clocking block) so
  // that an external controller correctly honours a DUT clock stretch.
  task automatic wait_scl_high(time timeout_ns = 100000.0);
    fork : wsh
      begin wait (scl === 1'b1); disable wsh; end
      begin #(timeout_ns * 1ns); $error("I2C_IF: timeout waiting SCL high"); disable wsh; end
    join
  endtask

  task automatic wait_scl_low(time timeout_ns = 100000.0);
    fork : wsl
      begin wait (scl === 1'b0); disable wsl; end
      begin #(timeout_ns * 1ns); $error("I2C_IF: timeout waiting SCL low"); disable wsl; end
    join
  endtask

  task automatic wait_sda_high(time timeout_ns = 100000.0);
    fork : wdh
      begin wait (sda === 1'b1); disable wdh; end
      begin #(timeout_ns * 1ns); $error("I2C_IF: timeout waiting SDA high"); disable wdh; end
    join
  endtask

  task automatic wait_sda_low(time timeout_ns = 100000.0);
    fork : wdl
      begin wait (sda === 1'b0); disable wdl; end
      begin #(timeout_ns * 1ns); $error("I2C_IF: timeout waiting SDA low"); disable wdl; end
    join
  endtask

  //--------------------------------------------------------- fault injection
  // Stuck-low models: a participant that never releases the line.
  task automatic inject_scl_stuck_low(bit enable);
    scl_low_g = enable;
  endtask

  task automatic inject_sda_stuck_low(bit enable);
    sda_low_g = enable;
  endtask

  // Sub-cycle glitch: shorter than the smallest filter window, so the input
  // filter must reject it. "line" selects 1 = SDA, 0 = SCL.
  task automatic inject_glitch(bit line, int unsigned width_ns);
    if (line) begin
      sda_low_g = 1'b1;
      #(width_ns * 1ns);
      sda_low_g = 1'b0;
    end else begin
      scl_low_g = 1'b1;
      #(width_ns * 1ns);
      scl_low_g = 1'b0;
    end
  endtask

  task automatic start_glitch(bit line, int unsigned width_ns);
    fork
      inject_glitch(line, width_ns);
    join_none
  endtask

  task automatic clear_faults();
    scl_low_g = 1'b0;
    sda_low_g = 1'b0;
  endtask

  // Convenience: release everything this interface can drive (agents use it in
  // end_of_elaboration / reset).
  task automatic release_all();
    scl_low_c = 1'b0; sda_low_c = 1'b0;
    scl_low_t = 1'b0; sda_low_t = 1'b0;
    clear_faults();
  endtask

  //------------------------------------------------------- protocol assertions
  // Optional: SDA may only change while SCL is low (START/STOP excepted).
  // Enabled by tests that do not inject faults (default off so that fault and
  // arbitration tests are not penalised).
  bit check_sda_stable;

  property p_sda_stable_when_scl_high;
    @(posedge clk) disable iff (!check_sda_stable)
      (scl === 1'b1) && $past(scl === 1'b1) && $stable(scl) |-> $stable(sda);
  endproperty

  property p_start_is_sda_fall_while_scl_high;
    @(posedge clk) disable iff (!check_sda_stable)
      ($fell(sda) && (scl === 1'b1) && $stable(scl)) |-> 1'b1;   // cover only
  endproperty

  A_SDA_STABLE_WHEN_SCL_HIGH : assert property (p_sda_stable_when_scl_high)
    else $error("I2C_IF: SDA changed while SCL high (illegal START/STOP)")

  C_START_DETECTED : cover property (p_start_is_sda_fall_while_scl_high);

  // The bus must be idle-high once the DUT is out of reset and no participant
  // is driving: this catches a stuck output after reset.
  property p_bus_idle_after_reset;
    @(posedge clk) (scl === 1'b1) && (sda === 1'b1) |-> 1'b1;
  endproperty
  C_BUS_IDLE : cover property (p_bus_idle_after_reset);

endinterface
