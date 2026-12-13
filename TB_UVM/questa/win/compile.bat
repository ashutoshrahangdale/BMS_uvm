@echo off
rem ===========================================================================
rem  compile.bat [COVER] -- compile Accellera UVM 1.2 source, RTL, and testbench.
rem
rem      compile.bat            normal build
rem      compile.bat COVER      build with code coverage  (+cover=bcesxf)
rem
rem  Logs: logs\vlog_uvm.log  logs\vlog_rtl.log  logs\vlog_tb.log
rem ===========================================================================
setlocal
call "%~dp0setup_env.bat"
if errorlevel 1 exit /b 1
cd /d "%TB_ROOT%"

set "COVER_OPT="
if /i "%~1"=="COVER" set "COVER_OPT=+cover=bcesxf"
if not "%COVER_OPT%"=="" echo [compile] code coverage ON  ^(+cover=bcesxf^)
if not exist logs  mkdir logs
if not exist waves mkdir waves

rem Do not bind to mtiUvm: it may be UVM 1.1d and is not ABI/API compatible.
call "%~dp0build_uvm_dpi.bat"
if errorlevel 1 exit /b 1

if exist work rmdir /s /q work
vlib work
if errorlevel 1 ( echo [compile] ERROR: vlib work failed & exit /b 1 )

echo == [1/3] Accellera UVM 1.2 package source
vlog -sv -work work +incdir+"%UVM_SRC%" "%UVM_SRC%\uvm_pkg.sv" -l logs\vlog_uvm.log
if errorlevel 1 ( echo [compile] ERROR: UVM 1.2 compile failed. Read logs\vlog_uvm.log & exit /b 1 )

echo == [2/3] RTL
vlog -mfcu -work work %COVER_OPT% -f questa\win\rtl.f -l logs\vlog_rtl.log
if errorlevel 1 ( echo [compile] ERROR: RTL compile failed. Read logs\vlog_rtl.log & exit /b 1 )

rem -mfcu is required: interfaces live in $unit and are shared by package/top.
echo == [3/3] testbench
vlog -sv -mfcu -cuname i2c_uvm_tb -work work %COVER_OPT% +incdir+"%UVM_SRC%" +incdir+if +incdir+env +incdir+seq +incdir+test +incdir+sva +incdir+pkg ^
     -f questa\win\tb.f -l logs\vlog_tb.log
if errorlevel 1 (
    echo [compile] ERROR: TB compile failed. Read logs\vlog_tb.log
    exit /b 1
)

echo.
echo [compile] OK -- UVM 1.2, RTL, and testbench are compiled in work.
echo [compile] next: run.bat i2c_smoke_test 1
exit /b 0
