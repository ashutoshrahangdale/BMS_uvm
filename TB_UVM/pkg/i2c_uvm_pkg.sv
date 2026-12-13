//-----------------------------------------------------------------------------
// i2c_uvm_pkg.sv -- single compilation package.
//
// Compilation order is dependency order and is enforced here:
//   types -> transaction items -> APB agent -> I2C bus agents -> RAL model
//         -> env config/reference models/scoreboard -> sequences -> coverage
//         -> env -> virtual sequencer -> virtual sequences -> base test
//         -> the 37 tests
//
// Batch status: docs/00_manifest.md.  Every `include below resolves to a file
// present in this delivery.
//-----------------------------------------------------------------------------
package i2c_uvm_pkg;

  import uvm_pkg::*;
  `include "uvm_macros.svh"

  //--------------------------------------------------------------- BATCH 1/5
  `include "i2c_uvm_types.svh"

  //--------------------------------------------------------------- BATCH 2/5
  `include "i2c_item.svh"
  `include "i2c_agent_cfg.svh"
  `include "i2c_sequencers.svh"

  //--------------------------------------------------------------- BATCH 1/5
  // APB4 agent
  `include "apb_seq_item.svh"
  `include "apb_sequencer.svh"
  `include "apb_driver.svh"
  `include "apb_monitor.svh"
  `include "apb_agent.svh"

  //--------------------------------------------------------------- BATCH 2/5
  // I2C bus agents and monitors
  `include "i2c_controller_agent.svh"
  `include "i2c_target_agent.svh"
  `include "i2c_bus_monitor.svh"
  `include "i2c_probe_monitor.svh"

  //--------------------------------------------------------------- BATCH 3/5
  // Register abstraction layer: policy (exclusions), model, adapter+predictor
  `include "i2c_ral_policy.svh"
  `include "i2c_reg_model.svh"
  `include "i2c_reg_adapter.svh"

  //--------------------------------------------------------------- BATCH 4/5
  // Configuration, reference models, and checking. These are available to
  // sequences so directed backdoor tests can keep the independent scoreboard
  // synchronized with intentional HDL deposits.
  `include "i2c_env_cfg.svh"
  `include "i2c_fifo_ref_model.svh"
  `include "i2c_ctrl_ref_model.svh"
  `include "i2c_tgt_ref_model.svh"
  `include "i2c_scoreboard.svh"

  //-------------------------------------------------------------- sequences
  `include "apb_sequences.svh"
  `include "i2c_controller_sequences.svh"
  `include "i2c_target_sequences.svh"
  `include "i2c_reg_sequences.svh"

  //--------------------------------------------------------------- BATCH 4/5
  // Coverage and environment
  `include "i2c_coverage.svh"
  `include "i2c_env.svh"

  //--------------------------------------------------------------- BATCH 5/5
  // Virtual sequencer, virtual sequences, tests
  `include "i2c_virtual_sequencer.svh"
  `include "i2c_base_vseq.svh"
  `include "i2c_vseqs.svh"
  `include "i2c_base_test.svh"
  `include "i2c_tests.svh"

endpackage
