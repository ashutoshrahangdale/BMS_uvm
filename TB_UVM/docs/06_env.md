# 06 -- Reference models, scoreboard, coverage, environment (batch 4/5)

Historical authoring status: **written and statically verified before UVM compilation was available in this sandbox**. Later owner-provided QuestaSim 2024.1 compile and targeted-test evidence is in `docs/03_validation_log.md` §V17; full regression and coverage closure remain pending. Every checking rule below is traceable to an RTL behavior in `docs/01_rtl_analysis.md` and `docs/04_guide_crosscheck.md`.

## 1. Files

| File | Contents |
|------|----------|
| `env/i2c_env_cfg.svh` | `i2c_env_cfg`: topology (`MODE_CTRL_ONLY` / `MODE_TGT_ONLY` / `MODE_LOOPBACK`), one switch per component, FIFO latency, pclk period, known-bug mode. |
| `env/i2c_fifo_ref_model.svh` | `i2c_fifo_ref_model`: the four 64-deep FIFOs with the DUT's own depth, drop and empty-pop rules, level history for the 2-cycle latency window, and the STATUS / FIFO_STATUS register images. |
| `env/i2c_ctrl_ref_model.svh` | `i2c_ctrl_ref_model`: FMT command -> predicted bus symbols (`pred_sym_s`), including the N1 illegal encoding and the FBYTE=0 -> 256-byte rule. |
| `env/i2c_tgt_ref_model.svh` | `i2c_tgt_ref_model`: address match with MASK=0 semantics, ACK/NACK policy with `TARGET_ACK_CTRL`, TX queue mirror, `TARGET_NACK_COUNT` shadow. |
| `env/i2c_scoreboard.svh` | `i2c_scoreboard`: three stages (APB / bus / probe), independent shadow, asynchronous reset tracking, exclusion counters, drain check in `check_phase`. |
| `env/i2c_coverage.svh` | `i2c_coverage` + three `uvm_subscriber` children: 5 covergroups, 21 coverpoints, 6 crosses. |
| `env/i2c_env.svh` | `i2c_env`: builds agents/monitors/RAL/scoreboard/coverage, binds the predictor, connects every analysis port. |

## 2. Data flow

```
 apb_if ──► apb_monitor.ap ──┬──► i2c_reg_predictor.bus_in   (mirror, no auto-predict)
                             ├──► scoreboard.apb_imp          stage 1
                             └──► cov.apb_cov
 i2c_if ──► i2c_bus_monitor.ap ─┬──► scoreboard.bus_imp       stage 2
                                └──► cov.bus_cov
 probe ──► i2c_probe_monitor.ap ─┬──► scoreboard.probe_imp    stage 3
                                 └──► cov.probe_cov
                                        │
        scoreboard owns: fifo (FIFO model) ◄── stage 1 and stage 2 both feed it
                         ctrl (FMT -> symbols)  ◄── stage 1 feeds, stage 2 matches
                         tgt  (address/ACK/TX)  ◄── stage 1 feeds, stage 2 matches
```

The three stages share the FIFO model on purpose: an APB read of `RDATA` and a
byte received on the bus are the same queue seen from two sides, so a mistake in
either path shows up as a level mismatch in the other.

## 3. Topologies (`i2c_env_cfg`)

| Mode | External controller | External target | Who drives the bus | Scoreboard bus stage |
|------|--------------------|-----------------|---------------------|----------------------|
| `MODE_CTRL_ONLY` | off | **active** (answers) | DUT controller | predicts from FMT, checks the external target's ACKs |
| `MODE_TGT_ONLY` | **active** (drives) | off | external controller | checks the DUT's ACKs against the target model |
| `MODE_LOOPBACK` | off | off | DUT controller, DUT target receives | both of the above on the same traffic |

`configure_for_mode()` sets the three agent switches; a test may override any of
them afterwards. The scoreboard reads the mode in `build_phase` and never
re-reads it, so a test must decide the topology before the environment is built
(the standard `uvm_config_db` rule).

## 4. FIFO model

The model applies the DUT's rules instead of idealising them:

