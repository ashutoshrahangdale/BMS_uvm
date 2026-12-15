@echo off
rem ===========================================================================
rem  run.bat [test] [seed] [BATCH^|GUI] [pclk_mhz] [COVER]
rem
rem   run.bat                                  i2c_smoke_test, seed 1, batch
rem   run.bat i2c_reg_test 7                   any test from tests.list
rem   run.bat i2c_target_test 3 GUI            GUI + waves\*.wlf + waves.do
rem   run.bat i2c_random_test 5 BATCH 200      APB clock 200 MHz
rem   run.bat i2c_smoke_test 1 BATCH 100 COVER write coverage ucdb
rem
rem  Exit code 0 = PASS.  Pass/fail is decided from the UVM report, not from
rem  the simulator exit code: UVM_ERROR does not make vsim return nonzero.
rem ===========================================================================
setlocal enabledelayedexpansion
call "%~dp0setup_env.bat"
if errorlevel 1 exit /b 1
cd /d "%TB_ROOT%"

set "TEST=%~1"
if "%TEST%"=="" set "TEST=i2c_smoke_test"
set "SEED=%~2"
if "%SEED%"=="" set "SEED=1"
set "MODE=%~3"
if /i "%MODE%"=="" set "MODE=BATCH"
set "PCLK=%~4"
set "COVER=%~5"
if "%VERBOSITY%"=="" set "VERBOSITY=UVM_LOW"

if not exist work (
    echo [run] ERROR: there is no work library.  Run compile.bat first.
    exit /b 1
)
if not exist logs  mkdir logs
if not exist waves mkdir waves

set "SIMARGS=+UVM_TESTNAME=%TEST% -sv_seed %SEED% +UVM_VERBOSITY=%VERBOSITY%"
if not "%PCLK%"=="" set "SIMARGS=!SIMARGS! +PCLK_MHZ=%PCLK%"
set "UCDB="
if /i "%COVER%"=="COVER" (
    if not exist logs\coverage_runs mkdir logs\coverage_runs
    set "UCDB=logs/coverage_runs/%TEST%__seed%SEED%"
    if not "%PCLK%"=="" set "UCDB=!UCDB!_pclk%PCLK%"
    set "UCDB=!UCDB!.ucdb"
    set "SIMARGS=!SIMARGS! -coverage"
)

if /i "%MODE%"=="GUI" (
    if defined UCDB ( echo [run] ERROR: COVER is supported in BATCH mode only. & exit /b 1 )
    goto :gui
)

rem ------------------------------------------------------------------ batch
set "LOG=logs\%TEST%__seed%SEED%.log"
if not "%PCLK%"=="" set "LOG=logs\%TEST%__seed%SEED%_pclk%PCLK%.log"
echo [run] %TEST%  seed %SEED%  pclk %PCLK%  -> %LOG%
if not exist "%UVM_DPI_LIB%.dll" ( echo [run] ERROR: UVM DPI DLL missing. Run compile.bat first. & exit /b 1 )
set "DO_CMD=run -all; quit -f"
if defined UCDB set "DO_CMD=coverage save -onexit !UCDB!; run -all; quit -f"
vsim -c -work work -sv_lib "%UVM_DPI_LIB%" -voptargs=+acc -suppress 10587 -l "%LOG%" !SIMARGS! ^
     -do "!DO_CMD!" work.i2c_tb_top
set "VSIM_RC=%ERRORLEVEL%"
if defined UCDB if not exist "!UCDB!" (
    echo [run] ERROR: coverage UCDB was not created: !UCDB!
    exit /b 1
)

rem The pass criterion is the line i2c_base_test prints in report_phase.
rem vsim's own exit code is only a second opinion: UVM_ERROR does not make
rem vsim return nonzero, and a clean exit proves nothing on its own.
set "RESULT=PASS"
findstr /c:" : PASS (" "%LOG%" >nul 2>nul
if errorlevel 1 set "RESULT=FAIL"
if not "%VSIM_RC%"=="0" set "RESULT=FAIL"

echo.
if /i "%RESULT%"=="PASS" (
    echo [run] PASS  %TEST%  seed %SEED%
    findstr /c:" : PASS (" "%LOG%"
    exit /b 0
)
echo [run] FAIL  %TEST%  seed %SEED%   -- look at "%LOG%"
findstr /c:"UVM_ERROR :" /c:"UVM_FATAL :" /c:" : FAIL (" "%LOG%"
exit /b 1

rem -------------------------------------------------------------------- gui
:gui
set "WNAME=%TEST%_seed%SEED%"
if not "%PCLK%"=="" set "WNAME=%TEST%_seed%SEED%_pclk%PCLK%"
echo [run] %TEST% seed %SEED% in the GUI, waves -> waves\!WNAME!.wlf
if not exist "%UVM_DPI_LIB%.dll" ( echo [run] ERROR: UVM DPI DLL missing. Run compile.bat first. & exit /b 1 )
vsim -gui -work work -sv_lib "%UVM_DPI_LIB%" -voptargs=+acc -suppress 10587 -wlf "waves\!WNAME!.wlf" !SIMARGS! ^
     -do "do questa/win/waves.do; run -all" work.i2c_tb_top
exit /b 0
