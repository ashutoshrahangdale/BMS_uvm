# File manifest and delivery batches

**Rule:** a file appears in `Delivered` only if it exists on disk, is complete,
and references only other files that exist. Nothing in this tree is a stub.
Pending files do not exist yet and the package does not `include` them, so the
tree is always self-consistent.

**Current status: all five source-delivery batches are present.** The tree includes the RTL,
interfaces, agents, RAL, reference models, scoreboard, coverage, assertions, virtual sequences,
37 tests, scripts, and documentation. The current static consistency checker reports 252 checks passing; the repository contains an earlier RTL-only precheck log reporting 56 checks passing. Since that initial manifest, the project owner supplied QuestaSim 2024.1 evidence: UVM 1.2/RTL/TB compilation passed and `i2c_gc_10bit_test` passed seeds 1–5. Full regression and coverage closure remain pending; see `docs/03_validation_log.md` §V17 and the generated BMS PDFs.

## Delivered — Batch 1/5 — analysis, architecture, pin layer, APB4 agent

| Path | Lines | Contents |
|---|---|---|
| `docs/01_rtl_analysis.md` | 435 | Phase 0: hierarchy, ports, 36 registers with fields/bits/reset/side effects, interrupt map, 4 FIFOs, both FSMs, timing model, discrepancy tables, 10 open questions |
| `docs/02_verification_plan.md` | 181 | Phase 1: Mermaid diagrams, component ownership, 3 topologies, 3-stage checking, feature→test map |
| `docs/03_validation_log.md` | see §Validation | Exactly what was executed (V1–V7) and what was not |
| `if/apb_if.sv` | 96 | APB4 interface, master/monitor clocking blocks, 5 protocol assertions |
| `if/i2c_if.sv` | 175 | open-drain wired-AND bus model, 4 participants, glitch + stuck-low injection |
| `if/i2c_ctrl_if.sv` | 57 | `intr_o[14:0]`, `intr_combined_o`, DMA reqs, 5 assertions |
| `if/i2c_probe_if.sv` | 79 | internal probes + FIFO-level / FSM-legality assertions |
| `if/i2c_reset_if.sv` | 47 | sync/async reset control |
| `env/i2c_uvm_types.svh` | 169 | 36 offsets, IRQ map + event/status split, FMT/ACQ encodings, symbol & filter enums |
| `env/apb_seq_item.svh` … `env/apb_agent.svh` | 344 | complete APB4 agent |
| `sva/i2c_apb_sva.sv`, `sva/i2c_apb_bind.sv` | 199 | 16 APB assertions + 6 covers bound into the DUT |

## Delivered — Batch 2/5 — I2C bus layer

| Path | Lines | Contents |
|---|---|---|
| `env/i2c_item.svh` | 182 | `i2c_item` (decoded symbol), `i2c_xfer` (controller request), `i2c_tgt_cmd` (target command) |
| `env/i2c_agent_cfg.svh` | 69 | `i2c_ctrl_cfg` (bus timing in pclk cycles), `i2c_tgt_cfg` (address/mask, ACK policy, stretch) |
| `env/i2c_sequencers.svh` | 11 | `i2c_sequencer_xfer`, `i2c_sequencer_tgt` typedefs |
| `env/i2c_controller_agent.svh` | 321 | external controller BFM: START/RSTART/STOP, 7-bit + 10-bit, write/read, ACK/NACK control, no-STOP abandon, **stretch-aware** (every SCL release waits for the observed high and measures the stall) |
| `env/i2c_target_agent.svh` | 353 | reactive external target FSM: address match/mask, ACK/NACK policy incl. NACK-after-N, read queue, data-ACK tracking, clock stretching, general call; publishes everything it did |
| `env/i2c_bus_monitor.svh` | 186 | passive decoder of the RESOLVED wired-AND bus: START/RSTART/STOP/ADDR/DATA/ACK/NACK/stretch + SCL high/low statistics |
| `env/i2c_probe_monitor.svh` | 103 | optional internal monitor: FIFO levels/flags, both FSM states, `bus_free` |
| `seq/i2c_controller_sequences.svh` | 210 | 8 controller sequences (write, read, write-read w/ repeated START, restart, abandon, addr-NACK, 10-bit, random) |
| `seq/i2c_target_sequences.svh` | 105 | target policy/data sequences (load TX, NACK-all, stretch, clear) |
| `sva/i2c_bus_sva.sv`, `sva/i2c_bus_bind.sv` | 127 | 10 pad/bus assertions (open-drain contract, OVRD > recovery > wired-AND, LLPBK, bus-free) + 8 covers |

