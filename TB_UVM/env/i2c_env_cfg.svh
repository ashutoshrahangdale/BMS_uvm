//-----------------------------------------------------------------------------
// i2c_env_cfg.svh -- environment configuration.
//
// One object decides what the environment builds: which agents are active, and
// therefore which topology the test runs in (docs/02_verification_plan.md §4):
//
//   MODE_CTRL_ONLY : DUT is the controller; the external target agent answers.
//   MODE_TGT_ONLY  : DUT is the target;     the external controller agent drives.
//   MODE_LOOPBACK  : DUT is both ends;      no external bus driver at all.
//
// The three modes are not cosmetic: the scoreboard switches its bus-side
// prediction on the mode, so a test must set it before build_phase.
//-----------------------------------------------------------------------------
`ifndef I2C_ENV_CFG_SVH
`define I2C_ENV_CFG_SVH

class i2c_env_cfg extends uvm_object;
  `uvm_object_utils(i2c_env_cfg)

  //---------------------------------------------------------------- topology
  i2c_test_mode_e mode = MODE_LOOPBACK;

  // which agents to build (derive from mode with configure_for_mode())
  bit has_apb_agent    = 1'b1;   // active APB master -- always needed
  bit has_ctrl_agent   = 1'b0;   // external I2C controller (drives the bus)
  bit has_tgt_agent    = 1'b1;   // external I2C target (answers the bus)
  bit has_bus_monitor  = 1'b1;   // passive bus decoder
  bit has_probe_monitor= 1'b1;   // internal signal snapshot (needs read access)

  //---------------------------------------------------------------- checkers
  bit has_scoreboard   = 1'b1;
  bit has_coverage     = 1'b1;
  bit has_ral          = 1'b1;   // build the register model + predictor

  // Records a violation instead of reporting it.  Only ever set by a test that
  // targets a known bug (O5 ACQ-full loss, O10 zero timing); the reason string
  // is printed in the report so an "expected" failure can never hide.
  bit allow_known_bug  = 1'b0;
  string known_bug_reason = "";

  //---------------------------------------------------------------- knobs
  int unsigned fifo_latency = 2;      // pclk cycles, FIFO side effect (N4)
  time         pclk_period  = 10ns;   // must match the clock the top generates
  int unsigned bus_match_timeout_ns = 200_000;  // predicted symbol never seen

  //------------------------------------------------------ sub-configurations
  i2c_ctrl_cfg ctrl_cfg;
  i2c_tgt_cfg  tgt_cfg;

  function new(string name = "i2c_env_cfg");
    super.new(name);
  endfunction

  function void configure_for_mode(i2c_test_mode_e m);
    mode = m;
    case (m)
      MODE_CTRL_ONLY: begin
        has_ctrl_agent = 1'b0;
        has_tgt_agent  = 1'b1;
      end
      MODE_TGT_ONLY: begin
        has_ctrl_agent = 1'b1;
        has_tgt_agent  = 1'b0;
      end
      MODE_LOOPBACK: begin
        has_ctrl_agent = 1'b0;
        has_tgt_agent  = 1'b0;
      end
      default: begin
        has_ctrl_agent = 1'b0;
        has_tgt_agent  = 1'b0;
      end
    endcase
  endfunction

  function string mode_name();
    case (mode)
      MODE_CTRL_ONLY: return "CTRL_ONLY";
      MODE_TGT_ONLY : return "TGT_ONLY";
      MODE_LOOPBACK : return "LOOPBACK";
      default       : return "UNKNOWN";
    endcase
  endfunction

  function void post_randomize();
    // keep the agent enables consistent with the mode unless a test overrode
    // them explicitly *after* configure_for_mode()
  endfunction

endclass

`endif // I2C_ENV_CFG_SVH
