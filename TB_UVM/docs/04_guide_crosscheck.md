# 04 — User guide vs. RTL cross-check (closes `PENDING-GUIDE`)

**Status: complete.** Every `PENDING-GUIDE` item in `docs/01_rtl_analysis.md` §13/§15 is now closed
either by the guide text, by the RTL, or by **simulation against the delivered RTL**.

| Item | Value |
|---|---|
| Guide | `docs/i2c_apb_ip_user_guide.pdf`, 41 pages, generated 2026-11-17, §1–§44 + Appendix |
| RTL | `rtl/*.v`, 9 files (Verilog-2001), unchanged from the delivery |
| Method | (1) full read of the guide, (2) line-by-line comparison with the RTL, (3) **executed** directed testbenches (Icarus Verilog 12.0) that assert the claims on the real RTL |
| Executed evidence | `scripts/precheck/` — **56 checks, 0 failures** (see §1.2) |
| Still unverified | UVM/SystemVerilog layer: no UVM simulator in this sandbox. No UVM compile is claimed anywhere. |

> The guide states its own observation list was *"found while reading the RTL … None was confirmed in
> simulation here."* (§31). This document supplies that confirmation for seven of the twelve observations
> and shows exactly what each one does to a verification environment.

---

## 1. Method and reproducible evidence

### 1.1 What was compared

1. **Register-level facts** — reset values, access types, decode rules, `PSTRB` behaviour, side effects.
2. **Behavioural facts** — what the FMT encoding really does on the bus, what the ACQ/RX FIFOs receive,
   side-effect latency, NACK-halt and its recovery, interrupt bit assignment.
3. **Normative statements** — every "must"/"always" sentence in the guide that a checker could be written
   against.

### 1.2 Executed evidence (Icarus Verilog, delivered RTL, no UVM)

Three directed, self-checking Verilog-2001 testbenches were written for this cross-check. They are part of
the deliverable: `scripts/precheck/run_precheck.sh` re-runs them (`iverilog -g2005 … && vvp`).

| Testbench | Checks | What it proves |
|---|---|---|
| `tb_guide_check.v` | 26 | reset map (STATUS = `0x0000_033C`, VAL = `0xFFFF_FFFF`, IP_VERSION = `0x4932_4301`), `PSTRB` clear semantics incl. zero-strobe FDATA push, `PADDR[11:8]≠0` ⇒ PSLVERR **and** side effect (`TIMING0` becomes `0x1EAD_1EEF` from a write to `0x13C`), `PADDR[1:0]` aliasing (`0x8D`/`0x8F` → IP_VERSION), unmapped `0x90` ⇒ PSLVERR + `PRDATA=0`, WO reads 0, RO writes ignored, `intr_o = INTR_STATE & INTR_ENABLE` |
| `tb_loopback.v` | 19 | end-to-end loopback: FMT entries → bus → target ACQ (`{START,0xAA}`, `{NONE,0x11}`, `{NONE,0x22}`, `{STOP,0}`) and a 2-byte read (`{START,0xAB}`, `{STOP,0}`, RDATA `0xC4`,`0xC5`), `RDATA` reads X before the first push, both engines idle, `CONTROLLER_EVENTS`/`TARGET_EVENTS`/`TARGET_NACK_COUNT` clean |
| `tb_latency.v` | 11 | FIFO level changes **2** cycles after the APB access-phase edge, NACK halt (`CONTROLLER_EVENTS.NACK=1`, `HOSTIDLE=0`, second FMT entry kept), interrupt bit 4 = `controller_halt`, `intr_combined_o`, W1C/FMTRST recovery, NAKOK+STOP close entry returns `HOSTIDLE=1`, read of `0x118` ⇒ PSLVERR |

Captured logs: `docs/logs/tb_guide_check.log`, `tb_loopback.log`, `tb_latency.log`.

### 1.3 How the evidence is quoted below

* **[SIM]** — asserted and observed in one of the three testbenches above.
* **[RTL]** — read from the RTL source, unambiguous, not separately simulated.
* **[GUIDE]** — stated in the guide; consistent with the RTL, so accepted as the functional reference.

---

## 2. Verdict taxonomy

