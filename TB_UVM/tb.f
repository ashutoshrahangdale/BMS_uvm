//-----------------------------------------------------------------------------
// tb.f -- testbench file list.  ORDER MATTERS:
//   1. interfaces  (compiled into $unit, needed by every class)
//   2. SVA + bind  (bind target module must already be compiled)
//   3. package     (all UVM classes)
//   4. top module
// UVM itself is supplied by the simulator (-uvm / -ntb_opts uvm-1.2 / mtiUvm).
//-----------------------------------------------------------------------------
+incdir+if
+incdir+env
+incdir+seq
+incdir+test
+incdir+sva
+incdir+pkg

// 1. interfaces
if/i2c_reset_if.sv
if/apb_if.sv
if/i2c_if.sv
if/i2c_ctrl_if.sv
if/i2c_probe_if.sv

// 2. assertions
sva/i2c_apb_sva.sv
sva/i2c_apb_bind.sv
sva/i2c_bus_sva.sv
sva/i2c_bus_bind.sv
sva/i2c_state_sva.sv
sva/i2c_state_bind.sv

// 3. UVM package
pkg/i2c_uvm_pkg.sv

// 4. top
top/i2c_tb_top.sv
