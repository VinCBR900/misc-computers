#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# ============================================================================
# copyright.py -- v1.2
#
# WHAT: puts the right copyright notice at the top of every text source file of
#   the MC14500 work (the directories MC14500/ and mc14500_8bitworkshop/ ONLY:
#   the repository also holds other projects by Tholin that we did not touch, and
#   the root README.md, LICENSE and .gitignore are not covered), in the file's own
#   comment syntax, and checks that it is there. Origin decides the notice (the repository is MIT licensed, LICENSE
#   names Tholin / 89Mods):
#     tholin   file created by 89Mods/Tholin and not changed by us
#              "Copyright (c) 2023 Tholin (89Mods), licensed under the MIT License, see LICENSE"
#     both     file created by 89Mods/Tholin and modified by us (the Tholin line
#              plus "Modifications Copyright (c) 2026 Vincent Crabtree, ...")
#     vincent  file written by us (the wording already used in pBASIC65c02.asm)
#     cc0      Mango One file (Steven E. Hugg / 8bitworkshop, CC0), copied unchanged:
#              an attribution line, not a Vincent Crabtree copyright
#   Every tracked file not listed in THOLIN or BOTH below counts as "vincent".
#   Not touched: KiCad files, data files (.hex .bas .txt .patch), LICENSE,
#   .gitignore, ASM/macros.txt (the assembler reads every line of it that does
#   not start with a tab as a macro name, so it cannot carry a comment), and the
#   board copies in mc14500_8bitworkshop (sync.sh copies them from MC14500/).
#   Archived old versions follow their live file (see BOTH / THOLIN).
# USAGE: python3 copyright.py            add missing notices (idempotent)
#        python3 copyright.py --check    list files that lack their notice; exit 1 if any
#   Run from anywhere; the repository root is found from this file's location
#   (MC14500/BASIC/tools). After applying, run mc14500_8bitworkshop/sync.sh.
# OUTPUT: one line per changed (or, with --check, missing) file and a summary.
#
# HISTORY
#   v1.2 -- MC14500/ASM/Program.cs is now a file modified by us (rset directive,
#           assembler v1.1): moved from THOLIN to BOTH (its archived v1.0 is archive/Program_v1.0.cs.txt, a data file).
#           .c files get the // style (sim14500.c) and .expect files are data;
#           speed_report.md, size_report.md and the generated macro_size_test.asm
#           got their notices. Old version in archive/copyright_v1.1.py.
#   v1.1 -- only MC14500/ and mc14500_8bitworkshop/ (the root README.md is no longer
#           covered); Mango One files get an attribution line. Old version in
#           archive/copyright_v1.0.py.
#   v1.0 -- first version.
# ============================================================================
import os, re, subprocess, sys

REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", ".."))

L_THOLIN = "Copyright (c) 2023 Tholin (89Mods), licensed under the MIT License, see LICENSE"
L_MODS = "Modifications Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE"
L_VINCENT = "Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE"
L_CC0 = "Mango One (https://github.com/8bitworkshop/mango_one) by Steven E. Hugg / 8bitworkshop, CC0 1.0 Universal (public domain dedication), unchanged apart from this line"
CORE_THOLIN = "Copyright (c) 2023 Tholin"
CORE_VINCENT = "Copyright (c) 2026 Vincent Crabtree"
CORE_CC0 = "Mango One"
ROOTS = ("MC14500/", "mc14500_8bitworkshop/")

# files created by 89Mods/Tholin, unchanged (the upstream commit 88930ac holds them)
THOLIN = """
MC14500/ASM/ASM.csproj
MC14500/ASM/test_pgms/13_hellorlds.asm
MC14500/ASM/test_pgms/13_hellorlds_advanced.asm
MC14500/ASM/test_pgms/counter.asm
MC14500/ASM/test_pgms/hellorld.asm
MC14500/ASM/test_pgms/hellorld_and_counter.asm
MC14500/ASM/test_pgms/mandelbrot.asm
MC14500/ASM/test_pgms/mul.asm
MC14500/VerilogImpl/computer/HC00.v
MC14500/VerilogImpl/computer/HC04.v
MC14500/VerilogImpl/computer/HC08.v
MC14500/VerilogImpl/computer/HC138.v
MC14500/VerilogImpl/computer/HC163.v
MC14500/VerilogImpl/computer/HC164.v
MC14500/VerilogImpl/computer/HC165.v
MC14500/VerilogImpl/computer/HC175.v
MC14500/VerilogImpl/computer/HC244.v
MC14500/VerilogImpl/computer/HC259.v
MC14500/VerilogImpl/computer/HC32.v
MC14500/VerilogImpl/computer/HC4051.v
MC14500/VerilogImpl/computer/HC74.v
MC14500/VerilogImpl/computer/HY6116A.v
MC14500/VerilogImpl/computer/build.sh
MC14500/VerilogImpl/computer/archive/bench_v1.0.cpp
MC14500/VerilogImpl/computer/archive/tb_v1.0.v
MC14500/VerilogImpl/mc14500/MC14500.v
MC14500/VerilogImpl/mc14500/Makefile
MC14500/VerilogImpl/mc14500/tb.v
MC14500/VerilogImpl/mc14500/test.py
""".split()

