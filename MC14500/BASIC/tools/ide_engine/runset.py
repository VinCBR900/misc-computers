#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# ============================================================================
# runset.py -- v1.4
#
# WHAT: types one interpreter test set (ASM/interp/interp_test.py SET) through
#   the 8bitworkshop IDE's own simulator, headless, and compares the bytes the
#   board transmitted with the Python model (SET expect).
# USAGE: python3 runset.py WORK SET TICKS [ENV=VAL ...]
#   WORK   folder prepared by setup.sh
#   SET    imm, prog, arith, paren, ask, keys (modifier-key codes mixed in); or show-pbasic / show-features: types LIST
#          and RUN at power-up on the project as the IDE gets it (demo ROM and the
#          preloaded showcase) and checks the bytes are a prefix of the model's
#          transcript (the Mandelbrot is far too slow to finish; for show-features
#          the whole transcript must match, give about 150M ticks; the copy of
#          the project it builds uses ram_features.hex)
#   TICKS  clock cycles to run (the native model finishes imm 41.7M, ask 37.5M,
#          paren 55.2M, prog 73.6M; use a few million more)
#   ENV=VAL passed to wasmsim.cjs (SEED=n, NORAND=1, GLITCH=1 ...); KEYSYNC=1 is
#          always set. Sets with lower-case input use a copy of the top with
#          UPPER = 0 (the IDE itself would upper-case the keys).
# OUTPUTS: PASS/FAIL line; exit status 0 on PASS. Writes <WORK>/proj_up1,
#   <WORK>/proj_up0 (project copies) and their XML files.
#
# HISTORY
#   v1.0 -- first version.
#   v1.4 -- the project copy keeps only the files the IDE's own dependency scan
#           reaches from mc14500_top.v (ideDeps.cjs), as the real IDE does; the RAM
#           image is chosen by editing the literal $readmemh file name (top v0.6).
#   v1.3 -- show-features selects ram_features.hex itself (RAMFILE env also works).
#   v1.2 -- project copies are per process (parallel runs); set `keys` types a
#           program with the modifier-key codes the IDE sends (see check_keys.py).
#   v1.1 -- the test sets define NO_SHOWCASE (top v0.4 preloads a showcase
#           otherwise); show-pbasic and show-features check the preload.
# ============================================================================
import json, os, re, shutil, subprocess, sys

REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", ".."))
FOLDER = os.path.join(REPO, "mc14500_8bitworkshop")
TEST = os.path.join(REPO, "MC14500", "ASM", "interp", "interp_test.py")

# prepare(work, upper): copies the project folder (files only) to work/proj_upN,
# with parameter UPPER set, and builds its XML with the IDE's Verilator.
# returns (project dir, xml path)
def prepare(work, upper, showcase=False):
    proj = os.path.join(work, "proj_up%d%s_%d" % (upper, "_show" if showcase else "", os.getpid()))
    xml = proj + ".xml"
    shutil.rmtree(proj, ignore_errors=True)
    os.makedirs(proj)
    for f in os.listdir(FOLDER):
        p = os.path.join(FOLDER, f)
        if os.path.isfile(p) and f.endswith((".v", ".hex")):
            shutil.copy(p, proj)
    top = os.path.join(proj, "mc14500_top.v")
    s = open(top).read()
    s = re.sub(r"parameter UPPER = \d+", "parameter UPPER = %d" % upper, s)
    if not showcase:
        s = "`define NO_SHOWCASE\n" + s
    if showcase and os.environ.get("RAMFILE"):
        s = re.sub(r'(\$readmemh\(")ram_[a-z]+\.hex(", board)', r'\g<1>%s\g<2>' % os.environ["RAMFILE"], s)
    open(top, "w").write(s)
    # keep only what the IDE would send to its tools
    r = subprocess.run(["node", os.path.join(work, "bundle", "ideDeps.cjs"), proj, "mc14500_top.v"],
                       capture_output=True, text=True, check=True)
    keep = set(json.loads(r.stdout))
    for f in os.listdir(proj):
        if f not in keep:
            os.remove(os.path.join(proj, f))
    if os.environ.get("LISTDEPS"):
        print("IDE files:", sorted(keep))
    r = subprocess.run(["node", os.path.join(work, "bundle", "vxml.js"), os.path.join(work, "ide", "src"),
                        proj, "mc14500_top.v", xml], capture_output=True, text=True, check=True)
    if "xml=true" not in r.stdout:
        sys.exit("Verilator (IDE) failed: " + r.stdout)
    return proj, xml

