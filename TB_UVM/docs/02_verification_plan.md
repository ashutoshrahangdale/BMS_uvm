# Phase 1 — Verification Architecture

**DUT:** `i2c_apb_top` (APB4 slave + I2C controller + I2C target in one IP)
**Methodology:** UVM 1.2, SystemVerilog, QuestaSim primary / VCS portable
**Stimulus ownership:** three independent agents, one passive bus monitor, one optional probe monitor

---

## 1. Testbench block diagram

```mermaid
flowchart LR
  subgraph TB["i2c_tb_top"]
    CLK["clk/rst gen"]
    subgraph AGENTS["Active agents"]
      APBA["apb_agent<br/>(APB4 master)"]
      I2CCA["i2c_controller_agent<br/>(external controller)"]
      I2CTA["i2c_target_agent<br/>(external target)"]
    end
    subgraph PASSIVE["Passive"]
      BMON["i2c_bus_monitor<br/>(decodes resolved bus)"]
      PMON["i2c_probe_monitor<br/>(optional, internal)"]
      SVA["i2c_apb_sva / i2c_bus_sva<br/>(bind)"]
    end
    DUT["i2c_apb_top<br/>u_reg + u_core"]
    subgraph CHECK["Checking"]
      SB["i2c_scoreboard<br/>stage1: APB+FIFO<br/>stage2: controller e2e<br/>stage3: target e2e"]
      COV["i2c_coverage"]
      RAL["i2c_reg_block (RAL)<br/>i2c_reg_adapter + predictor"]
    end
    VSQR["i2c_virtual_sequencer"]
    ENV["i2c_env"]
  end

  VSQR --> APBA
  VSQR --> I2CCA
  VSQR --> I2CTA
  APBA -- "apb_if" --> DUT
  I2CCA -- "i2c_if" --> DUT
  I2CTA -- "i2c_if" --> DUT
  DUT -- "intr/dma" --> PMON
  DUT -- "scl/sda" --> BMON
  APBA -- "analysis" --> SB
  APBA -- "analysis" --> RAL
  I2CCA -- "analysis" --> SB
  I2CTA -- "analysis" --> SB
  BMON -- "analysis" --> SB
  BMON -- "analysis" --> COV
  PMON -- "analysis" --> SB
  SB --> COV
  ENV --- AGENTS
```

## 2. Signal-level connection map

```mermaid
flowchart TB
  subgraph APBIF["apb_if (master cb / monitor cb)"]
    A1[PSEL] ; A2[PENABLE] ; A3[PWRITE] ; A4[PADDR 12] ; A5[PWDATA 32]
    A6[PSTRB 4] ; A7[PPROT 3] ; A8[PRDATA 32] ; A9[PREADY] ; A10[PSLVERR]
  end
  subgraph I2CIF["i2c_if (open-drain, wired-AND)"]
    B1["scl / sda (resolved)"]
    B2["4 participants: DUT, ext-ctrl, ext-tgt, TB-glitch"]
    B3["stretch_en / force_low / glitch inject"]
  end
  subgraph CTLIF["i2c_ctrl_if"]
    C1["intr_o[14:0]"] ; C2["intr_combined_o"] ; C3["dma_tx_req_o"] ; C4["dma_rx_req_o"]
  end
  subgraph PRBIF["i2c_probe_if"]
    D1["fmt/rx/tx/acq level, full, empty"]
    D2["controller state_q, target state_q"]
    D3["scl_flt/sda_flt, bus_free"]
  end
  APBIF --> DUT["i2c_apb_top"]
  I2CIF --> DUT
  DUT --> CTLIF
  DUT --> PRBIF
```

## 3. Component inventory and ownership

