#!/usr/bin/env bash
#-----------------------------------------------------------------------------
# run_questa.sh -- compile + run one test in QuestaSim (batch).
#   ./scripts/run_questa.sh [TESTNAME] [SEED]
#   env: QSIM_HOME (default /opt/questa/questasim), VERBOSITY
#-----------------------------------------------------------------------------
set -euo pipefail
cd "$(dirname "$0")/.."

QUESTA_HOME="${QSIM_HOME:-/opt/questa/questasim}"
export PATH="$QUESTA_HOME/bin:$PATH"

TEST="${1:-i2c_smoke_test}"
SEED="${2:-1}"
VERBOSITY="${VERBOSITY:-UVM_LOW}"
UVM_SRC="${UVM_SRC:-$QUESTA_HOME/verilog_src/uvm-1.2/src}"
UVM_DPI_LIB="${UVM_DPI_LIB:-$PWD/lib/uvm_dpi}"
if [[ ! -f "$UVM_SRC/uvm_pkg.sv" || ! -f "$UVM_SRC/dpi/uvm_dpi.cc" ]]; then
  echo "UVM 1.2 sources not found under $UVM_SRC (set UVM_SRC)" >&2; exit 1
fi
mkdir -p logs waves "$(dirname "$UVM_DPI_LIB")"
g++ -fPIC -shared -DQUESTA -x c -I"$QUESTA_HOME/include" "$UVM_SRC/dpi/uvm_dpi.cc" -o "$UVM_DPI_LIB.so"
rm -rf work
vlib work

vlog -sv -work work "+incdir+$UVM_SRC" "$UVM_SRC/uvm_pkg.sv" -l logs/vlog_uvm.log
vlog -mfcu -work work -f rtl.f -l logs/vlog_rtl.log
vlog -sv -mfcu -cuname i2c_uvm_tb -work work "+incdir+$UVM_SRC" -f tb.f -l logs/vlog_tb.log

vsim -c -work work -sv_lib "$UVM_DPI_LIB" -voptargs=+acc -suppress 10587 \
     -l "logs/${TEST}__seed${SEED}.log" \
     +UVM_TESTNAME="$TEST" +UVM_VERBOSITY="$VERBOSITY" \
     -sv_seed "$SEED" \
     work.i2c_tb_top \
     -do "onerror {quit -f -code 1}; run -all; quit -f"

echo "---- UVM report summary (tail) ----"
tail -n 40 "logs/${TEST}__seed${SEED}.log" | grep -E "UVM_(ERROR|FATAL|WARNING)|Report counts|\\\$finish" || true
