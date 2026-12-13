//-----------------------------------------------------------------------------
// i2c_item.svh -- three transaction types for the I2C side.
//
//   i2c_item     : one DECODED bus symbol (published by monitors, agents)
//   i2c_xfer     : one requested transfer (driven into a controller agent)
//   i2c_tgt_cmd  : one command to the reactive target agent
//
// Keeping these separate is deliberate: a monitor must never need to know what
// a sequence intended, and a sequence must never fabricate a bus symbol.
//-----------------------------------------------------------------------------
`ifndef I2C_ITEM_SVH
`define I2C_ITEM_SVH

//=============================================================================
// Decoded bus symbol
//=============================================================================
class i2c_item extends uvm_sequence_item;

  bus_sym_e   sym;          // START / RSTART / STOP / ADDR / DATA / ACK / NACK / STRETCH
  bus_dir_e   rw;           // valid for ADDR (bit 0 of the address byte)
  bit [9:0]   addr;         // 7-bit or 10-bit address
  bit         addr10;       // transaction used 10-bit addressing
  bit [7:0]   data;         // ADDR / DATA payload
  bit         ack;          // 1 = ACK (receiver pulled SDA low), 0 = NACK
  bit [2:0]   acq_sig;      // matching ACQ annotation, if any
  int         stretch_cycles;   // for STRETCH symbols
  time        t_stamp;
  string      source;       // "bus_monitor" / "ext_ctrl" / "ext_tgt" / "probe"

  // identity of the byte inside its transfer (helps ordered matching)
  int         byte_index;   // 0 = address, 1.. = data

  `uvm_object_utils_begin(i2c_item)
    `uvm_field_enum(bus_sym_e, sym,  UVM_ALL_ON)
    `uvm_field_enum(bus_dir_e, rw,   UVM_ALL_ON)
    `uvm_field_int (addr,            UVM_ALL_ON | UVM_HEX)
    `uvm_field_int (addr10,          UVM_ALL_ON)
    `uvm_field_int (data,            UVM_ALL_ON | UVM_HEX)
    `uvm_field_int (ack,             UVM_ALL_ON)
    `uvm_field_int (byte_index,      UVM_ALL_ON | UVM_DEC)
    `uvm_field_string(source,        UVM_ALL_ON)
  `uvm_object_utils_end

  function new(string name = "i2c_item");
    super.new(name);
    sym = SYM_DATA; rw = BUS_WRITE; addr = '0; data = '0; ack = 1'b0;
    addr10 = 1'b0; acq_sig = 3'd0; stretch_cycles = 0; byte_index = 0;
    source = "none"; t_stamp = 0;
  endfunction

  function string convert2string();
    case (sym)
      SYM_START  : return $sformatf("START   @%0t", t_stamp);
      SYM_RSTART : return $sformatf("RSTART  @%0t", t_stamp);
      SYM_STOP   : return $sformatf("STOP    @%0t", t_stamp);
      SYM_STRETCH: return $sformatf("STRETCH %0d cycles", stretch_cycles);
      SYM_ADDR   : return $sformatf("%sADDR %s0x%02h %s %s",
                                    addr10 ? "10b-" : "", addr10 ? "" : "", addr[6:0],
                                    (rw == BUS_READ) ? "R" : "W", ack ? "ACK" : "NACK");
      SYM_DATA   : return $sformatf("DATA 0x%02h %s", data, ack ? "ACK" : "NACK");
      default    : return "?";
    endcase
  endfunction

endclass

//=============================================================================
// Controller transfer request
//=============================================================================
typedef enum bit {XFER_WRITE = 1'b0, XFER_READ = 1'b1} xfer_dir_e;

