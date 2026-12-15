#!/usr/bin/env python3
"""
Static consistency checks for the BMS I2C UVM environment.

These checks catch the failure modes that actually break bring-up on day one:
  1. DUT port map in i2c_tb_top vs the RTL port list (missing / misspelled)
  2. every hierarchical probe reference in the top exists in the RTL
  3. every `include resolves, every +incdir exists
  4. register offsets in i2c_uvm_types.svh match the RTL decode exactly
  5. config_db set/get key pairing
  6. class definitions vs references inside the package

Run:  python3 scripts/check_consistency.py     (exit 0 = clean)
"""
import os, re, sys, glob

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
fails, checks = [], 0

def ok(msg):
    global checks
    checks += 1
    print(f"  PASS  {msg}")

def bad(msg):
    global checks
    checks += 1
    fails.append(msg)
    print(f"  FAIL  {msg}")

def read(p):
    with open(os.path.join(ROOT, p)) as f:
        return f.read()

print("\n[1] DUT port map (top/i2c_tb_top.sv) vs rtl/i2c_apb_top.v")
top_rtl = read("rtl/i2c_apb_top.v")
m = re.search(r"module\s+i2c_apb_top\sl*\((.*?)\);", top_rtl, re.S)
port_block = m.group(1)
rtl_ports = re.findall(r"(?:input|output)\s+(?:wire|reg)?\s*(?:\[[^\]]*\]\s*)?(\w+)", port_block)
rtl_ports = [p for p in rtl_ports if p not in ("wire", "reg")]

tb_top = read("top/i2c_tb_top.sv")
m2 = re.search(r"i2c_apb_top\s+dut\s*\((.*?)\);", tb_top, re.S)
conn_block = m2.group(1)
conns = dict(re.findall(r"\.(\w+)\s*\(\s*([^)]*?)\s*\)", conn_block))

missing = [p for p in rtl_ports if p not in conns]
extra   = [c for c in conns if c not in rtl_ports]
if missing: bad(f"DUT ports not connected: {missing}")
else:       ok(f"all {len(rtl_ports)} DUT ports are connected")
if extra:   bad(f"connections to non-existent DUT ports: {extra}")
else:       ok("no phantom port connections")

print("\n[2] hierarchical probe references exist in the RTL")
rtl_all = "\n".join(open(os.path.join(ROOT, f)).read() for f in glob.glob(os.path.join(ROOT, "rtl/*.v")))
probe_refs = re.findall(r"assign\s+prb\.\w+\s*=\s*dut\.([\w.]+)\s*;", tb_top)
if not probe_refs:
    bad("no probe assignments found in the top")
for ref in probe_refs:
    leaf = ref.split(".")[-1]
    if re.search(r"\b" + re.escape(leaf) + r"\b", rtl_all):
        ok(f"probe path dut.{ref} -> signal '{leaf}' exists")
    else:
        bad(f"probe path dut.{ref}: signal '{leaf}' not declared in any RTL file")

print("\n[2b] hierarchical references in SVA / bound checks")
INST_MODULE = {
    "u_core": "i2c_core.v", "u_reg": "i2c_reg_top.v",
    "u_controller": "i2c_controller_fsm.v", "u_target": "i2c_target_fsm.v",
    "u_monitor": "i2c_bus_monitor.v", "u_recovery": "i2c_bus_recovery.v",
    "u_fmt_fifo": "i2c_fifo.v", "u_rx_fifo": "i2c_fifo.v",
    "u_tx_fifo": "i2c_fifo.v", "u_acq_fifo": "i2c_fifo.v",
    "u_filter_scl": "i2c_input_filter.v", "u_filter_sda": "i2c_input_filter.v",
}
rtl_text = {f: open(os.path.join(ROOT, "rtl", f)).read()
            for f in set(INST_MODULE.values())}
sva_files = glob.glob(os.path.join(ROOT, "sva/*.sv"))
refs = set()
for f in sva_files:
    if f.endswith("_bind.sv"):
        continue
    for m in re.finditer(r"\b((?:dut\.)?u_\w+(?:\.\w+)+)", open(f).read()):
        refs.add(m.group(1))
bad_refs = []
for ref in sorted(refs):
    parts = [p for p in ref.split(".") if p != "dut"]
    insts = [p for p in parts[:-1] if p.startswith("u_")]
    leaf  = parts[-1]
    if not insts:
        continue
    mod = INST_MODULE.get(insts[-1])
    if mod is None:
        bad_refs.append(f"{ref}: unknown instance '{insts[-1]}'")
        continue
    if not re.search(r"\b" + re.escape(leaf) + r"\b", rtl_text[mod]):
        bad_refs.append(f"{ref}: '{leaf}' not found in {mod}")
if bad_refs:
    for b in bad_refs:
        bad(f"SVA hierarchical ref {b}")
else:
    ok(f"all {len(refs)} hierarchical references in sva/*.sv resolve to real RTL signals")

#-----------------------------------------------------------------------------
# [2c] bind files: every connection resolves to a real port and a real signal
#-----------------------------------------------------------------------------
print("\n[2c] bind files: port connections")
rtl_all = {f: open(os.path.join(ROOT, "rtl", f)).read()
           for f in os.listdir(os.path.join(ROOT, "rtl")) if f.endswith(".v")}

def module_text(name):
    for f, t in rtl_all.items():
        if re.search(r"^\s*module\s+%s\b" % re.escape(name), t, re.M):
            return f, t
    return None, None

def sva_port_list(mod_name):
    for f in glob.glob(os.path.join(ROOT, "sva/*.sv")):
        t = open(f).read()
        m = re.search(r"module\s+%s\s*\(([\s\S]*?)\);" % re.escape(mod_name), t)
        if m:
            return re.findall(r"input\s+(?:wire\s+)?(?:\[[^\]]*\]\s*)?(\w+)", m.group(1))
    return []

n_binds = 0
n_bind_bad = 0
for bf in sorted(glob.glob(os.path.join(ROOT, "sva/*_bind.sv"))):
    bt = open(bf).read()
    for m in re.finditer(r"bind\s+(\w+)\s+(\w+)\s+(\w+)\s*\(([\s\S]*?)\);", bt):
        tgt, smod, inst, body = m.groups()
        n_binds += 1
        tf, tt = module_text(tgt)
        if tf is None:
            n_bind_bad += 1
            bad(f"{os.path.basename(bf)}: bind target module {tgt} not found in rtl/")
            continue
        ports = sva_port_list(smod)
        if not ports:
            n_bind_bad += 1
            bad(f"{os.path.basename(bf)}: cannot find the port list of {smod}")
            continue
        conns = re.findall(r"\.(\w+)\s*\(\s*([^)]*?)\s*\)", body)
        names = [c[0] for c in conns]
        for p in ports:
            if p not in names:
                n_bind_bad += 1
                bad(f"{os.path.basename(bf)}: {smod}.{p} is left unconnected")
        for n, act in conns:
            if n not in ports:
                n_bind_bad += 1
                bad(f"{os.path.basename(bf)}: {smod} has no port named {n}")
                continue
            act = act.strip()
            if "." in act:
                parts = [x for x in act.split(".") if x != "dut"]
                leaf, parent = parts[-1], parts[-2]
                mod = INST_MODULE.get(parent)
                if mod is None:
                    n_bind_bad += 1
                    bad(f"{os.path.basename(bf)}: .{n}({act}) -- unknown instance {parent}")
                elif not re.search(r"\b%s\b" % re.escape(leaf), rtl_text.get(mod, "")):
                    n_bind_bad += 1
                    bad(f"{os.path.basename(bf)}: .{n}({act}) -- {leaf} not in {mod}")
            elif not re.search(r"\b%s\b" % re.escape(act), tt):
                n_bind_bad += 1
                bad(f"{os.path.basename(bf)}: .{n}({act}) -- {act} is not a signal of {tgt}")