| Situation | What the model does | Why |
|-----------|--------------------|-----|
| push into a full FIFO | generic FIFO does not accept a push while full; controller FMT/TX overflow remains a silent drop; target ACQ logic is designed to backpressure/reserve STOP capacity and omit an optional NACK-byte annotation at the boundary | ACQ reservation is checked by target RTL, scoreboard and `i2c_gc_10bit_test` |
| pop from an empty FIFO | returns the previous value, `n_empty_pop[kind]++` | the RTL does not update `rdata` on an empty pop; the emptied case is where `RDATA` reads `X` (**O6**) |
| flush | empties one FIFO only, `FIFO_CTRL` bits 0..3 are independent | RTL `fifo_rxrst_o/fifo_fmtrst_o/fifo_acqrst_o/fifo_txrst_o` |
| level | 0..64 on a 12-bit field | `fmt_lvl_o = LVL_PAD \| {{5{1'b0}}, fmt_lvl_n}` |
| threshold | `level < thresh`, so a threshold of 0 never fires | **N5**, `sts_fmt_threshold_o = level < thresh` |

Every level change is time-stamped, and `level_at(kind, t)` answers "what did
the hardware show at time `t`". `STATUS`/`FIFO_STATUS` reads are compared
against `level_at(t - latency)` **and** the current level, because the FIFO side
effect lands 2 cycles after the APB access phase (**N4**, measured). A read that
matches neither is a failure; a read that matches the older value is counted in
`n_lvl_late` so the latency itself is visible in the report.

## 5. Controller model (FMT -> bus symbols)

| Command field combination | Predicted symbols |
|---------------------------|-------------------|
| `START=1, READB=0` | `START` (or `RSTART` if a transfer is open), then `ADDR` with byte = FBYTE, `rw = FBYTE[0]`, ACK expected |
| `START=0, READB=0` | `DATA` byte = FBYTE, ACK expected |
| `START=0, READB=1` | FBYTE `DATA` bytes received; FBYTE=0 means **256** bytes (finding F1); `NAKOK=1` makes the last one expect a NACK |
| `STOP=1` | `STOP` after this entry |
| `RCONT=1` | transfer stays open, next `START` is predicted as `RSTART` |
| `START=1, READB=1` | **nothing** -- the stream is abandoned and tagged `N1` (finding N1: this encoding breaks the transfer) |

Matching is order-tolerant in the sense that a `STRETCH` symbol is counted and
skipped, and a mismatch drops the head of the prediction instead of cascading
one error per following symbol. Predicted symbols that never appear are caught
in `check_phase` ("drain"), not by a timeout.

What the model refuses to predict: anything that depends on the far end or on
the pins -- an unexpected NACK, arbitration loss, a bus timeout, `OVRD` driving
SDA. Those come out of the bus stage with the `BUS_FAULT` exclusion tag.

## 6. Target model

| Subject | Rule |
|---------|------|
| address match | `(mask != 0) && ((a & mask) == (addr & mask))` for ADDR0 and ADDR1 -- **MASK=0 disables the address**, it does not mean "match all" (N5) |
| general call | `EXT_CTRL.GC_EN` and address 0x00 |
| 10-bit | `TARGET_ID10[9:0]` with `TARGET_ID10[10]` as enable |
| ACK policy | with `TARGET_ACK_CTRL.nack=1`, NACK from byte `nbytes` onwards; each such NACK increments the `TARGET_NACK_COUNT` shadow |
| read data | from the mirrored TX queue (filled by `TXDATA` writes); an empty queue counts `n_tx_underflow` and is a `TX_PENDING` stretch, i.e. documented behaviour |
| `TARGET_NACK_COUNT` | read-to-clear: `take_nack_count_on_read()` returns the shadow and zeroes it, so the APB stage can check the value of a read |

## 7. Scoreboard -- exactly what is checked

**Stage 1 (APB)**, per transfer:

