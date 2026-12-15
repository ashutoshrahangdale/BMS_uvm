# 07 — Tests, regression matrix, coverage and sign-off (batch 5/5)

Historical status at initial authoring: **written and statically verified, UVM compile/simulation not yet available in the authoring sandbox.** Later user-supplied QuestaSim 2024.1 evidence is recorded in `docs/03_validation_log.md` §V17: compile passed and `i2c_gc_10bit_test` passed for seeds 1–5. The full regression and coverage closure remain open. Static counts and source findings below are retained as the record for that earlier snapshot; see current generated PDFs for the current audit baseline.

---

## 1. Files delivered in this batch

| File | Contents |
|------|----------|
| `seq/i2c_virtual_sequencer.svh` | `i2c_virtual_sequencer`: holds `apb_sqr`, `ctrl_sqr`, `tgt_sqr`, `ral`, `cfg`, `sb`, `apb_vif`; `bind_handles()` wires them from the test's `connect_phase`. |
| `seq/i2c_base_vseq.svh` | `i2c_base_vseq`: `p_sequencer` declaration, `require_apb/ctrl/tgt/ral` guards, `wait_pclk`, `wait_us`, `poll_until`, `write_reg/read_reg`, `push_fmt`, `cmd_*` builders, `expect_no_irq`. |
| `seq/i2c_vseqs.svh` | 11 scenario vseqs (`i2c_smoke_vseq`, `i2c_loopback_vseq`, `i2c_host_wr_vseq`, `i2c_host_rd_vseq`, `i2c_rep_start_vseq`, `i2c_target_wr_vseq`, `i2c_target_rd_vseq`, `i2c_nack_vseq`, `i2c_timeout_vseq`, `i2c_recovery_vseq`, `i2c_random_vseq`), the two wrapper sequences `i2c_ext_wr_seq` / `i2c_ext_rd_seq`, the APB corner sequences (`apb_unmapped_seq`, `apb_high_addr_seq`, `apb_misaligned_seq`, `apb_backtoback_seq`, `apb_random_seq`) and `fmt_to_bits()`. |
| `test/i2c_base_test.svh` | `i2c_base_test`: vifs (`apb_vif`, `i2c_vif`, `rst_vif`, optional `ctl_vif`), the `configure_*` hooks, `dut_read/dut_write`, `apb_write_raw/apb_read_raw`, `push_fmt_cmd`, `dut_pop_rx`, `wait_clocks`, objection handling, PASS/FAIL `report_phase`. |
| `test/i2c_tests.svh` | the 37 tests plus `i2c_prot_sweep_seq`. |
| `sva/i2c_state_sva.sv` | 14 assertions + 6 covers over FIFO depth, full/empty-vs-level, `intr_combined == |intr`, recovery-FSM range, filtered SCL/SDA never X. |
| `sva/i2c_state_bind.sv` | binds the above into `i2c_apb_top`. |
| `tests.list` | all 37 tests enabled. |
| `pkg/i2c_uvm_pkg.sv`, `tb.f` | include chain and file list updated. |

## 2. The 37 tests

"Topology" is the `i2c_env_cfg` mode the test selects. `LOOPBACK` = DUT core
wired to itself, `CTRL_ONLY` = DUT as master against the external target agent,
`TGT_ONLY` = DUT as slave driven by the external controller agent.