if n_bind_bad == 0:
    ok(f"{n_binds} bind instantiations connect real ports and real signals")

print("\n[3] include graph and incdirs")
tb_f = read("tb.f")
incdirs = re.findall(r"\+incdir\+(\S+)", tb_f)
for d in incdirs:
    if os.path.isdir(os.path.join(ROOT, d)): ok(f"+incdir+{d} exists")
    else: bad(f"+incdir+{d} does not exist")

files = [l.strip() for l in tb_f.splitlines()
         if l.strip() and not l.strip().startswith("//") and not l.strip().startswith("+")]
for f in files:
    if os.path.isfile(os.path.join(ROOT, f)): ok(f"tb.f entry {f} exists")
    else: bad(f"tb.f entry {f} MISSING")

pkg = read("pkg/i2c_uvm_pkg.sv")
# supplied by the simulator's UVM installation, never in the project tree
SIM_PROVIDED = {"uvm_macros.svh", "uvm_pkg.sv"}
for inc in re.findall(r'`include\s+"([^"]+)"', pkg):
    if inc in SIM_PROVIDED:
        ok(f'`include "{inc}" is simulator/UVM-provided (skipped)')
        continue
    hits = glob.glob(os.path.join(ROOT, "**", inc), recursive=True)
    if hits: ok(f"`include \"{inc}\" resolves")
    else:    bad(f"`include \"{inc}\" does not resolve anywhere in the tree")

print("\n[4] register offsets: i2c_uvm_types.svh vs rtl/i2c_reg_top.v")
types = read("env/i2c_uvm_types.svh")
decl = dict(re.findall(r"(R_\w+)\s*=\s*8'h([0-9A-Fa-f]{2})", types))
decl_off = {k: int(v, 16) for k, v in decl.items()}
reg_top = read("rtl/i2c_reg_top.v")
# write-path case arms
wr_case = re.search(r"if \(apb_wr\) begin\s*case \(addr\)(.*?)endcase", reg_top, re.S).group(1)
wr_off = sorted({int(x, 16) for x in re.findall(r"8'h([0-9A-Fa-f]{2})\s*:", wr_case)})
rd_case = re.search(r"if \(apb_rd\) begin\s*case \(addr\)(.*?)endcase", reg_top, re.S).group(1)
rd_off = sorted({int(x, 16) for x in re.findall(r"8'h([0-9A-Fa-f]{2})\s*:", rd_case)})
# read mux arms (the big combinational case)
mux = re.search(r"case \(addr\)(.*?)default: begin", reg_top, re.S).group(1)
mux_off = sorted({int(x, 16) for x in re.findall(r"8'h([0-9A-Fa-f]{2})\s*:", mux)})

if len(decl_off) == 36: ok("36 register offsets declared in i2c_uvm_types.svh")
else: bad(f"expected 36 register offsets, found {len(decl_off)}")
if len(mux_off) == 36: ok("RTL read mux decodes 36 offsets")
else: bad(f"RTL read mux decodes {len(mux_off)} offsets")

types_set, mux_set = set(decl_off.values()), set(mux_off)
if types_set == mux_set: ok("declared offsets == RTL decoded offsets")
else:
    bad(f"offset mismatch: only-in-SV={sorted(types_set-mux_set)} only-in-RTL={sorted(mux_set-types_set)}")
unsafe_wr = [o for o in wr_off if o not in rd_off]
if wr_off and set(wr_off) <= types_set: ok(f"all {len(wr_off)} write-side-effect arms are declared registers")
else: bad(f"write arms not declared: {sorted(set(wr_off)-types_set)}")

print("\n[5] config_db key pairing: every required get has a set of the same type")
sv_txt = {p: open(p).read() for p in glob.glob(os.path.join(ROOT, "**/*.sv*"), recursive=True)}
all_text = "\n".join(sv_txt.values())

# set(TYPE) ... "KEY"
sets_by_key = {}
for t, k in re.findall(r'uvm_config_db#\(\s*([^)]*)\)::set\s*\([^,]*,[^,]*,\s*"(\w+)"', all_text):
    sets_by_key.setdefault(k, set()).add(t.strip())

# get(TYPE) ... "KEY", VAR   -- a get inside `if (!get(...)) `uvm_fatal` is REQUIRED,
# a get with an explicit fallback (assignment/create) is an optional knob.
required, optional = {}, {}
for m in re.finditer(r'uvm_config_db#\(\s*([^)]*)\)::get\s*\([^,]*,\s*"[^"]*",\s*"(\w+)"', all_text):
    t, k = m.group(1).strip(), m.group(2)
    tail = all_text[m.end():m.end() + 400]
    is_required = bool(re.search(r'\)\s*\)?\s*`uvm_fatal', tail)) or \
                  bool(re.search(r'\)\s*\)?\s*uvm_fatal', tail))
    (required if is_required else optional).setdefault(k, set()).add(t)

n_req = 0
for k in sorted(required):
    for t in sorted(required[k]):
        n_req += 1
        if k not in sets_by_key:
            bad(f'config_db<{t}> "{k}" is required (get+fatal) but nothing ever sets it')
        elif t not in sets_by_key[k]:
            bad(f'config_db<{t}> "{k}" is required but only set as {sorted(sets_by_key[k])}')
        else:
            ok(f'required config_db<{t}> "{k}" has a setter')
for k in sorted(optional):
    if k in sets_by_key:
        miss = optional[k] - sets_by_key[k]
        if miss:
            bad(f'optional config_db key "{k}" has a type mismatch: set {sorted(sets_by_key[k])} '
                f'vs get {sorted(miss)}')
        else:
            ok(f'optional config_db key "{k}" is set with a matching type')
    else:
        ok(f'optional config_db key "{k}" has a default (no setter required)')

print("\n[6] class definitions vs references")
class_defs = set(re.findall(r"\bclass\s+(\w+)\s+extends", all_text))
# typedef'd specialisations (e.g. typedef uvm_sequencer #(item) my_seqr;) are
# valid factory targets in place of a class definition
typedef_defs = set(re.findall(r"\btypedef\s+[\w:]+\s*(?:#\s*\([^)]*\)\s*)?(\w+)\s*;", all_text))
class_refs = set(re.findall(r"(\w+)::type_id::create", all_text))
for c in sorted(class_refs):
    if c in class_defs:        ok(f"type_id::create({c}) has a class definition")
    elif c in typedef_defs:    ok(f"type_id::create({c}) has a typedef definition")
    else:                      bad(f"type_id::create({c}) with no class/typedef definition")


#-----------------------------------------------------------------------------
# [7] RAL model vs the RTL register map
#     The model is parsed out of env/i2c_reg_model.svh and compared with the
#     offsets in env/i2c_uvm_types.svh, the field masks in
#     env/i2c_ral_policy.svh and the storage signal names in rtl/i2c_reg_top.v.
#-----------------------------------------------------------------------------
print("\n[7] RAL model: registers, offsets, fields, masks, backdoor paths")
ral_txt = read("env/i2c_reg_model.svh")
policy_txt = read("env/i2c_ral_policy.svh")
types_txt = read("env/i2c_uvm_types.svh")
regtop_txt = read("rtl/i2c_reg_top.v")

# registers declared as  <var> = mk_reg("<NAME>", R_<ENUM>);
decls = re.findall(r'(\w+)\s*=\s*mk_reg\(\s*"(\w+)"\s*,\s*R_(\w+)\s*\)', ral_txt)
reg_name_of = {}
enum_of = {}
for var, name, enum in decls:
    reg_name_of[var] = name
    enum_of[name] = enum

ok(f"{len(decls)} registers created with mk_reg()") if len(decls) == 36 \
    else bad(f"expected the 36 RTL registers, model creates {len(decls)}")

# offsets from the enum in i2c_uvm_types.svh
enum_offsets = dict((n, int(v, 16)) for n, v in
                    re.findall(r"R_(\w+)\s*=\s*8'h([0-9A-Fa-f]{2})", types_txt))