# show(work, which, ticks, extra): LIST + RUN at power-up on the preloaded showcase
# ("pbasic" or "features"); TX must be a prefix of the model transcript that
# reaches into the Mandelbrot header (pbasic) or all of it (features).
def show(work, which, ticks, extra):
    import importlib.util
    spec = importlib.util.spec_from_file_location("it", TEST)
    it = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(it)
    bas = {"pbasic": os.path.join(REPO, "MC14500", "BASIC", "optimisation", "pbasic_showcase.bas"),
           "features": os.path.join(REPO, "MC14500", "ASM", "interp", "showcase.bas")}[which]
    prog = []
    for raw in open(bas).read().split("\n"):
        if raw.strip():
            n, t = raw.split(" ", 1)
            prog.append([int(n), t])
    lines = ["LIST", "RUN"] + (["12"] if which == "features" else [])
    exp = it.model(lines, [list(p) for p in prog])
    rx = "".join(l + "\r" for l in lines).encode().hex()
    if which == "features":
        os.environ["RAMFILE"] = "ram_features.hex"
    proj, xml = prepare(work, 1, showcase=True)
    env = dict(os.environ, LOGTX="1", KEYSYNC="1", **extra)
    out = subprocess.run(["node", os.path.join(work, "bundle", "wasmsim.cjs"), xml, proj, ticks, rx, "20000", "/dev/null"],
                         env=env, capture_output=True, text=True).stdout
    got = bytes(int(x, 16) for x in re.findall(r"TX byte ([0-9a-f]+)", out)).decode("latin1")
    need = exp.index("--- MANDELBROT ---") + 30 if which == "pbasic" else len(exp)
    ok = exp.startswith(got) and len(got) >= need
    print("show-%s: %s (%d bytes transmitted, model has %d, needed %d)" % (which, "PASS" if ok else "FAIL", len(got), len(exp), need))
    if not ok:
        for i, (a, b) in enumerate(zip(got, exp)):
            if a != b:
                print("  first difference at byte %d: got %r expected %r" % (i, a, b)); break
        print("  last bytes: %r" % got[-80:])
    return 0 if ok else 1

# keys_case(): (rx hex, expected TX bytes as hex strings) for typing a program with the
# IDE's modifier-key codes mixed in: 0x10 (Shift) before each shifted character and
# 0x14/0x11/0x12 (Caps Lock, Ctrl, Alt) at the start of each line.
def keys_case():
    import importlib.util
    spec = importlib.util.spec_from_file_location("it", TEST)
    it = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(it)
    shifted = set('"*+<>()?:_!@#$%&|~^{}ABCDEFGHIJKLMNOPQRSTUVWXYZ')
    lines = ["10 A=5", "20 PRINT A", "30 A=A*2", "40 IF A<100 GOTO 20", "RUN", 'PRINT "HELLO"', 'PRINT "A*2=";3*7']
    rx = bytearray()
    for l in lines:
        rx += bytes([0x14, 0x11, 0x12])
        for c in l:
            if c in shifted:
                rx.append(0x10)
            rx.append(ord(c))
        rx.append(13)
    exp = it.model(lines, [])
    return rx.hex(), ["%02x" % ord(c) for c in exp]

def main():
    work, sset, ticks = os.path.abspath(sys.argv[1]), sys.argv[2], sys.argv[3]
    extra = dict(a.split("=", 1) for a in sys.argv[4:])
    if sset.startswith("show-"):
        return show(work, sset[5:], ticks, extra)
    if sset == "keys":
        rx, exp = keys_case()
    else:
        rx = subprocess.check_output(["python3", "-I", TEST, sset, "rx"], text=True).strip()
        exp = subprocess.check_output(["python3", "-I", TEST, sset, "expect"], text=True).split()
    lower = any(97 <= c <= 122 for c in bytes.fromhex(rx))
    proj, xml = prepare(work, 0 if lower else 1)
    env = dict(os.environ, LOGTX="1", KEYSYNC="1", **extra)
    if lower:
        env["NOUPPER"] = "1"
    out = subprocess.run(["node", os.path.join(work, "bundle", "wasmsim.cjs"), xml, proj, ticks, rx, "20000", "/dev/null"],
                         env=env, capture_output=True, text=True).stdout
    got = ["%02x" % int(x, 16) for x in re.findall(r"TX byte ([0-9a-f]+)", out)]
    last = [l for l in out.splitlines() if l.startswith("ticks=") or l.startswith("GLITCHES")]
    ok = got == exp
    print("%s [UPPER=%d %s]: %s (%d/%d bytes) %s" % (sset, 0 if lower else 1, " ".join(sys.argv[4:]), "PASS" if ok else "FAIL",
                                                       len(got), len(exp), " | ".join(last)))
    if not ok:
        for i, (a, b) in enumerate(zip(got, exp)):
            if a != b:
                print("  first difference at byte %d: got %s expected %s" % (i, a, b)); break
    return 0 if ok else 1

sys.exit(main())
