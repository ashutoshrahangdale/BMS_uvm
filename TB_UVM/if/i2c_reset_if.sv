//-----------------------------------------------------------------------------
// i2c_reset_if.sv -- reset control for the whole testbench.
//
// The RTL reset is asynchronous-assert / asynchronous-release (no internal
// reset synchroniser), so the TB must be able to drive it:
//   * synchronously   (reset_seq)          -> legal reset, used by most tests
//   * asynchronously  (assert_async/...)   -> reset-during-transfer tests
//-----------------------------------------------------------------------------
`timescale 1ns/1ps

interface i2c_reset_if (input logic clk);

  logic presetn = 1'b0;      // asserted from time 0; released by the base test

  clocking drv_cb @(posedge clk);
    default input #1step output #1step;
    output presetn;
  endclocking

  clocking mon_cb @(posedge clk);
    default input #1step;
    input presetn;
  endclocking

  //------------------------------- synchronous reset: n cycles low, then high
  task automatic apply_reset(int unsigned low_cycles = 4);
    drv_cb.presetn <= 1'b0;
    repeat (low_cycles) @(drv_cb);
    drv_cb.presetn <= 1'b1;
    @(drv_cb);
  endtask

  //----------------- asynchronous assert (mid-cycle), synchronous release
  task automatic assert_async();
    presetn = 1'b0;                  // blocking, off a clock edge
  endtask

  task automatic release_sync();
    @(drv_cb);
    drv_cb.presetn <= 1'b1;
    @(drv_cb);
  endtask

endinterface