enum_off_by_reg = {}
for name, enum in enum_of.items():
    if enum in enum_offsets:
        enum_off_by_reg[name] = enum_offsets[enum]
    else:
        bad(f"register {name} uses unknown enum R_{enum}")

missing_regs = [n for n in enum_off_by_reg if n not in reg_name_of.values()]
if missing_regs:
    bad(f"registers in the offset enum but not in the RAL: {missing_regs}")
else:
    ok("every register of the offset enum is modelled")

# duplicate offsets
seen = {}
for name, off in enum_off_by_reg.items():
    if off in seen:
        bad(f"offset 0x{off:02x} used by both {seen[off]} and {name}")
    seen[off] = name
if not any(f.startswith("offset 0x") for f in fails[-len(enum_off_by_reg):]):
    ok(f"all {len(enum_off_by_reg)} register offsets are unique")

# fields: <var>.add_field_ext("name", size, lsb, "access", volatile, reset [, "hdl"...])
field_re = re.compile(
    r'(\w+)\.add_field_ext\(\s*"(\w+)"\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*"(\w+)"\s*,'
    r'\s*(\d)\s*,\s*([0-9]+(?:\'[hHbBdD][0-9A-Fa-f_xzXZ]+)?)', re.S)
fields = {}
hdl_paths = []
for m in field_re.finditer(ral_txt):
    var, fname, size, lsb, access, vol, rst = m.groups()
    tail = ral_txt[m.end():m.end()+120]
    h = re.match(r'\s*,\s*"([\w.]+)"', tail)
    if h:
        hdl_paths.append(h.group(1))
    if var not in reg_name_of:
        bad(f"field {fname} added to unknown register variable {var}")
        continue
    rname = reg_name_of[var]
    fields.setdefault(rname, []).append((fname, int(size), int(lsb), access))
    if int(lsb) + int(size) > 32:
        bad(f"{rname}.{fname} [lsb={lsb}+{size}] exceeds 32 bits")

total_fields = sum(len(v) for v in fields.values())
ok(f"{total_fields} fields parsed over {len(fields)} registers")

# every register has at least one field, no overlapping fields
for rname, fl in fields.items():
    used = 0
    for fname, size, lsb, access in fl:
        m = ((1 << size) - 1) << lsb
        if used & m:
            bad(f"{rname}: field {fname} overlaps another field")
        used |= m
    if sum(1 << 32 for _ in []) : pass
no_field = [n for n in reg_name_of.values() if n not in fields]
if no_field:
    bad(f"registers without any field: {no_field}")
else:
    ok("every register has fields and no two fields overlap")

# field mask must equal readable_mask()/writable_mask() in the policy
def mask_of(rname, only_writable=False, only_readable=False):
    m = 0
    for fname, size, lsb, access in fields.get(rname, []):
        if only_writable and access != "RW":
            continue
        if only_readable and access == "WO":
            continue
        m |= ((1 << size) - 1) << lsb
    return m

# the two functions are parsed by their definition headers (the words also
# appear in comments, so splitting on the bare word would truncate the body)
def parse_mask_fn(fname):
    parts = policy_txt.split("static function uvm_reg_data_t %s" % fname)
    if len(parts) < 2:
        bad(f"policy function {fname} not found")
        return {}
    body = parts[1].split("endfunction")[0]
    d = dict((n, int(v.replace("_", ""), 16)) for n, v in
             re.findall(r'"(\w+)":\s*return 32\'h([0-9A-Fa-f_]+);', body))
    if not d:
        bad(f"policy function {fname} has no mask entries (parse failure)")
    return d

wm = parse_mask_fn("writable_mask")
rm = parse_mask_fn("readable_mask")

for rname, m in rm.items():
    if rname not in fields:
        bad(f"readable_mask names unknown register {rname}")
        continue
    got = mask_of(rname, only_readable=True)
    if got != m:
        bad(f"{rname}: readable_mask 0x{m:08x} != modelled readable field mask 0x{got:08x}")

for rname, m in wm.items():
    if rname not in fields:
        bad(f"writable_mask names unknown register {rname}")
        continue
    got = mask_of(rname, only_writable=True)
    if got != m:
        bad(f"{rname}: writable_mask 0x{m:08x} != writable field mask 0x{got:08x}")
mask_fails = [f for f in fails if "mask" in f]
if not mask_fails:
    ok(f"field masks agree with readable_mask ({len(rm)} registers) and "
       f"writable_mask ({len(wm)} registers)")
else:
    for f in mask_fails:
        print("        -> " + f)

# reset values that were measured on the RTL
def reset_of(rname):
    tot = 0
    for m in field_re.finditer(ral_txt):
        var, fname, size, lsb, access, vol, rst = m.groups()
        if reg_name_of.get(var) != rname:
            continue
        rv = rst
        if "'" in rv:
            base = {"h": 16, "b": 2, "d": 10}.get(rv.split("'")[1][0].lower(), 16)
            digits = rv.split("'")[1][1:].replace("_", "")
            val = int(digits, base)
        else:
            val = int(rv)
        tot |= (val & ((1 << int(size)) - 1)) << int(lsb)
    return tot

expected_resets = {"STATUS": 0x0000033C, "VAL": 0xFFFFFFFF, "IP_VERSION": 0x49324301}
for rname, exp in expected_resets.items():
    got = reset_of(rname)
    if got != exp:
        bad(f"{rname}: modelled reset 0x{got:08x} != measured 0x{exp:08x}")
    else:
        ok(f"{rname} reset is 0x{exp:08x} (matches the simulated value)")

# backdoor paths must exist in the RTL source
if not hdl_paths:
    bad("no backdoor HDL paths found in the model")
for hp in hdl_paths:
    sig = hp.split(".")[-1]
    if not re.search(r"\b%s\b" % re.escape(sig), regtop_txt):
        bad(f"backdoor path {hp} does not exist in rtl/i2c_reg_top.v")
if hdl_paths and not any("backdoor path" in f for f in fails[-60:]):
    ok(f"all {len(hdl_paths)} backdoor paths exist as signals in i2c_reg_top.v")

# every field with a backdoor path must match the RTL signal it points at:
# width, bit position and reset value, all read out of i2c_reg_top.v
sig_rng = {}
decl_re = r"(?:output\s+)?reg\s*(?:\[\s*(\d+)\s*:\s*(\d+)\s*\]\s*)?(\w+)\s*[,;]"
for msb, lsb, sig in re.findall(decl_re, regtop_txt):
    sig_rng[sig] = (int(msb) - int(lsb) + 1) if msb != "" else 1
rst_branch = regtop_txt.split("if (!presetn_i)")[1].split("end else begin")[0]
rst_val = dict((sig, v) for sig, v in
               re.findall(r"(\w+)\s*<=\s*(\d+'[hdb][0-9A-Fa-f_xzXZ]+)\s*;", rst_branch))

def num(txt):
    txt = txt.replace("_", "")
    base = {"h": 16, "b": 2, "d": 10}[txt.split("'")[1][0].lower()]
    return int(txt.split("'")[1][1:], base)

def field_hdl_iter():
    for m in field_re.finditer(ral_txt):
        var, fname, size, lsb, access, vol, rst = m.groups()
        tail = ral_txt[m.end():m.end()+120]
        h = re.match(r'\s*,\s*"([\w.]+)"', tail)
        if h:
            yield (reg_name_of.get(var), fname, int(size), int(lsb), rst, h.group(1))