| Verdict | Meaning for this project |
|---|---|
| **EXPECTED** | Legal/intended behaviour; the environment models it and checks it. |
| **DOCUMENTED LIMITATION** | The guide documents the behaviour and instructs software how to live with it. Model it, check it, no bug report. |
| **SPEC DEVIATION** | Differs from APB4/I²C/OpenTitan intent, but is deliberate and documented. Test records it; scoreboard models it; flagged to the RTL owner. |
| **DESIGN BUG (candidate)** | Not documented, or documented as an open observation; a real user of the IP is harmed. Test asserts the *current* behaviour and is tagged `BUG-ACCEPTED` so a fix flips it visibly. |
| **INFO** | Neither bug nor deviation; a modelling constraint. |

---

## 3. Register map — guide §6/§7 vs. RTL

All 36 registers were compared field by field. **No field-level disagreement was found.** The table records
the three points where the *documentation of this TB* needed correcting, plus the access-type nuances that
the RAL must model.

| Off | Register | Guide access | RTL access | Reset (guide) | Reset (RTL, **[SIM]**) | Cross-check note |
|---|---|---|---|---|---|---|
| 0x00 | `INTR_STATE` | RO / W1C | RO + W1C on event bits | `0x0000_0000` | `0x0000_0000` ✔ | Status bits (0,1,2,4,10,11,12) are live, not clearable |
| 0x04 | `INTR_ENABLE` | RW | RW | `0` | `0` ✔ | |
| 0x08 | `INTR_TEST` | WO | WO, reads 0 | `0` | reads `0` ✔ | Event bits of `INTR_TEST` set latches; status bits latch sticky |
| 0x0C | `ALERT_TEST` | WO, no effect | WO stub, reads 0 | `0` | reads `0` ✔ | **DOCUMENTED LIMITATION** (= finding F3) |
| 0x10 | `CTRL` | RW, 7 bits | RW, bits [6:0] | `0` | `0` ✔ | |
| 0x14 | `STATUS` | RO, 11 bits | RO | `0x0000_033C` | **`0x0000_033C`** ✔ | ← **correction to `01_rtl_analysis.md` §5** (was listed `0x0000`): FMTEMPTY, HOSTIDLE, TARGETIDLE, RXEMPTY, TXEMPTY, ACQEMPTY are 1 |
| 0x18 | `RDATA` | RO, read pops RX | same | X | X **[SIM]** | O6 |
| 0x1C | `FDATA` | WO, push FMT | same | — | reads 0 ✔ | Posted 2 cycles after the access edge **[SIM]** |
| 0x20 | `FIFO_CTRL` | WO pulses [0],[1],[7],[8] | identical bit positions **[RTL]** | — | reads 0 ✔ | Push/pulse not gated by `PSTRB` **[SIM]** |
| 0x24 | `HOST_FIFO_CONFIG` | RW `[11:0]`,`[27:16]` | identical | `0` | `0` ✔ | |
| 0x28 | `TARGET_FIFO_CONFIG` | RW | identical | `0` | `0` ✔ | |
| 0x2C | `HOST_FIFO_STATUS` | RO `[11:0]`FMTLVL, `[27:16]`RXLVL | identical | `0` | `0` ✔ | Level trails the access by 2 cycles |
| 0x30 | `TARGET_FIFO_STATUS` | RO TXLVL / ACQLVL | identical | `0` | `0` ✔ | |
| 0x34 | `OVRD` | RW [2:0] | identical | `0` | `0` ✔ | |
| 0x38 | `VAL` | RO | RO, 16-deep oversample | `0xFFFF_FFFF` | `0xFFFF_FFFF` ✔ | |
| 0x3C–0x4C | `TIMING0..4` | RW | identical field positions | `0` | `0` ✔ | Zero is **not** a usable configuration, see §7 (O10) |
| 0x50 | `TIMEOUT_CTRL` | RW VAL[29:0], MODE[30], EN[31] | identical | `0` | `0` ✔ | O12 |
| 0x54 | `TARGET_ID` | RW 4×7 bits | identical | `0` | `0` ✔ | `MASK=0` disables an entry — **[SIM] reproduced**: with `MASK0=0` the target ignores a matching address |
| 0x58 | `ACQDATA` | RO, read pops ACQ | same | X | X **[SIM]** | O6 |
| 0x5C | `TXDATA` | WO, push TX | same | — | reads 0 ✔ | |
| 0x60 | `HOST_TIMEOUT_CTRL` | RW VAL[19:0] | identical | `0` | `0` ✔ | Two users (see Q6) |
| 0x64 | `TARGET_TIMEOUT_CTRL` | RW VAL[30:0], EN[31] | identical | `0` | `0` ✔ | |
| 0x68 | `TARGET_NACK_COUNT` | RO, read-clear, saturates | same, clear 1 cycle **after** the read | `0` | `0` ✔ | RAL implication F7 |
| 0x6C | `TARGET_ACK_CTRL` | NBYTES [8:0] RW-live, NACK [31] WO | same; write needs `PSTRB[0]|[1]` **[RTL]** | `0` | `0` ✔ | Read returns the **core** counter → volatile in RAL (F6) |
| 0x70 | `ACQ_FIFO_NEXT_DATA` | RO | RO = target `shift_q` | `0` | `0` ✔ | |
| 0x74 | `HOST_NACK_HANDLER_TIMEOUT` | RW VAL[30:0], EN[31] | identical | `0` | `0` ✔ | |
| 0x78 | `CONTROLLER_EVENTS` | RO/W1C [3:0] | same | `0` | `0` ✔ | W1C is set-dominant (F1) |
| 0x7C | `TARGET_EVENTS` | RO/W1C [2:0] | same; [1],[2] mirror controller events | `0` | `0` ✔ | F2 |
| 0x80 | `EXT_CTRL` | RW GC[0],ADDR10[1],FILTER[4:2],DMA_TX[5],DMA_RX[6] | identical **[RTL]** | `0` | `0` ✔ | |
| 0x84 | `TARGET_ID10` | RW [9:0] | identical | `0` | `0` ✔ | |
| 0x88 | `BUS_RECOVERY` | TRIG[0] WO, BUSY[1], SDA_STUCK[2], SCL_STUCK[3] | identical | `0` | `0` ✔ | |
| 0x8C | `IP_VERSION` | RO | RO constant | `0x4932_4301` | `0x4932_4301` ✔ | |
| 0x90–0xFC | unmapped | PSLVERR | PSLVERR, `PRDATA=0` | — | ✔ **[SIM]** | |
| > 0xFF | out of window | PSLVERR | PSLVERR **+ access executes** | — | ✔ **[SIM]** | O2 |

