//-----------------------------------------------------------------------------
// i2c_agent_cfg.svh -- timing/policy configuration for the two external agents.
//
// All timing is in pclk cycles so that tests stay valid when the TB clock or
// the DUT's TIMING* registers change.  Defaults correspond to the standard-mode
// values the RTL itself uses in the reference configuration.
//-----------------------------------------------------------------------------
`ifndef I2C_AGENT_CFG_SVH
`define I2C_AGENT_CFG_SVH

class i2c_ctrl_cfg extends uvm_object;
  // bus timing, in pclk cycles
  rand int unsigned t_high      = 20;
  rand int unsigned t_low       = 24;
  rand int unsigned t_su_dat    = 4;
  rand int unsigned t_hd_dat    = 4;
  rand int unsigned t_su_sta    = 12;
  rand int unsigned t_hd_sta    = 12;
  rand int unsigned t_su_sto    = 12;
  rand int unsigned t_buf       = 16;
  rand int unsigned wait_timeout_cycles = 20000;  // stretch/sync watchdog

  // behaviour
  rand bit allow_stretch_by_peer = 1'b1;          // honour a stretched SCL
  rand int unsigned inter_byte_gap = 0;

  `uvm_object_utils(i2c_ctrl_cfg)
  function new(string name = "i2c_ctrl_cfg");
    super.new(name);
  endfunction
endclass

class i2c_tgt_cfg extends uvm_object;
  rand bit [6:0]  addr0 = 7'h50;
  rand bit [6:0]  mask0 = 7'h7F;      // 0 would DISABLE the address in the DUT; here 0x7F = full match
  rand bit [6:0]  addr1 = 7'h51;
  rand bit [6:0]  mask1 = 7'h7F;
  rand bit        gc_en = 1'b0;
  rand bit        addr10_en = 1'b0;
  rand bit [9:0]  addr10 = 10'h150;

  // ACK / NACK policy
  rand bit        ack_addr = 1'b1;
  rand bit        ack_data = 1'b1;
  rand bit        nack_after_n_bytes_en = 1'b0;
  rand int unsigned nack_after_n_bytes = 4;

  // clock stretching (external target stretches the DUT controller)
  rand bit        stretch_en = 1'b0;
  rand int unsigned stretch_cycles = 8;      // per stretched clock
  rand bit        stretch_on_empty_tx = 1'b1;
  rand int unsigned max_stretch_cycles = 20000;

  // data
  rand bit [7:0]  fill_byte = 8'hA5;         // reply when the TX queue is empty

  `uvm_object_utils(i2c_tgt_cfg)
  function new(string name = "i2c_tgt_cfg");
    super.new(name);
  endfunction

  function bit addr_matches(bit [6:0] a);
    bit m0 = (mask0 != 7'd0) && ((a & mask0) == (addr0 & mask0));
    bit m1 = (mask1 != 7'd0) && ((a & mask1) == (addr1 & mask1));
    return m0 || m1;
  endfunction
endclass

`endif // I2C_AGENT_CFG_SVH