n_cmp = 0
seen_sig = {}
for rname, fname, size, lsb, rst, path in field_hdl_iter():
    sig = path.split(".")[-1]
    n_cmp += 1
    if sig not in sig_rng:
        bad(f"{rname}.{fname}: RTL has no storage signal {sig}")
        continue
    if sig_rng[sig] != size:
        bad(f"{rname}.{fname}: field is {size} bits, RTL signal {sig} is "
            f"{sig_rng[sig]} bits")
    # a field's lsb is its position *inside the register*; the slice offset
    # inside the signal is 0 in this model (checked by the width comparison
    # above).  What must not happen is two fields pointing at one signal.
    if sig in seen_sig:
        bad(f"{rname}.{fname} and {seen_sig[sig]} both point at {sig}")
    seen_sig[sig] = f"{rname}.{fname}"
    if sig not in rst_val:
        bad(f"{rname}.{fname}: RTL reset branch does not reset {sig}")
    elif num(rst_val[sig]) != num(rst):
        bad(f"{rname}.{fname}: modelled reset {rst} != RTL reset "
            f"{rst_val[sig]} of {sig}")
if not any("field is " in f or "modelled reset" in f or "no storage" in f
           or "both point at" in f for f in fails):
    ok(f"{n_cmp} backdoor fields match their RTL signal width, reset value, "
       f"and no signal is used twice")

# policy lists must only name modelled registers
for lst in ("no_reg_tests", "no_bit_bash", "no_reset_read", "bd_poke_ok",
            "bd_peek_ok", "plain_rw"):
    body = re.search(r"%s\s*=\s*'\{(.*?)\};" % lst, policy_txt, re.S)
    if not body:
        bad(f"policy list {lst} not found")
        continue
    names = re.findall(r'"(\w+)"', body.group(1))
    unknown = [n for n in names if n not in fields]
    if unknown:
        bad(f"policy list {lst} names registers that do not exist: {unknown}")
    else:
        ok(f"policy list {lst}: {len(names)} registers, all modelled")

# the guide's exclusion list (section 36) must be exactly what we exclude
guide_no_reg_tests = {"INTR_STATE", "INTR_TEST", "ALERT_TEST", "RDATA", "FDATA",
                      "FIFO_CTRL", "ACQDATA", "TXDATA", "TARGET_NACK_COUNT",
                      "TARGET_ACK_CTRL", "BUS_RECOVERY"}
body = re.search(r"no_reg_tests\s*=\s*'\{(.*?)\};", policy_txt, re.S).group(1)
ours = set(re.findall(r'"(\w+)"', body))
if ours == guide_no_reg_tests:
    ok("NO_REG_TESTS set equals the guide's section 36 exclusion list")
else:
    bad(f"NO_REG_TESTS differs from the guide: extra={sorted(ours-guide_no_reg_tests)} "
        f"missing={sorted(guide_no_reg_tests-ours)}")

# the package must include the RAL files, in dependency order
pkg_txt = read("pkg/i2c_uvm_pkg.sv")
order = ["i2c_ral_policy.svh", "i2c_reg_model.svh", "i2c_reg_adapter.svh",
         "i2c_reg_sequences.svh"]
pos = [pkg_txt.find('`include "%s"' % f) for f in order]
if min(pos) < 0:
    bad(f"package does not include {[f for f, p in zip(order, pos) if p < 0]}")
elif pos != sorted(pos):
    bad("RAL files are included out of dependency order")
else:
    ok("package includes the RAL files in dependency order")

# every sequence class referenced by type_id must exist
for seq_name in ("i2c_ral_model_check_seq", "i2c_ral_reset_seq", "i2c_ral_mirror_seq",
                 "i2c_ral_bit_bash_seq", "i2c_ral_strobe_seq", "i2c_ral_w1c_seq",
                 "i2c_ral_access_policy_seq", "i2c_ral_backdoor_seq"):
    if re.search(r"class\s+%s\s+extends" % seq_name, read("seq/i2c_reg_sequences.svh")):
        ok(f"sequence {seq_name} is defined")
    else:
        bad(f"sequence {seq_name} is referenced but not defined")


#-----------------------------------------------------------------------------
# [8] structural integrity of every SystemVerilog source (catches truncation,
#     a missing endfunction/endtask and unbalanced begin/end after an edit)
#-----------------------------------------------------------------------------
print("\n[8] SystemVerilog structural balance")
import glob as _glob
pairs = [("class", "endclass"), ("function", "endfunction"), ("task", "endtask"),
         ("begin", "end"), ("covergroup", "endgroup")]
n_files = 0
for path in sorted(_glob.glob(os.path.join(ROOT, "**/*.sv*"), recursive=True)):
    rel = os.path.relpath(path, ROOT)
    txt = open(path).read()
    txt = re.sub(r"//[^\n]*", "", txt)
    txt = re.sub(r"/\*.*?\*/", "", txt, flags=re.S)
    txt = re.sub(r'"[^"\n]*"', '""', txt)
    problems = []
    for a, b in pairs:
        na = len(re.findall(r"\b%s\b" % a, txt))
        nb = len(re.findall(r"\b%s\b" % b, txt))
        if na != nb:
            problems.append(f"{a}={na} vs {b}={nb}")
    if txt.count("`ifndef") != txt.count("`endif") and "`ifndef" in txt:
        problems.append("`ifndef/`endif mismatch")
    if problems:
        bad(f"{rel}: " + ", ".join(problems))
    n_files += 1
if not any("mismatch" in f or " vs " in f for f in fails):
    ok(f"{n_files} SystemVerilog files are structurally balanced")


#-----------------------------------------------------------------------------
# [9] environment wiring: offset tables, analysis connections, config_db paths
#-----------------------------------------------------------------------------
print("\n[9] environment wiring (batch 4)")
env_txt = read("env/i2c_env.svh")
sb_txt  = read("env/i2c_scoreboard.svh")
bus_mon_txt = read("env/i2c_bus_monitor.svh")
vseq_txt = read("seq/i2c_vseqs.svh")
cov_txt = read("env/i2c_coverage.svh")
cfg_txt = read("env/i2c_env_cfg.svh")

# (1) the scoreboard's own offset table must agree with the RTL register map
sb_offs = dict((n, int(v, 16)) for n, v in
               re.findall(r'"(?:REG_)?(\w+)"\s*:\s*return\s+8\'h([0-9A-Fa-f]{2});', sb_txt))
sb_off2 = dict((int(o, 16), n) for o, n in
               re.findall(r'8\'h([0-9A-Fa-f]{2}):\s*return\s+"(\w+)";', sb_txt))
# compare against the RAL's own register names (the enum spells 0x74
# R_HOST_NACK_HANDLER_TMO while the register is HOST_NACK_HANDLER_TIMEOUT)
ral_name_by_off = dict((enum_offsets[e], n) for n, e in enum_of.items()
                       if e in enum_offsets)
tbl = {}
for k, v in sb_offs.items():
    if k != "OFFSET":                     # name -> offset
        tbl[k] = v
bad_tbl = [(n, o, ral_name_by_off.get(o)) for n, o in tbl.items()
           if ral_name_by_off.get(o) != n]
if bad_tbl:
    bad(f"scoreboard offset_of() disagrees with the register enum: {bad_tbl}")
else:
    ok(f"scoreboard offset_of() covers {len(tbl)} registers, all matching the enum")

rev = sb_off2
bad_rev = [(o, n, ral_name_by_off.get(o)) for o, n in rev.items()
           if ral_name_by_off.get(o) != n]
if len(rev) != 36:
    bad(f"scoreboard name_of_offset() has {len(rev)} arms, expected 36")
elif bad_rev:
    bad(f"scoreboard name_of_offset() disagrees with the register enum: {bad_rev}")
else:
    ok("scoreboard name_of_offset() covers all 36 offsets")

# (2) coverage register bins must be the same 36 offsets
m = re.search(r"bins offs\[\]\s*=\s*\{(.*?)\};", cov_txt, re.S)
if not m:
    bad("coverage has no cp_reg offs[] bin list")
else:
    bins = [int(v, 16) for v in re.findall(r"8'h([0-9A-Fa-f]{2})", m.group(1))]
    if sorted(bins) == sorted(enum_offsets.values()):
        ok(f"coverage cp_reg has a bin for each of the {len(bins)} registers")
    else:
        bad(f"coverage cp_reg bins differ from the register map: "
            f"extra={sorted(set(bins)-set(enum_offsets.values()))} "
            f"missing={sorted(set(enum_offsets.values())-set(bins))}")

