# 08 — Running the environment on QuestaSim (Windows)

Everything below is a command you type, in the order you type it. The scripts
live in `TB_UVM\questa\win\`; `TB_UVM\questa\win\README.txt` is the same thing
on one page for the day you don't want to read a document.

**Honest status first:** the UVM layer has never been compiled — there was no
simulator in the environment where it was written (`docs/03_validation_log.md`
§V6, §V11). The command sequence, the UVM source discovery, the file lists and
the pass criterion are exact; what I cannot promise is that 9,500 lines of
SystemVerilog compile clean on the first try. §7 lists the errors I expect and
the exact fix for each, and §8 tells you what to send me if one isn't there.

---

## 1. What you need

| Item | Why | Check |
|---|---|---|
| QuestaSim **10.7c or newer** | it ships the UVM **1.2** sources under `<install>\verilog_src\uvm-1.2\src`. Older installs carry UVM 1.1d, which this environment does not target. | `vlog -version` |
| a licence for `vsim` | compiling needs no licence; simulating does | `vsim -c -do "quit -f"` |
| C++11-capable MinGW g++ plus `gendef`/`dlltool` (or a matching UVM 1.2 DPI DLL) | builds UVM 1.2's `uvm_dpi.dll`; tools are found on `PATH` or set up from MSYS2 UCRT64. The bundled Questa GCC 4.2.1 is too old for the regex shim. | `where g++`, `where gendef`, `where dlltool` |
| nothing else | no GNU make, bash, Python, or Perl required; `regress.bat` uses Windows PowerShell | — |

The testbench is UVM 1.2 / IEEE 1800-2012. VCS works too
(`scripts/run_vcs.sh`), but on Windows the path below is the one that was
written for you.

## 2. Five commands from zero to a passing test

The zero-typing version: double-click **`TB_UVM\run_windows.bat`** — it
compiles everything and runs `i2c_smoke_test`, then leaves the window open so
the verdict is readable. Pass a test name to choose another one:
`run_windows.bat i2c_reg_test 7`.

The explicit version:

```bat
cd C:\work\TB_UVM\questa\win

set QUESTA_HOME=C:\questasim64_2023.4     :: only if vlog is not already on PATH

compile.bat                               :: vlib + UVM + RTL + TB     (~1-2 min)
run.bat i2c_smoke_test 1                  :: batch run, PASS/FAIL on the console
run.bat i2c_smoke_test 1 GUI              :: same run + waves + layout
regress.bat                               :: all 37 tests, 58 runs
```

`compile.bat` prints three progress lines and then:

```
[compile] OK -- UVM 1.2, RTL, and testbench are compiled in work.
[compile] next: run.bat i2c_smoke_test 1
```

`run.bat` prints one of:

```
[run] PASS  i2c_smoke_test  seed 1
  UVM_INFO ... @ 0: reporter [TEST] *** i2c_smoke_test : PASS (0 UVM_ERROR, 0 UVM_FATAL) ***
```

```
[run] FAIL  i2c_smoke_test  seed 1   -- look at "logs\i2c_smoke_test__seed1.log"
  UVM_ERROR :    3
```

## 3. What the scripts do, and why each detail is there

### `setup_env.bat` — finds QuestaSim and UVM 1.2 sources

Called by each Windows entry point. It discovers `vlog.exe`, resolves
`QUESTA_HOME`, and requires a source directory containing both `uvm_pkg.sv`
and `uvm_macros.svh`. It searches
`<QUESTA_HOME>\verilog_src\uvm-1.2\src`; set `UVM_SRC` explicitly when
using a separately installed Accellera UVM 1.2 tree. It deliberately fails
rather than silently selecting `mtiUvm`: on Questa 2024.1 the `mtiUvm` library
reported by the user is UVM 1.1d, not the UVM 1.2 API this testbench uses.

`UVM_DPI_LIB` optionally sets the output library path (without `.dll`), and
`UVM_DPI_COMPILER` optionally selects a C++11-capable `g++`. The build uses a
POSIX-regex compatibility shim backed by `std::regex`, avoiding a dependency
on the missing system `regex.h`/`libregex`. The default library is
`TB_UVM\lib\uvm_dpi.dll`.

### `compile.bat` — UVM 1.2, RTL, and testbench

The script rebuilds the UVM DPI DLL from the *same* source tree, compiles the
UVM 1.2 package into `work`, then compiles the RTL and testbench:

```bat
vlib work
vlog -sv -work work +incdir+<UVM_SRC> <UVM_SRC>\uvm_pkg.sv
vlog       -mfcu -work work -f questa\win\rtl.f
vlog -sv -mfcu -cuname i2c_uvm_tb -work work -f questa\win\tb.f
```

`build_uvm_dpi.bat` uses a C++11-capable MinGW compiler found on `PATH`, or
`UVM_DPI_COMPILER`; Questa's bundled GCC 4.2.1 is too old for the regex shim.
The output DLL is loaded by every run using `-sv_lib`; it
must be compiled from the selected UVM 1.2 sources. A UVM 1.1d DPI library is
not interchangeable because the command-line DPI signatures changed between
releases. If there is no suitable compiler in your Questa install, supply a
matching UVM 1.2 DLL using `UVM_DPI_LIB` or configure `UVM_DPI_COMPILER`.

Other important compile details:

* **`-mfcu` is not optional for the testbench.** The five interfaces are
  declared in `$unit` and used by the package and top module.
* **RTL is compiled as Verilog-2001, without `-sv`.**
* **`work\` is rebuilt from scratch.** This avoids stale package units.
* The enum transaction fields use UVM's `uvm_field_enum` macros, rather than
  integer field macros, so enum values are not implicitly converted.

`compile.bat COVER` adds `+cover=bcesxf` (branch, condition, expression, FSM,
statement, toggle) to RTL and TB.

### `run.bat <test> <seed> [BATCH|GUI] [pclk_mhz] [COVER]`

```bat
vsim -c -work work -sv_lib "%UVM_DPI_LIB%" -voptargs=+acc -suppress 10587 -l logs\<test>__seed<n>.log ^
     +UVM_TESTNAME=<test> -sv_seed <n> +UVM_VERBOSITY=UVM_LOW [+PCLK_MHZ=<m>] ^
     -do "run -all; quit -f" work.i2c_tb_top
