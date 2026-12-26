#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# ============================================================================
# rsetcheck.py -- v1.1
#
# WHAT: checks the assembler side of the `rset` directive (ASM/instructions.md,
#   asm14500): bad rset lines are rejected with the documented message and
#   leave no output files; a good line assembles to the same bytes every time
#   (the ordering search is deterministic), to the size the assembler reports and
#   to fewer bytes than the equivalent ldmi list. What the generated code DOES on
#   the hardware is checked by test_pgms/rset_test.asm (run by regress.sh).
# USAGE: python3 rsetcheck.py       Env: ASMEXE (default <repo>/asm14500, built from
#   ASM/asm14500.c when missing; see asmexe.py), MC14500_ROOT (default: found from
#   this file's location). Prints PASS/FAIL per check; exit status = failures.
# OUTPUT: one line per check and a total.
# CLOBBERS: nothing in the tree (works in a temporary directory with a copy of
#   macros.txt).
#
# HISTORY
#   v1.1 -- runs the native C assembler asm14500 (no mono). Old version in archive/rsetcheck_v1.0.py.
#   v1.0 -- initial version (12 error cases, determinism, size).
# ============================================================================
import os, re, shutil, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from asmexe import asm_path
ROOT = os.environ.get("MC14500_ROOT") or os.path.abspath(os.path.join(HERE, "..", ".."))
ASMEXE = asm_path(ROOT)
MACROS = os.path.join(ROOT, "ASM", "macros.txt")
RUN = [ASMEXE]

def assemble(text):
    """Assemble `text` in a fresh directory. Returns (stdout, bin bytes or None)."""
    d = tempfile.mkdtemp(prefix="rsetcheck_")
    try:
        shutil.copy(MACROS, d)
        with open(os.path.join(d, "t.asm"), "w") as f:
            f.write(text)
        r = subprocess.run(RUN + ["t.asm"], cwd=d, capture_output=True, text=True, timeout=120)
        b = os.path.join(d, "t.bin")
        return r.stdout, (open(b, "rb").read() if os.path.exists(b) else None)
    finally:
        shutil.rmtree(d, ignore_errors=True)

def prog(rset_line):
    return "IPLO equ 8\n\tsetup\n\t" + rset_line + "\n\tnop\nend\n"

fails = 0
def check(name, ok, detail=""):
    global fails
    print(("PASS " if ok else "FAIL ") + name + ("" if ok else ": " + detail))
    if not ok:
        fails += 1

ERRORS = [
    ("rset 10=1, 10=2", "given more than once"),
    ("rset 256=1", "bad address"),
    ("rset 1=256", "bad value"),
    ('rset 1="abc', "unterminated string"),
    ('rset 1=1, 2="a\\"', "unterminated string"),
    ('rset 250="abcdefgh"', "runs past address 255"),
    ('rset 1="a\\q"', "unknown escape"),
    ('rset 1="a\\x4"', "bad \\x escape"),
    ('rset 1="a"b', "text after the closing quote"),
    ('rset 1="a"b"', "unterminated string"),
    ("rset 1=", "expected <addr>=<value>"),
    ("rset", "expected <addr>=<value>"),
]
for line, msg in ERRORS:
    out, binary = assemble(prog(line))
    ok = ("Error on line" in out and msg in out and binary is None)
    check("error: %-28s -> %s" % (line, msg), ok, "output [%s] bin=%s" % (out.strip().splitlines()[-1:] , binary is not None))

line = 'rset 84="MC14500 pBASIC V1.3\\r", IPLO=84, 9=0'
o1, b1 = assemble(prog(line))
o2, b2 = assemble(prog(line))
m = re.search(r"(\d+) cells in (\d+) bytes \(ldmi would need (\d+)\)", o1)
check("deterministic: two runs give identical bytes", b1 is not None and b1 == b2)
if m:
    cells, size, ldmi = map(int, m.groups())
    check("reported size matches the code (setup + rset + nop)", b1 is not None and len(b1) == size + len(assemble("IPLO equ 8\n\tsetup\n\tnop\nend\n")[1]) ,
          "bin %s bytes, reported %d" % (len(b1) if b1 else None, size))
    check("smaller than the ldmi list", size < ldmi, "%d >= %d" % (size, ldmi))
else:
    check("assembler reports the rset size", False, o1.strip())
print("%s: %d failed" % ("FAIL" if fails else "PASS", fails))
sys.exit(fails)
