//-----------------------------------------------------------------------------
// tb_loopback.v -- end-to-end loopback check of the supplied RTL.
// Proves the ACQ/FMT/RX encodings that scoreboard stage 2/3 must predict.
//-----------------------------------------------------------------------------
`timescale 1ns/1ps
module tb_loopback;

  reg pclk = 0, presetn = 0;
  reg psel = 0, penable = 0, pwrite = 0;
  reg [11:0] paddr = 0;
  reg [31:0] pwdata = 0;
  reg [3:0]  pstrb = 0;
  wire [31:0] prdata;
  wire pready, pslverr;
  wire scl_o, sda_o, scl_w, sda_w;
  wire [14:0] intr_o;
  wire intr_c, dma_tx, dma_rx;

  integer errors = 0, checks = 0;

  // open-drain bus with pull-ups (integration pad model)
  assign scl_w = scl_o ? 1'bz : 1'b0;
  assign sda_w = sda_o ? 1'bz : 1'b0;
  pullup (scl_w);
  pullup (sda_w);

  i2c_apb_top dut (
    .pclk_i(pclk), .presetn_i(presetn),
    .psel_i(psel), .penable_i(penable), .pwrite_i(pwrite),
    .paddr_i(paddr), .pwdata_i(pwdata), .pstrb_i(pstrb), .pprot_i(3'd0),
    .prdata_o(prdata), .pready_o(pready), .pslverr_o(pslverr),
    .scl_i(scl_w), .sda_i(sda_w), .scl_o(scl_o), .sda_o(sda_o),
    .intr_o(intr_o), .intr_combined_o(intr_c),
    .dma_tx_req_o(dma_tx), .dma_rx_req_o(dma_rx)
  );

  always #5 pclk = ~pclk;

  task apb_wr(input [11:0] a, input [31:0] d, input [3:0] s, output e);
    begin
      @(negedge pclk); psel=1; penable=0; pwrite=1; paddr=a; pwdata=d; pstrb=s;
      @(negedge pclk); penable=1;
      @(negedge pclk); e = pslverr;
      psel=0; penable=0; pwrite=0; pstrb=0;
      @(negedge pclk);
    end
  endtask

  task apb_rd(input [11:0] a, output [31:0] d, output e);
    begin
      @(negedge pclk); psel=1; penable=0; pwrite=0; paddr=a; pstrb=0;
      @(negedge pclk); penable=1;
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
  integer i;

  initial begin
    $display("=== end-to-end loopback (Icarus Verilog) ===");
    repeat (4) @(negedge pclk);
    presetn = 1; repeat (2) @(negedge pclk);

    // O6: RDATA/ACQDATA read X before the first push
    apb_rd(12'h018, d, e);
    checks = checks + 1;
    if (^d === 1'bx) $display("pass O6: RDATA reads X before first push (0x%08h)", d);
    else begin $display("FAIL O6: RDATA = 0x%08h, expected X", d); errors = errors + 1; end

    // configuration: timings, target address, both engines + loopback
    apb_wr(12'h03C, {3'd0, 13'd20, 3'd0, 13'd20}, 4'hF, e);   // TLOW=20 THIGH=20
    apb_wr(12'h040, {7'd0, 9'd1, 6'd0, 10'd1}, 4'hF, e);      // T_F=1 T_R=1
    apb_wr(12'h044, {3'd0,13'd10,3'd0,13'd10}, 4'hF, e);      // THD_STA=10 TSU_STA=10
    apb_wr(12'h048, {3'd0,13'd10,7'd0,9'd10}, 4'hF, e);       // THD_DAT=10 TSU_DAT=10
    apb_wr(12'h04C, {3'd0,13'd10,3'd0,13'd10}, 4'hF, e);      // T_BUF=10 TSU_STO=10
    apb_wr(12'h054, {4'd0, 7'd0, 7'd0, 7'h7F, 7'h55}, 4'hF, e);  // MASK1,ADDR1,MASK0,ADDR0
    apb_wr(12'h010, 32'h0000_0007, 4'hF, e);                  // host+target+llpbk
    apb_rd(12'h010, d, e); chk(d, 32'h0000_0007, "CTRL readback");

    //---------------------------------------------- write 2 bytes to 0x55
    $display("\n-- controller write: START 0xAA, data 0x11, 0x22 + STOP --");
    apb_wr(12'h01C, {1'b0, 1'b0, 1'b0, 1'b0, 1'b1, 8'hAA}, 4'hF, e); // {NAKOK,RCONT,READB,STOP,START,FBYTE}
    apb_wr(12'h01C, {1'b0, 1'b0, 1'b0, 1'b0, 1'b0, 8'h11}, 4'hF, e); // data, no STOP
    apb_wr(12'h01C, {1'b0, 1'b0, 1'b0, 1'b1, 1'b0, 8'h22}, 4'hF, e); // data + STOP
    repeat (1500) @(negedge pclk);

    apb_rd(12'h02C, d, e); chk(d[11:0], 12'd0, "FMT drained");
    apb_rd(12'h030, d, e);
    checks = checks + 1;
    if (d[27:16] !== 12'd4) begin
      $display("FAIL ACQ level = %0d, expected 4 (START,0x11,0x22,STOP)", d[27:16]);
      errors = errors + 1;
    end else $display("pass ACQ level = 4");

    apb_rd(12'h058, d, e); chk(d[10:0], {3'd1, 8'hAA}, "ACQ[0] = {START,0xAA}");
    apb_rd(12'h058, d, e); chk(d[10:0], {3'd0, 8'h11}, "ACQ[1] = {NONE,0x11}");
    apb_rd(12'h058, d, e); chk(d[10:0], {3'd0, 8'h22}, "ACQ[2] = {NONE,0x22}");
    apb_rd(12'h058, d, e); chk(d[10:0], {3'd2, 8'h00}, "ACQ[3] = {STOP,0}");
    apb_rd(12'h058, d, e);
    checks = checks + 1;
    if (^d[10:0] === 1'bx) $display("pass ACQ empty read returns X (uninitialised memory)");
    else $display("note: ACQ empty read = 0x%03h (not X)", d[10:0]);

    apb_rd(12'h014, d, e);
    checks = checks + 1;
    if (d[3] !== 1'b1) begin $display("FAIL STATUS.HOSTIDLE = 0 after transfer"); errors = errors + 1; end
    else $display("pass STATUS.HOSTIDLE = 1 after transfer");
    checks = checks + 1;
    if (d[9] !== 1'b1) begin $display("FAIL STATUS.ACQEMPTY after drain"); errors = errors + 1; end
    else $display("pass STATUS.ACQEMPTY = 1 after drain");

    //----------------------------------------------- read 2 bytes from 0x55
    $display("\n-- controller read: START 0xAB, 2 bytes --");
    apb_wr(12'h05C, 32'h0000_00C4, 4'hF, e);   // TXDATA 0xC4
    apb_wr(12'h05C, 32'h0000_00C5, 4'hF, e);   // TXDATA 0xC5
    apb_wr(12'h01C, {1'b0, 1'b0, 1'b0, 1'b0, 1'b1, 8'hAB}, 4'hF, e); // START+addr(READB=0)
    apb_wr(12'h01C, {1'b0, 1'b0, 1'b1, 1'b1, 1'b0, 8'd2},  4'hF, e); // READB+STOP, 2 bytes
    repeat (2000) @(negedge pclk);

    apb_rd(12'h058, d, e); chk(d[10:0], {3'd1, 8'hAB}, "ACQ[0] = {START,0xAB}");
    apb_rd(12'h058, d, e); chk(d[10:0], {3'd2, 8'h00}, "ACQ[1] = {STOP,0}");
    apb_rd(12'h018, d, e); chk(d[7:0], 8'hC4, "RDATA[0] = 0xC4");
    apb_rd(12'h018, d, e); chk(d[7:0], 8'hC5, "RDATA[1] = 0xC5");

    apb_rd(12'h078, d, e); chk(d, 32'h0, "CONTROLLER_EVENTS clean");
    apb_rd(12'h07C, d, e); chk(d, 32'h0, "TARGET_EVENTS clean (no unexp_stop)");
    apb_rd(12'h068, d, e); chk(d[7:0], 8'd0, "TARGET_NACK_COUNT = 0");
    apb_rd(12'h014, d, e);
    checks = checks + 1;
    if (d[3] !== 1'b1 || d[4] !== 1'b1) begin
      $display("FAIL STATUS host/target idle = %b%b", d[3], d[4]); errors = errors + 1;
    end else $display("pass both engines idle after read");

    $display("\n===============================");
    $display("checks = %0d, errors = %0d", checks, errors);
    if (errors == 0) $display("*** LOOPBACK MODEL CONFIRMED ***");
    else             $display("*** %0d MISMATCH(ES) ***", errors);
    $display("===============================");
    $finish;
  end

  // watchdog
  initial begin
    #500000;
    $display("FAIL watchdog: simulation did not finish");
    $finish;
  end
endmodule
