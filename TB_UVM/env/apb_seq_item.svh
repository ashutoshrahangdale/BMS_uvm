//-----------------------------------------------------------------------------
// apb_seq_item.svh -- one APB4 transfer (setup + access), request + response.
//-----------------------------------------------------------------------------
`ifndef APB_SEQ_ITEM_SVH
`define APB_SEQ_ITEM_SVH

class apb_seq_item extends uvm_sequence_item;

  typedef enum bit {APB_READ = 1'b0, APB_WRITE = 1'b1} dir_e;

  //--------------------------------------------------------------- request
  rand dir_e        dir;
  rand bit [11:0]   addr;
  rand bit [31:0]   data;      // PWDATA (write) / compare value (read, optional)
  rand bit [3:0]    strb;
  rand bit [2:0]    prot;
  rand int unsigned pre_idle;  // idle cycles inserted before the setup phase

  //-------------------------------------------------------------- response
  bit [31:0]   rdata;
  bit          slverr;
  int unsigned access_delay;   // extra access cycles beyond the 1 mandatory one

  //------------------------------------------------------ derived attributes
  bit misaligned;              // PADDR[1:0] != 0
  bit high_addr;               // PADDR[11:8] != 0  -> PSLVERR but access still happens
  bit unmapped;                // offset outside the 36-register window

  //------------------------------------------------------------------- knobs
  // Non-rand: set by the sequence before randomising the item.
  bit allow_misaligned = 1'b0;
  bit allow_unmapped   = 1'b0;
  bit allow_high       = 1'b0;
  bit zero_strb        = 1'b0;

  `uvm_object_utils_begin(apb_seq_item)
    `uvm_field_enum(dir_e, dir,   UVM_ALL_ON)
    `uvm_field_int (addr,         UVM_ALL_ON | UVM_HEX)
    `uvm_field_int (data,         UVM_ALL_ON | UVM_HEX)
    `uvm_field_int (strb,         UVM_ALL_ON | UVM_BIN)
    `uvm_field_int (prot,         UVM_ALL_ON)
    `uvm_field_int (pre_idle,     UVM_ALL_ON | UVM_DEC)
    `uvm_field_int (rdata,        UVM_ALL_ON | UVM_HEX)
    `uvm_field_int (slverr,       UVM_ALL_ON)
    `uvm_field_int (access_delay, UVM_ALL_ON | UVM_DEC)
  `uvm_object_utils_end

  function new(string name = "apb_seq_item");
    super.new(name);
  endfunction

  //-------------------------------------------------------------------------
  // A 12-bit aligned offset is mapped iff it lies in 0x000..0x08C step 4.
  // (RTL decode: addr = {paddr_i[7:2],2'b00}; every such offset 0x00..0x8C
  //  has a case arm in both the write and the read mux.)
  //-------------------------------------------------------------------------
  static function bit is_mapped(bit [11:0] a);
    return (a[11:8] == 4'h0) && (a[7:0] <= 8'h8C) && (a[1:0] == 2'b00);
  endfunction

  constraint c_align {
    if (!allow_misaligned) addr[1:0] == 2'b00;
  }

  constraint c_window {
    if (!allow_high) addr[11:8] == 4'h0;
  }

  constraint c_map {
    if (!allow_unmapped) addr[7:0] inside {8'h00,8'h04,8'h08,8'h0C,8'h10,8'h14,
                                           8'h18,8'h1C,8'h20,8'h24,8'h28,8'h2C,
                                           8'h30,8'h34,8'h38,8'h3C,8'h40,8'h44,
                                           8'h48,8'h4C,8'h50,8'h54,8'h58,8'h5C,
                                           8'h60,8'h64,8'h68,8'h6C,8'h70,8'h74,
                                           8'h78,8'h7C,8'h80,8'h84,8'h88,8'h8C};
  }

  // APB4: PSTRB is only meaningful for writes.
  constraint c_strb {
    if (dir == APB_READ)  strb == 4'd0;
    if (dir == APB_WRITE) { if (zero_strb) strb == 4'd0; else strb != 4'd0; }
  }

  constraint c_idle {
    soft pre_idle == 0;
    pre_idle dist {0 := 55, [1:5] := 30, [6:20] := 12, [21:60] := 3};
  }

  constraint c_prot { soft prot == 3'b000; }

  function void post_randomize();
    misaligned = (addr[1:0] != 2'b00);
    high_addr  = (addr[11:8] != 4'h0);
    unmapped   = !is_mapped(addr);
  endfunction

  // Expected PSLVERR per RTL: high address bits OR unmapped offset.
  function bit expected_slverr();
    return high_addr || unmapped;
  endfunction

  function string convert2string();
    return $sformatf("%s addr=0x%03h data=0x%08h strb=%b prot=%0d%s%s%s rdata=0x%08h slverr=%0b",
                     dir.name(), addr, data, strb, prot,
                     misaligned ? " MISALIGNED" : "",
                     high_addr  ? " HIGH-ADDR"  : "",
                     unmapped   ? " UNMAPPED"   : "",
                     rdata, slverr);
  endfunction

endclass

`endif // APB_SEQ_ITEM_SVH
