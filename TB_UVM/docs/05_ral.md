# 05 -- Register Abstraction Layer (batch 3/5)

Historical authoring status: **written and statically verified before UVM compilation was available in this sandbox** (see §12). Later owner-provided QuestaSim 2024.1 compile and targeted-test evidence is recorded in `docs/03_validation_log.md` §V17. The RAL is derived from `rtl/i2c_reg_top.v` (the address decode and the storage itself live there) and cross-checked against the IP user guide §36/§37 and `docs/04_guide_crosscheck.md`.

## 1. Files

| File | Contents |
|------|----------|
| `env/i2c_ral_policy.svh` | `i2c_ral_policy` -- the exclusion lists and the per-register read/write masks. All `static`, no objects, `init()` populates the queues. |
| `env/i2c_reg_model.svh` | `i2c_reg extends uvm_reg` (adds `add_field_ext()` and a per-field HDL path table), `i2c_reg_block extends uvm_reg_block` (36 registers, 107 fields, named handles for every field a test touches). |
| `env/i2c_reg_adapter.svh` | `i2c_reg_adapter extends uvm_reg_adapter` (APB4, encodes the two spec deviations), `i2c_reg_predictor extends uvm_reg_predictor#(apb_seq_item)`. |
| `seq/i2c_reg_sequences.svh` | Eight register sequences plus `i2c_ral_base_seq` (frontdoor helpers, raw-APB helpers, check/error counters). |

Included from `pkg/i2c_uvm_pkg.sv` in dependency order (policy -> model ->
adapter -> ... -> sequences); `scripts/check_consistency.py` check [7] enforces
that order and the file list.

## 2. Register map as modelled

36 registers, 107 fields. `V` marks a volatile field. Offsets are the APB byte
addresses (`{paddr_i[7:2],2'b00}`), taken from the `R_*` enum in
`env/i2c_uvm_types.svh` and verified against `i2c_reg_top.v` by check [4]/[7].

