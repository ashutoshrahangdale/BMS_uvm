//-----------------------------------------------------------------------------
// i2c_uvm_types.svh -- global constants, enums and small helper types.
//
// Every number here was taken from the RTL (docs/01_rtl_analysis.md).
// Do not "improve" these values without re-reading i2c_reg_top.v.
//-----------------------------------------------------------------------------
`ifndef I2C_UVM_TYPES_SVH
`define I2C_UVM_TYPES_SVH

//=========================================================== register offsets
typedef enum bit [7:0] {
  R_INTR_STATE              = 8'h00,
  R_INTR_ENABLE             = 8'h04,
  R_INTR_TEST               = 8'h08,
  R_ALERT_TEST              = 8'h0C,
  R_CTRL                    = 8'h10,
  R_STATUS                  = 8'h14,
  R_RDATA                   = 8'h18,
  R_FDATA                   = 8'h1C,
  R_FIFO_CTRL               = 8'h20,
  R_HOST_FIFO_CONFIG        = 8'h24,
  R_TARGET_FIFO_CONFIG      = 8'h28,
  R_HOST_FIFO_STATUS        = 8'h2C,
  R_TARGET_FIFO_STATUS      = 8'h30,
  R_OVRD                    = 8'h34,
  R_VAL                     = 8'h38,
  R_TIMING0                 = 8'h3C,
  R_TIMING1                 = 8'h40,
  R_TIMING2                 = 8'h44,
  R_TIMING3                 = 8'h48,
  R_TIMING4                 = 8'h4C,
  R_TIMEOUT_CTRL            = 8'h50,
  R_TARGET_ID               = 8'h54,
  R_ACQDATA                 = 8'h58,
  R_TXDATA                  = 8'h5C,
  R_HOST_TIMEOUT_CTRL       = 8'h60,
  R_TARGET_TIMEOUT_CTRL     = 8'h64,
  R_TARGET_NACK_COUNT       = 8'h68,
  R_TARGET_ACK_CTRL         = 8'h6C,
  R_ACQ_FIFO_NEXT_DATA      = 8'h70,
  R_HOST_NACK_HANDLER_TMO   = 8'h74,
  R_CONTROLLER_EVENTS       = 8'h78,
  R_TARGET_EVENTS           = 8'h7C,
  R_EXT_CTRL                = 8'h80,
  R_TARGET_ID10             = 8'h84,
  R_BUS_RECOVERY            = 8'h88,
  R_IP_VERSION              = 8'h8C
} i2c_reg_offset_e;

localparam int unsigned NUM_REGS      = 36;
localparam bit [31:0]   IP_VERSION_EXP = 32'h4932_4301;

//=========================================================== APB4 constants
localparam bit [3:0] ALL_STRB = 4'hF;

//=========================================================== FIFO constants
localparam int unsigned FIFO_DEPTH = 64;
localparam int unsigned FIFO_LEVEL_W = 12;

//=========================================================== interrupt bits
typedef enum int unsigned {
  IRQ_FMT_THRESHOLD   = 0,
  IRQ_RX_THRESHOLD    = 1,
  IRQ_ACQ_THRESHOLD   = 2,
  IRQ_RX_OVERFLOW     = 3,
  IRQ_CONTROLLER_HALT = 4,
  IRQ_SCL_INTERF      = 5,
  IRQ_SDA_INTERF      = 6,
  IRQ_STRETCH_TIMEOUT = 7,
  IRQ_SDA_UNSTABLE    = 8,
  IRQ_CMD_COMPLETE    = 9,
  IRQ_TX_STRETCH      = 10,
  IRQ_TX_THRESHOLD    = 11,
  IRQ_ACQ_STRETCH     = 12,
  IRQ_UNEXP_STOP      = 13,
  IRQ_HOST_TIMEOUT    = 14
} i2c_irq_e;

// Which of the 15 sources are latched events (W1C) and which are live status.
// Taken verbatim from i2c_reg_top.v: INTR_EVENT_MASK = 15'b110_0011_1110_1000
localparam bit [14:0] INTR_EVENT_MASK  = 15'b110_0011_1110_1000;
localparam bit [14:0] INTR_STATUS_MASK = ~(15'b110_0011_1110_1000);

function automatic bit irq_is_event(int unsigned bit_idx);
  return INTR_EVENT_MASK[bit_idx];
endfunction

//=========================================================== FMT FIFO entries
// FDATA[12:0] = {NAKOK, RCONT, READB, STOP, START, FBYTE[7:0]}
typedef struct packed {
  bit       nakok;
  bit       rcont;
  bit       readb;
  bit       stop;
  bit       start;
  bit [7:0] fbyte;
} fmt_entry_s;

function automatic bit [12:0] fmt_to_bits(fmt_entry_s e);
  return {e.nakok, e.rcont, e.readb, e.stop, e.start, e.fbyte};
endfunction

function automatic fmt_entry_s bits_to_fmt(bit [12:0] b);
  fmt_entry_s e;
  {e.nakok, e.rcont, e.readb, e.stop, e.start, e.fbyte} = b;
  return e;
endfunction

//=========================================================== ACQ FIFO entries
// ACQDATA[10:0] = {SIGNAL[2:0], ABYTE[7:0]}
typedef enum bit [2:0] {
  ACQ_NONE       = 3'd0,
  ACQ_START      = 3'd1,
  ACQ_STOP       = 3'd2,
  ACQ_RESTART    = 3'd3,
  ACQ_NACK       = 3'd4,
  ACQ_NACK_START = 3'd5,
  ACQ_NACK_STOP  = 3'd6
} acq_signal_e;

typedef struct packed {
  acq_signal_e signal;
  bit [7:0]    abyte;
} acq_entry_s;

function automatic bit [10:0] acq_to_bits(acq_entry_s e);
  return {e.signal, e.abyte};
endfunction

function automatic acq_entry_s bits_to_acq(bit [10:0] b);
  acq_entry_s e;
  {e.signal, e.abyte} = b;
  return e;
endfunction

//=========================================================== bus symbols
typedef enum bit {
  BUS_WRITE = 1'b0,     // address byte R/W bit = 0 : master transmits
  BUS_READ  = 1'b1
} bus_dir_e;

typedef enum bit [2:0] {
  SYM_START       = 3'd0,
  SYM_RSTART      = 3'd1,
  SYM_STOP        = 3'd2,
  SYM_ADDR        = 3'd3,
  SYM_DATA        = 3'd4,
  SYM_ACK         = 3'd5,
  SYM_NACK        = 3'd6,
  SYM_STRETCH     = 3'd7
} bus_sym_e;

//=========================================================== filter settings
typedef enum bit [2:0] {
  FILTER_BYPASS = 3'd0,   // 0 cycles  (sync only)
  FILTER_2CYC   = 3'd1,
  FILTER_4CYC   = 3'd2,
  FILTER_8CYC   = 3'd3,
  FILTER_16CYC  = 3'd4    // 4..7 all mean 16
} i2c_filter_e;

//=========================================================== DUT test topology
typedef enum bit [1:0] {
  MODE_CTRL_ONLY = 2'd0,  // DUT = controller, external target agent answers
  MODE_TGT_ONLY  = 2'd1,  // DUT = target,     external controller agent drives
  MODE_LOOPBACK  = 2'd2   // DUT = controller + target, no external driver
} i2c_test_mode_e;

`endif // I2C_UVM_TYPES_SVH