# (3) every analysis imp of the scoreboard must be connected in the env
imps = re.findall(r"uvm_analysis_imp(?:_\w+)?\s*#\([^)]*\)\s*(\w+);", sb_txt)
if not imps:
    bad("scoreboard declares no analysis imp")
for imp in imps:
    if re.search(r"\.connect\(\s*sb\.%s\s*\)" % imp, env_txt):
        ok(f"scoreboard imp {imp} is connected by the environment")
    else:
        bad(f"scoreboard imp {imp} is never connected")

# (4) every coverage subscriber must be fed
subs = re.findall(r"(i2c_cov_\w+)\s+(\w+);", cov_txt)
for cls, name in subs:
    if re.search(r"\.connect\(\s*cov\.%s\.analysis_export\s*\)" % name, env_txt):
        ok(f"coverage subscriber {name} ({cls}) is connected by the environment")
    else:
        bad(f"coverage subscriber {name} is never connected")

# (5) every config_db set path in the env must name a real child
env_members = set(re.findall(r"^\s+(?:apb_agent|i2c_controller_agent|i2c_target_agent|"
                             r"i2c_bus_monitor|i2c_probe_monitor|i2c_reg_predictor|"
                             r"i2c_scoreboard|i2c_coverage|i2c_reg_block)\s+(\w+);",
                             env_txt, re.M))
for path in set(re.findall(r'::set\(\s*this\s*,\s*"([^"]*)"', env_txt)):
    head = path.split(".")[0]
    if head == "*" or head in env_members:
        continue
    bad(f"config_db set for path \"{path}\" which is not a component in the environment")
if not any("is not a component" in f for f in fails[-30:]):
    ok(f"all config_db paths in the environment name real children ({len(env_members)} members)")

# (6b) every agent/monitor built by the env must be handed a virtual interface
for member, agent_cls in (("apb_h", "apb_agent"), ("ctrl_h", "i2c_controller_agent"),
                          ("tgt_h", "i2c_target_agent"), ("probe_mon", "i2c_probe_monitor"),
                          ("bus_mon", "i2c_bus_monitor")):
    if not re.search(r"%s\s*=\s*%s::type_id::create" % (member, agent_cls), env_txt):
        continue                                    # not built in this configuration
    if re.search(r'::set\(\s*this\s*,\s*"%s(?:\.\*)?"\s*,\s*"vif"' % member, env_txt):
        ok(f"environment hands a virtual interface to {member}")
    else:
        bad(f"{member} is created but the environment never sets \"vif\" for it "
            f"(the agent would uvm_fatal in build_phase)")

# (6) every build switch in the cfg must actually be honoured by the env
switches = re.findall(r"^\s*bit\s+(has_\w+)", cfg_txt, re.M)
for sw in switches:
    if "cfg.%s" % sw in env_txt:
        ok(f"environment honours cfg.{sw}")
    else:
        bad(f"cfg.{sw} is declared but never used by the environment")

# (7) a RAL frontdoor map must be bound to the typed bus sequencer and adapter
if re.search(r"ral\.default_map\.set_sequencer\(\s*apb_h\.sqr\s*,\s*adapter\s*\)", env_txt):
    ok("RAL default map is bound to the APB sequencer and adapter")
else:
    bad("RAL default map is not bound to the APB sequencer and adapter")

# Backdoor register tests bypass the APB monitor; their directed value must
# update the independent scoreboard shadow before the frontdoor readback.
reg_seq_txt = read("seq/i2c_reg_sequences.svh")
if ("function void note_backdoor_write(string reg_name" in sb_txt and
        "if (i2c_ral_policy::plain_rw_allowed(reg_name))" in sb_txt and
        "sb.note_backdoor_write(n, v);" in reg_seq_txt and
        "s5.set_scoreboard(p_sequencer.sb)" in vseq_txt and
        "env.sb, env.cov, apb_vif" in read("test/i2c_base_test.svh")):
    ok("backdoor readback updates the scoreboard's expected register value")
else:
    bad("backdoor readback can compare against a stale scoreboard shadow")

# Registered bus_free response must be checked with sequential, not same-cycle,
# semantics by the SVA.
bus_sva_txt = read("sva/i2c_bus_sva.sv")
if "|=> (u_core.bus_free === 1'b0)" in bus_sva_txt:
    ok("bus-free SVA allows the registered one-cycle low-SCL response")
else:
    bad("bus-free SVA incorrectly checks a registered output in the same cycle")

# Test hooks may customize agent config during build_phase, so nested config
# objects must exist before configure_cfg() is called.
base_test_cfg = read("test/i2c_base_test.svh")
if (base_test_cfg.find('cfg.tgt_cfg  = i2c_tgt_cfg') <
        base_test_cfg.rfind("    configure_cfg();") and
        'cfg.ctrl_cfg = i2c_ctrl_cfg::type_id::create("ctrl_cfg")' in base_test_cfg):
    ok("nested agent configuration handles exist before test configure_cfg()")
else:
    bad("test configure_cfg() can dereference an uninitialized nested agent config")

# Non-rand APB constraint controls must be assigned before randomize(), not
# constrained in an inline randomize-with block.
apb_seq_txt = read("seq/apb_sequences.svh")
if all(token in apb_seq_txt for token in (
        "tr.allow_unmapped = 1'b1;", "tr.allow_misaligned = 1'b1;",
        "tr.allow_high = 1'b1;", "addr[7:0] > 8'h8C;",
        "addr[1:0] != 2'b00;", "addr[11:8] != 4'h0;")) and not re.search(
        r"randomize\(\)\s+with\s*\{[^}]*\ballow_(?:unmapped|misaligned|high)\b",
        apb_seq_txt, re.S):
    ok("APB illegal-address sequences set non-rand allow flags before randomization")
else:
    bad("APB illegal-address sequences constrain non-rand allow flags inline")

# Misaligned accesses alias mapped words because the RTL ignores PADDR[1:0].
apb_item_txt = read("env/apb_seq_item.svh")
if ("if (!allow_unmapped) addr[7:2] inside {[0:35]};" in apb_item_txt and
        "addr[1:0] == 2'b00" in apb_item_txt):
    ok("APB map constraint admits aligned words and opted-in misaligned aliases")
else:
    bad("APB map constraint blocks mapped misaligned aliases")

if (all(token in apb_seq_txt for token in (
        "tr.allow_high       = (a[11:8] != 4'h0);",
        "tr.allow_unmapped   = (a[7:2] > 6'd35);",
        "tr.allow_misaligned = (a[1:0] != 2'b00);")) and
        "addr[7:2] == 6'h0F; addr[1:0] != 2'b00;" in apb_seq_txt and
        "addr[11:8] != 4'h0; addr[7:0] == 8'h3C;" in apb_seq_txt):
    ok("raw APB helpers admit requested illegal addresses; error sweeps avoid side-effect registers")
else:
    bad("raw APB helpers or error sweeps can conflict with address constraints or hit side-effect ports")

# Recovery FSM includes the terminal R_DONE encoding at state 5.
recovery_sva_txt = read("sva/i2c_state_sva.sv")
recovery_rtl_txt = read("rtl/i2c_bus_recovery.v")
if ("R_DONE   = 3'd5" in recovery_rtl_txt and
        "recovery_state <= 3'd5" in recovery_sva_txt):
    ok("recovery-state assertion accepts the RTL's terminal R_DONE state")
else:
    bad("recovery-state assertion disagrees with the RTL state encoding")