## Delivered — Guide analysis and RTL precheck (2026-11-30)

| Path | Lines | Contents |
|---|---|---|
| `docs/i2c_apb_ip_user_guide.pdf` | 41 pp. | The user-uploaded guide, stored with the project for traceability |
| `docs/04_guide_crosscheck.md` | ~330 | Guide §1–§44 vs. RTL: 36-register table, 15-bit interrupt map, the twelve §31 observations with verdicts + simulation evidence, six new findings (N1–N6), timing formula measurement, test/coverage reconciliation, closure of Q1–Q10 |
| `scripts/precheck/run_precheck.sh` | 30 | Re-runs the three RTL-only testbenches with Icarus (`iverilog`/`vvp`), no UVM needed |
| `scripts/precheck/tb_guide_check.v` | 165 | 26 checks: reset map, `PSTRB`, decode, `PADDR[11:8]`, aliasing, WO/RO, intr masking |
| `scripts/precheck/tb_loopback.v` | 155 | 19 checks: end-to-end write/read through FMT → bus → ACQ/RX, X-on-empty |
| `scripts/precheck/tb_latency.v` | 155 | 11 checks: FIFO side-effect latency, NACK halt, recovery sequence, read alias |
| `docs/logs/tb_*.log` | — | Captured output of the last precheck run (56 checks, 0 errors) |

## Delivered — Batch 3/5 — RAL

| File | Contents |
|------|----------|
| `env/i2c_ral_policy.svh` | `i2c_ral_policy`: `no_reg_tests` (11), `no_bit_bash` (20), `no_reset_read` (2), `bd_poke_ok` (17), `bd_peek_ok` (1), `plain_rw` (16), `writable_mask()` / `readable_mask()` for 17 + 29 registers, `init()` / `list2str()` / `in_list()`. |
| `env/i2c_reg_model.svh` | `i2c_reg` (adds `add_field_ext()` + per-field HDL path table), `i2c_reg_block` (36 registers, 107 fields, named field handles, `expected_reset()`, `addr_of()`, `full_field_path()`, `reset_mirrors()`, `count_fields()`). 45 backdoor slices, root `i2c_tb_top.dut`. |
| `env/i2c_reg_adapter.svh` | `i2c_reg_adapter` (APB4, byte enables, O1/O2 encoding, `num_writes/num_reads/num_slverr/num_partial_strb`, `report_stats()`), `i2c_reg_predictor` with `bind_to()`. |
| `seq/i2c_reg_sequences.svh` | `i2c_ral_base_seq` + 8 sequences: model check, reset values, mirror, bit bash, PSTRB (raw APB), W1C/interrupt, access policy, backdoor peek/poke. |
| `docs/05_ral.md` | This layer's own document: register table, access semantics, exclusion rationale, mask derivation, adapter rationale, backdoor policy, what the RAL cannot express. |

Decisions from `docs/04_guide_crosscheck.md` as implemented:

* **Adapter** reports the `PWDATA & wmask` value with all lanes enabled, because the DUT stores
  `wdata = pwdata & wmask` (O1, **[SIM]** `TIMING0` `0x000C000C`+`PSTRB=0001` → `0x0000_000C`).
  `i2c_ral_strobe_seq` walks all 16 strobe values on every `plain_rw` register and then requires the
  predictor mirror to equal the hardware.
