<#
-------------------------------------------------------------------------------
 regress.ps1 -- run tests.list on QuestaSim and write a pass/fail summary.

   .\questa\win\regress.bat                  full 58-run matrix
   .\questa\win\regress.bat 5                force 5 seeds per test
   .\questa\win\regress.bat 1 200            every test at 200 MHz

 reads   tests.list          (name + "[n]" seed count)
 writes  logs\regress\<test>__seed<n>[_pclk<m>].log
         logs\regress_summary.csv   and a console table
 exit    number of failing runs (0 = clean)
-------------------------------------------------------------------------------
#>
param(
    [int] $Seeds = 0,        # 0 = use the seed count in tests.list
    [int] $Pclk  = 0,        # 0 = 100 MHz everywhere, plus the matrix sweeps
    [string] $Mode = ""     # COVER = save/merge UCDBs
)

$ErrorActionPreference = "Continue"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = (Resolve-Path (Join-Path $here "..\..")).Path
Set-Location $root

if (-not (Test-Path "work")) {
    Write-Host "[regress] no work library -- run questa\win\compile.bat first" -ForegroundColor Red
    exit 1
}
# Questa library internals vary by release; do not assume a private _lib path.
# Ask the simulator library browser whether this work library has our top.
$workUnits = & vdir -lib work 2>&1
if ($LASTEXITCODE -ne 0 -or (($workUnits | Out-String) -notmatch "i2c_tb_top")) {
    Write-Host "[regress] work library is not compiled with i2c_tb_top -- run questa\win\compile.bat first" -ForegroundColor Red
    exit 1
}
if (-not $env:UVM_DPI_LIB -or -not (Test-Path ($env:UVM_DPI_LIB + ".dll"))) {
    Write-Host "[regress] UVM 1.2 DPI DLL missing -- run questa\win\compile.bat first" -ForegroundColor Red
    exit 1
}
New-Item -ItemType Directory -Force -Path "logs\regress" | Out-Null
$coverage = ($Mode -ieq "COVER")
if ($coverage) {
    # A coverage regression is a fresh aggregate, never silently mixed with
    # databases left by an earlier invocation.
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue "logs\coverage_runs"
    New-Item -ItemType Directory -Force -Path "logs\coverage_runs" | Out-Null
    Write-Host "[regress] code coverage enabled; UCDBs -> logs\coverage_runs" -ForegroundColor Cyan
}

# ---- parse tests.list: "<name>   # [n] ..."  (lines starting with # are prose)
$tests = @()
foreach ($line in Get-Content "tests.list") {
    if ($line -match "^\s*#" -or $line -match "^\s*$") { continue }
    if ($line -match "^\s*(\S+)\s*(?:#\s*\[(\d+)\])?") {
        $n = 1
        if ($matches[2]) { $n = [int]$matches[2] }
        $tests += [pscustomobject]@{ Name = $matches[1]; Seeds = $n }
    }
}
if ($tests.Count -eq 0) { Write-Host "[regress] tests.list is empty" -ForegroundColor Red; exit 1 }

# ---- build the run list: every test x its seeds x the clock of the matrix
$runs = @()
foreach ($t in $tests) {
    $n = if ($Seeds -gt 0) { $Seeds } else { $t.Seeds }
    for ($s = 1; $s -le $n; $s++) {
        $runs += [pscustomobject]@{ Name = $t.Name; Seed = $s; Pclk = $Pclk }
    }
}
if ($Pclk -eq 0) {
    # the three extra clock points of docs/07_closure.md section 3
    $runs += [pscustomobject]@{ Name = "i2c_smoke_test";  Seed = 1; Pclk = 25 }
    $runs += [pscustomobject]@{ Name = "i2c_random_test"; Seed = 1; Pclk = 50 }
    $runs += [pscustomobject]@{ Name = "i2c_random_test"; Seed = 1; Pclk = 200 }
}

Write-Host ""
Write-Host ("[regress] {0} tests, {1} runs, QuestaSim {2}" -f $tests.Count, $runs.Count, (Get-Command vsim).Source) -ForegroundColor Cyan
Write-Host ""

$csv  = "logs\regress_summary.csv"
"test,seed,pclk_mhz,result,log" | Set-Content -Encoding ASCII $csv
$fail = 0
$i    = 0

foreach ($r in $runs) {
    $i++
    $tag = "$($r.Name)__seed$($r.Seed)"
    if ($r.Pclk -gt 0) { $tag = "$($tag)_pclk$($r.Pclk)" }
    $log = "logs\regress\$tag.log"

    $simArgs = @("-c", "-work", "work", "-sv_lib", $env:UVM_DPI_LIB, "-voptargs=+acc", "-suppress", "10587", "-l", $log,
                 "+UVM_TESTNAME=$($r.Name)", "-sv_seed", $r.Seed,
                 "+UVM_VERBOSITY=UVM_LOW")
    if ($r.Pclk -gt 0) { $simArgs += "+PCLK_MHZ=$($r.Pclk)" }
    $ucdb = $null
    if ($coverage) {
        $simArgs += "-coverage"
        # Use forward slashes in the Tcl command: backslashes can be consumed
        # as Tcl escapes. Register an on-exit save before running so it also
        # fires when UVM ends the simulation with $finish.
        $ucdb = "logs/coverage_runs/$tag.ucdb"
        $simArgs += @("-do", "coverage save -onexit $ucdb; run -all; quit -f", "work.i2c_tb_top")
    } else {
        $simArgs += @("-do", "run -all; quit -f", "work.i2c_tb_top")
    }

    & vsim @simArgs | Out-Null

    # pass/fail comes from the UVM report the base test prints, not from the
    # simulator exit code: UVM_ERROR does not make vsim fail.
    $txt = ""
    if (Test-Path $log) { $txt = Get-Content $log -Raw }
    $pass = ($txt -match " : PASS \(0 UVM_ERROR, 0 UVM_FATAL\)")
    if ($coverage) {
        $ucdbMissing = -not (Test-Path -LiteralPath $ucdb)
        if (-not $ucdbMissing) {
            $ucdbMissing = (Get-Item -LiteralPath $ucdb).Length -eq 0
        }
        if ($ucdbMissing) {
            $pass = $false
            Write-Host "[coverage] ERROR: expected UCDB was not created: $ucdb" -ForegroundColor Red
        }
    }
    $res  = if ($pass) { "PASS" } else { "FAIL" }
    if (-not $pass) { $fail++ }

    $colour = if ($pass) { "Green" } else { "Red" }
    $pclkTxt = if ($r.Pclk -gt 0) { "$($r.Pclk) MHz" } else { "100 MHz" }
    Write-Host ("[{0,3}/{1}] {2,-8} {3,-34} seed {4,-3} {5,-8} {6}" -f `
                $i, $runs.Count, $res, $r.Name, $r.Seed, $pclkTxt, "") -ForegroundColor $colour
    "$($r.Name),$($r.Seed),$($r.Pclk),$res,$log" | Add-Content -Encoding ASCII $csv
}

Write-Host ""
if ($fail -eq 0) {
    Write-Host ("[regress] ALL {0} RUNS PASSED" -f $runs.Count) -ForegroundColor Green
} else {
    Write-Host ("[regress] {0} of {1} runs FAILED -- see logs\regress_summary.csv" -f $fail, $runs.Count) -ForegroundColor Red
}
exit $fail
