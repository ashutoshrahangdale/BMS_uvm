#-----------------------------------------------------------------------------
# run_questa.tcl -- one-shot QuestaSim flow (compile + GUI + waves).
#
#   Linux/macOS :  vsim -do scripts/run_questa.tcl
#   Windows     :  vsim -do scripts\run_questa.tcl
#
# Override from the command line:
#   vsim -do "set TEST i2c_reg_test; set SEED 7; source scripts/run_questa.tcl"
#-----------------------------------------------------------------------------
if {![info exists TEST]} { set TEST "i2c_smoke_test" }
if {![info exists SEED]} { set SEED 1 }
if {![info exists VERBOSITY]} { set VERBOSITY "UVM_LOW" }
if {![info exists GUI]} { set GUI 1 }

puts "== Questa run: TEST=$TEST SEED=$SEED GUI=$GUI =="

file mkdir logs
file mkdir waves

if {![file exists work]} { vlib work }

# UVM 1.2 must be compiled before the TB: the package does "import uvm_pkg::*"
# and includes uvm_macros.svh.  Set UVM_SRC to your install's
# <questasim>/verilog_src/uvm-1.2/src if it is somewhere else.
if {![info exists UVM_SRC]} {
    if {[info exists env(UVM_SRC)]} {
        set UVM_SRC $env(UVM_SRC)
    } elseif {[info exists env(QUESTA_HOME)]} {
        set UVM_SRC $env(QUESTA_HOME)/verilog_src/uvm-1.2/src
    } else {
        set UVM_SRC ""
    }
}
if {$UVM_SRC eq "" || ![file exists $UVM_SRC/uvm_pkg.sv]} {
    puts "== UVM sources not found; assuming a precompiled mtiUvm library"
} else {
    puts "== compiling UVM 1.2 from $UVM_SRC"
    vlog -sv -mfcu -work work +incdir+$UVM_SRC $UVM_SRC/uvm_pkg.sv -l logs/vlog_uvm.log
}

# RTL: Verilog-2001, no -sv.  TB: -sv -mfcu (the interfaces live in $unit).
vlog -mfcu -work work -f rtl.f -l logs/vlog_rtl.log
if {$UVM_SRC eq ""} {
    vlog -sv -mfcu -cuname i2c_uvm_tb -work work -L mtiUvm -f tb.f -l logs/vlog_tb.log
} else {
    vlog -sv -mfcu -cuname i2c_uvm_tb -work work +incdir+$UVM_SRC -f tb.f -l logs/vlog_tb.log
}

if {$GUI} {
    vsim -gui -work work -voptargs=+acc -suppress 10587 \
         -wlf waves/${TEST}.wlf \
         +UVM_TESTNAME=$TEST +UVM_VERBOSITY=$VERBOSITY +WAVE \
         -sv_seed $SEED \
         work.i2c_tb_top
    # full hierarchy, then the signals that matter for debug first
    add wave -r -hex /*
    add wave -position insertpoint sim:/i2c_tb_top/apb/*
    add wave -position insertpoint sim:/i2c_tb_top/i2c/scl
    add wave -position insertpoint sim:/i2c_tb_top/i2c/sda
    add wave -position insertpoint sim:/i2c_tb_top/ctl/*
    add wave -position insertpoint sim:/i2c_tb_top/prb/*
    run -all
} else {
    vsim -c -work work -l logs/${TEST}__seed${SEED}.log \
         +UVM_TESTNAME=$TEST +UVM_VERBOSITY=$VERBOSITY +WAVE \
         -sv_seed $SEED work.i2c_tb_top
    onerror {quit -f -code 1}
    run -all
    quit -f
}
