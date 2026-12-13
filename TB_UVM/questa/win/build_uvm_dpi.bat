@echo off
rem ===========================================================================
rem  Build the UVM 1.2 DPI DLL from the exact source tree used for uvm_pkg.sv.
rem  Override UVM_DPI_COMPILER (C++11-capable g++) or UVM_DPI_LIB (path sans .dll).
rem ===========================================================================
setlocal
call "%~dp0setup_env.bat"
if errorlevel 1 exit /b 1

rem Prefer a user-installed modern compiler on PATH; Questa's legacy bundled
rem GCC 4.2.1 does not provide the C++11 std::regex implementation used here.
if not defined UVM_DPI_COMPILER (
    for /f "delims=" %%G in ('where g++ 2^>nul') do if not defined UVM_DPI_COMPILER set "UVM_DPI_COMPILER=%%G"
)
if not defined UVM_DPI_COMPILER (
    if not defined UVM_DPI_LIB_DEFAULT if exist "%UVM_DPI_LIB%.dll" (
        echo [uvm-dpi] Using explicitly configured DPI library: %UVM_DPI_LIB%.dll
        exit /b 0
    )
    echo [uvm-dpi] ERROR: no C++ compiler was found.
    echo [uvm-dpi] Install a C++11-capable MinGW g++, or set UVM_DPI_COMPILER.
    echo [uvm-dpi] Alternatively set UVM_DPI_LIB to an existing matching UVM 1.2 DPI DLL.
    exit /b 1
)
if not exist "%UVM_SRC%\dpi\uvm_dpi.cc" (
    echo [uvm-dpi] ERROR: %UVM_SRC% does not contain dpi\uvm_dpi.cc
    exit /b 1
)
if not exist "%~dp0compat\regex.h" (
    echo [uvm-dpi] ERROR: bundled regex compatibility header is missing.
    exit /b 1
)

for %%I in ("%UVM_DPI_LIB%") do set "UVM_DPI_STEM=%%~fI"
for %%I in ("%UVM_DPI_STEM%\..") do set "UVM_DPI_DIR=%%~fI"
if not exist "%UVM_DPI_DIR%" mkdir "%UVM_DPI_DIR%"
set "UVM_DPI_OBJ_DIR=%UVM_DPI_DIR%\uvm_dpi_obj"
if not exist "%UVM_DPI_OBJ_DIR%" mkdir "%UVM_DPI_OBJ_DIR%"

set "MTI_PLI="
set "MTI_ARCH="
if exist "%QUESTA_HOME%\win64\mtipli.dll" (
    set "MTI_PLI=%QUESTA_HOME%\win64\mtipli.dll"
    set "MTI_ARCH=i386:x86-64"
)
if not defined MTI_PLI if exist "%QUESTA_HOME%\win32\mtipli.dll" (
    set "MTI_PLI=%QUESTA_HOME%\win32\mtipli.dll"
    set "MTI_ARCH=i386"
)
if not defined MTI_PLI (
    echo [uvm-dpi] ERROR: mtipli.dll was not found under %QUESTA_HOME%\win64 or win32.
    exit /b 1
)

echo [uvm-dpi] Compiler: %UVM_DPI_COMPILER%
echo [uvm-dpi] Building UVM 1.2 DPI objects with the bundled POSIX-regex shim...
"%UVM_DPI_COMPILER%" -g -DQUESTA -W -fPIC -I"%~dp0compat" -I"%QUESTA_HOME%\include" -x c -c "%UVM_SRC%\dpi\uvm_dpi.cc" -o "%UVM_DPI_OBJ_DIR%\uvm_dpi.o"
if errorlevel 1 (
    echo [uvm-dpi] ERROR: UVM DPI C compilation failed. Confirm compiler architecture and Questa include paths.
    exit /b 1
)
"%UVM_DPI_COMPILER%" -std=c++11 -g -W -fPIC -I"%~dp0compat" -c "%~dp0compat\regex_compat.cpp" -o "%UVM_DPI_OBJ_DIR%\regex_compat.o"
if errorlevel 1 (
    echo [uvm-dpi] ERROR: regex shim needs a C++11-capable compiler.
    echo [uvm-dpi] Set UVM_DPI_COMPILER to a compatible MinGW g++ executable.
    exit /b 1
)
"%UVM_DPI_COMPILER%" -std=c++11 -g -W -fPIC -c "%~dp0compat\uvm_report_bridge.cpp" -o "%UVM_DPI_OBJ_DIR%\uvm_report_bridge.o"
if errorlevel 1 (
    echo [uvm-dpi] ERROR: could not compile the Questa UVM report callback bridge.
    exit /b 1
)

rem GNU ld needs an import library; passing Questa's PE DLL directly is not
rem portable across MinGW releases. Generate a GNU import library from exports.
where gendef >nul 2>nul
if errorlevel 1 (
    echo [uvm-dpi] ERROR: gendef was not found on PATH.
    echo [uvm-dpi] Install the MSYS2 UCRT64 tools package or add gendef.exe to PATH.
    exit /b 1
)
where dlltool >nul 2>nul
if errorlevel 1 (
    echo [uvm-dpi] ERROR: dlltool was not found on PATH. Install MSYS2 binutils.
    exit /b 1
)
pushd "%UVM_DPI_OBJ_DIR%"
gendef "%MTI_PLI%"
if errorlevel 1 (
    popd
    echo [uvm-dpi] ERROR: could not read exports from %MTI_PLI%.
    exit /b 1
)
if not exist "mtipli.def" (
    popd
    echo [uvm-dpi] ERROR: gendef did not create mtipli.def.
    exit /b 1
)
echo [uvm-dpi] Generating %MTI_ARCH% import library for mtipli.dll...
dlltool --machine %MTI_ARCH% --dllname mtipli.dll --def mtipli.def --output-lib libmtipli.a
if errorlevel 1 (
    popd
    echo [uvm-dpi] ERROR: failed to create a GNU import library for mtipli.dll.
    exit /b 1
)
popd

rem -Bsymbolic is an ELF linker option; on GCC, -B instead selects a tool prefix.
"%UVM_DPI_COMPILER%" -shared -static-libgcc -static-libstdc++ -o "%UVM_DPI_STEM%.dll" ^
    "%UVM_DPI_OBJ_DIR%\uvm_dpi.o" "%UVM_DPI_OBJ_DIR%\regex_compat.o" "%UVM_DPI_OBJ_DIR%\uvm_report_bridge.o" "%UVM_DPI_OBJ_DIR%\libmtipli.a"
if errorlevel 1 (
    echo [uvm-dpi] ERROR: DPI DLL link failed using the generated mtipli import library.
    echo [uvm-dpi] See the linker messages above; verify compiler and Questa architectures match.
    exit /b 1
)
if not exist "%UVM_DPI_STEM%.dll" (
    echo [uvm-dpi] ERROR: compiler returned success but DLL was not created.
    exit /b 1
)

echo [uvm-dpi] OK
exit /b 0
