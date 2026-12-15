# BMS I2C IP — UVM 1.2 verification environment

Verification environment for `i2c_apb_top`: an APB4-programmed I2C IP that
implements **both** a controller (master) and a target (slave) in one block,
with 4 × 64-deep FIFOs, 15 interrupt sources, DMA requests, clock stretching,
programmable timing, a glitch filter, multi-controller arbitration and bus
recovery. All RTL, testbench sources, scripts, and the design guide are tracked
in this repository; there is no separate source archive or upload step.

* RTL: Verilog-2001, 9 files, 3,182 lines — supplied by the project, unmodified.
* TB: SystemVerilog + UVM 1.2. QuestaSim is the primary target; VCS is supported.
* **Status:** Source delivery is complete: the UVM agents, RAL, reference models, scoreboard,
  coverage, assertions, virtual sequences, and 37 tests are included. The user guide is checked in
  and cross-referenced against the RTL (`docs/04_guide_crosscheck.md`). The RTL-only prechecks
  report 56 checks passing and the current static consistency checker reports 252 checks passing. The project owner has supplied QuestaSim 2024.1 logs showing successful UVM/RTL/testbench compilation and `i2c_gc_10bit_test` passing seeds 1–5. The full regression and coverage closure remain pending; see `docs/03_validation_log.md` §V17 and `docs/07_closure.md` §6–7.

## Read these first (in this order)

| Document | Why |
|---|---|
| `docs/01_rtl_analysis.md` | The RTL truth: 36 registers with exact fields/bits/reset/side effects, both FSMs, the 4 FIFOs, 12 verified observations, 10 extra findings, open questions |
| `docs/02_verification_plan.md` | Architecture diagrams, component ownership, 3 test topologies, 3-stage checking strategy, feature→test map |
| `docs/03_validation_log.md` | Exactly what was executed here and what was not (no UVM simulator in this sandbox; the RTL *was* simulated) |
| `docs/06_env.md` | Reference models, the three scoreboard stages, what each stage checks and excludes, coverage groups, environment wiring, known limits |
| `docs/07_closure.md` | The 37 tests and what each proves, the 58-run matrix, how to read a failure, the coverage report template, the sign-off checklist, and the limits of this delivery |
| `docs/08_questa_windows.md` | Running it on Windows: the 5 commands, why `-mfcu` and a from-source UVM, the exact pass criterion, and a troubleshooting table of the errors the first compile is likely to raise |
| `docs/05_ral.md` | The register abstraction layer: 36-register/107-field table, access semantics, exclusion rationale, mask derivation, adapter rationale, backdoor policy, what the RAL cannot express |
| `docs/04_guide_crosscheck.md` | User guide vs. RTL: 36-register comparison, the twelve §31 observations with verdicts and simulation evidence, 6 new findings, timing measurements, test/coverage reconciliation |
| `docs/00_manifest.md` | File manifest and the batch plan |

## Quick start on Windows + QuestaSim (the usual case)

```bat
cd TB_UVM
run_windows.bat                          :: compile everything + i2c_smoke_test
run_windows.bat i2c_reg_test 7           :: any test from tests.list
run_windows.bat i2c_target_test 3 GUI    :: same, with waves and a saved layout
questa\win\regress.bat                   :: all 37 tests, 58 runs -> logs\regress_summary.csv
questa\win\coverage.bat                  :: coverage reports (after compile.bat COVER + a COVER run)
```

`run_windows.bat` and everything under `questa\win\` discover QuestaSim and
compile the installed Accellera UVM 1.2 package source plus its matching DPI
DLL. They intentionally do not use `mtiUvm`, which can resolve to UVM 1.1d
(e.g. Questa 2024.1), and decide PASS/FAIL from the UVM report line rather than
from `vsim`'s exit code. A compatible C++ compiler is required to build the DPI
DLL unless `UVM_DPI_LIB` points to an existing UVM 1.2 DLL. Full manual,
troubleshooting table and expected first-run errors:
**`docs/08_questa_windows.md`** (one-page version:
`questa\win\README.txt`).

## Quick start — no UVM, no licence needed

Three directed Verilog testbenches pin the behaviours the UVM environment models. They run on the supplied
RTL with Icarus Verilog and take about a second:

```bash
./scripts/precheck/run_precheck.sh      # 56 checks, 0 errors; writes logs/
```

They cover the register map and reset values, the `PSTRB`/decode `PSLVERR` rules, an end-to-end loopback
write and read (FMT → bus → ACQ/RX), the FIFO side-effect latency, and the NACK-halt recovery sequence.
If one of these fails, nothing above it can be trusted.

## Quick start (QuestaSim)

```bash
# batch run, one test
make compile
make run UVM_TEST=i2c_smoke_test SEED=1