| Access | Check | Excluded when |
|--------|-------|--------------|
| any | `PSLVERR` must equal `(paddr[11:8]!=0) \|\| (offset > 0x8C)` | never -- this is observation **O2**, and a mismatch is always an error |
| write to a plain register | shadow updated with `data & PSTRB_byte_mask & writable_mask` | never |
| write `FDATA` | FMT FIFO push; a *drop* is counted as `FMT_DROP` | never (a drop is legal) |
| write `TXDATA` | TX FIFO push + target model queue | never |
| write `FIFO_CTRL` | the four flushes, and clearing the pending predictions on `FMTRST` | never |
| write `CTRL/TARGET_ID/TARGET_ID10/EXT_CTRL/TARGET_ACK_CTRL` | keeps the target model's configuration in step | never |
| read `STATUS` | FIFO flags against the model while both engines are idle | FIFO flags can change at internal handshakes before the bus decoder retires its model event |
| read `HOST_FIFO_STATUS` / `TARGET_FIFO_STATUS` | level words, inside the latency window | never |
| read `RDATA` | value == model, upper bits zero | empty FIFO -> `RDATA_X` |
| read `ACQDATA` / `ACQ_FIFO_NEXT_DATA` | popped from the model | content check not modelled (§9); empty FIFO -> `RDATA_X` |
| read `IP_VERSION` | `0x4932_4301` | never |
| read `TARGET_NACK_COUNT` | == target model's shadow (then clears it) | never |
| read any other plain register | `rdata & writable_mask == shadow` | never |
| read `VAL` / `INTR_STATE` / event registers | not compared here | owned by the register sequences and the interrupt tests |

**Stage 2 (bus)**, per symbol: the controller-side prediction match, the
target-side ACK expectation, and the FIFO consequences of the byte (a received
byte pushes RX; a transmitted byte pops TX). `STRETCH` is counted, not judged.

**Stage 3 (probe)**: FMT and TX levels are compared only while their engines
are idle; RX levels are compared at the decoded byte boundary. One-deep stale
levels are accepted and counted (`n_lvl_late`). ACQ level is checked through
`TARGET_FIFO_STATUS` and the directed ACQDATA sequence instead: the internal
probe can race the target's enqueue and APB read-pop handshakes.

The scoreboard also watches `presetn` on the APB interface. On each asynchronous
reset assertion it clears the plain-register shadow, FIFO history, controller
prediction, target transfer state, and mirrored target configuration, so reads
after an in-test reset are judged against reset state rather than pre-reset data.

**Drain (`check_phase`)**: predicted symbols that never appeared are reported
with the first one named. FIFO contents left over are reported at `UVM_MEDIUM`
(a test may legitimately leave data behind), never silently.

### Exclusion counters

Every "this cannot be judged here" case is counted under a named tag and printed
in the report, so an exclusion can never grow unnoticed:

| Tag | Meaning | Source |
|-----|---------|--------|
| `RDATA_X` | read of an empty RX/ACQ FIFO returned `X` | observation **O6** |
| `ACQ_DROP` | optional NACK-byte annotation omitted at the STOP-reserved capacity boundary | current O5 policy; data ACK without STOP reserve is a scoreboard error |
| `FMT_DROP` | FMT command lost because the FIFO was full (also used for a full TX push) | RTL FIFO code path |
| `BUS_FAULT` | unexpected NACK / arbitration / `OVRD`-driven bus -- judged by the dedicated tests, not by the scoreboard | findings N6, O4, O11 |

## 8. Coverage

5 covergroups, 21 coverpoints, 6 crosses:

| Group | Coverpoints | Crosses |
|-------|-------------|---------|
| `cg_apb` | dir, address class (mapped / unmapped / high / misaligned / combos), all 36 registers + unmapped bin, 16 strobe values, PSLVERR, zero-wait observation | dir x class, register x dir (non-writable/stub writes ignored) |
| `cg_bus` | symbol (6), rw, ack, observable stretch (none / detected long) | symbol x ack, symbol x rw (non-byte bins ignored) |
| `cg_probe` | four FIFO levels in 5 buckets each, 16 controller and 11 legal target FSM states, feasible FIFO flag vectors, bus_free | ctrl state x tgt state, fmt level x rx level |
| `cg_intr` | each of the 15 interrupt sources, none, all-15, multi | -- |
| `cg_feature` | 17 feature bins (DMA, filters 2/4/8/16, recovery, both timeouts, ACK control, TX stretch, arbitration loss, loopback, OVRD, 10-bit, GC) and 8 error-class bins (PSTRB, ALIAS, NO_START, FMT_ILLEGAL, FIFO_FULL, TIMING_ZERO, STRETCH_TO) | -- |

