# Phase 0 — RTL and Document Analysis

**Project:** BMS I2C Controller/Target IP — UVM verification environment
**Analyst:** DV (Phase 0 deliverable)
**Date:** 2026-11-30
**RTL baseline:** `RTL_BMS.zip` → 9 synthesizable Verilog-2001 files, 3,182 lines
**Elaboration check:** `iverilog -g2005 -Wall` → **0 errors, 0 warnings** (see §13.2)

---

## 0. Inputs supplied vs. inputs required

| Input | Status | Consequence |
|---|---|---|
| RTL source (9 × `.v`) | **Received** | Treated as source of truth |
| `i2c_apb_ip_user_guide.pdf` | **RECEIVED 2026-11-30** (41 pages, `docs/`) | Read in full (§1–§44 + Appendix). Cross-check in `docs/04_guide_crosscheck.md`; all `PENDING-GUIDE` items are closed. Register map below is RTL-derived **and** guide-confirmed. |
| Existing directed TB | **Not included** in the supplied input bundle | Nothing to reuse; no pre-existing checks to preserve |
| Existing UVM env | **Not included** in the supplied input bundle | Green-field environment |
| Simulation scripts / filelists | **Not present** | Provided here in `scripts/`, `rtl.f`, `tb.f` |
| `i2c_core.v.orig` | Received (not RTL) | Differs from `i2c_core.v` by one declaration move — see §13.3. Excluded from compile. |

> **Guide status:** received and cross-checked — see `docs/04_guide_crosscheck.md`. The 36-register map, the 15-bit interrupt map and the timing tables agree with the RTL field by field; the twelve §31 observations are classified there with **simulation evidence** (56 directed checks in `scripts/precheck/`, 0 failures). Remaining open items are functional-intent questions only (§15, now answered).

---

## 1. RTL hierarchy and connectivity

```
i2c_apb_top                        (rtl/i2c_apb_top.v, 307 lines)
├── u_reg      : i2c_reg_top       (565)  APB4 slave, all CSRs, interrupt state
└── u_core     : i2c_core          (396)  #(FIFO_DEPTH=64, FIFO_ADDRW=6)
    ├── u_filter_scl : i2c_input_filter   (59)   2-FF sync + programmable glitch filter
    ├── u_filter_sda : i2c_input_filter   (59)
    ├── u_fmt_fifo   : i2c_fifo #(WIDTH=13,DEPTH=64,ADDRW=6)   (75)
    ├── u_rx_fifo    : i2c_fifo #(WIDTH=8, DEPTH=64,ADDRW=6)
    ├── u_tx_fifo    : i2c_fifo #(WIDTH=8, DEPTH=64,ADDRW=6)
    ├── u_acq_fifo   : i2c_fifo #(WIDTH=11,DEPTH=64,ADDRW=6)
    ├── u_monitor    : i2c_bus_monitor    (135)   bus-free tracking, stuck-low detect
    ├── u_recovery   : i2c_bus_recovery   (114)   9-pulse bus clear
    ├── u_controller : i2c_controller_fsm (519)   master engine (16 states)
    └── u_target     : i2c_target_fsm     (616)   slave engine (11 states)
```

Nothing else exists in the hierarchy. **There is no clock-domain crossing**: `pclk_i` == `clk_i`; every block is single-clock, async active-low reset (`presetn_i`, `rst_ni`).

### 1.1 Top-level port list (verbatim from RTL)

| Group | Port | Dir | Width | Notes |
|---|---|---|---|---|
| Clock/reset | `pclk_i` | in | 1 | single clock for entire IP |
| | `presetn_i` | in | 1 | **async assert, async de-assert** (no reset synchroniser in RTL) |
| APB4 slave | `psel_i` | in | 1 | |
| | `penable_i` | in | 1 | |
| | `pwrite_i` | in | 1 | |
| | `paddr_i` | in | 12 | decode uses `paddr_i[7:2]` only |
| | `pwdata_i` | in | 32 | masked by `pstrb_i` |
| | `pstrb_i` | in | 4 | byte lanes, `1` = lane written |
| | `pprot_i` | in | 3 | **accepted but functionally unused** (`wire unused_pprot`) |
| | `prdata_o` | out | 32 | **combinational**, valid only during access phase |
| | `pready_o` | out | 1 | **tied 1'b1** (zero wait states) |
| | `pslverr_o` | out | 1 | **combinational**, `psel & penable` gated |
| I2C pads | `scl_i` / `sda_i` | in | 1 | raw pad inputs (no internal pull-up) |
| | `scl_o` / `sda_o` | out | 1 | **1 = release (high-Z), 0 = drive low** |
| Interrupts | `intr_o` | out | 15 | masked; bit map in §6 |
| | `intr_combined_o` | out | 1 | `assign intr_combined_o = \|intr_o;` |
| DMA | `dma_tx_req_o`, `dma_rx_req_o` | out | 1 | level, gated by `EXT_CTRL` + threshold |

**Pad-cell convention used by the IP (integrator contract):**
```verilog
assign SCL = scl_o ? 1'bz : 1'b0;   // never actively driven high
assign SDA = sda_o ? 1'bz : 1'b0;
```
The TB bus model must reproduce exactly this: **no participant may drive a hard 1.**

---

## 2. Module-by-module functional summary

