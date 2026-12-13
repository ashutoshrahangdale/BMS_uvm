//-----------------------------------------------------------------------------
// i2c_controller_fsm.v
// I2C Controller (Host / Master) state machine.  Verilog-2001.
//
// Functionality (OpenTitan i2c_controller_fsm equivalent):
//   * FMT FIFO command interface: {NAKOK, RCONT, READB, STOP, START, FBYTE}
//   * START / repeated START / STOP generation
//   * Controller-transmitter (write) and controller-receiver (read, up to
//     256 bytes per FDATA entry, FBYTE==0 means 256)
//   * Full programmable timing engine: tHIGH, tLOW, t_r, t_f, tHD_STA,
//     tSU_STA, tSU_STO, tHD_DAT, tSU_DAT, t_BUF
//   * Clock synchronization & target clock-stretch wait (SCL released until
//     observed high) with programmable stretch / bus timeout (TIMEOUT_CTRL)
//   * Multi-master arbitration loss detection (SDA driven 1, observed 0)
//   * SCL / SDA interference and SDA-unstable detection
//   * Unexpected NACK halt (CONTROLLER_EVENTS.NACK) + optional automatic
//     STOP via HOST_NACK_HANDLER_TIMEOUT
//   * Halts while any CONTROLLER_EVENTS bit is set (controller_halt intr)
//
// Bus convention: *_o = 1 releases the open-drain line (high-Z at pad),
//                 *_o = 0 drives the line low.
//-----------------------------------------------------------------------------
`timescale 1ns/1ps

module i2c_controller_fsm (
  input  wire        clk_i,
  input  wire        rst_ni,

  // filtered bus inputs / open-drain outputs
  input  wire        scl_i,
  input  wire        sda_i,
  output reg         scl_o,
  output reg         sda_o,

  input  wire        host_enable_i,
  input  wire        halt_i,            // any CONTROLLER_EVENTS latched
  input  wire        bus_free_i,        // from bus monitor

  // FMT FIFO (first-word fall-through)
  input  wire        fmt_fifo_rvalid_i,
  input  wire [12:0] fmt_fifo_rdata_i,  // {nakok,rcont,readb,stop,start,fbyte}
  output reg         fmt_fifo_rready_o,

  // RX FIFO push
  output reg         rx_fifo_wvalid_o,
  output reg  [7:0]  rx_fifo_wdata_o,

  // timing configuration (units of clk_i cycles)
  input  wire [12:0] thigh_i,
  input  wire [12:0] tlow_i,
  input  wire [9:0]  t_r_i,
  input  wire [8:0]  t_f_i,
  input  wire [12:0] thd_sta_i,
  input  wire [12:0] tsu_sta_i,
  input  wire [12:0] tsu_sto_i,
  input  wire [12:0] thd_dat_i,
  input  wire [8:0]  tsu_dat_i,
  input  wire [12:0] t_buf_i,

  // stretch / bus timeout (TIMEOUT_CTRL)
  input  wire        timeout_enable_i,
  input  wire        timeout_mode_i,     // 0=stretch timeout, 1=bus timeout
  input  wire [29:0] timeout_val_i,

  // unhandled NACK timeout (HOST_NACK_HANDLER_TIMEOUT)
  input  wire        nack_timeout_en_i,
  input  wire [30:0] nack_timeout_val_i,

  // status
  output wire        host_idle_o,
  output wire        host_halted_o,      // in NACK hold state

  // event pulses (latched into CONTROLLER_EVENTS by the register block)
  output reg         event_nack_o,
  output reg         event_unhandled_nack_timeout_o,
  output reg         event_bus_timeout_o,
  output reg         event_arb_lost_o,

  // interrupt pulses
  output reg         intr_stretch_timeout_o,
  output reg         intr_sda_interference_o,
  output reg         intr_scl_interference_o,
  output reg         intr_sda_unstable_o,
  output reg         intr_cmd_complete_o
);

  //---------------------------------------------------------------------------
  // FSM state encoding
  //---------------------------------------------------------------------------
  localparam [3:0] ST_IDLE        = 4'd0;   // bus released
  localparam [3:0] ST_SETUP_START = 4'd1;   // SDA/SCL high, count tSU;STA
  localparam [3:0] ST_HOLD_START  = 4'd2;   // SDA low, SCL high, count tHD;STA
  localparam [3:0] ST_CLOCK_LOW   = 4'd3;   // SCL low, place data bit
  localparam [3:0] ST_WAIT_HIGH   = 4'd4;   // SCL released, await rise (stretch)
  localparam [3:0] ST_CLOCK_HIGH  = 4'd5;   // SCL high, count tHIGH, sample
  localparam [3:0] ST_BIT_END     = 4'd6;   // post-bit bookkeeping (1 cycle)
  localparam [3:0] ST_ACTIVE      = 4'd7;   // between bytes, SCL held low
  localparam [3:0] ST_RSTART_LOW  = 4'd8;   // SCL low, SDA -> high (rep START)
  localparam [3:0] ST_RSTART_WAIT = 4'd9;   // SCL released before rep START
  localparam [3:0] ST_STOP_LOW    = 4'd10;  // SCL low, SDA -> low
  localparam [3:0] ST_STOP_WAIT   = 4'd11;  // SCL released before STOP
  localparam [3:0] ST_STOP_HIGH   = 4'd12;  // SCL high, count tSU;STO
  localparam [3:0] ST_STOP_DONE   = 4'd13;  // SDA released, count tBUF
  localparam [3:0] ST_NACK_HOLD   = 4'd14;  // halted on unexpected NACK
  localparam [3:0] ST_NACK_RECOVERY_LOW = 4'd15; // await filtered SCL-low before resuming

  reg [3:0]  state_q;

  //---------------------------------------------------------------------------
  // captured FMT entry
  //---------------------------------------------------------------------------
  reg        cmd_nakok_q, cmd_rcont_q, cmd_readb_q, cmd_stop_q;
  reg [7:0]  cmd_byte_q;
  reg [8:0]  bytes_left_q;        // read byte counter (1..256)

  wire       fmt_nakok = fmt_fifo_rdata_i[12];
  wire       fmt_rcont = fmt_fifo_rdata_i[11];
  wire       fmt_readb = fmt_fifo_rdata_i[10];
  wire       fmt_stop  = fmt_fifo_rdata_i[9];
  wire       fmt_start = fmt_fifo_rdata_i[8];
  wire [7:0] fmt_byte  = fmt_fifo_rdata_i[7:0];

  //---------------------------------------------------------------------------
  // counters / shift registers
  //---------------------------------------------------------------------------
  reg [15:0] tcount_q;            // generic phase counter
  reg [3:0]  bit_idx_q;           // 0..7 data, 8 = (N)ACK
  reg [7:0]  rx_shift_q;
  reg        sda_at_rise_q;       // SDA sampled at SCL rising edge
  reg        sampled_bit_q;
  reg        transaction_q;       // a transaction is open on the bus
  reg        stretch_intr_sent_q; // one stretch_timeout intr per stretch event
  reg        unstable_sent_q;     // one sda_unstable intr per bit

  reg [30:0] scl_low_cnt_q;       // bus-timeout counter (SCL observed low)
  reg [30:0] stretch_cnt_q;       // stretch-timeout counter
  reg [30:0] nack_cnt_q;          // NACK-hold timeout counter

  // effective high/low time including rise/fall compensation
  wire [15:0] t_high_eff = {3'b000, thigh_i} + {6'b0, t_r_i};
  wire [15:0] t_low_eff  = {3'b000, tlow_i}  + {7'b0, t_f_i};
  // SCL low period must also satisfy tHD;DAT + tSU;DAT
  wire [15:0] t_low_min  = {3'b000, thd_dat_i} + {7'b0, tsu_dat_i};
  wire [15:0] t_low_use  = (t_low_eff > t_low_min) ? t_low_eff : t_low_min;

  wire reading      = cmd_readb_q;
  wire ack_phase    = (bit_idx_q == 4'd8);
  wire last_rd_byte = (bytes_left_q == 9'd1);

  // value to place on SDA during ST_CLOCK_LOW (after tHD;DAT)
  wire sda_bit_val  = ack_phase ? (reading ? ((last_rd_byte && !cmd_rcont_q) ? 1'b1 : 1'b0)
                                           : 1'b1)            // release: target drives (N)ACK
                                : (reading ? 1'b1             // release: target drives data
                                           : cmd_byte_q[3'd7 - bit_idx_q[2:0]]);

  // phases where this controller actively transmits a logic '1'
  // (arbitration must be monitored: observed 0 means we lost)
  wire driving_high = (!ack_phase && !reading && (cmd_byte_q[3'd7 - bit_idx_q[2:0]] == 1'b1)) ||
                      ( ack_phase &&  reading && last_rd_byte && !cmd_rcont_q);
  // A transmitted zero must be visible through the input synchronizer/filter
  // before SCL is released. This is especially important on the first bit
  // after NACK recovery, where the controller is resuming from a held-high bus.
  wire tx_zero_bit = !reading && !ack_phase && !sda_bit_val;

  // CONTROLLER_EVENTS latch in the register block one cycle after the event
  // pulse: include in-flight pulses so the FSM never resumes on stale halt_i.
  wire halt_eff = halt_i | event_nack_o | event_unhandled_nack_timeout_o |
                  event_bus_timeout_o | event_arb_lost_o;

  assign host_idle_o   = (state_q == ST_IDLE) && !transaction_q;
  assign host_halted_o = (state_q == ST_NACK_HOLD);

  //---------------------------------------------------------------------------
  // main sequential FSM
  //---------------------------------------------------------------------------
  always @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q       <= ST_IDLE;
      scl_o         <= 1'b1;
      sda_o         <= 1'b1;
      tcount_q      <= 16'd0;
      bit_idx_q     <= 4'd0;
      rx_shift_q    <= 8'd0;
      bytes_left_q  <= 9'd0;
      cmd_nakok_q   <= 1'b0;
      cmd_rcont_q   <= 1'b0;
      cmd_readb_q   <= 1'b0;
      cmd_stop_q    <= 1'b0;
      cmd_byte_q    <= 8'd0;
      transaction_q <= 1'b0;
      sda_at_rise_q <= 1'b1;
      sampled_bit_q <= 1'b1;
      stretch_intr_sent_q <= 1'b0;
      unstable_sent_q     <= 1'b0;
      scl_low_cnt_q <= 31'd0;
      stretch_cnt_q <= 31'd0;
      nack_cnt_q    <= 31'd0;
      fmt_fifo_rready_o <= 1'b0;
      rx_fifo_wvalid_o  <= 1'b0;
      rx_fifo_wdata_o   <= 8'd0;
      event_nack_o      <= 1'b0;
      event_unhandled_nack_timeout_o <= 1'b0;
      event_bus_timeout_o <= 1'b0;
      event_arb_lost_o    <= 1'b0;
      intr_stretch_timeout_o  <= 1'b0;
      intr_sda_interference_o <= 1'b0;
      intr_scl_interference_o <= 1'b0;
      intr_sda_unstable_o     <= 1'b0;
      intr_cmd_complete_o     <= 1'b0;
    end else begin
      // default single-cycle pulses
      fmt_fifo_rready_o <= 1'b0;
      rx_fifo_wvalid_o  <= 1'b0;
      event_nack_o      <= 1'b0;
      event_unhandled_nack_timeout_o <= 1'b0;
      event_bus_timeout_o <= 1'b0;
      event_arb_lost_o    <= 1'b0;
      intr_stretch_timeout_o  <= 1'b0;
      intr_sda_interference_o <= 1'b0;
      intr_scl_interference_o <= 1'b0;
      intr_sda_unstable_o     <= 1'b0;
      intr_cmd_complete_o     <= 1'b0;

      // bus-timeout counter (TIMEOUT_CTRL mode 1): total SCL low time
      if (scl_i) scl_low_cnt_q <= 31'd0;
      else if (transaction_q) scl_low_cnt_q <= scl_low_cnt_q + 31'd1;

      if (timeout_enable_i && timeout_mode_i && transaction_q &&
          (timeout_val_i != 30'd0) &&
          (scl_low_cnt_q >= {1'b0, timeout_val_i})) begin
        // bus timeout: abort the transaction, release the bus, latch event
        event_bus_timeout_o <= 1'b1;
        scl_o         <= 1'b1;
        sda_o         <= 1'b1;
        transaction_q <= 1'b0;
        scl_low_cnt_q <= 31'd0;
        state_q       <= ST_IDLE;
      end else begin

        case (state_q)
          //-------------------------------------------------------------------
          ST_IDLE: begin
            scl_o <= 1'b1;
            sda_o <= 1'b1;
            stretch_cnt_q <= 31'd0;
            if (host_enable_i && !halt_eff && fmt_fifo_rvalid_i && bus_free_i) begin
              cmd_nakok_q  <= fmt_nakok;
              cmd_rcont_q  <= fmt_rcont;
              cmd_readb_q  <= fmt_readb;
              cmd_stop_q   <= fmt_stop;
              cmd_byte_q   <= fmt_byte;
              bytes_left_q <= (fmt_byte == 8'd0) ? 9'd256 : {1'b0, fmt_byte};
              fmt_fifo_rready_o <= 1'b1;
              tcount_q      <= 16'd0;
              bit_idx_q     <= 4'd0;
              transaction_q <= 1'b1;
              // an entry without START on an idle bus is sent as a raw byte
              state_q <= fmt_start ? ST_SETUP_START : ST_CLOCK_LOW;
            end
          end

          //-------------------------------------------------------------------
          ST_SETUP_START: begin
            scl_o <= 1'b1;
            sda_o <= 1'b1;
            if (scl_i && sda_i) begin
              if (tcount_q >= {3'b000, tsu_sta_i}) begin
                state_q  <= ST_HOLD_START;
                tcount_q <= 16'd0;
              end else tcount_q <= tcount_q + 16'd1;
            end else begin
              tcount_q <= 16'd0;       // lines not yet released by others
            end
          end

          //-------------------------------------------------------------------
          ST_HOLD_START: begin
            scl_o <= 1'b1;
            sda_o <= 1'b0;             // START condition
            if (tcount_q >= {3'b000, thd_sta_i}) begin
              state_q   <= ST_CLOCK_LOW;
              tcount_q  <= 16'd0;
              bit_idx_q <= 4'd0;
            end else tcount_q <= tcount_q + 16'd1;
          end

          //-------------------------------------------------------------------
          ST_CLOCK_LOW: begin
            scl_o <= 1'b0;
            if (tcount_q >= {3'b000, thd_dat_i}) sda_o <= sda_bit_val;
            // For a transmitted zero, do not release SCL until the filtered
            // bus input confirms the low level. A late filtered SDA fall would
            // otherwise let the first recovery MSB be sampled as a one.
            if ((tcount_q >= t_low_use) && (!tx_zero_bit || !sda_i)) begin
              state_q  <= ST_WAIT_HIGH;
              tcount_q <= 16'd0;
              stretch_cnt_q       <= 31'd0;
              stretch_intr_sent_q <= 1'b0;
              unstable_sent_q     <= 1'b0;
            end else tcount_q <= tcount_q + 16'd1;
          end

          //-------------------------------------------------------------------
          ST_WAIT_HIGH: begin
            scl_o <= 1'b1;             // release SCL; target may stretch
            if (scl_i) begin
              state_q       <= ST_CLOCK_HIGH;
              tcount_q      <= 16'd0;
              sda_at_rise_q <= sda_i;
            end else begin
              stretch_cnt_q <= stretch_cnt_q + 31'd1;
              if (timeout_enable_i && !timeout_mode_i && !stretch_intr_sent_q &&
                  (stretch_cnt_q >= {1'b0, timeout_val_i})) begin
                intr_stretch_timeout_o <= 1'b1;
                stretch_intr_sent_q    <= 1'b1;
              end
            end
          end

          //-------------------------------------------------------------------
          ST_CLOCK_HIGH: begin
            scl_o <= 1'b1;
            if (driving_high && !sda_i) begin
              // we transmit '1' but the bus reads '0': lost arbitration
              intr_sda_interference_o <= 1'b1;
              event_arb_lost_o        <= 1'b1;
              sda_o         <= 1'b1;
              transaction_q <= 1'b0;
              state_q       <= ST_IDLE;
            end else if (!scl_i) begin
              // SCL dropped early: another controller / interference
              intr_scl_interference_o <= 1'b1;
              sampled_bit_q <= sda_at_rise_q;
              scl_o   <= 1'b0;
              state_q <= ST_BIT_END;
            end else if (tcount_q >= t_high_eff) begin
              sampled_bit_q <= sda_i;
              if (ack_phase && !reading && sda_i && !cmd_nakok_q) begin
                // Complete the ACK clock with its falling edge, then hold
                // SCL low. Raising it again in NACK_HOLD creates a spurious
                // next-byte clock edge while software is servicing the NACK.
                event_nack_o <= 1'b1;
                nack_cnt_q   <= 31'd0;
                scl_o        <= 1'b0;
                sda_o        <= 1'b1;
                state_q      <= ST_NACK_HOLD;
              end else begin
                scl_o   <= 1'b0;
                state_q <= ST_BIT_END;
              end
            end else begin
              if (reading && !ack_phase && !unstable_sent_q &&
                  (sda_i != sda_at_rise_q)) begin
                intr_sda_unstable_o <= 1'b1;
                unstable_sent_q     <= 1'b1;
              end
              tcount_q <= tcount_q + 16'd1;
            end
          end

          //-------------------------------------------------------------------
          ST_BIT_END: begin
            scl_o    <= 1'b0;
            tcount_q <= 16'd0;
            if (!ack_phase) begin
              if (reading) rx_shift_q <= {rx_shift_q[6:0], sampled_bit_q};
              bit_idx_q <= bit_idx_q + 4'd1;
              state_q   <= ST_CLOCK_LOW;
            end else begin
              // (N)ACK bit complete
              if (reading) begin
                rx_fifo_wvalid_o <= 1'b1;
                rx_fifo_wdata_o  <= rx_shift_q;
                if (!last_rd_byte) begin
                  bytes_left_q <= bytes_left_q - 9'd1;
                  bit_idx_q    <= 4'd0;
                  state_q      <= ST_CLOCK_LOW;
                end else begin
                  state_q <= cmd_stop_q ? ST_STOP_LOW : ST_ACTIVE;
                end
              end else begin
                if (sampled_bit_q && !cmd_nakok_q) begin
                  // unexpected NACK from target: halt for software
                  event_nack_o <= 1'b1;
                  nack_cnt_q   <= 31'd0;
                  scl_o        <= 1'b1;
                  sda_o        <= 1'b1;
                  state_q      <= ST_NACK_HOLD;
                end else begin
                  state_q <= cmd_stop_q ? ST_STOP_LOW : ST_ACTIVE;
                end
              end
            end
          end

          //-------------------------------------------------------------------
          ST_ACTIVE: begin
            // between bytes of an open transaction: hold SCL low
            scl_o <= 1'b0;
            sda_o <= 1'b1;
            if (!halt_eff && fmt_fifo_rvalid_i) begin
              cmd_nakok_q  <= fmt_nakok;
              cmd_rcont_q  <= fmt_rcont;
              cmd_readb_q  <= fmt_readb;
              cmd_stop_q   <= fmt_stop;
              cmd_byte_q   <= fmt_byte;
              bytes_left_q <= (fmt_byte == 8'd0) ? 9'd256 : {1'b0, fmt_byte};
              fmt_fifo_rready_o <= 1'b1;
              tcount_q  <= 16'd0;
              bit_idx_q <= 4'd0;
              if (fmt_start) begin
                intr_cmd_complete_o <= 1'b1;  // repeated START ends transfer
                state_q <= ST_RSTART_LOW;
              end else begin
                state_q <= ST_CLOCK_LOW;
              end
            end
          end

          //-------------------------------------------------------------------
          ST_RSTART_LOW: begin
            scl_o <= 1'b0;
            if (tcount_q >= {3'b000, thd_dat_i}) sda_o <= 1'b1;  // release SDA
            if (tcount_q >= t_low_use) begin
              state_q  <= ST_RSTART_WAIT;
              tcount_q <= 16'd0;
              stretch_cnt_q       <= 31'd0;
              stretch_intr_sent_q <= 1'b0;
            end else tcount_q <= tcount_q + 16'd1;
          end

          //-------------------------------------------------------------------
          ST_RSTART_WAIT: begin
            scl_o <= 1'b1;
            if (scl_i) begin
              state_q  <= ST_SETUP_START;   // counts tSU;STA then START
              tcount_q <= 16'd0;
            end else begin
              stretch_cnt_q <= stretch_cnt_q + 31'd1;
              if (timeout_enable_i && !timeout_mode_i && !stretch_intr_sent_q &&
                  (stretch_cnt_q >= {1'b0, timeout_val_i})) begin
                intr_stretch_timeout_o <= 1'b1;
                stretch_intr_sent_q    <= 1'b1;
              end
            end
          end

          //-------------------------------------------------------------------
          ST_STOP_LOW: begin
            scl_o <= 1'b0;
            if (tcount_q >= {3'b000, thd_dat_i}) sda_o <= 1'b0;
            if (tcount_q >= t_low_use) begin
              state_q  <= ST_STOP_WAIT;
              tcount_q <= 16'd0;
              stretch_cnt_q       <= 31'd0;
              stretch_intr_sent_q <= 1'b0;
            end else tcount_q <= tcount_q + 16'd1;
          end

          //-------------------------------------------------------------------
          ST_STOP_WAIT: begin
            scl_o <= 1'b1;
            sda_o <= 1'b0;
            if (scl_i) begin
              state_q  <= ST_STOP_HIGH;
              tcount_q <= 16'd0;
            end else begin
              stretch_cnt_q <= stretch_cnt_q + 31'd1;
              if (timeout_enable_i && !timeout_mode_i && !stretch_intr_sent_q &&
                  (stretch_cnt_q >= {1'b0, timeout_val_i})) begin
                intr_stretch_timeout_o <= 1'b1;
                stretch_intr_sent_q    <= 1'b1;
              end
            end
          end

          //-------------------------------------------------------------------
          ST_STOP_HIGH: begin
            scl_o <= 1'b1;
            if (tcount_q >= {3'b000, tsu_sto_i}) begin
              sda_o    <= 1'b1;        // SDA rising while SCL high = STOP
              state_q  <= ST_STOP_DONE;
              tcount_q <= 16'd0;
              intr_cmd_complete_o <= 1'b1;
              transaction_q       <= 1'b0;
            end else begin
              sda_o    <= 1'b0;
              tcount_q <= tcount_q + 16'd1;
            end
          end

          //-------------------------------------------------------------------
          ST_STOP_DONE: begin
            scl_o <= 1'b1;
            sda_o <= 1'b1;
            if (sda_i) begin
              if (tcount_q >= {3'b000, t_buf_i}) state_q <= ST_IDLE;
              else tcount_q <= tcount_q + 16'd1;
            end
          end

          //-------------------------------------------------------------------
          ST_NACK_RECOVERY_LOW: begin
            // The output SCL has been pulled low, but the synchronized/filtered
            // SCL input can still report the previous high level. Keep SDA
            // released until that low is observed; only then start the normal
            // tHD;DAT setup interval for the recovery byte's MSB.
            scl_o <= 1'b0;
            sda_o <= 1'b1;
            if (!scl_i) begin
              tcount_q <= 16'd0;
              state_q  <= ST_CLOCK_LOW;
            end
          end

          //-------------------------------------------------------------------
          ST_NACK_HOLD: begin
            // Unexpected NACK: hold the bus with SCL low and SDA released
            // until software clears CONTROLLER_EVENTS.NACK, or the NACK
            // handler timeout expires.
            scl_o <= 1'b0;
            sda_o <= 1'b1;
            if (nack_timeout_en_i && (nack_cnt_q >= nack_timeout_val_i)) begin
              event_unhandled_nack_timeout_o <= 1'b1;
              nack_cnt_q <= 31'd0;
              tcount_q   <= 16'd0;
              state_q    <= ST_STOP_LOW;   // automatic STOP generation
            end else begin
              nack_cnt_q <= nack_cnt_q + 31'd1;
              if (!halt_eff && fmt_fifo_rvalid_i) begin
                // software handled the event: resume with the next FMT entry
                nack_cnt_q   <= 31'd0;
                cmd_nakok_q  <= fmt_nakok;
                cmd_rcont_q  <= fmt_rcont;
                cmd_readb_q  <= fmt_readb;
                cmd_stop_q   <= fmt_stop;
                cmd_byte_q   <= fmt_byte;
                bytes_left_q <= (fmt_byte == 8'd0) ? 9'd256 : {1'b0, fmt_byte};
                fmt_fifo_rready_o <= 1'b1;
                tcount_q  <= 16'd0;
                bit_idx_q <= 4'd0;
                if (fmt_start) begin
                  state_q <= ST_SETUP_START;
                end else begin
                  // Begin recovery with SCL low and SDA released. A dedicated
                  // state waits until filtered SCL also reports low before
                  // ST_CLOCK_LOW starts tHD;DAT and drives the first data bit.
                  scl_o   <= 1'b0;
                  sda_o   <= 1'b1;
                  state_q <= ST_NACK_RECOVERY_LOW;
                end
              end
            end
          end

          default: state_q <= ST_IDLE;
        endcase
      end
    end
  end

endmodule