| # | Test | Topology | What it proves | Deviation handling |
|---|------|----------|----------------|--------------------|
| 1 | `i2c_smoke_test` | LOOPBACK | reset released, RAL model self-check, one byte DUT→DUT | — |
| 2 | `i2c_reset_test` | LOOPBACK | reset values of all readable registers, twice (cold and after use) | `RDATA`/`ACQDATA` are X before the first push, so read-reset is skipped for them (RAL policy `no_reset_read`) |
| 3 | `i2c_reg_test` | LOOPBACK | mirror, bit bash, access policy, backdoor for all 36 registers | policy lists in `env/i2c_ral_policy.svh` |
| 4 | `i2c_apb_err_test` | LOOPBACK | PSLVERR decode for 0x90–0xFC and `PADDR[11:8]!=0`, **and** that the side effect still executed | O2: the RTL executes then errors — the test asserts the execution half |
| 5 | `i2c_apb_strobe_test` | LOOPBACK | all 16 `PSTRB` values, RAL mirror vs hardware | O1 (`wdata = pwdata & wmask`) |
| 6 | `i2c_apb_prot_test` | LOOPBACK | `PPROT` is inert | — |
| 7 | `i2c_apb_back2back_test` | LOOPBACK | no-idle back-to-back transfers | — |
| 8 | `i2c_apb_reset_during_test` | LOOPBACK | async reset mid-transfer, DUT identical to power-on after | — |
| 9 | `i2c_intr_test` | LOOPBACK | `INTR_STATE` bit, `intr` pin, `intr_combined`, W1C, pin drop | — |
| 10 | `i2c_intr_map_test` | LOOPBACK | all 15 sources via `INTR_TEST`/`INTR_ENABLE`/W1C | — |
| 11 | `i2c_host_wr_test` | CTRL_ONLY | controller writes 4 bytes to the target agent | — |
| 12 | `i2c_host_rd_test` | CTRL_ONLY | controller reads 4 bytes from the target agent | — |
| 13 | `i2c_rep_start_test` | CTRL_ONLY | write, repeated START, read (`RCONT`) | — |
| 14 | `i2c_fmt_illegal_enc_test` | CTRL_ONLY | malformed `READB` on START/address is observed briefly, then a DUT reset returns the controller to HOSTIDLE | **N1** — behavior is unspecified, so the test avoids assuming a NACK/recovery path |
| 15 | `i2c_read_256_test` | CTRL_ONLY | `FBYTE=0` means 256 received bytes | F1 |
| 16 | `i2c_timing_zero_test` | CTRL_ONLY | all-zero TIMING can produce no valid bus; `ARBITRATION_LOST`; recovers after reset | **O10**, the only test in known-bug mode (`allow_known_bug` + `known_bug_reason`) |
| 17 | `i2c_target_test` | TGT_ONLY | external controller writes then reads the DUT target | — |
| 18 | `i2c_gc_10bit_test` | TGT_ONLY | general call and 10-bit addressing | — |
| 19 | `i2c_nack_test` | TGT_ONLY | `TARGET_ACK_CTRL` NACK-after-N and `TARGET_NACK_COUNT` | — |
| 20 | `i2c_nack_recovery_order_test` | CTRL_ONLY | `FMTRST` → W1C → `{NAKOK,STOP}` is the only recovering order | **N3** |
| 21 | `i2c_unexp_stop_test` | TGT_ONLY | an unexpected STOP does not wedge the target | event condition is FSM-internal; the test records the bits it saw |
| 22 | `i2c_host_timeout_test` | CTRL_ONLY | `HOST_TIMEOUT_CTRL` against a long-stretching target | — |
| 23 | `i2c_stretch_test` | CTRL_ONLY | a clock-stretching target still completes; the bus monitor saw the stretch | — |
| 24 | `i2c_bus_timeout_test` | CTRL_ONLY | `TIMEOUT_CTRL` against SCL held low | — |
| 25 | `i2c_tgt_timeout_test` | TGT_ONLY | `TARGET_TIMEOUT_CTRL` instead of stretching forever | — |
| 26 | `i2c_tgt_timeout_read_test` | CTRL_ONLY | after a target timeout the controller reads `0xFF` | — |
| 27 | `i2c_ack_ctrl_test` | TGT_ONLY | ACK control over several byte counts | — |
| 28 | `i2c_tx_stretch_ctrl_test` | TGT_ONLY | `CTRL.TX_STRETCH_CTRL_EN` with an empty TX FIFO | — |
| 29 | `i2c_fifo_test` | LOOPBACK | depth, flags, drop-on-full, flush | — |
| 30 | `i2c_rx_overflow_test` | CTRL_ONLY | 66-byte read keeps the first 64 and sets `rx_overflow` | O5 |
| 31 | `i2c_ovrd_llpbk_test` | LOOPBACK | `OVRD` drives the pads; loopback still works after | — |
| 32 | `i2c_arb_test` | TGT_ONLY | two simultaneous controllers: conflict noticed or survived, bus usable after | **N6**/**N2** — the winner is *not* asserted |
| 33 | `i2c_sda_unstable_test` | TGT_ONLY | SDA toggling does not wedge the target | records events, asserts survival |
| 34 | `i2c_multicontroller_test` | TGT_ONLY | traffic to a foreign address is ignored, DUT stays idle | — |
| 35 | `i2c_recovery_test` | LOOPBACK | `BUS_RECOVERY` releases a stuck bus | — |
| 36 | `i2c_filter_test` | LOOPBACK | the input filter rejects short pulses and passes long ones | **N5** (`MASK=0` disables the entry) |
| 37 | `i2c_random_test` | LOOPBACK | randomized read-only APB traffic plus random loopback transfers | — |

Rule applied throughout: **where the RTL deviates, the test asserts what the
RTL is documented to do and that the DUT remains usable — it never asserts the
behaviour the guide promises but the RTL does not have.** A test that asserted
the guide's behaviour would fail on every seed and tell the user nothing.

## 3. Run matrix

`tests.list` carries the seed count per test (`[n]` = n seeds, unmarked = one);
the total is **58 runs**: 30 tests × 1 seed, 3 × 2, 3 × 3,
`i2c_random_test` × 10, plus `i2c_smoke_test` at 25 MHz and
`i2c_random_test` at 50 and 200 MHz PCLK. The number is computed from
`tests.list` by `scripts/check_consistency.py`, which fails if a document
quotes something else.

```bash
./scripts/regress_vsim.sh                   # Linux/WSL: the full 58-run matrix
make run UVM_TEST=i2c_smoke_test SEED=1     # one test
make regress NSEEDS=5                       # 5 seeds per test instead
make coverage                               # vcover report -> logs/code_coverage.txt
```

**Windows / QuestaSim:** `questa\win\README.txt` is the one-page start,
`questa\win\regress.bat` is the same matrix, and `docs/08_questa_windows.md`
is the full manual (troubleshooting table, expected first-run errors).
`questa\win\run.bat i2c_smoke_test 1 GUI` opens the waveform layout.

For coverage, rebuild with `questa\win\compile.bat COVER`, then run
`questa\win\regress.bat 0 0 COVER`. This removes stale per-run UCDBs,
enables coverage on every matrix run, and saves one UCDB per test/seed/clock
under `logs\coverage_runs`. Afterward run `questa\win\coverage.bat` to merge
those UCDBs and report against `logs\coverage_merged.ucdb` (not the `work`
library). Individual runs can instead use `run.bat <test> <seed> BATCH <pclk>
COVER`; those UCDBs accumulate until explicitly cleared. A report is valid only
when merge and all three report commands return success. Feature bins only
sample after their mapped directed test passes; DMA and error-class bins with
no corresponding observed sampler remain open and need separate evidence or
an explicit waiver.

`SEED` becomes `-sv_seed`; `UVM_TEST` becomes `+UVM_TESTNAME`. `+PCLK_MHZ=<n>`
sets the clock at runtime (the top derives `clk_period_ns` from it), so a PCLK
sweep needs no TB edit.

## 4. What a failure means

| Symptom | First place to look |
|---------|---------------------|
| `[SCB]` mismatch | `env/i2c_scoreboard.svh` stage named in the message; compare with `docs/01_rtl_analysis.md` §FIFO and §register map |
| `[RAL]` mirror mismatch | the adapter/predictor wiring (`env/i2c_env.svh` §connect) — the RAL has no auto-predict by design |
| `TEST` timeout waiting for a level | `bus_match_timeout_ns`, then the FIFO latency assumption (N4: side effects land 2 cycles after the access phase) |
| a bus-stage error in exactly one test | check that test's row in §2 for a documented deviation before believing the RTL is wrong |
| `VSEQR`/`TEST` fatal about a null sequencer | the topology: `ctrl_sqr` exists only in `MODE_TGT_ONLY`, `tgt_sqr` only in `MODE_CTRL_ONLY` (`scripts/check_consistency.py` §[10] enforces this statically) |

## 5. Coverage report template

Fill this in after the first real regression; the columns are what the team
needs in order to sign off, and the targets are the plan's
(`docs/02_verification_plan.md` §11).

| Item | Target | Measured | Date | Seed set |
|------|--------|----------|------|----------|
| `cg_apb` coverpoints | 100 % | | | |
| `cg_bus` coverpoints | 100 % | | | |
| `cg_probe` coverpoints | 100 % | | | |
| `cg_intr` coverpoints | 100 % | | | |
| `cg_feature` coverpoints | 100 % | | | |
| crosses (6) | 100 % of legal bins | | | |
| statement coverage | ≥ 95 % | | | |
| branch coverage | ≥ 90 % | | | |
| expression coverage | ≥ 85 % | | | |
| toggle coverage (`scl_o`, `sda_o`, `intr_o`, FIFO level bits) | ≥ 90 % | | | |
| FSM state coverage (`u_controller`, `u_target`, `u_recovery`) | all states | | | |
| SVA covers (`C_*`, 6 + 5 bus covers) | all hit | | | |

Unreachable-bin waivers go in `docs/03_validation_log.md` with the reason
(e.g. `cg_probe` bins for a topology the test never selects).

## 6. Sign-off checklist

Static (done here, reproducible in this sandbox):

- [x] RTL compiled with Icarus, `-Wall`, 0 errors/warnings
- [x] 56 RTL-level precheck assertions (`scripts/precheck/run_precheck.sh`)
- [x] 232 cross-file consistency checks (`scripts/check_consistency.py`)
- [x] every `config_db` key has a matching `set` of the same type (§[5])
- [x] every hierarchical reference in the TB and in both SVA files exists in the RTL (§[2])
- [x] every test in `tests.list` has a class, and every class is listed (§[10])
- [x] test topology vs the sequencer it drives (§[10])
- [x] known-bug mode is only ever enabled with a written reason (§[10])
- [x] package include order is the dependency order (§[3] + batch-5 chain)
- [x] virtual sequencer does not require build-time handles wired in `connect_phase` (§[10])

Needs a UVM simulator (the user's side):

- [ ] `questa\win\compile.bat` — UVM + RTL + TB compile, `work\` populated
- [ ] `make build` — package and top elaborate (Linux/WSL equivalent)
- [ ] `make run UVM_TEST=i2c_smoke_test SEED=1` passes
- [ ] all 37 tests pass in `tests.list` order
- [ ] 58-run regression, all seeds
- [ ] coverage table in §5 filled in
- [ ] assertion coverage: no `$error` from either SVA bind
- [ ] waivers recorded for any unreachable bin

## 7. Known limits of this delivery

1. **No UVM compile or run has been performed.** Stated in every batch;
   `docs/03_validation_log.md` §V10/V11 are static reviews, not simulations.
2. Where a test's pass criterion depends on a DUT internal no one has measured
   (e.g. the exact event condition behind `unexp_stop`, `sda_unstable`,
   `arb`), the test asserts *recoverability* and logs what it observed instead
   of asserting a guessed value. Those three rows are marked in §2.
3. The scoreboard assumes the 2-cycle FIFO side-effect latency (N4) measured on
   the delivered RTL; a different RTL revision invalidates that assumption and
   the scoreboard will say so loudly rather than silently pass.
4. `cg_intr` samples 15 sources; a 16th source in a future RTL revision will
   appear as an unlisted bin, not a compile error.