| Module | Functionality | Key state | Reset behaviour |
|---|---|---|---|
| `i2c_apb_top` | Structural top; also `intr_combined_o = \|intr_o`. Registers↔core wiring only. | none | — |
| `i2c_reg_top` | APB4 decode, all 36 CSRs, interrupt state/enable/test, W1C latches, controller/target event latches, FIFO push/pop/reset pulse generation, `IP_VERSION` | `intr_event_q`, `intr_test_q`, `intr_enable_q`, `ce_*_q`, `te_*_q`, `target_nack_count_q` | all zero; `VAL` inputs from core read `16'hFFFF` |
| `i2c_core` | Pad output combine (wired-AND of controller/target/recovery, override mux), line loopback, VAL sampling, FIFO instantiation + level pad, interrupt assembly, DMA gating | `val_scl_rx_o`, `val_sda_rx_o` | VAL = `16'hFFFF` |
| `i2c_input_filter` | 2-FF synchroniser then glitch filter (thresholds 0/1/3/7/15 stable cycles) | `sync1_q/sync2_q`, `cnt_q`, `out_o` | `out_o = 1` (idle high) |
| `i2c_fifo` | Synchronous FIFO, FWFT read, level, full/empty, sync clear, overflow/underflow pulses | `mem`, `wptr_q`, `rptr_q` | pointers 0, **memory not initialised (X)** |
| `i2c_controller_fsm` | Master: START/repeated START/STOP, byte TX/RX, per-phase timing, stretch wait, arbitration loss, interference, NACK hold + handler timeout, bus timeout | `state_q`, `bit_idx_q`, `bytes_left_q`, counters | `scl_o=sda_o=1`, `ST_IDLE` |
| `i2c_target_fsm` | Slave: 2×7-bit match w/ masks, general call, 10-bit, TX/RX, ACQ annotation, stretch (ACQ full / TX empty / TX_PENDING / ACK-ctrl), stretch & host timeouts, NACK count | `state_q`, `shift_q`, `tx_shift_q`, `stretched_q`, `stretch_acc_q` | `scl_o=sda_o=1`, `TI_IDLE` |
| `i2c_bus_monitor` | Bus-free/busy tracking, STOP+t_BUF, idle timeout, stuck-low status | `bus_free_o`, `idle_cnt_q`, `buf_cnt_q`, `after_stop_q` | `bus_free_o = 1` |
| `i2c_bus_recovery` | 9-clock bus clear + STOP, takes over pads while `active_o` | `state_q`, `pulse_cnt_q` | `scl_o=sda_o=1`, `active_o=0` |

---

## 3. Internal interfaces worth probing (real hierarchies only)

These are the **only** hierarchical paths the environment may use. Every one was verified against the elaborated netlist.

| Path | Signal | Width | Why useful |
|---|---|---|---|
| `i2c_apb_top.u_core.u_fmt_fifo` | `level_o`, `full_o`, `empty_o`, `rdata_o`, `rvalid_o` | 7/1/1/13/1 | FMT model cross-check |
| `i2c_apb_top.u_core.u_rx_fifo` | same | 7/1/1/8/1 | RX model cross-check |
| `i2c_apb_top.u_core.u_tx_fifo` | same | 7/1/1/8/1 | TX model cross-check |
| `i2c_apb_top.u_core.u_acq_fifo` | same | 7/1/1/11/1 | ACQ model cross-check |
| `i2c_apb_top.u_core.u_controller` | `state_q[3:0]`, `bit_idx_q[3:0]`, `bytes_left_q[8:0]`, `cmd_readb_q` | — | FSM legal-state + coverage |
| `i2c_apb_top.u_core.u_target` | `state_q[3:0]`, `bit_cnt_q[3:0]`, `matched_q`, `reading_q`, `stretching_q` | — | FSM legal-state + coverage |
| `i2c_apb_top.u_core.u_monitor` | `bus_free_o`, `start_det_o`, `stop_det_o` | 1 | Bus-state cross-check |
| `i2c_apb_top.u_core` | `scl_flt`, `sda_flt`, `scl_sync`, `sda_sync`, `bus_free`, `acq_space2` | 1 | Filter latency / bus-free reference |

Everything else is observed through **APB, bus pins, `intr_o`, and DMA pins**. The probe monitor is optional and gated by `cfg.en_probe_monitor`; no checker depends on it for pass/fail (see §14).

---

## 4. Clock, reset, and latency model

| Item | Value (from RTL) |
|---|---|
| Clock | single `pclk_i`; no minimum stated; TB default 100 MHz (10 ns) |
| Reset | `presetn_i` async assert / async release; **RTL adds no reset synchroniser** → TB must drive it synchronously or expect X-propagation risk |
| APB transfer | 2 cycles minimum (setup + access); `PREADY` = 1 always |
| Register write → side effect | **1 clock latency**: `fmt_fifo_wvalid_o`, `tx_fifo_wvalid_o`, `rx_fifo_rready_o`, `acq_fifo_rready_o`, `fifo_*rst_o`, `bus_recovery_trig_o`, `ack_ctrl_*` are all registered pulses that assert **one cycle after** the APB access phase |
| Register write → readable | 2nd cycle after access (matching the pulse) |
| RDATA read | `prdata_o` samples the FIFO head **combinationally during the access phase**; the pop happens 1 cycle later (`rx_fifo_rready_o`) |
| Input path latency | `scl_i` → `scl_flt` = 2 FF (sync) + filter (0–15 cycles depending on `EXT_CTRL.FILTER_SEL`); TB must never assume 1-cycle visibility |
| Target `scl_rise/scl_fall` | 1 further cycle of delay vs `scl_flt` (`scl_q` in target FSM) |
| Interrupt latency | event pulse → `intr_event_q` (1 cyc) → `intr_o` (combinational with enable) |

---

## 5. Register map — 36 registers, extracted from RTL

