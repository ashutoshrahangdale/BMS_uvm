@echo off
rem ===========================================================================
rem  compile.bat [COVER] -- create work/, compile UVM + RTL + TB.
rem
rem      compile.bat            normal build
rem      compile.bat COVER      build with code coverage  (+cover=bcesxf)
rem
rem  Logs: logs\vlog_uvm.log  logs\vlog_rtl.log  logs\vlog_tb.log
rem  Existing work/ is deleted first: a stale library is the most common cause
rem  of "my edit did nothing".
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
if exist work rmdir /s /q work
vlib work
if errorlevel 1 ( echo [compile] ERROR: vlib work failed & exit /b 1 )

rem ---- 1. UVM 1.2 -----------------------------------------------------------
rem  Questa compiles UVM from source by default: no -L mtiUvm, no licence, and
rem  the same UVM the tests were written against (1.2, not 1.1d).
if defined UVM_PKG (
    echo == [1/3] UVM 1.2 from %UVM_PKG%
    vlog -sv -mfcu -work work +incdir+"%UVM_PKG%" "%UVM_PKG%\uvm_pkg.sv" -l logs\vlog_uvm.log
    if errorlevel 1 (
        echo [compile] ERROR: UVM compile failed.  Read logs\vlog_uvm.log
        echo [compile]        If it says "Failed to find uvm_pkg", the install has no
        echo [compile]        UVM sources; use a QuestaSim 10.7c+ install.
        exit /b 1
    )
) else (
    echo == [1/3] UVM 1.2: precompiled library mtiUvm
)

rem ---- 2. RTL (Verilog-2001 as delivered, unmodified) -----------------------
echo == [2/3] RTL
vlog -mfcu -work work %COVER_OPT% -f questa\win\rtl.f -l logs\vlog_rtl.log
if errorlevel 1 ( echo [compile] ERROR: RTL compile failed.  Read logs\vlog_rtl.log & exit /b 1 )

rem ---- 3. testbench ---------------------------------------------------------
rem  -mfcu is required: the five interfaces live in $unit and are used by the
rem  package and the top module, so they must share one compilation unit.
set "UVM_INCDIR="
if defined UVM_SRC set UVM_INCDIR=+incdir+"%UVM_SRC%"
echo == [3/3] testbench
vlog -sv -mfcu -cuname i2c_uvm_tb -work work %COVER_OPT% %UVM_LIB_OPT% %UVM_INCDIR% ^
     +incdir+if +incdir+env +incdir+seq +incdir+test +incdir+sva +incdir+pkg ^
     -f questa\win\tb.f -l logs\vlog_tb.log
if errorlevel 1 (
    echo [compile] ERROR: TB compile failed.  Read logs\vlog_tb.log
    echo [compile]        That log names the file, the line and the reason.
    exit /b 1
)

echo.
echo [compile] OK -- library work is ready.
echo [compile] next:  run.bat i2c_smoke_test 1        (batch)
echo [compile]        run.bat i2c_smoke_test 1 GUI    (waveforms)
exit /b 0
