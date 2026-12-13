//-----------------------------------------------------------------------------
// i2c_fifo_ref_model.svh -- the four 64-deep FIFOs, as the RTL owns them.
//
// This is a mechanical queue model: it does not decide what a FIFO access
// *means*, it only applies the DUT's own rules and remembers the result:
//
//   * depth 64, push into a full FIFO is DROPPED silently (observation O5 for
//     ACQ, same code path for the other three),
//   * a pop from an empty FIFO returns the last read value (the RTL does not
//     change rdata on an empty pop),
//   * a flush empties a FIFO without touching the others (FIFO_CTRL),
//   * levels are reported as 0..64 on bits [11:0]/[27:16] of the FIFO_STATUS
//     registers and as full/empty flags on STATUS,
//   * the side effect of an APB access lands 2 cycles later (observation N4),
//     so every level change is time-stamped and level_at() answers "what did
//     the hardware show at time t".
//
// Whoever knows *why* a push happens (an FDATA write, a received byte, a
// transmitted byte) calls these methods: the register layer calls them from the
// scoreboard's APB stage, the bus layer from its bus stage.
//-----------------------------------------------------------------------------
`ifndef I2C_FIFO_REF_MODEL_SVH
`define I2C_FIFO_REF_MODEL_SVH

typedef enum bit [1:0] {
  FIFO_FMT = 2'd0,
  FIFO_RX  = 2'd1,
  FIFO_TX  = 2'd2,
  FIFO_ACQ = 2'd3
} fifo_kind_e;

function automatic string fifo_kind_name(fifo_kind_e k);
  case (k)
    FIFO_FMT: return "FMT";
    FIFO_RX : return "RX";
    FIFO_TX : return "TX";
    FIFO_ACQ: return "ACQ";
    default : return "?";
  endcase
endfunction

