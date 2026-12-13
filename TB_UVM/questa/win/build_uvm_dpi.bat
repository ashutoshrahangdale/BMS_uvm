@echo off
rem ===========================================================================
rem  Build the UVM 1.2 DPI DLL from the exact source tree used for uvm_pkg.sv.
rem  Override UVM_DPI_COMPILER (g++) or UVM_DPI_LIB (library path sans .dll).
rem ===========================================================================
setlocal
call "%~dp0setup_env.bat"
if errorlevel 1 exit /b 1

if not defined UVM_DPI_COMPILER (
    where g++ >nul 2>nul
    if not errorlevel 1 set "UVM_DPI_COMPILER=g++"
)
if not defined UVM_DPI_COMPILER (
    if not defined UVM_DPI_LIB_DEFAULT if exist "%UVM_DPI_LIB%.dll" (
        echo [uvm-dpi] Using explicitly configured DPI library: %UVM_DPI_LIB%.dll
        exit /b 0
    )
    echo [uvm-dpi] ERROR: no compatible C++ compiler was found.
    echo [uvm-dpi] Set UVM_DPI_COMPILER to a Questa-compatible g++ executable, or set
    echo [uvm-dpi] UVM_DPI_LIB to an existing UVM 1.2 DPI DLL built from this UVM source tree.
    exit /b 1
)
if not exist "%UVM_SRC%\dpi\uvm_dpi.cc" (
    echo [uvm-dpi] ERROR: %UVM_SRC% does not contain dpi\uvm_dpi.cc
    exit /b 1
)

for %%I in ("%UVM_DPI_LIB%") do set "UVM_DPI_STEM=%%~fI"
for %%I in ("%UVM_DPI_STEM%\..") do set "UVM_DPI_DIR=%%~fI"
if not exist "%UVM_DPI_DIR%" mkdir "%UVM_DPI_DIR%"

set "MTI_PLI="
if exist "%QUESTA_HOME%\win64\mtipli.dll" set "MTI_PLI=%QUESTA_HOME%\win64\mtipli.dll"
if not defined MTI_PLI if exist "%QUESTA_HOME%\win32\mtipli.dll" set "MTI_PLI=%QUESTA_HOME%\win32\mtipli.dll"
if not defined MTI_PLI (
    echo [uvm-dpi] ERROR: mtipli.dll was not found under %QUESTA_HOME%\win64 or win32.
    exit /b 1
)

echo [uvm-dpi] Building %UVM_DPI_STEM%.dll from UVM 1.2 sources...
rem -x c applies to subsequent files until reset. Reset before passing mtipli.dll,
rem or GCC tries to parse that binary DLL as C source (the reported stray-byte errors).
"%UVM_DPI_COMPILER%" -g -DQUESTA -W -shared -Bsymbolic ^
    -I"%QUESTA_HOME%\include" -x c "%UVM_SRC%\dpi\uvm_dpi.cc" -x none ^
    -o "%UVM_DPI_STEM%.dll" "%MTI_PLI%" -lregex
if errorlevel 1 (
    echo [uvm-dpi] ERROR: DPI build failed. Check compiler architecture and Questa include/library paths.
    exit /b 1
)
if not exist "%UVM_DPI_STEM%.dll" (
    echo [uvm-dpi] ERROR: compiler returned success but DLL was not created.
    exit /b 1
)
echo [uvm-dpi] OK
exit /b 0