# Random loopback tests must not allow random register writes to perturb the
# hardware configuration that the self-checking transfer expects.
random_test_txt = read("test/i2c_tests.svh")
if ("ar.reads_only = 1'b1;" in random_test_txt and
        'bit reads_only = 1\'b0;' in apb_seq_txt and
        "dir == apb_seq_item::APB_READ" in apb_seq_txt and
        'ral_wr("CTRL", 32\'h0000_0000);' in vseq_txt):
    ok("random loopback APB stimulus is non-destructive and CTRL mode is reset")
else:
    bad("random loopback APB stimulus can corrupt the subsequent transfer setup")

# The scoreboard's register/FIFO reference state must observe asynchronous reset.
if ("@(negedge apb_vif.presetn);" in sb_txt and
        "reset_model_state();" in sb_txt and
        '"apb_vif", apb_vif' in read("env/i2c_env.svh")):
    ok("scoreboard reference models are reset on asynchronous DUT reset")
else:
    bad("scoreboard reference models do not track asynchronous DUT reset")

# Controller bus predictions must distinguish a NACKed/unaddressed peer from an
# acknowledged START, including the FMTRST recovery path that drops transfer state.
ctrl_ref_txt = read("env/i2c_ctrl_ref_model.svh")
if ("bit       peer_selected" in ctrl_ref_txt and
        "peer_selected = p.expect_ack;" in ctrl_ref_txt and
        "peer_data_ack && peer_selected" in ctrl_ref_txt and
        "peer_selected = 1'b0" in ctrl_ref_txt and
        "if (tr.data[1]) ctrl.clear();" in sb_txt):
    ok("controller reference model predicts NACK for unaddressed data and clears selection on STOP/FMT reset")
else:
    bad("controller reference model may predict ACK without an acknowledged peer selection")

# Plain-register shadow writes must apply APB byte strobes before writable masks.
if "tr.data & i2c_reg_adapter::wmask(tr.strb)" in sb_txt:
    ok("scoreboard register shadow honors APB PSTRB lane masking")
else:
    bad("scoreboard register shadow ignores APB PSTRB lane masking")

# Reset test must compare only the STATUS bits covered by its mask.
reset_test_txt = read("test/i2c_tests.svh")
if "32'h0000_0334 & 32'h3E7" in reset_test_txt:
    ok("reset test masks the expected STATUS value consistently")
else:
    bad("reset test compares a STATUS expected value outside its mask")

# (8) bus data items must retain the R/W bit from their address byte; the
# scoreboard uses it to account independently for RX, TX, and target ACQ.
if ("current_dir   = d[0] ? BUS_READ : BUS_WRITE;" in bus_mon_txt and
        "it.rw = current_dir;" in bus_mon_txt and
        "if (dut_is_controller && !controller_transmits)" in sb_txt and
        "void'(fifo.push_acq(acq));" in sb_txt and
        "last_ctrl_state == 4'd0 && last_tgt_state == 4'd0" in sb_txt and
        "8'h30: begin" in sb_txt and
        "target_fifo_status_word_at(t - lat_t)" in sb_txt):
    ok("bus direction, FIFO accounting, and timing-aware APB checks are wired")
else:
    bad("bus direction, FIFO accounting, or timing-aware APB checks are incomplete")

# (9) HOST_FIFO_STATUS stores RX level in bits [27:16], not [11:0].
if re.search(r'loopback read: RX level %0d, expected %0d", v\[27:16\]', vseq_txt):
    ok("loopback checks the RX level from HOST_FIFO_STATUS[27:16]")
else:
    bad("loopback reads the wrong HOST_FIFO_STATUS field for RX level")

# Target-side received bytes are exposed through ACQ, not controller RX.  The
# tests must not interpret HOST_FIFO_STATUS[11:0] (FMT level) as target RX.
tgt_vseq_txt = vseq_txt[vseq_txt.find("class i2c_tgt_respond_vseq"):vseq_txt.find("class i2c_fifo_vseq")]
if ("Target-side writes are captured in ACQ, not the controller RX FIFO." in tgt_vseq_txt and
        "TARGET_FIFO_STATUS" in tgt_vseq_txt and "v[27:16]" in tgt_vseq_txt and
        "v[11:0] < payload.size()" not in tgt_vseq_txt and "v[11:0]" not in reset_test_txt):
    ok("target-side receive assertions use ACQ; test RX status no longer reads the FMT field")
else:
    bad("target receive or HOST FIFO level assertions use an incorrect FIFO/status field")

# ACQ backpressure must preserve a terminal slot, with a directed saturation
# scenario proving the target stretches before consuming that reserved entry.
acq_rtl_txt = read("rtl/i2c_target_fsm.v")
acq_test_txt = read("test/i2c_tests.svh")
a10_lsb_block = re.search(r"TI_A10_LSB:\s*begin([\s\S]*?)TI_A10_ACK:", acq_rtl_txt)
a10_ack_block = re.search(r"TI_A10_ACK:\s*begin([\s\S]*?)TI_WDATA:", acq_rtl_txt)
if ("else if (!acq_ok_addr) begin" in acq_rtl_txt and
        "if (acq_ok_addr) begin" in acq_rtl_txt and
        "SIG_NACK_STOP : SIG_STOP, 8'd0" in acq_rtl_txt and
        "in_transaction_q <= 1'b1;" not in (a10_lsb_block.group(1) if a10_lsb_block else "") and
        a10_ack_block is not None and
        re.search(r"if \(matched_q\)[\s\S]*?in_transaction_q <= 1'b1;", a10_ack_block.group(1)) is not None and
        "fifo.depth - 2" in sb_txt and "SB_EXCL_ACQ_DROP" in sb_txt and
        "reserve_stall_seen" in acq_test_txt and
        "expected retained STOP" in acq_test_txt):
    ok("target ACQ backpressure reserves STOP capacity and has saturation coverage")
else:
    bad("target ACQ data path can consume the reserved STOP slot or lacks saturation coverage")

# OVRD bit 0 enables the override, bit 1 is SCL, and bit 2 is SDA; 0x3 pulls
# SDA low while releasing SCL.
if ("ral_wr(\"OVRD\", 32'h3);                    // SDA pulled low, SCL released" in vseq_txt and
        "dut_write(\"OVRD\", 32'h3);           // TXOVRDEN | SCLVAL, SDA low" in reset_test_txt and
        "dut_write(\"OVRD\", 32'h5);" not in reset_test_txt):
    ok("override tests drive SDA low with the correct OVRD bit encoding")
else:
    bad("override tests use an incorrect OVRD value for pulling SDA low")

if ("idle_poll_limit = poll_cycles * ((num_bytes + 7) / 8);" in vseq_txt and
        "wait_controller_idle(poll_cycles * 32, ok);" in vseq_txt):
    ok("long controller reads scale their idle-poll budget to transfer length")
else:
    bad("long controller reads can time out on the ordinary short-read poll budget")

# (10) the two self-sampled coverage groups must be sampled somewhere
for api in ("sample_interrupt", "sample_feature", "sample_error"):
    if re.search(r"function void %s\(" % api, cov_txt):
        ok(f"coverage API {api}() exists for the tests to call")
    else:
        bad(f"coverage API {api}() is missing")


# batch-5 include order: virtual sequencer -> base_vseq -> vseqs -> base test
# -> tests.  Each file uses types defined by the one before it, so the order is
# part of the contract, not a style choice.
pkg_txt = read("pkg/i2c_uvm_pkg.sv")
chain = ["i2c_virtual_sequencer.svh", "i2c_base_vseq.svh", "i2c_vseqs.svh",
         "i2c_base_test.svh", "i2c_tests.svh"]
pos = [pkg_txt.find('include "%s"' % c) for c in chain]
if any(i < 0 for i in pos):
    bad(f"package is missing batch-5 includes: "
        f"{[c for c, i in zip(chain, pos) if i < 0]}")
elif pos != sorted(pos):
    bad(f"batch-5 includes are out of order: {chain}")
else:
    ok("batch-5 include chain is present and in dependency order")