* **`PSLVERR` never becomes `UVM_NOT_OK`**: the RTL performs the access *and* raises `PSLVERR` (O2),
  so the adapter always returns `UVM_IS_OK` and counts errors in `num_slverr`; the APB scoreboard owns
  that verdict.
* **Volatile / no-predict**: `RDATA`, `ACQDATA`, `ACQ_FIFO_NEXT_DATA`, both FIFO status registers,
  `STATUS`, `VAL`, `TARGET_ACK_CTRL.NBYTES` (live core counter, F6), `TARGET_NACK_COUNT` (read-clear, F7),
  both event registers, `INTR_STATE`.
* **Excluded from generic walks** (`NO_REG_TESTS`): `INTR_STATE`, `INTR_TEST`, `ALERT_TEST`, `RDATA`,
  `FDATA`, `FIFO_CTRL`, `ACQDATA`, `TXDATA`, `TARGET_NACK_COUNT`, `TARGET_ACK_CTRL`, `BUS_RECOVERY` --
  exactly the guide §36 list, and check [7] asserts that equality rather than trusting it.
  Excluded from bit-bash only: `STATUS`, both FIFO status registers, `VAL`, `OVRD` (drives pads),
  `ACQ_FIFO_NEXT_DATA`, both event registers, `IP_VERSION`.
* **Reset mirror**: `STATUS` expects `0x0000_033C`, `VAL` `0xFFFF_FFFF`, `IP_VERSION` `0x4932_4301`
  (all **[SIM]** measured; the checker recomputes them from the field resets).
* **`ALERT_TEST`** is modelled as a WO register with no effect (documented limitation, F3).
* **No `uvm_mem`** for the FIFOs: the RTL exposes depth-1 push/pop ports with side effects, not
  addressable storage -- there is nothing to backdoor into (`docs/05_ral.md` §10).

## Delivered — Batch 4/5 — reference models, scoreboard, coverage, environment

| File | Contents |
|------|----------|
| `env/i2c_env_cfg.svh` | Topology (3 modes), one switch per component, FIFO latency, pclk period, known-bug mode. |
| `env/i2c_fifo_ref_model.svh` | Four 64-deep FIFOs with the DUT's drop / empty-pop / flush rules, level history for the 2-cycle window, STATUS + FIFO_STATUS images. |
| `env/i2c_ctrl_ref_model.svh` | FMT command -> predicted bus symbols; N1 illegal encoding abandoned, FBYTE=0 -> 256 bytes. |
| `env/i2c_tgt_ref_model.svh` | Address match (MASK=0 disables), ACK/NACK policy, TX queue mirror, `TARGET_NACK_COUNT` shadow. |
| `env/i2c_scoreboard.svh` | Three stages (APB / bus / probe), own register shadow, four `SB_EXCL_*` counters, drain check. |
| `env/i2c_coverage.svh` | 5 covergroups, 21 coverpoints, 6 crosses; monitors sample and tests sample observed feature/error cases. |
| `env/i2c_env.svh` | Builds everything, binds the predictor, connects 3 scoreboard imps + 3 coverage subscribers. |
| `docs/06_env.md` | This layer's document: data flow, topologies, model rules, exactly what is checked, known limits. |

Decisions taken in this batch:

* **Predictor owns the mirror** (`set_auto_predict(0)`), because the bus monitor sees raw APB items
  that never went through a `uvm_reg` call and because `TARGET_NACK_COUNT` is read-to-clear.
* **The scoreboard keeps its own shadow** of the 16 plain registers instead of trusting the RAL: two
  independent implementations of the same expectation is the point of having both.
* **Levels are compared inside the latency window** (`level_at(t)` and `level_at(t - 2 cycles)`),
  never against a single snapshot -- that is what makes the N4 measurement usable instead of flaky.
* **ACQ FIFO contents are deliberately not modelled**: the target FSM pushes up to two entries per
  address phase, so the values belong to a dedicated test rather than to a guess (`docs/06_env.md` §9).
