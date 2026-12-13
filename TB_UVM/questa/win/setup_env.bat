@echo off
rem ===========================================================================
rem  setup_env.bat -- find QuestaSim and the UVM 1.2 sources.
rem
rem  Called by the other .bat files:
rem      call "%~dp0setup_env.bat"
rem      if errorlevel 1 exit /b 1
rem
rem  Sets in the caller's environment:
rem      TB_ROOT      absolute path of TB_UVM
rem      QUESTA_HOME  install root, only if it had to be discovered
rem      UVM_SRC      folder with uvm_macros.svh  (used as +incdir+)
rem      UVM_PKG      folder with uvm_pkg.sv      (compiled when found)
rem      UVM_LIB_OPT  "-L mtiUvm" when there is no UVM source to compile
rem  Never changes the current directory.  Does not require a licence.
rem ===========================================================================
set "TB_ROOT=%~dp0..\.."
for %%I in ("%TB_ROOT%") do set "TB_ROOT=%%~fI"
set "UVM_SRC="
set "UVM_PKG="
set "UVM_LIB_OPT="

rem ---- 1. is vlog already on the PATH (QuestaSim shell, or a previous call)?
where vlog >nul 2>nul
if not errorlevel 1 goto :have_vlog

rem ---- 2. QUESTA_HOME set by the user?
if defined QUESTA_HOME if exist "%QUESTA_HOME%\win64\vlog.exe" set "PATH=%QUESTA_HOME%\win64;%PATH%"
where vlog >nul 2>nul
if not errorlevel 1 goto :have_vlog

rem ---- 3. the usual install locations
set "PROBE="
for /d %%D in ("C:\questasim64_*")            do if not defined PROBE call :probe "%%~D"
for /d %%D in ("C:\questa_*")                 do if not defined PROBE call :probe "%%~D"
for /d %%D in ("C:\questasim_*")              do if not defined PROBE call :probe "%%~D"
for /d %%D in ("%ProgramFiles%\questasim64_*") do if not defined PROBE call :probe "%%~D"
for /d %%D in ("%ProgramFiles%\questa*")      do if not defined PROBE call :probe "%%~D"

:have_vlog
where vlog >nul 2>nul
if errorlevel 1 (
    echo.
    echo [setup_env] ERROR: vlog.exe was not found.
    echo.
    echo   Either start a QuestaSim shell ^(Start menu ^> QuestaSim ^> QuestaSim ^),
    echo   or point QUESTA_HOME at the install, for example:
    echo       set QUESTA_HOME=C:\questasim64_2023.4
    echo       call compile.bat
    echo.
    exit /b 1
)

rem ---- 4. where is UVM 1.2?  Questa ships the sources in
rem         <install>\verilog_src\uvm-1.2\src  (10.7c and newer)
if defined QUESTA_HOME call :probe_uvm "%QUESTA_HOME%\verilog_src\uvm-1.2\src"
if not defined UVM_PKG for /f "delims=" %%V in ('where vlog 2^>nul') do call :probe_uvm "%%~dpV..\verilog_src\uvm-1.2\src"
if not defined UVM_PKG if defined QUESTA_HOME call :probe_uvm "%QUESTA_HOME%\..\verilog_src\uvm-1.2\src"
if not defined UVM_PKG for /d %%D in ("C:\questasim64_*") do call :probe_uvm "%%~D\verilog_src\uvm-1.2\src"

if defined UVM_PKG goto :summary
set "UVM_LIB_OPT=-L mtiUvm"
echo [setup_env] WARNING: uvm_pkg.sv not found -- falling back to the precompiled library ^(-L mtiUvm^).
echo [setup_env]          If vlog then complains about uvm_macros.svh, set UVM_SRC by hand:
echo [setup_env]              set UVM_SRC=C:\questasim64_xxxx.x\verilog_src\uvm-1.2\src

:summary
echo [setup_env] TB_ROOT     = %TB_ROOT%
if defined QUESTA_HOME echo [setup_env] QUESTA_HOME = %QUESTA_HOME%
if defined UVM_SRC     echo [setup_env] UVM sources = %UVM_SRC%
if defined UVM_LIB_OPT echo [setup_env] UVM library = mtiUvm ^(precompiled^)
exit /b 0

rem ---------------------------------------------------------------------------
:probe
if exist "%~1\win64\vlog.exe" (
    set "QUESTA_HOME=%~1"
    set "PATH=%~1\win64;%PATH%"
    set "PROBE=1"
    echo [setup_env] found QuestaSim: %~1
)
goto :eof

:probe_uvm
if exist "%~1\uvm_macros.svh" (
    set "UVM_SRC=%~1"
    if exist "%~1\uvm_pkg.sv" set "UVM_PKG=%~1"
)
goto :eof