### 3.1 Interrupt map (guide §7 vs. RTL)

The guide's 15-bit table and the RTL's `intr_status_live` / `intr_event_set` vectors agree **bit for bit**;
`INTR_EVENT_MASK = 15'b110_0011_1110_1000` **[RTL]** defines the split.

| Bit | Source | Kind | Bit | Source | Kind |
|---|---|---|---|---|---|
| 0 | `fmt_threshold` | status | 8 | `sda_unstable` | event |
| 1 | `rx_threshold` | status | 9 | `cmd_complete` | event |
| 2 | `acq_threshold` | status | 10 | `tx_stretch` | status |
| 3 | `rx_overflow` | event | 11 | `tx_threshold` | status |
| 4 | `controller_halt` | **status (live)** | 12 | `acq_stretch` | status |
| 5 | `scl_interference` | event | 13 | `unexp_stop` | event |
| 6 | `sda_interference` | event | 14 | `host_timeout` | event |
| 7 | `stretch_timeout` | event | | | |

**Modelling consequence (corrects a common assumption):** there is *no* dedicated NACK interrupt. A NACK
shows up as bit 4 `controller_halt`, which is a **live** status bit derived from `CONTROLLER_EVENTS`, so it
cannot be cleared through `INTR_STATE` — it drops when the software clears `CONTROLLER_EVENTS`. **[SIM]**
observed: after a NACK, `INTR_STATE = 0x0010` and `intr_combined_o = 1`.

---

## 4. The twelve guide observations — verdicts and evidence

Numbering follows the guide (§31). The mapping to the numbered list used in `01_rtl_analysis.md` §13.1 is
given so both documents stay navigable.

