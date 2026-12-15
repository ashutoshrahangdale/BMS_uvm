@echo off
rem ===========================================================================
rem  regress.bat [NSEEDS] [PCLK_MHZ] [COVER]
rem
rem  Runs every test in tests.list with the seed count the list gives each test
rem  ([1], [2], [3], [10]), plus the three clock sweeps of the matrix
rem  (smoke @ 25 MHz, random @ 50 and 200 MHz) = 58 runs.
rem
rem      regress.bat              full matrix
rem      regress.bat 5            force 5 seeds per test
rem      regress.bat 1 200        one seed, 200 MHz for every test
rem      regress.bat 0 0 COVER   full matrix, save per-run UCDBs
rem
rem  The heavy lifting is PowerShell (parsing + tallying); this file exists so
rem  the regression can be started with a double click.
rem ===========================================================================
setlocal
call "%~dp0setup_env.bat"
if errorlevel 1 exit /b 1
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0regress.ps1" %*
exit /b %ERRORLEVEL%