| Register | Offset | Fields | Field layout |
|----------|--------|--------|--------------|
| `INTR_STATE` | `0x000` | 15 | fmt_threshold[1]@0 RO V, rx_threshold[1]@1 RO V, acq_threshold[1]@2 RO V, rx_overflow[1]@3 W1C V, controller_halt[1]@4 RO V, scl_interference[1]@5 W1C V, sda_interference[1]@6 W1C V, stretch_timeout[1]@7 W1C V, sda_unstable[1]@8 W1C V, cmd_complete[1]@9 W1C V, tx_stretch[1]@10 RO V, tx_threshold[1]@11 RO V, acq_stretch[1]@12 RO V, unexp_stop[1]@13 W1C V, host_timeout[1]@14 W1C V |
| `INTR_ENABLE` | `0x004` | 1 | enable[15]@0 RW |
| `INTR_TEST` | `0x008` | 1 | test[15]@0 WO V |
| `ALERT_TEST` | `0x00C` | 1 | trigger[1]@0 WO V |
| `CTRL` | `0x010` | 7 | enablehost[1]@0 RW, enabletarget[1]@1 RW, llpbk[1]@2 RW, nack_addr_after_timeout[1]@3 RW, ack_ctrl_en[1]@4 RW, multi_controller_monitor_en[1]@5 RW, tx_stretch_ctrl_en[1]@6 RW |
| `STATUS` | `0x014` | 11 | fmtfull[1]@0 RO V, rxfull[1]@1 RO V, fmtempty[1]@2 RO V, hostidle[1]@3 RO V, targetidle[1]@4 RO V, rxempty[1]@5 RO V, txfull[1]@6 RO V, acqfull[1]@7 RO V, txempty[1]@8 RO V, acqempty[1]@9 RO V, ack_ctrl_stretch[1]@10 RO V |
| `RDATA` | `0x018` | 1 | data[8]@0 RO V |
| `FDATA` | `0x01C` | 6 | nakok[1]@12 WO V, rcont[1]@11 WO V, readb[1]@10 WO V, stop[1]@9 WO V, start[1]@8 WO V, fbyte[8]@0 WO V |
| `FIFO_CTRL` | `0x020` | 4 | rxrst[1]@0 WO V, fmtrst[1]@1 WO V, acqrst[1]@7 WO V, txrst[1]@8 WO V |
| `HOST_FIFO_CONFIG` | `0x024` | 2 | rx_thresh[12]@0 RW, fmt_thresh[12]@16 RW |
| `TARGET_FIFO_CONFIG` | `0x028` | 2 | tx_thresh[12]@0 RW, acq_thresh[12]@16 RW |
| `HOST_FIFO_STATUS` | `0x02C` | 2 | fmt_lvl[12]@0 RO V, rx_lvl[12]@16 RO V |
| `TARGET_FIFO_STATUS` | `0x030` | 2 | tx_lvl[12]@0 RO V, acq_lvl[12]@16 RO V |
| `OVRD` | `0x034` | 3 | txovrden[1]@0 RW, sclval[1]@1 RW, sdaval[1]@2 RW |
| `VAL` | `0x038` | 2 | scl_rx[16]@0 RO V, sda_rx[16]@16 RO V |
| `TIMING0` | `0x03C` | 2 | thigh[13]@0 RW, tlow[13]@16 RW |
| `TIMING1` | `0x040` | 2 | t_r[10]@0 RW, t_f[9]@16 RW |
| `TIMING2` | `0x044` | 2 | tsu_sta[13]@0 RW, thd_sta[13]@16 RW |
| `TIMING3` | `0x048` | 2 | tsu_dat[9]@0 RW, thd_dat[13]@16 RW |
| `TIMING4` | `0x04C` | 2 | tsu_sto[13]@0 RW, t_buf[13]@16 RW |
| `TIMEOUT_CTRL` | `0x050` | 3 | val[30]@0 RW, mode[1]@30 RW, en[1]@31 RW |
| `TARGET_ID` | `0x054` | 4 | address0[7]@0 RW, mask0[7]@7 RW, address1[7]@14 RW, mask1[7]@21 RW |
| `ACQDATA` | `0x058` | 2 | abyte[8]@0 RO V, signal[3]@8 RO V |
| `TXDATA` | `0x05C` | 1 | data[8]@0 WO V |
| `HOST_TIMEOUT_CTRL` | `0x060` | 1 | val[20]@0 RW |
| `TARGET_TIMEOUT_CTRL` | `0x064` | 2 | val[31]@0 RW, en[1]@31 RW |
| `TARGET_NACK_COUNT` | `0x068` | 1 | count[8]@0 RC V |
| `TARGET_ACK_CTRL` | `0x06C` | 2 | nbytes[9]@0 RW V, nack[1]@31 WO V |
| `ACQ_FIFO_NEXT_DATA` | `0x070` | 1 | data[8]@0 RO V |
| `HOST_NACK_HANDLER_TIMEOUT` | `0x074` | 2 | val[31]@0 RW, en[1]@31 RW |
| `CONTROLLER_EVENTS` | `0x078` | 4 | nack[1]@0 W1C V, unhandled_nack_timeout[1]@1 W1C V, bus_timeout[1]@2 W1C V, arbitration_lost[1]@3 W1C V |
| `TARGET_EVENTS` | `0x07C` | 3 | tx_pending[1]@0 W1C V, bus_timeout[1]@1 W1C V, arbitration_lost[1]@2 W1C V |
| `EXT_CTRL` | `0x080` | 5 | gc_en[1]@0 RW, addr10_en[1]@1 RW, filter_sel[3]@2 RW, dma_tx_en[1]@5 RW, dma_rx_en[1]@6 RW |
| `TARGET_ID10` | `0x084` | 1 | address[10]@0 RW |
| `BUS_RECOVERY` | `0x088` | 4 | trigger[1]@0 WO V, busy[1]@1 RO V, sda_stuck_low[1]@2 RO V, scl_stuck_low[1]@3 RO V |
| `IP_VERSION` | `0x08C` | 1 | version[32]@0 RO |

Everything above `0x08C` decodes to `IP_VERSION`, and every address in
`0x090`-`0x0FC` plus every address with `paddr_i[11:8] != 0` raises `PSLVERR`
**while still performing the access** (observation O2). That is why the model
has exactly 36 registers and nothing models the alias range: the APB scoreboard,
not the RAL, owns the O2 check.

## 3. Field access semantics used

