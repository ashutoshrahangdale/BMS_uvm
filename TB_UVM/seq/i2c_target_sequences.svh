//-----------------------------------------------------------------------------
// i2c_target_sequences.svh -- policy/data commands for the EXTERNAL target
// agent (used when the DUT drives as controller: MODE_CTRL_ONLY).
//-----------------------------------------------------------------------------
`ifndef I2C_TARGET_SEQUENCES_SVH
`define I2C_TARGET_SEQUENCES_SVH

class i2c_tgt_base_seq extends uvm_sequence #(i2c_tgt_cmd);
  `uvm_object_utils(i2c_tgt_base_seq)
  `uvm_declare_p_sequencer(i2c_sequencer_tgt)

  function new(string name = "i2c_tgt_base_seq");
    super.new(name);
  endfunction

  task automatic load_tx(bit [7:0] bytes[$]);
    i2c_tgt_cmd c;
    c = i2c_tgt_cmd::type_id::create("load");
    start_item(c);
    if (!c.randomize() with {cmd == TGT_CMD_LOAD_TX;})
      `uvm_fatal("I2C_TGT_SEQ", "randomisation failed")
    c.tx_data.delete();
    foreach (bytes[i]) c.tx_data.push_back(bytes[i]);
    finish_item(c);
  endtask

  task automatic set_policy(bit ack_addr, bit ack_data);
    i2c_tgt_cmd c;
    c = i2c_tgt_cmd::type_id::create("pol");
    start_item(c);
    if (!c.randomize() with {cmd == TGT_CMD_SET_POLICY;
                             ack_addr == local::ack_addr;
                             ack_data == local::ack_data;})
      `uvm_fatal("I2C_TGT_SEQ", "randomisation failed")
    finish_item(c);
  endtask

  task automatic set_stretch(bit en, int unsigned cycles);
    i2c_tgt_cmd c;
    c = i2c_tgt_cmd::type_id::create("str");
    start_item(c);
    if (!c.randomize() with {cmd == TGT_CMD_SET_STRETCH;
                             stretch_en == local::en;
                             stretch_cycles == local::cycles;})
      `uvm_fatal("I2C_TGT_SEQ", "randomisation failed")
    finish_item(c);
  endtask

  task automatic clear_queues();
    i2c_tgt_cmd c;
    c = i2c_tgt_cmd::type_id::create("clr");
    start_item(c);
    if (!c.randomize() with {cmd == TGT_CMD_CLEAR;})
      `uvm_fatal("I2C_TGT_SEQ", "randomisation failed")
    finish_item(c);
  endtask

  task body();
    // This is the helper carrier for target policy commands.  Subclasses send
    // commands; a virtual sequence calls load_tx/set_policy/set_stretch directly.
    `uvm_info("I2C_TGT_SEQ", "i2c_tgt_base_seq body: no command issued (use helpers)", UVM_HIGH)
  endtask

endclass

//---------------------------------------------------------------- answer reads
class i2c_tgt_provide_read_data_seq extends i2c_tgt_base_seq;
  `uvm_object_utils(i2c_tgt_provide_read_data_seq)
  rand int unsigned n_bytes;
  rand bit [7:0]    start_val;
  constraint c { n_bytes inside {[1:64]}; }
  function new(string name = "i2c_tgt_provide_read_data_seq");
    super.new(name);
  endfunction
  task body();
    bit [7:0] q[$];
    q.delete();
    for (int i = 0; i < n_bytes; i++) q.push_back(start_val + i);
    load_tx(q);
  endtask
endclass

//----------------------------------------------------------- NACK everything
class i2c_tgt_nack_all_seq extends i2c_tgt_base_seq;
  `uvm_object_utils(i2c_tgt_nack_all_seq)
  function new(string name = "i2c_tgt_nack_all_seq");
    super.new(name);
  endfunction
  task body();
    set_policy(.ack_addr(1'b0), .ack_data(1'b0));
  endtask
endclass

//----------------------------------------------------------- clock stretching
class i2c_tgt_stretch_seq extends i2c_tgt_base_seq;
  `uvm_object_utils(i2c_tgt_stretch_seq)
  rand int unsigned cycles;
  constraint c { cycles inside {[1:500]}; }
  function new(string name = "i2c_tgt_stretch_seq");
    super.new(name);
  endfunction
  task body();
    set_stretch(1'b1, cycles);
  endtask
endclass

`endif // I2C_TARGET_SEQUENCES_SVH