# files created by 89Mods/Tholin and modified by us (and their archived versions)
BOTH = """
MC14500/ASM/Program.cs
MC14500/ASM/instructions.md
MC14500/ASM/archive/instructions_pre_pagr.md
MC14500/ASM/archive/instructions_pre_rr.md
MC14500/ASM/archive/instructions_pre_stack.md
MC14500/VerilogImpl/computer/bench.cpp
MC14500/VerilogImpl/computer/computer.v
MC14500/VerilogImpl/computer/tb.v
MC14500/VerilogImpl/computer/archive/computer_v1.1.v
MC14500/VerilogImpl/computer/archive/tb_v1.1.v
MC14500/VerilogImpl/computer/archive/tb_v1.2.v
MC14500/VerilogImpl/computer/archive/tb_v1.3.v
""".split()

# Mango One files (CC0) in the 8bitworkshop folder
CC0 = """
mc14500_8bitworkshop/font_cp437_8x8.v
mc14500_8bitworkshop/hvsync_generator.v
mc14500_8bitworkshop/signetics_term.v
""".split()

# never touched (see the header)
SKIP_EXT = (".hex", ".bas", ".txt", ".expect", ".patch", ".kicad_sch", ".kicad_pcb", ".pdf", ".exe")
SKIP_FILES = set("""
LICENSE
.gitignore
MC14500/ASM/macros.txt
""".split())
# copies made by mc14500_8bitworkshop/sync.sh from the files in MC14500/
COPIES = set("""
HC00.v HC04.v HC08.v HC138.v HC163.v HC164.v HC165.v HC175.v HC244.v HC259.v HC32.v
HC4051.v HC74.v HY6116A.v MC14500.v computer.v
""".split())

# origin(path): "tholin", "both", "vincent", "cc0" or None (not handled), path relative to the repository root
# Inputs: path.  Outputs: the origin string.  Clobbers: none.
def origin(path):
    if not path.startswith(ROOTS):
        return None
    if path in SKIP_FILES or os.path.basename(path) == "LICENSE" or path.startswith("MC14500/KiCad/") or path.endswith(SKIP_EXT):
        return None
    if path.startswith("mc14500_8bitworkshop/") and os.path.basename(path) in COPIES and "/" not in path[len("mc14500_8bitworkshop/"):]:
        return None
    if path in CC0:
        return "cc0"
    if path in THOLIN:
        return "tholin"
    if path in BOTH:
        return "both"
    return "vincent"

# style(path): comment syntax of the file: "//", "#", ";", "xml" (<!-- -->) or None (unknown, not handled)
# Inputs: path.  Outputs: the style.  Clobbers: none.
def style(path):
    name = os.path.basename(path)
    ext = os.path.splitext(name)[1]
    if ext in (".v", ".c", ".cpp", ".cs", ".ts", ".js"):
        return "//"
    if ext in (".py", ".sh") or name == "Makefile":
        return "#"
    if ext == ".asm":
        return ";"
    if ext in (".md", ".csproj"):
        return "xml"
    return None

# notice_lines(org): the notice text lines for an origin.  Inputs: org.  Outputs: list of str.  Clobbers: none.
def notice_lines(org):
    return {"tholin": [L_THOLIN], "both": [L_THOLIN, L_MODS], "vincent": [L_VINCENT], "cc0": [L_CC0]}[org]

# missing(text, org): the notice lines whose copyright holder is not named in the first 40 lines.
# Inputs: file text, origin.  Outputs: list of str (empty if complete).  Clobbers: none.
def missing(text, org):
    head = "\n".join(text.split("\n")[:40])
    out = []
    for line in notice_lines(org):
        core = CORE_THOLIN if CORE_THOLIN in line else CORE_CC0 if CORE_CC0 in line else CORE_VINCENT
        if core not in head:
            out.append(line)
    return out

# insert(text, lines, sty): text with the notice inserted at the top (after a shebang or XML
# declaration, which must stay on the first line).
# Inputs: file text, notice lines, comment style.  Outputs: new text.  Clobbers: none.
def insert(text, lines, sty):
    parts = text.split("\n")
    at = 0
    if parts and (parts[0].startswith("#!") or parts[0].startswith("<?xml")):
        at = 1
    if sty == "xml":
        block = ["<!--"] + ["  " + l for l in lines] + ["-->", ""]
    else:
        block = [sty + " " + l for l in lines]
    return "\n".join(parts[:at] + block + parts[at:])

# tracked_files(): the files git tracks under the paths this script covers.
# Inputs: none.  Outputs: sorted list of repository-relative paths.  Clobbers: none.
def tracked_files():
    out = subprocess.run(["git", "-C", REPO, "ls-files", "MC14500", "mc14500_8bitworkshop"],
                         capture_output=True, text=True, check=True).stdout.split("\n")
    return sorted(p for p in out if p)

# main(): applies or checks.  Inputs: argv (--check).  Outputs: exit status.
# Clobbers: the tracked text files listed above (top comment only).
def main():
    check = "--check" in sys.argv[1:]
    changed = 0
    unknown = []
    for path in tracked_files():
        org = origin(path)
        if org is None:
            continue
        sty = style(path)
        if sty is None:
            unknown.append(path)
            continue
        full = os.path.join(REPO, path)
        with open(full, encoding="utf-8", newline="") as f:
            text = f.read()
        miss = missing(text, org)
        if not miss:
            continue
        changed += 1
        print(("missing: " if check else "notice:  ") + org.ljust(8) + path)
        if not check:
            with open(full, "w", encoding="utf-8", newline="") as f:
                f.write(insert(text, miss, sty))
    for p in unknown:
        print("no comment style for %s (add it to style() or SKIP_*)" % p)
    print("%s %d file(s)" % ("lacking a notice:" if check else "updated:", changed))
    return 1 if (check and changed) or unknown else 0

sys.exit(main())
