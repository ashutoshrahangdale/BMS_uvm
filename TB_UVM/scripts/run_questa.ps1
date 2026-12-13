<#
-------------------------------------------------------------------------------
 run_questa.ps1 -- Windows entry point.  Kept so older bookmarks keep working.

 The real flow lives in questa\win and is documented in
 docs\08_questa_windows.md.  This script forwards to it:

   .\scripts\run_questa.ps1                              -> compile + smoke test
   .\scripts\run_questa.ps1 -Test i2c_reg_test -Seed 7
   .\scripts\run_questa.ps1 -Test i2c_smoke_test -Batch
   .\scripts\run_questa.ps1 -Regress                     -> the 58-run matrix

 Why a shim: compile.bat knows that UVM must be compiled from source, that the
 TB needs -mfcu, and how to find the UVM include directory.  Duplicating that
 in a second script is how the two drift apart.
-------------------------------------------------------------------------------
#>
param(
  [string]$Test  = "i2c_smoke_test",
  [int]   $Seed  = 1,
  [string]$QuestaHome = "",
  [switch]$Batch,
  [switch]$Cover,
  [switch]$Regress
)

$ErrorActionPreference = "Stop"
$win = Join-Path (Split-Path -Parent $PSScriptRoot) "questa\win"
if (-not (Test-Path $win)) { throw "questa\win not found next to scripts\" }
if ($QuestaHome -ne "") { $env:QUESTA_HOME = $QuestaHome }

if ($Regress) {
  & cmd /c "`"$win\regress.bat`""
  exit $LASTEXITCODE
}

& cmd /c "`"$win\compile.bat`" $(if ($Cover) { 'COVER' })"
if ($LASTEXITCODE -ne 0) { throw "compile failed -- see logs\vlog_tb.log" }

$mode = if ($Batch) { "BATCH" } else { "GUI" }
$cov  = if ($Cover) { "COVER" } else { "" }
& cmd /c "`"$win\run.bat`" $Test $Seed $mode 100 $cov"
exit $LASTEXITCODE