* **Exclusions are counted, never silent**: every excluded comparison increments a named counter that
  is printed in the scoreboard report.

## Delivered — Batch 5/5 — virtual sequences, tests, state SVA, closure

| File | Lines | Contents |
|---|---|---|
| `seq/i2c_virtual_sequencer.svh` | 74 | `i2c_virtual_sequencer`: `apb_sqr` / `ctrl_sqr` / `tgt_sqr` / `ral` / `cfg` / `sb` / `apb_vif`, wired by `bind_handles()` from the test's `connect_phase` (not from its own `build_phase` — see `docs/03_validation_log.md` §V11 item 6). |
| `seq/i2c_base_vseq.svh` | 267 | `i2c_base_vseq`: `p_sequencer` declaration, `require_*` guards, clock/time waits, register helpers, FMT command builders, `expect_no_irq`. |
| `seq/i2c_vseqs.svh` | 575 | 11 scenario virtual sequences; `i2c_ext_wr_seq` / `i2c_ext_rd_seq` (deterministic payload wrappers); 5 APB corner sequences (unmapped, high address, misaligned, back-to-back, random); `fmt_to_bits()`. |
| `test/i2c_base_test.svh` | 273 | `i2c_base_test`: 4 vifs (one optional), `configure_cfg` / `configure_dut` / `run_scenario` hooks, `dut_read` / `dut_write`, raw APB helpers, observed feature/error sampling, objection policy, PASS/FAIL `report_phase`. |
| `test/i2c_tests.svh` | 1691 | The 37 tests of `tests.list` + `i2c_prot_sweep_seq`; APB error test includes high-unmapped read/write. |
| `sva/i2c_state_sva.sv` | 107 | 14 assertions (FIFO depth ≤ 64 ×4, full/empty vs level ×4, `intr_combined == |intr`, recovery state range, filtered SCL/SDA never X) + 6 covers. |
| `sva/i2c_state_bind.sv` | 31 | Binds them into `i2c_apb_top` (core FIFO levels, status flags, `intr_o`, `intr_combined_o`, `u_core.u_recovery.state_q`, `u_core.scl_flt` / `sda_flt`). |
| `docs/07_closure.md` | 173 | The 37-test table with what each proves and how deviations are handled, the 58-run matrix, how to read a failure, the coverage report template, the sign-off checklist (static vs needs-a-simulator), and the limits of this delivery. |
| `tests.list` | 71 | All 37 tests enabled, seed count per test, 58 runs (`TOTAL_RUNS`). |
| `pkg/i2c_uvm_pkg.sv`, `tb.f` | — | Batch-5 include chain (vsqr -> base_vseq -> vseqs -> base test -> tests) and the two new SVA files. |

Decisions taken in this batch:

* **Deviations are tested as implemented, and recoverability is the assertion.** `fmt_illegal_enc`
  (N1), `nack_recovery_order` (N3), `timing_zero` (O10), `arb` (N6), `unexp_stop`, `sda_unstable` and
  `filter` (N5) assert what the RTL is documented to do plus that the DUT stays usable. Asserting the
  guide's behaviour there would fail every seed and teach the user nothing.
* **Known-bug mode is used by exactly one test** (`i2c_timing_zero_test`), and the checker refuses a
  known-bug switch without a written reason.
* **Tests never touch `p_sequencer` or vseq-private helpers** — `scripts/check_consistency.py` §[10]
  enforces both, plus the topology/sequencer pairing (`ctrl_sqr` only exists in `MODE_TGT_ONLY`).
* **`tests.list` and the test classes are cross-checked in both directions**, so the regression list
  cannot drift from the code it runs.

## Delivered — QuestaSim-on-Windows delivery (batch 5 addition)