# GUI with waves (adds the whole hierarchy; probes are a separate wave group)
make gui UVM_TEST=i2c_reg_test

# VCD for gtkwave (no GUI needed)
make vocd UVM_TEST=i2c_apb_err_test
gtkwave waves/i2c_tb.vcd

# regression: every test in tests.list × 5 seeds
make regress NSEEDS=5

# code coverage
make clean && make compile COVER=1 && make regress && make coverage
```

Windows (PowerShell):
```powershell
.\scripts\run_questa.ps1 -Test i2c_reg_test -Seed 7          # GUI
.\scripts\run_questa.ps1 -Test i2c_reg_test -Batch -Cover    # headless
```

VCS:
```bash
./scripts/run_vcs.sh i2c_smoke_test 1
./scripts/regress_vcs.sh 5
```

Static checks (no simulator needed, works anywhere):
```bash
python3 scripts/check_consistency.py
```

## Directory layout

```
TB_UVM/
├── rtl/                    DUT (as supplied; i2c_core.v.orig excluded)
├── if/                     apb_if, i2c_if, i2c_ctrl_if, i2c_probe_if, i2c_reset_if
├── env/                    agents, RAL, models, scoreboard, coverage
├── seq/                    APB, controller, target, and virtual sequences
├── test/                   UVM tests
├── sva/                    assertion modules + bind files
├── pkg/i2c_uvm_pkg.sv      the only compilation package
├── top/i2c_tb_top.sv       clock/reset, interfaces, DUT, run_test
├── scripts/                run + regression + static checks
├── docs/                   analysis, plan, validation log, manifest
├── rtl.f  tb.f  tests.list  Makefile  README.md
```

## What the environment verifies, and how

Three **independent** stimulus owners so that controller and target can each be
exercised without the other:

| Mode | DUT role | External driver | `CTRL` value |
|---|---|---|---|
| `MODE_CTRL_ONLY` | controller | `i2c_target_agent` answers | `ENABLEHOST=1` |
| `MODE_TGT_ONLY` | target | `i2c_controller_agent` drives | `ENABLETARGET=1` |
| `MODE_LOOPBACK` | both | nobody (`LLPBK=1`) | both `=1` |

Three checking stages, never "two copies of the same output":
1. **APB + FIFO reference models** — predicted FIFO levels/contents vs
   `HOST_FIFO_STATUS`/`TARGET_FIFO_STATUS`/`STATUS` and vs data read back.
2. **Controller end-to-end** — decode consumed FMT entries into expected bus
   symbols; match against the bus monitor.
3. **Target end-to-end** — the target model checks address/ACK behaviour from
   the bus; the target responder sequence checks received RX bytes and the normal
   ACQ START/address/data/STOP entries against `ACQDATA` reads.

## Non-obvious RTL behaviour the environment encodes

These are RTL facts, verified in `docs/01_rtl_analysis.md`. Do not "fix" the TB
to make them go away:

1. Register side effects appear **two cycles after** the APB access-phase edge (one register stage for
   the APB write pulse, one for the FIFO pointer). A register *read* issued in the next cycle still sees
   the old level — measured, see `docs/04_guide_crosscheck.md` §5 (N4).
2. `PADDR[11:8] != 0` raises `PSLVERR` **and still performs the access**.
3. Partial `PSTRB` writes **clear** unstrobed lanes; `FDATA`/`TXDATA` push even
   with `PSTRB == 0`.
4. Misaligned addresses are **silently aliased**, no error.
5. `PREADY` is tied high; `PRDATA`/`PSLVERR` are combinational.
6. Reads of an empty `RDATA`/`ACQDATA` return **X** (FIFO memory is uninitialised)
   — excluded from the "PRDATA known" assertion, tracked as an X-hazard.
7. FMT/TX FIFO overflow is **silent** (no interrupt, no flag); ACQ-full drops
   STOP/NACK annotation entries.
8. `TIMEOUT_CTRL.EN/VAL` is shared by controller stretch timeout, controller bus
   timeout and stuck-low detection; `HOST_TIMEOUT_CTRL` is shared by bus-idle and
   target host-inactivity timeout.
9. TX data is **prefetched** on host ACK (depth 1) — pop the TX model on ACK.
10. An FMT entry without `START` on an idle bus generates raw clocks with **no
    START condition** (design-bug candidate, guide §31 O9).
11. **The address entry of a read must carry `READB = 0`** — the R/W bit lives in `FBYTE`, and a `READB`
    bit on the `START` entry makes the controller release SDA for the whole address byte (bus reads
    `0xFF`, address NACKed, controller halts). Measured; guide §8.3 is correct but its field table is
    ambiguous (finding N1).
12. **Only the last data entry of a write carries `STOP`.** An earlier `STOP` closes the transaction and
    the following entry becomes raw clocks.
13. **Timing registers reset to 0 and zero is not usable:** 1-cycle phases cannot be followed by the
    3-cycle input synchroniser, so the *first* non-loopback transfer raises `ARBITRATION_LOST` +
    `scl/sda_interference`. Program `TIMING0..4` (`max(TLOW+T_F,THD_DAT+TSU_DAT) ≥ 4`, `THIGH+T_R ≥ 4`)
    before enabling the controller. Loopback hides this because it bypasses the synchroniser (O10).
14. **A NACK halt does not clear by itself:** `HOSTIDLE` stays 0 until a new FMT entry arrives. Close the
    transfer with `FMTRST` → W1C `CONTROLLER_EVENTS` → one `{NAKOK, STOP, byte}` entry (N2/N3).

## Debugging

* **Transaction log:** every monitor prints at `UVM_HIGH`; run with
  `+UVM_VERBOSITY=UVM_HIGH` to see the APB trace.
* **Waves:** `make gui` adds `sim:/i2c_tb_top/{apb,i2c,ctl,prb}/*`. The probe
  wave group (`prb/*`) carries FIFO levels, both FSM states and the filtered bus
  inputs — the fastest way to see *why* a bus symbol was (not) produced.
* **Nothing on the bus?** Check `CTRL.ENABLEHOST/ENABLETARGET`, `BUSY` via
  `STATUS`, and that `FMT`/`TX` were actually pushed (a full FIFO silently drops).
* **Controller stuck idle?** `CONTROLLER_EVENTS` (0x78) is probably non-zero —
  `controller_halt` blocks the FSM until the bits are W1C'd.
* **Target not responding?** `TARGET_ID.MASKx == 0` *disables* that address.

## Requirements

* QuestaSim with the Accellera UVM 1.2 source tree and matching DPI library;
  compile UVM from source (do not rely on version-ambiguous `mtiUvm`).
  Windows also needs a compatible C++ compiler unless `UVM_DPI_LIB` is supplied.
  `+UVM_TESTNAME` and `-sv_seed` are used as shipped.
* Or VCS with `-ntb_opts uvm-1.2`.
* GNU make, bash for the regression scripts (Windows: use the `.ps1`).

## Known open items

Detailed status in `docs/04_guide_crosscheck.md` §11.

1. **UVM layer not yet compiled or simulated in this delivery environment.** RTL-only prechecks and
   the static consistency checks have been run, but they do not replace a Questa/VCS compile and run.
   Use the bring-up order in `docs/02_verification_plan.md` §9; record simulator results in
   `docs/03_validation_log.md` and complete the sign-off items in `docs/07_closure.md` §6.
2. **Design-bug candidates for the RTL owner** — O5 (ACQ-full loses the STOP/NACK entry),
   O9 (raw clocks without START), O10 (zero timing registers unusable), plus `01_rtl_analysis.md` F1–F10.
   Each is tested as-implemented and tagged, never silently corrected.
3. **The guide's directed TB was not included with the supplied sources**, so its 24 tests could not be
   re-run and were not reused.
