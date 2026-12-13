@echo off
rem ===========================================================================
rem  setup_env.bat -- find QuestaSim and the Accellera UVM 1.2 source tree.
rem
rem  UVM is compiled from source into work. Do NOT use mtiUvm: on some Questa
rem  releases that name maps to built-in UVM 1.1d, which is not API compatible.
rem
rem  Sets in the caller's environment:
rem      TB_ROOT, QUESTA_HOME, UVM_SRC, UVM_DPI_LIB
rem  Optional overrides:
rem      QUESTA_HOME, UVM_SRC, UVM_DPI_LIB, UVM_DPI_COMPILER
rem ===========================================================================
set "TB_ROOT=%~dp0..\.."
for %%I in ("%TB_ROOT%") do set "TB_ROOT=%%~fI"

rem ---- Locate Questa; preserve an explicit QUESTA_HOME.
set "PROBE="
if defined QUESTA_HOME if exist "%QUESTA_HOME%\win64\vlog.exe" set "PATH=%QUESTA_HOME%\win64;%PATH%"
where vlog >nul 2>nul
if errorlevel 1 (
    for /d %%D in ("C:\questasim64_*")            do if not defined PROBE call :probe "%%~D"
    for /d %%D in ("C:\questa_*")                 do if not defined PROBE call :probe "%%~D"
    for /d %%D in ("C:\questasim_*")              do if not defined PROBE call :probe "%%~D"
    for /d %%D in ("%ProgramFiles%\questasim64_*") do if not defined PROBE call :probe "%%~D"
    for /d %%D in ("%ProgramFiles%\questa*")      do if not defined PROBE call :probe "%%~D"
)
where vlog >nul 2>nul
if errorlevel 1 (
    echo [setup_env] ERROR: vlog.exe was not found. Start a QuestaSim shell or set QUESTA_HOME.
    exit /b 1
)

rem Derive the install root when Questa was supplied on PATH.
if not defined QUESTA_HOME for /f "delims=" %%V in ('where vlog 2^>nul') do if not defined QUESTA_HOME set "QUESTA_HOME=%%~dpV.."
for %%I in ("%QUESTA_HOME%") do set "QUESTA_HOME=%%~fI"
if not defined MTI_HOME set "MTI_HOME=%QUESTA_HOME%"

rem ---- Locate the actual UVM 1.2 package sources. Never silently fall back to mtiUvm.
if defined UVM_SRC if exist "%UVM_SRC%\uvm_pkg.sv" goto :uvm_found
set "UVM_SRC="
if exist "%QUESTA_HOME%\verilog_src\uvm-1.2\src\uvm_pkg.sv" set "UVM_SRC=%QUESTA_HOME%\verilog_src\uvm-1.2\src"
if not defined UVM_SRC if exist "%QUESTA_HOME%\..\verilog_src\uvm-1.2\src\uvm_pkg.sv" set "UVM_SRC=%QUESTA_HOME%\..\verilog_src\uvm-1.2\src"
if not defined UVM_SRC (
    echo [setup_env] ERROR: UVM 1.2 sources were not found under %QUESTA_HOME%\verilog_src\uvm-1.2\src.
    echo [setup_env] Set UVM_SRC to a directory containing uvm_pkg.sv and uvm_macros.svh.
    exit /b 1
)
:uvm_found
for %%I in ("%UVM_SRC%") do set "UVM_SRC=%%~fI"
echo [setup_env] checking UVM sources: %UVM_SRC%
if not exist "%UVM_SRC%\uvm_macros.svh" (
    echo [setup_env] ERROR: UVM_SRC must contain uvm_macros.svh: %UVM_SRC%
    exit /b 1
)
if not exist "%UVM_SRC%\macros\uvm_version_defines.svh" (
    echo [setup_env] ERROR: cannot confirm UVM version under %UVM_SRC%.
    exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -Command "$defs = Get-Content -Raw -LiteralPath '%UVM_SRC%\macros\uvm_version_defines.svh'; if ($defs -notmatch '(?m)^\s*`define\s+UVM_MAJOR_REV\s+1(?:\s|$)' -or $defs -notmatch '(?m)^\s*`define\s+UVM_MINOR_REV\s+2(?:\s|$)') { exit 1 }"
if errorlevel 1 ( echo [setup_env] ERROR: UVM_SRC is not Accellera UVM 1.2. & exit /b 1 )

rem The UVM 1.2 DPI shared library must be built from these same sources.
rem UVM_DPI_LIB is passed to vsim without the .dll suffix.
if not defined UVM_DPI_LIB (
    set "UVM_DPI_LIB=%TB_ROOT%\lib\uvm_dpi"
    set "UVM_DPI_LIB_DEFAULT=1"
)
if not defined UVM_DPI_COMPILER if exist "%QUESTA_HOME%\gcc-4.2.1-mingw32vc9\bin\g++.exe" set "UVM_DPI_COMPILER=%QUESTA_HOME%\gcc-4.2.1-mingw32vc9\bin\g++.exe"

echo [setup_env] TB_ROOT     = %TB_ROOT%
echo [setup_env] QUESTA_HOME = %QUESTA_HOME%
echo [setup_env] UVM 1.2     = %UVM_SRC%
echo [setup_env] UVM DPI DLL = %UVM_DPI_LIB%.dll
exit /b 0

:probe
if exist "%~1\win64\vlog.exe" (
    set "QUESTA_HOME=%~1"
    set "PATH=%~1\win64;%PATH%"
    set "PROBE=1"
    echo [setup_env] found QuestaSim: %~1
)
goto :eof
