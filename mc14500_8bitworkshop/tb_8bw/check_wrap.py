#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# ============================================================================
# check_wrap.py -- v1.0
#
# WHAT: checks the deferred wrap of mc14500_top.v v0.7 in plain Verilator. Types
#   PRINT "<32 X>" and PRINT "END"; the interpreter answers the first with a
#   32-character line and CR LF, which fills the 32-column terminal exactly. The
#   terminal wraps after column 31, so without the filter the CR started a second
#   row and left a blank row (the Mandelbrot rows of pbasic_showcase.bas, BASIC
#   line 830). Checks that (1) the transmitted bytes are the expected ones, (2) the
#   screen shows the X row directly above the next prompt, and (3) the screen equals
#   the terminal model of check.py.
# USAGE (from the mc14500_8bitworkshop folder; build first with bash tb_8bw/build.sh):
#   python3 tb_8bw/check_wrap.py
#   Prints PASS/FAIL; exit status 0 on PASS.
#
# HISTORY
#   v1.0 -- first version.
# ============================================================================
import importlib.util, os, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
spec = importlib.util.spec_from_file_location("chk", os.path.join(HERE, "check.py"))
chk = importlib.util.module_from_spec(spec)
spec.loader.exec_module(chk)

# main(): runs the typed lines, compares bytes and screen. Output: PASS/FAIL line; returns exit status.
def main():
    keys = 'PRINT "' + "X" * 32 + '"\rPRINT "END"\r'
    exe = os.path.join(HERE, "obj_dir", "Vsim_top")
    with tempfile.TemporaryDirectory() as td:
        kf, txf, scf = (os.path.join(td, n) for n in ("keys.txt", "tx.txt", "screen.txt"))
        open(kf, "w").write(keys.encode().hex())
        subprocess.run([exe, "+keyfile=" + kf, "+idleclks=3000000", "+keygap=20000",
                        "+keystart=300000", "+txhex=" + txf, "+screen=" + scf],
                       cwd=ROOT, check=True, stdout=subprocess.DEVNULL)
        tx = bytes.fromhex(open(txf).read())
        screen = [r.rstrip() for r in open(scf).read().split("\n")][:30]
    ok = True
    want = b'\r\n> PRINT "' + b"X" * 32 + b'"\r\n' + b"X" * 32 + b'\r\n> PRINT "END"\r\nEND\r\n> '
    if not tx.endswith(want):
        print("FAIL: transmitted bytes differ:", tx[-120:]); ok = False
    rows = [i for i, r in enumerate(screen) if r == "X" * 32]
    if len(rows) != 1 or not screen[rows[0] + 1].startswith('> PRINT "END"'):
        print("FAIL: the X row is not directly above the next prompt"); ok = False
    if screen != chk.term_model(tx):
        print("FAIL: screen differs from the terminal model"); ok = False
    print("PASS" if ok else "FAIL")
    return 0 if ok else 1

sys.exit(main())
