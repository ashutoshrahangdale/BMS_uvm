//-----------------------------------------------------------------------------
// i2c_base_vseq.svh -- base class for every virtual sequence.
//
// Provides the three kinds of access a test needs, in order of preference:
//
//   1. RAL access  (ral_wr / ral_rd)          -- goes through the register model,
//      the adapter and the predictor.  Use this unless there is a reason not to.
//   2. raw APB access (apb_wr / apb_rd)       -- for the accesses the RAL must
//      refuse (bad strobe, unmapped/high address) and for "poke the hardware and
//      see what the mirror says" checks.
//   3. bus-level stimulus (ctrl_* / tgt_*)    -- external I2C agents only.
//
// Nothing here hard-codes a register offset: offsets come from the register
// model or from the `R_*` enum, so a wrong address is a compile-time name error
// rather than a silent typo.
//-----------------------------------------------------------------------------
`ifndef I2C_BASE_VSEQ_SVH
`define I2C_BASE_VSEQ_SVH

//-----------------------------------------------------------------------------
// Two single-access RAL sequences.  A virtual sequence cannot call
// uvm_reg::write() on its own: the write has to be executed by the APB
// sequencer, so it is packaged in a sequence that is started there.
//-----------------------------------------------------------------------------
class i2c_ral_wr_seq extends i2c_ral_base_seq;
  `uvm_object_utils(i2c_ral_wr_seq)
  string         reg_name = "";
  uvm_reg_data_t value    = 0;
  uvm_status_e   status;
  int unsigned   errors_before;

  function new(string name = "i2c_ral_wr_seq");
    super.new(name);
  endfunction

  task body();
    reg_wr(reg_name, value, status);
  endtask
endclass

class i2c_ral_rd_seq extends i2c_ral_base_seq;
  `uvm_object_utils(i2c_ral_rd_seq)
  string         reg_name = "";
  uvm_reg_data_t value    = 0;
  uvm_status_e   status;

  function new(string name = "i2c_ral_rd_seq");
    super.new(name);
  endfunction

  task body();
    reg_rd(reg_name, value, status);
  endtask
endclass

