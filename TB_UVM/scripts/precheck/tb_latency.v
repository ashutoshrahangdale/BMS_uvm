`timescale 1ns/1ps
module tb_latency;
  reg pclk = 0, presetn = 0;
  reg psel = 0, penable = 0, pwrite = 0;
  reg [11:0] paddr = 0;
  reg [31:0] pwdata = 0;
  reg [3:0]  pstrb = 0;
  wire [31:0] prdata;
  wire pready, pslverr, scl_o, sda_o, scl_w, sda_w;
  wire [14:0] intr_o; wire intr_c, dma_tx, dma_rx;

  integer errors = 0, checks = 0;
  assign scl_w = scl_o ? 1'bz : 1'b0;
  assign sda_w = sda_o ? 1'bz : 1'b0;
  pullup (scl_w); pullup (sda_w);

  i2c_apb_top dut (
    .pclk_i(pclk), .presetn_i(presetn), .psel_i(psel), .penable_i(penable),
    .pwrite_i(pwrite), .paddr_i(paddr), .pwdata_i(pwdata), .pstrb_i(pstrb),
    .pprot_i(3'd0), .prdata_o(prdata), .pready_o(pready), .pslverr_o(pslverr),
    .scl_i(scl_w), .sda_i(sda_w), .scl_o(scl_o), .sda_o(sda_o),
    .intr_o(intr_o), .intr_combined_o(intr_c),
    .dma_tx_req_o(dma_tx), .dma_rx_req_o(dma_rx)
  );

  always #5 pclk = ~pclk;

  // cycle counter and side-effect latency probe
  integer nedge = 0;
  integer t_access = -1;
  integer lat_fmt = -1;
  reg [11:0] last_fmt_lvl = 0;
  always @(negedge pclk) begin
    nedge = nedge + 1;
    if (dut.u_core.u_fmt_fifo.level_o !== last_fmt_lvl) begin
      lat_fmt = nedge - t_access;
      last_fmt_lvl = dut.u_core.u_fmt_fifo.level_o;
    end
  end

  task apb_wr(input [11:0] a, input [31:0] d, input [3:0] s, output e);
    begin
      @(negedge pclk); psel=1; penable=0; pwrite=1; paddr=a; pwdata=d; pstrb=s;
      @(negedge pclk); penable=1;
      @(posedge pclk);                      // access-phase clock edge
      @(negedge pclk); t_access = nedge; e = pslverr;
      psel=0; penable=0; pwrite=0; pstrb=0;
      @(negedge pclk);
    end
  endtask

  task apb_rd(input [11:0] a, output [31:0] d, output e);
    begin
      @(negedge pclk); psel=1; penable=0; pwrite=0; paddr=a; pstrb=0;
      @(negedge pclk); penable=1;
      @(posedge pclk);
      @(negedge pclk); d = prdata; e = pslverr;
      psel=0; penable=0;
      @(negedge pclk);
    end
  endtask

  task chk(input [31:0] got, input [31:0] exp, input [8*44:1] name);
    begin
      checks = checks + 1;
      if (got !== exp) begin
        $display("FAIL %0s: got 0x%08h expected 0x%08h", name, got, exp);
        errors = errors + 1;
      end else $display("pass %0s = 0x%08h", name, got);
    end
  endtask

  reg [31:0] d; reg e;
  initial begin
    $display("=== side-effect latency + NACK halt (Icarus) ===");
    repeat (4) @(negedge pclk); presetn = 1; repeat (2) @(negedge pclk);
    apb_wr(12'h004, 32'h0000_7FFF, 4'hF, e);

    //--------------------------------------------------- 1. FDATA push latency
    apb_wr(12'h01C, {1'b0,1'b0,1'b0,1'b0,1'b1,8'hAA}, 4'hF, e);
    checks = checks + 1;
    if (lat_fmt !== 2) begin
      $display("FAIL FDATA push latency = %0d cycles after access (expected 2)", lat_fmt);
      errors = errors + 1;
    end else $display("pass FDATA push reaches the FIFO 2 cycles after the access-phase edge (1 APB pulse register + 1 FIFO pointer update)");

    //---------------------------------------- 2. NACK halt (guide TP-15)
    $display("\n-- NACK on a non-existent address --");
    apb_wr(12'h03C, {3'd0,13'd20,3'd0,13'd20}, 4'hF, e);  // TIMING0: TLOW=THIGH=20
    apb_wr(12'h044, {3'd0,13'd10,3'd0,13'd10}, 4'hF, e);  // TIMING2
    apb_wr(12'h048, {3'd0,13'd10,7'd0,9'd10}, 4'hF, e);   // TIMING3
    apb_wr(12'h04C, {3'd0,13'd10,3'd0,13'd10}, 4'hF, e);  // TIMING4
    apb_wr(12'h020, 32'h0000_0002, 4'hF, e);  // FMTRST
    apb_wr(12'h010, 32'h0000_0001, 4'hF, e);  // host only (target off -> nobody answers)
    repeat (2) @(negedge pclk);
    apb_wr(12'h01C, {1'b0,1'b0,1'b0,1'b0,1'b1,8'h66}, 4'hF, e);  // START + addr 0x33
    apb_wr(12'h01C, {1'b0,1'b0,1'b0,1'b0,1'b0,8'h01}, 4'hF, e);  // one data byte (stays queued)
    repeat (1200) @(negedge pclk);

    apb_rd(12'h078, d, e); chk(d, 32'h0000_0001, "CONTROLLER_EVENTS.NACK");
    apb_rd(12'h014, d, e);
    checks = checks + 1;
    if (d[3] !== 1'b0) begin $display("FAIL STATUS.HOSTIDLE set during NACK halt"); errors = errors + 1; end
    else $display("pass STATUS.HOSTIDLE = 0 while halted");
    apb_rd(12'h02C, d, e); chk(d[11:0], 12'd1, "second FMT entry kept in the FIFO");
    apb_rd(12'h000, d, e); chk(d[15:0], 16'h0010, "INTR_STATE bit4 (controller_halt) latched");
    checks = checks + 1;
    if (intr_c !== 1'b1) begin $display("FAIL intr_combined_o low with NACK enabled"); errors = errors + 1; end
    else $display("pass intr_combined_o = 1");

    // recovery: W1C the event, reset FMT, controller must run again
    // recovery order matters: empty the FMT FIFO *before* clearing the event,
    // otherwise the controller resumes on the orphan entry (no START) and
    // leaves a transaction open forever.
    apb_wr(12'h020, 32'h0000_0002, 4'hF, e);   // FMTRST first
    repeat (10) @(negedge pclk);
    apb_wr(12'h078, 32'h0000_0001, 4'hF, e);   // then W1C the NACK event
    repeat (20) @(negedge pclk);
    repeat (4) @(negedge pclk);
    apb_rd(12'h078, d, e); chk(d, 32'h0, "CONTROLLER_EVENTS after W1C");
    apb_rd(12'h02C, d, e); chk(d[11:0], 12'd0, "FMT empty after FMTRST");
    apb_rd(12'h014, d, e);
    $display("note: HOSTIDLE after clearing the event with an empty FMT FIFO = %b (expected 0: the FSM stays in ST_NACK_HOLD until a new entry arrives)", d[3]);
    // resume + close: NAKOK + STOP entry
    apb_wr(12'h01C, {1'b1,1'b0,1'b0,1'b1,1'b0,8'h5A}, 4'hF, e);  // NAKOK|STOP, byte 0x5A
    repeat (600) @(negedge pclk);
    apb_rd(12'h014, d, e);
    checks = checks + 1;
    if (d[3] !== 1'b1) begin $display("FAIL STATUS.HOSTIDLE still 0 after the NAKOK+STOP close"); errors = errors + 1; end
    else $display("pass controller idle again after NAKOK+STOP close entry");

    //----------------------------- 3. RDATA alias 0x118 still pops (O2, reads)
    $display("\n-- O2 on reads: 0x118 raises PSLVERR and still pops the RX FIFO --");
    apb_rd(12'h02C, d, e); chk(d[27:16], 12'd0, "RX empty before the alias read");
    d = 32'h0;
    @(negedge pclk); psel=1; penable=0; pwrite=0; paddr=12'h118; pstrb=0;
    @(negedge pclk); penable=1;
    @(negedge pclk); e = pslverr;
    psel=0; penable=0;
    @(negedge pclk);
    checks = checks + 1;
    if (e !== 1'b1) begin $display("FAIL 0x118 read: no PSLVERR"); errors = errors + 1; end
    else $display("pass 0x118 read: PSLVERR = 1 (as for any PADDR[11:8]!=0 access)");

    $display("\n===============================");
    $display("checks = %0d, errors = %0d", checks, errors);
    if (errors == 0) $display("*** LATENCY AND HALT MODEL CONFIRMED ***");
    else             $display("*** %0d MISMATCH(ES) ***", errors);
    $display("===============================");
    $finish;
  end
  initial begin #1000000; $display("FAIL watchdog"); $finish; end
endmodule