```

* **The pass criterion is the line `i2c_base_test::report_phase` prints**,
  `*** <test> : PASS (0 UVM_ERROR, 0 UVM_FATAL) ***`. It is *not* the `vsim`
  exit code: a `uvm_error` does not make `vsim` return nonzero, so an exit-code
  based regression reports a green run for a test that failed every check.
  `run.bat` checks both and believes the worse one.
* `-voptargs=+acc` preserves hierarchy for backdoor RAL operations, waveforms,
  and hierarchical probes. The known performance-only vopt warning is suppressed
  with message code 10587.
* `+PCLK_MHZ=<n>` is read by the top, which derives `clk_period_ns` and
  publishes it to the environment; the clock's first edge waits for the plusarg
  so a 25 MHz run cannot silently start at 100 MHz.
* `-coverage` enables collection for COVER runs. The batch scripts explicitly
  register `coverage save -onexit` before the test with a Tcl-safe
  forward-slash path, then verify that the per-run UCDB exists. The full matrix stores databases under
  `logs\coverage_runs`; `coverage.bat` merges them before generating reports.

### `regress.bat` → `regress.ps1`

The seed count comes from `tests.list` itself
(`[n]`), plus the three clock-sweep runs: 37 tests, **58 runs** —
`i2c_smoke_test` at 25 MHz, `i2c_random_test` at 50 and 200 MHz. Each run gets
its own log, and the result goes to `logs\regress_summary.csv`:

```
test,seed,pclk_mhz,result,log
i2c_smoke_test,1,0,PASS,logs\regress\i2c_smoke_test__seed1.log
i2c_smoke_test,1,25,PASS,logs\regress\i2c_smoke_test__seed1_pclk25.log
```

Exit code = number of failures, so it drops straight into a CI step.
`regress.bat 5` forces five seeds per test; `regress.bat 1 200` runs everything
at 200 MHz.

### `coverage.bat`

```bat
vcover report -details -output logs\code_coverage.txt work
vcover report            -output logs\code_coverage_summary.txt work
vcover report -html      -output cov_html work
```

Paste the five covergroup percentages and the code-coverage rows into the table
in `docs\07_closure.md` §5, which exists precisely so the numbers land
somewhere reviewable.

### `waves.do`

Loads a layout with the signals you will actually look at: `pclk`/`presetn`,
the full APB handshake with `pstrb`/`pslverr`, `scl`/`sda` (resolved bus) next
to the DUT-side `scl_i/sda_i/scl_o/sda_o`, `intr[14:0]`/`intr_combined`, the
four FIFO levels and flags from `prb`, both controller/target FSM states, the
recovery FSM and the filter outputs. Every path was checked against
`if/*.sv`; a wrong path prints "not found" in the transcript but does not stop
the run.

## 4. Running a single test you care about

```bat
run.bat i2c_reg_test 7                      :: register layer
run.bat i2c_nack_recovery_order_test 3 GUI  :: finding N3, watch the recovery FSM
run.bat i2c_rx_overflow_test 2 BATCH 200    :: 66-byte read at 200 MHz
run.bat i2c_timing_zero_test 1              :: the one known-bug test (O10)
```

The full list with what each proves and how it treats a documented deviation is
the table in `docs\07_closure.md` §2.

## 5. Reading a failure

1. `logs\<test>__seed<n>.log`, search for `UVM_ERROR` — the report id names the
   component (`SCB` scoreboard, `RAL`, `APB`, `I2C`, `TEST`).
2. `[SCB]` mismatch → `docs\06_env.md` §7 says exactly which comparison fired.
3. A message that expects behaviour the RTL does not have → check that test's
   row in `docs\07_closure.md` §2 *before* believing the RTL is wrong; six
   deviations are known and documented (N1–N6).
4. Waveform: `run.bat <test> <seed> GUI`, then look at `prb` (levels and FSM
   states) against the APB handshake. The two-cycle FIFO side-effect latency
   (N4) is visible there directly.

## 6. Expected numbers on a healthy run

| Stage | Count |
|---|---|
| compile | 3 `vlog` calls, 0 errors, 0 warnings that matter (the RTL is warning-clean under `iverilog -Wall` and `verilator -Wall`) |
| `i2c_smoke_test` | 1 UVM_ERROR = FAIL; 0 = PASS; a few hundred `UVM_INFO` lines at `UVM_LOW` |
| full regression | 58 runs, each ending in the `*** ... : PASS ***` line |
| assertions | `sva/i2c_apb_sva.sv` (17), `i2c_bus_sva.sv` (10), `i2c_state_sva.sv` (11), 21 covers — no `$error` from any of them |

## 7. Troubleshooting — the errors I expect, and the fix

| Message | Cause | Fix |
|---|---|---|
| `vlog: command not found` / `'vlog' is not recognized` | no QuestaSim on `PATH` | `set QUESTA_HOME=C:\questasim64_2023.4` and rerun; `setup_env.bat` does the rest |
| `** Error: (vlog-13069) ... near "virtual"` in a `*.svh` | compiled without `-sv` | use `compile.bat`; it passes `-sv` for the TB and not for the RTL |
| `** Error: (vlog-2163) ... Interface "apb_if" not found` / `identifier 'apb_if' not declared` in `i2c_uvm_pkg.sv` | files compiled as separate compilation units | add `-mfcu` (already in `compile.bat`) |
| `** Error: (vlog-2583) Failed to find 'uvm_macros.svh'` | UVM include dir missing | `set UVM_SRC=<install>\verilog_src\uvm-1.2\src` before `compile.bat` |
| `vlog` reports missing `uvm_pkg` or UVM APIs do not match | UVM 1.2 package was not compiled, or a mismatched simulator UVM is being selected | run `compile.bat`; it compiles the discovered UVM 1.2 `uvm_pkg.sv` source into `work` and never uses `mtiUvm` |
| `** Error: (vsim-3170) Could not find 'work.i2c_tb_top'` | compilation failed earlier | read `logs\vlog_tb.log`; the run cannot work until it is clean |
| `** Warning: (vsim-3015) ... port size does not match` on a TB bind | a port width in an SVA bind disagrees with the RTL | the checker's §[2c] normally prevents this; send me the line |
| DPI import symbols are unresolved at simulation startup | Missing/mismatched UVM DPI DLL | rebuild with `compile.bat`; verify `UVM_DPI_LIB` and `UVM_DPI_COMPILER` point to a UVM 1.2-compatible build |
| `# ** Fatal: (vsim-3421) Value -1 is out of range` in a randomize call | a constraint made a field unsolvable | note the test and seed, send me the log — this is a real TB bug |
| `Fatal: (SIGSEGV)` inside `uvm_reg` | usually a backdoor path that does not exist in a rebuilt RTL | the RAL root is `i2c_tb_top.dut`; re-check `docs\05_ral.md` §9 if the RTL changed |
| simulation runs forever | the watchdog is 20 ms of simulated time (`+TIMEOUT_NS`) and should fire with `TB_WATCHDOG` | if it never fires, the clock stopped: check `+PCLK_MHZ` is not `0` |

## 8. If something fails that is not in the table

Send me, in this order:

1. `logs\vlog_rtl.log` and `logs\vlog_tb.log` **whole** (or the first 40 lines
   after the first `** Error`),
2. the failing run: `logs\<test>__seed<n>.log`, and the command line printed at
   its top,
3. `vlog -version` and `vsim -version` output.

That is enough to fix a compile error in one pass — the checkers
The current static checker reports 252 checks; the checked-in precheck log records 56 RTL-only checks from an earlier run. These static checks do not replace the full Questa regression or coverage closure.

## 9. What this delivery does *not* do

* No UVM compilation has been performed. Every statement about the code above
  is a static fact (grep-able, checkable by script), not a simulation result.
* No coverage number exists yet. The template in `docs\07_closure.md` §5 is
  empty on purpose; filling it from a real run is sign-off item 5.
* `scripts\check_consistency.py` and `scripts\precheck\run_precheck.sh` need
  Python 3 and `iverilog` respectively — neither is needed on Windows for the
  Questa flow. They are there so the *project* can be re-verified without a
  simulator.
