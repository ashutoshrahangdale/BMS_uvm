# ---------------------------------------------------------------------------
#  waves.do -- waveform layout used by  run.bat <test> <seed> GUI
#  Signal paths are the real ones from if/*.sv; a wrong path shows up as
#  "not found" in the transcript rather than breaking the run.
# ---------------------------------------------------------------------------
onerror {resume}
quietly WaveActivateNextPane {} 0

add wave -noupdate -divider {clock / reset}
add wave -noupdate /i2c_tb_top/pclk
add wave -noupdate /i2c_tb_top/rst/presetn

add wave -noupdate -divider {APB}
add wave -noupdate -radix binary  /i2c_tb_top/apb/psel
add wave -noupdate -radix binary  /i2c_tb_top/apb/penable
add wave -noupdate -radix binary  /i2c_tb_top/apb/pwrite
add wave -noupdate -radix hex     /i2c_tb_top/apb/paddr
add wave -noupdate -radix hex     /i2c_tb_top/apb/pwdata
add wave -noupdate -radix hex     /i2c_tb_top/apb/prdata
add wave -noupdate -radix binary  /i2c_tb_top/apb/pstrb
add wave -noupdate -radix binary  /i2c_tb_top/apb/pready
add wave -noupdate -radix binary  /i2c_tb_top/apb/pslverr

add wave -noupdate -divider {I2C pads}
add wave -noupdate /i2c_tb_top/i2c/scl
add wave -noupdate /i2c_tb_top/i2c/sda
add wave -noupdate /i2c_tb_top/dut/scl_i
add wave -noupdate /i2c_tb_top/dut/sda_i
add wave -noupdate /i2c_tb_top/dut/scl_o
add wave -noupdate /i2c_tb_top/dut/sda_o

add wave -noupdate -divider {interrupts}
add wave -noupdate -radix hex    /i2c_tb_top/ctl/intr
add wave -noupdate -radix binary /i2c_tb_top/ctl/intr_combined
add wave -noupdate -radix binary /i2c_tb_top/ctl/dma_tx_req
add wave -noupdate -radix binary /i2c_tb_top/ctl/dma_rx_req

add wave -noupdate -divider {FIFO levels}
add wave -noupdate -radix unsigned /i2c_tb_top/prb/fmt_lvl
add wave -noupdate -radix unsigned /i2c_tb_top/prb/rx_lvl
add wave -noupdate -radix unsigned /i2c_tb_top/prb/tx_lvl
add wave -noupdate -radix unsigned /i2c_tb_top/prb/acq_lvl
add wave -noupdate -radix binary   /i2c_tb_top/prb/fmt_empty
add wave -noupdate -radix binary   /i2c_tb_top/prb/rx_full

add wave -noupdate -divider {state machines}
add wave -noupdate -radix unsigned /i2c_tb_top/prb/ctrl_state
add wave -noupdate -radix unsigned /i2c_tb_top/prb/tgt_state
add wave -noupdate -radix unsigned /i2c_tb_top/dut/u_core/u_recovery/state_q
add wave -noupdate -radix binary   /i2c_tb_top/prb/bus_free
add wave -noupdate -radix binary   /i2c_tb_top/prb/scl_flt
add wave -noupdate -radix binary   /i2c_tb_top/prb/sda_flt

configure wave -signalnamewidth 1
configure wave -timelineunits ns
TreeUpdate [SetDefaultTree]
WaveRestoreZoom {0 ns} {4 us}
