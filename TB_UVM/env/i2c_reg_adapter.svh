//-----------------------------------------------------------------------------
// i2c_reg_adapter.svh -- APB4 <-> uvm_reg bus adapter, plus the predictor.
//
// Three RTL facts drive the implementation (docs/04_guide_crosscheck.md):
//
//  O1  the register file stores  wdata = PWDATA & wmask(PSTRB), i.e. unstrobed
//      byte lanes are CLEARED, not preserved.  bus2reg() therefore reports the
//      masked value with every byte lane enabled, so the mirror holds exactly
//      what the hardware holds.  Validated by scripts/precheck/tb_guide_check.v
//      (TIMING0 = 0x000C000C written with PSTRB=0001 reads back 0x0000000C).
//
//  O2  PADDR[11:8] != 0 raises PSLVERR *and still performs the access*.  The
//      access is real, so the adapter reports UVM_IS_OK (predicting nothing
//      would desynchronise the mirror) and separately counts the errors for
//      the scoreboard and coverage.  The high-address cases themselves are
//      driven with raw APB sequences, which check PSLVERR directly.
//
//  O7  PRDATA is combinational; nothing here depends on its timing because the
//      monitor samples in the access phase.
//-----------------------------------------------------------------------------
`ifndef I2C_REG_ADAPTER_SVH
`define I2C_REG_ADAPTER_SVH

class i2c_reg_adapter extends uvm_reg_adapter;
  `uvm_object_utils(i2c_reg_adapter)

  //------------------------------------------------------------- statistics
  int unsigned num_writes;
  int unsigned num_reads;
  int unsigned num_slverr;
  int unsigned num_partial_strb;
  bit          last_slverr;

  function new(string name = "i2c_reg_adapter");
    super.new(name);
    supports_byte_enable = 1;   // PSTRB is carried through from rw.byte_en
    provides_responses   = 0;   // the driver sets rsp.slverr on the same item
    num_writes = 0; num_reads = 0; num_slverr = 0; num_partial_strb = 0;
    last_slverr = 1'b0;
  endfunction

  //--------------------------------------------------------------- helpers
  // PSTRB -> 32-bit byte mask, the same masking the RTL applies.
  static function bit [31:0] wmask(bit [3:0] strb);
    return {{8{strb[3]}}, {8{strb[2]}}, {8{strb[1]}}, {8{strb[0]}}};
  endfunction

  //------------------------------------------------------- uvm_reg -> APB
  virtual function uvm_sequence_item reg2bus(const ref uvm_reg_bus_op rw);
    apb_seq_item tr;
    tr = apb_seq_item::type_id::create("reg2bus");
    tr.dir   = (rw.kind == UVM_WRITE) ? apb_seq_item::APB_WRITE
                                      : apb_seq_item::APB_READ;
    tr.addr  = rw.addr[11:0];
    tr.data  = rw.data[31:0];
    tr.prot  = 3'b000;
    tr.pre_idle = 0;
    // byte enables are meaningful for writes only
    tr.strb  = (rw.kind == UVM_WRITE) ? rw.byte_en[3:0] : 4'h0;
    // The RAL decided the address; do not let the item's constraints rewrite
    // it (high addresses and misalignment are legal bus accesses here).
    tr.allow_misaligned = 1'b1;
    tr.allow_unmapped   = 1'b1;
    tr.allow_high       = 1'b1;
    tr.zero_strb        = (tr.strb == 4'h0);
    // post_randomize() is not called for a hand-built item
    tr.misaligned = (tr.addr[1:0] != 2'b00);
    tr.high_addr  = (tr.addr[11:8] != 4'h0);
    tr.unmapped   = !apb_seq_item::is_mapped(tr.addr);
    return tr;
  endfunction

  //------------------------------------------------------- APB -> uvm_reg
  virtual function void bus2reg(uvm_sequence_item bus_item,
                               ref uvm_reg_bus_op rw);
    apb_seq_item tr;
    if (!$cast(tr, bus_item)) begin
      `uvm_fatal("RAL_ADAPTER", "bus2reg got a non-apb_seq_item")
      return;
    end

    rw.kind = (tr.dir == apb_seq_item::APB_WRITE) ? UVM_WRITE : UVM_READ;
    rw.addr = uvm_reg_addr_t'(tr.addr);

    if (rw.kind == UVM_WRITE) begin
      // O1: the hardware keeps PWDATA & wmask.  Report that value and enable
      // every lane so the whole register is predicted with what was stored.
      rw.data    = tr.data & wmask(tr.strb);
      rw.byte_en = '1;
      num_writes++;
      if (tr.strb != 4'hF) begin
        num_partial_strb++;
        `uvm_info("RAL_ADAPTER",
                  $sformatf("partial strobe %b on 0x%03h -> hardware stores 0x%08h",
                            tr.strb, tr.addr, rw.data), UVM_HIGH)
      end
    end else begin
      rw.data    = tr.rdata;
      rw.byte_en = '1;
      num_reads++;
    end

    last_slverr = tr.slverr;
    if (tr.slverr) num_slverr++;

    // O2: PSLVERR does not mean "not executed" -- the access happened.
    rw.status = UVM_IS_OK;
  endfunction

  function void report_stats();
    `uvm_info("RAL_ADAPTER",
              $sformatf("RAL traffic: %0d writes, %0d reads, %0d with PSLVERR, %0d partial-strobe",
                        num_writes, num_reads, num_slverr, num_partial_strb), UVM_LOW)
  endfunction

endclass

//=============================================================================
// i2c_reg_predictor -- uvm_reg_predictor bound to the APB monitor.
//
// auto-prediction is switched OFF in the environment; this predictor is the
// only writer of the mirror, so a mirror mismatch always means "the model and
// the bus disagree", never "two predictors raced".
//=============================================================================
class i2c_reg_predictor extends uvm_reg_predictor #(apb_seq_item);
  `uvm_component_utils(i2c_reg_predictor)

  function new(string name = "i2c_reg_predictor", uvm_component parent = null);
    super.new(name, parent);
  endfunction

  // Called by the environment after both objects exist.
  function void bind_to(i2c_reg_block ral, uvm_reg_adapter adp);
    if (ral == null || ral.default_map == null)
      `uvm_fatal("RAL_PRED", "predictor bound to a block without a default map")
    if (adp == null)
      `uvm_fatal("RAL_PRED", "predictor bound without an adapter")
    this.map     = ral.default_map;
    this.adapter = adp;
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("RAL_PRED",
              "register prediction complete (bus_in = APB monitor analysis port)", UVM_LOW)
  endfunction

endclass

`endif // I2C_REG_ADAPTER_SVH