| Guide | `01_rtl_analysis` # | Claim | Verdict | Evidence | What the UVM env does about it |
|---|---|---|---|---|---|
| **O1** | 1 | `PSTRB` clears unstrobed lanes; zero-strobe writes still push | **SPEC DEVIATION** (APB4 §4.1 expects unstrobed lanes to hold) | **[SIM]** `TIMING0=0x000C000C` written with `PSTRB=0001` reads back `0x0000_000C`; `PSTRB=0000` clears it to 0; a zero-strobe `FDATA` write still pushes (FMT level 0→1) | RAL adapter reports *masked* data with all lanes enabled; predictor mirrors the hardware; `cg_strb` covers all 16 strobe values; bit-bash sequences never use partial strobes for read-modify-write |
| **O2** | 2 | `PADDR[11:8]≠0` ⇒ PSLVERR but the access still happens | **SPEC DEVIATION** (documented in guide §14) | **[SIM]** write `0x13C = 0xDEADBEEF` ⇒ `PSLVERR=1` **and** `TIMING0 = 0x1EAD_1EEF`; a read of `0x13C` returns the aliased register with `PSLVERR=1`; read of `0x118` pops RX | Scoreboard's PSLVERR rule models decode **and** the side effect; `i2c_apb_err_test` step 3 reports the side effect explicitly; RAL predictor must apply the write despite the error |
| **O3** | 12 | `host_cmd_complete` used before its declaration; fixed 2026-11-17, never compiled | **EXPECTED (fixed)** | **[RTL]** delivered `i2c_core.v` line 282 declares it before `u_controller`; `i2c_core.v.orig` is the *old* file | `rtl.f` compiles `i2c_core.v` only; `.orig` excluded; Icarus elaborates cleanly, Verilator lints 0 errors |
| **O4** | 3 | FMT/TX writes into a full FIFO are dropped silently (RX has `rx_overflow`) | **DOCUMENTED LIMITATION** | **[RTL]** `overflow_o` of the FMT and TX FIFOs is unconnected; only RX drives `evt_rx_overflow` | Scoreboard counts *consumed* entries, never "written" ones; `SB_EXCL_FMT_DROP` for deliberate overflow tests; `cg_level`/`c_fmt_full` cover the event |
| **O5** | 4 | ACQ saturation must not consume the slot reserved for a transaction STOP; optional NACK-byte annotation may be omitted at the boundary | **CORRECTED AND DIRECTED-TESTED** in current source; earlier design-bug candidate resolved | **[RTL]** address acceptance reserves space for marker plus STOP; normal data ACK backpressures when reserve is unavailable; NACK annotation is emitted only when reserve remains. `TI_A10_ACK` defers 10-bit START/RESTART enqueue until capacity is approved. | Scoreboard checks STOP reserve/ACK safety and counts optional NACK annotation omission; `i2c_gc_10bit_test` saturation scenario checks a retained STOP. Owner-provided Questa logs pass seeds 1–5. |
| **O6** | 5 | RDATA/ACQDATA read X before the first push | **DOCUMENTED LIMITATION** (simulation artefact, memory without reset) | **[SIM]** `RDATA = 32'h0000_00XX` right after reset; ACQ empty read returns X | `reset`/`reg` tests skip `0x18`/`0x58`; the "PRDATA known" assertion excludes those two offsets while the FIFO is empty |
| **O7** | 6 | `PRDATA`/`PSLVERR` are combinational from `PADDR` | **INFO** (legal APB, timing note) | **[RTL]** both in one `always @(*)` with a 36-way case | Assertions gate on `PSEL && PENABLE`; the monitor samples in the access phase only |
| **O8** | 7 | The target fetches the next TX byte on ACK; a following STOP loses it, and bit 7 = 0 blocks the STOP | **DOCUMENTED LIMITATION** (normal I²C behaviour after a protocol violation) | **[RTL]** `TI_RACK → TI_RLOAD` pops TX; `sda_o` held low while the byte waits | TX model pops on ACK (depth-1 prefetch); `unexp_stop` test uses a TX byte with bit 7 = 1 exactly as the guide prescribes |
| **O9** | 8 | An FMT entry without `START` on an idle bus is sent as raw clocks | **SPEC DEVIATION** (differs from OpenTitan; software must always start with `START`) | **[SIM]** observed while a deliberately malformed entry was left in the FIFO: after a transaction closed, the orphan entry produced 8 SCL pulses with no START; the target stayed in `WAIT_STOP`, the controller ended in `ST_NACK_HOLD` and `STATUS.HOSTIDLE` stayed 0 | Director test `i2c_ctrl_no_start`; bus monitor reports no START; scoreboard Stage 2 refuses the transaction and is switched off for this test only |
| **O10** | 9 | Timing registers reset to 0 and are unchecked; 1-cycle phases cannot be followed by the 3-cycle input path | **DESIGN BUG (candidate)** — the reset configuration of the controller is unusable outside loopback | **[SIM] measured**: with all timing registers 0, the first non-loopback transfer raises **`ARBITRATION_LOST` (`CONTROLLER_EVENTS=0x8`) plus `scl_interference`/`sda_interference` (`INTR_STATE=0x50`)** because the delayed (`sync+filter = 3 cycles`) SDA/SCL feedback is compared against the 1-cycle phases. With `TLOW=THIGH=20` the same transfer completes normally | Every test that starts the controller programs `TIMING0..4` first (helper in the base vseq); `i2c_timing_zero_test` reproduces the failure and is tagged `BUG-ACCEPTED`; the bus monitor's START/STOP detector is edge-based, so it is immune |
| **O11** | 10 | Bus recovery does not wait for a stretched clock and reuses `TLOW`/`THIGH` without `T_R`/`T_F` | **DOCUMENTED LIMITATION** | **[RTL]** `R_CLK_H` exits on `tcnt ≥ THIGH` only | `recovery` test counts SCL pulses rather than asserting per-edge timing; the expected pulse counts are derived from the RTL, not assumed |
| **O12** | 11 | One enable/value pair serves three functions | **DOCUMENTED LIMITATION** | **[RTL]** consumed by controller (stretch, bus timeout) and by the stuck-low detector | Tests isolate one user at a time; `cg_timeout` crosses `EN × MODE × user` |

