#!/usr/bin/env bash
#-----------------------------------------------------------------------------
# run_vcs.sh -- compile + run one test in Synopsys VCS (UVM 1.2).
#   ./scripts/run_vcs.sh [TESTNAME] [SEED]
#-----------------------------------------------------------------------------
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p logs simv_dir waves

TEST="${1:-i2c_smoke_test}"
SEED="${2:-1}"

vcs -full64 -sverilog -ntb_opts uvm-1.2 \
    -timescale=1ns/1ps \
    -f rtl.f -f tb.f \
    -top i2c_tb_top \
    -l logs/vcs_compile.log \
    -o simv_dir/simv \
    +incdir+if +incdir+env +incdir+seq +incdir+test +incdir+sva +incdir+pkg

./simv_dir/simv +UVM_TESTNAME="$TEST" +UVM_VERBOSITY=UVM_LOW \
    +ntb_random_seed="$SEED" +WAVE \
    -l "logs/${TEST}__seed${SEED}.log"
