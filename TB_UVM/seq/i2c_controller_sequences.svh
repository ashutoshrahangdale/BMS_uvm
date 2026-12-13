//-----------------------------------------------------------------------------
// i2c_controller_sequences.svh -- stimulus for the EXTERNAL controller agent
// (used when the DUT is configured as a target: MODE_TGT_ONLY).
//-----------------------------------------------------------------------------
`ifndef I2C_CONTROLLER_SEQUENCES_SVH
`define I2C_CONTROLLER_SEQUENCES_SVH

class i2c_ctrl_base_seq extends uvm_sequence #(i2c_xfer);
  `uvm_object_utils(i2c_ctrl_base_seq)
  `uvm_declare_p_sequencer(i2c_sequencer_xfer)

  function new(string name = "i2c_ctrl_base_seq");
    super.new(name);
  endfunction

  // Build and send one transfer; returns the completed item for inspection.
  task automatic do_xfer(i2c_xfer req);
    start_item(req);
    if (!req.randomize())
      `uvm_fatal("I2C_CTRL_SEQ", "i2c_xfer randomisation failed")
    finish_item(req);
    `uvm_info("I2C_CTRL_SEQ", req.convert2string(), UVM_MEDIUM)
  endtask

  //--------------------------------------------------- convenience constructors
  task automatic write_to(bit [9:0] a, bit [7:0] bytes[$], bit ten = 1'b0,
                          bit stop = 1'b1, int unsigned idle = 0);
    i2c_xfer req;
    req = i2c_xfer::type_id::create("wr");
    start_item(req);
    if (!req.randomize() with {dir == XFER_WRITE; addr == a; addr10 == ten;
                               stop_after == stop; pre_idle == idle;
                               wdata.size() == bytes.size();})
      `uvm_fatal("I2C_CTRL_SEQ", "write randomisation failed")
    foreach (bytes[i]) req.wdata[i] = bytes[i];
    finish_item(req);
  endtask

  task automatic read_from(bit [9:0] a, int unsigned n, bit ten = 1'b0,
                           bit stop = 1'b1, bit nack_last = 1'b1,
                           int unsigned idle = 0, output bit [7:0] got[$]);
    i2c_xfer req;
    req = i2c_xfer::type_id::create("rd");
    start_item(req);
    if (!req.randomize() with {dir == XFER_READ; addr == a; addr10 == ten;
                               num_rd == n; stop_after == stop;
                               nack_last == nack_last; pre_idle == idle;})
      `uvm_fatal("I2C_CTRL_SEQ", "read randomisation failed")
    finish_item(req);
    got.delete();
    foreach (req.rdata[i]) got.push_back(req.rdata[i]);
  endtask

endclass

//=============================================================================
class i2c_ctrl_write_seq extends i2c_ctrl_base_seq;
  `uvm_object_utils(i2c_ctrl_write_seq)
  rand bit [9:0] addr;
  rand bit       addr10;
  rand int unsigned num_bytes;
  rand bit       stop_after;
  bit [7:0] payload[$];
  constraint c { num_bytes inside {[1:16]}; soft addr10 == 1'b0; soft stop_after == 1'b1; }
  function new(string name = "i2c_ctrl_write_seq");
    super.new(name);
  endfunction
  task body();
    bit [7:0] q[$];
    q.delete();
    for (int i = 0; i < num_bytes; i++) q.push_back($urandom_range(0,255));
    payload = q;
    write_to(addr, q, addr10, stop_after);
  endtask
endclass

class i2c_ctrl_read_seq extends i2c_ctrl_base_seq;
  `uvm_object_utils(i2c_ctrl_read_seq)
  rand bit [9:0] addr;
  rand bit       addr10;
  rand int unsigned num_bytes;
  rand bit       nack_last;
  constraint c { num_bytes inside {[1:32]}; soft addr10 == 1'b0; soft nack_last == 1'b1; }
  function new(string name = "i2c_ctrl_read_seq");
    super.new(name);
  endfunction
  task body();
    bit [7:0] got[$];
    read_from(addr, num_bytes, addr10, 1'b1, nack_last, 0, got);
  endtask
endclass

// write pointer then read it back in one transaction using a repeated START
class i2c_ctrl_write_read_seq extends i2c_ctrl_base_seq;
  `uvm_object_utils(i2c_ctrl_write_read_seq)
  rand bit [9:0] addr;
  rand bit [7:0] ptr;
  rand int unsigned num_bytes;
  constraint c { num_bytes inside {[1:16]}; }
  function new(string name = "i2c_ctrl_write_read_seq");
    super.new(name);
  endfunction
  task body();
    bit [7:0] q[$], got[$];
    q.delete(); q.push_back(ptr);
    write_to(addr, q, 1'b0, 1'b0);              // no STOP: hold the bus
    read_from(addr, num_bytes, 1'b0, 1'b1, 1'b1, 0, got);
  endtask
endclass

// two transfers where the second opens with a repeated START
class i2c_ctrl_rstart_seq extends i2c_ctrl_base_seq;
  `uvm_object_utils(i2c_ctrl_rstart_seq)
  rand bit [9:0] addr;
  function new(string name = "i2c_ctrl_rstart_seq");
    super.new(name);
  endfunction
  task body();
    i2c_xfer req;
    bit [7:0] q[$];
    q.delete(); q.push_back(8'h11);
    write_to(addr, q, 1'b0, 1'b0);
    req = i2c_xfer::type_id::create("rs");
    start_item(req);
    if (!req.randomize() with {dir == XFER_READ; addr == local::addr;
                               rstart_before == 1'b1; num_rd == 2; stop_after == 1'b1;})
      `uvm_fatal("I2C_CTRL_SEQ", "randomisation failed")
    finish_item(req);
  endtask
endclass

// transfer deliberately abandoned: no STOP, lines released
class i2c_ctrl_abandon_seq extends i2c_ctrl_base_seq;
  `uvm_object_utils(i2c_ctrl_abandon_seq)
  rand bit [9:0] addr;
  function new(string name = "i2c_ctrl_abandon_seq");
    super.new(name);
  endfunction
  task body();
    bit [7:0] q[$];
    q.delete(); q.push_back(8'h5A);
    write_to(addr, q, 1'b0, 1'b0);       // stop_after = 0
  endtask
endclass

// address that nobody answers (address NACK path)
class i2c_ctrl_addr_nack_seq extends i2c_ctrl_base_seq;
  `uvm_object_utils(i2c_ctrl_addr_nack_seq)
  rand bit [6:0] addr;
  constraint c { addr inside {[7'h08:7'h77]}; }
  function new(string name = "i2c_ctrl_addr_nack_seq");
    super.new(name);
  endfunction
  task body();
    bit [7:0] q[$];
    q.delete(); q.push_back(8'h00);
    write_to({3'd0, addr}, q, 1'b0, 1'b1);
  endtask
endclass

// 10-bit addressing transfer
class i2c_ctrl_10bit_seq extends i2c_ctrl_base_seq;
  `uvm_object_utils(i2c_ctrl_10bit_seq)
  rand bit [9:0] addr;
  rand xfer_dir_e dir;
  constraint c { addr inside {[10'h100:10'h3FF]}; }
  function new(string name = "i2c_ctrl_10bit_seq");
    super.new(name);
  endfunction
  task body();
    bit [7:0] q[$], got[$];
    if (dir == XFER_WRITE) begin
      q.delete(); q.push_back(8'hC3);
      write_to(addr, q, 1'b1, 1'b1);
    end else begin
      read_from(addr, 1, 1'b1, 1'b1, 1'b1, 0, got);
    end
  endtask
endclass

// free-running random traffic
class i2c_ctrl_random_seq extends i2c_ctrl_base_seq;
  `uvm_object_utils(i2c_ctrl_random_seq)
  rand int unsigned num_xfers;
  rand bit [9:0]   addr_lo, addr_hi;
  rand bit         allow_10bit;
  constraint c { num_xfers inside {[1:64]};
                 soft allow_10bit == 1'b0;
                 addr_lo <= addr_hi;
                 !allow_10bit -> addr_hi <= 10'd127;   // 7-bit traffic stays legal
                 allow_10bit  -> addr_lo >= 10'd128; }
  function new(string name = "i2c_ctrl_random_seq");
    super.new(name);
  endfunction
  task body();
    i2c_xfer req;
    repeat (num_xfers) begin
      req = i2c_xfer::type_id::create("rnd");
      start_item(req);
      if (!req.randomize() with {
            addr inside {[addr_lo:addr_hi]};
            addr10 == local::allow_10bit;
            wdata.size() inside {[0:8]};
            num_rd inside {[0:16]};})
        `uvm_fatal("I2C_CTRL_SEQ", "randomisation failed")
      finish_item(req);
    end
  endtask
endclass

`endif // I2C_CONTROLLER_SEQUENCES_SVH
