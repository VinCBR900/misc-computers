#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# ============================================================================
# check_keys.py -- v1.0
#
# WHAT: checks that the keyboard shim ignores the control codes the 8bitworkshop
#   IDE sends for modifier keys. The IDE passes a key event for the Shift key
#   itself (code 16) before every shifted character, Caps Lock (20), Ctrl (17),
#   Alt (18) and so on, as keycodes below 32. The test types programs with such
#   codes mixed in (0x10 before every shifted character, extra 0x14/0x11/0x12) and
#   compares the bytes the board transmits with the Python model of the
#   interpreter fed the clean text.
# USAGE (from the mc14500_8bitworkshop folder; build first with
#   bash tb_8bw/build.sh):   python3 tb_8bw/check_keys.py
#   Prints PASS/FAIL per case; exit status 0 if all pass.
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

SHIFTED = set('"*+<>()?:_!@#$%&|~^{}ABCDEFGHIJKLMNOPQRSTUVWXYZ')

# dirty(line): the keycodes the IDE would send for typing `line` on a US keyboard:
# 0x10 (Shift) before each shifted character, plus Caps Lock/Ctrl/Alt codes at the start.
def dirty(line):
    out = bytearray([0x14, 0x11, 0x12])
    for c in line:
        if c in SHIFTED:
            out.append(0x10)
        out.append(ord(c))
    out.append(13)
    return bytes(out)

CASES = [
    ("star", ["10 A=5", "20 PRINT A", "30 A=A*2", "40 IF A<100 GOTO 20", "RUN"]),
    ("quote", ['PRINT "HELLO"', 'PRINT "A*2=";3*7']),
]

def main():
    exe = os.path.join(HERE, "obj_dir", "Vsim_top")
    bad = 0
    for name, lines in CASES:
        exp = it.model(lines, [])
        rx = b"".join(dirty(l) for l in lines).hex()
        with tempfile.TemporaryDirectory() as td:
            txf = os.path.join(td, "tx.txt")
            subprocess.run([exe, "+keys=" + rx, "+idleclks=4000000", "+keygap=20000", "+keystart=300000",
                            "+txhex=" + txf], cwd=ROOT, check=True, capture_output=True)
            got = bytes(int(x, 16) for x in open(txf).read().split()).decode("latin1")
        ok = got == exp
        print("%s: %s" % (name, "PASS" if ok else "FAIL"))
        if not ok:
            bad = 1
            print("  got      %r" % got[-120:])
            print("  expected %r" % exp[-120:])
    return bad

sys.exit(main())
