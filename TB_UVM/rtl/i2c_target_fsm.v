//-----------------------------------------------------------------------------
// i2c_target_fsm.v
// I2C Target (Slave) state machine.  Verilog-2001.
//
// Functionality (OpenTitan i2c_target_fsm equivalent + extensions):
//   * Two programmable 7-bit addresses with bit masks (TARGET_ID)
//   * General Call (address 0x00 write) detection (extension, EXT_CTRL.GC_EN)
//   * 10-bit addressing (extension, EXT_CTRL.ADDR10_EN + TARGET_ID10)
//   * Target-receiver: data pushed to ACQ FIFO with signal annotation
//     (START / RESTART / NONE / NACK / STOP / NACK_START / NACK_STOP)
//   * Target-transmitter: data popped from TX FIFO
//   * Clock stretching: ACQ FIFO full, TX FIFO empty, TX_PENDING gating
//     (CTRL.TX_STRETCH_CTRL_EN + TARGET_EVENTS), ACK-Control mode
//     (CTRL.ACK_CTRL_EN + TARGET_ACK_CTRL)
//   * Cumulative stretch timeout (TARGET_TIMEOUT_CTRL) with automatic NACK,
//     address (N)ACK policy via CTRL.NACK_ADDR_AFTER_TIMEOUT
//   * Host timeout (HOST_TIMEOUT_CTRL): host stops the clock mid-transaction
//   * Unexpected STOP detection (STOP without NACK during a read)
//   * TARGET_NACK_COUNT increment pulses
//
// Bus convention: *_o = 1 releases the line, 0 drives low.
//-----------------------------------------------------------------------------
`timescale 1ns/1ps

module i2c_target_fsm (
  input  wire        clk_i,
  input  wire        rst_ni,

  input  wire        scl_i,
  input  wire        sda_i,
  output reg         scl_o,             // 0 = stretch
  output reg         sda_o,

  input  wire        target_enable_i,

  // address matching
  input  wire [6:0]  target_address0_i,
  input  wire [6:0]  target_mask0_i,
  input  wire [6:0]  target_address1_i,
  input  wire [6:0]  target_mask1_i,
  input  wire        gc_en_i,           // general call enable
  input  wire        addr10_en_i,       // 10-bit addressing enable
  input  wire [9:0]  addr10_i,

  // TX FIFO (target-transmitter data)
  input  wire        tx_fifo_rvalid_i,
  input  wire [7:0]  tx_fifo_rdata_i,
  output reg         tx_fifo_rready_o,

  // ACQ FIFO (target-receiver data): {signal[2:0], abyte[7:0]}
  output reg         acq_fifo_wvalid_o,
  output reg  [10:0] acq_fifo_wdata_o,
  input  wire        acq_fifo_full_i,
  input  wire        acq_fifo_space2_i, // >= 2 free entries

  // stretch control / timeouts
  input  wire        stretch_timeout_en_i,    // TARGET_TIMEOUT_CTRL.EN
  input  wire [30:0] stretch_timeout_val_i,   // TARGET_TIMEOUT_CTRL.VAL
  input  wire        nack_addr_after_timeout_i,
  input  wire [19:0] host_timeout_ctrl_i,

  // ACK-Control mode (CTRL.ACK_CTRL_EN / TARGET_ACK_CTRL)
  input  wire        ack_ctrl_en_i,
  input  wire        sw_nack_i,               // TARGET_ACK_CTRL.NACK write pulse
  input  wire        sw_nbytes_we_i,
  input  wire [8:0]  sw_nbytes_i,
  output reg  [8:0]  ack_ctrl_nbytes_o,
  output wire [7:0]  acq_next_data_o,         // ACQ_FIFO_NEXT_DATA
  output wire        ack_ctrl_stretch_o,      // STATUS.ACK_CTRL_STRETCH

  // TX stretch gating (CTRL.TX_STRETCH_CTRL_EN / TARGET_EVENTS)
  input  wire        tx_stretch_ctrl_en_i,
  input  wire        target_events_pending_i,
  output reg         tx_pending_set_o,        // sets TARGET_EVENTS.TX_PENDING

  // status / interrupts
  output wire        target_idle_o,
  output wire        tx_stretch_o,            // level: stretching on read
  output wire        acq_stretch_o,           // level: stretching on ACQ full / ack-ctrl
  output reg         intr_cmd_complete_o,     // pulse
  output reg         intr_unexp_stop_o,       // pulse
  output reg         intr_host_timeout_o,     // pulse
  output reg         target_nack_pulse_o      // TARGET_NACK_COUNT increment
);

  // ACQ FIFO signal encodings (OpenTitan i2c_pkg)
  localparam [2:0] SIG_NONE       = 3'd0;
  localparam [2:0] SIG_START      = 3'd1;
  localparam [2:0] SIG_STOP       = 3'd2;
  localparam [2:0] SIG_RESTART    = 3'd3;
  localparam [2:0] SIG_NACK       = 3'd4;
  localparam [2:0] SIG_NACK_START = 3'd5;
  localparam [2:0] SIG_NACK_STOP  = 3'd6;

  // states
  localparam [3:0] TI_IDLE       = 4'd0;
  localparam [3:0] TI_ADDR       = 4'd1;  // shifting address byte
  localparam [3:0] TI_AACK       = 4'd2;  // address (N)ACK (may stretch)
  localparam [3:0] TI_A10_LSB    = 4'd3;  // 10-bit address, second byte
  localparam [3:0] TI_A10_ACK    = 4'd4;  // 10-bit second byte (N)ACK
  localparam [3:0] TI_WDATA      = 4'd5;  // receiving a data byte
  localparam [3:0] TI_WACK       = 4'd6;  // data (N)ACK (may stretch)
  localparam [3:0] TI_RLOAD      = 4'd7;  // fetch TX byte (may stretch)
  localparam [3:0] TI_RDATA      = 4'd8;  // shifting out read data
  localparam [3:0] TI_RACK       = 4'd9;  // sampling host (N)ACK
  localparam [3:0] TI_WAIT_STOP  = 4'd10; // lines released, awaiting STOP

  reg [3:0] state_q;

  //---------------------------------------------------------------------------
  // SCL / SDA edge detection (inputs are already filtered & synchronized)
  //---------------------------------------------------------------------------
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
  wire scl_rise  = scl_i & ~scl_q;
  wire scl_fall  = ~scl_i & scl_q;
  wire start_det = scl_i & scl_q & ~sda_i & sda_q;  // SDA fall while SCL high
  wire stop_det  = scl_i & scl_q & sda_i & ~sda_q;  // SDA rise while SCL high

  //---------------------------------------------------------------------------
  // datapath registers
  //---------------------------------------------------------------------------
  reg [7:0]  shift_q;          // input shift register (addr / write data)
  reg [7:0]  tx_shift_q;       // output shift register (read data)
  reg [3:0]  bit_cnt_q;
  reg        matched_q;        // we ACK'd the address: transaction is ours
  reg        in_transaction_q; // a START was seen and no STOP yet
  reg        reading_q;        // current transfer direction (R=1)
  reg        nacked_q;         // transaction is being NACK'd (timeout / SW)
  reg        host_nacked_rd_q; // host NACK'd our read data (expected pre-STOP)
  reg        addr10_sel_q;     // 10-bit address matched (sticky in transaction)
  reg        a10_head_q;       // first 10-bit address byte seen this transfer
  reg        first_rd_byte_q;  // head of a read transfer (TX_PENDING gating)
  reg        tx_pending_req_q; // tx_pending event has been requested this read
  reg        stretching_q;     // we are holding SCL low
  reg        ackbit_val_q;     // value to drive during (N)ACK bit
  reg        ack_in_prog_q;    // (N)ACK bit currently on the bus
  reg [30:0] stretch_acc_q;    // cumulative stretch time in this transaction
  reg        stretch_to_q;     // stretch timeout has fired
  reg [20:0] host_to_cnt_q;    // host timeout counter
  reg        ack_ctrl_str_q;   // stretching due to ACK-control mode
  reg        sw_nack_pend_q;   // latched TARGET_ACK_CTRL.NACK request

  assign target_idle_o      = (state_q == TI_IDLE);
  assign acq_next_data_o    = shift_q;
  assign ack_ctrl_stretch_o = ack_ctrl_str_q;
  assign tx_stretch_o       = stretching_q & (state_q == TI_RLOAD);
  assign acq_stretch_o      = (stretching_q & (state_q == TI_AACK || state_q == TI_WACK)
                               & acq_fifo_full_i) | ack_ctrl_str_q;

  //---------------------------------------------------------------------------
  // address match logic
  //---------------------------------------------------------------------------
  wire [6:0] rx_addr  = shift_q[7:1];
  wire       rx_rw    = shift_q[0];
  wire a0_match  = (target_mask0_i != 7'd0) &&
                   ((rx_addr & target_mask0_i) == (target_address0_i & target_mask0_i));
  wire a1_match  = (target_mask1_i != 7'd0) &&
                   ((rx_addr & target_mask1_i) == (target_address1_i & target_mask1_i));
  wire gc_match  = gc_en_i && (shift_q == 8'h00);
  wire a10_head  = addr10_en_i && (shift_q[7:3] == 5'b11110) &&
                   (shift_q[2:1] == addr10_i[9:8]);
  wire any7_match = a0_match | a1_match | gc_match;

  //---------------------------------------------------------------------------
  // helper: should the current write-data byte be ACK'd? (combinational view)
  //---------------------------------------------------------------------------
  wire acq_ok_addr = acq_fifo_space2_i;   // keep room for the STOP entry

  //---------------------------------------------------------------------------
  // main FSM
  //---------------------------------------------------------------------------
  always @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q   <= TI_IDLE;
      scl_o     <= 1'b1;
      sda_o     <= 1'b1;
      shift_q   <= 8'd0;
      tx_shift_q<= 8'd0;
      bit_cnt_q <= 4'd0;
      matched_q <= 1'b0;
      in_transaction_q <= 1'b0;
      reading_q <= 1'b0;
      nacked_q  <= 1'b0;
      host_nacked_rd_q <= 1'b0;
      addr10_sel_q  <= 1'b0;
      a10_head_q    <= 1'b0;
      first_rd_byte_q  <= 1'b0;
      tx_pending_req_q <= 1'b0;
      stretching_q  <= 1'b0;
      ackbit_val_q  <= 1'b1;
      ack_in_prog_q <= 1'b0;
      stretch_acc_q <= 31'd0;
      stretch_to_q  <= 1'b0;
      host_to_cnt_q <= 21'd0;
      ack_ctrl_str_q<= 1'b0;
      sw_nack_pend_q<= 1'b0;
      ack_ctrl_nbytes_o <= 9'd0;
      tx_fifo_rready_o  <= 1'b0;
      acq_fifo_wvalid_o <= 1'b0;
      acq_fifo_wdata_o  <= 11'd0;
      tx_pending_set_o  <= 1'b0;
      intr_cmd_complete_o <= 1'b0;
      intr_unexp_stop_o   <= 1'b0;
      intr_host_timeout_o <= 1'b0;
      target_nack_pulse_o <= 1'b0;
    end else begin
      // default pulses
      tx_fifo_rready_o    <= 1'b0;
      acq_fifo_wvalid_o   <= 1'b0;
      tx_pending_set_o    <= 1'b0;
      intr_cmd_complete_o <= 1'b0;
      intr_unexp_stop_o   <= 1'b0;
      intr_host_timeout_o <= 1'b0;
      target_nack_pulse_o <= 1'b0;

      //-----------------------------------------------------------------------
      // software writes for ACK-control mode
      //-----------------------------------------------------------------------
      if (sw_nbytes_we_i && ack_ctrl_str_q) ack_ctrl_nbytes_o <= sw_nbytes_i;
      if (sw_nack_i && ack_ctrl_str_q) sw_nack_pend_q <= 1'b1;

      //-----------------------------------------------------------------------
      // cumulative stretch timeout
      //-----------------------------------------------------------------------
      if (state_q == TI_IDLE) begin
        stretch_acc_q <= 31'd0;
        stretch_to_q  <= 1'b0;
      end else if (stretching_q && stretch_timeout_en_i) begin
        if (stretch_acc_q >= stretch_timeout_val_i) stretch_to_q <= 1'b1;
        else stretch_acc_q <= stretch_acc_q + 31'd1;
      end

      //-----------------------------------------------------------------------
      // host timeout: host ceases SCL activity mid-transaction
      //-----------------------------------------------------------------------
      if ((state_q != TI_IDLE) && matched_q && scl_i && !stretching_q &&
          (host_timeout_ctrl_i != 20'd0)) begin
        if (host_to_cnt_q >= {1'b0, host_timeout_ctrl_i}) begin
          intr_host_timeout_o <= 1'b1;
          // abort: record abnormal end if we had claimed the transaction
          if (!acq_fifo_full_i) begin
            acq_fifo_wvalid_o <= 1'b1;
            acq_fifo_wdata_o  <= {SIG_NACK_STOP, 8'd0};
          end
          state_q   <= TI_IDLE;
          scl_o     <= 1'b1;
          sda_o     <= 1'b1;
          matched_q <= 1'b0;
          in_transaction_q <= 1'b0;
          stretching_q     <= 1'b0;
          ack_ctrl_str_q   <= 1'b0;
          host_to_cnt_q    <= 21'd0;
        end else begin
          host_to_cnt_q <= host_to_cnt_q + 21'd1;
        end
      end else begin
        host_to_cnt_q <= 21'd0;
      end

      //-----------------------------------------------------------------------
      // global START (repeated) / STOP handling while enabled
      //-----------------------------------------------------------------------
      if (target_enable_i && start_det) begin
        // (repeated) START: begin address reception
        if (state_q == TI_IDLE) begin
          in_transaction_q <= 1'b0;   // fresh transaction
        end
        state_q      <= TI_ADDR;
        bit_cnt_q    <= 4'd0;
        shift_q      <= 8'd0;
        scl_o        <= 1'b1;
        sda_o        <= 1'b1;
        stretching_q <= 1'b0;
        ack_ctrl_str_q <= 1'b0;
        ack_in_prog_q  <= 1'b0;
        host_nacked_rd_q <= 1'b0;
      end else if (target_enable_i && stop_det && (state_q != TI_IDLE)) begin
        // STOP: finalize
        if (matched_q) begin
          if (!acq_fifo_full_i) begin
            acq_fifo_wvalid_o <= 1'b1;
            acq_fifo_wdata_o  <= {nacked_q ? SIG_NACK_STOP : SIG_STOP, 8'd0};
          end
          intr_cmd_complete_o <= 1'b1;
          if (reading_q && !host_nacked_rd_q) intr_unexp_stop_o <= 1'b1;
        end
        state_q   <= TI_IDLE;
        scl_o     <= 1'b1;
        sda_o     <= 1'b1;
        matched_q <= 1'b0;
        in_transaction_q <= 1'b0;
        nacked_q     <= 1'b0;
        sw_nack_pend_q <= 1'b0;
        addr10_sel_q <= 1'b0;
        stretching_q <= 1'b0;
        ack_ctrl_str_q <= 1'b0;
        ack_in_prog_q  <= 1'b0;
      end else begin

        case (state_q)
          //-------------------------------------------------------------------
          TI_IDLE: begin
            scl_o <= 1'b1;
            sda_o <= 1'b1;
          end

          //-------------------------------------------------------------------
          TI_ADDR: begin
            if (scl_rise) begin
              shift_q   <= {shift_q[6:0], sda_i};
              bit_cnt_q <= bit_cnt_q + 4'd1;
            end
            if (scl_fall && (bit_cnt_q == 4'd8)) begin
              // full address byte received: decide
              ack_in_prog_q  <= 1'b0;
              a10_head_q     <= 1'b0;
              if (a10_head && !rx_rw) begin
                // 10-bit addressing, first byte of a write
                a10_head_q   <= 1'b1;
                ackbit_val_q <= 1'b0;
                state_q      <= TI_AACK;
              end else if (a10_head && rx_rw && addr10_sel_q) begin
                // 10-bit addressing, read after repeated START. Defer the
                // START/RESTART enqueue until TI_AACK has reserved space for
                // both this entry and the transaction's eventual STOP.
                matched_q    <= 1'b1;
                reading_q    <= 1'b1;
                ackbit_val_q <= 1'b0;
                state_q      <= TI_AACK;
              end else if (any7_match) begin
                state_q <= TI_AACK;   // (N)ACK decided inside TI_AACK
              end else begin
                // not our address: stay off the bus until next START/STOP
                state_q   <= TI_WAIT_STOP;
                matched_q <= 1'b0;
              end
            end
          end

          //-------------------------------------------------------------------
          // Address (N)ACK. Reserve one ACQ slot for the eventual STOP before
          // accepting an address, so a later data byte cannot consume the
          // transaction terminator's space.
          //-------------------------------------------------------------------
          TI_AACK: begin
            if (!ack_in_prog_q) begin
              if (a10_head_q) begin
                // 10-bit first byte: always ACK (full match is not known yet).
                stretching_q  <= 1'b0;
                scl_o         <= 1'b1;
                sda_o         <= 1'b0;
                ack_in_prog_q <= 1'b1;
              end else if (matched_q && reading_q && addr10_sel_q) begin
                // 10-bit read after repeated START: reserve START + STOP.
                if (!acq_ok_addr && !stretch_to_q) begin
                  stretching_q <= 1'b1;
                  scl_o        <= 1'b0;
                  sda_o        <= 1'b1;
                end else begin
                  stretching_q  <= 1'b0;
                  scl_o         <= 1'b1;
                  ack_in_prog_q <= 1'b1;
                  if (!acq_ok_addr) begin
                    // Timeout with no room: NACK rather than accept a transfer
                    // whose START/STOP records cannot be retained.
                    ackbit_val_q <= 1'b1;
                    sda_o        <= 1'b1;
                    matched_q    <= 1'b0;
                    nacked_q     <= 1'b1;
                    target_nack_pulse_o <= 1'b1;
                  end else begin
                    sda_o <= ackbit_val_q;
                    acq_fifo_wvalid_o <= 1'b1;
                    acq_fifo_wdata_o  <= {in_transaction_q ? SIG_RESTART : SIG_START,
                                          shift_q};
                  end
                end
              end else if (!acq_ok_addr && !stretch_to_q) begin
                // not enough ACQ space: stretch before acknowledging address
                stretching_q <= 1'b1;
                scl_o        <= 1'b0;
                sda_o        <= 1'b1;
              end else begin
                stretching_q <= 1'b0;
                scl_o        <= 1'b1;
                ack_in_prog_q<= 1'b1;
                if (stretch_to_q &&
                    (nack_addr_after_timeout_i || !acq_ok_addr)) begin
                  // NACK after timeout if requested, or if no START+STOP
                  // capacity remains to safely accept the address.
                  ackbit_val_q <= 1'b1;
                  sda_o        <= 1'b1;
                  matched_q    <= 1'b0;
                  nacked_q     <= 1'b1;
                  target_nack_pulse_o <= 1'b1;
                end else begin
                  // ACK the address; two entries were available at this point.
                  ackbit_val_q <= 1'b0;
                  sda_o        <= 1'b0;
                  matched_q    <= 1'b1;
                  reading_q    <= rx_rw;
                  if (stretch_to_q) nacked_q <= 1'b1;  // ACK addr, NACK data
                  acq_fifo_wvalid_o <= 1'b1;
                  acq_fifo_wdata_o  <= {(stretch_to_q | nacked_q) ? SIG_NACK_START :
                                        in_transaction_q ? SIG_RESTART : SIG_START,
                                        shift_q};
                  in_transaction_q <= 1'b1;
                  if (ack_ctrl_en_i && !rx_rw) ack_ctrl_nbytes_o <= 9'd0;
                end
              end
            end else if (scl_fall) begin
              // (N)ACK bit completed
              sda_o         <= 1'b1;
              ack_in_prog_q <= 1'b0;
              bit_cnt_q     <= 4'd0;
              shift_q       <= 8'd0;
              if (a10_head_q) begin
                state_q <= TI_A10_LSB;
              end else if (!matched_q && ackbit_val_q) begin
                state_q <= TI_WAIT_STOP;     // we NACK'd the address
              end else if (reading_q) begin
                first_rd_byte_q  <= 1'b1;
                tx_pending_req_q <= 1'b0;
                state_q <= TI_RLOAD;
              end else begin
                state_q <= TI_WDATA;
              end
            end
          end

          //-------------------------------------------------------------------
          TI_A10_LSB: begin
            if (scl_rise) begin
              shift_q   <= {shift_q[6:0], sda_i};
              bit_cnt_q <= bit_cnt_q + 4'd1;
            end
            if (scl_fall && (bit_cnt_q == 4'd8)) begin
              if (shift_q == addr10_i[7:0]) begin
                matched_q    <= 1'b1;
                reading_q    <= 1'b0;
                addr10_sel_q <= 1'b1;
                ackbit_val_q <= 1'b0;
                // The START/RESTART is queued in TI_A10_ACK only after the
                // ACQ FIFO has room for it and the eventual STOP.
                if (ack_ctrl_en_i) ack_ctrl_nbytes_o <= 9'd0;
              end else begin
                ackbit_val_q <= 1'b1;
                matched_q    <= 1'b0;
                target_nack_pulse_o <= 1'b1;
              end
              state_q <= TI_A10_ACK;
              ack_in_prog_q <= 1'b0;
            end
          end

          //-------------------------------------------------------------------
          TI_A10_ACK: begin
            if (!ack_in_prog_q) begin
              if (matched_q && !acq_ok_addr && !stretch_to_q) begin
                // A full 10-bit match also needs a START and a reserved STOP.
                stretching_q <= 1'b1;
                scl_o        <= 1'b0;
                sda_o        <= 1'b1;
              end else begin
                stretching_q  <= 1'b0;
                scl_o         <= 1'b1;
                ack_in_prog_q <= 1'b1;
                if (matched_q && !acq_ok_addr) begin
                  // Timeout with no record capacity: reject the address.
                  ackbit_val_q <= 1'b1;
                  sda_o        <= 1'b1;
                  matched_q    <= 1'b0;
                  nacked_q     <= 1'b1;
                  target_nack_pulse_o <= 1'b1;
                end else begin
                  sda_o <= ackbit_val_q;
                  if (matched_q) begin
                    in_transaction_q <= 1'b1;
                    acq_fifo_wvalid_o <= 1'b1;
                    acq_fifo_wdata_o  <= {in_transaction_q ? SIG_RESTART : SIG_START,
                                          {5'b11110, addr10_i[9:8], 1'b0}};
                  end
                end
              end
            end else if (scl_fall) begin
              sda_o         <= 1'b1;
              ack_in_prog_q <= 1'b0;
              bit_cnt_q     <= 4'd0;
              shift_q       <= 8'd0;
              state_q       <= matched_q ? TI_WDATA : TI_WAIT_STOP;
            end
          end

          //-------------------------------------------------------------------
          TI_WDATA: begin
            if (scl_rise) begin
              shift_q   <= {shift_q[6:0], sda_i};
              bit_cnt_q <= bit_cnt_q + 4'd1;
            end
            if (scl_fall && (bit_cnt_q == 4'd8)) begin
              state_q        <= TI_WACK;
              ack_in_prog_q  <= 1'b0;
            end
          end

          //-------------------------------------------------------------------
          // Data (N)ACK: stretch on ACQ-full or ACK-control; NACK on timeout
          // or software NACK; push the byte with its signal annotation.
          //-------------------------------------------------------------------
          TI_WACK: begin
            if (!ack_in_prog_q) begin
              if (nacked_q || stretch_to_q) begin
                // transaction NACK'd: NACK all further data and count each
                // target-generated data NACK in TARGET_NACK_COUNT.
                target_nack_pulse_o <= 1'b1;
                nacked_q      <= 1'b1;
                stretching_q  <= 1'b0;
                ack_ctrl_str_q<= 1'b0;
                scl_o         <= 1'b1;
                sda_o         <= 1'b1;        // NACK
                ackbit_val_q  <= 1'b1;
                ack_in_prog_q <= 1'b1;
                // Keep one ACQ entry reserved for STOP. When only one slot
                // remains, discard this optional NACK-byte annotation rather
                // than consume the transaction terminator's slot.
                if (acq_ok_addr) begin
                  acq_fifo_wvalid_o <= 1'b1;
                  acq_fifo_wdata_o  <= {SIG_NACK, shift_q};
                end
              end else if (!acq_ok_addr) begin
                // Keep one ACQ entry free for STOP while back-pressuring data.
                stretching_q <= 1'b1;
                scl_o        <= 1'b0;
                sda_o        <= 1'b1;
              end else if (ack_ctrl_en_i && (ack_ctrl_nbytes_o == 9'd0)) begin
                // ACK-control mode synchronization point
                if (sw_nack_i || sw_nack_pend_q) begin
                  nacked_q       <= 1'b1;      // handled next cycle (NACK path)
                  sw_nack_pend_q <= 1'b0;
                  ack_ctrl_str_q <= 1'b0;
                end else begin
                  stretching_q   <= 1'b1;
                  ack_ctrl_str_q <= 1'b1;
                  scl_o          <= 1'b0;
                  sda_o          <= 1'b1;
                end
              end else begin
                // normal ACK + push data byte
                stretching_q   <= 1'b0;
                ack_ctrl_str_q <= 1'b0;
                scl_o          <= 1'b1;
                sda_o          <= 1'b0;
                ackbit_val_q   <= 1'b0;
                ack_in_prog_q  <= 1'b1;
                acq_fifo_wvalid_o <= 1'b1;
                acq_fifo_wdata_o  <= {SIG_NONE, shift_q};
                if (ack_ctrl_en_i && (ack_ctrl_nbytes_o != 9'd0))
                  ack_ctrl_nbytes_o <= ack_ctrl_nbytes_o - 9'd1;
              end
            end else if (scl_fall) begin
              sda_o         <= 1'b1;
              ack_in_prog_q <= 1'b0;
              bit_cnt_q     <= 4'd0;
              shift_q       <= 8'd0;
              state_q       <= TI_WDATA;     // next byte (STOP/START via global)
            end
          end

          //-------------------------------------------------------------------
          // Read transfer: fetch a byte from the TX FIFO (stretch while empty,
          // while TARGET_EVENTS gate the data, or until timeout NACK -> 0xFF)
          //-------------------------------------------------------------------
          TI_RLOAD: begin
            if (nacked_q || stretch_to_q) begin
              // timeout: release SDA, host reads 0xFF
              nacked_q     <= 1'b1;
              stretching_q <= 1'b0;
              scl_o        <= 1'b1;
              tx_shift_q   <= 8'hFF;
              bit_cnt_q    <= 4'd0;
              sda_o        <= 1'b1;
              state_q      <= TI_RDATA;
            end else if (tx_stretch_ctrl_en_i && first_rd_byte_q && !tx_pending_req_q) begin
              tx_pending_set_o <= 1'b1;      // latch TX_PENDING, then gate below
              tx_pending_req_q <= 1'b1;
              stretching_q     <= 1'b1;
              scl_o            <= 1'b0;
            end else if (target_events_pending_i) begin
              stretching_q <= 1'b1;          // gated by TARGET_EVENTS
              scl_o        <= 1'b0;
            end else if (!tx_fifo_rvalid_i) begin
              stretching_q <= 1'b1;          // TX FIFO empty
              scl_o        <= 1'b0;
            end else begin
              tx_shift_q       <= tx_fifo_rdata_i;
              tx_fifo_rready_o <= 1'b1;
              stretching_q     <= 1'b0;
              scl_o            <= 1'b1;
              bit_cnt_q        <= 4'd0;
              sda_o            <= ~tx_fifo_rdata_i[7] ? 1'b0 : 1'b1;  // MSB first
              first_rd_byte_q  <= 1'b0;
              state_q          <= TI_RDATA;
            end
          end

          //-------------------------------------------------------------------
          TI_RDATA: begin
            // present MSB-first; change SDA after each falling edge
            sda_o <= tx_shift_q[3'd7 - bit_cnt_q[2:0]];
            if (scl_fall) begin
              if (bit_cnt_q == 4'd7) begin
                sda_o     <= 1'b1;           // release for host (N)ACK
                state_q   <= TI_RACK;
                bit_cnt_q <= 4'd0;
                ackbit_val_q <= 1'b1;
              end else begin
                bit_cnt_q <= bit_cnt_q + 4'd1;
                sda_o     <= tx_shift_q[3'd6 - bit_cnt_q[2:0]];
              end
            end
          end

          //-------------------------------------------------------------------
          TI_RACK: begin
            sda_o <= 1'b1;
            if (scl_rise) ackbit_val_q <= sda_i;       // sample host (N)ACK
            if (scl_fall) begin
              if (ackbit_val_q) begin
                host_nacked_rd_q <= 1'b1;              // NACK: expect STOP
                state_q <= TI_WAIT_STOP;
              end else begin
                state_q <= TI_RLOAD;                   // ACK: next byte
              end
            end
          end

          //-------------------------------------------------------------------
          TI_WAIT_STOP: begin
            // lines released; STOP / repeated START handled globally
            scl_o <= 1'b1;
            sda_o <= 1'b1;
          end

          default: state_q <= TI_IDLE;
        endcase
      end
    end
  end

endmodule
