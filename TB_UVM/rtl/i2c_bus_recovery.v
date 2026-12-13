//-----------------------------------------------------------------------------
// i2c_bus_recovery.v
// Bus clear / recovery sequencer (NXP I2C-bus specification, section 3.1.16,
// and SMBus bus clear):  when SDA is stuck low, software triggers this block
// to issue up to 9 SCL clock pulses (allowing a stuck target to complete its
// byte and release SDA) followed by a STOP condition.
//
// While active it takes over the SCL/SDA outputs from the FSMs.
//-----------------------------------------------------------------------------
`timescale 1ns/1ps

module i2c_bus_recovery (
  input  wire        clk_i,
  input  wire        rst_ni,

  input  wire        trigger_i,       // 1-cycle pulse from register write
  input  wire        sda_i,           // filtered
  input  wire [12:0] thigh_i,
  input  wire [12:0] tlow_i,
  input  wire [12:0] tsu_sto_i,

  output reg         active_o,        // recovery in progress (takes over pins)
  output reg         scl_o,
  output reg         sda_o,
  output reg         done_o           // 1-cycle pulse at completion
);

  localparam [2:0] R_IDLE   = 3'd0;
  localparam [2:0] R_CLK_L  = 3'd1;
  localparam [2:0] R_CLK_H  = 3'd2;
  localparam [2:0] R_STOP_L = 3'd3;   // SCL low, SDA low
  localparam [2:0] R_STOP_H = 3'd4;   // SCL high, count tSU;STO
  localparam [2:0] R_DONE   = 3'd5;

  reg [2:0]  state_q;
  reg [3:0]  pulse_cnt_q;
  reg [15:0] tcnt_q;

  always @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q     <= R_IDLE;
      pulse_cnt_q <= 4'd0;
      tcnt_q      <= 16'd0;
      active_o    <= 1'b0;
      scl_o       <= 1'b1;
      sda_o       <= 1'b1;
      done_o      <= 1'b0;
    end else begin
      done_o <= 1'b0;
      case (state_q)
        R_IDLE: begin
          scl_o    <= 1'b1;
          sda_o    <= 1'b1;
          active_o <= 1'b0;
          if (trigger_i) begin
            active_o    <= 1'b1;
            pulse_cnt_q <= 4'd0;
            tcnt_q      <= 16'd0;
            state_q     <= R_CLK_L;
          end
        end
        R_CLK_L: begin
          scl_o <= 1'b0;
          sda_o <= 1'b1;
          if (tcnt_q >= {3'b000, tlow_i}) begin
            tcnt_q  <= 16'd0;
            state_q <= R_CLK_H;
          end else tcnt_q <= tcnt_q + 16'd1;
        end
        R_CLK_H: begin
          scl_o <= 1'b1;
          sda_o <= 1'b1;
          if (tcnt_q >= {3'b000, thigh_i}) begin
            tcnt_q <= 16'd0;
            // stop clocking early if the target released SDA
            if (sda_i || (pulse_cnt_q == 4'd8)) state_q <= R_STOP_L;
            else begin
              pulse_cnt_q <= pulse_cnt_q + 4'd1;
              state_q     <= R_CLK_L;
            end
          end else tcnt_q <= tcnt_q + 16'd1;
        end
        R_STOP_L: begin
          scl_o <= 1'b0;
          sda_o <= 1'b0;
          if (tcnt_q >= {3'b000, tlow_i}) begin
            tcnt_q  <= 16'd0;
            state_q <= R_STOP_H;
          end else tcnt_q <= tcnt_q + 16'd1;
        end
        R_STOP_H: begin
          scl_o <= 1'b1;
          sda_o <= 1'b0;
          if (tcnt_q >= {3'b000, tsu_sto_i}) begin
            sda_o   <= 1'b1;          // STOP
            tcnt_q  <= 16'd0;
            state_q <= R_DONE;
          end else tcnt_q <= tcnt_q + 16'd1;
        end
        R_DONE: begin
          scl_o <= 1'b1;
          sda_o <= 1'b1;
          if (tcnt_q >= 16'd4) begin
            active_o <= 1'b0;
            done_o   <= 1'b1;
            state_q  <= R_IDLE;
          end else tcnt_q <= tcnt_q + 16'd1;
        end
        default: state_q <= R_IDLE;
      endcase
    end
  end

endmodule