`addr = {paddr_i[7:2], 2'b00}` → `paddr_i[1:0]` **ignored** (no misalignment error).
`wdata = pwdata_i & wmask(pstrb_i)` → **unstrobed lanes read as 0 inside the register file**
(this is the root cause of observation #1: partial-strobe writes clear unstrobed fields).
`pslverr_o = psel & penable` when `paddr_i[11:8] != 0` **or** the offset is unmapped.

| Offset | Name | Access (RTL truth) | Fields [msb:lsb] | Reset | Side effects / notes |
|---|---|---|---|---|---|
| 0x00 | `INTR_STATE` | RO + **W1C** (event bits) | `[14:0]` mixed | 0x0000 | Write-1-clears event bits **and** `intr_test_q`; status bits (0,1,2,4,10,11,12) are live, not clearable |
| 0x04 | `INTR_ENABLE` | RW | `[14:0]` | 0x0000 | 1 bit per source |
| 0x08 | `INTR_TEST` | WO (reads 0) | `[14:0]` | 0x0000 | Event bits → `intr_event_q`; status bits → **sticky** `intr_test_q` (cleared only by 0x00 write) |
| 0x0C | `ALERT_TEST` | WO (reads 0) | `[0]` (ignored) | — | **Stub**: no alert sender in this deliverable; write has no effect |
| 0x10 | `CTRL` | RW | `[0]` ENABLEHOST, `[1]` ENABLETARGET, `[2]` LLPBK, `[3]` NACK_ADDR_AFTER_TIMEOUT, `[4]` ACK_CTRL_EN, `[5]` MULTI_CONTROLLER_MONITOR_EN, `[6]` TX_STRETCH_CTRL_EN | 0x00 | |
| 0x14 | `STATUS` | RO | `[0]` FMTFULL, `[1]` RXFULL, `[2]` FMTEMPTY, `[3]` HOSTIDLE, `[4]` TARGETIDLE, `[5]` RXEMPTY, `[6]` TXFULL, `[7]` ACQFULL, `[8]` TXEMPTY, `[9]` ACQEMPTY, `[10]` ACK_CTRL_STRETCH | **0x0000_033C** (sim-confirmed) | `HOSTIDLE = host_idle & ~host_halted`. **Corrected 2026-11-30**: earlier revisions of this table listed 0x0000; the six empty/idle bits read 1 after reset |
| 0x18 | `RDATA` | RO, **read pops RX FIFO** | `[7:0]` | X (uninit mem) | Pop pulse 1 cycle after access |
| 0x1C | `FDATA` | WO, **write pushes FMT FIFO** | `[12:0]` = `{NAKOK,RCONT,READB,STOP,START,FBYTE[7:0]}` | 0x0000 | Push pulse 1 cycle after access; push attempted **even with `pstrb=0`** |
| 0x20 | `FIFO_CTRL` | WO, pulse | `[0]` RXRST, `[1]` FMTRST, `[7]` ACQRST, `[8]` TXRST | 0x0000 | 1-cycle sync clear pulse; reads 0 |
| 0x24 | `HOST_FIFO_CONFIG` | RW | `[11:0]` RX_THRESH, `[27:16]` FMT_THRESH | 0x0000 | Threshold = "level **>** thresh" for RX, "level **<** thresh" for FMT |
| 0x28 | `TARGET_FIFO_CONFIG` | RW | `[11:0]` TX_THRESH, `[27:16]` ACQ_THRESH | 0x0000 | TX: level `<` thresh; ACQ: level `>` thresh |
| 0x2C | `HOST_FIFO_STATUS` | RO | `[11:0]` FMT_LVL, `[27:16]` RX_LVL | 0x0000 | 12-bit fields, upper 4 bits of each zero-padded |
| 0x30 | `TARGET_FIFO_STATUS` | RO | `[11:0]` TX_LVL, `[27:16]` ACQ_LVL | 0x0000 | |
| 0x34 | `OVRD` | RW | `[0]` TXOVRDEN, `[1]` SCLVAL, `[2]` SDAVAL | 0x0 | Override **replaces** FSM/recovery output (`scl_pad_o = ovrd ? val : …`) |
| 0x38 | `VAL` | RO | `[15:0]` SCL_RX, `[31:16]` SDA_RX | **0xFFFFFFFF** | 16-deep oversample history, `[0]` = most recent |
| 0x3C | `TIMING0` | RW | `[12:0]` THIGH, `[28:16]` TLOW | 0 | SCL high/low counts |
| 0x40 | `TIMING1` | RW | `[9:0]` T_R, `[24:16]` T_F | 0 | rise/fall compensation added to tHIGH/tLOW |
| 0x44 | `TIMING2` | RW | `[12:0]` TSU_STA, `[28:16]` THD_STA | 0 | |
| 0x48 | `TIMING3` | RW | `[8:0]` TSU_DAT, `[28:16]` THD_DAT | 0 | `t_low_use = max(tLOW+tF, tHD_DAT+tSU_DAT)` |
| 0x4C | `TIMING4` | RW | `[12:0]` TSU_STO, `[28:16]` T_BUF | 0 | |
| 0x50 | `TIMEOUT_CTRL` | RW | `[29:0]` VAL, `[30]` MODE, `[31]` EN | 0 | **Shared** by: controller stretch timeout (MODE=0), controller bus timeout (MODE=1), monitor SDA/SCL stuck-low (EN only, VAL) |
| 0x54 | `TARGET_ID` | RW | `[6:0]` ADDR0, `[13:7]` MASK0, `[20:14]` ADDR1, `[27:21]` MASK1 | 0 | **Mask = 0 disables that address entirely** |
| 0x58 | `ACQDATA` | RO, **read pops ACQ FIFO** | `[10:0]` = `{SIGNAL[2:0], ABYTE[7:0]}` | X | Pop 1 cycle after access |
| 0x5C | `TXDATA` | WO, **write pushes TX FIFO** | `[7:0]` | 0 | Pushes even with `pstrb=0` |
| 0x60 | `HOST_TIMEOUT_CTRL` | RW | `[19:0]` VAL | 0 | Two users: monitor idle→bus-free count, and target host-inactivity timeout |
| 0x64 | `TARGET_TIMEOUT_CTRL` | RW | `[30:0]` VAL, `[31]` EN | 0 | Cumulative-while-stretching counter |
| 0x68 | `TARGET_NACK_COUNT` | RO / **read-to-clear** | `[7:0]` | 0 | Saturates at 0xFF; clear is 1 cycle **after** the read (so back-to-back read-after-read re-reads 0) |
| 0x6C | `TARGET_ACK_CTRL` | **mixed** RW-status / WO-pulse | `[8:0]` NB_NACK (readback of core counter); `[31]` NACK (WO pulse) | 0 | nbytes write requires `pstrb[0]` or `pstrb[1]`; read returns core `ack_ctrl_nbytes_o`, not a stored CSR |
| 0x70 | `ACQ_FIFO_NEXT_DATA` | RO | `[7:0]` | 0 | = target `shift_q` (last received byte) |
| 0x74 | `HOST_NACK_HANDLER_TIMEOUT` | RW | `[30:0]` VAL, `[31]` EN | 0 | Counts while in `ST_NACK_HOLD`; expiry generates STOP |
| 0x78 | `CONTROLLER_EVENTS` | RO + **W1C** | `[0]` NACK, `[1]` UNHANDLED_NACK_TIMEOUT, `[2]` BUS_TIMEOUT, `[3]` ARB_LOST | 0 | OR of these = `controller_halt` = `STATUS.HOSTIDLE` blocker |
| 0x7C | `TARGET_EVENTS` | RO + **W1C** | `[0]` TX_PENDING, `[1]` BUS_TIMEOUT, `[2]` ARB_LOST | 0 | `[1]`,`[2]` are **mirrors of the controller events**, not target-generated |
| 0x80 | `EXT_CTRL` | RW | `[0]` GC_EN, `[1]` ADDR10_EN, `[4:2]` FILTER_SEL, `[5]` DMA_TX_EN, `[6]` DMA_RX_EN | 0 | FILTER_SEL 0=bypass,1=2clk,2=4clk,3=8clk,4–7=16clk |
| 0x84 | `TARGET_ID10` | RW | `[9:0]` | 0 | Used only when `EXT_CTRL.ADDR10_EN` |
| 0x88 | `BUS_RECOVERY` | WO bit0 / RO status | `[0]` TRIG (WO); read: `[1]` BUSY, `[2]` SDA_STUCK_LOW, `[3]` SCL_STUCK_LOW | 0 | bit0 always reads 0 |
| 0x8C | `IP_VERSION` | RO | `[31:0]` | **0x49324301** | Constant |

### 5.1 APB4 deviations that the TB must actively test (not assume away)

1. **`PRDATA`/`PSLVERR` are combinational** from `paddr_i` — they change during the *setup* phase and are only meaningful in the access phase with `PREADY=1`. Any assertion must gate on `PSEL && PENABLE`.
2. **`PADDR[11:8] != 0` ⇒ `PSLVERR` but the low bits still execute.** Write `0x100` → `PSLVERR` **and** an FMT push. Read `0x118` → `PSLVERR` **and** an RX pop. This is deliberate RTL behaviour, verified in `i2c_reg_top.v` lines 545–547 + the unconditional `apb_wr`/`apb_rd` decode.
3. **`PSTRB` zeroes unstrobed lanes** rather than preserving them; consequently a byte-1-only write to `TIMING0` clears `THIGH`. `FDATA`/`TXDATA`/`FIFO_CTRL`/`BUS_RECOVERY` side effects are **not** gated by `PSTRB` at all — a zero-strobe write still pushes/sets.
4. **Misaligned addresses** (`PADDR[1:0] != 0`) are silently aliased to the aligned register: no error, access happens.
5. `PPROT` is decoded but inert (no secure/priv access control). A test must confirm no access filtering exists rather than assert APB4 protection semantics.

---

## 6. Interrupt architecture

Two disjoint populations in one 15-bit register — this is the single most mis-modelled part of the block:

| Bit | Name | Class | Source signal (RTL) | Set by | Cleared by |
|---|---|---|---|---|---|
| 0 | `fmt_threshold` | status | `fmt_lvl < HOST_FIFO_CONFIG.FMT_THRESH` | live level (or `INTR_TEST` sticky) | level drops |
| 1 | `rx_threshold` | status | `rx_lvl > HOST_FIFO_CONFIG.RX_THRESH` | live level | level drops |
| 2 | `acq_threshold` | status | `acq_lvl > TARGET_FIFO_CONFIG.ACQ_THRESH` | live level | level drops |
| 3 | `rx_overflow` | **event** | `u_rx_fifo.overflow_o` | latched | W1C 0x00 |
| 4 | `controller_halt` | status | `OR(CONTROLLER_EVENTS)` | live level | clear 0x78 bits |
| 5 | `scl_interference` | **event** | controller, SCL dropped early | latched | W1C |
| 6 | `sda_interference` | **event** | controller, arbitration loss | latched | W1C |
| 7 | `stretch_timeout` | **event** | controller, stretch counter ≥ `TIMEOUT_CTRL.VAL` | latched | W1C |
| 8 | `sda_unstable` | **event** | controller, SDA moved during tHIGH in a read bit | latched | W1C |
| 9 | `cmd_complete` | **event** | `host_cmd_complete \| tgt_cmd_complete` | latched | W1C |
| 10 | `tx_stretch` | status | target `stretching_q && TI_RLOAD` | live level | stretch ends |
| 11 | `tx_threshold` | status | `tx_lvl < TARGET_FIFO_CONFIG.TX_THRESH` | live level | level rises |
| 12 | `acq_stretch` | status | `(stretching && (TI_AACK\|TI_WACK) && acq_full) \| ack_ctrl_str` | live level | stretch ends |
| 13 | `unexp_stop` | **event** | target, STOP during read without host NACK | latched | W1C |
| 14 | `host_timeout` | **event** | target, `HOST_TIMEOUT_CTRL` expiry | latched | W1C |

* `intr_o = intr_state & intr_enable_q`; `INTR_STATE` read returns the **unmasked** state.
* Event mask = `15'b110_0011_1110_1000`; status mask is the complement.
* `INTR_TEST` on a **status** bit sets a sticky latch (`intr_test_q`) that W1C on 0x00 clears — but a W1C on 0x00 for an **event** bit does not clear a status test latch whose bit is also written.
* `INTR_STATE` W1C also clears `intr_test_q` with **every** written bit, including bits that are not status bits.
* **`CONTROLLER_EVENTS` W1C is set-dominant**: `if (wdata[0]) ce_nack_q <= evt_ctrl_nack_i;` — a clear that coincides with a fresh event pulse re-sets the bit. Verified in RTL; the TB must model set-dominance, not "clear always wins".

---

## 7. FIFO microarchitecture (all four)

Common properties (`i2c_fifo`, DEPTH=64): FWFT read (`rdata_o = mem[rptr]`), `wready = ~full`, `rvalid = ~empty`, level = `wptr - rptr` (7 bits), **synchronous** `clr_i`, `overflow_o`/`underflow_o` are 1-cycle pulses, **memory is never initialised** → `rdata_o` is X after reset.

| FIFO | Width | Push source | Pop source | Full behaviour | Reset |
|---|---|---|---|---|---|
| FMT | 13 | APB write 0x1C (`FDATA`) | controller `ST_IDLE`/`ST_ACTIVE`/`ST_NACK_HOLD` accept | **push silently dropped**, `overflow_o` unconnected → **no interrupt** | `FIFO_CTRL.FMTRST` |
| RX | 8 | controller byte complete | APB read 0x18 (`RDATA`) | push dropped, `overflow_o` → `INTR_STATE[3]` (latched) | `FIFO_CTRL.RXRST` |
| TX | 8 | APB write 0x5C (`TXDATA`) | target `TI_RLOAD` | **push silently dropped**, `overflow_o` unconnected | `FIFO_CTRL.TXRST` |
| ACQ | 11 | target address/data/STOP events | APB read 0x58 (`ACQDATA`) | address acceptance reserves room for START/RESTART plus eventual STOP (`acq_space2_i = level ≤ 62`); write-data ACK backpressures when only the STOP slot remains; optional NACK-byte annotation is omitted if it would consume that reserved slot | `FIFO_CTRL.ACQRST` |

Consequences the DV environment must encode (not "assume away"):
* FMT/TX overflow is **functionally invisible** — the only detectable symptom is `STATUS.*FULL` staying high and the command/data never appearing on the bus. Scoreboard must compare *consumed* count, not *written* count.
* ACQ backpressure preserves one slot for the transaction terminator: matched address acceptance waits for enough capacity to queue its START/RESTART marker and eventual STOP; normal write data stretches when capacity is insufficient. In NACK handling, the optional per-byte NACK annotation is omitted when only the reserved STOP slot remains. STOP retention under saturation is directed-tested in `i2c_gc_10bit_test`; the scoreboard flags a data ACK that violates the reserve and counts an intentionally omitted NACK annotation as `ACQ_DROP`.
* Reading `RDATA`/`ACQDATA` when empty returns **X** and raises `underflow_o` (unconnected). PRDATA for those two addresses is X until the first push after reset.

---

## 8. Controller FSM (`i2c_controller_fsm`)

16 states: `IDLE(0)`, `SETUP_START(1)`, `HOLD_START(2)`, `CLOCK_LOW(3)`, `WAIT_HIGH(4)`, `CLOCK_HIGH(5)`, `BIT_END(6)`, `ACTIVE(7)`, `RSTART_LOW(8)`, `RSTART_WAIT(9)`, `STOP_LOW(10)`, `STOP_WAIT(11)`, `STOP_HIGH(12)`, `STOP_DONE(13)`, `NACK_HOLD(14)`.

| Transition (condensed) | Condition | Symbol on bus |
|---|---|---|
| IDLE→SETUP_START / CLOCK_LOW | `host_enable && !halt_eff && fmt_rvalid && bus_free`; pops FMT | — |
| SETUP_START→HOLD_START | `scl_i && sda_i && tcount ≥ TSU_STA` | — |
| HOLD_START→CLOCK_LOW | `tcount ≥ THD_STA` | **START** (SDA falls while SCL high) |
| CLOCK_LOW→WAIT_HIGH | `tcount ≥ max(tLOW+tF, THD_DAT+TSU_DAT)` | data bit placed after `THD_DAT` |
| WAIT_HIGH→CLOCK_HIGH | `scl_i` observed high (stretch wait) | SCL rise |
| CLOCK_HIGH→BIT_END | `tcount ≥ tHIGH+T_R` | SCL fall after sampling |
| CLOCK_HIGH→IDLE | `driving_high && !sda_i` | **arbitration lost** (`event_arb_lost`, intr[6]) |
| CLOCK_HIGH→BIT_END | `!scl_i` early | `scl_interference` intr[5] |
| BIT_END→CLOCK_LOW / STOP_LOW / ACTIVE / RSTART | ACK bit done | see §8.1 |
| ACTIVE→RSTART_LOW | next FMT with `START=1` | repeated START + `cmd_complete` intr[9] |
| STOP_HIGH→STOP_DONE | `tcount ≥ TSU_STO`, SDA released | **STOP** + `cmd_complete` |
| STOP_DONE→IDLE | `tcount ≥ T_BUF && sda_i` | bus released |
| STOP_LOW…(on NACK) | unexpected NACK & `!NAKOK` | `event_nack`, → `NACK_HOLD` |
| NACK_HOLD→STOP_LOW | `HOST_NACK_HANDLER_TIMEOUT` expires | automatic STOP + `unhandled_nack_timeout` |
| any→IDLE | `TIMEOUT_CTRL.MODE=1` and SCL low ≥ VAL | `event_bus_timeout` |

### 8.1 FMT entry semantics (exact)
`FDATA[12:0] = {NAKOK, RCONT, READB, STOP, START, FBYTE[7:0]}`

* `READB=0`: transmit `FBYTE`; after the 9th bit, if the target NACKed and `NAKOK=0` → halt; if `NAKOK=1` → continue.
* `READB=1`: receive `FBYTE` bytes, where **`FBYTE==0` means 256 bytes**. SCL stays low between bytes (`ST_ACTIVE`), so 256-byte reads are legal.
* Last read byte is NACKed by the controller **unless `RCONT=1`** (then ACK so the next FMT continues the read).
* `STOP=1` → STOP after the byte. `STOP=0` → `ST_ACTIVE`, waiting for the next FMT entry.
* `START=1` when in `ST_ACTIVE` → repeated START. `START=0` inside `ST_ACTIVE` → **raw byte clocks on an open transaction** (legal for this RTL).
* **Observation #8 confirmed**: with `START=0` popped in `ST_IDLE` on an idle bus, the FSM goes straight to `CLOCK_LOW` and clocks a byte out with **no START condition**. This is an RTL behaviour change vs. OpenTitan (which starts a controller transaction), and it is a spec-level bug candidate — see §13.1.

### 8.2 Controller timing model (must be replicated in the TB driver/checker)
```
t_high_eff = THIGH + T_R
t_low_eff  = TLOW  + T_F
t_low_use  = max(t_low_eff, THD_DAT + TSU_DAT)
```
All counters are in `pclk_i` cycles; the actual observed SCL period is further inflated by the 2-FF sync + glitch filter on the way back in (`scl_i` is `scl_flt`).

---

## 9. Target FSM (`i2c_target_fsm`)

11 states: `TI_IDLE(0)`, `TI_ADDR(1)`, `TI_AACK(2)`, `TI_A10_LSB(3)`, `TI_A10_ACK(4)`, `TI_WDATA(5)`, `TI_WACK(6)`, `TI_RLOAD(7)`, `TI_RDATA(8)`, `TI_RACK(9)`, `TI_WAIT_STOP(10)`.

### 9.1 Address matching (exact)
```
rx_addr  = shift_q[7:1];  rx_rw = shift_q[0]
a0_match = (MASK0 != 0) && ((rx_addr & MASK0) == (ADDR0 & MASK0))
a1_match = (MASK1 != 0) && ((rx_addr & MASK1) == (ADDR1 & MASK1))
gc_match = GC_EN && (shift_q == 8'h00)          // general call, write only
a10_head = ADDR10_EN && (shift_q[7:3]==5'b1_1110) && (shift_q[2:1]==TARGET_ID10[9:8])
```
* `MASKx == 0` **disables** address `x` (not "match everything").
* General call matches the whole byte `0x00`, i.e. address 0 + W.
* 10-bit: first byte always ACKed when it matches `11110xx`, second byte must equal `TARGET_ID10[7:0]`, otherwise NACK + `target_nack_pulse`.
* After a NACKed address the target parks in `TI_WAIT_STOP` until START/STOP — no further ACK.

### 9.2 ACQ annotation (exact encodings)
`ACQDATA[10:0] = {SIGNAL[2:0], ABYTE[7:0]}`
`0=NONE, 1=START, 2=STOP, 3=RESTART, 4=NACK, 5=NACK_START, 6=NACK_STOP`

| Event | Entry pushed |
|---|---|
| Address matched (no prior START in this transaction) | `{START, addr_byte}` |
| Address matched, `in_transaction` already set | `{RESTART, addr_byte}` |
| Address matched but `stretch_to`/`nacked` | `{NACK_START, addr_byte}` |
| Write data ACKed | `{NONE, byte}` |
| Write data NACKed (timeout/software) | `{NACK, byte}` |
| STOP after normal transaction | `{STOP, 0}` |
| STOP after NACKed transaction | `{NACK_STOP, 0}` |
| Host-inactivity timeout | `{NACK_STOP, 0}` |
| 10-bit second byte matched | `{START/RESTART, {5'b11110, ID10[9:8], 1'b0}}` |

Capacity policy in the current RTL: a matched address is not accepted until ACQ has space for its START/RESTART marker and the eventual STOP; received data is ACKed only when the STOP slot remains available, otherwise SCL is stretched. A NACK annotation is optional and may be omitted when only the STOP-reserved slot remains. STOP itself is issued into the reserved capacity. The directed saturation scenario checks that the STOP is retained after the reservation stall.

### 9.3 Stretch conditions (all "hold SCL low")
| Condition | State | Status bit |
|---|---|---|
| `acq_space2 == 0` (≤1 free) while deciding address ACK | `TI_AACK` | `acq_stretch` (12) |
| `acq_fifo_full_i` while deciding data ACK | `TI_WACK` | `acq_stretch` (12) |
| `TX_STRETCH_CTRL_EN && first_rd_byte && !tx_pending_req` | `TI_RLOAD` | `tx_stretch` (10) after TX_PENDING set |
| `TARGET_EVENTS != 0` | `TI_RLOAD` | `tx_stretch` (10) |
| `!tx_fifo_rvalid_i` (TX empty) | `TI_RLOAD` | `tx_stretch` (10) |
| `ACK_CTRL_EN && ack_ctrl_nbytes == 0` | `TI_WACK` | `acq_stretch` (12) |
| After stretch timeout | — | NACK path, `TARGET_NACK_COUNT++` |

### 9.4 Timeouts
* **Stretch timeout** (`TARGET_TIMEOUT_CTRL`): counter accumulates **only while `stretching_q`**, reset in `TI_IDLE`; **cumulative across the whole transaction**, not per stretch. On expiry: `stretch_to_q`; address ACK becomes NACK if `CTRL.NACK_ADDR_AFTER_TIMEOUT`, otherwise address ACK + all data NACKed; read path returns `0xFF` to the host.
* **Host timeout** (`HOST_TIMEOUT_CTRL`): counts cycles with `state != IDLE && matched && scl_i && !stretching`; on expiry pushes `NACK_STOP` and returns to `TI_IDLE` with `host_timeout` intr[14].
* **Observation #7 confirmed**: in `TI_RACK`, a host ACK sends the target to `TI_RLOAD`, which **pops the next TX byte immediately** — before the host has clocked it. Prefetch depth = 1. The TX reference model must pop on ACK, not on SCL rise.

---

## 10. Bus monitor and bus recovery

`i2c_bus_monitor`: `bus_free_o` reset = 1. With `MULTI_CONTROLLER_MONITOR_EN=0` → `bus_free_o` forced 1 (controller never blocked). With `=1`: any `start_det || !scl_i || !sda_i` claims the bus; free again after `stop_det` + `T_BUF`, or after `HOST_TIMEOUT_CTRL` idle cycles. On the 0→1 enable edge it loads `bus_free_o <= host_or_target_en_i` (**not** the observed bus state) — see §13.1 issue D4. Stuck-low: `sda_low_cnt_q/scl_low_cnt_q ≥ TIMEOUT_CTRL.VAL` while `TIMEOUT_CTRL.EN` → `sda/scl_stuck_low` (status only, read via 0x88).

`i2c_bus_recovery`: `BUS_RECOVERY[0]` write→pulse→`active_o`; issues `R_CLK_L`/`R_CLK_H` pairs counting `TLOW`/`THIGH`, exits early when `sda_i` is high or after 9 pulses, then `R_STOP_L`/`R_STOP_H` (STOP) and `R_DONE` (4 cycles). While active it **takes over `scl_pad_o`/`sda_pad_o`** (priority: `OVRD` > recovery > FSM wired-AND). It uses raw `TLOW/THIGH/TSU_STO` and **does not wait for a stretched clock** (observation #10 confirmed) and does **not** check `timeout`/busy.

---

## 11. Input conditioning and override priority

`i2c_input_filter`: 2-FF sync (reset to 1,1) → filter with `thresh = {0:0, 1:1, 2:3, 3:7, 4..7:15}`; `out_o` changes only after `cnt ≥ thresh` consecutive cycles of disagreement. Latency = 2 (sync) + `thresh+1` cycles.
`VAL` records 16 consecutive `sync` samples (not filtered), `[0]` newest, reset `0xFFFF`.

**Pad output priority** (`i2c_core`):
```
scl_pad_o = OVRD.TXOVRDEN ? OVRD.SCLVAL : (recovery_active ? rec_scl : (ctrl_scl & tgt_scl))
```
`CTRL.LLPBK=1` wraps the *output* back into the input path (`scl_in_raw = scl_pad_o`), bypassing the pads — this is how the internal controller→target loopback is exercised without pin contention.

---

## 12. RTL → verification component mapping

| RTL module | Functionality | Verification component | Relevant tests |
|---|---|---|---|
| `i2c_apb_top` | wiring, `intr_combined` | `i2c_tb_top`, `i2c_sva` bind | all |
| `i2c_reg_top` | 36 CSRs, APB4, interrupt state | `apb_agent` (active), `i2c_reg_model` (RAL), `i2c_reg_adapter`, `apb_scoreboard` (stage 1) | `i2c_apb_*`, `i2c_reg_*` |
| `i2c_core` | output combine, loopback, VAL, intr assembly, DMA | `i2c_probe_monitor`, `i2c_sva`, `i2c_scoreboard`, `i2c_coverage` | `i2c_intr_*`, `i2c_dma_*`, `i2c_loopback_*` |
| `i2c_controller_fsm` | master engine | `i2c_controller_agent` (peer), `i2c_bus_monitor` (passive), `i2c_ctrl_ref_model` | `i2c_ctrl_*`, `i2c_arb_*` |
| `i2c_target_fsm` | slave engine | `i2c_target_agent` (peer), `i2c_bus_monitor`, `i2c_tgt_ref_model` | `i2c_tgt_*`, `i2c_stretch_*` |
| `i2c_bus_monitor` | bus free/busy, stuck-low | `i2c_bus_monitor` (TB-side decode) + probe of `u_monitor` | `i2c_arb_*`, `i2c_recovery_*` |
| `i2c_bus_recovery` | 9-pulse clear | `i2c_bus_monitor` (counts clocks) + `i2c_recovery_sva` | `i2c_recovery_*` |
| `i2c_input_filter` | sync + glitch filter | `i2c_if.inject_*_glitch()`, `i2c_filter_coverage`, SVA on `u_filter_*` | `i2c_filter_*` |
| `i2c_fifo` (×4) | 64-deep FIFOs | `i2c_fifo_ref_model` (×4) inside scoreboard | `i2c_fifo_*`, all data-path tests |

---

## 13. Discrepancies, observations, and findings

### 13.1 The 12 "known observations" — independently verified against RTL

| # | Observation | Verdict | Evidence (RTL) | DV consequence |
|---|---|---|---|---|
| 1 | Partial `PSTRB` writes clear unstrobed lanes | **CONFIRMED — by design of this RTL, APB4-legal but field-destructive** | `wdata = pwdata_i & wmask`; every field assign uses `wdata` | RAL must not use byte-strobe writes for read-modify-write unless the field is known zero; `i2c_reg_bit_bash` must expect *clearing*, not preserving |
| 2 | `PADDR[11:8]` → `PSLVERR` **and** low bits still execute | **CONFIRMED — spec deviation (APB4 §4.1: no side effect on error)** | `addr = {paddr_i[7:2],2'b00}`; `apb_wr/apb_rd` ignore high bits; `pslverr_o` set separately | Test asserts both error **and** side effect; RAL predictor must model the side effect or it desyncs |
| 3 | FMT/TX overflow writes dropped silently | **CONFIRMED** | `overflow_o` unconnected for both FIFOs | Scoreboard matches on *consumed*, not *written*; coverage bin "push-while-full" |
| 4 | ACQ saturation could previously lose transaction terminators or annotations | **CORRECTED in current source** | address/data backpressure reserves STOP capacity; optional NACK annotation is omitted at the boundary; `i2c_gc_10bit_test` checks retained STOP | Scoreboard checks reservation and counts the intentionally omitted optional annotation |
| 5 | RDATA/ACQDATA return X before first push | **CONFIRMED — real X-hazard** | FIFO `mem` never initialised; `rdata_o = mem[rptr]` | Reading empty RDATA/ACQDATA ⇒ X on PRDATA ⇒ **must be excluded from "PRDATA known" assertion**; a design bug candidate for SoC sign-off (X could reach a bus bridge) |
| 6 | PRDATA/PSLVERR combinational from address | **CONFIRMED** | both in `always @(*)` | Assertions gate on `PSEL && PENABLE`; no setup-phase checks |
| 7 | Target prefetches TX data on ACK | **CONFIRMED** | `TI_RACK` ACK → `TI_RLOAD` → `tx_fifo_rready_o` | TX ref model pops on host ACK (depth-1 prefetch) |
| 8 | FMT without START on idle bus ⇒ raw clocks, no START | **CONFIRMED — behaviour change vs OpenTitan; treat as DESIGN BUG candidate** | `ST_IDLE` → `fmt_start ? ST_SETUP_START : ST_CLOCK_LOW` | Directed test `i2c_ctrl_no_start_cmd`; monitor must not report a START |
| 9 | Zero timing registers ⇒ phases shorter than sync/filter latency | **CONFIRMED** | `t_low_use = max(TLOW+TF, THD_DAT+TSU_DAT)` can be 0; filter latency ≥ 3 cycles | Bus monitor must tolerate sub-filter pulses by construction (it observes the *resolved* bus, not the FSMs); timing test sets a legal minimum |
| 10 | Bus recovery ignores stretched clock, own timing | **CONFIRMED** | `R_CLK_H` exits on `tcnt ≥ THIGH` only; `sda_i` used only for early exit | Recovery tests must not assert per-SCL synchronisation; count pulses instead |
| 11 | `TIMEOUT_CTRL.EN/VAL` shared by several functions | **CONFIRMED** | consumed by controller (stretch/bus timeout) **and** monitor (stuck-low) | Coverage cross: `TIMEOUT_CTRL` mode × users; tests must isolate one user at a time |
| 12 | Pre-existing RTL compile fixes must be verified | **CONFIRMED CLEAN** — the only fix is the `host_cmd_complete` declaration move (§13.3); compiles with `-Wall`, 0 warnings | — |

### 13.2 Additional findings not in the observation list

| ID | Finding | Severity | Where |
|---|---|---|---|
| F1 | `CONTROLLER_EVENTS`/`TARGET_EVENTS` W1C is **set-dominant** (`<= evt_*` instead of `<= 1'b0`), so a W1C coincident with a new pulse leaves the bit set | Info / spec question | `i2c_reg_top.v` 0x78/0x7C write paths |
| F2 | `TARGET_EVENTS[1]`/`[2]` are **mirrors of controller events** (`evt_tgt_bus_timeout_o = evt_ctrl_bus_timeout_o`), so target events can be set with the target disabled | Info | `i2c_core.v` |
| F3 | `ALERT_TEST` is a **stub** (write ignored, reads 0) although documented as a register | Spec deviation → register marked `NO_EFFECT_BY_DESIGN` | `i2c_reg_top.v` `8'h0C: ;` |
| F4 | DMA source selection uses `CTRL.ENABLEHOST` only: with host **and** target enabled, `dma_*_req` always reflects the **host** FIFOs; the target can never get DMA | **Design limitation** | `i2c_core.v` DMA assign |
| F5 | Monitor 0→1 enable loads `bus_free_o <= host_or_target_en_i` (enable state), **not** the real bus state → in multi-controller mode with both enables low the IP starts "busy" and needs `HOST_TIMEOUT_CTRL` idle cycles to free | **Bug candidate** (join protocol) | `i2c_bus_monitor.v` |
| F6 | `TARGET_ACK_CTRL` read returns the **core's live `ack_ctrl_nbytes_o`**, not a CSR — a RAL `RW` field model will mismatch unless declared volatile/`NO_PREDICT` | RAL implication | `i2c_reg_top.v` 0x6C read |
| F7 | `TARGET_NACK_COUNT` clear is **1 cycle after** the read (`target_nack_clr_q`), and the clear can be combined with an increment (`<= inc ? 1 : 0`) | RAL implication (read-clear, timing) | `i2c_reg_top.v` |
| F8 | `pprot_i` is accepted but functionally inert (no access control) | Info / APB4 deviation to report | `i2c_apb_top.v` |
| F9 | `i2c_fifo` has no `mem` initialisation and no ECC/parity — RDATA/ACQDATA X (F/obs #5) plus no data-integrity protection | Info | `i2c_fifo.v` |
| F10 | Earlier implementation allowed a NACK-byte annotation to consume the ACQ slot intended for STOP. The current RTL gates that optional annotation on `acq_space2_i`; the STOP-retention behavior is checked by `i2c_gc_10bit_test` saturation stimulus and guarded by the scoreboard. | Corrected in current source | `i2c_target_fsm.v` `TI_WACK`; `i2c_tests.svh`; `i2c_scoreboard.svh` |

### 13.3 `i2c_core.v.orig` vs `i2c_core.v`
Single difference: `wire host_cmd_complete;` moved **above** its use in the `i2c_controller_fsm` port list. In `.orig` the first use creates an implicit net and the later declaration is a re-declaration (illegal in Verilog-2001; tolerated by Icarus, rejected by Verilator/strict tools). **Delivered `.v` is the correct one; `.orig` excluded from all filelists.**

---

## 14. Verification-consequence summary (what the env must *not* assume)

1. Never assume a register side effect happens in the access cycle — always **+1 cycle**.
2. Never assume PRDATA/PSLVERR are stable during the setup phase.
3. Never assume `PSTRB` masking preserves bytes; never assume error → no side effect.
4. Never read empty `RDATA`/`ACQDATA` in a check that requires known data.
5. Match FMT/TX commands on **consumption**, not on pushes; model ACQ STOP reservation, backpressure, and only the optional NACK-annotation omission.
6. Model interrupts in **two classes** (live status vs latched event) with different clear paths.
7. Pop the TX reference queue on **host ACK**, not on SCL edge.
8. Treat `TIMEOUT_CTRL` as a shared resource; never enable two users in the same check.
9. Bus-side checking must observe the **resolved wired-AND bus**, never DUT internals.
10. `intr_o` is masked; `INTR_STATE` is unmasked — check both separately.

---

## 15. Missing information / open questions — **CLOSED 2026-11-30** by the guide

All ten questions are answered in `docs/04_guide_crosscheck.md` §10. The table is kept for traceability.

| # | Question | Why it matters |
|---|---|---|
| Q1 | Guide's normative reset values for `VAL`, `IP_VERSION`, `TARGET_ID10`, `TIMING*` | RTL says `VAL=0xFFFFFFFF`, version `0x49324301`; guide may differ |
| Q2 | Is "#8 raw clocks without START" accepted behaviour or a bug? | Decides whether the test expects a `BUG-ACCEPTED` waiver or a failure |
| Q3 | Are FMT/TX silent drops intended, or should `STATUS`/an interrupt flag them? | Decides scoreboard policy vs. bug report |
| Q4 | Intended `ALERT_TEST` behaviour (F3) | Register is currently inert |
| Q5 | Multi-controller join protocol intent (F5) | Decides whether arbitration tests flag it |
| Q6 | Is `HOST_TIMEOUT_CTRL` intentionally dual-purpose (bus-free idle + target host timeout)? | Two spec roles on one CSR (obs #11) |
| Q7 | Guide's legal minimum `TIMING*` values (obs #9) | Sets the minimum legal configuration for the timing test |
| Q8 | DMA arbitration policy when host+target are both enabled (F4) | Expected vs. bug |
| Q9 | 10-bit addressing: is the `{11110xx}` head match on `TARGET_ID10[9:8]` the intended format check? | Address matching semantics |
| Q10 | Targeted coverage closure goals / waivers policy | Sign-off criteria |

---

## 16. Measured facts added by the guide cross-check

These numbers are used by the scoreboard, the coverage collector and the timing tests. They were measured on
the delivered RTL (`scripts/precheck/`), not assumed.

| Fact | Value | How it was obtained |
|---|---|---|
| FIFO side effect vs. APB access edge | **+2 cycles** (register stage + FIFO pointer update) | `tb_latency.v`: FMT level increments 2 cycles after the access-phase clock edge |
| SCL low phase (`TLOW=THIGH=20, T_F=T_R=1, THD_DAT=TSU_DAT=10`) | **25 cycles** (guide formula: 21) | `tb_loopback.v` phase counter |
| SCL high phase, same configuration | **21 cycles** (guide formula: 21) | idem |
| Minimum usable timing | `max(TLOW+T_F, THD_DAT+TSU_DAT) ≥ 4`, `THIGH+T_R ≥ 4` | `tb_latency.v`: below that, spurious `ARBITRATION_LOST`/interference events appear (O10) |
| Read address entry | must carry `READB=0`; `R/W` lives in `FBYTE` | `tb_loopback.v`: `READB=1` on the address entry ⇒ bus carries 0xFF, NACK, halt (finding N1) |
| NACK-halt close sequence | `FMTRST` → W1C `CONTROLLER_EVENTS` → `{NAKOK, STOP}` entry | `tb_latency.v`: `HOSTIDLE` returns to 1 only after the close entry (N2/N3) |
| Interrupt bit 4 | `controller_halt`, **live status** (the NACK "interrupt") | `tb_latency.v`: `INTR_STATE = 0x0010` after a NACK |

---

*End of Phase 0. Phase 1 architecture follows in `docs/02_verification_plan.md`; the file manifest is
`docs/00_manifest.md`; the guide cross-check is `docs/04_guide_crosscheck.md`.*
