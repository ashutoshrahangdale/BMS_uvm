# Validation log — what was actually run, and what was not

Honesty rule for this project: **no claim of compile or simulation success is made for anything that was not executed.** Sections V1–V16 are the initial authoring record. Later owner-provided QuestaSim 2024.1 results are recorded in §V17: compile succeeded and the targeted test passed seeds 1–5. The authoring sandbox currently has no Questa or Icarus executable; only the static checker was rerun for the present documentation update.

## Environment actually used

| Tool | Version | Available | Used for |
|---|---|---|---|
| Icarus Verilog | 12.0 | yes | RTL elaboration |
| Verilator | 5.032 | yes | RTL lint |
| QuestaSim / VCS | — | **no** | nothing — see "Not validated" |
| Python | 3.13 | yes | static consistency checker |

## Results

### V1 — RTL elaboration (Icarus, `-g2005 -Wall`)
```
iverilog -g2005 -Wall -o rtl_elab.vvp \
  rtl/i2c_apb_top.v rtl/i2c_core.v rtl/i2c_controller_fsm.v rtl/i2c_target_fsm.v \
  rtl/i2c_reg_top.v rtl/i2c_fifo.v rtl/i2c_input_filter.v \
  rtl/i2c_bus_monitor.v rtl/i2c_bus_recovery.v
-> exit 0, 0 errors, 0 warnings
```
Establishes that the delivered RTL is self-consistent and that
`i2c_core.v.orig` is correctly excluded.

### V2 — RTL lint (Verilator 5.032, `--lint-only -Wall`)
`-> 0 errors, 18 warnings`, all benign and all *confirming* the analysis:

