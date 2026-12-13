`timescale 1ns/1ps
module tb_guide_check;

  reg pclk = 1'b0, presetn = 1'b0;
  reg psel = 1'b0, penable = 1'b0, pwrite = 1'b0;
  reg [11:0] paddr = 12'd0;
  reg [31:0] pwdata = 32'd0;
  reg [3:0]  pstrb = 4'd0;
  reg [2:0]  pprot = 3'd0;
  wire [31:0] prdata;
  wire pready, pslverr;
  wire scl_o, sda_o;
  wire [14:0] intr_o;
  wire intr_combined_o, dma_tx_req_o, dma_rx_req_o;

  integer errors = 0;
  integer checks = 0;

  i2c_apb_top dut (
    .pclk_i(pclk), .presetn_i(presetn),
    .psel_i(psel), .penable_i(penable), .pwrite_i(pwrite),
    .paddr_i(paddr), .pwdata_i(pwdata), .pstrb_i(pstrb), .pprot_i(pprot),
    .prdata_o(prdata), .pready_o(pready), .pslverr_o(pslverr),
    .scl_i(1'b1), .sda_i(1'b1), .scl_o(scl_o), .sda_o(sda_o),
    .intr_o(intr_o), .intr_combined_o(intr_combined_o),
    .dma_tx_req_o(dma_tx_req_o), .dma_rx_req_o(dma_rx_req_o)
  );

  always #5 pclk = ~pclk;

  always @(posedge pclk) begin
    if (pready !== 1'b1) begin
      $display("FAIL [PRE-1] PREADY not high at %0t", $time); errors = errors + 1;
    end
  end

  task apb_wr(input [11:0] a, input [31:0] d, input [3:0] s, output e);
    begin
      @(negedge pclk);
      psel = 1'b1; penable = 1'b0; pwrite = 1'b1;
      paddr = a; pwdata = d; pstrb = s;
      @(negedge pclk);
      penable = 1'b1;
      @(negedge pclk);
      e = pslverr;
      psel = 1'b0; penable = 1'b0; pwrite = 1'b0; pstrb = 4'd0;
      @(negedge pclk);
    end
  endtask

  task apb_rd(input [11:0] a, output [31:0] d, output e);
    begin
      @(negedge pclk);
      psel = 1'b1; penable = 1'b0; pwrite = 1'b0; paddr = a; pstrb = 4'd0;
      @(negedge pclk);
      penable = 1'b1;
      @(negedge pclk);
      d = prdata; e = pslverr;
      psel = 1'b0; penable = 1'b0;
      @(negedge pclk);
    end
  endtask

  task chk(input [31:0] got, input [31:0] exp, input [8*48:1] name);
    begin
      checks = checks + 1;
      if (got !== exp) begin
        $display("FAIL %0s: got 0x%08h expected 0x%08h", name, got, exp);
        errors = errors + 1;
      end else
        $display("pass %0s = 0x%08h", name, got);
    end
  endtask

  reg [31:0] d;
  reg e;
  reg [31:0] lvl_before;

  initial begin
    $display("=== guide claims vs supplied RTL (Icarus Verilog) ===");
    repeat (4) @(negedge pclk);
    presetn = 1'b1;
    repeat (2) @(negedge pclk);

    $display("\n-- reset values (guide section 6) --");
    apb_rd(12'h000, d, e); chk(d, 32'h0000_0000, "INTR_STATE reset");
    apb_rd(12'h004, d, e); chk(d, 32'h0000_0000, "INTR_ENABLE reset");
    apb_rd(12'h010, d, e); chk(d, 32'h0000_0000, "CTRL reset");
    apb_rd(12'h014, d, e); chk(d, 32'h0000_033C, "STATUS reset");
    apb_rd(12'h038, d, e); chk(d, 32'hFFFF_FFFF, "VAL reset");
    apb_rd(12'h08C, d, e); chk(d, 32'h4932_4301, "IP_VERSION");
    apb_rd(12'h02C, d, e); chk(d, 32'h0000_0000, "HOST_FIFO_STATUS reset");
    apb_rd(12'h030, d, e); chk(d, 32'h0000_0000, "TARGET_FIFO_STATUS reset");

    $display("\n-- O1: PSTRB clears unstrobed lanes (guide section 13) --");
    apb_wr(12'h03C, 32'h000C_000C, 4'hF, e);
    apb_rd(12'h03C, d, e); chk(d, 32'h000C_000C, "TIMING0 full-strobe write");
    apb_wr(12'h03C, 32'h000C_000C, 4'b0001, e);
    apb_rd(12'h03C, d, e); chk(d, 32'h0000_000C, "TIMING0 PSTRB=0001 (unstrobed cleared)");
    apb_wr(12'h03C, 32'hFFFF_FFFF, 4'b0000, e);
    apb_rd(12'h03C, d, e); chk(d, 32'h0000_0000, "TIMING0 PSTRB=0000 clears register");

    $display("\n-- O1b: zero-strobe FDATA still pushes --");
    apb_rd(12'h02C, d, e); lvl_before = d;
    apb_wr(12'h01C, 32'hFFFF_FFFF, 4'b0000, e);
    repeat (2) @(negedge pclk);
    apb_rd(12'h02C, d, e);
    checks = checks + 1;
    if (d[11:0] !== (lvl_before[11:0] + 12'd1)) begin
      $display("FAIL zero-strobe FDATA push: FMT level %0d -> %0d", lvl_before[11:0], d[11:0]);
      errors = errors + 1;
    end else
      $display("pass zero-strobe FDATA push: FMT level %0d -> %0d", lvl_before[11:0], d[11:0]);

    $display("\n-- O2: PADDR[11:8]!=0 -> PSLVERR but access still happens --");
    apb_wr(12'h03C, 32'h0000_0000, 4'hF, e);
    apb_wr(12'h13C, 32'hDEAD_BEEF, 4'hF, e);
    checks = checks + 1;
    if (e !== 1'b1) begin $display("FAIL high-addr write: PSLVERR not raised"); errors = errors + 1; end
    else $display("pass high-addr write: PSLVERR = 1");
    apb_rd(12'h03C, d, e);
    chk(d, 32'h1EAD_1EEF, "TIMING0 changed despite the error (O2)");
    apb_rd(12'h13C, d, e);
    chk(d, 32'h1EAD_1EEF, "high-addr read returns the aliased register");

    $display("\n-- decode: PADDR[1:0] ignored (guide section 13) --");
    apb_rd(12'h08D, d, e); chk(d, 32'h4932_4301, "IP_VERSION via 0x8D");
    apb_rd(12'h08F, d, e); chk(d, 32'h4932_4301, "IP_VERSION via 0x8F");
    apb_rd(12'h08C, d, e);
    checks = checks + 1;
    if (e === 1'b1) begin $display("FAIL aliased read raised PSLVERR"); errors = errors + 1; end
    else $display("pass aliased read: no PSLVERR");

    $display("\n-- unmapped offset 0x90 --");
    apb_rd(12'h090, d, e);
    chk(d, 32'h0000_0000, "unmapped read data");
    checks = checks + 1;
    if (e !== 1'b1) begin $display("FAIL unmapped read: no PSLVERR"); errors = errors + 1; end
    else $display("pass unmapped read: PSLVERR = 1");

    $display("\n-- WO read 0 / RO write ignored --");
    apb_rd(12'h01C, d, e); chk(d, 32'h0000_0000, "FDATA (WO) read");
    apb_rd(12'h05C, d, e); chk(d, 32'h0000_0000, "TXDATA (WO) read");
    apb_rd(12'h00C, d, e); chk(d, 32'h0000_0000, "ALERT_TEST (WO stub) read");
    apb_wr(12'h08C, 32'hFFFF_FFFF, 4'hF, e);
    apb_rd(12'h08C, d, e); chk(d, 32'h4932_4301, "RO write ignored (IP_VERSION intact)");

    $display("\n-- intr_o = INTR_STATE & INTR_ENABLE --");
    apb_wr(12'h004, 32'h0000_0002, 4'hF, e);
    repeat (2) @(negedge pclk);
    checks = checks + 1;
    if (intr_o !== 15'd0) begin
      $display("FAIL intr_o = 0x%04h with enable=bit1 and no active source", intr_o);
      errors = errors + 1;
    end else $display("pass intr_o quiet with only bit 1 enabled");
    apb_rd(12'h004, d, e); chk(d & 32'h7FFF, 32'h0000_0002, "INTR_ENABLE readback");

    $display("\n===============================");
    $display("checks = %0d, errors = %0d", checks, errors);
    if (errors == 0) $display("*** ALL GUIDE CLAIMS CONFIRMED ***");
    else             $display("*** %0d MISMATCH(ES) ***", errors);
    $display("===============================");
    $finish;
  end

endmodule
