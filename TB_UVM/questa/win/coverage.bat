@echo off
rem ===========================================================================
rem  coverage.bat -- turn the coverage databases of a COVER run into reports.
rem
rem  Coverage needs both halves:
rem      compile.bat COVER
rem      run.bat <test> <seed> BATCH <pclk> COVER      (per test)
rem      coverage.bat
rem
rem  Output: logs\code_coverage.txt, logs\code_coverage_summary.txt, cov_html\
rem ===========================================================================
setlocal
call "%~dp0setup_env.bat"
if errorlevel 1 exit /b 1
cd /d "%TB_ROOT%"
if not exist logs mkdir logs

echo == code coverage (assertions, branches, conditions, expressions, FSM, statements, toggles)
vcover report -details -output logs\code_coverage.txt work
vcover report -output logs\code_coverage_summary.txt work
vcover report -html -output cov_html work
echo.
echo [coverage] logs\code_coverage.txt      (detailed, paste into docs\07_closure.md section 5)
echo [coverage] logs\code_coverage_summary.txt
echo [coverage] cov_html\index.html
exit /b 0
