===============================================================================
 QuestaSim on Windows -- start here
===============================================================================

 0. ONE-TIME CHECK
    You need QuestaSim 10.7c or newer (it ships the UVM 1.2 sources in
    <install>\verilog_src\uvm-1.2\src).  Nothing else: no GNU make, no bash,
    no Python.  A licence is needed to run vsim, not to compile.

 1. OPEN A COMMAND PROMPT IN THIS FOLDER  (questa\win)
       cd <path>\TB_UVM\questa\win

    If vlog is not on your PATH, tell the scripts where QuestaSim lives:
       set QUESTA_HOME=C:\questasim64_2023.4
    setup_env.bat also searches C:\questasim64_*, C:\questa_* and
    %ProgramFiles%\questa* by itself.

 2. COMPILE  (RTL + testbench against Questa's precompiled UVM, ~1-2 minutes)
       compile.bat

    Expected last lines:
       == [3/3] testbench
       [compile] OK -- library work is ready.

    If it fails, open the log it names (logs\vlog_rtl.log or logs\vlog_tb.log).

 3. RUN THE SMOKE TEST
       run.bat i2c_smoke_test 1

    Expected:  [run] PASS  i2c_smoke_test  seed 1
    and in logs\i2c_smoke_test__seed1.log:
       *** i2c_smoke_test : PASS (0 UVM_ERROR, 0 UVM_FATAL) ***

 4. SEE THE WAVES
       run.bat i2c_smoke_test 1 GUI
    The waveform layout (APB, pads, interrupts, FIFO levels, both FSMs,
    recovery FSM) is loaded automatically.  File: waves\i2c_smoke_test_seed1.wlf

 5. FULL REGRESSION  (37 tests, 58 runs)
       regress.bat
    Summary: logs\regress_summary.csv   (test, seed, pclk, result, log)
    A single test:
       regress.bat 3                      3 seeds per test
       regress.bat 1 200                  everything at 200 MHz

 6. COVERAGE
       compile.bat COVER
       run.bat i2c_reg_test 1 BATCH 100 COVER
       coverage.bat
    -> logs\code_coverage.txt, cov_html\index.html
    Paste the numbers into docs\07_closure.md section 5.

 7. CLEAN
       clean.bat

-------------------------------------------------------------------------------
 FILES IN THIS FOLDER
   setup_env.bat   finds QuestaSim + UVM, sets TB_ROOT/UVM_SRC (called by all)
   compile.bat     vlib + precompiled UVM + vlog RTL/TB   [optional: COVER]
   run.bat         one test, batch or GUI                [test seed MODE pclk COVER]
   regress.bat     tests.list matrix -> logs\regress_summary.csv
   regress.ps1     the PowerShell behind regress.bat
   coverage.bat    vcover text + HTML reports
   clean.bat       delete work/logs/waves/ucdb
   waves.do        waveform layout (APB, pads, intr, FIFOs, FSMs)
   rtl.f / tb.f    compile file lists (generated from ../../rtl.f and ../../tb.f)

-------------------------------------------------------------------------------
 NOTES THAT SAVE TIME
 * compile.bat deletes work\ first.  A stale library is the number one reason
   "my change did nothing".
 * -mfcu is not optional: the five interfaces are declared in $unit and used by
   the package and the top, so they must be one compilation unit.
 * UVM uses Questa's precompiled mtiUvm library, which supplies the matching
   DPI implementations required by UVM runtime helpers and backdoor access.
 * +PCLK_MHZ=<n> is a runtime plusarg; the matrix sweeps 25/50/100/200 MHz.
 * The pass criterion is the line the base test prints
       *** <test> : PASS (0 UVM_ERROR, 0 UVM_FATAL) ***
   A nonzero vsim exit code is NOT the criterion (UVM_ERROR does not make vsim
   fail by itself), and a clean exit is not proof of a pass either.
 * Full manual, troubleshooting table and the expected first-run errors:
       ..\..\docs\08_questa_windows.md
===============================================================================
