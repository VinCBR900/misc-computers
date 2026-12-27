#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# ============================================================================
# check.py -- v1.2
#
# End-to-end check of the 8bitworkshop top level in plain Verilator: types an
# interpreter test set (ASM/interp/interp_test.py SET rx) through
# keycode/keystrobe, then compares
#   1. the bytes the board transmitted with the Python model (SET expect), and
#   2. the terminal contents with a model of signetics_term fed those bytes.
#
# USAGE (from the mc14500_8bitworkshop folder):
#   python3 tb_8bw/check.py SET [IDLECLKS] [KEYGAP]
#     SET       imm, prog, arith, paren, ask (the sets without a RAM preload)
#     IDLECLKS  clocks without TX before the run ends (default 20000000)
#     KEYGAP    clocks between keys (default 20000)
#   Sets with lower-case input (imm, ask) use the UPPER=0 build in
#   tb_8bw/obj_noupper (build: VFLAGS=-GUPPER=0 OBJ=obj_noupper bash tb_8bw/build.sh);
#   the others use tb_8bw/obj_dir. Prints PASS/FAIL; exit status 0 on PASS.
#
# HISTORY
#   v1.0 -- first version.
#   v1.1 -- project folder moved to the repo root (mc14500_8bitworkshop).
#   v1.2 -- terminal model follows mc14500_top.v v0.7: a CR right after a character in
#           column 31 is dropped (deferred wrap); main() only runs when executed, so
#           check_wrap.py can import term_model. Old version in archive/check_v1.1.py.
# ============================================================================
import os, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)                       # mc14500_8bitworkshop folder
MC = os.path.join(os.path.dirname(ROOT), "MC14500")
TEST = os.path.join(MC, "ASM", "interp", "interp_test.py")

# term_model(tx): returns the 30 visible rows after the bytes in tx went into
# signetics_term (same state variables as the Verilog; the row clear that the
# hardware does over 32 clocks is done at once because the terminal only
# accepts the next byte when the clear has finished). The top level drops a CR that
# follows a character drawn in column 31 (mc14500_top.v v0.7), modelled here too.
def term_model(tx):
    dsh = [0] * 1024
    dofs, scroll = 28 * 32, 0
    def clear_row():
        nonlocal scroll
        for _ in range(32):
            dsh[scroll] = 0
            scroll = (scroll + 1) & 1023
    wrapped = False
    for b in tx:
        ti = b & 0x7f
        if ti == 13:
            if not wrapped:
                clear_row()
                dofs = ((dofs + 32) & ~31) & 1023
            wrapped = False
        elif ti >= 32:
            dsh[dofs] = ti
            wrapped = (dofs & 31) == 31
            if wrapped:
                clear_row()
            dofs = (dofs + 1) & 1023
    rows = []
    for r in range(30):
        line = "".join(chr(dsh[(r * 32 + c + scroll) & 1023]) if 32 <= dsh[(r * 32 + c + scroll) & 1023] < 127 else " "
                       for c in range(32))
        rows.append(line.rstrip())
    return rows

def main():
    sset = sys.argv[1]
    idle = sys.argv[2] if len(sys.argv) > 2 else "20000000"
    gap = sys.argv[3] if len(sys.argv) > 3 else "20000"
    rx = subprocess.check_output(["python3", TEST, sset, "rx"], text=True).strip()
    exp = subprocess.check_output(["python3", TEST, sset, "expect"], text=True).split()
    noup = bytes.fromhex(rx)
    lower = any(97 <= c <= 122 for c in noup)
    exe = os.path.join(HERE, "obj_noupper" if lower else "obj_dir", "Vsim_top")
    with tempfile.TemporaryDirectory() as td:
        kf = os.path.join(td, "keys.txt"); open(kf, "w").write(rx)
        txf = os.path.join(td, "tx.txt"); scf = os.path.join(td, "screen.txt")
        subprocess.run([exe, "+keyfile=" + kf, "+idleclks=" + idle, "+keygap=" + gap,
                        "+keystart=300000", "+txhex=" + txf, "+screen=" + scf], cwd=ROOT, check=True)
        got = open(txf).read().split()
        screen = open(scf).read().split("\n")[:30]
    ok_tx = (got == exp)
    model = term_model(bytes(int(x, 16) for x in got))
    screen = [l.rstrip() for l in screen]
    ok_scr = (screen == model)
    print("%s: TX %s (%d bytes), screen %s" % (sset, "match" if ok_tx else "MISMATCH", len(got), "match" if ok_scr else "MISMATCH"))
    if not ok_tx:
        for i, (a, b) in enumerate(zip(got, exp)):
            if a != b:
                print("  first TX difference at byte %d: got %s expected %s" % (i, a, b)); break
        else:
            print("  length: got %d expected %d" % (len(got), len(exp)))
    if not ok_scr:
        for i, (a, b) in enumerate(zip(screen, model)):
            if a != b:
                print("  row %d: hardware %r model %r" % (i, a, b)); break
    return 0 if (ok_tx and ok_scr) else 1

if __name__ == "__main__":
    sys.exit(main())
