//-----------------------------------------------------------------------------
// i2c_ctrl_ref_model.svh -- predicts the bus traffic caused by FMT entries.
//
// Used when the DUT is the CONTROLLER (MODE_CTRL_ONLY and MODE_LOOPBACK): every
// FDATA write that the FMT FIFO accepted becomes one command, and this model
// turns commands into the symbol stream the bus must see.
//
// Command encoding (FDATA, 13 bits -- i2c_reg_top.v / guide §7):
//
//   [12] NAKOK   [11] RCONT   [10] READB   [9] STOP   [8] START   [7:0] FBYTE
//
// Rules implemented here, each traceable to evidence:
//
//  * START=1, READB=0 : START (or repeated START if a transfer is open), then
//    transmit FBYTE and expect the configured address ACK/NACK. FBYTE[0] is
//    the R/W bit of the address byte, so a read transaction is opened by
//    FBYTE = {addr, 1'b1}.
//  * START=0, READB=0 : transmit FBYTE; expect a data ACK only when an
//    address phase selected the peer and its data policy allows ACK. An
//    unaddressed recovery byte is therefore expected to be NACKed.
//  * START=1, READB=1 : *illegal* -- a byte cannot start a transfer and be
//    received at the same time.  That is finding N1 (READB on the address entry
//    breaks the transfer); the model refuses to predict anything for the rest
//    of the stream and hands the case to the exclusion SB_EXCL_BUS_FAULT.
//  * START=0, READB=1 : receive FBYTE bytes (FBYTE=0 means 256, finding F1).
//    NAKOK=1 means the controller NACKs the last received byte.
//  * STOP=1  : STOP ends the transfer after this entry.
//  * RCONT=1 : transfer stays open, the next entry must begin with a START.
//  * MASK=0  : an entry with FBYTE=0 in a write stream still transmits 0x00;
//    "MASK" as a disable is a FIELD effect, not a command effect (N5), so it is
//    not modelled here.
//
// The model predicts only what it can derive from commands alone.  Anything
// that depends on the far end (an unexpected NACK, arbitration loss, a bus
// timeout, OVRD driving the pins) is the scoreboard's business, and it reports
// those with an SB_EXCL_* category rather than blaming this model.
//-----------------------------------------------------------------------------
`ifndef I2C_CTRL_REF_MODEL_SVH
`define I2C_CTRL_REF_MODEL_SVH

// One predicted bus symbol.
typedef struct packed {
  bus_sym_e  sym;
  bit [7:0]  data;
  bit [9:0]  addr;
  bus_dir_e  rw;
  bit        expect_ack;
  int        byte_index;
} pred_sym_s;

function automatic string pred_sym_str(pred_sym_s p);
  case (p.sym)
    SYM_START : return "START";
    SYM_RSTART: return "RSTART";
    SYM_STOP  : return "STOP";
    SYM_ADDR  : return $sformatf("ADDR 0x%02h %s expect %s",
                                 p.data, (p.rw == BUS_READ) ? "R" : "W",
                                 p.expect_ack ? "ACK" : "NACK");
    SYM_DATA  : return $sformatf("DATA 0x%02h expect %s", p.data,
                                 p.expect_ack ? "ACK" : "NACK");
    default   : return p.sym.name();
  endcase
endfunction

