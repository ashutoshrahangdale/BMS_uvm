@echo off
rem ===========================================================================
rem  run_windows.bat [test] [seed] [BATCH^|GUI]    --  double-clickable entry
rem
rem    run_windows.bat                       compile + i2c_smoke_test seed 1
rem    run_windows.bat i2c_reg_test 7         compile + that test
rem    run_windows.bat i2c_target_test 3 GUI  compile + open the GUI with waves
rem
rem  Everything else (regression, coverage, clean) lives in questa\win\:
rem      questa\win\regress.bat        58 runs, logs\regress_summary.csv
rem      questa\win\coverage.bat       vcover reports
rem      questa\win\clean.bat
rem  Manual: docs\08_questa_windows.md
rem ===========================================================================
setlocal
pushd "%~dp0questa\win"
call compile.bat
if errorlevel 1 (
    popd
    echo.
    echo [run_windows] compile failed -- see logs above and TB_UVM\logs\vlog_*.log
    pause
    exit /b 1
)
set "TEST=%~1"
if "%TEST%"=="" set "TEST=i2c_smoke_test"
set "SEED=%~2"
if "%SEED%"=="" set "SEED=1"
set "MODE=%~3"
if /i "%MODE%"=="" set "MODE=BATCH"
call run.bat %TEST% %SEED% %MODE%
set "RC=%ERRORLEVEL%"
popd
echo.
if "%MODE%"=="GUI" goto :done
if "%RC%"=="0" (echo [run_windows] %TEST% PASSED) else (echo [run_windows] %TEST% FAILED)
pause
:done
exit /b %RC%