| UVM access | Registers | Behaviour in the RTL |
|------------|-----------|----------------------|
| `RO` | STATUS, VAL, HOST/TARGET_FIFO_STATUS, CONTROLLER/TARGET_EVENTS (W1C), IP_VERSION, ACQ_FIFO_NEXT_DATA, TARGET_NACK_COUNT (RC) | write ignored, no `PSLVERR` |
| `RW` | configuration registers | `wdata = pwdata_i & wmask`; read returns the stored value |
| `W1C` | INTR_STATE status bits, CONTROLLER_EVENTS, TARGET_EVENTS | write-1-clears; reading never clears |
| `RC` | TARGET_NACK_COUNT | read-to-clear: a read clears the hardware counter (this is the only register where the *predictor* cannot keep the mirror right and the sequence must reset it) |
| `WO` | INTR_TEST, ALERT_TEST, FDATA, FIFO_CTRL, TXDATA, RDATA (RO), ACQDATA (RO), BUS_RECOVERY.trigger, TARGET_ACK_CTRL.nack | reads return 0 |

`ALERT_TEST` is modelled but has no observable effect: the APB deliverable has
no alert sender (RTL arm `8'h0C: ;`). It is therefore in `no_reg_tests`.

## 4. Exclusion policy -- `env/i2c_ral_policy.svh`

Three lists, because "leave out the side-effecting registers" is not one list:

| List | Size | Meaning |
|------|------|---------|
| `no_reg_tests` | 11 | Excluded from **every** generic walk (reset values, bit bash, reg test). Exactly the guide §36 list: `INTR_STATE INTR_TEST ALERT_TEST RDATA FDATA FIFO_CTRL ACQDATA TXDATA TARGET_NACK_COUNT TARGET_ACK_CTRL BUS_RECOVERY`. |
| `no_bit_bash` | 20 | `no_reg_tests` **plus** `STATUS HOST_FIFO_STATUS TARGET_FIFO_STATUS VAL OVRD ACQ_FIFO_NEXT_DATA CONTROLLER_EVENTS TARGET_EVENTS IP_VERSION` -- live status, read-to-clear, pad samples, write-1-clear. A one-hot walk over these either provokes a side effect or fails on a value the DUT legitimately owns. |
| `no_reset_read` | 2 | `RDATA ACQDATA` -- both read `X` before the first push (observation O6). A reset-value check on them would fail for a documented reason. |

Additionally `bd_poke_ok` (17 configuration registers with a verified HDL path),
`bd_peek_ok` (`TARGET_NACK_COUNT`) and `plain_rw` (16 registers that can be
written and read back with no side effect; `TIMEOUT_CTRL` is deliberately absent
because a non-zero value there changes the timeout behaviour mid-test).

The side-effecting registers are not left untested -- they get **targeted**
sequences instead of generic walks (§8): `i2c_ral_w1c_seq` for `INTR_STATE` /
`INTR_TEST` / the event registers, `i2c_ral_access_policy_seq` for the RO/WO
policy of the data registers, and (batch 5) the FIFO and recovery tests which
drive `TXDATA`/`FDATA`/`FIFO_CTRL`/`BUS_RECOVERY` through named field handles
(`txdata.wdata`, `fdata.start`, `fifo_ctrl.fmt_flush`, ...).

## 5. Read/write masks

`writable_mask(name)` and `readable_mask(name)` return the 32-bit mask of bits
that carry data. They are used to

* compare a readback against an expected value (`value & writable_mask`), so
  reserved bits that read 0 cannot fail a test, and
* prove that reserved bits really do read 0 (`v & ~readable_mask(n) == 0` in
  `i2c_ral_reset_seq`).

Both masks are derived from the field table, and check [7] of
`scripts/check_consistency.py` recomputes them from the model: a RW field set
that does not match `writable_mask`, or a non-WO field set that does not match
`readable_mask`, is a hard failure. That check already caught two real bugs
while writing this batch:

* `BUS_RECOVERY.readable_mask` had to be `0xE` (the `trigger` bit is WO and
  always reads 0), not `0xF`;
* `TARGET_ACK_CTRL.readable_mask` had to be `0x1FF` (the `nack` bit is WO), not
  `0x8000_01FF`.

## 6. Adapter -- the two spec deviations are encoded here, not worked around

`i2c_reg_adapter` (file header documents all of this):

* **`supports_byte_enable = 1`.** `wmask(pstrb)` expands the strobes to a
  32-bit mask; `reg2bus()` sends `data = tr.data & wmask(strb)` and
  `byte_en = '1`. That is observation **O1**: the RTL stores
  `pwdata_i & wmask` and reads back `pstrb=0` quarters as 0, so a "byte write"
  through the RAL must look like a masked full-word write on the bus.
  `tb_guide_check` already proves the RTL side (`TIMING0`, `PSTRB=0b0001`,
  `PWDATA=0x000C_000C` -> `0x0000_000C`); `i2c_ral_strobe_seq` proves the RAL
  side by walking all 16 strobe values for every `plain_rw` register and then
  requiring the predictor's mirror to equal the hardware.
