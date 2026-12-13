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

mkdir -p logs waves
[ -d work ] || vlib work

vlog -sv -work work -f rtl.f -l logs/vlog_rtl.log
vlog -sv -mfcu -cuname i2c_uvm_tb -work work -f tb.f  -l logs/vlog_tb.log

vsim -c -work work -voptargs=+acc -suppress 10587 \
     -l "logs/${TEST}__seed${SEED}.log" \
     +UVM_TESTNAME="$TEST" +UVM_VERBOSITY="$VERBOSITY" \
     -sv_seed "$SEED" \
     work.i2c_tb_top \
     -do "onerror {quit -f -code 1}; run -all; quit -f"

echo "---- UVM report summary (tail) ----"
tail -n 40 "logs/${TEST}__seed${SEED}.log" | grep -E "UVM_(ERROR|FATAL|WARNING)|Report counts|\\\$finish" || true
