#!/usr/bin/env bash
#-----------------------------------------------------------------------------
# regress_vcs.sh -- run every test in tests.list over N seeds with the VCS simv
# built by run_vcs.sh -- regress only, no recompile.
#-----------------------------------------------------------------------------
set -uo pipefail
cd "$(dirname "$0")/.."
NSEEDS="${1:-5}"
SUMMARY="logs/regress_summary_vcs.txt"
mkdir -p logs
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
    log="logs/vcs_${t}__seed${s}.log"
    if ./simv_dir/simv +UVM_TESTNAME="$t" +UVM_VERBOSITY=UVM_LOW \
         +ntb_random_seed="$s" -l "$log" >/dev/null 2>&1 \
       && grep -Fq " : PASS (0 UVM_ERROR, 0 UVM_FATAL) ***" "$log" \
       && ! grep -qE "UVM_(ERROR|FATAL) *:" "$log"; then
      echo "PASS  $t  seed=$s" | tee -a "$SUMMARY"; pass=$((pass+1))
    else
      echo "FAIL  $t  seed=$s   (see $log)" | tee -a "$SUMMARY"; fail=$((fail+1))
    fi
  done
done
echo "PASS=$pass FAIL=$fail" | tee -a "$SUMMARY"
[ "$fail" -eq 0 ]
