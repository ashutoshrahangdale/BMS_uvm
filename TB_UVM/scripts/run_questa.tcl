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

if {[file exists work]} { file delete -force work }
vlib work

# Compile the Accellera UVM 1.2 package from source. Never select mtiUvm:
# some Questa releases map it to UVM 1.1d, which is API-incompatible here.
if {![info exists UVM_SRC]} {
    if {[info exists env(UVM_SRC)]} {
        set UVM_SRC $env(UVM_SRC)
    } elseif {[info exists env(QUESTA_HOME)]} {
        set UVM_SRC $env(QUESTA_HOME)/verilog_src/uvm-1.2/src
    } else {
        error "Set UVM_SRC to the UVM 1.2 source directory (must contain uvm_pkg.sv)"
    }
}
if {![file exists $UVM_SRC/uvm_pkg.sv]} {
    error "UVM 1.2 package source not found: $UVM_SRC/uvm_pkg.sv"
}
if {[info exists env(UVM_DPI_LIB)]} {
    set UVM_DPI_LIB $env(UVM_DPI_LIB)
} else {
    set UVM_DPI_LIB [file normalize lib/uvm_dpi]
}
set UVM_DPI_FILE "${UVM_DPI_LIB}[info sharedlibextension]"
if {![file exists $UVM_DPI_FILE]} {
    error "UVM 1.2 DPI library missing: $UVM_DPI_FILE (build it from the same UVM_SRC first)"
}
puts "== compiling UVM 1.2 source from $UVM_SRC"

# RTL: Verilog-2001, no -sv. TB: -sv -mfcu (interfaces live in $unit).
vlog -sv -work work +incdir+$UVM_SRC $UVM_SRC/uvm_pkg.sv -l logs/vlog_uvm.log
vlog -mfcu -work work -f rtl.f -l logs/vlog_rtl.log
vlog -sv -mfcu -cuname i2c_uvm_tb -work work +incdir+$UVM_SRC -f tb.f -l logs/vlog_tb.log

if {$GUI} {
    vsim -gui -work work -sv_lib $UVM_DPI_LIB -voptargs=+acc -suppress 10587 \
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
    vsim -c -work work -sv_lib $UVM_DPI_LIB -voptargs=+acc -suppress 10587 -l logs/${TEST}__seed${SEED}.log \
         +UVM_TESTNAME=$TEST +UVM_VERBOSITY=$VERBOSITY +WAVE \
         -sv_seed $SEED work.i2c_tb_top
    onerror {quit -f -code 1}
    run -all
    quit -f
}