**Current summary:** O5 is corrected and targeted-tested in the current source; O10 remains a zero-timing bug candidate, and O9 is an RTL/spec deviation. O1 and O2 are confirmed APB behavior deviations; other observations are documented limitations or expected behaviors. This status supersedes the original cross-check summary.

---

## 5. Findings produced by this cross-check (not in the guide)

| ID | Finding | Evidence | Verdict | Consequence |
|---|---|---|---|---|
| **N1** | **A `READB` bit on the address/`START` entry breaks the transfer.** If software writes `{START, READB, addr}`, the controller releases SDA for the whole address byte (the "send the byte" path is gated on `!reading`), the bus therefore carries `0xFF`, no target matches, the address is NACKed and the controller halts. | **[SIM]** with `{START=1, READB=1, 0xAB}`: SDA is never driven, `shift_q` reaches `0xFF`, `CONTROLLER_EVENTS.NACK=1`, controller `→ ST_NACK_HOLD`. With `{START=1, READB=0, 0xAB}` followed by `{READB=1, STOP=1, 2}` the same read completes: ACQ `{START,0xAB}`,`{STOP,0}`, RDATA `C4`,`C5`. | **DOCUMENTATION GAP + RTL robustness** — the guide's programming model (§8.3) is correct, but its field table ("`READB`: read FBYTE bytes instead of sending FBYTE") allows the broken encoding, and the RTL silently accepts it instead of flagging it | **All controller-read stimulus in this TB uses `READB=0` on the address entry** (helper `i2c_vseq_fmt_read()` asserts it). `cg_fdata` has an explicit cross `START × READB` so the illegal combination is visible; `i2c_reg_test` step 4 covers the legitimate combinations only |
| **N2** | **`HOSTIDLE` does not come back after a NACK until a new FMT entry arrives.** Clearing `CONTROLLER_EVENTS` with an empty FMT FIFO leaves the FSM in `ST_NACK_HOLD` forever (`host_halted=1`, `HOSTIDLE=0`). | **[SIM]** W1C + `FMTRST` ⇒ `CONTROLLER_EVENTS=0`, `FMT=0`, `HOSTIDLE=0`; then one `{NAKOK, STOP, 0x5A}` entry ⇒ transfer closes and `HOSTIDLE=1` | **DESIGN LIMITATION** (guide §8.6 says "recover and close with a NAKOK + STOP entry") | Tests never poll `STATUS.HOSTIDLE` as the sole completion condition after a NACK; the vseq uses the documented close sequence (`FMTRST` → W1C → NAKOK+STOP entry) and then waits on `cmd_complete` |
| **N3** | **Recovery order is significant.** `FMTRST` before the W1C leaves the controller waiting; W1C before `FMTRST` lets it resume on the orphan entry, opening a transaction that is never closed. | **[SIM]** W1C first, `FMTRST` second ⇒ `HOSTIDLE` stays 0 with `FMT=0` and an open transaction | **DOCUMENTED LIMITATION** | Encoded as a directed sub-test (`i2c_nack_test` step 5) and as a coverage bin of the recovery sequence order |
| **N4** | **FIFO side effects appear 2 cycles after the APB access-phase edge** (one register stage for the APB write pulse, one for the FIFO pointer update), not 1. | **[SIM]** `lat_fmt = 2` measured on the FMT level | **INFO** | Stage-1 level checking uses a ±2 tolerance in the cycle after an access; the guide's "within 1" is conservative enough but is documented here with the exact number |
| **N5** | **`TARGET_ID.MASK=0` disables a match** (the match term requires a non-zero mask). | **[SIM]** accidental reproduction: a mis-packed `MASK0=0` made the target ignore `0x55`; corrected to `0x7F` and the transfer worked | **INFO** (= guide §TARGET_ID) | `target` test drives exact, masked and mask-0 addresses (`0x55`, `0x70–0x73`, mask-0 entry) |
| **N6** | **The controller's arbitration/interference checks are the first thing to fail in an under-configured setup**, and they fail *before* any transfer, which can be mistaken for a wiring problem. | **[SIM]** see O10 | **INFO** | Bring-up note added to `README.md` and `docs/03_validation_log.md`: if `ARBITRATION_LOST` appears on the very first write, check `TIMING0..4` before the testbench |

