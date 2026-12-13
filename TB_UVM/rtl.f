//-----------------------------------------------------------------------------
// rtl.f -- DUT file list (Verilog-2001).  Compile order is dependency order.
//   ALL paths are relative to TB_UVM/ (the Makefile runs from there).
//   i2c_core.v.orig is deliberately NOT listed (backup copy, see analysis 13.3)
//-----------------------------------------------------------------------------
rtl/i2c_fifo.v
rtl/i2c_input_filter.v
rtl/i2c_bus_monitor.v
rtl/i2c_bus_recovery.v
rtl/i2c_controller_fsm.v
rtl/i2c_target_fsm.v
rtl/i2c_core.v
rtl/i2c_reg_top.v
rtl/i2c_apb_top.v
