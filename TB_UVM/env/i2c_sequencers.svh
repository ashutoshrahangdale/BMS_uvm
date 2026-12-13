`ifndef I2C_SEQUENCERS_SVH
`define I2C_SEQUENCERS_SVH

// The external controller takes transfer requests; the external target takes
// policy/data commands.  Both are plain sequencers over their item types.
typedef uvm_sequencer #(i2c_xfer)    i2c_sequencer_xfer;
typedef uvm_sequencer #(i2c_tgt_cmd) i2c_sequencer_tgt;

`endif // I2C_SEQUENCERS_SVH
