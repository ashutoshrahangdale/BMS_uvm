//-----------------------------------------------------------------------------
// i2c_bus_bind.sv -- binds the bus/pad SVA into the DUT (no RTL modification).
//-----------------------------------------------------------------------------
`timescale 1ns/1ps

bind i2c_apb_top i2c_bus_sva u_i2c_bus_sva (
  .pclk    (pclk_i),
  .presetn (presetn_i),
  .scl_i   (scl_i),
  .sda_i   (sda_i),
  .scl_o   (scl_o),
  .sda_o   (sda_o)
);
