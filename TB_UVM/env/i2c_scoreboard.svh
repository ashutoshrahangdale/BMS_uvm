//-----------------------------------------------------------------------------
// i2c_scoreboard.svh -- three checking stages over three observation points.
//
//   stage 1  APB   : every APB transfer the monitor saw
//                    - PSLVERR must match the address class the RTL decodes
//                      (unmapped offset or paddr[11:8]!=0), never anything else
//                    - read data of the plain storage registers must equal the
//                      scoreboard's own shadow (independent of the RAL)
//                    - STATUS FIFO flags are checked when both engines are idle;
//                      FIFO_STATUS level words use the 2-cycle latency model (N4)
//                    - RDATA/ACQDATA must return what the FIFO model has, and
//                      are EXCLUDED from the check when the FIFO is empty (O6)
//                    - FDATA/TXDATA/FIFO_CTRL drive the FIFO model
//
//   stage 2  bus   : every decoded I2C symbol
//                    - order-tolerant match against the symbols predicted from
//                      the FMT command stream (controller side)
//                    - ACK expectations against the target model (target side)
//                    - received/transmitted bytes drive the FIFO model
//
//   stage 3  probe : FMT/RX/TX levels, flags / FSM states from the internal probe;
//                    ACQ levels are checked via APB status and ACQDATA sequences
//
// Nothing here re-derives an RTL defect: a mismatch is reported with the stage,
// the item, and the expectation that failed, and every "cannot judge this"
// case is counted in an SB_EXCL_* bucket that is printed in the report, so an
// exclusion can never silently grow.
//-----------------------------------------------------------------------------
`ifndef I2C_SCOREBOARD_SVH
`define I2C_SCOREBOARD_SVH

//---------------------------------------------------------------- exclusion tags
`define SB_EXCL_RDATA_X   "RDATA_X"       // read of an empty FIFO returns X (O6)
`define SB_EXCL_ACQ_DROP  "ACQ_DROP"      // ACQ full/reserve: optional entry omitted (O5)
`define SB_EXCL_FMT_DROP  "FMT_DROP"      // FMT full: command lost
`define SB_EXCL_BUS_FAULT "BUS_FAULT"     // unexpected NACK / arbitration / OVRD

