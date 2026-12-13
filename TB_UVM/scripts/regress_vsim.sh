#!/usr/bin/env bash
#-----------------------------------------------------------------------------
# regress_vsim.sh -- run every test in tests.list over N seeds (QuestaSim).
#   ./scripts/regress_vsim.sh [NSEEDS]
# Produces logs/regress_summary.txt and exits non-zero if any run failed.
#-----------------------------------------------------------------------------
set -uo pipefail
cd "$(dirname "$0")/.."

NSEEDS="${1:-5}"
UVM_DPI_LIB="${UVM_DPI_LIB:-$PWD/lib/uvm_dpi}"
SUMMARY="logs/regress_summary.txt"
mkdir -p logs
if [[ ! -f "$UVM_DPI_LIB.so" ]]; then
  echo "UVM 1.2 DPI library missing: $UVM_DPI_LIB.so (run make compile first)" >&2
  exit 1
fi
: > "$SUMMARY"

# Strip inline comments as well as blank/full-comment lines. tests.list is a
# human-maintained list with annotations on most entries, so grep -v alone
# would pass the annotation as part of UVM_TESTNAME.
mapfile -t TESTS < <(sed -E 's/[[:space:]]*#.*$//; /^[[:space:]]*$/d' tests.list)
if [ "${#TESTS[@]}" -eq 0 ]; then
  echo "No tests found in tests.list" >&2
  exit 2
fi

pass=0; fail=0
for t in "${TESTS[@]}"; do
  for ((s=1; s<=NSEEDS; s++)); do
    log="logs/${t}__seed${s}.log"
    if vsim -c -work work -sv_lib "$UVM_DPI_LIB" -voptargs=+acc -suppress 10587 -l "$log" \
         +UVM_TESTNAME="$t" +UVM_VERBOSITY=UVM_LOW -sv_seed "$s" \
         work.i2c_tb_top -do "onerror {quit -f -code 1}; run -all; quit -f" \
         >/dev/null 2>&1 \
       && grep -Fq " : PASS (0 UVM_ERROR, 0 UVM_FATAL) ***" "$log" \
       && ! grep -qE "UVM_(ERROR|FATAL) *:" "$log"; then
      echo "PASS  $t  seed=$s" | tee -a "$SUMMARY"
      pass=$((pass+1))
    else
      echo "FAIL  $t  seed=$s   (see $log)" | tee -a "$SUMMARY"
      fail=$((fail+1))
    fi
  done
done

echo "---------------------------------------------" | tee -a "$SUMMARY"
echo "PASS=$pass FAIL=$fail" | tee -a "$SUMMARY"
[ "$fail" -eq 0 ]