| Component | File | Kind | Owns | Publishes |
|---|---|---|---|---|
| `apb_seq_item` | `env/apb_seq_item.svh` | transaction | one APB4 transfer | — |
| `apb_sequencer` / `apb_driver` / `apb_monitor` / `apb_agent` | `env/apb_*.svh` | agent | APB pins | `apb_seq_item` on `mon_ap` |
| `i2c_item` (bus symbol) | `env/i2c_item.svh` | transaction | one decoded symbol/byte | — |
| `i2c_controller_agent` (+seqr/driver) | `env/i2c_controller_agent.svh` | agent | external master on `i2c_if` | `i2c_item` on `mon_ap` |
| `i2c_target_agent` (+seqr/driver) | `env/i2c_target_agent.svh` | agent | external slave on `i2c_if` | `i2c_item` on `mon_ap` |
| `i2c_bus_monitor` | `env/i2c_bus_monitor.svh` | passive | — | `i2c_item` on `ap` + `bus_event` |
| `i2c_probe_monitor` | `env/i2c_probe_monitor.svh` | passive, optional | — | `probe_evt` on `ap` |
| `i2c_reg_block` (in `env/i2c_reg_model.svh`, with `i2c_reg`) | `env/i2c_reg_model.svh` | RAL | 36 registers | — |
| `i2c_reg_adapter` | `env/i2c_reg_adapter.svh` | adapter | — | — |
| `i2c_fifo_ref_model` | `env/i2c_fifo_ref_model.svh` | reference | 4 × 64-deep FIFOs | — |
| `i2c_ctrl_ref_model` | `env/i2c_ctrl_ref_model.svh` | reference | FMT → bus symbols | expected symbols |
| `i2c_tgt_ref_model` | `env/i2c_tgt_ref_model.svh` | reference | bus symbols → ACQ bytes | expected ACQ |
| `i2c_scoreboard` | `env/i2c_scoreboard.svh` | checker | 3 queues/matchers | — |
| `i2c_coverage` | `env/i2c_coverage.svh` | subscriber | — | covergroups |
| `i2c_env_cfg` | `env/i2c_env_cfg.svh` | config | knobs, exclusions | — |
| `i2c_env` | `env/i2c_env.svh` | env | build/connect | — |

## 4. Stimulus topology — three modes

The environment is configured at run time into exactly one of these topologies. This is what makes "controller" and "target" independently testable:

| Mode | DUT role | External partner | `CTRL` |
|---|---|---|---|
| `CTRL_ONLY` | controller | **external target agent** ACKs/data | `ENABLEHOST=1`, `ENABLETARGET=0` |
| `TGT_ONLY` | target | **external controller agent** drives START/addr/data | `ENABLEHOST=0`, `ENABLETARGET=1` |
| `LOOPBACK` | controller + target | **no external driver** (`LLPBK=1` or true bus self-loop) | both `=1` |

Rules enforced in `i2c_env_cfg::is_mode_valid()`:
* In `CTRL_ONLY` the external controller agent must be **passive** and the external target **active**.
* In `TGT_ONLY` the reverse.
* In `LOOPBACK` both external agents are passive; only DUT drives.
* A configuration error is fatal in `end_of_elaboration_phase` (no silent degradation).

## 5. Checking strategy — three independent stages

```mermaid
flowchart LR
  FMT["FDATA writes<br/>(APB mon)"] --> S1["Stage 1<br/>FIFO ref models<br/>FMT/RX/TX/ACQ"]
  RDATA["RDATA/ACQDATA reads"] --> S1
  LVL["STATUS/FIFO_STATUS reads"] --> S1
  S1 --> S2["Stage 2<br/>controller ref model<br/>FMT → expected bus symbols"]
  S1 --> S3["Stage 3<br/>target ref model<br/>bus symbols → expected ACQ"]
  BUS["bus monitor<br/>(resolved bus)"] --> S2
  BUS --> S3
  S2 --> CMP{"ordered matcher<br/>(either arrival order)"}
  S3 --> CMP
  CMP --> RPT["report/check_phase<br/>residual-queue emptying"]
```

* **Stage 1** — APB side only. Compares *predicted* FIFO level and contents against `HOST_FIFO_STATUS` / `TARGET_FIFO_STATUS` / `STATUS`, and against the FIFO contents read via `RDATA`/`ACQDATA`. Models the measured **+2-cycle FIFO level visibility** (registered APB pulse plus FIFO pointer update), silent FMT/TX drops, and ACQ STOP-capacity reservation/backpressure; an optional NACK-byte annotation may be omitted at the reserve boundary.
* **Stage 2** — controller: decode each consumed FMT entry into an ordered symbol list (START, addr byte, R/W, data bytes, ACKs, STOP), then match against bus monitor symbols.
* **Stage 3** — target: from the bus symbol stream, independently decide address match/ACK, expected received bytes, expected ACK entries, and match ACQ FIFO contents.
* **Ordering** — `i2c_scoreboard` uses per-stream `uvm_tlm_analysis_fifo` with keyed matching (`addr_byte` / `byte_index`), so controller-side and target-side events may arrive in either cycle order without false mismatches.
* **Drain checks** — `check_phase` fails if any expected symbol, RX byte, TX byte or ACQ entry remains unmatched, and reports the residual queue contents.