| File | Contents |
|---|---|
| `run_windows.bat` | Root one-click entry: compile + one test (batch or GUI), `pause` on completion. |
| `questa/win/setup_env.bat` | Finds QuestaSim and requires a UVM 1.2 source tree; sets `TB_ROOT`, `QUESTA_HOME`, `UVM_SRC`, and `UVM_DPI_LIB`. Never silently falls back to built-in `mtiUvm` (which may be UVM 1.1d). |
| `questa/win/build_uvm_dpi.bat` | Builds a Windows UVM 1.2 DPI DLL from the selected UVM source using a compatible C++ compiler, or accepts an explicit matching `UVM_DPI_LIB`. |
| `questa/win/compile.bat` | Rebuilds DPI, compiles UVM 1.2 source into `work`, then RTL (Verilog-2001) and TB (`-sv -mfcu -cuname i2c_uvm_tb`); `compile.bat COVER` adds `+cover=bcesxf`. Logs per step. |
| `questa/win/run.bat` | One test: `[test] [seed] [BATCH|GUI] [pclk] [COVER]`, retains HDL visibility with `-voptargs=+acc` and suppresses its performance-only vopt warning, PASS/FAIL from the UVM report line, nonzero exit on failure. |
| `questa/win/regress.bat` + `regress.ps1` | The 58-run matrix from `tests.list` (per-test seed counts + 3 PCLK sweeps) -> `logs\regress_summary.csv`, exit code = number of failures. |
| `questa/win/coverage.bat` | `vcover` detailed + summary + HTML reports. |
| `questa/win/waves.do` | Wave layout: APB handshake, pads, `intr[14:0]`, four FIFO levels/flags, both FSMs, recovery FSM, filter outputs. |
| `questa/win/clean.bat`, `README.txt` | Cleanup; one-page start sheet. |
| `questa/win/rtl.f`, `questa/win/tb.f` | Comment-free file lists for Windows (checker §[11a] keeps them identical to `rtl.f`/`tb.f`). |
| `docs/08_questa_windows.md` | The manual: requirements, 5 commands, what each script does and why, failure triage, expected numbers, an 11-row troubleshooting table, and what to send if something else breaks. |

Changes to existing files that this needed:

* `top/i2c_tb_top.sv`: `+PCLK_MHZ=<n>` sets the clock period at runtime (the
  documented 25/50/200 MHz sweeps were impossible with the previous hard-coded
  10 ns); the plusarg read, `config_db` sets and `run_test` moved into one
  initial block (they were in three, which races the build phase).
* `Makefile`, `scripts/run_questa.sh`, and `scripts/run_questa.tcl`: compile
  UVM 1.2 package source instead of relying on version-ambiguous `mtiUvm`, and
  link the matching UVM DPI library when running.
* `scripts/run_questa.ps1`: now a shim onto `questa/win` — its own copy had
  defaulted to `i2c_reg_access_test`, a test that does not exist.

## Delivery status

All five batches are delivered as source. What is *not* done, and cannot be done
in the authoring environment, is compiling and running the UVM layer: see
`docs/07_closure.md` §6 for the exact split between the checks that were executed
and the sign-off items that need a simulator.

## Interface-stability contract (frozen since batch 1)

* interface names, signals, clocking blocks: `apb_if`, `i2c_if`, `i2c_ctrl_if`,
  `i2c_probe_if`, `i2c_reset_if` (clocking blocks `master_cb`, `mon_cb`,
  `ctrl_cb`, `tgt_cb`, `drv_cb`)
* `config_db` keys: `apb_vif`, `i2c_vif`, `ctl_vif`, `probe_vif`, `rst_vif`,
  `clk_period_ns`, `vif`, `cfg`, `is_active`, `enabled`
* class names: `apb_*`, `i2c_item`, `i2c_xfer`, `i2c_tgt_cmd`,
  `i2c_controller_agent`, `i2c_target_agent`, `i2c_bus_monitor`,
  `i2c_probe_monitor` (+ their driver classes), all sequence class names
* `i2c_reg_offset_e` enumerators and every helper function in
  `i2c_uvm_types.svh`