* **`provides_responses = 0`.** The APB driver writes `rdata`/`slverr` back into
  the request item and calls `item_done()`, so there is no separate response
  object; `bus2reg()` therefore reads the request item.
* **`status` is always `UVM_IS_OK`; `PSLVERR` is counted, not raised.** This is
  observation **O2**: the RTL performs the access *and* asserts `PSLVERR`, so a
  failed-looking bus transfer is not a failed register access. `num_slverr`
  accumulates them and `report_stats()` prints the counters; the APB scoreboard
  owns the verdict. Mapping `PSLVERR` to `UVM_NOT_OK` would make every O2 test
  report an error *after* the register value had already changed.

## 7. Predictor wiring (completed in batch 4)

`i2c_reg_predictor` is a `uvm_reg_predictor#(apb_seq_item)` with
`bind_to(ral, adapter)`. Batch 4 connects `apb_agent.monitor.ap` to
`predictor.bus_in` in `i2c_env` and calls `set_auto_predict(0)` on the map,
because auto-prediction updates the mirror inside the *sequence* -- which is
wrong for two things the DUT does:

* the bus monitor sees transactions from **any** sequence (including the raw
  APB items used by the O1/O2 tests and the I2C-bus sequences), and
* `TARGET_NACK_COUNT` is read-to-clear and `RDATA`/`ACQDATA` read `X`; explicit
  prediction with `check_on_read = 0` on the volatile registers keeps the
  mirror honest without inventing expectations for hardware-owned values.

## 8. Sequences -- `seq/i2c_reg_sequences.svh`

The right-hand column names the regression test from `tests.list` that composes
the sequence. **No new test names were introduced** -- the 38-name / 48-run
matrix is the guide's (`tests.list` header) and stays unchanged; batch 5 just
composes these sequences into those tests.

| Sequence | Checks | Composed into |
|----------|--------|---------------|
| `i2c_ral_model_check_seq` | 36 registers, unique offsets, field counts (INTR_STATE 15, CTRL 7, STATUS 11, FDATA 6, TARGET_ID 4), access strings, `STATUS/VAL/IP_VERSION` reset values. No bus traffic -- fails fast if the RAL itself is wrong. | `i2c_smoke_test`, `i2c_reg_test` |
| `i2c_ral_reset_seq` | reset value of all 34 readable registers + reserved bits read 0. Skips `RDATA/ACQDATA` (O6). | `i2c_reset_test` |
| `i2c_ral_mirror_seq` | write/read-back + mirror consistency on the 16 `plain_rw` registers, `num_iterations` rounds; restores zeros. | `i2c_reg_test` |
| `i2c_ral_bit_bash_seq` | one-hot walk over every writable bit of every non-excluded register, plus all-zero/all-ones. | `i2c_reg_test` |
| `i2c_ral_strobe_seq` | all 16 `PSTRB` values per `plain_rw` register via **raw APB items**, then requires the predictor mirror to equal the hardware value; ends with a full-word RAL write to prove the mirror is usable again. | `i2c_apb_strobe_test` (O1) |
| `i2c_ral_w1c_seq` | `INTR_ENABLE=0x7FFF`; `INTR_TEST=0x7FFF` -> `INTR_STATE=0x7FFF`; write-0 is a no-op; write-`0x7FFF` clears event bits *and* the sticky status test latches -> `0`; `INTR_TEST` reads 0; W1C of unset event bits is a no-op. | `i2c_intr_map_test`, `i2c_intr_test` |
| `i2c_ral_access_policy_seq` | reads of the WO registers return 0 without `PSLVERR`; writes to the RO registers are ignored without `PSLVERR`; `VAL` is not zeroed by a write. | `i2c_reg_test`, `i2c_apb_err_test` |
| `i2c_ral_backdoor_seq` | for the 17 `bd_poke_ok` registers: deposit every field through its HDL path, synchronize the scoreboard shadow when the register is in its plain-RW set, read through the frontdoor, then write through the frontdoor and read every field back through its path. Plus one peek of `TARGET_NACK_COUNT`. | `i2c_reg_test` (only when the hierarchy is visible) |

