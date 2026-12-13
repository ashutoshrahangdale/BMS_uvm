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

# Compile the Accellera UVM 1.2 package and matching DPI library from source.
CXX         ?= g++
UVM_DPI_LIB ?= $(CURDIR)/lib/uvm_dpi
UVM_LIB_OPT := -sv_lib $(UVM_DPI_LIB)
UVM_INCDIR  := +incdir+$(UVM_SRC)
UVM_DPI_SRC := $(UVM_SRC)/dpi/uvm_dpi.cc
UVM_DPI_SO  := $(UVM_DPI_LIB).so
UVM_STEP    := @echo "UVM: compile UVM 1.2 package and DPI from $(UVM_SRC)"

.PHONY: all dirs compile run gui wave regress coverage clean help
all: compile run

dirs:
	@mkdir -p $(LOG_DIR) $(WAVE_DIR)

#-------------------------------------------------------------------------- RTL
compile: dirs
	@test -f "$(UVM_SRC)/uvm_pkg.sv" || { echo "UVM 1.2 source missing: $(UVM_SRC)"; exit 1; }
	@test -f "$(UVM_DPI_SRC)" || { echo "UVM DPI source missing: $(UVM_DPI_SRC)"; exit 1; }
	$(UVM_STEP)
	mkdir -p "$(dir $(UVM_DPI_SO))"
	$(CXX) -fPIC -shared -DQUESTA -x c -I"$(QUESTA_HOME)/include" "$(UVM_DPI_SRC)" -o "$(UVM_DPI_SO)"
	rm -rf $(WORK)
	$(VLIB) $(WORK)
	$(VLOG) -sv -work $(WORK) $(UVM_INCDIR) "$(UVM_SRC)/uvm_pkg.sv" -l $(LOG_DIR)/vlog_uvm.log
	$(VLOG) -mfcu -work $(WORK) $(COVER_OPT) -f rtl.f -l $(LOG_DIR)/vlog_rtl.log
	$(VLOG) -sv -mfcu -work $(WORK) $(COVER_OPT) $(UVM_INCDIR) -f tb.f -l $(LOG_DIR)/vlog_tb.log

#-------------------------------------------------------------------------- run
run: dirs
	$(VSIM) -c -work $(WORK) $(UVM_LIB_OPT) -voptargs=+acc -suppress 10587 -l $(LOG_DIR)/$(UVM_TEST)__seed$(SEED).log \
	  +UVM_TESTNAME=$(UVM_TEST) +UVM_VERBOSITY=$(VERBOSITY) \
	  -sv_seed $(SEED) $(RUN_ARGS) work.i2c_tb_top \
	  -do "onerror {quit -f -code 1}; run -all; quit -f"

# ------------------------------------------------------- waveform (GUI + WLF)
gui: dirs
	$(VSIM) -gui -work $(WORK) $(UVM_LIB_OPT) -voptargs=+acc -suppress 10587 -wlf $(WAVE_DIR)/$(UVM_TEST).wlf \
	  +UVM_TESTNAME=$(UVM_TEST) +UVM_VERBOSITY=$(VERBOSITY) \
	  -sv_seed $(SEED) +WAVE $(RUN_ARGS) work.i2c_tb_top \
	  -do "add wave -r /*; run -all"

wave: gui

# --------------------------------------------------------------- batch + VCD
vocd: dirs
	$(VSIM) -c -work $(WORK) $(UVM_LIB_OPT) -voptargs=+acc -suppress 10587 +WAVE \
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