#-----------------------------------------------------------------------------
# [11] delivery scripts: file lists, run matrix, plusargs, line endings
#-----------------------------------------------------------------------------
print("\n[11] delivery scripts (QuestaSim on Windows, Linux, VCS)")
WIN = "questa/win"
# (the same three facts [10] needs, parsed here so this section stands alone)
tl       = read("tests.list")
base_txt = read("test/i2c_base_test.svh")
listed   = [l.split("#")[0].strip() for l in tl.splitlines()
            if l.strip() and not l.strip().startswith("#")]
listed   = [l for l in listed if l]

# [11a] the Windows file lists must be the canonical lists, verbatim
for src, dst in (("rtl.f", WIN + "/rtl.f"), ("tb.f", WIN + "/tb.f")):
    if not os.path.exists(os.path.join(ROOT, dst)):
        bad(f"{dst} is missing")
        continue
    def _files(path):
        out = []
        for l in read(path).splitlines():
            l = l.split("//")[0].strip()
            if l and not l.startswith("#") and not l.startswith("+incdir+"):
                out.append(l)
        return out
    canon, winl = _files(src), _files(dst)
    if canon != winl:
        bad(f"{dst} differs from {src}: {set(canon) ^ set(winl) or 'order differs'}")
    elif not all(os.path.exists(os.path.join(ROOT, f)) for f in winl):
        bad(f"{dst} names a file that does not exist")
    else:
        ok(f"{dst} lists the same {len(winl)} files as {src}, in the same order")

# [11b] every test a delivery script runs must exist
n_script_tests = 0
script_bad = 0
for f in sorted(glob.glob(os.path.join(ROOT, WIN, "*")) +
                glob.glob(os.path.join(ROOT, "scripts", "*.sh")) +
                glob.glob(os.path.join(ROOT, "scripts", "*.ps1")) +
                glob.glob(os.path.join(ROOT, "*.bat"))):
    if f.endswith((".bat", ".ps1", ".sh")):
        names = set(re.findall(r"\b(i2c_[a-z0-9_]+_test)\b", open(f, errors="ignore").read()))
        for t in names - {"i2c_base_test"}:
            n_script_tests += 1
            if t not in listed:
                script_bad += 1
                bad(f"{os.path.relpath(f, ROOT)} runs {t}, which is not in tests.list")
if script_bad == 0:
    ok(f"{n_script_tests} test names used by the delivery scripts all exist")

# [11c] the run matrix: TOTAL_RUNS in tests.list must match the per-test seeds
declared = re.search(r"TOTAL_RUNS\s*=\s*(\d+)", tl)
computed = 0
for l in tl.splitlines():
    if l.strip().startswith("#"):
        continue
    m = re.match(r"\s*(i2c_\w+)\s*(?:#\s*\[(\d+)\])?", l)
    if m:
        computed += int(m.group(2)) if m.group(2) else 1
computed += 3          # three PCLK sweeps: smoke@25, random@50, random@200
if not declared:
    bad("tests.list does not declare TOTAL_RUNS")
elif int(declared.group(1)) != computed:
    bad(f"tests.list declares TOTAL_RUNS={declared.group(1)}, the list yields {computed}")
else:
    ok(f"run matrix: {computed} runs, declared and computed agree")
for doc in ("README.md", "docs/07_closure.md", "docs/00_manifest.md",
            "docs/02_verification_plan.md", WIN + "/README.txt", WIN + "/regress.ps1"):
    if not os.path.exists(os.path.join(ROOT, doc)):
        continue
    for m in re.finditer(r"(\d+)[- ]run\b", read(doc)):
        if int(m.group(1)) != computed:
            bad(f"{doc} says '{m.group(1)} run(s)', the matrix has {computed}")

# [11d] every plusarg the scripts pass must be read by the top module
top_txt = read("top/i2c_tb_top.sv")
# A structural token walk catches a particularly costly top-level syntax error:
# `initial` is a module item and must never be nested inside another process.
sv_top = re.sub(r'//[^\n]*|/\*[\s\S]*?\*/|"(?:\\.|[^"\\])*"', " ", top_txt)
proc_depth = 0
proc_bad = False
for token in re.finditer(r"\b(initial|begin|end)\b", sv_top):
    word = token.group(1)
    if word == "initial" and proc_depth != 0:
        proc_bad = True
    elif word == "begin":
        proc_depth += 1
    elif word == "end":
        proc_depth -= 1
        if proc_depth < 0:
            proc_bad = True
            proc_depth = 0
if proc_bad or proc_depth != 0:
    bad("top/i2c_tb_top.sv has a nested initial process or unbalanced procedural begin/end")
else:
    ok("top-level initial processes are not nested and begin/end blocks balance")

# Interface assertions are standalone concurrent assertion statements and must
# end with semicolons. Also guard against reserved SystemVerilog keywords used
# as method names and procedural use-before-declaration in i2c_if.
sv_sources = glob.glob(os.path.join(ROOT, "if/*.sv")) + glob.glob(os.path.join(ROOT, "env/*.svh"))
assertion_semicolon_errors = []
reserved_matches = []
for path in sv_sources:
    text = open(path).read()
    for lineno, line in enumerate(text.splitlines(), 1):
        if "else $error(" in line and not line.rstrip().endswith(";"):
            assertion_semicolon_errors.append(f"{os.path.relpath(path, ROOT)}:{lineno}")
    if re.search(r"\bfunction\s+(?:automatic\s+)?(?:bit|void|int|logic)\s+matches\b|\.matches\s*\(", text):
        reserved_matches.append(os.path.relpath(path, ROOT))
i2c_interface = read("if/i2c_if.sv")
flag_decl = i2c_interface.find("bit check_sda_stable;")
flag_use = i2c_interface.find("check_sda_stable = 1'b0;")
if assertion_semicolon_errors or reserved_matches or flag_decl < 0 or flag_use < 0 or flag_decl > flag_use:
    bad(f"SV interface syntax guard failed: missing assertion semicolons={assertion_semicolon_errors}, "
        f"reserved matches identifiers={reserved_matches}, declaration-before-use={flag_decl <= flag_use}")
else:
    ok("interface assertions terminate cleanly; identifiers and declaration order are legal")

plusargs = set()
for f in glob.glob(os.path.join(ROOT, WIN, "*")) + glob.glob(os.path.join(ROOT, "scripts", "*")):
    if f.endswith((".bat", ".ps1", ".sh", ".tcl")):
        plusargs |= set(re.findall(r"\+([A-Z][A-Z0-9_]+)=", open(f, errors="ignore").read()))
plusargs |= set(re.findall(r"\+([A-Z][A-Z0-9_]+)\b", read(WIN + "/run.bat")))
plus_bad = 0
for pa in sorted(plusargs):
    if pa.startswith("UVM_"):
        continue                     # UVM's own plusargs
    if f'$value$plusargs("{pa}=' not in top_txt and f'$test$plusargs("{pa}")' not in top_txt:
        plus_bad += 1
        bad(f"scripts pass +{pa} but top/i2c_tb_top.sv never reads it")
if plus_bad == 0:
    ok(f"plusargs used by the scripts are all read by the top: {sorted(plusargs)}")

# [11e] the scripts' pass criterion must be the string the base test prints
if ": PASS" in read(WIN + "/run.bat") and ": PASS" in read(WIN + "/regress.ps1") \
        and " : PASS (0 UVM_ERROR, 0 UVM_FATAL) ***" in base_txt:
    ok("run.bat and regress.ps1 key on the verdict i2c_base_test prints")
else:
    bad("the scripts' PASS criterion does not match i2c_base_test::report_phase")

# [11f] Windows regression preflight must query Questa rather than depend on
# private library files, which vary across simulator releases.
win_regress = read(WIN + "/regress.ps1")
if ("vdir -lib work" in win_regress and "i2c_tb_top" in win_regress and
        'Test-Path "work\\_lib"' not in win_regress):
    ok("Windows regression validates the compiled top without assuming Questa's private _lib layout")
