//-----------------------------------------------------------------------------
// i2c_reg_sequences.svh -- register-layer sequences driven through the RAL.
//
// All sequences run on the APB sequencer (uvm_sequence#(apb_seq_item)) and use
// the RAL frontdoor, so they exercise the adapter and the predictor as well as
// the DUT.  Raw APB helpers exist for the accesses the RAL must refuse to do:
// misaligned/high addresses, writes to RO registers, partial PSTRB writes.
//
// Sequence inventory
//   i2c_ral_model_check_seq     model self-check, no bus traffic
//   i2c_ral_reset_seq           reset values of all 34 readable registers
//   i2c_ral_mirror_seq          write/read-back + mirror consistency
//   i2c_ral_bit_bash_seq        one-hot bit walk over the storage registers
//   i2c_ral_strobe_seq          all 16 PSTRB values (observation O1)
//   i2c_ral_w1c_seq             INTR_TEST / INTR_STATE / event W1C behaviour
//   i2c_ral_access_policy_seq   RO writes ignored, WO reads 0, no PSLVERR
//   i2c_ral_backdoor_seq        HDL-path peek/poke where the path is verified
//
// Every expectation comes from docs/04_guide_crosscheck.md; nothing here
// "discovers" the DUT's behaviour and then asserts it.
//-----------------------------------------------------------------------------
`ifndef I2C_REG_SEQUENCES_SVH
`define I2C_REG_SEQUENCES_SVH