//=============================================================================
// Base virtual sequence
//=============================================================================
class i2c_base_vseq extends uvm_sequence;
  `uvm_object_utils(i2c_base_vseq)
  `uvm_declare_p_sequencer(i2c_virtual_sequencer)

  i2c_env_cfg   cfg;
  i2c_reg_block ral;

  // cycle-accurate enough for polling loops
  int unsigned poll_cycles = 2000;

  function new(string name = "i2c_base_vseq");
    super.new(name);
  endfunction

  virtual task pre_body();
    cfg = p_sequencer.cfg;
    ral = p_sequencer.ral;
  endtask

  virtual task body();
    `uvm_info("VSEQ", "empty base virtual sequence body", UVM_HIGH)
  endtask

  //================================================================ RAL access
  task automatic ral_wr(string reg_name, uvm_reg_data_t v);
    i2c_ral_wr_seq s;
    p_sequencer.require_ral("ral_wr");
    s = i2c_ral_wr_seq::type_id::create("ral_wr");
    s.set_ral(ral);
    s.reg_name = reg_name;
    s.value    = v;
    s.start(p_sequencer.apb_sqr);
    if (s.num_errors > 0)
      `uvm_error({"VSEQ_", reg_name}, $sformatf("RAL write of 0x%08h reported %0d errors",
                 v, s.num_errors))
  endtask

  task automatic ral_rd(string reg_name, output uvm_reg_data_t v);
    i2c_ral_rd_seq s;
    p_sequencer.require_ral("ral_rd");
    s = i2c_ral_rd_seq::type_id::create("ral_rd");
    s.set_ral(ral);
    s.reg_name = reg_name;
    s.start(p_sequencer.apb_sqr);
    v = s.value;
  endtask

  // Poll a register bit until it is set (or give up).  Returns 1 on success.
  task automatic ral_wait_bit(string reg_name, int bit_idx, bit want,
                              int unsigned timeout_cycles, output bit ok);
    uvm_reg_data_t v;
    int unsigned n;
    ok = 1'b0;
    for (n = 0; n < timeout_cycles; n++) begin
      ral_rd(reg_name, v);
      if (v[bit_idx] === want) begin
        ok = 1'b1;
        return;
      end
    end
    `uvm_error("VSEQ", $sformatf("%s[%0d] did not become %0b within %0d polls",
               reg_name, bit_idx, want, timeout_cycles))
  endtask

  //============================================================= raw APB access
  task automatic apb_wr(bit [11:0] a, bit [31:0] d, bit [3:0] strb = 4'hF);
    apb_write_seq s;
    s = apb_write_seq::type_id::create("apb_wr");
    s.addr = a; s.data = d; s.strb = strb; s.idle = 0;
    s.start(p_sequencer.apb_sqr);
  endtask

  task automatic apb_rd(bit [11:0] a, output bit [31:0] d, output bit slverr);
    apb_read_seq s;
    s = apb_read_seq::type_id::create("apb_rd");
    s.addr = a; s.idle = 0;
    s.start(p_sequencer.apb_sqr);
    d = s.rdata;
    slverr = s.slverr;
  endtask

  //====================================================== register shortcuts
  task automatic enable_controller(bit on);
    uvm_reg_data_t v;
    ral_rd("CTRL", v);
    ral_wr("CTRL", (v & ~32'h1) | (on ? 32'h1 : 32'h0));
  endtask

  task automatic enable_target(bit on);
    uvm_reg_data_t v;
    ral_rd("CTRL", v);
    ral_wr("CTRL", (v & ~32'h2) | (on ? 32'h2 : 32'h0));
  endtask

  task automatic set_loopback(bit on);
    uvm_reg_data_t v;
    ral_rd("CTRL", v);
    ral_wr("CTRL", (v & ~32'h4) | (on ? 32'h4 : 32'h0));
  endtask

  // Timing values that were measured to work on this RTL (docs/04 §6):
  //   TLOW = THIGH = 20, T_F = T_R = 1, THD_DAT = TSU_DAT = 10
  //   THD_STA = TSU_STA = TSU_STO = T_BUF = 4
  task automatic program_timing(int unsigned tlow = 20, int unsigned thigh = 20,
                                int unsigned t_r = 1, int unsigned t_f = 1,
                                int unsigned tsu_dat = 10, int unsigned thd_dat = 10);
    uvm_reg_data_t v0, v1, v3;
    v0 = (uvm_reg_data_t'(thigh) << 16) | uvm_reg_data_t'(tlow);
    v1 = (uvm_reg_data_t'(t_f)   << 16) | uvm_reg_data_t'(t_r);
    v3 = (uvm_reg_data_t'(thd_dat) << 16) | uvm_reg_data_t'(tsu_dat);
    ral_wr("TIMING0", v0);
    ral_wr("TIMING1", v1);
    ral_wr("TIMING2", (uvm_reg_data_t'(4) << 16) | uvm_reg_data_t'(4));
    ral_wr("TIMING3", v3);
    ral_wr("TIMING4", (uvm_reg_data_t'(4) << 16) | uvm_reg_data_t'(4));
  endtask

  // Target address 0 (and optionally address 1)
  task automatic program_target_id(bit [6:0] a0, bit [6:0] m0,
                                   bit [6:0] a1 = 7'h00, bit [6:0] m1 = 7'h00);
    ral_wr("TARGET_ID", (uvm_reg_data_t'(m1) << 21) | (uvm_reg_data_t'(a1) << 14) |
                        (uvm_reg_data_t'(m0) <<  7) |  uvm_reg_data_t'(a0));
  endtask

  //------------------------------------------------------------ FIFO ports
  task automatic push_fmt(fmt_entry_s e);
    ral_wr("FDATA", {19'd0, fmt_to_bits(e)});
  endtask

  task automatic push_tx(bit [7:0] d);
    ral_wr("TXDATA", {24'd0, d});
  endtask

  task automatic pop_rx(output bit [7:0] d);
    uvm_reg_data_t v;
    ral_rd("RDATA", v);
    d = v[7:0];
  endtask

  task automatic pop_acq(output acq_entry_s e, output uvm_reg_data_t raw);
    ral_rd("ACQDATA", raw);
    e = bits_to_acq(raw[10:0]);
  endtask

  task automatic flush_all_fifos();
    // RXRST[0], FMTRST[1], ACQRST[7], TXRST[8].
    ral_wr("FIFO_CTRL", 32'h0000_0183);
  endtask

  //-------------------------------------------------- controller command helpers
  // {NAKOK, RCONT, READB, STOP, START, FBYTE}
  task automatic cmd_start_write(bit [6:0] addr);
    fmt_entry_s e;
    e = '{nakok:0, rcont:0, readb:0, stop:0, start:1, fbyte:{addr, 1'b0}};
    push_fmt(e);
  endtask

  task automatic cmd_start_read(bit [6:0] addr);
    fmt_entry_s e;
    e = '{nakok:0, rcont:0, readb:0, stop:0, start:1, fbyte:{addr, 1'b1}};
    push_fmt(e);
  endtask

  task automatic cmd_write_byte(bit [7:0] d, bit stop = 1'b0, bit rcont = 1'b0);
    fmt_entry_s e;
    e = '{nakok:0, rcont:rcont, readb:0, stop:stop, start:0, fbyte:d};
    push_fmt(e);
  endtask

  task automatic cmd_read_bytes(int unsigned n, bit stop = 1'b1, bit nakok = 1'b1);
    fmt_entry_s e;
    e = '{nakok:nakok, rcont:0, readb:1, stop:stop, start:0, fbyte:n[7:0]};
    push_fmt(e);
  endtask

  // Poll until the controller reports HOSTIDLE, or a NACK-halt is detected.
  // Returns 1 when idle was reached, 0 when the transfer halted instead.
  task automatic wait_controller_idle(int unsigned timeout_cycles, output bit ok);
    uvm_reg_data_t v;
    int unsigned n;
    ok = 1'b0;
    for (n = 0; n < timeout_cycles; n++) begin
      ral_rd("STATUS", v);
      if (v[3] === 1'b1) begin      // hostidle
        ok = 1'b1;
        return;
      end
      // controller_halt (INTR_STATE[4]) is the effective NACK interrupt
      ral_rd("INTR_STATE", v);
      if (v[4] === 1'b1) begin
        `uvm_info("VSEQ", "controller halted (NACK); HOSTIDLE stays 0 until a new FMT entry (N2)",
                  UVM_MEDIUM)
        return;
      end
    end
    `uvm_error("VSEQ", $sformatf("controller did not go idle within %0d polls", timeout_cycles))
  endtask

  //--------------------------------------------------------------- utilities
  task automatic wait_cycles(int unsigned n);
    repeat (n) @(posedge p_sequencer.apb_vif.pclk);
  endtask

  function string tag();
    return get_name();
  endfunction

endclass

`endif // I2C_BASE_VSEQ_SVH