---

## 6. Timing: guide §9 formulas vs. measurement

| Quantity | Guide §9 | Measured **[SIM]** (`TLOW=20, THIGH=20, T_F=1, T_R=1, THD_DAT=TSU_DAT=10`) | Comment |
|---|---|---|---|
| SCL low phase | `max(TLOW+T_F, THD_DAT+TSU_DAT) + 1` | **25 cycles** (formula: 21) | +4 comes from the 3-cycle input path (`2-Flop sync + filter register`) that must see the fall before the counter starts |
| SCL high phase | `THIGH + T_R` | **21 cycles** ✔ | matches |
| SCL period | `TLOW+T_F+THIGH+T_R+7` (≈ 49) | **46 cycles** | the guide's `+7` over-estimates by ≈3; the "+4" belongs to the low phase and "+0" to the high phase |
| Filter delay `FILTER_SEL=0..4` | 3/4/6/10/18 cycles | matches the RTL's `sync(2) + filter register(1) + threshold(0/1/3/7/15)` **[RTL]** | |
| Target ACK latency | ≈5 cycles, so the controller low phase must be ≥ ~6 cycles | consistent with the measured low phase of 25 | The **minimum usable configuration** is `TLOW+T_F ≥ 4` and `THIGH+T_R ≥ 4`; below that O10-style spurious events appear |

**Action:** the timing tests *measure* the phases instead of asserting the guide's formula; the formula is
kept as a range check with the corrected `+4/+0` decomposition, and the difference is reported as a minor
documentation imprecision (not a functional issue).

---

## 7. Behavioural constraints the stimulus must respect (all evidence-backed)

1. **Every transaction begins with a `START` entry** (O9).
2. **Only the last data entry of a write carries `STOP`** — an earlier `STOP` ends the transaction and the
   next entry becomes raw clocks. Verified: a 2-byte write with `STOP` on both data entries produced
   `{START,0xAA},{NONE,0x11},{STOP}` plus a bogus raw-clock phase.
