#!/usr/bin/env python3
# ============================================================================
# runset.py -- v1.0
#
# WHAT: types one interpreter test set (ASM/interp/interp_test.py SET) through
#   the 8bitworkshop IDE's own simulator, headless, and compares the bytes the
#   board transmitted with the Python model (SET expect).
# USAGE: python3 runset.py WORK SET TICKS [ENV=VAL ...]
#   WORK   folder prepared by setup.sh
#   SET    imm, prog, arith, paren, ask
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
# ============================================================================
import os, re, shutil, subprocess, sys

REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", ".."))
FOLDER = os.path.join(REPO, "mc14500_8bitworkshop")
TEST = os.path.join(REPO, "MC14500", "ASM", "interp", "interp_test.py")

# prepare(work, upper): copies the project folder (files only) to work/proj_upN,
# with parameter UPPER set, and builds its XML with the IDE's Verilator.
# returns (project dir, xml path)
def prepare(work, upper):
    proj = os.path.join(work, "proj_up%d" % upper)
    xml = os.path.join(work, "proj_up%d.xml" % upper)
    shutil.rmtree(proj, ignore_errors=True)
    os.makedirs(proj)
    for f in os.listdir(FOLDER):
        p = os.path.join(FOLDER, f)
        if os.path.isfile(p) and f.endswith((".v", ".hex")):
            shutil.copy(p, proj)
    top = os.path.join(proj, "mc14500_top.v")
    s = open(top).read()
    s = re.sub(r"parameter UPPER = \d+", "parameter UPPER = %d" % upper, s)
    open(top, "w").write(s)
    r = subprocess.run(["node", os.path.join(work, "bundle", "vxml.js"), os.path.join(work, "ide", "src"),
                        proj, "mc14500_top.v", xml], capture_output=True, text=True, check=True)
    if "xml=true" not in r.stdout:
        sys.exit("Verilator (IDE) failed: " + r.stdout)
    return proj, xml

def main():
    work, sset, ticks = os.path.abspath(sys.argv[1]), sys.argv[2], sys.argv[3]
    extra = dict(a.split("=", 1) for a in sys.argv[4:])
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
