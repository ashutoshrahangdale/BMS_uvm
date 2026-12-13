//-----------------------------------------------------------------------------
// i2c_ctrl_if.sv -- interrupt / DMA sideband of i2c_apb_top
//   intr_o[14:0], intr_combined_o, dma_tx_req_o, dma_rx_req_o
// Bit map and semantics: docs/01_rtl_analysis.md section 6.
//-----------------------------------------------------------------------------
`timescale 1ns/1ps

interface i2c_ctrl_if (input logic clk, input logic presetn);

  logic [14:0] intr;
  logic        intr_combined;
  logic        dma_tx_req;
  logic        dma_rx_req;

  clocking mon_cb @(posedge clk);
    default input #1step;
    input intr, intr_combined, dma_tx_req, dma_rx_req;
  endclocking

  initial begin
    intr          = 15'd0;
    intr_combined = 1'b0;
    dma_tx_req    = 1'b0;
    dma_rx_req    = 1'b0;
  end

  //--------------------------------------------------------------- assertions
  // intr_combined_o is a pure OR reduction of the masked interrupt vector.
  property p_combined_is_or;
    @(posedge clk) disable iff (!presetn) intr_combined === (|intr);
  endproperty

  A_COMBINED_IS_OR : assert property (p_combined_is_or)
    else $error("I2C_CTRL_IF: intr_combined != |intr");

  // No X on the interrupt/DMA outputs once reset is released.
  property p_no_x_on_outputs;
    @(posedge clk) disable iff (!presetn)
      !$isunknown({intr, intr_combined, dma_tx_req, dma_rx_req});
  endproperty

  A_NO_X_ON_IRQ_DMA : assert property (p_no_x_on_outputs)
    else $error("I2C_CTRL_IF: X on interrupt/DMA outputs");

  // Interrupts must be cleared while reset is asserted.
  property p_irq_zero_in_reset;
    @(posedge clk) !presetn |-> (intr == 15'd0) && (intr_combined === 1'b0);
  endproperty

  A_IRQ_ZERO_IN_RESET : assert property (p_irq_zero_in_reset)
    else $error("I2C_CTRL_IF: interrupt asserted during reset");

  C_ANY_IRQ      : cover property (@(posedge clk) disable iff(!presetn) (|intr));
  C_DMA_TX_REQ   : cover property (@(posedge clk) disable iff(!presetn) dma_tx_req);
  C_DMA_RX_REQ   : cover property (@(posedge clk) disable iff(!presetn) dma_rx_req);

endinterface