3. **The address entry of a read carries `READB=0`; the `R/W` bit lives in `FBYTE`** (N1).
4. **`TIMING0..4` must be programmed before the controller is enabled** (O10). Minimum usable:
   `max(TLOW+T_F, THD_DAT+TSU_DAT) ≥ 4` and `THIGH+T_R ≥ 4`.
5. **`TARGET_ID.MASK=0` disables the entry**; `MASK=0x7F` is exact (N5).
6. **A NACK halt is closed with `FMTRST` → W1C → `{NAKOK, STOP}` entry**, in that order (N2, N3).
7. **Never read RDATA/ACQDATA before the first push** unless the test intends to observe X (O6).
8. **Loopback (`CTRL.LLPBK`) bypasses the input synchroniser** — the feedback is the FSM's own output, so
   loopback tests cannot expose O10-style timing problems. Debugging rule: if a transfer works in loopback
   and fails on the pads, suspect the timing configuration first.

---

## 8. Test plan reconciliation

The guide's Part D specifies **23 UVM tests / 48 runs** (`tests.list`). This project keeps those 23 names as
the **canonical regression** and expands each into the directed cases required by the brief (≥150 tests,
families A–L). Nothing is dropped or renamed.

| Guide test | Family (this project) | Expansion added by this project |
|---|---|---|
| `smoke`, `reset`, `reg`, `apb_err` | A reset/register/APB4 | all 36 offsets incl. aliasing and `PADDR[11:8]`, all 16 `PSTRB` values, `PPROT` inertness, back-to-back transfers, reset during a transfer |
| `intr` | G interrupt/DMA | 15 sources one by one + all together, `INTR_TEST` sticky behaviour, combined line, 15-source mapping test |
| `host_wr`, `host_rd`, `rep_start` | C controller | 1…62 byte writes, `RCONT` chains, exact-64 reads, `FBYTE=0` (256) reads, NAKOK/STOP combinations, N1 negative test |
| `target`, `gc_10bit`, `nack`, `unexp_stop`, `host_timeout` | D target | address match and general call, 10-bit head/low-byte checks, normal ACQ START/data/STOP entry contents, NACK count and host-timeout behaviour |
| `stretch`, `bus_timeout`, `tgt_timeout`, `ack_ctrl` | H stretch/timeout | stretch below/above limit, both directions, ACQ-full NACK, `NACK_ADDR_AFTER_TIMEOUT` both values, ACK-control NBYTES/NACK |
| `fifo` | E FIFO | all four FIFOs: levels, thresholds both directions, full/empty flags, drop-while-full, `FIFO_CTRL` reset pulses, RX overflow keeping the first 64 bytes |
| `ovrd_llpbk`, `arb`, `recovery`, `filter` | J fault injection | OVRD values 0–7, VAL sampling, SCL/SDA interference, arbitration release, 9-pulse recovery, filter lengths 0–4 |
| `random` | L stress | 12–24 mixed steps, 3 PCLK frequencies, seeds from `tests.list` |

**Tests the guide lists as "still to be written"** (§42) are added in this project: multi-controller bus
monitor (`CTRL.MULTI_CONTROLLER_MONITOR_EN`), `TX_STRETCH_CTRL_EN` with `TARGET_EVENTS.TX_PENDING`,
`sda_unstable`, 256-byte reads (`FBYTE=0`), the target stretch timeout **in a read** (0xFF returned — **[SIM]**
observed as `RDATA=0xFF` when the target released SDA), and reset in the middle of a transfer.

**Sign-off criteria** adopted verbatim from guide §42 plus this project's additions: no UVM_ERROR/UVM_FATAL,
assertions included, every covergroup bin hit or waived, RTL code coverage reviewed, all observations closed.

---

## 9. Coverage reconciliation