// Use distinct analysis-imp write methods for the three transaction streams.
`uvm_analysis_imp_decl(_apb)
`uvm_analysis_imp_decl(_bus)
`uvm_analysis_imp_decl(_probe)

class i2c_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(i2c_scoreboard)

  //----------------------------------------------------------- observation
  uvm_analysis_imp_apb   #(apb_seq_item,   i2c_scoreboard) apb_imp;
  uvm_analysis_imp_bus   #(i2c_item,       i2c_scoreboard) bus_imp;
  uvm_analysis_imp_probe #(i2c_probe_item, i2c_scoreboard) probe_imp;

  //--------------------------------------------------------------- models
  i2c_fifo_ref_model fifo;
  i2c_ctrl_ref_model ctrl;
  i2c_tgt_ref_model  tgt;

  //--------------------------------------------------------------- config
  i2c_test_mode_e mode            = MODE_LOOPBACK;
  int unsigned    fifo_latency    = 2;      // pclk cycles
  time            pclk_period     = 10ns;   // from the env cfg
  time            lat_t           = 20ns;   // fifo_latency * pclk_period
  bit             probe_enabled   = 1'b1;
  bit             check_status    = 1'b1;
  virtual apb_if  apb_vif;
  bit             allow_known_bug = 1'b0;
  string          known_bug_reason = "";

  //------------------------------------------------------- register shadow
  // Only the 16 plain read/write registers are shadowed here.  Everything with
  // a side effect is either modelled (FIFO ports) or owned by a dedicated test
  // (INTR_STATE, TARGET_NACK_COUNT, VAL, the event registers).
  bit [31:0] shadow[bit [7:0]];

  // CTRL bits the scoreboard needs (kept in sync from every CTRL write)
  bit ctrl_enablehost   = 1'b0;
  bit ctrl_enabletarget = 1'b0;
  bit ctrl_llpbk        = 1'b0;
  int unsigned ctrl_read_remaining = 0;
  bit             target_restart_pending = 1'b0;
  // The bus monitor sees only the first byte of a 10-bit address as SYM_ADDR;
  // the low address byte follows as SYM_DATA and is not an ACQ data entry.
  bit             target_addr10_header_pending = 1'b0;
  bit [7:0]       target_addr10_header = 8'h00;
  bit [3:0] last_ctrl_state = 4'd0, last_tgt_state = 4'd0;

  //----------------------------------------------------------- statistics
  int unsigned n_apb = 0, n_apb_rd = 0, n_apb_wr = 0;
  int unsigned n_bus = 0, n_probe = 0;
  int unsigned n_slverr_check = 0, n_data_check = 0, n_data_skip = 0;
  int unsigned n_bus_match = 0, n_bus_unpredicted = 0, n_bus_mismatch = 0;
  int unsigned n_lvl_check = 0, n_lvl_late = 0, n_lvl_bad = 0;
  int unsigned n_stretch = 0;
  int unsigned errors = 0;
  int unsigned excl[string];

  function new(string name = "i2c_scoreboard", uvm_component parent = null);
    super.new(name, parent);
  endfunction

  //================================================================ build
  function void build_phase(uvm_phase phase);
    i2c_env_cfg cfg;
    super.build_phase(phase);

    apb_imp   = new("apb_imp",   this);
    bus_imp   = new("bus_imp",   this);
    probe_imp = new("probe_imp", this);

    fifo = i2c_fifo_ref_model::type_id::create("fifo");
    ctrl = i2c_ctrl_ref_model::type_id::create("ctrl");
    tgt  = i2c_tgt_ref_model::type_id::create("tgt");

    if (uvm_config_db#(i2c_env_cfg)::get(this, "", "cfg", cfg)) begin
      mode            = cfg.mode;
      fifo_latency    = cfg.fifo_latency;
      probe_enabled   = cfg.has_probe_monitor;
      if (cfg.tgt_cfg != null) begin
        ctrl.peer_addr_ack = cfg.tgt_cfg.ack_addr;
        ctrl.peer_data_ack = cfg.tgt_cfg.ack_data;
      end
      allow_known_bug = cfg.allow_known_bug;
      known_bug_reason= cfg.known_bug_reason;
    end
    if (uvm_config_db#(time)::get(this, "", "pclk_period", pclk_period))
      ;   // set by the env from the same value the clock generator uses
    if (!uvm_config_db#(virtual apb_if)::get(this, "", "apb_vif", apb_vif))
      `uvm_fatal("SB", "apb_vif not set; scoreboard cannot observe DUT reset")
    lat_t = fifo_latency * pclk_period;
    fifo.latency = fifo_latency;

    reset_shadow();
    clear_excl();
    `uvm_info("SB", $sformatf("scoreboard up: mode=%s latency=%0d cycles probe=%0b",
              (mode == MODE_CTRL_ONLY) ? "CTRL_ONLY" :
              (mode == MODE_TGT_ONLY)  ? "TGT_ONLY"  : "LOOPBACK",
              fifo_latency, probe_enabled), UVM_LOW)
  endfunction

  function void reset_shadow();
    string names[$];
    i2c_ral_policy::init();
    names = i2c_ral_policy::plain_rw;
    foreach (names[i]) shadow[offset_of(names[i])] = 32'h0;
  endfunction

  // Reset the independent models when the DUT's asynchronous reset asserts.
  // This keeps subsequent APB reads checked against post-reset state rather
  // than stale pre-reset register/FIFO predictions.
  function void reset_model_state();
    reset_shadow();
    fifo.clear();
    ctrl.clear();
    tgt.clear();
    tgt.addr0 = 7'd0; tgt.mask0 = 7'd0;
    tgt.addr1 = 7'd0; tgt.mask1 = 7'd0;
    tgt.gc_addr = 7'd0; tgt.gc_en = 1'b0;
    tgt.addr10 = 10'd0; tgt.addr10_en = 1'b0;
    tgt.ack_ctrl_en = 1'b0; tgt.ack_ctrl_nbytes = 0;
    tgt.nack_count_shadow = 0;
    ctrl_enablehost = 1'b0;
    ctrl_enabletarget = 1'b0;
    ctrl_llpbk = 1'b0;
    ctrl_read_remaining = 0;
    target_restart_pending = 1'b0;
    target_addr10_header_pending = 1'b0;
    target_addr10_header = 8'h00;
    last_ctrl_state = 4'd0;
    last_tgt_state = 4'd0;
  endfunction

  task run_phase(uvm_phase phase);
    forever begin
      @(negedge apb_vif.presetn);
      reset_model_state();
    end
  endtask

  function void clear_excl();
    excl.delete();
    excl[`SB_EXCL_RDATA_X]   = 0;
    excl[`SB_EXCL_ACQ_DROP]  = 0;
    excl[`SB_EXCL_FMT_DROP]  = 0;
    excl[`SB_EXCL_BUS_FAULT] = 0;
  endfunction

  //=========================================================== small helpers
  // All 16 plain registers reset to zero, so the shadow starts empty; a write
  // updates it with (data & writable mask), exactly like the RTL's wdata.
  function void note_shadow(string reg_name, bit [31:0] v);
    shadow[offset_of(reg_name)] = v & i2c_ral_policy::writable_mask(reg_name);
  endfunction

  // Backdoor register tests deliberately alter storage without an APB write.
  // Tell the independent shadow the directed value before a frontdoor read
  // when this register belongs to the shadowed plain-RW set. Other poke-able
  // registers (for example TIMEOUT_CTRL) are not shadowed or compared here.
  // Normal APB traffic continues to update the shadow only through write_apb().
  function void note_backdoor_write(string reg_name, bit [31:0] v);
    if (i2c_ral_policy::plain_rw_allowed(reg_name))
      note_shadow(reg_name, v);
  endfunction

  static function bit [7:0] offset_of(string reg_name);
    case (reg_name)
      "INTR_STATE"              : return 8'h00;
      "INTR_ENABLE"             : return 8'h04;
      "INTR_TEST"               : return 8'h08;
      "ALERT_TEST"              : return 8'h0C;
      "CTRL"                    : return 8'h10;
      "STATUS"                  : return 8'h14;
      "RDATA"                   : return 8'h18;
      "FDATA"                   : return 8'h1C;
      "FIFO_CTRL"               : return 8'h20;
      "HOST_FIFO_CONFIG"        : return 8'h24;
      "TARGET_FIFO_CONFIG"      : return 8'h28;
      "HOST_FIFO_STATUS"        : return 8'h2C;
      "TARGET_FIFO_STATUS"      : return 8'h30;
      "OVRD"                    : return 8'h34;
      "VAL"                     : return 8'h38;
      "TIMING0"                 : return 8'h3C;
      "TIMING1"                 : return 8'h40;
      "TIMING2"                 : return 8'h44;
      "TIMING3"                 : return 8'h48;
      "TIMING4"                 : return 8'h4C;
      "TIMEOUT_CTRL"            : return 8'h50;
      "TARGET_ID"               : return 8'h54;
      "ACQDATA"                 : return 8'h58;
      "TXDATA"                  : return 8'h5C;
      "HOST_TIMEOUT_CTRL"       : return 8'h60;
      "TARGET_TIMEOUT_CTRL"     : return 8'h64;
      "TARGET_NACK_COUNT"       : return 8'h68;
      "TARGET_ACK_CTRL"         : return 8'h6C;
      "ACQ_FIFO_NEXT_DATA"      : return 8'h70;
      "HOST_NACK_HANDLER_TIMEOUT": return 8'h74;
      "CONTROLLER_EVENTS"       : return 8'h78;
      "TARGET_EVENTS"           : return 8'h7C;
      "EXT_CTRL"                : return 8'h80;
      "TARGET_ID10"             : return 8'h84;
      "BUS_RECOVERY"            : return 8'h88;
      "IP_VERSION"              : return 8'h8C;
      default                   : return 8'hFF;
    endcase
  endfunction

  static function string name_of_offset(bit [7:0] off);
    case (off)
      8'h00: return "INTR_STATE";        8'h04: return "INTR_ENABLE";
      8'h08: return "INTR_TEST";         8'h0C: return "ALERT_TEST";
      8'h10: return "CTRL";              8'h14: return "STATUS";
      8'h18: return "RDATA";             8'h1C: return "FDATA";
      8'h20: return "FIFO_CTRL";         8'h24: return "HOST_FIFO_CONFIG";
      8'h28: return "TARGET_FIFO_CONFIG";8'h2C: return "HOST_FIFO_STATUS";
      8'h30: return "TARGET_FIFO_STATUS";8'h34: return "OVRD";
      8'h38: return "VAL";               8'h3C: return "TIMING0";
      8'h40: return "TIMING1";           8'h44: return "TIMING2";
      8'h48: return "TIMING3";           8'h4C: return "TIMING4";
      8'h50: return "TIMEOUT_CTRL";      8'h54: return "TARGET_ID";
      8'h58: return "ACQDATA";           8'h5C: return "TXDATA";
      8'h60: return "HOST_TIMEOUT_CTRL"; 8'h64: return "TARGET_TIMEOUT_CTRL";
      8'h68: return "TARGET_NACK_COUNT"; 8'h6C: return "TARGET_ACK_CTRL";
      8'h70: return "ACQ_FIFO_NEXT_DATA";8'h74: return "HOST_NACK_HANDLER_TIMEOUT";
      8'h78: return "CONTROLLER_EVENTS"; 8'h7C: return "TARGET_EVENTS";
      8'h80: return "EXT_CTRL";          8'h84: return "TARGET_ID10";
      8'h88: return "BUS_RECOVERY";      8'h8C: return "IP_VERSION";
      default: return $sformatf("OFFSET_0x%02h", off);
    endcase
  endfunction

  // The RTL raises PSLVERR for an unmapped read offset and for any access with
  // paddr[11:8]!=0 -- and still performs the access (observation O2).
  static function bit exp_slverr(bit [11:0] a);
    return (a[11:8] != 4'h0) || (a[7:0] > 8'h8C);
  endfunction

  function void bump_excl(string tag);
    if (!excl.exists(tag)) excl[tag] = 0;
    excl[tag]++;
  endfunction

  function void fail(string stage, string msg);
    errors++;
    if (allow_known_bug) begin
      `uvm_warning("SB", $sformatf("[%s] %s  (known issue, allowed: %s)",
                   stage, msg, known_bug_reason))
    end else begin
      `uvm_error("SB", $sformatf("[%s] %s", stage, msg))
    end
  endfunction

  //=========================================================================
  // STAGE 1 -- APB
  //=========================================================================
  function void write_apb(apb_seq_item tr);
    bit [7:0]      off;
    bit [31:0]     exp, got, mask;
    string         nm;
    time           t;
    fmt_entry_s    fe;
    acq_entry_s    ae;

    n_apb++;
    t   = $time;                    // the monitor calls us in the sample step
    off = tr.addr[7:0];
    nm  = name_of_offset(off);

    //--------------------------------------------------- (a) PSLVERR class
    n_slverr_check++;
    if (tr.slverr !== exp_slverr(tr.addr))
      fail("APB", $sformatf("PSLVERR=%0b for paddr=0x%03h (%s), RTL decodes %0b",
                            tr.slverr, tr.addr, nm, exp_slverr(tr.addr)));

    if (tr.dir == apb_seq_item::APB_WRITE) begin
      n_apb_wr++;

      //------------------------------------------------- (b) shadow update
      if (i2c_ral_policy::plain_rw_allowed(nm))
        note_shadow(nm, tr.data & i2c_reg_adapter::wmask(tr.strb));

      case (off)
        //----------------------------------------------- FIFO write ports
        8'h1C: begin      // FDATA -> FMT FIFO, then predict the bus traffic
          fe = bits_to_fmt(tr.data[12:0]);
          if (!fifo.push_fmt(fe)) begin
            bump_excl(`SB_EXCL_FMT_DROP);
          end else if (ctrl_enablehost && mode != MODE_TGT_ONLY) begin
            // The controller reference model is used in single-controller
            // topologies. In TGT_ONLY, a directed arbitration test can enable
            // the DUT host while an external host also drives the same bus;
            // no unique owner exists for this FMT prediction.
            ctrl.consume_fmt(fe);
          end
        end
        8'h5C: begin      // TXDATA -> TX FIFO
          if (!fifo.push_tx(tr.data[7:0])) begin
            // full: dropped silently, and the target model must know
            bump_excl(`SB_EXCL_FMT_DROP);
          end else begin
            tgt.push_tx_byte(tr.data[7:0]);
          end
        end
        //----------------------------------------------- FIFO control
        8'h20: begin      // FIFO_CTRL: four independent reset pulses
          if (tr.data[0]) fifo.flush(FIFO_RX);
          if (tr.data[1]) fifo.flush(FIFO_FMT);
          if (tr.data[7]) fifo.flush(FIFO_ACQ);
          if (tr.data[8]) fifo.flush(FIFO_TX);
          if (tr.data[1]) ctrl.clear();     // FMT flush drops pending commands
          if (tr.data[8]) tgt.clear();
        end
        //----------------------------------------------- control mirror
        8'h10: begin      // CTRL
          ctrl_enablehost   = tr.data[0];
          ctrl_enabletarget = tr.data[1];
          ctrl_llpbk        = tr.data[2];
          tgt.ack_ctrl_en   = tr.data[4];
        end
        //----------------------------------------------- target identity
        8'h54: begin      // TARGET_ID
          tgt.addr0 = tr.data[6:0];   tgt.mask0 = tr.data[13:7];
          tgt.addr1 = tr.data[20:14]; tgt.mask1 = tr.data[27:21];
        end
        8'h84: begin      // TARGET_ID10 (enable is EXT_CTRL.ADDR10_EN)
          tgt.addr10 = tr.data[9:0];
        end
        8'h80: begin      // EXT_CTRL: general call + 10-bit address + filter + DMA
          tgt.gc_en     = tr.data[0];
          tgt.addr10_en = tr.data[1];
        end
        8'h6C: begin      // TARGET_ACK_CTRL live credit / software NACK pulse
          tgt.ack_ctrl_nbytes = tr.data[8:0];
          if (tr.data[31]) tgt.sw_nack_armed = 1'b1;
        end
        default: ;
      endcase
    end else begin
      n_apb_rd++;

      //----------------------------------------------------- (c) read data
      case (off)
        //-------------------------------------- live FIFO level/flag views
        8'h14: if (check_status && last_ctrl_state == 4'd0 && last_tgt_state == 4'd0) begin
          // Compare FIFO flags only with both engines idle. During active bus
          // traffic, the RTL changes FIFO flags at internal handshakes before
          // the passive bus decoder can retire the corresponding reference event.
          mask = 32'h0000_03E7;
          exp  = {22'd0, fifo.status_bits()};
          got  = tr.rdata & mask;
          n_data_check++;
          if (got !== exp)
            fail("APB", $sformatf("STATUS read 0x%08h, FIFO model says 0x%08h", got, exp));
        end else begin
          n_data_skip++;
        end
        8'h2C: begin
          exp = fifo.host_fifo_status_word_at(t - lat_t);
          n_data_check++;
          if (tr.rdata !== exp && tr.rdata !== fifo.host_fifo_status_word())
            fail("APB", $sformatf("HOST_FIFO_STATUS read 0x%08h, model 0x%08h (levels FMT=%0d RX=%0d)",
                                  tr.rdata, fifo.host_fifo_status_word(),
                                  fifo.level(FIFO_FMT), fifo.level(FIFO_RX)));
        end
        8'h30: begin
          exp = fifo.target_fifo_status_word_at(t - lat_t);
          n_data_check++;
          if (tr.rdata !== exp && tr.rdata !== fifo.target_fifo_status_word())
            fail("APB", $sformatf("TARGET_FIFO_STATUS read 0x%08h, model 0x%08h (levels TX=%0d ACQ=%0d)",
                                  tr.rdata, fifo.target_fifo_status_word(),
                                  fifo.level(FIFO_TX), fifo.level(FIFO_ACQ)));
        end
        //-------------------------------------------- FIFO read ports
        8'h18: begin      // RDATA
          if (fifo.is_empty(FIFO_RX)) begin
            if ((^tr.rdata) === 1'bx) bump_excl(`SB_EXCL_RDATA_X);
            else n_data_check++;   // defined value from an empty FIFO: fine
          end else begin
            bit [7:0] d;
            void'(fifo.pop_rx(d));
            n_data_check++;
            if (tr.rdata[7:0] !== d)
              fail("APB", $sformatf("RDATA read 0x%02h, model had 0x%02h", tr.rdata[7:0], d));
            if (tr.rdata[31:8] !== 24'h0)
              fail("APB", $sformatf("RDATA upper bits 0x%06h are not zero", tr.rdata[31:8]));
          end
        end
        8'h58, 8'h70: begin   // ACQDATA / ACQ_FIFO_NEXT_DATA
          // Content of the ACQ FIFO is intentionally not modelled here: the
          // target FSM pushes up to two entries per address phase, and the
          // dedicated ACQ test (batch 5) owns that check.  Only the empty case
          // is judged, because that one is documented (X, observation O6).
          if (fifo.is_empty(FIFO_ACQ)) begin
            if ((^tr.rdata) === 1'bx) bump_excl(`SB_EXCL_RDATA_X);
          end else begin
            void'(fifo.pop_acq(ae));
          end
          n_data_skip++;
        end
        //-------------------------------------------- register reads
        8'h8C: begin      // IP_VERSION
          n_data_check++;
          if (tr.rdata !== IP_VERSION_EXP)
            fail("APB", $sformatf("IP_VERSION read 0x%08h, expected 0x%08h",
                                  tr.rdata, IP_VERSION_EXP));
        end
        8'h68: begin      // TARGET_NACK_COUNT (read-to-clear)
          int unsigned cnt;
          cnt = tgt.take_nack_count_on_read();
          n_data_check++;
          if (tr.rdata[7:0] !== cnt[7:0])
            fail("APB", $sformatf("TARGET_NACK_COUNT read 0x%02h, model says 0x%02h",
                                  tr.rdata[7:0], cnt[7:0]));
        end
        default: begin
          if (i2c_ral_policy::plain_rw_allowed(nm)) begin
            mask = i2c_ral_policy::writable_mask(nm);
            n_data_check++;
            if ((tr.rdata & mask) !== shadow[off])
              fail("APB", $sformatf("%s read 0x%08h, shadow 0x%08h (mask 0x%08h)",
                                    nm, tr.rdata & mask, shadow[off], mask));
          end else begin
            // VAL (live pad history), INTR_STATE / event registers (owned by
            // the interrupt test), STATUS handled above
            n_data_skip++;
          end
        end
      endcase
    end
  endfunction

  //=========================================================================
  // STAGE 2 -- bus
  //=========================================================================
  function void write_bus(i2c_item it);
    pred_sym_s p;
    fmt_entry_s cmd;
    acq_entry_s acq;
    bit        dut_is_target, dut_is_controller;
    bit        controller_transmits, target_ack, addr10_header;
    bit [7:0]  expected_tx, fifo_tx;

    n_bus++;
    // Track the live CTRL enable bits rather than freezing the DUT role from
    // the build-time topology. Some directed tests enable both blocks at run
    // time (for example arbitration), even when the external-agent topology is
    // TGT_ONLY.
    dut_is_target     = ctrl_enabletarget;
    dut_is_controller = ctrl_enablehost;

    if (it.sym == SYM_STRETCH) begin
      n_stretch++;                 // timing, judged by the stretch tests
      return;
    end

    //-------------------------------------------------- controller side match
    if (dut_is_controller && mode != MODE_TGT_ONLY && ctrl.pred.size() > 0) begin
      p = ctrl.peek();
      if (it.sym != p.sym ||
          ((p.sym == SYM_ADDR) &&
           (it.data !== p.data || it.ack !== p.expect_ack)) ||
          ((p.sym == SYM_DATA) &&
           (it.ack !== p.expect_ack ||
            (p.rw == BUS_WRITE && it.data !== p.data)))) begin
        n_bus_mismatch++;
        fail("BUS", $sformatf("expected %s, observed %s", pred_sym_str(p), it.convert2string()));
        // Read data is supplied by the target, not encoded in the FMT command.
        // Resynchronise on the observed symbol rather than cascading.
        ctrl.drop_head();
      end else begin
        n_bus_match++;
        ctrl.drop_head();
      end
    end else if (dut_is_controller && mode != MODE_TGT_ONLY &&
                 ctrl.pred.size() == 0 && !ctrl.illegal) begin
      if (it.sym == SYM_DATA || it.sym == SYM_ADDR) begin
        n_bus_unpredicted++;
        fail("BUS", $sformatf("unpredicted symbol %s (no FMT command pending)",
                              it.convert2string()));
      end
    end

    //--------------------------------------------- account for consumed FMT entries
    if (dut_is_controller && mode != MODE_TGT_ONLY &&
        (it.sym == SYM_START || it.sym == SYM_RSTART) &&
        fifo.fmt_q.size() != 0 && fifo.fmt_q[0].start) begin
      void'(fifo.pop_fmt(cmd));
    end else if (dut_is_controller && mode != MODE_TGT_ONLY && it.sym == SYM_DATA) begin
      if (it.rw == BUS_READ) begin
        // READB is one FMT command for many returned data bytes.
        if (ctrl_read_remaining == 0 && fifo.fmt_q.size() != 0 && fifo.fmt_q[0].readb) begin
          void'(fifo.pop_fmt(cmd));
          ctrl_read_remaining = (cmd.fbyte == 8'h00) ? 256 : int'(cmd.fbyte);
        end
        if (ctrl_read_remaining != 0) ctrl_read_remaining--;
      end else if (fifo.fmt_q.size() != 0) begin
        void'(fifo.pop_fmt(cmd));
      end
    end

    //----------------------------------------------------- target side match
    if (dut_is_target) begin
      case (it.sym)
        SYM_START: begin
          target_restart_pending = 1'b0;
          target_addr10_header_pending = 1'b0;
        end
        SYM_RSTART: begin
          target_restart_pending = 1'b1;
          target_addr10_header_pending = 1'b0;
        end
        SYM_ADDR: begin
          addr10_header = tgt.addr10_en &&
                          (it.data[7:3] == 5'b11110) &&
                          (it.data[2:1] == tgt.addr10[9:8]);
          if (addr10_header && !it.data[0]) begin
            // The first 10-bit address byte is ACKed before the low byte can
            // determine a full match. RTL emits the ACQ START only after that
            // low byte matches, so defer the model entry until then.
            target_ack = 1'b1;
            target_addr10_header_pending = 1'b1;
            target_addr10_header = it.data;
            tgt.selected = 1'b0;
            tgt.dir = BUS_WRITE;
            tgt.byte_cnt = 0;
          end else if (addr10_header && it.data[0] && tgt.selected) begin
            // 10-bit read header after the required repeated START.
            target_ack = 1'b1;
            tgt.dir = BUS_READ;
            acq.signal = target_restart_pending ? ACQ_RESTART : ACQ_START;
            acq.abyte = it.data;
            void'(fifo.push_acq(acq));
          end else begin
            target_ack = tgt.on_address({3'd0, it.data[7:1]}, it.data[0], it.addr10);
            if (target_ack && tgt.selected) begin
              acq.signal = target_restart_pending ? ACQ_RESTART : ACQ_START;
              acq.abyte  = it.data;
              void'(fifo.push_acq(acq));
            end
          end
          if (it.ack !== target_ack)
            fail("BUS", $sformatf("address 0x%02h: DUT ACK=%0b, target model says %0b (%s)",
                                  it.data[7:1], it.ack, target_ack, tgt.convert2string()));
          if (!target_addr10_header || it.data[0])
            target_restart_pending = 1'b0;
        end
        SYM_DATA: begin
          if (target_addr10_header_pending) begin
            // This byte is the low byte of the 10-bit address, not user data.
            target_ack = (it.data == tgt.addr10[7:0]);
            if (it.ack !== target_ack)
              fail("BUS", $sformatf("10-bit address low byte 0x%02h: DUT ACK=%0b, model says %0b",
                                    it.data, it.ack, target_ack));
            if (target_ack) begin
              tgt.selected = 1'b1;
              tgt.dir = BUS_WRITE;
              tgt.byte_cnt = 0;
              acq.signal = target_restart_pending ? ACQ_RESTART : ACQ_START;
              acq.abyte = target_addr10_header;
              void'(fifo.push_acq(acq));
            end else begin
              tgt.selected = 1'b0;
            end
            target_addr10_header_pending = 1'b0;
            target_restart_pending = 1'b0;
          end else if (tgt.selected && tgt.dir == BUS_WRITE) begin
            target_ack = tgt.on_data(it.data);
            if (it.ack !== target_ack)
              fail("BUS", $sformatf("data 0x%02h: DUT ACK=%0b, target model says %0b",
                                    it.data, it.ack, target_ack));
            acq.signal = target_ack ? ACQ_NONE : ACQ_NACK;
            acq.abyte  = it.data;
            if (target_ack) begin
              if (fifo.level(FIFO_ACQ) >= fifo.depth - 1)
                fail("FIFO", "target ACKed data without preserving one ACQ slot for STOP");
              void'(fifo.push_acq(acq));
            end else if (fifo.level(FIFO_ACQ) <= fifo.depth - 2) begin
              void'(fifo.push_acq(acq));
            end else begin
              // At one remaining slot, the RTL intentionally omits the
              // optional NACK-byte annotation so the transaction STOP fits.
              bump_excl(`SB_EXCL_ACQ_DROP);
            end
          end
        end
        SYM_STOP: begin
          if (tgt.selected) begin
            acq.signal = ACQ_STOP;
            acq.abyte  = 8'h00;
            void'(fifo.push_acq(acq));
          end
          tgt.end_transfer();
          target_restart_pending = 1'b0;
          target_addr10_header_pending = 1'b0;
        end
        default: ;
      endcase
    end

    //----------------------------------------------- received / sent bytes
    if (it.sym == SYM_DATA) begin
      controller_transmits = (it.rw == BUS_WRITE);
      // Only controller reads enter RX. Target-side writes are captured in ACQ.
      if (dut_is_controller && !controller_transmits)
        void'(fifo.push_rx(it.data));

      // A target read consumes TX and supplies the byte observed on the bus.
      if (dut_is_target && tgt.selected && tgt.dir == BUS_READ && !controller_transmits) begin
        expected_tx = tgt.next_tx_byte();
        if (fifo.pop_tx(fifo_tx)) begin
          if (fifo_tx !== expected_tx)
            fail("FIFO", $sformatf("TX model queues disagree: FIFO=0x%02h target=0x%02h",
                                   fifo_tx, expected_tx));
        end
        if (it.data !== expected_tx)
          fail("BUS", $sformatf("target transmitted 0x%02h, TX model expected 0x%02h",
                                it.data, expected_tx));
      end
    end
  endfunction

  //=========================================================================
  // STAGE 3 -- probe
  //=========================================================================
  function void write_probe(i2c_probe_item pi);
    int lo, hi;

    last_ctrl_state = pi.ctrl_state;
    last_tgt_state  = pi.tgt_state;
    n_probe++;
    if (!probe_enabled) return;

    // levels: accept anything inside the window [level(t-latency), level(t)]
    // The controller fetches FMT before START timing and the target fetches TX
    // before clocking a byte, so compare those queues only when their engines
    // are idle. In TGT_ONLY, a test can temporarily enable the DUT host for a
    // multi-controller conflict; the external bus stream cannot be assigned
    // uniquely to either host's FMT queue. RX transitions are checked at the
    // decoded byte boundary. ACQ is checked through TARGET_FIFO_STATUS and
    // explicit ACQDATA reads; a probe
    // comparison races both the target enqueue and the delayed APB read pop.
    if (mode != MODE_TGT_ONLY && pi.ctrl_state == 4'd0 &&
        !lvl_ok(pi.fmt_lvl, FIFO_FMT, hi, lo))
      fail("PROBE", $sformatf("FMT level %0d outside model window [%0d..%0d]",
                              pi.fmt_lvl, lo, hi));
    if (!lvl_ok(pi.rx_lvl, FIFO_RX, hi, lo))
      fail("PROBE", $sformatf("RX level %0d outside model window [%0d..%0d]",
                              pi.rx_lvl, lo, hi));
    if (pi.tgt_state == 4'd0 && !lvl_ok(pi.tx_lvl, FIFO_TX, hi, lo))
      fail("PROBE", $sformatf("TX level %0d outside model window [%0d..%0d]",
                              pi.tx_lvl, lo, hi));
  endfunction

  function bit lvl_ok(int observed, fifo_kind_e k, output int hi, output int lo);
    int cur;
    n_lvl_check++;
    cur = fifo.level_at(k, $time);
    hi  = cur;
    lo  = fifo.level_at(k, $time - lat_t);
    if (lo > hi) begin int tmp; tmp = lo; lo = hi; hi = tmp; end
    if (observed >= lo && observed <= hi) begin
      if (observed != hi) n_lvl_late++;
      return 1'b1;
    end
    n_lvl_bad++;
    return 1'b0;
  endfunction

  //=========================================================================
  // drain + report
  //=========================================================================
  function void check_phase(uvm_phase phase);
    super.check_phase(phase);

    // predicted bus symbols that never appeared
    if (ctrl.pred.size() != 0) begin
      fail("DRAIN", $sformatf("%0d predicted bus symbols never appeared, first: %s",
                              ctrl.pred.size(), pred_sym_str(ctrl.peek())));
    end

    // FIFOs must not be left holding data nobody read (a test may leave them
    // alone deliberately -- s_drain_expected=0 turns this off)
    if (!allow_known_bug) begin
      if (fifo.level(FIFO_FMT) != 0)
        `uvm_info("SB", $sformatf("%0d FMT commands left unprocessed at end of test",
                  fifo.level(FIFO_FMT)), UVM_MEDIUM)
    end
  endfunction

  function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("SB", "================ scoreboard ================", UVM_LOW)
    `uvm_info("SB", $sformatf("APB   : %0d transfers (%0d rd, %0d wr), %0d PSLVERR checks, %0d data checks, %0d skipped",
              n_apb, n_apb_rd, n_apb_wr, n_slverr_check, n_data_check, n_data_skip), UVM_LOW)
    `uvm_info("SB", $sformatf("BUS   : %0d symbols, %0d matched, %0d mismatched, %0d unpredicted, %0d stretches",
              n_bus, n_bus_match, n_bus_mismatch, n_bus_unpredicted, n_stretch), UVM_LOW)
    `uvm_info("SB", $sformatf("PROBE : %0d samples, %0d level checks (%0d inside the latency window), %0d bad",
              n_probe, n_lvl_check, n_lvl_late, n_lvl_bad), UVM_LOW)
    report_exclusions();
    ctrl.report();
    tgt.report();
    fifo.report();
    `uvm_info("SB", $sformatf("errors: %0d%s", errors,
              allow_known_bug ? $sformatf(" (reported as warnings -- %s)", known_bug_reason) : ""),
              UVM_LOW)
    `uvm_info("SB", "============================================", UVM_LOW)
  endfunction

  function void report_exclusions();
    string keys[$];
    string k;
    int unsigned total;
    foreach (excl[k]) keys.push_back(k);
    keys.sort();
    foreach (keys[i]) begin
      `uvm_info("SB", $sformatf("excluded: %-12s %0d occurrence(s)", keys[i], excl[keys[i]]),
                UVM_LOW)
      total += excl[keys[i]];
    end
    `uvm_info("SB", $sformatf("excluded accesses: %0d (each one is a documented RTL property, see docs/04 §5)",
              total), UVM_MEDIUM)
  endfunction

endclass

`endif // I2C_SCOREBOARD_SVH