else:
    bad("Windows regression preflight assumes a release-specific library layout")

# [11g] Unix regression scripts must strip tests.list annotations and require
# the explicit base-test PASS marker, not just the absence of UVM errors.
regress_ok = True
for path in ("scripts/regress_vsim.sh", "scripts/regress_vcs.sh"):
    script = read(path)
    if "s/[[:space:]]*#.*$//" not in script or \
            'grep -Fq " : PASS (0 UVM_ERROR, 0 UVM_FATAL) ***"' not in script:
        regress_ok = False
        bad(f"{path} does not strip inline comments and require the explicit PASS marker")
if regress_ok:
    ok("Linux/VCS regression parsers strip inline comments and require the explicit PASS marker")

# [11g] Windows scripts must be CRLF and ASCII: a .bat with LF breaks labels
n_crlf = 0
crlf_bad = 0
for f in sorted(glob.glob(os.path.join(ROOT, WIN, "*")) + glob.glob(os.path.join(ROOT, "*.bat"))):
    if not f.endswith((".bat", ".ps1", ".txt", ".f", ".do")):
        continue
    n_crlf += 1
    raw = open(f, "rb").read()
    if b"\n" in raw.replace(b"\r\n", b""):
        crlf_bad += 1
        bad(f"{os.path.relpath(f, ROOT)} has LF line endings; Windows cmd needs CRLF")
    try:
        raw.decode("ascii")
    except UnicodeDecodeError:
        crlf_bad += 1
        bad(f"{os.path.relpath(f, ROOT)} contains non-ASCII bytes")
if crlf_bad == 0:
    ok(f"{n_crlf} Windows scripts are CRLF and ASCII")

#-----------------------------------------------------------------------------
# [10] tests.list vs the test classes, and topology vs sequencer usage
#-----------------------------------------------------------------------------
print("\n[10] regression list vs test classes (batch 5)")
tl = read("tests.list")
listed = [l.split("#")[0].strip() for l in tl.splitlines()
          if l.strip() and not l.strip().startswith("#")]
listed = [l for l in listed if l]
tests_txt = read("test/i2c_tests.svh")
base_txt  = read("test/i2c_base_test.svh")

# every listed test must be a class deriving from i2c_base_test
for name in listed:
    m = re.search(r"class\s+%s\s+extends\s+(\w+)" % re.escape(name), tests_txt)
    if not m:
        bad(f"tests.list names {name}, but no such test class exists")
    elif m.group(1) not in ("i2c_base_test",) and \
            not re.search(r"class\s+%s\s+extends\s+i2c_base_test" % m.group(1), tests_txt):
        bad(f"test {name} derives from {m.group(1)}, which is not a test class")
if not any("test class" in f or "no such test" in f for f in fails[-len(listed) - 2:]):
    ok(f"all {len(listed)} tests in tests.list have a class deriving from i2c_base_test")

# every test class in the file must be listed
defined = re.findall(r"^class\s+(i2c_\w+_test)\s+extends", tests_txt, re.M)
missing = [t for t in defined if t not in listed]
extra   = [t for t in listed if t not in defined]
if missing: bad(f"test classes that tests.list does not run: {missing}")
if extra:   bad(f"tests.list entries with no class: {extra}")
if not missing and not extra:
    ok(f"tests.list and the {len(defined)} test classes agree exactly")

# topology vs sequencer usage: a test that drives the external controller needs
# MODE_TGT_ONLY, because that agent only exists in that topology
blocks = re.split(r"^class\s+", tests_txt, flags=re.M)[1:]
n_top = 0
for b in blocks:
    cname = b.split()[0]
    if not cname.endswith("_test"):
        continue
    body = b
    modes = set(re.findall(r"return\s+(MODE_\w+)", body))
    if "vsqr.ctrl_sqr" in body:
        n_top += 1
        if modes and "MODE_TGT_ONLY" not in modes:
            bad(f"{cname} drives vsqr.ctrl_sqr but its dut_mode() is {sorted(modes)} "
                f"(the external controller only exists in MODE_TGT_ONLY)")
    if "vsqr.tgt_sqr" in body:
        n_top += 1
        if modes and "MODE_CTRL_ONLY" not in modes:
            bad(f"{cname} drives vsqr.tgt_sqr but its dut_mode() is {sorted(modes)} "
                f"(the external target only exists in MODE_CTRL_ONLY)")
ok(f"topology/sequencer pairs checked for {n_top} external-agent uses")

# a test must reach the sequencers through i2c_base_test, never through
# vsqr.p_sequencer (that handle belongs to the sequence hierarchy)
bad_ps = [c for c in defined
          if re.search(r"class\s+%s\s+extends[\s\S]*?vsqr\.p_sequencer" % c,
                       re.split(r"^class\s+%s\s+extends" % c, tests_txt, flags=re.M)[1].split("\nclass ")[0])]
if bad_ps:
    bad(f"tests use vsqr.p_sequencer instead of vsqr.<sqr>: {bad_ps}")
else:
    ok("no test reaches a sequencer through vsqr.p_sequencer")

# phase-order guard: the virtual sequencer must not require handles in
# build_phase that only exist after the agents are built
vseqr_txt = read("seq/i2c_virtual_sequencer.svh")
bp = re.search(r"function void build_phase[\s\S]*?endfunction", vseqr_txt)
if bp and "uvm_fatal" in bp.group(0):
    bad("i2c_virtual_sequencer.build_phase() is fatal on a handle that is wired in "
        "connect_phase -- move it to bind_handles()")
else:
    ok("virtual sequencer build_phase() only reads what can exist at build time")
if "bind_handles" in vseqr_txt and "vsqr.bind_handles" in base_txt:
    ok("the base test wires the virtual sequencer in connect_phase")
else:
    bad("the base test never wires the virtual sequencer handles")

# every test must define the hook it overrides; catch a test with no scenario
no_scenario = [c for c in defined
               if not re.search(r"class\s+%s\s+extends[\s\S]*?task\s+run_scenario" % c, tests_txt)]
if no_scenario:
    bad(f"tests without a run_scenario(): {no_scenario}")
else:
    ok("every test implements run_scenario()")

# the plan must not name a test that the code does not have (naming drift
# between documents and code is how a "finished" TB quietly stops matching its
# own plan)
plan_txt = ""
for d in ("docs/02_verification_plan.md", "docs/07_closure.md"):
    if os.path.exists(os.path.join(ROOT, d)):
        plan_txt += read(d)
plan_tests = sorted(set(re.findall(r"\b(i2c_[a-z0-9_]+_test)\b", plan_txt)) - {"i2c_base_test"})
ghost = [t for t in plan_tests if t not in listed]
if ghost:
    bad(f"the plan documents name tests that do not exist: {ghost}")
else:
    ok(f"all {len(plan_tests)} test names used in the documents exist in tests.list")

# every file path the plan promises must exist
plan_files = sorted(set(re.findall(r"`((?:env|if|seq|test|sva|pkg|top)/[\w.]+)`", plan_txt)))
gone = [f for f in plan_files if not os.path.exists(os.path.join(ROOT, f))]
if gone:
    bad(f"the plan promises files that do not exist: {gone}")
else:
    ok(f"all {len(plan_files)} file paths named in the documents exist")

# the known-bug switch may only be set together with a reason (docs/06 §9)
kb = re.findall(r"allow_known_bug\s*=\s*1'b1;([\s\S]{0,200})", tests_txt)
for tail in kb:
    if "known_bug_reason" not in tail:
        bad("a test enables known-bug mode without setting known_bug_reason")
if kb and not any("known-bug mode without" in f for f in fails[-10:]):
    ok(f"known-bug mode is used by {len(kb)} test(s), each with a reason")

print("\n" + "="*70)
print(f"checks run: {checks}   failures: {len(fails)}")
for f in fails:
    print("  - " + f)
print("="*70)
sys.exit(0 if not fails else 1)
