#-----------------------------------------------------------------------------
# Makefile -- BMS I2C UVM environment (QuestaSim primary, VCS portable)
#
#   make compile                 compile RTL + TB
#   make run                     run $(UVM_TEST) with $(SEED)
#   make run UVM_TEST=<t>        any test from tests.list
#   make wave                    run + open the GUI with waves added
#   make regress NSEEDS=5        every test in tests.list x N seeds
#   make coverage                vcover report (needs COVER=1 at compile)
#   make clean
#
# Windows users: questa\win\compile.bat + run.bat + regress.bat are the
# supported path (this Makefile needs GNU make, e.g. Git Bash or WSL).
# Full manual: docs/08_questa_windows.md
#-----------------------------------------------------------------------------
QUESTA_HOME ?= /opt/questa/questasim
UVM_SRC     ?= $(QUESTA_HOME)/verilog_src/uvm-1.2/src
VLIB        := vlib
VLOG        := vlog
VSIM        := vsim
VCOVER      := vcover

WORK        := work
LOG_DIR     := logs
WAVE_DIR    := waves

UVM_TEST    ?= i2c_smoke_test
SEED        ?= 1
VERBOSITY   ?= UVM_LOW
NSEEDS      ?= 5
COVER       ?= 0

ifeq ($(COVER),1)
COVER_OPT := +cover=bcesxf
else
COVER_OPT :=
endif

RUN_ARGS ?=

# UVM: compile the 1.2 sources shipped with Questa when they are there, else
# assume the precompiled mtiUvm library (set UVM_SRC to override).
UVM_PKG_SV := $(wildcard $(UVM_SRC)/uvm_pkg.sv)
ifeq ($(UVM_PKG_SV),)
UVM_STEP    := @echo "UVM: using the precompiled library (-L mtiUvm)"
UVM_LIB_OPT := -L mtiUvm
UVM_INCDIR  :=
else
UVM_STEP    := $(VLOG) -sv -mfcu -work $(WORK) +incdir+$(UVM_SRC) $(UVM_PKG_SV) -l $(LOG_DIR)/vlog_uvm.log
UVM_LIB_OPT :=
UVM_INCDIR  := +incdir+$(UVM_SRC)
endif

.PHONY: all dirs compile run gui wave regress coverage clean help
all: compile run

dirs:
	@mkdir -p $(LOG_DIR) $(WAVE_DIR)

#-------------------------------------------------------------------------- RTL
compile: dirs
	$(VLIB) $(WORK)
	$(UVM_STEP)
	$(VLOG) -mfcu -work $(WORK) $(COVER_OPT) -f rtl.f -l $(LOG_DIR)/vlog_rtl.log
	$(VLOG) -sv -mfcu -work $(WORK) $(COVER_OPT) $(UVM_LIB_OPT) $(UVM_INCDIR) -f tb.f -l $(LOG_DIR)/vlog_tb.log

#-------------------------------------------------------------------------- run
run: dirs
	$(VSIM) -c -work $(WORK) -l $(LOG_DIR)/$(UVM_TEST)__seed$(SEED).log \
	  +UVM_TESTNAME=$(UVM_TEST) +UVM_VERBOSITY=$(VERBOSITY) \
	  -sv_seed $(SEED) $(RUN_ARGS) work.i2c_tb_top \
	  -do "onerror {quit -f -code 1}; run -all; quit -f"

# ------------------------------------------------------- waveform (GUI + WLF)
gui: dirs
	$(VSIM) -gui -work $(WORK) -wlf $(WAVE_DIR)/$(UVM_TEST).wlf \
	  +UVM_TESTNAME=$(UVM_TEST) +UVM_VERBOSITY=$(VERBOSITY) \
	  -sv_seed $(SEED) +WAVE $(RUN_ARGS) work.i2c_tb_top \
	  -do "add wave -r /*; run -all"

wave: gui

# --------------------------------------------------------------- batch + VCD
vocd: dirs
	$(VSIM) -c -work $(WORK) +WAVE \
	  +UVM_TESTNAME=$(UVM_TEST) +UVM_VERBOSITY=$(VERBOSITY) \
	  -sv_seed $(SEED) $(RUN_ARGS) work.i2c_tb_top \
	  -do "run -all; quit -f"
	@echo "VCD: $(WAVE_DIR)/i2c_tb.vcd  (gtkwave $(WAVE_DIR)/i2c_tb.vcd)"

#------------------------------------------------------------------- regression
regress: compile
	@bash scripts/regress_vsim.sh $(NSEEDS)

#-------------------------------------------------------------------- coverage
coverage:
	$(VCOVER) report -details -output $(LOG_DIR)/code_coverage.txt $(WORK)
	@echo "code coverage -> $(LOG_DIR)/code_coverage.txt"

clean:
	rm -rf $(WORK) $(LOG_DIR) $(WAVE_DIR) *.vcd transcript ucdb* vsim.wlf

help:
	@sed -n '2,20p' Makefile
