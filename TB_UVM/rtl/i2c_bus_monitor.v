//-----------------------------------------------------------------------------
// i2c_bus_monitor.v
// Multi-controller bus monitor.  Verilog-2001.
//
// Tracks whether the I2C bus is free so the controller FSM knows when it may
// transmit (OpenTitan i2c_bus_monitor equivalent):
//   * START / STOP symbol detection
//   * Bus busy on any observed activity; bus free again after a STOP followed
//     by t_BUF, or after HOST_TIMEOUT_CTRL cycles of bus idle (SCL/SDA high)
//   * When multi-controller monitoring starts with both HOST/TARGET enables
//     low, the monitor begins in the "bus busy" state (proper join protocol)
//   * When disabled (MULTI_CONTROLLER_MONITOR_EN=0) the bus reports free
//     whenever this controller itself is not mid-transaction
//
// Also provides SDA / SCL stuck-low detection status for bus recovery.
//-----------------------------------------------------------------------------
`timescale 1ns/1ps

module i2c_bus_monitor (
  input  wire        clk_i,
  input  wire        rst_ni,

  input  wire        scl_i,              // filtered
  input  wire        sda_i,              // filtered

  input  wire        monitor_enable_i,   // CTRL.MULTI_CONTROLLER_MONITOR_EN
  input  wire        host_or_target_en_i,// CTRL.ENABLEHOST | CTRL.ENABLETARGET
  input  wire [12:0] t_buf_i,
  input  wire [19:0] host_timeout_i,     // idle count to declare bus free

  // stuck-low detection (uses TIMEOUT_CTRL.VAL when enabled)
  input  wire        timeout_enable_i,
  input  wire [29:0] timeout_val_i,

  output reg         bus_free_o,
  output reg         start_det_o,        // pulse
  output reg         stop_det_o,         // pulse
  output reg         sda_stuck_low_o,    // level
  output reg         scl_stuck_low_o     // level
);

  reg scl_q, sda_q;
  always @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      scl_q <= 1'b1;
      sda_q <= 1'b1;
    end else begin
      scl_q <= scl_i;
      sda_q <= sda_i;
    end
  end

  wire start_det = scl_i & scl_q & ~sda_i & sda_q;
  wire stop_det  = scl_i & scl_q & sda_i & ~sda_q;

  reg        mon_en_q;
  reg [20:0] idle_cnt_q;     // counts SCL & SDA both high
  reg [15:0] buf_cnt_q;      // counts t_BUF after STOP
  reg        after_stop_q;
  reg [30:0] sda_low_cnt_q;
  reg [30:0] scl_low_cnt_q;

  always @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      bus_free_o   <= 1'b1;
      start_det_o  <= 1'b0;
      stop_det_o   <= 1'b0;
      mon_en_q     <= 1'b0;
      idle_cnt_q   <= 21'd0;
      buf_cnt_q    <= 16'd0;
      after_stop_q <= 1'b0;
      sda_stuck_low_o <= 1'b0;
      scl_stuck_low_o <= 1'b0;
      sda_low_cnt_q   <= 31'd0;
      scl_low_cnt_q   <= 31'd0;
    end else begin
      start_det_o <= start_det;
      stop_det_o  <= stop_det;
      mon_en_q    <= monitor_enable_i;

      //--- stuck-low detection ------------------------------------------------
      if (sda_i) sda_low_cnt_q <= 31'd0;
      else if (sda_low_cnt_q != 31'h7FFFFFFF) sda_low_cnt_q <= sda_low_cnt_q + 31'd1;
      if (scl_i) scl_low_cnt_q <= 31'd0;
      else if (scl_low_cnt_q != 31'h7FFFFFFF) scl_low_cnt_q <= scl_low_cnt_q + 31'd1;

      sda_stuck_low_o <= timeout_enable_i && (timeout_val_i != 30'd0) &&
                         (sda_low_cnt_q >= {1'b0, timeout_val_i});
      scl_stuck_low_o <= timeout_enable_i && (timeout_val_i != 30'd0) &&
                         (scl_low_cnt_q >= {1'b0, timeout_val_i});

      //--- bus free / busy tracking -------------------------------------------
      if (!monitor_enable_i) begin
        bus_free_o   <= 1'b1;     // monitor off: never block the controller
        idle_cnt_q   <= 21'd0;
        buf_cnt_q    <= 16'd0;
        after_stop_q <= 1'b0;
      end else begin
        // 0->1 transition while host & target disabled: begin in busy state
        if (monitor_enable_i && !mon_en_q) begin
          bus_free_o   <= host_or_target_en_i;  // busy if enabled "first"
          idle_cnt_q   <= 21'd0;
          after_stop_q <= 1'b0;
        end else begin
          if (start_det || !scl_i || !sda_i) begin
            // any activity claims the bus
            bus_free_o   <= 1'b0;
            idle_cnt_q   <= 21'd0;
            if (!stop_det) after_stop_q <= 1'b0;
          end
          if (stop_det) begin
            after_stop_q <= 1'b1;
            buf_cnt_q    <= 16'd0;
          end else if (after_stop_q && scl_i && sda_i) begin
            // free after STOP + t_BUF
            if (buf_cnt_q >= {3'b000, t_buf_i}) begin
              bus_free_o   <= 1'b1;
              after_stop_q <= 1'b0;
            end else buf_cnt_q <= buf_cnt_q + 16'd1;
          end
          // free after a long idle period (requires HOST_TIMEOUT_CTRL != 0)
          if (scl_i && sda_i && !after_stop_q) begin
            if (host_timeout_i != 20'd0) begin
              if (idle_cnt_q >= {1'b0, host_timeout_i}) bus_free_o <= 1'b1;
              else idle_cnt_q <= idle_cnt_q + 21'd1;
            end
          end else if (!scl_i || !sda_i) begin
            idle_cnt_q <= 21'd0;
          end
        end
      end
    end
  end

endmodule
