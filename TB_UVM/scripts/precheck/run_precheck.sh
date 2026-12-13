#!/usr/bin/env bash
#-----------------------------------------------------------------------------
# run_precheck.sh -- RTL-only checks that need no UVM and no commercial
# simulator.  They pin down, against the delivered RTL, the facts that the
# UVM environment models:
#   tb_guide_check : register map, reset values, PSTRB behaviour, address
#                    decode, PSLVERR rules (findings O1/O2/O6)
#   tb_loopback    : end-to-end write and read, FMT->bus->ACQ/RX encodings
#   tb_latency     : FIFO side-effect latency, NACK halt and its recovery
# Requires Icarus Verilog (iverilog/vvp).  Run from TB_UVM/.
#-----------------------------------------------------------------------------
set -e
ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT_DIR"
mkdir -p logs
if ! command -v iverilog >/dev/null 2>&1; then
  echo "iverilog not found - install Icarus Verilog (apt-get install iverilog)" >&2
  exit 1
fi
fail=0
for tb in tb_guide_check tb_loopback tb_latency; do
  echo "=== $tb ==="
  iverilog -g2005 -o "logs/$tb.vvp" "scripts/precheck/$tb.v" rtl/*.v
  vvp "logs/$tb.vvp" | tee "logs/$tb.log" | tail -4
  grep -q "errors = 0" "logs/$tb.log" || { echo "$tb: FAILED" >&2; fail=1; }
done
if [ "$fail" -eq 0 ]; then echo "PRECHECK: all RTL-based checks passed"; else echo "PRECHECK: FAILURES" >&2; fi
exit $fail