//=============================================================================
// Base: RAL handle, frontdoor helpers, raw APB helpers, scoreboard of checks.
//=============================================================================
class i2c_ral_base_seq extends uvm_sequence #(apb_seq_item);
  `uvm_object_utils(i2c_ral_base_seq)

  i2c_reg_block ral;
  uvm_reg_map   rmap;
  int unsigned  num_checks;
  int unsigned  num_errors;

  function new(string name = "i2c_ral_base_seq");
    super.new(name);
    num_checks = 0;
    num_errors = 0;
  endfunction

  function void set_ral(i2c_reg_block r);
    ral  = r;
    rmap = (r == null) ? null : r.default_map;
  endfunction

  //------------------------------------------------------------ check helpers
  function void check_eq(string what, uvm_reg_data_t got, uvm_reg_data_t exp);
    num_checks++;
    if (got !== exp) begin
      num_errors++;
      `uvm_error("RAL_SEQ", $sformatf("%s: got 0x%08h, expected 0x%08h", what, got, exp))
    end else begin
      `uvm_info("RAL_SEQ", $sformatf("%s = 0x%08h (ok)", what, got), UVM_HIGH)
    end
  endfunction

  function void check_true(string what, bit cond);
    num_checks++;
    if (!cond) begin
      num_errors++;
      `uvm_error("RAL_SEQ", what)
    end else begin
      `uvm_info("RAL_SEQ", {what, " (ok)"}, UVM_HIGH)
    end
  endfunction

  function void summary(string tag);
    `uvm_info("RAL_SEQ", $sformatf("%s: %0d checks, %0d errors", tag, num_checks, num_errors),
              UVM_LOW)
  endfunction

  //---------------------------------------------------------- RAL frontdoor
  task automatic reg_wr(string name, uvm_reg_data_t v, output uvm_status_e st);
    i2c_reg r;
    r = ral.get_i2c_reg(name);
    if (r == null) begin
      `uvm_error("RAL_SEQ", {"write to unknown register ", name})
      st = UVM_NOT_OK;
      return;
    end
    r.write(st, v, UVM_FRONTDOOR, rmap, this);
    if (st != UVM_IS_OK)
      `uvm_error("RAL_SEQ", $sformatf("frontdoor write %s = 0x%08h failed", name, v))
  endtask

  task automatic reg_rd(string name, output uvm_reg_data_t v, output uvm_status_e st);
    i2c_reg r;
    r = ral.get_i2c_reg(name);
    if (r == null) begin
      `uvm_error("RAL_SEQ", {"read of unknown register ", name})
      st = UVM_NOT_OK;
      v  = 32'hDEAD_BEEF;
      return;
    end
    r.read(st, v, UVM_FRONTDOOR, rmap, this);
    if (st != UVM_IS_OK)
      `uvm_error("RAL_SEQ", {"frontdoor read failed: ", name})
  endtask

  // Mirror value without bus traffic (what the model believes).
  function uvm_reg_data_t mirror_of(string name);
    i2c_reg r;
    r = ral.get_i2c_reg(name);
    if (r == null) return 32'hDEAD_BEEF;
    return r.get();
  endfunction

  //------------------------------------------------------------ raw APB path
  task automatic apb_write(bit [11:0] a, bit [31:0] d, bit [3:0] s,
                           output bit err, output bit [31:0] rdata);
    apb_seq_item tr;
    tr = apb_seq_item::type_id::create("raw_wr");
    start_item(tr);
    tr.dir   = apb_seq_item::APB_WRITE;
    tr.addr  = a;
    tr.data  = d;
    tr.strb  = s;
    tr.prot  = 3'b000;
    tr.pre_idle = 0;
    tr.allow_misaligned = 1'b1;
    tr.allow_unmapped   = 1'b1;
    tr.allow_high       = 1'b1;
    tr.zero_strb        = (s == 4'h0);
    tr.misaligned = (a[1:0] != 2'b00);
    tr.high_addr  = (a[11:8] != 4'h0);
    tr.unmapped   = !apb_seq_item::is_mapped(a);
    finish_item(tr);
    err   = tr.slverr;
    rdata = tr.rdata;
  endtask

  task automatic apb_read(bit [11:0] a, output bit [31:0] d, output bit err);
    apb_seq_item tr;
    tr = apb_seq_item::type_id::create("raw_rd");
    start_item(tr);
    tr.dir   = apb_seq_item::APB_READ;
    tr.addr  = a;
    tr.data  = 32'h0;
    tr.strb  = 4'h0;
    tr.prot  = 3'b000;
    tr.pre_idle = 0;
    tr.allow_misaligned = 1'b1;
    tr.allow_unmapped   = 1'b1;
    tr.allow_high       = 1'b1;
    tr.misaligned = (a[1:0] != 2'b00);
    tr.high_addr  = (a[11:8] != 4'h0);
    tr.unmapped   = !apb_seq_item::is_mapped(a);
    finish_item(tr);
    d   = tr.rdata;
    err = tr.slverr;
  endtask

endclass

//=============================================================================
// 1. Model self-check -- no bus traffic, proves the RAL is the RTL's copy.
//=============================================================================
class i2c_ral_model_check_seq extends i2c_ral_base_seq;
  `uvm_object_utils(i2c_ral_model_check_seq)

  function new(string name = "i2c_ral_model_check_seq");
    super.new(name);
  endfunction

  task body();
    uvm_reg_field f[$];
    i2c_reg r;

    check_eq("number of registers", ral.reg_names.size(), 36);
    check_eq("STATUS reset",     ral.expected_reset("STATUS"),     32'h0000_033C);
    check_eq("VAL reset",        ral.expected_reset("VAL"),        32'hFFFF_FFFF);
    check_eq("IP_VERSION reset", ral.expected_reset("IP_VERSION"), 32'h4932_4301);
    check_eq("CTRL reset",       ral.expected_reset("CTRL"),       32'h0);

    foreach (ral.reg_names[i]) begin
      r = ral.get_i2c_reg(ral.reg_names[i]);
      check_true($sformatf("%s is mapped at 0x%03h", r.get_name(), r.get_offset()),
                 r.get_offset() == ral.reg_offsets[ral.reg_names[i]] &&
                 r.get_offset() < 256);
    end

    // Field counts of the registers the sequences rely on.
    r = ral.get_i2c_reg("INTR_STATE"); f.delete(); r.get_fields(f);
    check_eq("INTR_STATE field count", f.size(), 15);
    r = ral.get_i2c_reg("CTRL"); f.delete(); r.get_fields(f);
    check_eq("CTRL field count", f.size(), 7);
    r = ral.get_i2c_reg("STATUS"); f.delete(); r.get_fields(f);
    check_eq("STATUS field count", f.size(), 11);
    r = ral.get_i2c_reg("FDATA"); f.delete(); r.get_fields(f);
    check_eq("FDATA field count", f.size(), 6);
    r = ral.get_i2c_reg("TARGET_ID"); f.delete(); r.get_fields(f);
    check_eq("TARGET_ID field count", f.size(), 4);

    // Access policies that the rest of the environment depends on.
    check_true("TARGET_NACK_COUNT is read-to-clear",
               ral.get_i2c_reg("TARGET_NACK_COUNT").get_field_by_name("count").get_access() == "RC");
    check_true("CONTROLLER_EVENTS.nack is W1C",
               ral.get_i2c_reg("CONTROLLER_EVENTS").get_field_by_name("nack").get_access() == "W1C");
    check_true("FDATA.fbyte is write-only",
               ral.get_i2c_reg("FDATA").get_field_by_name("fbyte").get_access() == "WO");

    `uvm_info("RAL_SEQ", $sformatf("model holds %0d fields in %0d registers",
              ral.count_fields(), ral.reg_names.size()), UVM_LOW)
    `uvm_info("RAL_SEQ", $sformatf("excluded from generic walks: %s",
              i2c_ral_policy::list2str(i2c_ral_policy::no_reg_tests)), UVM_LOW)
    summary("i2c_ral_model_check_seq");
  endtask

endclass

//=============================================================================
// 2. Reset values -- all readable registers, reserved bits read 0.
//    RDATA/ACQDATA are skipped (X before the first push, observation O6).
//=============================================================================
class i2c_ral_reset_seq extends i2c_ral_base_seq;
  `uvm_object_utils(i2c_ral_reset_seq)

  function new(string name = "i2c_ral_reset_seq");
    super.new(name);
  endfunction

  task body();
    uvm_reg_data_t v, exp;
    uvm_status_e   st;
    string         n;

    ral.reset_mirrors();

    foreach (ral.reg_names[i]) begin
      n = ral.reg_names[i];
      if (i2c_ral_policy::reset_read_excluded(n)) begin
        `uvm_info("RAL_SEQ", $sformatf("%s skipped: reads X before the first push (O6)", n),
                  UVM_MEDIUM)
        continue;
      end
      exp = ral.expected_reset(n);
      reg_rd(n, v, st);
      check_eq({n, " reset value"}, v, exp);
      // reserved bits: everything outside the modelled mask must read 0
      check_eq({n, " reserved bits"},
               v & ~i2c_ral_policy::readable_mask(n), 32'h0);
    end
    summary("i2c_ral_reset_seq");
  endtask

endclass

//=============================================================================
// 3. Mirror / predictor consistency on the plain storage registers.
//=============================================================================
class i2c_ral_mirror_seq extends i2c_ral_base_seq;
  `uvm_object_utils(i2c_ral_mirror_seq)

  rand int unsigned num_iterations;
  constraint c_iter { soft num_iterations inside {[8:24]}; }

  function new(string name = "i2c_ral_mirror_seq");
    super.new(name);
  endfunction

  task body();
    uvm_reg_data_t v, m, mask, got;
    uvm_status_e   st;
    string         n, names[$];

    i2c_ral_policy::init();
    names = i2c_ral_policy::plain_rw;
    repeat (num_iterations) begin
      foreach (names[i]) begin
        n    = names[i];
        mask = i2c_ral_policy::writable_mask(n);
        v    = {$urandom, $urandom} & mask;
        reg_wr(n, v, st);
        m = mirror_of(n);
        check_eq({n, " mirror after write"}, m, v);
        reg_rd(n, got, st);
        check_eq({n, " readback"}, got, v);
        check_eq({n, " mirror vs readback"}, m, got);
      end
    end

    // leave the DUT in its reset configuration
    foreach (names[i]) begin
      n = names[i];
      reg_wr(n, 32'h0, st);
    end
    summary("i2c_ral_mirror_seq");
  endtask

endclass

//=============================================================================
// 4. Bit bash over the storage registers (exclusions in i2c_ral_policy).
//=============================================================================
class i2c_ral_bit_bash_seq extends i2c_ral_base_seq;
  `uvm_object_utils(i2c_ral_bit_bash_seq)

  function new(string name = "i2c_ral_bit_bash_seq");
    super.new(name);
  endfunction

  task body();
    uvm_reg_data_t mask, got, one;
    uvm_status_e   st;
    string         n;
    int unsigned   bit_i;

    foreach (ral.reg_names[i]) begin
      n = ral.reg_names[i];
      if (i2c_ral_policy::bit_bash_excluded(n)) continue;
      mask = i2c_ral_policy::writable_mask(n);
      if (mask == 0) continue;

      // all zero
      reg_wr(n, 32'h0, st);
      reg_rd(n, got, st);
      check_eq({n, " bitbash all-zero"}, got, 32'h0);

      // one-hot walk
      for (bit_i = 0; bit_i < 32; bit_i++) begin
        one = uvm_reg_data_t'(1) << bit_i;
        if ((mask & one) == 0) continue;
        reg_wr(n, one, st);
        reg_rd(n, got, st);
        check_eq($sformatf("%s bit[%0d] one-hot", n, bit_i), got, one);
        reg_wr(n, 32'h0, st);                 // clear before the next bit
      end

      // all ones
      reg_wr(n, mask, st);
      reg_rd(n, got, st);
      check_eq({n, " bitbash all-ones"}, got, mask);
      reg_wr(n, 32'h0, st);
      reg_rd(n, got, st);
      check_eq({n, " bitbash restore"}, got, 32'h0);
    end
    summary("i2c_ral_bit_bash_seq");
  endtask

endclass

//=============================================================================
// 5. PSTRB behaviour through the bus, then the RAL mirror must agree.
//    This is the end-to-end proof of the adapter's O1 handling:
//    the hardware stores PWDATA & wmask, and because the predictor sees the
//    same masked value the mirror must hold exactly that.
//=============================================================================
class i2c_ral_strobe_seq extends i2c_ral_base_seq;
  `uvm_object_utils(i2c_ral_strobe_seq)

  function new(string name = "i2c_ral_strobe_seq");
    super.new(name);
  endfunction

  task body();
    bit [31:0] wdata, got, exp, rd;
    bit        err;
    uvm_reg_data_t m, v;
    uvm_status_e   st;
    string     n, names[$];
    bit [3:0]  s;

    wdata = 32'hA5A5_5A5A;

    i2c_ral_policy::init();
    names = i2c_ral_policy::plain_rw;
    foreach (names[i]) begin
      n = names[i];
      for (int si = 0; si < 16; si++) begin
        s   = si[3:0];
        exp = wdata & i2c_reg_adapter::wmask(s) &
              i2c_ral_policy::writable_mask(n);

        // raw APB write: the RAL would fold the strobes into a full-word write
        apb_write(ral.addr_of(n), wdata, s, err, rd);
        check_eq($sformatf("%s PSTRB=%b slverr", n, s), err, 1'b0);

        apb_read(ral.addr_of(n), got, err);
        check_eq($sformatf("%s PSTRB=%b stored", n, s), got, exp);

        // the predictor observed the same transaction: mirror must agree
        m = mirror_of(n);
        check_eq($sformatf("%s PSTRB=%b mirror", n, s), m, got);
      end
      apb_write(ral.addr_of(n), 32'h0, 4'hF, err, rd);
    end

    // Full-word write through the RAL after the raw strobe traffic: the mirror
    // must be usable again (the predictor followed every raw access).
    reg_wr("TIMING0", 32'h000C_000C, st);
    check_eq("TIMING0 full-word mirror", mirror_of("TIMING0"), 32'h000C_000C);
    reg_rd("TIMING0", v, st);
    check_eq("TIMING0 full-word readback", v, 32'h000C_000C);
    reg_wr("TIMING0", 32'h0, st);

    summary("i2c_ral_strobe_seq");
  endtask

endclass

//=============================================================================
// 6. Interrupt infrastructure through the RAL: INTR_TEST, INTR_STATE, W1C.
//=============================================================================
class i2c_ral_w1c_seq extends i2c_ral_base_seq;
  `uvm_object_utils(i2c_ral_w1c_seq)

  function new(string name = "i2c_ral_w1c_seq");
    super.new(name);
  endfunction

  task body();
    uvm_reg_data_t v;
    uvm_status_e   st;

    // enable everything, keep all sources idle
    reg_wr("INTR_ENABLE", 32'h0000_7FFF, st);
    reg_rd("INTR_ENABLE", v, st);
    check_eq("INTR_ENABLE readback", v, 32'h0000_7FFF);

    // INTR_TEST sets every latched event and every sticky status test latch
    reg_rd("INTR_STATE", v, st);
    check_eq("INTR_STATE before INTR_TEST", v, 32'h0);
    reg_wr("INTR_TEST", 32'h0000_7FFF, st);
    reg_rd("INTR_STATE", v, st);
    check_eq("INTR_STATE after INTR_TEST all ones", v, 32'h0000_7FFF);

    // a write of 0 must not clear anything
    reg_wr("INTR_STATE", 32'h0, st);
    reg_rd("INTR_STATE", v, st);
    check_eq("INTR_STATE after write-0 (unchanged)", v, 32'h0000_7FFF);

    // a write of 1 clears event bits and the status test latches (RTL 0x00 arm)
    reg_wr("INTR_STATE", 32'h0000_7FFF, st);
    reg_rd("INTR_STATE", v, st);
    check_eq("INTR_STATE after W1C", v, 32'h0);
    check_eq("INTR_STATE mirror", mirror_of("INTR_STATE"), 32'h0);

    // INTR_TEST reads 0 (write-only register)
    reg_rd("INTR_TEST", v, st);
    check_eq("INTR_TEST reads 0", v, 32'h0);

    // event registers: W1C of bits that are not set is a no-op
    reg_wr("CONTROLLER_EVENTS", 32'h0000_000F, st);
    reg_rd("CONTROLLER_EVENTS", v, st);
    check_eq("CONTROLLER_EVENTS W1C no-op", v, 32'h0);
    reg_wr("TARGET_EVENTS", 32'h0000_0007, st);
    reg_rd("TARGET_EVENTS", v, st);
    check_eq("TARGET_EVENTS W1C no-op", v, 32'h0);

    reg_wr("INTR_ENABLE", 32'h0, st);
    summary("i2c_ral_w1c_seq");
  endtask

endclass

//=============================================================================
// 7. Access policy of the read-only and write-only registers.
//=============================================================================
class i2c_ral_access_policy_seq extends i2c_ral_base_seq;
  `uvm_object_utils(i2c_ral_access_policy_seq)

  function new(string name = "i2c_ral_access_policy_seq");
    super.new(name);
  endfunction

  task body();
    bit [31:0] before_v, after_v, rd;
    bit        err;

    // Reads of the write-only registers return 0 and never raise PSLVERR.
    foreach (ral.reg_names[i]) begin
      string n;
      n = ral.reg_names[i];
      if (n != "INTR_TEST" && n != "ALERT_TEST" && n != "FDATA" &&
          n != "FIFO_CTRL" && n != "TXDATA") continue;
      apb_read(ral.addr_of(n), rd, err);
      check_eq({n, " WO read data"}, rd, 32'h0);
      check_eq({n, " WO read slverr"}, err, 1'b0);
    end

    // Writes to the read-only registers are ignored and never raise PSLVERR.
    foreach (ral.reg_names[i]) begin
      string n;
      n = ral.reg_names[i];
      // VAL is excluded here: it is a live 16-deep sample history of the pads,
      // so two reads may legitimately differ.  It is checked separately below.
      if (n != "STATUS" && n != "HOST_FIFO_STATUS" && n != "TARGET_FIFO_STATUS" &&
          n != "IP_VERSION" && n != "ACQ_FIFO_NEXT_DATA") continue;
      apb_read(ral.addr_of(n), before_v, err);
      apb_write(ral.addr_of(n), 32'hFFFF_FFFF, 4'hF, err, rd);
      check_eq({n, " RO write slverr"}, err, 1'b0);
      apb_read(ral.addr_of(n), after_v, err);
      check_eq({n, " RO write ignored"}, after_v, before_v);
    end

    // VAL: writing 0 must not zero the sample history.  With both lines idle
    // high the register holds 0xFFFF_FFFF (this sequence is run with no bus
    // traffic in flight, see i2c_rall tests).
    apb_write(ral.addr_of("VAL"), 32'h0, 4'hF, err, rd);
    com_check_val: begin
      bit [31:0] v2;
      apb_read(ral.addr_of("VAL"), v2, err);
      check_eq("VAL not zeroed by a write", v2, 32'hFFFF_FFFF);
    end
    summary("i2c_ral_access_policy_seq");
  endtask

endclass

//=============================================================================
// 8. Backdoor peek/poke on the registers whose HDL path was verified.
//
//    Uses uvm_hdl_read / uvm_hdl_deposit on the *field* signals recorded in the
//    model instead of uvm_reg::poke(), so a path can be checked individually
//    and a missing path degrades to a documented skip instead of a fatal.
//    Requires the DUT hierarchy to be visible (Questa: -voptargs=+acc,
//    VCS: -debug_access+all -- both are in the run scripts).
//=============================================================================
class i2c_ral_backdoor_seq extends i2c_ral_base_seq;
  `uvm_object_utils(i2c_ral_backdoor_seq)

  i2c_scoreboard sb;

  function new(string name = "i2c_ral_backdoor_seq");
    super.new(name);
  endfunction

  function void set_scoreboard(i2c_scoreboard scoreboard);
    sb = scoreboard;
  endfunction

  task body();
    string      n, p;
    uvm_reg_data_t mask, v, got, bd_val, acc;
    uvm_status_e  st;
    uvm_reg_field fl[$];
    string        names[$];

    i2c_ral_policy::init();
    if (sb == null)
      `uvm_fatal("RAL_BD", "backdoor sequence needs the environment scoreboard")
    names = i2c_ral_policy::bd_poke_ok;
    foreach (names[i]) begin
      n = names[i];
      mask = i2c_ral_policy::writable_mask(n);
      v    = {$urandom, $urandom} & mask;

      // every field of the register must have a visible path
      fl.delete();
      ral.get_i2c_reg(n).get_fields(fl);
      begin
        bit all_visible = 1'b1;
        foreach (fl[k]) begin
          p = ral.full_field_path(n, fl[k].get_name());
          if (p == "" || !uvm_hdl_check_path(p)) begin
            all_visible = 1'b0;
            `uvm_info("RAL_BD", $sformatf("path not visible, skipping %s.%s: %s",
                      n, fl[k].get_name(), p), UVM_MEDIUM)
          end
        end
        if (!all_visible) continue;
      end

      // deposit through the backdoor, observe through the frontdoor
      foreach (fl[k]) begin
        uvm_reg_data_t fv;
        fv = (v >> fl[k].get_lsb_pos()) & ((64'd1 << fl[k].get_n_bits()) - 1);
        p  = ral.full_field_path(n, fl[k].get_name());
        if (!uvm_hdl_deposit(p, fv)) begin
          num_errors++;
          `uvm_error("RAL_BD", {"deposit failed: ", p})
        end
      end
      // The HDL deposit intentionally bypasses the APB monitor. Keep the
      // scoreboard's independent expected value aligned for the frontdoor
      // read that follows; this does not suppress or weaken the comparison.
      sb.note_backdoor_write(n, v);
      reg_rd(n, got, st);
      check_eq({n, " backdoor poke -> frontdoor read"}, got, v);

      // frontdoor write, observe through the backdoor
      acc = (~v) & mask;
      reg_wr(n, acc, st);
      bd_val = 32'h0;
      foreach (fl[k]) begin
        uvm_reg_data_t fv;
        p = ral.full_field_path(n, fl[k].get_name());
        if (!uvm_hdl_read(p, fv)) begin
          num_errors++;
          `uvm_error("RAL_BD", {"read failed: ", p})
        end
        bd_val |= (fv & ((64'd1 << fl[k].get_n_bits()) - 1)) << fl[k].get_lsb_pos();
      end
      check_eq({n, " frontdoor write -> backdoor read"}, bd_val, acc);

      reg_wr(n, 32'h0, st);       // leave a known state
    end

    // peek-only register: TARGET_NACK_COUNT is read-to-clear, so compare the
    // backdoor value with the frontdoor read taken after it.
    begin
      uvm_reg_data_t bd, fd;
      p = ral.full_field_path("TARGET_NACK_COUNT", "count");
      if (uvm_hdl_check_path(p)) begin
        void'(uvm_hdl_read(p, bd));
        reg_rd("TARGET_NACK_COUNT", fd, st);
        check_eq("TARGET_NACK_COUNT backdoor vs frontdoor", bd, fd);
      end else begin
        `uvm_info("RAL_BD", {"peek path not visible: ", p}, UVM_MEDIUM)
      end
    end

    summary("i2c_ral_backdoor_seq");
  endtask

endclass

`endif // I2C_REG_SEQUENCES_SVH