| Warning class | Count | Meaning |
|---|---|---|
| `PINCONNECTEMPTY` | 16 | deliberate `wready_o()/overflow_o()/underflow_o()` left unconnected on the FIFOs — this is the mechanism by which FMT/TX overflow is silent (analysis observation #3) |
| `UNUSEDSIGNAL` | 2 | `paddr_i[1:0]` unused ⇒ misaligned addresses alias silently; `pprot_i` unused ⇒ no APB4 protection (findings from §5.1 / F8) |

The two `UNUSEDSIGNAL` hits are machine confirmation of two claims made in
`01_rtl_analysis.md`. They are properties of the *supplied* RTL, not defects
introduced here.

### V3 — SystemVerilog interfaces / SVA (Verilator)
`-> 4 × %Error-UNSUPPORTED`. Verilator 5.032 cannot parse
`modport ... (clocking ...)` or labelled concurrent assertions inside an
interface. Both constructs are legal IEEE 1800 and are standard practice in
Questa/VCS, so these are **tool limitations, not code defects**. No SV-lint
coverage is claimed for `if/`, `sva/`, `env/`, `seq/`, `pkg/`, `top/`.

### V4 — Static consistency checker (`scripts/check_consistency.py`)
`-> 232 checks, 0 failures` (76 -> 108 after batch 3, 155 after batch 4, 167 -> 232 after batch 5 (batch 5 tests/SVA, then the delivery scripts);
check [10] and the batch-5 include/bind rules are new).
What it proves:

| Check | Result |
|---|---|
| All 20 `i2c_apb_top` ports connected in the TB, no phantom ports | PASS |
| 17 hierarchical probe references resolve to real RTL signals | PASS |
| Every `tb.f` entry exists on disk; every `+incdir+` exists | PASS |
| Every `` `include `` in the package resolves (UVM macros excluded) | PASS |
| 36 declared register offsets == 36 offsets decoded by the RTL read mux | PASS |
| All 27 write-side-effect case arms are declared registers | PASS |
| `config_db` keys: every `get` has a `set` or an explicit default | PASS |
| Every `type_id::create(X)` has a class or typedef definition for `X` | PASS |
| All 42 hierarchical references inside `sva/*.sv` resolve to real RTL signals (instance → module → signal) | PASS |
| **[7] RAL**: 36 registers created, offsets unique, all from the `R_*` enum, 107 fields with no overlap, nothing above 32 bits | PASS |
| **[7] RAL**: `writable_mask` (17 regs) and `readable_mask` (29 regs) recomputed from the field access strings and compared bit-for-bit | PASS |
| **[7] RAL**: `STATUS`/`VAL`/`IP_VERSION` reset values recomputed from the field resets == measured `0x033C`/`0xFFFF_FFFF`/`0x4932_4301` | PASS |
| **[7] RAL**: all 45 backdoor slice paths exist as signals in `rtl/i2c_reg_top.v` | PASS |
| **[7] RAL**: all six policy lists only name modelled registers; `no_reg_tests` **equals** the guide §36 set | PASS |
| **[7] RAL**: package includes policy → model → adapter → sequences in dependency order; all 8 sequences defined | PASS |
| **[7] RAL**: all 45 backdoor fields match their RTL signal width **and reset value** read straight out of the RTL, and no signal is used twice | PASS |
| **[8]** all 45 SystemVerilog files are structurally balanced (`class`/`function`/`task`/`begin`/`covergroup`/`` `ifndef ``) | PASS |
| **[9]** scoreboard `offset_of()` / `name_of_offset()` tables == the RTL register map | PASS |
| **[9]** coverage `cp_reg` has one bin per register, same 36 offsets | PASS |
| **[9]** all 3 scoreboard analysis imps and all 3 coverage subscribers are connected by the environment | PASS |
| **[9]** every `config_db` path in `i2c_env` names a real child; every `cfg.has_*` switch is honoured | PASS |
| Top-level `initial` processes are not nested; procedural `begin`/`end` blocks balance | PASS |
| Linux/VCS regression scripts strip inline comments and require the explicit test PASS marker | PASS |

The checker is re-runnable and is meant to be part of CI:
```
python3 scripts/check_consistency.py     # exit 0 == clean
```

### V5 — Code review of batch 2 (defects found and fixed before delivery)

| # | Defect | Where | Fix |
|---|---|---|---|
| R1 | Byte extraction used an 8-bit shift register, so shifting the ACK bit in destroyed the data MSB; sampling SDA at the falling edge would also catch the *next* bit | `env/i2c_bus_monitor.svh` | 9-bit capture, `shift[8:1]` = byte, `shift[0]` = ACK, sampled only on SCL rise |
| R2 | Random controller sequence could constrain `addr > 127` with `addr10 == 0`, which is contradictory and would make `randomize()` fail at run time | `seq/i2c_controller_sequences.svh` | added `!allow_10bit -> addr_hi <= 127` / `allow_10bit -> addr_lo >= 128` |
| R3 | `@(p_sequencer)` used as a delay (waits on an object that never triggers) | `seq/i2c_controller_sequences.svh` | removed; inter-transfer gaps come from `pre_idle` |
| R4 | Empty `body()` in the target base sequence | `seq/i2c_target_sequences.svh` | body now documents its role and traces at `UVM_HIGH` |

## V6 — User guide ingested (2026-11-30)

| Step | Command | Result |
|---|---|---|
| PDF inspected | `pdfinfo docs/i2c_apb_ip_user_guide.pdf` | 41 pages, A4, created 2026-11-17 |
| Text extracted | `pdftotext -layout` | 2753 lines, read in full (§1–§44 + Appendix) |
| Cross-check written | — | `docs/04_guide_crosscheck.md` |

Outcome: 36-register map and 15-bit interrupt map agree with the RTL field by field; twelve §31 observations
classified; six new findings (N1–N6); Q1–Q10 of `01_rtl_analysis.md` §15 closed.

## V7 — Guide claims executed against the delivered RTL (2026-11-30)

Tool: Icarus Verilog 12.0 (Verilog-2001 testbenches, no UVM). Reproduce with
`./scripts/precheck/run_precheck.sh`.

| Testbench | Checks | Errors | Key results |
|---|---|---|---|
| `tb_guide_check.v` | 26 | **0** | `STATUS=0x0000_033C`, `VAL=0xFFFF_FFFF`, `IP_VERSION=0x4932_4301`; `PSTRB=0001` write → `0x0000_000C` (O1); zero-strobe `FDATA` pushes; write to `0x13C` ⇒ PSLVERR **and** `TIMING0=0x1EAD_1EEF` (O2); `0x8D`/`0x8F` alias IP_VERSION; `0x90` ⇒ PSLVERR + data 0; WO reads 0, RO writes ignored; `intr_o` quiet with only an inactive source enabled |
| `tb_loopback.v` | 19 | **0** | 2-byte loopback write → ACQ `{START,0xAA},{NONE,0x11},{NONE,0x22},{STOP,0}`; 2-byte read → ACQ `{START,0xAB},{STOP,0}`, RDATA `0xC4`,`0xC5`; both engines idle; `CONTROLLER_EVENTS`/`TARGET_EVENTS`/`TARGET_NACK_COUNT` = 0; `RDATA` = X before the first push (O6) |
| `tb_latency.v` | 11 | **0** | FMT level updates **2** cycles after the access edge; NACK halt sets `CONTROLLER_EVENTS.NACK`, keeps the next FMT entry, `HOSTIDLE=0`; `INTR_STATE` bit 4 set; W1C + `FMTRST` + `{NAKOK,STOP}` closes the transfer and restores `HOSTIDLE=1`; read of `0x118` ⇒ PSLVERR |
| **Total** | **56** | **0** | |

Two intermediate runs failed and were **testbench** bugs, recorded here so they are not re-investigated:

1. `TARGET_ID` mis-packed (27-bit concatenation) → `MASK0 = 0` → the target never matched. This accidentally
   confirmed that `MASK=0` disables an entry (finding N5).
2. `STOP` set on every data entry of a 2-byte write → the controller ended the transaction after the first
   data byte. Confirmed the rule "only the last data entry carries `STOP`".

A third observed effect — `ARBITRATION_LOST` on the first non-loopback transfer — was **not** a testbench bug:
it is observation O10 reproduced with all timing registers at their zero reset value. With `TLOW=THIGH=20`
the same transfer completes. Recorded in `docs/04_guide_crosscheck.md` §4 (O10) and §6.

## V8 — Batch 3 (RAL) static review (2026-11-30)

The RAL cannot be simulated here, so it was verified against the RTL sources and
the guide by script. Checks [7] and [8] of `check_consistency.py` were written
for this batch and are permanent.

| # | Defect found by the new checks | Fix |
|---|---|---|
| 1 | `BUS_RECOVERY.readable_mask` was `0x0F`; the `trigger` bit is WO and always reads 0 | `0x0E` |
| 2 | `TARGET_ACK_CTRL.readable_mask` was `0x8000_01FF`; `nack` is WO and reads 0 | `0x0000_01FF` |
| 3 | The mask check itself passed vacuously (0 writable entries parsed) because the parser split on a *comment* mention of `writable_mask` | parse by the function header, and fail if a mask table parses empty |
| 4 | `i2c_ral_*_seq` iterated static class queues directly (`foreach (i2c_ral_policy::plain_rw[i])`), which is not portable | copy to a local queue first |
| 5 | `i2c_ral_access_policy_seq` compared `VAL` before/after a write; `VAL` is a live 16-deep pad sample history | excluded from that loop, checked separately for "not zeroed" |

Defects 1 and 2 are exactly the class of error an uncompiled model ships with,
and they were found without a simulator: the field table is the single source of
truth for both masks, and the checker recomputes one from the other.

Also recorded as a deliberate non-goal: `uvm_reg::poke()` is not used. The
backdoor sequence drives `uvm_hdl_*` on the *field* paths recorded in the model,
so a stale path is a logged skip with a name, not a fatal.

## V9 — Batch 4 (models, scoreboard, coverage, env) static review (2026-11-30)

Same method as V8: no UVM simulator, so the new layer was verified against the
RTL sources and by cross-checking its own tables.

| # | Defect found | Fix |
|---|---|---|
| 1 | The RAL attached its HDL slice to the **register** with the field's register bit position as the slice offset. For `CTRL`, `TARGET_ID`, `TIMING*` and friends that is meaningless: the slice offset is a bit position *inside the signal*, and these signals are whole `output reg` declarations. | Slice moved to the **field** with offset 0 (`f.add_hdl_path_slice(hdl, 0, size)`), which is how UVM composes a register from field paths. Found by the new width/offset check, before any simulator saw it. |
| 2 | Two modelled fields (`INTR_ENABLE`, `TARGET_NACK_COUNT`) pointed at internal `reg` storage, which the checker's first version could not see | checker now accepts any `reg`/`output reg` declaration |
| 3 | The scoreboard's exclusion report used `excl.find() with (1)` and sliced a function-call result (`take_nack_count_on_read()[7:0]`) -- neither is portable SV | key queue built with `foreach`, value taken through a local |
| 4 | `cg_intr` used `bins b[] = {[1:16383]} with (...)` -> 16383 bins for 15 sources | 18 explicit bins |
| 5 | The bus cross used `!binsof(...)`, which is not legal | `binsof(cp_sym) intersect {...}` |
| 6 | FMT commands were predicted even when `CTRL.ENABLEHOST=0`, which would have produced a false "predicted symbol never appeared" at the end of every controller test that prefills the FIFO first | prediction gated on the CTRL mirror |

The checker keeps earning its place: item 1 is a silent wrong-value bug that a
first compile would not have caught, only a failing backdoor test much later.

## V10 — Batch 5 defect found by the checker: interface hand-off key (2026-11-30)

The rewritten §[5] (config_db key pairing, now typed) and the new §[6b] (vif
hand-off) exposed a real defect that no amount of reading had caught:

| # | Defect | Fix |
|---|---|---|
| 1 | The agents, the probe monitor and the coverage subscribers fetched their interface with the key `"vif"`, while `top/i2c_tb_top.sv` published `apb_vif`, `i2c_vif`, `probe_vif`, `ctl_vif`, `rst_vif`. Under UVM that is not a compile error and not an elaboration error: every interface handle stays `null` until the first `@(vif.pclk)` dereference, i.e. the first test dies with a null-object access instead of a readable message. | `i2c_env` now translates: it fetches the top's names once and publishes `"vif"` per component, and it `uvm_fatal`s with the component name if the interface is missing. §[6b] asserts the pairing for all five interfaces. |

## V11 — Batch 5 (virtual sequencer, vseqs, tests, state SVA) static review (2026-11-30)

Method unchanged: no UVM simulator, so every file was reviewed against the
interfaces it consumes, and the checker was extended with the rules that this
layer makes possible (§[10] plus the include-order and bind rules).

| # | Defect found | Fix |
|---|---|---|
| 1 | Tests referenced the sequencer through `vsqr.p_sequencer.ctrl_sqr`. `p_sequencer` is declared by `uvm_declare_p_sequencer` for the *sequence* hierarchy, not by a `uvm_sequencer` subclass, so a test using it is both untyped and wrong. | `i2c_base_test` exposes `ctrl_sqr` / `tgt_sqr` / `apb_sqr` / `ral`; §[10] now fails the build if a test mentions `vsqr.p_sequencer`. |
| 2 | Tests called vseq-internal helpers (`cmd_start_write`, `cmd_write_byte`, `pop_rx`) directly. Those are `i2c_base_vseq` methods; from a test they are out of scope in some tools and semantically wrong in all of them. | the base test owns `push_fmt_cmd` / `dut_pop_rx` / `apb_*_raw`; tests use only those. |
| 3 | `pop_rx(v[7:0])` passed a bit-select as a task output actual, which Icarus rejects and which is illegal SV | `dut_pop_rx(output [7:0] d)` assigns to a local first |
| 4 | `{$urandom}` treated a system call as concatenable | `$urandom` |
| 5 | a test's control knob was declared `rand` but never randomised | plain member |
| 6 | **The virtual sequencer fetched the agent sequencers in `build_phase`.** The agents create their sequencers in *their* `build_phase`, which runs after the parent test's child vsqr is built, so all three handles would have been `null` and `i2c_reg_test` and friends would have died on the first `start()`. This is the classic UVM phase-order trap and it is invisible to a reader. | `i2c_virtual_sequencer::bind_handles()` is called from `i2c_base_test::connect_phase`; `build_phase` only fetches `cfg`/`apb_vif` and never fatals. §[10] asserts that `build_phase` contains no `uvm_fatal` and that the base test calls `bind_handles`. |
| 7 | `tests.list` still had all 37 names commented out, so a regression would have run nothing | enabled; §[10] cross-checks the list against the classes in both directions |

Fault injection (the checker was tested against itself, not just against the
code it reads): renaming a bind connection to a non-existent signal
(`.fmt_lvl(fmt_lvl_x)`) and a status flag (`.fmt_full(status_fmtfull_x)`) makes
§[2c] report exactly those two failures and nothing else; reverting restores
`220 checks, 0 failures`. Without that experiment a green run would only prove
that the regexes match something.

Item 6 is the reason the checker gained a phase-order rule: it is the one class
of bug that static reading of each file *individually* cannot see, because every
file is correct on its own.

## V12 — Document→code naming drift, found by a new checker rule (2026-11-30)

Answering "is the environment complete?" was done by *checking*, not by memory,
and that surfaced five names the documents promise and the code does not have:

| Where | Written | Actually built |
|---|---|---|
| `docs/02` §component table | `apb_item` on `mon_ap` | `apb_seq_item` |
| `docs/02` §component table, §architecture | component `i2c_reg_model` | class `i2c_reg_block` (in `env/i2c_reg_model.svh`) |
| `docs/02` §10.2 coverage map | `apb_cg`, `reg_cg` | `cg_apb` (one covergroup; register coverage rides on it and on the RAL sequences) |
| `docs/02` §9 bring-up order | steps `reg_access`, `apb_error`, `ctrl_wr/rd`, `tgt_*`, … | the real test names |
| `docs/02` §12 test list | `i2c_reset_mid_transfer_test` | `i2c_apb_reset_during_test` (`tests.list`, guide §42) |

All five were document fixes — the code was right in every case, and renaming
the code to match stale prose would have been the wrong repair. Two rules were
added so this class of drift cannot return: **every `i2c_*_test` named in
`docs/02`/`docs/07` must exist in `tests.list`**, and **every file path named in
the documents must exist**. Both pass at 232 checks / 0 failures.

## V13 — QuestaSim-on-Windows delivery review (2026-11-30)

The Windows flow was written as a *second* consumer of the same file lists, so
it was also used as an audit of everything the flow touches. Five defects, all
of them live in the delivered tree before this pass:

| # | Defect | Why it would have hurt | Fix |
|---|---|---|---|
| 1 | `scripts/run_questa.ps1` defaulted to `i2c_reg_access_test` | that test does not exist; the first Windows user would have hit `UVM_FATAL: cannot create test` on a fresh checkout, with no indication that the name was stale | script replaced by a shim onto `questa/win`; check §[11b] now fails if any delivery script names a test that is not in `tests.list` |
| 2 | **No script compiled UVM at all** (historical finding) | `import uvm_pkg::*` failed at the first package import | Superseded: latest Windows Questa 2024.1 run showed `mtiUvm` is UVM 1.1d; Windows now compiles Accellera UVM 1.2 package source and its matching DPI library explicitly. |
| 3 | No `-mfcu` anywhere | the five interfaces are declared in `$unit` and consumed by the package *and* the top; with one compilation unit per file the failure surfaces ~4,000 lines away from the cause | `-mfcu` on every TB `vlog`; documented in `docs/08` §3 |
| 4 | The top hard-coded a 10 ns clock | the run matrix promised 25/50/200 MHz sweeps, which were impossible; `+PCLK_MHZ` was documented but not implemented | `+PCLK_MHZ=<n>` now derives `clk_period_ns`, and the clock's first edge waits for the plusarg so a slow-clock run cannot start at 100 MHz |
| 5 | `config_db` sets, the watchdog and `run_test` sat in three different `initial` blocks | a legitimate race: nothing guarantees the sets execute before the build phase | plusarg -> clock release -> `config_db` -> `run_test`, in one block, in that order |
| 6 | Documents claimed a **48-run** matrix | `tests.list` actually yields 58 (30x1, 3x2, 3x3, 1x10, +3 clock points); the number had been an estimate since batch 1 | `tests.list` declares `TOTAL_RUNS = 58`, §[11c] recomputes it from the seed marks and fails if any document quotes another number |

New checker section §[11] (7 checks) locks all of this down: the Windows file
lists must equal the canonical ones in the same order, script test names must
exist, `TOTAL_RUNS` must match the list *and* every document that quotes it,
every plusarg a script passes must be read by the top, the scripts' pass
criterion must be the string `i2c_base_test` prints, and the Windows scripts
must be CRLF/ASCII (a `.bat` with LF line endings breaks `goto`/labels in ways
that look like logic errors).

## Validation gaps recorded at V16 (historical; see V17 for later user-run evidence)

| Item | Why | Owner |
|---|---|---|
| UVM compile (all `.svh`, `pkg`, `top`) | no licensed simulator in this environment | user, with `scripts/run_questa.*` |
| The guide's own directed TB (`TB/tb_i2c_apb_top.v`, 24 tests) | not supplied; only described in guide §41 | RTL owner, if it should be re-run |
| Any test run, waveform, assertion firing | same | user |
| Coverage numbers | same | user |
| `+cover=bcesxf` code coverage | same | user |

**Therefore:** the bring-up order in `02_verification_plan.md` §9 is *not* yet
executed at steps 3–20; steps 1–2 (RTL compile/elaboration) are executed and
clean. A first Windows compile was subsequently run by the project owner; its output
and the fixes based on that output are recorded in V14 below. The fixes have not
yet been recompiled in Questa, so compile and simulation sign-off remain open.

## V14 — first Windows QuestaSim 2024.1 compile feedback (2026-12-13)

The project owner ran `run_windows.bat` on QuestaSim-64 2024.1. **UVM source
compilation and RTL compilation both passed** (zero errors and warnings); the
TB compile stopped with 11 errors. The initial diagnostics were rooted in:

| Cause | Observed symptom | Fix in this tree |
|---|---|---|
| Missing terminating semicolons on several interface `assert property ... else $error(...)` statements | Parser errors at the next assertion label and cascading interface parse errors (`clk`, `mon_cb`, and `property` reported undefined/redefined) | Terminate each assertion statement in `if/apb_if.sv`, `if/i2c_if.sv`, and `if/i2c_ctrl_if.sv` |
| `matches` used as a function name | Questa rejects the SystemVerilog reserved keyword at `env/i2c_agent_cfg.svh` | Rename the helper to `addr_matches` and update its call site in `env/i2c_target_agent.svh` |
| `check_sda_stable` declared after its first procedural use | Questa reports it as undefined during interface parsing | Move the declaration before the interface's initial block |

The static checker was extended to catch these interface syntax patterns. It
now reports 232 checks passing. **These fixes still need a clean Questa compile**;
re-run the Windows smoke-test command and share any new `vlog_tb.log` errors.

## V15 — UVM DPI runtime failure (2026-12-13)

The project owner reported unresolved UVM DPI function warnings and a fatal
null foreign-function pointer in `uvm_cmdline_processor`. An earlier fix tried
to use the precompiled `mtiUvm` library for package and DPI support. The later
Questa 2024.1 log disproved that assumption: `mtiUvm` imports built-in UVM 1.1d,
which is incompatible with this UVM 1.2 testbench. The Windows scripts have
since been changed to compile the UVM 1.2 package and its DPI DLL from the same
source tree. This is not yet a verified compile or simulation: Questa is
unavailable in the authoring environment.

## V16 — Built-in UVM version mismatch (2026-12-13)

The latest Windows log showed UVM 1.1d API use (missing `record_field_int` /
`print_field_int` and hundreds of argument-count errors), plus enum/integer
conversion warnings from the workaround macros. The Windows flow now requires
UVM 1.2 source and no longer uses `-L mtiUvm`; the DPI library is built from
that same source and loaded with `-sv_lib`. Five enum transaction fields use
`uvm_field_enum` again, avoiding those integer conversion warnings. These
changes still require a real Questa 2024.1 compile and simulation before they
can be called validated.

## V17 — QuestaSim 2024.1 user-run compile and targeted regression (2026-12-13)

The project owner supplied Windows logs from QuestaSim 2024.1 against the merged O5 ACQ-retention correction. The UVM 1.2 package, RTL, and testbench compile completed with zero errors and zero compiler warnings. `i2c_gc_10bit_test` passed for seeds 1, 2, 3, 4, and 5; each reported `0 UVM_ERROR, 0 UVM_FATAL`. The run includes general-call and 10-bit address checks plus the directed ACQ saturation/reserved-STOP scenario. Questa emitted two non-fatal coverage warnings for the `any_misaligned` bin containing unknown bits; UVM report warning count was zero. This is user-provided simulation evidence, not a simulation run executed in this authoring sandbox.

Not yet supplied: the full 37-test / 58-run matrix after this RTL correction, and code coverage closure. The local sandbox currently lacks `iverilog`; the consistency checker is available and reports 252 checks passing.

## V18 — post-fix Questa coverage compile and interrupt-map run (2026-12-16)

The project owner supplied a fresh QuestaSim 2024.1 `compile.bat COVER` log after the APB wildcard-bin and interrupt-map changes. UVM, RTL, and TB compilation completed successfully (each `vlog` stage reports zero errors and warnings; the UVM DPI C++ build emitted one non-fatal old-style declaration warning). The coverage-enabled `i2c_intr_map_test` at seed 1 / 100 MHz passed with `0 UVM_ERROR, 0 UVM_FATAL`; its UVM summary reports `cg_intr = 100.0%`. The Questa log reports `Saving coverage database on exit`, and `run.bat` returned PASS, which also implies its per-run UCDB existence check succeeded. The former `any_misaligned` invalid-bin warning does not appear in this test log. Questa still warns that code coverage is disabled for some design units/packages/classes/source files.

This is targeted post-fix evidence only. The earlier 58-run aggregate (V17-era source) and its 75.31% covergroup report do not validate the latest changes. The complete coverage-enabled 58-run matrix and merged reports must be regenerated before evaluating coverage closure. No final coverage signoff is claimed.

## V19 — updated coverage-enabled 58-run regression and report generation (2026-12-16)

After the `any_misaligned` wildcard and interrupt-map sampling fixes, the project owner supplied a fresh QuestaSim 2024.1 log. Coverage-enabled UVM, RTL, and TB compilation completed successfully (`vlog` stages report zero errors/warnings). All **58/58** matrix runs reported PASS. `coverage.bat` merged the per-run UCDBs into `logs/coverage_merged.ucdb`; detailed, summary, and HTML report commands each completed with zero errors and warnings. This confirms regression execution and coverage-report generation on the updated source.

The summary percentages and detailed hit/miss rows were not included in the supplied transcript. Therefore coverage closure against the targets in `docs/07_closure.md` remains unverified; inspect the regenerated `logs/code_coverage_summary.txt` and `logs/code_coverage.txt`. The earlier 75.31% covergroup result belongs to the pre-fix run and must not be presented as the updated measurement.

## V20 — post-fix aggregate coverage measurements (2026-12-16)

The project owner supplied the updated summary report produced by the 58-run coverage-enabled regression after V18/V19. The reported aggregate metrics are **77.83% total covergroup coverage** (5 types; 332 of 810 bins hit, 478 missed), **76.92% directive coverage** (26 directives), **92.45% assertion coverage** (53 assertions), and **65.30% total coverage by filtered instance view**. These are the post-fix measurements; the earlier 75.31% result is superseded.

Coverage targets remain unmet. Examples from RTL instances: `u_reg` statements 96.24% but branches 87.93%, expressions 58.82%, toggles 71.76%; `u_monitor` statements 95.65%, branches 83.33%, expressions 71.42%, toggles 31.81%; `u_recovery` FSM states 100% but transitions 54.54%, statements 84.78%, toggles 49.52%; `u_controller` FSM states 100% but transitions 55.26%, statements 89.18%, toggles 55.77%; and `u_target` branches 79.54%, expressions 81.25%, statements 84.67%, toggles 52.83%. SVA directive coverage is incomplete (`i2c_state_sva` 6/6; `i2c_bus_sva` 7/8; `i2c_apb_sva` 4/7). The report does not show FSM-state bins for `u_target`.

This establishes the current measured gaps, not full coverage closure. Review `logs/code_coverage.txt` for exact uncovered bins/lines, add justified stimulus or documented waivers, and rerun as needed. Formal closure/waivers remain separate from passing the 58-run simulation matrix.

## V21 — detailed functional coverage holes (2026-12-16)

The project owner supplied focused excerpts from `logs/code_coverage.txt`. Exact functional-coverage gaps shown are:

| Group / point | Observed result and missing bins |
|---|---|
| `cg_apb` | 143/152 bins hit (94.07% raw hit; 86.82% Questa type metric). `cp_class`: `high_unmapped`; `cp_wait`: `one`, `more`; `x_dir_class`: both directions with `high_unmapped`; `x_reg_dir`: writes to offsets `0x0C`, `0x18`, `0x58`, `0x68`. |
| `cg_bus` | 21/25 bins hit (84.00% raw hit; 84.28% type metric). `cp_addr10`: `ten`; `cp_stretch`: `tiny`, `small_stretch`, `mid`. |
| `cg_probe` | 137/591 bins hit (23.18% raw hit; 73.56% type metric). `cp_tgt_state`: values 11–15; `cp_flags`: 15/256 hit; `x_states`: 64/256 hit; `x_levels`: 9/25 hit. |
| `cg_feature` | 14/25 bins hit (56.00% raw hit; 44.48% type metric). `cp_feature`: `dma_tx`, `dma_rx`, `filter_bypass`, `arb_lost`; `cp_error`: `pstrb`, `alias_error`, `no_start`, `fmt_illegal`, `fifo_full`, `timing_zero`, `stretch_to`. |

Questa's type-weighted metric differs from raw bin hit rate; retain both as reported. The source review establishes two coverage-model corrections, now made in `env/i2c_coverage.svh`: (1) target FSM legal states are 0–10 (`rtl/i2c_target_fsm.v`; also asserted in `if/i2c_probe_if.sv`), so reserved values 11–15 are excluded; (2) each FIFO's `full_o` and `empty_o` are derived from one level (`rtl/i2c_fifo.v`), so the `cp_flags` bins now exclude contradictory full-and-empty encodings. `x_states` consequently has an 11-state target dimension rather than 16.

The bus monitor only publishes a stretch after SCL has remained low beyond its default 100-cycle threshold. The reported stretch buckets below 33 cycles cannot be sampled through that monitor, so the coverage model now counts `none` and the observable `detected_long` range (101 cycles or more) instead of three permanently empty short-stretch buckets. The excerpt also shows the `C_DMA_RX_REQ` directive at zero hits. Coverage-model changes and directed samples based on this evidence are recorded in V22 below. The original 58/58 result remains evidence for the old source/model only; it does not validate these later changes or establish coverage/formal closure.

## V22 — source-justified coverage-model updates (2026-12-16)

After reviewing the detailed bins against RTL and monitor behavior, the testbench was updated as follows:

- `cg_apb.cp_wait` now models only zero wait cycles because `rtl/i2c_reg_top.v` ties `pready_o` high. The APB register-direction cross ignores writes to `ALERT_TEST` (stub) and the read-only `RDATA`, `ACQDATA`, and `TARGET_NACK_COUNT` ports.
- The APB error test now accesses aligned `0x190` for both read and write, covering the combined high-address/unmapped class while checking the unmapped read returns zero with `PSLVERR`.
- `cg_bus` no longer scores 10-bit decode through `i2c_item.addr10`, which the passive bus monitor never populates. The dedicated 10-bit scenario remains represented by the `ID10` feature sample. Stretch buckets are limited to `none` and the monitor-observable `detected_long` (at least 101 cycles at the default threshold).
- Probe coverage excludes target FSM encodings 11–15 and impossible FIFO flag combinations. The `x_states` cross now has 16 controller states by 11 legal target states.
- The base test samples `PSTRB`, `ALIAS`, `FIFO_FULL`, and `STRETCH_TO` error bins only after their corresponding directed tests finish without UVM errors/fatals and check the condition.

These changes revise the coverage denominator and event sampling. Recompile and rerun the coverage-enabled 58-run matrix before comparing percentages. Remaining evidence-driven gaps include DMA request exercise (`C_DMA_RX_REQ` was zero in the supplied excerpt), filter bypass, arbitration-loss feature sampling, and the unobserved `NO_START`, `FMT_ILLEGAL`, and `TIMING_ZERO` error classes. Do not sample those without a directed check that observes the condition. No Questa compile/run of V22 has yet been supplied, so no post-update regression, aggregate coverage, or formal closure is claimed.

## Reproduction

```
cd TB_UVM
./scripts/precheck/run_precheck.sh          # 56 RTL checks, Icarus only, no UVM needed
python3 scripts/check_consistency.py
iverilog -g2005 -Wall -o /tmp/elab.vvp $(grep -v '^//' rtl.f | grep -v '^$')
verilator --lint-only -Wall --top-module i2c_apb_top $(grep -v '^//' rtl.f | grep -v '^$')
```