class i2c_xfer extends uvm_sequence_item;

  rand xfer_dir_e    dir;
  rand bit [9:0]     addr;
  rand bit           addr10;
  rand bit [7:0]     wdata[$];        // bytes to transmit   (XFER_WRITE)
  rand int unsigned  num_rd;          // bytes to receive    (XFER_READ)
  rand bit           rstart_before;   // issue repeated START first
  rand bit           stop_after;      // terminate with STOP
  rand bit           nack_last;       // NACK the last received byte
  rand int unsigned  pre_idle;        // bus-idle cycles before START
  rand int unsigned  inter_byte_gap;  // extra cycles between bytes

  // results
  bit [7:0]          rdata[$];
  bit                addr_acked;
  bit                completed;        // STOP was issued
  int                stretch_cycles_observed;

  constraint c_wdata  { wdata.size() inside {[0:8]}; }
  constraint c_num_rd { num_rd inside {[0:256]}; }
  constraint c_mode {
    dir == XFER_WRITE -> num_rd == 0;
    dir == XFER_READ  -> wdata.size() == 0;
  }
  constraint c_addr {
    addr10 -> addr inside {[0:1023]};
    !addr10 -> addr inside {[0:127]};
  }
  constraint c_defaults {
    soft addr10 == 1'b0;
    soft rstart_before == 1'b0;
    soft stop_after == 1'b1;
    soft nack_last == 1'b1;
    soft pre_idle == 0;
    soft inter_byte_gap == 0;
  }

  `uvm_object_utils_begin(i2c_xfer)
    `uvm_field_enum(xfer_dir_e, dir, UVM_ALL_ON)
    `uvm_field_int (addr,            UVM_ALL_ON | UVM_HEX)
    `uvm_field_int (addr10,          UVM_ALL_ON)
    `uvm_field_int (num_rd,          UVM_ALL_ON | UVM_DEC)
    `uvm_field_int (rstart_before,   UVM_ALL_ON)
    `uvm_field_int (stop_after,      UVM_ALL_ON)
    `uvm_field_int (nack_last,       UVM_ALL_ON)
    `uvm_field_int (addr_acked,      UVM_ALL_ON)
    `uvm_field_int (completed,       UVM_ALL_ON)
  `uvm_object_utils_end

  function new(string name = "i2c_xfer");
    super.new(name);
    addr_acked = 1'b0; completed = 1'b0; stretch_cycles_observed = 0;
  endfunction

  function string convert2string();
    string s;
    s = $sformatf("%s addr=%s0x%03h%s", dir.name(), addr10 ? "10b:" : "", addr,
                  addr_acked ? " ACKed" : " NACKed");
    if (dir == XFER_WRITE) begin
      foreach (wdata[i]) s = {s, $sformatf(" W[%0d]=0x%02h", i, wdata[i])};
    end else begin
      s = {s, $sformatf(" rd=%0d", num_rd)};
      foreach (rdata[i]) s = {s, $sformatf(" R[%0d]=0x%02h", i, rdata[i])};
    end
    return s;
  endfunction

endclass

//=============================================================================
// Reactive target command
//=============================================================================
typedef enum bit [1:0] {
  TGT_CMD_LOAD_TX   = 2'd0,   // push bytes into the target's read queue
  TGT_CMD_SET_POLICY= 2'd1,   // change ACK/NACK policy
  TGT_CMD_SET_STRETCH = 2'd2, // clock stretching on/off + cycles
  TGT_CMD_CLEAR     = 2'd3    // drop queues and counters
} tgt_cmd_e;

class i2c_tgt_cmd extends uvm_sequence_item;
  rand tgt_cmd_e     cmd;
  rand bit [7:0]     tx_data[$];
  rand bit           ack_addr;
  rand bit           ack_data;
  rand bit           stretch_en;
  rand int unsigned  stretch_cycles;
  rand bit [6:0]     addr0;
  rand bit [6:0]     mask0;

  constraint c_tx { tx_data.size() inside {[0:32]}; }
  constraint c_d  { soft ack_addr == 1'b1; soft ack_data == 1'b1;
                    soft stretch_en == 1'b0; soft stretch_cycles == 8; }

  `uvm_object_utils_begin(i2c_tgt_cmd)
    `uvm_field_enum(tgt_cmd_e, cmd, UVM_ALL_ON)
    `uvm_field_int (ack_addr,       UVM_ALL_ON)
    `uvm_field_int (ack_data,       UVM_ALL_ON)
    `uvm_field_int (stretch_en,     UVM_ALL_ON)
    `uvm_field_int (stretch_cycles, UVM_ALL_ON | UVM_DEC)
    `uvm_field_int (addr0,          UVM_ALL_ON | UVM_HEX)
    `uvm_field_int (mask0,          UVM_ALL_ON | UVM_HEX)
  `uvm_object_utils_end

  function new(string name = "i2c_tgt_cmd");
    super.new(name);
  endfunction

endclass

`endif // I2C_ITEM_SVH