### 5.1 Documented checker exceptions (each one explicit, none silent)
| Exception | Scope | Justification |
|---|---|---|
| `SB_EXCL_RDATA_X` | skip data compare for reads of `RDATA`/`ACQDATA` when the reference FIFO is empty | observation #5, X is RTL behaviour |
| `SB_EXCL_ACQ_DROP` | count an optional NACK-byte annotation omitted when ACQ has only the STOP-reserved slot; the scoreboard separately fails if the target ACKs data without preserving STOP capacity | O5 reservation policy in current `i2c_target_fsm.v` |
| `SB_EXCL_FMT_DROP` | allow an FMT entry to vanish when `STATUS.FMTFULL` was set at push | observation #3 |
| `SB_EXCL_BUS_FAULT` | disable symbol matching during deliberate fault injection (stuck low, glitch burst, forced contention) | fault tests only, set by the test in `cfg` |

## 6. Feature → verification mapping (all 12 target areas)

| # | Feature | Checking | Coverage | Tests |
|---|---|---|---|---|
| 1 | APB4 register interface | stage 1 + SVA + RAL predict | `cg_apb` | `i2c_apb_*`, `i2c_reg_*` |
| 2 | Controller | stage 2 + SVA | `ctrl_cg` | `i2c_ctrl_*` |
| 3 | Target | stage 3 + SVA | `tgt_cg` | `i2c_tgt_*` |
| 4 | Simultaneous ctrl+tgt | stages 2+3 + loopback SVA | `simul_cg` | `i2c_loopback_*` |
| 5 | Four FIFOs | stage 1 | `fifo_cg` | `i2c_fifo_*` |
| 6 | Interrupt / DMA | interrupt predictor + SVA | `intr_cg`, `dma_cg` | `i2c_intr_*`, `i2c_dma_*` |
| 7 | Clock stretching / timeout | timing-aware monitor + SVA | `stretch_cg` | `i2c_stretch_*` |
| 8 | Arbitration / bus monitor | bus monitor + SVA | `arb_cg` | `i2c_arb_*` |
| 9 | Programmable timing / glitch filter | measured SCL/SDA timing + filter SVA | `timing_cg`, `filter_cg` | `i2c_timing_*`, `i2c_filter_*` |
| 10 | Bus recovery | recovery monitor (pulse count) + SVA | `recovery_cg` | `i2c_recovery_*` |
| 11 | Reset | reset SVA + post-reset golden values | `reset_cg` | `i2c_reset_*` |
| 12 | End-to-end data integrity | stage 3 vs stage 2 cross-match | `e2e_cg` | `i2c_random_*` |

## 7. Assertion strategy

* All SVA is **outside the DUT**, bound via `bind` (`sva/i2c_apb_bind.sv`, `sva/i2c_bus_bind.sv`). No RTL edit.
* Two classes: **protocol** (APB4 handshake, wired-AND integrity) and **implementation-specific** (PREADY≡1, side-effect latency, FIFO level ≤ 64, `intr_o == state & enable`).
* Every assertion that touches an input-path signal is **latency-parameterised** (`SYNC_CYCLES`, `FILTER_CYCLES`) so the same SVA is legal for `FILTER_SEL=0..7`.
* Assertions are **not** used to encode expected RTL bugs. observation #8 (raw clocks without START) is a *functional* test with an explicit expectation and waiver, not an assertion.

## 8. Coverage strategy

