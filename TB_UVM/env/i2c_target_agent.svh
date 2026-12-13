//-----------------------------------------------------------------------------
// i2c_target_agent.svh -- reactive external I2C target (slave) BFM.
//
// Drives i2c_if participant 2 (scl_low_t / sda_low_t).
//
// It is a *behavioural* slave implemented as a clock-synchronous FSM that
// observes the resolved bus, so it can answer whatever the DUT controller
// generates: 7-bit address match with ACK/NACK policy, data ACK/NACK policy
// with an optional NACK-after-N-bytes rule, a read data queue, clock
// stretching, and general-call matching.  Everything it does is published on
// an analysis port so the scoreboard can compare "what the peer believes
// happened" with "what the DUT's FIFOs say happened".
//-----------------------------------------------------------------------------
`ifndef I2C_TARGET_AGENT_SVH
`define I2C_TARGET_AGENT_SVH

class i2c_target_driver extends uvm_driver #(i2c_tgt_cmd);
  `uvm_component_utils(i2c_target_driver)

  virtual i2c_if                vif;
  i2c_tgt_cfg                   cfg;
  uvm_analysis_port #(i2c_item) ap;

  // data queues
  bit [7:0] tx_q[$];      // bytes this target will transmit
  bit [7:0] rx_q[$];      // bytes this target received

  typedef enum bit [2:0] {
    T_IDLE  = 3'd0,
    T_ADDR  = 3'd1,
    T_ACK   = 3'd2,       // address (N)ACK bit on the bus
    T_RX    = 3'd3,       // receiving a byte
    T_RXACK = 3'd4,       // data (N)ACK bit on the bus
    T_TX    = 3'd5,       // transmitting a byte
    T_MACK  = 3'd6,       // sampling the master's (N)ACK
    T_WAIT  = 3'd7        // not our transaction: keep off the bus
  } tgt_state_e;

  tgt_state_e st;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual i2c_if)::get(this, "", "vif", vif))
      `uvm_fatal("I2C_TGT_DRV", "virtual i2c_if not set")
    if (!uvm_config_db#(i2c_tgt_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("I2C_TGT_DRV", "i2c_tgt_cfg not set")
  endfunction

  task run_phase(uvm_phase phase);
    st = T_IDLE;
    release_bus();
    fork
      bus_fsm();
      command_handler();
    join
  endtask

  //=========================================================== command thread
  task command_handler();
    i2c_tgt_cmd cmd;
    forever begin
      seq_item_port.get_next_item(cmd);
      case (cmd.cmd)
        TGT_CMD_LOAD_TX : begin
          foreach (cmd.tx_data[i]) tx_q.push_back(cmd.tx_data[i]);
          `uvm_info("I2C_TGT_DRV", $sformatf("loaded %0d TX bytes (queue=%0d)",
                    cmd.tx_data.size(), tx_q.size()), UVM_HIGH)
        end
        TGT_CMD_SET_POLICY : begin
          cfg.ack_addr = cmd.ack_addr;
          cfg.ack_data = cmd.ack_data;
        end
        TGT_CMD_SET_STRETCH : begin
          cfg.stretch_en     = cmd.stretch_en;
          cfg.stretch_cycles = cmd.stretch_cycles;
        end
        TGT_CMD_CLEAR : begin
          tx_q.delete(); rx_q.delete();
        end
      endcase
      seq_item_port.item_done();
    end
  endtask

  //=============================================================== pin helpers
  task automatic release_bus();
    vif.tgt_cb.scl_low_t <= 1'b0;
    vif.tgt_cb.sda_low_t <= 1'b0;
  endtask

  //============================================================= the bus FSM
  task automatic bus_fsm();
    bit scl_p, sda_p, scl_n, sda_n;
    bit scl_rise, scl_fall, start_det, stop_det;
    bit matched, rw, ack_val;
    bit [7:0] shift, tx_byte;
    int bitcnt;
    int unsigned stretch_left;
    bit stretching;

    scl_p = 1'b1; sda_p = 1'b1;
    shift = 8'd0; bitcnt = 0; matched = 1'b0; rw = 1'b0; ack_val = 1'b0;
    stretch_left = 0; stretching = 1'b0;

    forever begin
      @(posedge vif.clk);
      scl_n = vif.scl;
      sda_n = vif.sda;

      scl_rise  =  scl_n & ~scl_p;
      scl_fall  = ~scl_n &  scl_p;
      start_det =  scl_n & scl_p & ~sda_n &  sda_p;
      stop_det  =  scl_n & scl_p &  sda_n & ~sda_p;

      //--------------------------------------------------- stretch bookkeeping
      if (stretching) begin
        if (stretch_left > 0) begin
          stretch_left--;
        end else begin
          stretching = 1'b0;
          vif.tgt_cb.scl_low_t <= 1'b0;
          publish_sym(SYM_STRETCH);
        end
      end

      //-------------------------------------------- global START / STOP handling
      if (start_det) begin
        st        = T_ADDR;
        bitcnt    = 0;
        shift     = 8'd0;
        matched   = 1'b0;
        stretching = 1'b0;
        stretch_left = 0;
        vif.tgt_cb.sda_low_t <= 1'b0;
        vif.tgt_cb.scl_low_t <= 1'b0;
        publish_sym(SYM_START);
      end else if (stop_det) begin
        st = T_IDLE;
        vif.tgt_cb.sda_low_t <= 1'b0;
        vif.tgt_cb.scl_low_t <= 1'b0;
        publish_sym(SYM_STOP);
      end else begin
        case (st)
          //---------------------------------------------------------------
          T_IDLE: begin
            vif.tgt_cb.sda_low_t <= 1'b0;
            vif.tgt_cb.scl_low_t <= 1'b0;
          end

          //------------------------------------------------- shift in the address
          T_ADDR: begin
            if (scl_rise) begin
              shift  = {shift[6:0], sda_n};
              bitcnt = bitcnt + 1;
            end
            if (scl_fall && (bitcnt == 8)) begin
              rw      = shift[0];
              matched = cfg.addr_matches(shift[7:1]) ||
                        (cfg.gc_en && (shift == 8'h00));
              ack_val = matched && cfg.ack_addr;
              vif.tgt_cb.sda_low_t <= ack_val ? 1'b1 : 1'b0;
              publish_addr(shift[7:1], rw, ack_val);
              st = T_ACK;
            end
          end

          //--------------------------------------------- address (N)ACK finished
          T_ACK: begin
            if (scl_fall) begin
              vif.tgt_cb.sda_low_t <= 1'b0;
              if (!ack_val) begin
                st = T_WAIT;
              end else if (rw) begin
                //------------------------- transmit: load the first byte
                tx_byte = (tx_q.size() > 0) ? tx_q.pop_front() : cfg.fill_byte;
                bitcnt  = 0;
                if (cfg.stretch_en) begin
                  stretching   = 1'b1;
                  stretch_left = cfg.stretch_cycles;
                  vif.tgt_cb.scl_low_t <= 1'b1;
                end
                vif.tgt_cb.sda_low_t <= ~tx_byte[7];
                st = T_TX;
              end else begin
                bitcnt = 0;
                shift  = 8'd0;
                st     = T_RX;
              end
            end
          end

          //------------------------------------------------- receive one byte
          T_RX: begin
            if (scl_rise) begin
              shift  = {shift[6:0], sda_n};
              bitcnt = bitcnt + 1;
            end
            if (scl_fall && (bitcnt == 8)) begin
              rx_q.push_back(shift);
              ack_val = cfg.ack_data &&
                        !(cfg.nack_after_n_bytes_en &&
                          (rx_q.size() >= cfg.nack_after_n_bytes));
              vif.tgt_cb.sda_low_t <= ack_val ? 1'b1 : 1'b0;
              publish_byte(shift, ack_val, rx_q.size());
              st = T_RXACK;
            end
          end

          //----------------------------------------------------- data (N)ACK bit
          T_RXACK: begin
            if (scl_fall) begin
              vif.tgt_cb.sda_low_t <= 1'b0;
              if (ack_val) begin
                bitcnt = 0;
                shift  = 8'd0;
                st     = T_RX;
              end else begin
                st = T_WAIT;
              end
            end
          end

          //------------------------------------------------- transmit one byte
          T_TX: begin
            if (scl_fall) begin
              if (bitcnt == 7) begin
                vif.tgt_cb.sda_low_t <= 1'b0;    // release for master (N)ACK
                ack_val = 1'b1;
                st      = T_MACK;
              end else begin
                bitcnt = bitcnt + 1;
                vif.tgt_cb.sda_low_t <= ~tx_byte[7 - bitcnt];
              end
            end
          end

          //------------------------------------ sample the master's (N)ACK
          T_MACK: begin
            if (scl_rise) ack_val = (sda_n === 1'b0);   // low == ACK
            if (scl_fall) begin
              if (ack_val) begin
                tx_byte = (tx_q.size() > 0) ? tx_q.pop_front() : cfg.fill_byte;
                bitcnt  = 0;
                vif.tgt_cb.sda_low_t <= ~tx_byte[7];
                st = T_TX;
              end else begin
                st = T_WAIT;
              end
            end
          end

          //------------------------------------------------ keep off the bus
          T_WAIT: begin
            vif.tgt_cb.sda_low_t <= 1'b0;
            vif.tgt_cb.scl_low_t <= 1'b0;
          end

          default: st = T_IDLE;
        endcase
      end

      scl_p = scl_n;
      sda_p = sda_n;
    end
  endtask

  //=============================================================== publishing
  function void publish_sym(bus_sym_e s);
    i2c_item it;
    it = i2c_item::type_id::create("tgt_sym");
    it.sym     = s;
    it.t_stamp = $time;
    it.source  = "ext_tgt";
    ap.write(it);
  endfunction

  function void publish_addr(bit [6:0] a, bit rd, bit ack);
    i2c_item it;
    it = i2c_item::type_id::create("tgt_addr");
    it.sym        = SYM_ADDR;
    it.addr       = {3'd0, a};
    it.rw         = rd ? BUS_READ : BUS_WRITE;
    it.ack        = ack;
    it.byte_index = 0;
    it.t_stamp    = $time;
    it.source     = "ext_tgt";
    ap.write(it);
  endfunction

  function void publish_byte(bit [7:0] d, bit ack, int idx);
    i2c_item it;
    it = i2c_item::type_id::create("tgt_byte");
    it.sym        = SYM_DATA;
    it.data       = d;
    it.ack        = ack;
    it.byte_index = idx;
    it.t_stamp    = $time;
    it.source     = "ext_tgt";
    ap.write(it);
  endfunction

endclass

//=============================================================================
class i2c_target_agent extends uvm_agent;
  `uvm_component_utils(i2c_target_agent)

  i2c_sequencer_tgt             sqr;
  i2c_target_driver             drv;
  virtual i2c_if                vif;
  i2c_tgt_cfg                   cfg;
  uvm_active_passive_enum       is_active_e;
  uvm_analysis_port #(i2c_item) ap;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual i2c_if)::get(this, "", "vif", vif))
      `uvm_fatal("I2C_TGT_AGENT", "virtual i2c_if not set")
    if (!uvm_config_db#(i2c_tgt_cfg)::get(this, "", "cfg", cfg)) begin
      cfg = i2c_tgt_cfg::type_id::create("cfg");
      uvm_config_db#(i2c_tgt_cfg)::set(this, "*", "cfg", cfg);
    end
    if (!uvm_config_db#(uvm_active_passive_enum)::get(this, "", "is_active", is_active_e))
      is_active_e = UVM_ACTIVE;        // external target is active by default

    if (is_active_e == UVM_ACTIVE) begin
      sqr = i2c_sequencer_tgt::type_id::create("sqr", this);
      drv = i2c_target_driver::type_id::create("drv", this);
      uvm_config_db#(virtual i2c_if)::set(this, "drv", "vif", vif);
      uvm_config_db#(i2c_tgt_cfg)::set(this, "drv", "cfg", cfg);
    end
  endfunction

  function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    if (is_active_e == UVM_ACTIVE) begin
      drv.seq_item_port.connect(sqr.seq_item_export);
      ap = drv.ap;
    end
  endfunction

endclass

`endif // I2C_TARGET_AGENT_SVH