The guide defines 13 covergroups (§38). This project implements those 13 as the *mandatory* set
(`cg_apb, cg_strb, cg_fdata, cg_ctrl, cg_ext_ctrl, cg_timeout, cg_intr, cg_status, cg_ctrl_evt, cg_tgt_evt,
cg_level, cg_bus, cg_acq`) with the same sampling points, and adds the ones this project needs for the
brief's ≥23-covergroup requirement (`cg_target_addr`, `cg_bus_recovery`, `cg_llpbk`, `cg_reset_state`,
`cg_timing`, `cg_dma`, `cg_acq_next`, `cg_halt_recovery`, `cg_pclk`, `cg_xcheck`).

The guide's own "known gaps" (its `cg_level` bins 63/full for TX and ACQ, `TX_PENDING`) are closed here by
reading the level register at the moment the FIFO is full, and by the `tx_stretch_ctrl` test.

---

## 10. Closure of `01_rtl_analysis.md` §15 (Q1–Q10)

| # | Question | Answer | Source |
|---|---|---|---|
| Q1 | Normative reset values | `VAL=0xFFFF_FFFF`, `IP_VERSION=0x4932_4301`, `STATUS=0x0000_033C`, all others 0; `TARGET_ID10`, `TIMING*` = 0 | Guide §6 + **[SIM]** |
| Q2 | Is "raw clocks without START" a bug? | Documented as O9; software must always send `START`. Treated as **spec deviation**, tested, tagged `BUG-ACCEPTED` | Guide §31 O9 |
| Q3 | Silent FMT/TX drops intended? | Yes — documented limitation O4; software checks `FMTFULL`/`TXFULL` or the level | Guide §31 O4 |
| Q4 | `ALERT_TEST` intent | Deliberate stub kept for OpenTitan software compatibility; no alert output | Guide §7 |
| Q5 | Multi-controller join protocol | `CTRL.MULTI_CONTROLLER_MONITOR_EN` enables bus-free tracking; the guide lists the test as **not yet written**; this project writes it and also carries F5 (enable loads `bus_free` from the enable state) as a bug candidate | Guide §7, §42 |
| Q6 | Is `HOST_TIMEOUT_CTRL` dual-purpose? | Yes, intentionally: (1) target host-inactivity timeout, (2) bus-monitor free detection | Guide §7 |
| Q7 | Legal minimum `TIMING*` | Not stated numerically; **measured here**: `max(TLOW+T_F, THD_DAT+TSU_DAT) ≥ 4`, `THIGH+T_R ≥ 4` (below that, O10 events appear) | **[SIM]** |
| Q8 | DMA policy with both engines enabled | Not addressed by the guide; the RTL selects the host FIFOs whenever `ENABLEHOST=1` (F4). Classified **design limitation**, documented, tested as implemented | **[RTL]** |
| Q9 | 10-bit head match format | `11110`, `TARGET_ID10[9:8]`, `R/W`, then the low byte must equal `TARGET_ID10[7:0]` — exactly the RTL's `a10_head` term | Guide §TARGET_ID10 |
| Q10 | Coverage closure goals | Every bin hit or waived with a reason; RTL statement/branch/FSM 100 % or waived; toggle on ports | Guide §42 |

---

## 11. Residual items

1. **No UVM compile in this environment.** Everything in `env/ seq/ test/` is checked statically
   (`scripts/check_consistency.py`, now 232 structural checks) but never compiled. The first Questa run will
   surface tool-level issues; the guide's own bring-up list (§44) is reproduced in `README.md`.
2. **The guide's directed TB was not among the supplied project inputs** — only its description (24 tests, `TB/tb_i2c_apb_top.v`) was available.
   Nothing from it could be reused; the tests were reconstructed from the descriptions and the RTL.
3. **`i2c_core.v.orig`** stays excluded; the delivered `i2c_core.v` is the fixed file (O3 confirmed).
4. **The `+7` period formula** is approximate by ~3 cycles; timing checks use measured values.

---

## 12. Change log

| Date | Change |
|---|---|
| 2026-11-30 | Guide ingested (41 pages). 36-register map compared: no field-level disagreement; `STATUS` reset corrected to `0x0000_033C`. Observations O1–O12 classified with simulation evidence. New findings N1–N6. Three precheck testbenches added (`scripts/precheck/`, 56 checks, 0 failures). Q1–Q10 closed. Test/coverage reconciliation with guide Part D. |
