//-----------------------------------------------------------------------------
// i2c_apb_bind.sv -- binds i2c_apb_sva into the DUT without modifying it.
//-----------------------------------------------------------------------------
`timescale 1ns/1ps

bind i2c_apb_top i2c_apb_sva u_i2c_apb_sva (
  .pclk    (pclk_i),
  .presetn (presetn_i),
  .psel    (psel_i),
  .penable (penable_i),
  .pwrite  (pwrite_i),
  .paddr   (paddr_i),
  .pwdata  (pwdata_i),
  .pstrb   (pstrb_i),
  .prdata  (prdata_o),
  .pready  (pready_o),
  .pslverr (pslverr_o)
);
