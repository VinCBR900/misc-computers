#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# ============================================================================
# check_show.py -- v1.0
#
# WHAT: checks the showcase preload of the 8bitworkshop top level in plain
#   Verilator: types LIST and RUN at power-up and compares the bytes the board
#   transmitted with the Python model of the interpreter (interp_test.py) for
#   the same program. The Mandelbrot part of pBASIC's showcase takes billions
#   of clocks, so the run is cut after MAXCLKS and the transmitted bytes must be
#   an exact prefix of the model's transcript that reaches at least into the
#   Mandelbrot section header (or the whole transcript for ram_features).
# USAGE (from the mc14500_8bitworkshop folder; build first with
#   SHOWCASE=1 OBJ=obj_show bash tb_8bw/build.sh):
#   python3 tb_8bw/check_show.py pbasic|features [MAXCLKS]
#   pbasic   MC14500/BASIC/optimisation/pbasic_showcase.bas (ram_pbasic.hex)
#   features MC14500/ASM/interp/showcase.bas (ram_features.hex; edit the RAM $readmemh file
#            name in mc14500_top.v and rebuild); the program ends with ASK, so a number
#            line "12" is typed as well.
#   MAXCLKS default 60000000. Prints PASS/FAIL; exit status 0 on PASS.
#
# HISTORY
#   v1.0 -- first version.
# ============================================================================
import importlib.util, os, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
MC = os.path.join(os.path.dirname(ROOT), "MC14500")
spec = importlib.util.spec_from_file_location("it", os.path.join(MC, "ASM", "interp", "interp_test.py"))
it = importlib.util.module_from_spec(spec)
spec.loader.exec_module(it)

def main():
    which = sys.argv[1]
    maxclks = sys.argv[2] if len(sys.argv) > 2 else "60000000"
    bas = {"pbasic": os.path.join(MC, "BASIC", "optimisation", "pbasic_showcase.bas"),
           "features": os.path.join(MC, "ASM", "interp", "showcase.bas")}[which]
    prog = []
    for raw in open(bas).read().split("\n"):
        if raw.strip():
            n, t = raw.split(" ", 1)
            prog.append([int(n), t])
    lines = ["LIST", "RUN"] + (["12"] if which == "features" else [])
    exp = it.model(lines, [list(p) for p in prog])
    rx = "".join(l + "\r" for l in lines).encode().hex()
    exe = os.path.join(HERE, "obj_show", "Vsim_top")
    with tempfile.TemporaryDirectory() as td:
        txf = os.path.join(td, "tx.txt")
        subprocess.run([exe, "+keys=" + rx, "+idleclks=20000000", "+keygap=20000", "+keystart=300000",
                        "+maxclks=" + maxclks, "+txhex=" + txf], cwd=ROOT, check=True)
        got = bytes(int(x, 16) for x in open(txf).read().split()).decode("latin1")
    need = exp.index("--- MANDELBROT ---") + 30 if which == "pbasic" else len(exp)
    ok = exp.startswith(got) and len(got) >= need
    print("%s: %s (%d bytes transmitted, model has %d, needed %d)" % (which, "PASS" if ok else "FAIL", len(got), len(exp), need))
    if not ok:
        for i, (a, b) in enumerate(zip(got, exp)):
            if a != b:
                print("  first difference at byte %d: got %r expected %r" % (i, a, b)); break
    return 0 if ok else 1

sys.exit(main())
