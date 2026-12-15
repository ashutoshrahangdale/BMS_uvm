@echo off
rem ===========================================================================
rem  coverage.bat -- merge run-level UCDBs and generate aggregate reports.
rem
rem  Run compile.bat COVER and coverage-enabled simulations first:
rem      regress.bat 0 0 COVER
rem  or use run.bat <test> <seed> BATCH <pclk> COVER for individual runs.
rem
rem  Input:  logs\coverage_runs\*.ucdb
rem  Output: logs\coverage_merged.ucdb, logs\code_coverage*.txt, cov_html\
rem ===========================================================================
setlocal
call "%~dp0setup_env.bat"
if errorlevel 1 exit /b 1
cd /d "%TB_ROOT%"
if not exist logs mkdir logs
if not exist logs\coverage_runs (
    echo [coverage] ERROR: no logs\coverage_runs directory. Run coverage-enabled simulations first.
    exit /b 1
)
if exist logs\coverage_merged.ucdb del /q logs\coverage_merged.ucdb
if exist logs\code_coverage.txt del /q logs\code_coverage.txt
if exist logs\code_coverage_summary.txt del /q logs\code_coverage_summary.txt
if exist cov_html rmdir /s /q cov_html

powershell -NoProfile -ExecutionPolicy Bypass -Command "$files = @(Get-ChildItem -LiteralPath 'logs\coverage_runs' -Filter '*.ucdb' -File | ForEach-Object { $_.FullName }); if ($files.Count -eq 0) { Write-Error 'No UCDB files found in logs\coverage_runs'; exit 2 }; & vcover merge -out 'logs\coverage_merged.ucdb' $files; exit $LASTEXITCODE"
if errorlevel 1 (
    echo [coverage] ERROR: UCDB merge failed. Verify runs were compiled with compile.bat COVER.
    exit /b 1
)

echo == aggregate code coverage from logs\coverage_merged.ucdb
vcover report -details -output logs\code_coverage.txt logs\coverage_merged.ucdb
if errorlevel 1 ( echo [coverage] ERROR: detailed report failed. & exit /b 1 )
vcover report -output logs\code_coverage_summary.txt logs\coverage_merged.ucdb
if errorlevel 1 ( echo [coverage] ERROR: summary report failed. & exit /b 1 )
vcover report -html -output cov_html logs\coverage_merged.ucdb
if errorlevel 1 ( echo [coverage] ERROR: HTML report failed. & exit /b 1 )
echo.
echo [coverage] logs\coverage_merged.ucdb
echo [coverage] logs\code_coverage.txt      (detailed, paste into docs\07_closure.md section 5)
echo [coverage] logs\code_coverage_summary.txt
echo [coverage] cov_html\index.html
exit /b 0