class i2c_ctrl_ref_model extends uvm_object;
  `uvm_object_utils(i2c_ctrl_ref_model)

  //------------------------------------------------------- predicted stream
  pred_sym_s pred[$];      // symbols the bus must produce, in order

  //------------------------------------------------------------ state
  bit       in_xfer     = 1'b0;   // a transfer is open (no STOP yet)
  bit       illegal     = 1'b0;   // N1 seen: prediction disabled for this stream
  bit       peer_addr_ack = 1'b1; // configured external target response
  bit       peer_data_ack = 1'b1;
  bit       peer_selected = 1'b0; // target ACKed the current START/address
  bit [7:0] addr_byte   = 8'h00;
  bus_dir_e cur_dir     = BUS_WRITE;
  int       rd_remaining = 0;     // bytes still to be received

  //------------------------------------------------------------ statistics
  int unsigned n_entries     = 0;
  int unsigned n_start       = 0;
  int unsigned n_rstart      = 0;
  int unsigned n_stop        = 0;
  int unsigned n_bytes_tx    = 0;
  int unsigned n_bytes_rx    = 0;
  int unsigned n_illegal_n1  = 0;
  int unsigned n_read_256    = 0;
  int unsigned n_rcont       = 0;

  function new(string name = "i2c_ctrl_ref_model");
    super.new(name);
  endfunction

  function void clear();
    pred.delete();
    in_xfer = 1'b0; illegal = 1'b0; peer_selected = 1'b0; addr_byte = 8'h00;
    cur_dir = BUS_WRITE; rd_remaining = 0;
    n_entries = 0; n_start = 0; n_rstart = 0; n_stop = 0;
    n_bytes_tx = 0; n_bytes_rx = 0; n_illegal_n1 = 0; n_read_256 = 0; n_rcont = 0;
  endfunction

  //==================================================== one command -> symbols
  function void consume_fmt(fmt_entry_s e);
    pred_sym_s p;
    n_entries++;

    //--------------------------------------------------- START / RSTART
    if (e.start) begin
      if (e.readb) begin
        // N1: a START entry that also asks to receive.  Nothing sensible can be
        // predicted after this, so the stream is abandoned rather than guessed.
        n_illegal_n1++;
        illegal = 1'b1;
        `uvm_info("CTRL_REF", $sformatf(
                  "N1: START entry with READB=1 (FBYTE=0x%02h) -- bus prediction disabled for this stream",
                  e.fbyte), UVM_LOW)
        return;
      end
      p.sym = in_xfer ? SYM_RSTART : SYM_START;
      p.data = 8'h00; p.addr = '0; p.rw = BUS_WRITE;
      p.expect_ack = 1'b1; p.byte_index = -1;
      pred.push_back(p);
      if (in_xfer) n_rstart++; else n_start++;

      // the address byte rides on the START entry
      p.sym         = SYM_ADDR;
      p.data        = e.fbyte;
      p.addr        = {3'd0, e.fbyte[7:1]};
      p.rw          = e.fbyte[0] ? BUS_READ : BUS_WRITE;
      p.expect_ack  = peer_addr_ack; // configured peer response (may NACK address)
      p.byte_index  = 0;
      pred.push_back(p);
      peer_selected = p.expect_ack;

      addr_byte = e.fbyte;
      cur_dir   = p.rw;
      in_xfer   = 1'b1;
      rd_remaining = 0;
      n_bytes_tx++;

      // a read transfer opened here still needs its READB entry for the length
      if (e.stop) begin
        p.sym = SYM_STOP; p.data = 8'h00; p.addr = '0; p.rw = BUS_WRITE;
        p.expect_ack = 1'b0; p.byte_index = -1;
        pred.push_back(p);
        n_stop++; in_xfer = 1'b0; peer_selected = 1'b0;
      end
      return;
    end

    //------------------------------------------------------- length / data
    if (e.readb) begin
      // receive FBYTE bytes; 0 means 256
      rd_remaining = (e.fbyte == 8'h00) ? 256 : int'(e.fbyte);
      if (e.fbyte == 8'h00) n_read_256++;
      n_bytes_rx += rd_remaining;
      for (int i = 0; i < rd_remaining; i++) begin
        p.sym        = SYM_DATA;
        p.data       = 8'h00;                 // value comes from the far end
        p.addr       = '0;
        p.rw         = BUS_READ;
        // NAKOK=1: the controller NACKs the last received byte
        p.expect_ack = !(e.nakok && (i == rd_remaining - 1));
        p.byte_index = i + 1;
        pred.push_back(p);
      end
    end else begin
      // transmit one byte
      p.sym        = SYM_DATA;
      p.data       = e.fbyte;
      p.addr       = '0;
      p.rw         = BUS_WRITE;
      // Data can be ACKed only after a START/address phase selected the peer.
      // A recovery byte sent after FMTRST has no active target, so it is NACKed.
      p.expect_ack = peer_data_ack && peer_selected;
      p.byte_index = 1;
      pred.push_back(p);
      n_bytes_tx++;
    end

    //---------------------------------------------------------- terminate
    if (e.rcont) begin
      n_rcont++;                // transfer stays open: next START is a RSTART
    end else if (e.stop) begin
      p.sym = SYM_STOP; p.data = 8'h00; p.addr = '0; p.rw = BUS_WRITE;
      p.expect_ack = 1'b0; p.byte_index = -1;
      pred.push_back(p);
      n_stop++;
      in_xfer = 1'b0;
      peer_selected = 1'b0;
    end
  endfunction

  //=========================================================== book-keeping
  function int unsigned num_pending();
    return pred.size();
  endfunction

  function pred_sym_s peek();
    return pred[0];
  endfunction

  function void drop_head();
    if (pred.size() != 0) void'(pred.pop_front());
  endfunction

  function void report(string tag = "CTRL_REF");
    `uvm_info(tag, $sformatf(
      "FMT commands: %0d | START %0d RSTART %0d STOP %0d | bytes TX %0d RX %0d | RCONT %0d | 256-byte reads %0d | N1 violations %0d | symbols still predicted %0d",
      n_entries, n_start, n_rstart, n_stop, n_bytes_tx, n_bytes_rx,
      n_rcont, n_read_256, n_illegal_n1, pred.size()), UVM_LOW)
  endfunction

endclass

`endif // I2C_CTRL_REF_MODEL_SVH
