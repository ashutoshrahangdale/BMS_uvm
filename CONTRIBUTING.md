# Contributing

The verification sources live in `TB_UVM/`. Read its [project README](TB_UVM/README.md)
before changing RTL, UVM components, test sequences, or run scripts.

## Before submitting changes

From `TB_UVM/`, run the checks available in your environment:

```bash
python3 scripts/check_consistency.py
bash -n scripts/*.sh scripts/precheck/*.sh
./scripts/precheck/run_precheck.sh
```

The precheck requires Icarus Verilog. GitHub Actions runs these static and RTL-only
checks automatically. They do **not** compile or simulate the UVM environment.

For UVM changes, use QuestaSim or VCS as well. On Windows with QuestaSim, run:

```bat
run_windows.bat
questa\win\regress.bat
```

Do not report UVM validation as passing until the simulator completes and every
run prints the base test's explicit `PASS (0 UVM_ERROR, 0 UVM_FATAL)` result. If a
run fails, include the test name, seed, simulator version, and relevant compile
or simulation log when reporting it.

## Keep the repository reproducible

- Update `tests.list` when adding/removing a test, and keep documentation and
  regression counts in sync.
- Keep generated work libraries, waveforms, coverage databases, and run logs out
  of commits; the repository `.gitignore` covers simulator outputs.
- Do not change the supplied RTL as part of a testbench-only fix without
  identifying and documenting the RTL change separately.
