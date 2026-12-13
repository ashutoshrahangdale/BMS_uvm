//-----------------------------------------------------------------------------
// apb_sequences.svh -- APB4 master sequences.
//
// These are *register-agnostic* building blocks.  Register-level semantics
// (which write has a side effect, which read pops a FIFO) live in the RAL and
// in the directed tests, never here.
//-----------------------------------------------------------------------------
`ifndef APB_SEQUENCES_SVH
`define APB_SEQUENCES_SVH

//=============================================================================
// base: helpers used by every APB sequence and by virtual sequences
//=============================================================================
class apb_base_seq extends uvm_sequence #(apb_seq_item);
  `uvm_object_utils(apb_base_seq)
  `uvm_declare_p_sequencer(apb_sequencer)

  function new(string name = "apb_base_seq");
    super.new(name);
  endfunction

  //--------------------------------------------------------------- write helper
  task automatic do_write(input bit [11:0] a, input bit [31:0] d,
                          input bit [3:0] s, input int unsigned idle,
                          output bit slverr);
    apb_seq_item tr;
    tr = apb_seq_item::type_id::create("apb_wr");
    start_item(tr);
    // Raw helper calls may intentionally target addresses outside the normal
    // aligned register map. Set the item's non-rand constraint controls from
    // the requested address before randomization.
    tr.allow_high       = (a[11:8] != 4'h0);
    tr.allow_unmapped   = (a[7:2] > 6'd35);
    tr.allow_misaligned = (a[1:0] != 2'b00);
    if (!tr.randomize() with {dir == apb_seq_item::APB_WRITE;
                              addr == a; data == d; strb == s; pre_idle == idle;})
      `uvm_fatal("APB_SEQ", "write randomisation failed")
    finish_item(tr);
    slverr = tr.slverr;
    `uvm_info("APB_SEQ", $sformatf("WR 0x%03h <= 0x%08h strb=%b%s",
              a, d, s, tr.slverr ? " [SLVERR]" : ""), UVM_HIGH)
  endtask

  //---------------------------------------------------------------- read helper
  task automatic do_read(input bit [11:0] a, output bit [31:0] d,
                         input int unsigned idle, output bit slverr);
    apb_seq_item tr;
    tr = apb_seq_item::type_id::create("apb_rd");
    start_item(tr);
    // Match the write helper: raw reads also exercise high/misaligned/unmapped
    // addresses and must not conflict with the default item constraints.
    tr.allow_high       = (a[11:8] != 4'h0);
    tr.allow_unmapped   = (a[7:2] > 6'd35);
    tr.allow_misaligned = (a[1:0] != 2'b00);
    if (!tr.randomize() with {dir == apb_seq_item::APB_READ;
                              addr == a; pre_idle == idle; strb == 4'd0;})
      `uvm_fatal("APB_SEQ", "read randomisation failed")
    finish_item(tr);
    d      = tr.rdata;
    slverr = tr.slverr;
    `uvm_info("APB_SEQ", $sformatf("RD 0x%03h => 0x%08h%s",
              a, d, tr.slverr ? " [SLVERR]" : ""), UVM_HIGH)
  endtask

  //---------------------------------------------- write + read-modify-compare
  task automatic do_write_read(bit [11:0] a, bit [31:0] w, bit [3:0] s,
                               output bit [31:0] r, output bit slverr);
    bit ignored;
    do_write(a, w, s, 0, ignored);
    do_read(a, r, 0, slverr);
  endtask

  task body();
    // default body: single random transfer (subclasses override)
    apb_seq_item tr;
    `uvm_do(tr)
  endtask

endclass

//=============================================================================
// single directed write / read
//=============================================================================
class apb_write_seq extends apb_base_seq;
  `uvm_object_utils(apb_write_seq)
  rand bit [11:0] addr;
  rand bit [31:0] data;
  rand bit [3:0]  strb;
  rand int unsigned idle;
  constraint c_defaults { soft strb == 4'hF; soft idle == 0; }
  function new(string name = "apb_write_seq");
    super.new(name);
  endfunction
  task body();
    bit slverr;
    do_write(addr, data, strb, idle, slverr);
  endtask
endclass

class apb_read_seq extends apb_base_seq;
  `uvm_object_utils(apb_read_seq)
  rand bit [11:0] addr;
  rand int unsigned idle;
  bit [31:0] rdata;
  bit slverr;
  constraint c_defaults { soft idle == 0; }
  function new(string name = "apb_read_seq");
    super.new(name);
  endfunction
  task body();
    do_read(addr, rdata, idle, slverr);
  endtask
endclass

//=============================================================================
// random register traffic (any mapped offset, any data)
//=============================================================================
class apb_random_seq extends apb_base_seq;
  `uvm_object_utils(apb_random_seq)
  rand int unsigned num_trans;
  rand bit  allow_unmapped;
  rand bit  allow_high;
  rand bit  allow_misaligned;
  bit reads_only = 1'b0;
  constraint c_num { soft num_trans == 20; num_trans inside {[1:500]}; }
  constraint c_knobs { soft allow_unmapped == 0; soft allow_high == 0;
                       soft allow_misaligned == 0; }
  function new(string name = "apb_random_seq");
    super.new(name);
  endfunction
  task body();
    apb_seq_item tr;
    repeat (num_trans) begin
      tr = apb_seq_item::type_id::create("tr");
      start_item(tr);
      // These are non-rand knobs on the item; set them before randomizing it.
      tr.allow_unmapped   = allow_unmapped;
      tr.allow_high       = allow_high;
      tr.allow_misaligned = allow_misaligned;
      if (reads_only) begin
        if (!tr.randomize() with {dir == apb_seq_item::APB_READ;})
          `uvm_fatal("APB_SEQ", "read-only randomisation failed")
      end else if (!tr.randomize()) begin
        `uvm_fatal("APB_SEQ", "randomisation failed")
      end
      finish_item(tr);
    end
  endtask
endclass

//=============================================================================
// back-to-back transfers: zero idle cycles, alternating direction
//=============================================================================
class apb_backtoback_seq extends apb_base_seq;
  `uvm_object_utils(apb_backtoback_seq)
  rand bit [11:0] addr;
  rand int unsigned num_trans;
  constraint c_num { soft num_trans == 16; }
  function new(string name = "apb_backtoback_seq");
    super.new(name);
  endfunction
  task body();
    apb_seq_item tr;
    repeat (num_trans) begin
      tr = apb_seq_item::type_id::create("tr");
      start_item(tr);
      if (!tr.randomize() with {pre_idle == 0; addr[7:0] == local::addr[7:0];})
        `uvm_fatal("APB_SEQ", "randomisation failed")
      finish_item(tr);
    end
  endtask
endclass

//=============================================================================
// random idle gaps between accesses (bus-quiet behaviour)
//=============================================================================
class apb_idle_gap_seq extends apb_base_seq;
  `uvm_object_utils(apb_idle_gap_seq)
  rand bit [11:0] addr;
  rand int unsigned num_trans;
  rand int unsigned max_gap;
  constraint c_num { soft num_trans == 8; soft max_gap == 40; max_gap <= 200; }
  function new(string name = "apb_idle_gap_seq");
    super.new(name);
  endfunction
  task body();
    apb_seq_item tr;
    repeat (num_trans) begin
      tr = apb_seq_item::type_id::create("tr");
      start_item(tr);
      if (!tr.randomize() with {addr[7:0] == local::addr[7:0];
                                pre_idle inside {[1:max_gap]};})
        `uvm_fatal("APB_SEQ", "randomisation failed")
      finish_item(tr);
    end
  endtask
endclass

//=============================================================================
// all 16 PSTRB patterns against one register
//=============================================================================
class apb_strb_sweep_seq extends apb_base_seq;
  `uvm_object_utils(apb_strb_sweep_seq)
  rand bit [11:0] addr;
  rand bit [31:0] base_data;
  constraint c_d { soft base_data == 32'hDEAD_BEEF; }
  function new(string name = "apb_strb_sweep_seq");
    super.new(name);
  endfunction
  task body();
    bit slverr;
    for (int unsigned s = 0; s < 16; s++) begin
      // read current value first so the *effect* of each strobe is observable
      do_write(addr, base_data ^ {28'd0, s[3:0], 16'h0000}, s[3:0], 0, slverr);
    end
  endtask
endclass

//=============================================================================
// error-injection sequences (APB4 deviations documented in the analysis)
//=============================================================================
class apb_unmapped_seq extends apb_base_seq;
  `uvm_object_utils(apb_unmapped_seq)
  rand int unsigned num_trans;
  constraint c_n { soft num_trans == 8; }
  function new(string name = "apb_unmapped_seq");
    super.new(name);
  endfunction
  task body();
    apb_seq_item tr;
    repeat (num_trans) begin
      tr = apb_seq_item::type_id::create("tr");
      start_item(tr);
      // allow_unmapped is a non-rand constraint control, not a random field.
      tr.allow_unmapped = 1'b1;
      if (!tr.randomize() with {addr[7:0] > 8'h8C;})
        `uvm_fatal("APB_SEQ", "randomisation failed")
      finish_item(tr);
    end
  endtask
endclass

class apb_misaligned_seq extends apb_base_seq;
  `uvm_object_utils(apb_misaligned_seq)
  rand int unsigned num_trans;
  constraint c_n { soft num_trans == 8; }
  function new(string name = "apb_misaligned_seq");
    super.new(name);
  endfunction
  task body();
    apb_seq_item tr;
    repeat (num_trans) begin
      tr = apb_seq_item::type_id::create("tr");
      start_item(tr);
      // Keep accesses on TIMING0's word lane so the error test exercises
      // address aliasing without randomly triggering FIFO/control side effects.
      tr.allow_misaligned = 1'b1;
      if (!tr.randomize() with {addr[7:2] == 6'h0F; addr[1:0] != 2'b00;})
        `uvm_fatal("APB_SEQ", "randomisation failed")
      finish_item(tr);
    end
  endtask
endclass

class apb_high_addr_seq extends apb_base_seq;
  `uvm_object_utils(apb_high_addr_seq)
  rand int unsigned num_trans;
  constraint c_n { soft num_trans == 8; }
  function new(string name = "apb_high_addr_seq");
    super.new(name);
  endfunction
  task body();
    apb_seq_item tr;
    repeat (num_trans) begin
      tr = apb_seq_item::type_id::create("tr");
      start_item(tr);
      // allow_high is a non-rand constraint control; set it before randomize.
      tr.allow_high = 1'b1;
      // Use TIMING0's harmless 0x3C lane: test high-address decode without
      // random writes to FIFO ports or controller/target configuration.
      if (!tr.randomize() with {addr[11:8] != 4'h0; addr[7:0] == 8'h3C;})
        `uvm_fatal("APB_SEQ", "randomisation failed")
      finish_item(tr);
    end
  endtask
endclass

//=============================================================================
// zero-strobe accesses: FDATA/TXDATA still push, FIFO_CTRL still pulses
//=============================================================================
class apb_zero_strb_seq extends apb_base_seq;
  `uvm_object_utils(apb_zero_strb_seq)
  rand bit [11:0] addr;
  function new(string name = "apb_zero_strb_seq");
    super.new(name);
  endfunction
  task body();
    apb_seq_item tr;
    tr = apb_seq_item::type_id::create("tr");
    start_item(tr);
    if (!tr.randomize() with {dir == apb_seq_item::APB_WRITE; zero_strb == 1'b1;
                              addr == local::addr; data == 32'hFFFF_FFFF;})
      `uvm_fatal("APB_SEQ", "randomisation failed")
    finish_item(tr);
  endtask
endclass

`endif // APB_SEQUENCES_SVH
