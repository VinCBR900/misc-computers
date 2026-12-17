#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# ============================================================================
# check_ide_deps.py -- v1.0
#
# WHAT: checks that the 8bitworkshop IDE will find every file this project needs.
#   The IDE sends a tool only the files its own dependency scan reaches from the
#   main file (src/common/toolmeta.ts, VERILOG_INCLUDE_PATTERNS, applied line by
#   line to the raw text, comments included): `include "x", $include('x'),
#   $readmemh("x" / $readmemb("x" (a quoted literal directly after the bracket).
#   A $readmemh whose file name comes from a macro is not found
#   ("no file ... for $readmem", the bug of top v0.4/v0.5).
#   This script runs the same scan and fails if a $readmem/$readmemb call in
#   real code (comments stripped) does not name its file by a literal that the
#   scan finds, or if a file the scan finds is missing from the folder.
# USAGE: python3 -I check_ide_deps.py [FOLDER]     (default: the folder above this script)
# OUTPUT: the files the IDE would send; "OK" and exit status 0, or messages and 1.
#
# HISTORY
#   v1.0 -- first version.
# ============================================================================
import os, re, sys

PATTERNS = [
    re.compile(r'^\s*(`include|[.]include)\s+"(.+?)"', re.I),
    re.compile(r"^\s*\$(include|\$dofile|\$write_image_in_table)\('(.+?)'", re.I),
    re.compile(r'\$readmem[bh]\("(.+?)"', re.I),
]

# scan(text): file names the IDE's scan finds in text (last regex group of each match)
def scan(text):
    out = []
    for pat in PATTERNS:
        for line in text.split("\n"):
            for m in pat.finditer(line):
                out.append(m.group(m.lastindex))
    return out

# strip_comments(text): text without // and /* */ comments (string literals kept)
def strip_comments(text):
    return re.sub(r'//[^\n]*|/\*.*?\*/|("(?:\\.|[^"\\])*")', lambda m: m.group(1) or " ", text, flags=re.S)

def main():
    folder = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
    main_file = "mc14500_top.v"
    seen, queue, bad = [main_file], [main_file], 0
    found_readmem = set()
    while queue:
        fn = queue.pop(0)
        text = open(os.path.join(folder, fn), encoding="latin1").read()
        for dep in scan(text):
            if dep in seen:
                continue
            if not os.path.isfile(os.path.join(folder, dep)):
                print("scan finds %r (in %s) but the folder has no such file" % (dep, fn)); bad = 1
                continue
            seen.append(dep)
            if dep.endswith(".v"):
                queue.append(dep)
        code = strip_comments(text)
        for m in re.finditer(r'\$readmem[bh]\s*\(\s*([^,)]*)', code):
            arg = m.group(1).strip()
            lit = re.fullmatch(r'"(.+)"', arg)
            if not lit or lit.group(1) not in scan(text):
                print("%s: $readmem argument %r is not a literal file name the IDE scan finds" % (fn, arg)); bad = 1
            else:
                found_readmem.add(lit.group(1))
    print("IDE sends:", " ".join(seen))
    print("OK" if not bad else "FAIL")
    return bad

sys.exit(main())