Each sequence keeps `num_checks` / `num_errors` and prints a summary line, so a
test can assert `seq.num_errors == 0` instead of relying on log scraping.

## 9. Backdoor policy

45 field-level HDL paths are recorded in the model (`u_reg.<signal>`, exactly
the `output reg` names of `i2c_reg_top.v`), rooted at `i2c_tb_top.dut`
(`top/i2c_tb_top.sv` instantiates `i2c_apb_top dut`). Check [7] verifies every
one of those 45 signal names exists in `rtl/i2c_reg_top.v`.

`i2c_ral_backdoor_seq` uses `uvm_hdl_check_path` / `uvm_hdl_read` /
`uvm_hdl_deposit` on those recorded field paths rather than
`uvm_reg::poke()`, for three reasons:

1. a missing or renamed path degrades to a logged skip instead of a fatal in
   the middle of a test;
2. the check is per field, so a wrong bit range in the model surfaces as a
   specific value mismatch;
3. it does not depend on how a simulator builds the implicit HDL backdoor, and
   the DPI requirement is visible in the sequence instead of hidden in UVM.

Only 17 registers are poke-able: poking a status register, a FIFO port or a
W1C register writes a value the DUT immediately overwrites, which produces a
failure that says nothing about the RTL. `TARGET_NACK_COUNT` is peek-only for
the same reason (it is read-to-clear, so even the peek is compared against the
frontdoor read taken right after it).

Backdoor access needs the hierarchy to be visible: `-voptargs=+acc` (Questa) or
`-debug_access+all` (VCS), and DPI (`UVM_NO_DPI` must not be defined). Both are
in `scripts/run_*.sh`.

## 10. Why the FIFOs are not `uvm_mem`

`TXDATA`, `RDATA`, `ACQDATA` and `ACQ_FIFO_NEXT_DATA` are modelled as
registers with a single field each. A `uvm_mem` would add nothing:

* the RTL exposes no addressable storage, only a depth-1 push/pop port per
  cycle, and there is no memory array to backdoor into;
* every access has a side effect (push, pop, flush) that a memory model cannot
  express;
* the FIFO depth/occupancy logic is verified by the I2C-bus tests and the
  scoreboard, which own the queue models.

`FIFO_CTRL` (flushes) and `TARGET_ACK_CTRL` (target auto-NACK count) are
registers with WO trigger bits for the same reason.

## 11. What the RAL cannot express (and what covers it instead)

| Behaviour | Why the RAL cannot express it | Covered by |
|-----------|------------------------------|------------|
| O1 `PSTRB` masking | `uvm_reg` writes are full-word; `byte_en` is a bus-level hint, not a data mask | `i2c_ral_strobe_seq` raw writes + `tb_guide_check` |
| O2 alias + `PSLVERR` | the RAL has no notion of "access succeeds and reports an error" | `i2c_apb_err_test`, APB scoreboard |
| Unmapped / misaligned / high addresses | not in the map by construction | `i2c_apb_err_test` (raw items) |
| 2-cycle FIFO side-effect latency (N4) | RAL reads are blocking, order is all it guarantees | `i2c_fifo_test`, RTL-only `tb_latency` precheck |
| `X` reads on `RDATA`/`ACQDATA` before the first push (O6) | a register read would have to expect `X` | reset RAL walk excludes them; RTL-only `tb_loopback` checks empty `RDATA`; empty `ACQDATA` is not separately asserted |
| ACQ STOP reservation / optional NACK annotation omission; FMT-full drop | needs depth-aware FIFO model and terminal-slot checking | `i2c_scoreboard`; directed `i2c_gc_10bit_test` saturation subscenario |

## 12. Validation status

Recorded validation in this repository:

* `python3 scripts/check_consistency.py` -> **232 checks, 0 failures**. This
  includes register offsets, fields, masks, reset values, backdoor paths, access
  policies, include order, and test-list consistency.
* `./scripts/precheck/run_precheck.sh` -> **56 checks, 0 errors** in the saved
  `docs/logs/precheck.log` result. Re-run it when Icarus Verilog is available.

Not executed: any UVM compilation or simulation. Static checks validate symbols,
offsets, field masks, paths, include order, and other structural assumptions;
they cannot catch every SystemVerilog type or simulator-specific error. Questa/VCS
compile and regression results are still required for sign-off.