`cg_bus` no longer claims to measure 10-bit address decoding: the passive bus monitor does not annotate `i2c_item.addr10`; the directed 10-bit test is tracked by the `ID10` feature bin. `cp_wait` only records zero because `i2c_reg_top.v` ties `pready_o` high. The bus stretch coverpoint uses only values the monitor can publish. The revised FIFO flag bins exclude impossible encodings where a single FIFO is simultaneously full and empty. `docs/02_verification_plan.md` §7 said "23 covergroups + crosses". That number
counted individual coverpoints; the reconciliation is 21 coverpoints + 6 crosses
across 5 groups, and the feature-level items from the plan live in
`cg_feature` as named bins instead of one group each. Nothing from the plan's
list is missing -- but nothing is claimed as covered either: the coverage report
comes from observed events, and the bins are printed, not asserted.

Sampling rule: only monitors sample (`write()` of the three subscribers). The
two test-sampled groups are fed by `sample_interrupt()` / `sample_feature()` /
`sample_error()` at the point a test *observes* the condition, so a feature that
never ran shows up as a hole rather than as a silent pass.

## 9. Known limits -- stated, not hidden

1. **ACQ FIFO contents are not independently modelled by the scoreboard.** The
   target responder sequence checks the normal-write path directly: START+address,
   each received data byte, and STOP, including entry count and ordering. The
   scoreboard still checks levels only; NACK/RESTART annotation combinations
   and overflow/drop cases need additional directed content checks. Never read
   ACQDATA while empty (O6).
2. **`STATUS` bits 3/4 (hostidle/targetidle) are masked out.** They are FSM
   states with a documented surprise (N2: `HOSTIDLE` stays 0 after a NACK until
   a new FMT entry). The dedicated test checks them; the scoreboard does not
   guess.
3. **The bus monitor does not decode 10-bit addressing.** `i2c_item.addr10`
   stays 0 on its items, so the target model always takes the 7-bit path. The
   10-bit test in batch 5 uses the probe/APB view instead.
4. **No timing assertions here.** SCL period, stretch length and timeouts are
   measured by `i2c_bus_monitor` counters and judged by the dedicated tests.
5. **Known-bug mode** (`cfg.allow_known_bug`) turns scoreboard errors into
   warnings and always prints the reason. It exists for the two accepted bug
   candidates (O5, O10) and for nothing else; a test that sets it without a
   reason string is a review failure.

## 10. Register-mirror ownership

`set_auto_predict(0)` is called in `i2c_env::connect_phase`, and the predictor is
bound to the APB monitor. Consequences:

* the mirror updates for *every* transfer on the bus, including the raw APB
  items the PSTRB and alias tests use (they bypass the RAL entirely);
* a read-to-clear register (`TARGET_NACK_COUNT`) can be marked
  `check_on_read=0` without disabling prediction;
* a sequence that fails in the middle cannot leave the mirror half-updated from
  its own point of view.

## 11. Validation status

Executed here:

* `python3 scripts/check_consistency.py` -> **232 checks, 0 failures** (after batch 5).
  New section **[9]** (20 checks) verifies: the scoreboard's two
  offset<->name tables against the RTL register map, the coverage `cp_reg` bins
  against the same 36 offsets, that all three scoreboard analysis imps and all
  three coverage subscribers are connected by the environment, that every
  `config_db` path in the environment names a real child, that every build
  switch in `i2c_env_cfg` is honoured, and that the three test-sampled coverage
  APIs exist. Section **[8]** now also balances `covergroup`/`endgroup` across
  all 38 SystemVerilog files.
* `./scripts/precheck/run_precheck.sh` -> 56 checks, 0 errors (unchanged; the
  RTL-only benches do not depend on the SV layer).

Not executed: any UVM compilation or simulation, for the same reason as before.
The static checks prove wiring and tables, not types.