class i2c_fifo_ref_model extends uvm_object;
  `uvm_object_utils(i2c_fifo_ref_model)

  //------------------------------------------------------------ configuration
  int unsigned depth   = FIFO_DEPTH;   // 64
  int unsigned latency = 2;            // pclk cycles, observation N4
  int unsigned hist_max = 256;         // level history entries per FIFO

  //----------------------------------------------------------------- contents
  fmt_entry_s  fmt_q[$];
  bit [7:0]    rx_q[$];
  bit [7:0]    tx_q[$];
  acq_entry_s  acq_q[$];

  // last value read out of an empty FIFO (the RTL keeps the previous rdata)
  bit [7:0]    rx_last_read  = 8'h00;
  bit [10:0]   acq_last_read = 11'h000;

  //--------------------------------------------------------------- statistics
  int unsigned n_push[4];
  int unsigned n_pop[4];
  int unsigned n_drop[4];
  int unsigned n_empty_pop[4];
  int unsigned n_flush[4];

  // level history: (level, time of change)
  typedef struct { int lvl; time t; } snap_s;
  snap_s fmt_h[$], rx_h[$], tx_h[$], acq_h[$];

  function new(string name = "i2c_fifo_ref_model");
    super.new(name);
    clear();
  endfunction

  //=================================================================== levels
  function int level(fifo_kind_e k);
    case (k)
      FIFO_FMT: return fmt_q.size();
      FIFO_RX : return rx_q.size();
      FIFO_TX : return tx_q.size();
      FIFO_ACQ: return acq_q.size();
      default : return 0;
    endcase
  endfunction

  function bit is_full(fifo_kind_e k);
    return (level(k) >= depth);
  endfunction

  function bit is_empty(fifo_kind_e k);
    return (level(k) == 0);
  endfunction

  // Level the hardware was showing at time `t`.  Used by the scoreboard for
  // reads of STATUS / FIFO_STATUS, which are sampled 2 cycles after the access
  // that changed them (N4): comparing against "the level at the read's own
  // timestamp" would be wrong by exactly that window.
  function int level_at(fifo_kind_e k, time t);
    snap_s h[$];
    case (k)
      FIFO_FMT: h = fmt_h;
      FIFO_RX : h = rx_h;
      FIFO_TX : h = tx_h;
      FIFO_ACQ: h = acq_h;
      default : h = fmt_h;
    endcase
    if (h.size() == 0) return 0;
    // walk backwards to the last change at or before t
    for (int i = h.size() - 1; i >= 0; i--)
      if (h[i].t <= t) return h[i].lvl;
    return h[0].lvl;
  endfunction

  //================================================================= the FIFOs
  // FDATA -> FMT FIFO.  Returns 1 if the entry was accepted.
  function bit push_fmt(fmt_entry_s e);
    if (fmt_q.size() >= depth) begin
      n_drop[FIFO_FMT]++;
      record(FIFO_FMT);
      return 1'b0;
    end
    fmt_q.push_back(e);
    n_push[FIFO_FMT]++;
    record(FIFO_FMT);
    return 1'b1;
  endfunction

  function bit pop_fmt(output fmt_entry_s e);
    if (fmt_q.size() == 0) begin
      n_empty_pop[FIFO_FMT]++;
      e = '{nakok:1'b0, rcont:1'b0, readb:1'b0, stop:1'b0, start:1'b0, fbyte:8'h00};
      return 1'b0;
    end
    e = fmt_q.pop_front();
    n_pop[FIFO_FMT]++;
    record(FIFO_FMT);
    return 1'b1;
  endfunction

  // A byte received on the bus -> RX FIFO (pushed by the core, read via RDATA).
  function bit push_rx(bit [7:0] d);
    if (rx_q.size() >= depth) begin
      n_drop[FIFO_RX]++;
      record(FIFO_RX);
      return 1'b0;
    end
    rx_q.push_back(d);
    n_push[FIFO_RX]++;
    record(FIFO_RX);
    return 1'b1;
  endfunction

  // RDATA read -> pop RX FIFO.
  function bit pop_rx(output bit [7:0] d);
    if (rx_q.size() == 0) begin
      n_empty_pop[FIFO_RX]++;
      d = rx_last_read;             // RTL: rdata is not updated on an empty pop
      return 1'b0;
    end
    d = rx_q.pop_front();
    rx_last_read = d;
    n_pop[FIFO_RX]++;
    record(FIFO_RX);
    return 1'b1;
  endfunction

  // TXDATA write -> TX FIFO.
  function bit push_tx(bit [7:0] d);
    if (tx_q.size() >= depth) begin
      n_drop[FIFO_TX]++;
      record(FIFO_TX);
      return 1'b0;
    end
    tx_q.push_back(d);
    n_push[FIFO_TX]++;
    record(FIFO_TX);
    return 1'b1;
  endfunction

  // A byte transmitted on the bus -> pop TX FIFO.
  function bit pop_tx(output bit [7:0] d);
    if (tx_q.size() == 0) begin
      n_empty_pop[FIFO_TX]++;
      d = 8'h00;                    // the driver decides the fill byte
      return 1'b0;
    end
    d = tx_q.pop_front();
    n_pop[FIFO_TX]++;
    record(FIFO_TX);
    return 1'b1;
  endfunction

  // Every symbol the bus decoder can annotate -> ACQ FIFO.
  function bit push_acq(acq_entry_s e);
    if (acq_q.size() >= depth) begin
      n_drop[FIFO_ACQ]++;
      record(FIFO_ACQ);
      return 1'b0;
    end
    acq_q.push_back(e);
    n_push[FIFO_ACQ]++;
    record(FIFO_ACQ);
    return 1'b1;
  endfunction

  // ACQDATA / ACQ_FIFO_NEXT_DATA read -> pop ACQ FIFO.
  function bit pop_acq(output acq_entry_s e);
    if (acq_q.size() == 0) begin
      n_empty_pop[FIFO_ACQ]++;
      e = '{signal:ACQ_NONE, abyte:8'h00};
      return 1'b0;
    end
    e = acq_q.pop_front();
    acq_last_read = acq_to_bits(e);
    n_pop[FIFO_ACQ]++;
    record(FIFO_ACQ);
    return 1'b1;
  endfunction

  function void flush(fifo_kind_e k);
    case (k)
      FIFO_FMT: fmt_q.delete();
      FIFO_RX : rx_q.delete();
      FIFO_TX : tx_q.delete();
      FIFO_ACQ: acq_q.delete();
      default : ;
    endcase
    n_flush[k]++;
    record(k);
  endfunction

  function void flush_all();
    flush(FIFO_FMT); flush(FIFO_RX); flush(FIFO_TX); flush(FIFO_ACQ);
  endfunction

  function void clear();
    fmt_q.delete(); rx_q.delete(); tx_q.delete(); acq_q.delete();
    fmt_h.delete(); rx_h.delete(); tx_h.delete(); acq_h.delete();
    foreach (n_push[i])       n_push[i] = 0;
    foreach (n_pop[i])        n_pop[i] = 0;
    foreach (n_drop[i])       n_drop[i] = 0;
    foreach (n_empty_pop[i])  n_empty_pop[i] = 0;
    foreach (n_flush[i])      n_flush[i] = 0;
    rx_last_read = 8'h00; acq_last_read = 11'h000;
  endfunction

  //=========================================================== register images
  // STATUS[9:0] from the model's own flags (bit positions from i2c_reg_top.v).
  function bit [9:0] status_bits();
    bit [9:0] v;
    v[0] = is_full(FIFO_FMT);     // fmtfull
    v[1] = is_full(FIFO_RX);      // rxfull
    v[2] = is_empty(FIFO_FMT);    // fmtempty
    v[3] = 1'b0;                  // hostidle   -- FSM, not a FIFO flag
    v[4] = 1'b0;                  // targetidle -- FSM, not a FIFO flag
    v[5] = is_empty(FIFO_RX);     // rxempty
    v[6] = is_full(FIFO_TX);      // txfull
    v[7] = is_full(FIFO_ACQ);     // acqfull
    v[8] = is_empty(FIFO_TX);     // txempty
    v[9] = is_empty(FIFO_ACQ);    // acqempty
    return v;
  endfunction

  // 0x2C: {4'd0, rx_lvl, 4'd0, fmt_lvl}
  function bit [31:0] host_fifo_status_word();
    bit [11:0] rx_l, fmt_l;
    rx_l  = level(FIFO_RX);
    fmt_l = level(FIFO_FMT);
    return {4'd0, rx_l, 4'd0, fmt_l};
  endfunction

  // 0x30: {4'd0, acq_lvl, 4'd0, tx_lvl}
  function bit [31:0] target_fifo_status_word();
    bit [11:0] acq_l, tx_l;
    acq_l = level(FIFO_ACQ);
    tx_l  = level(FIFO_TX);
    return {4'd0, acq_l, 4'd0, tx_l};
  endfunction

  // The RTL compares "< threshold", so a threshold of 0 can never fire (N5).
  function bit below_threshold(fifo_kind_e k, bit [11:0] thresh);
    return (level(k) < thresh);
  endfunction

  function bit [31:0] host_fifo_status_word_at(time t);
    int rx_l, fmt_l;
    rx_l  = level_at(FIFO_RX, t);
    fmt_l = level_at(FIFO_FMT, t);
    return {4'd0, rx_l[11:0], 4'd0, fmt_l[11:0]};
  endfunction

  function bit [31:0] target_fifo_status_word_at(time t);
    int acq_l, tx_l;
    acq_l = level_at(FIFO_ACQ, t);
    tx_l  = level_at(FIFO_TX, t);
    return {4'd0, acq_l[11:0], 4'd0, tx_l[11:0]};
  endfunction

  //=================================================================== history
  function void record(fifo_kind_e k);
    snap_s s;
    s.lvl = level(k);
    s.t   = $time;
    case (k)
      FIFO_FMT: begin fmt_h.push_back(s); if (fmt_h.size() > hist_max) void'(fmt_h.pop_front()); end
      FIFO_RX : begin rx_h.push_back(s);  if (rx_h.size()  > hist_max) void'(rx_h.pop_front()); end
      FIFO_TX : begin tx_h.push_back(s);  if (tx_h.size()  > hist_max) void'(tx_h.pop_front()); end
      FIFO_ACQ: begin acq_h.push_back(s); if (acq_h.size() > hist_max) void'(acq_h.pop_front()); end
      default : ;
    endcase
  endfunction

  //==================================================================== report
  function string convert2string();
    return $sformatf("FMT %0d/%0d RX %0d/%0d TX %0d/%0d ACQ %0d/%0d (drops: fmt %0d rx %0d tx %0d acq %0d)",
                     fmt_q.size(), depth, rx_q.size(), depth, tx_q.size(), depth,
                     acq_q.size(), depth, n_drop[FIFO_FMT], n_drop[FIFO_RX],
                     n_drop[FIFO_TX], n_drop[FIFO_ACQ]);
  endfunction

  function void report(string tag = "FIFO_REF");
    `uvm_info(tag, convert2string(), UVM_LOW)
    foreach (n_drop[i])
      if (n_drop[i] != 0)
        `uvm_info(tag, $sformatf("%s FIFO: %0d pushes dropped because the FIFO was full",
                  fifo_kind_name(fifo_kind_e'(i)), n_drop[i]), UVM_LOW)
    foreach (n_empty_pop[i])
      if (n_empty_pop[i] != 0)
        `uvm_info(tag, $sformatf("%s FIFO: %0d pops from an empty FIFO",
                  fifo_kind_name(fifo_kind_e'(i)), n_empty_pop[i]), UVM_LOW)
  endfunction

endclass

`endif // I2C_FIFO_REF_MODEL_SVH
