//-----------------------------------------------------------------------------
// apb_if.sv -- AMBA APB4 interface for i2c_apb_top
//
// Signal names deliberately mirror the RTL port names (pclk_i, psel_i, ...)
// so the top level is a plain port map.  See docs/02_verification_plan.md.
//
// Clocking strategy
//   master_cb : driven by apb_driver  (#1step in/out -> race free)
//   mon_cb    : sampled by apb_monitor (input only, #1step)
// The DUT samples its inputs on posedge pclk; every driver value is applied
// with a #1step output skew, so no driver races the DUT flop.
//-----------------------------------------------------------------------------
`timescale 1ns/1ps

interface apb_if (input logic pclk, input logic presetn);

  logic        psel;
  logic        penable;
  logic        pwrite;
  logic [11:0] paddr;
  logic [31:0] pwdata;
  logic [3:0]  pstrb;
  logic [2:0]  pprot;
  logic [31:0] prdata;
  logic        pready;
  logic        pslverr;

  //--------------------------------------------------------------- master side
  clocking master_cb @(posedge pclk);
    default input #1step output #1step;
    output psel, penable, pwrite, paddr, pwdata, pstrb, pprot;
    input  prdata, pready, pslverr;
  endclocking

  //-------------------------------------------------------------- monitor side
  clocking mon_cb @(posedge pclk);
    default input #1step;
    input psel, penable, pwrite, paddr, pwdata, pstrb, pprot, prdata, pready, pslverr;
  endclocking

  modport MASTER  (clocking master_cb, input pclk, presetn);
  modport MONITOR (clocking mon_cb,    input pclk, presetn);
  modport SLAVE   (input psel, penable, pwrite, paddr, pwdata, pstrb, pprot,
                   output prdata, pready, pslverr);

  //------------------------------------------------------------ idle defaults
  // Keeps the bus legal while the driver is not started: no PSEL, no PENABLE.
  initial begin
    psel    = 1'b0;
    penable = 1'b0;
    pwrite  = 1'b0;
    paddr   = 12'd0;
    pwdata  = 32'd0;
    pstrb   = 4'd0;
    pprot   = 3'd0;
  end

  //------------------------------------------------------- interface assertions
  // APB4 protocol checks that are properties of the *interface*, not the DUT.
  property p_penable_requires_psel;
    @(posedge pclk) disable iff (!presetn) penable |-> psel;
  endproperty

  property p_setup_then_access;
    @(posedge pclk) disable iff (!presetn)
      (psel && !penable) |=> (psel && penable);
  endproperty

  property p_ctl_stable_in_access;
    @(posedge pclk) disable iff (!presetn)
      (psel && penable && !pready) |=> (psel && penable && $stable(paddr) &&
                                        $stable(pwrite) && $stable(pwdata) &&
                                        $stable(pstrb));
  endproperty

  property p_no_psel_during_reset;
    @(posedge pclk) !presetn |-> (!psel && !penable);
  endproperty

  // PSTRB must be zero for reads (APB4: PSTRB is write-only)
  property p_pstrb_zero_on_read;
    @(posedge pclk) disable iff (!presetn) (psel && pwrite === 1'b0) |-> (pstrb == 4'd0);
  endproperty

  A_PENABLE_IMPLIES_PSEL : assert property (p_penable_requires_psel)
    else $error("APB_IF: PENABLE asserted without PSEL");
  A_SETUP_THEN_ACCESS    : assert property (p_setup_then_access)
    else $error("APB_IF: PSEL dropped before access phase");
  A_CTL_STABLE_IN_ACCESS : assert property (p_ctl_stable_in_access)
    else $error("APB_IF: APB control changed during wait states");
  A_NO_PSEL_IN_RESET     : assert property (p_no_psel_during_reset)
    else $error("APB_IF: PSEL active while presetn low");
  A_PSTRB_ZERO_ON_READ   : assert property (p_pstrb_zero_on_read)
    else $error("APB_IF: non-zero PSTRB during read transfer");

endinterface
