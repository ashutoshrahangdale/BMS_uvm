===============================================================================
 QuestaSim on Windows -- start here
===============================================================================

 0. REQUIREMENTS
    * QuestaSim with vlog/vsim and the UVM 1.2 source tree, normally at
      <install>\verilog_src\uvm-1.2\src.
    * A C++11-capable MinGW g++ plus gendef and dlltool for UVM DPI (normally
      installed from MSYS2 UCRT64 and found on PATH; override g++ with
      UVM_DPI_COMPILER). Questa's bundled GCC 4.2.1 is too old for the regex
      shim. Alternatively set UVM_DPI_LIB to a matching UVM 1.2 DPI DLL (path
      without .dll).
    * A Questa licence is needed to run vsim, not to compile.

 1. OPEN A COMMAND PROMPT IN THIS FOLDER  (questa\win)
       cd <path>\TB_UVM\questa\win

    If vlog is not on your PATH, point the scripts at Questa:
       set QUESTA_HOME=C:\questasim64_2024.1
    If UVM is installed separately:
       set UVM_SRC=C:\path\to\uvm-1.2\src
    The scripts refuse to fall back to mtiUvm, because that library can be
    UVM 1.1d and is incompatible with this UVM 1.2 testbench.

 2. COMPILE
       compile.bat

    This rebuilds lib\uvm_dpi.dll from the selected UVM 1.2 sources, compiles
    UVM 1.2 into work, then compiles RTL and the testbench. Logs:
       logs\vlog_uvm.log  logs\vlog_rtl.log  logs\vlog_tb.log

 3. RUN THE SMOKE TEST
       run.bat i2c_smoke_test 1

    Expected: [run] PASS i2c_smoke_test seed 1
    and in logs\i2c_smoke_test__seed1.log:
       *** i2c_smoke_test : PASS (0 UVM_ERROR, 0 UVM_FATAL) ***

 4. SEE THE WAVES
       run.bat i2c_target_test 3 GUI
    File: waves\i2c_target_test_seed3.wlf

 5. FULL REGRESSION
       regress.bat
    Summary: logs\regress_summary.csv

 6. COVERAGE
       compile.bat COVER
       regress.bat 0 0 COVER
       coverage.bat
    This creates one UCDB per run under logs\coverage_runs, merges them into
    logs\coverage_merged.ucdb, and writes text/HTML reports. For one-off runs,
    use run.bat <test> <seed> BATCH <pclk> COVER before coverage.bat.

 7. CLEAN
       clean.bat

-------------------------------------------------------------------------------
 NOTES
 * compile.bat clears work\ and rebuilds UVM, RTL, and TB. This avoids stale
   package units and stale UVM APIs.
 * UVM 1.2 package and DPI must come from the same source release. mtiUvm is
   deliberately not used; in the reported Questa 2024.1 environment it is
   UVM 1.1d, causing missing methods and argument-count errors.
 * UVM enum transaction fields use uvm_field_enum to avoid enum/integer
   conversion warnings.
 * The pass criterion is the test's UVM report line, not vsim's exit code.
 * Full manual and troubleshooting: ..\..\docs\08_questa_windows.md
===============================================================================