23+ covergroups (§ `i2c_coverage.svh`; the guide's 13 names are mandatory, see §10.2), each sampled **only from a monitor-observed event**, never from sequence intent. Key crosses:
* `ctrl_enable × tgt_enable`, `addr_match × rw`, `ack_nack × {addr,data}`, `restart × rw`
* `fifo_level × fifo_op`, `filter_sel × glitch_width`, `timeout_mode × timeout_event`
* `intr_source × intr_enable`, `dma_en × fifo_level`, `stretch_kind × timeout_outcome`

## 9. Bring-up order (Phase 13, executed in this order)

1. RTL compile → 2. interfaces → 3. pkg core → 4. APB agent → 5. RAL → 6. I2C agents + bus monitor → 7. scoreboard + coverage → 8. sequences/tests → 9. `reset` → 10. `i2c_reg_test` → 11. `i2c_apb_err_test` → 12. `i2c_smoke_test` → 13. `i2c_host_wr/rd_test` → 14. `i2c_target_*` → 15. `i2c_fifo_*`, `i2c_intr_*` → 16. `i2c_*_timeout_*`, `i2c_recovery_test` → 17. remaining directed → 18. random regression → 19. assertion review → 20. coverage closure.

---

## 10. Alignment with the user guide (added 2026-11-30)

The guide (`docs/i2c_apb_ip_user_guide.pdf`, cross-checked in `docs/04_guide_crosscheck.md`) is the
functional reference for names and acceptance criteria. This plan is a superset of it; nothing from the
guide is renamed or dropped.

### 10.1 Canonical test names

The 23 guide test names are the **canonical regression** (`tests.list`, 58 runs). The brief's ≥150 directed
cases are delivered as additional tests and as parameterised sweeps *inside* those tests, so a failure in
the guide's regression is always traceable to the guide's own scenario:

`i2c_smoke_test`, `i2c_reset_test`, `i2c_reg_test`, `i2c_apb_err_test`, `i2c_intr_test`, `i2c_host_wr_test`,
`i2c_host_rd_test`, `i2c_rep_start_test`, `i2c_target_test`, `i2c_gc_10bit_test`, `i2c_nack_test`,
`i2c_stretch_test`, `i2c_bus_timeout_test`, `i2c_tgt_timeout_test`, `i2c_ack_ctrl_test`, `i2c_fifo_test`,
`i2c_ovrd_llpbk_test`, `i2c_arb_test`, `i2c_recovery_test`, `i2c_host_timeout_test`, `i2c_unexp_stop_test`,
`i2c_filter_test`, `i2c_random_test`.

Additional tests required by this project (families A–L): `i2c_apb_strobe_test`, `i2c_apb_prot_test`,
`i2c_apb_back2back_test`, `i2c_apb_reset_during_test`, `i2c_intr_map_test` (15 sources),
`i2c_fmt_illegal_enc_test` (finding N1), `i2c_nack_recovery_order_test` (N2/N3), `i2c_timing_zero_test`
(O10), `i2c_rx_overflow_test`, `i2c_multicontroller_test`, `i2c_tx_stretch_ctrl_test`,
`i2c_sda_unstable_test`, `i2c_read_256_test`, `i2c_tgt_timeout_read_test`, `i2c_apb_reset_during_test`.

### 10.2 Canonical coverage names

Mandatory (guide §38, identical names and sampling points): `cg_apb`, `cg_strb`, `cg_fdata`, `cg_ctrl`,
`cg_ext_ctrl`, `cg_timeout`, `cg_intr`, `cg_status`, `cg_ctrl_evt`, `cg_tgt_evt`, `cg_level`, `cg_bus`,
`cg_acq`. Added here: `cg_target_addr`, `cg_bus_recovery`, `cg_llpbk`, `cg_reset_state`, `cg_timing`,
`cg_dma`, `cg_acq_next`, `cg_halt_recovery`, `cg_pclk`, `cg_xcheck` (≥23 total, brief requirement).

### 10.3 Acceptance criteria (guide §42 + this project)

1. Every run of `tests.list` passes with its seed **and** with fresh seeds.
2. No `UVM_ERROR` / `UVM_FATAL`, assertions included; each test prints `*** TEST PASSED ***`.
3. Every covergroup bin hit or waived with a written reason; every cover property hit.
4. RTL code coverage (statement, branch, expression, FSM, toggle) reviewed.
5. All twelve observations closed (fixed, or accepted and documented) — status per item in
   `docs/04_guide_crosscheck.md` §4.
6. **Additional gate of this project:** the RTL-only precheck suite (`scripts/precheck/run_precheck.sh`)
   must pass on the released RTL before the UVM regression result is accepted, because it pins the
   behaviours the scoreboard models.

### 10.4 Two-phase bring-up adopted from the guide (§44)

Because no UVM simulator is available in the authoring environment, bring-up is split:

* **Phase A (done, executable everywhere):** `scripts/precheck/run_precheck.sh` — 56 directed checks on the
  bare RTL with Icarus: register map, `PSTRB`, decode, loopback data path, side-effect latency, NACK halt.
* **Phase B (Questa/VCS):** the 20-step UVM bring-up of §9 above, following the guide's order
  (`reset` → `reg` → `smoke` → data tests → fault tests → random).
