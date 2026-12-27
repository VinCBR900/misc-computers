#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# skipscan.py -- v1.0
# Usage: python3 skipscan.py <rom.bin> [more.bin ...]
#   Lists every instruction that follows an `skz` or an `rtn` in a ROM image and addresses
#   I/O ports 1 to 4 (MAR, DOB, DIA, DIB). A skipped instruction still latches its I/O address
#   on the board, and the models and a real MC14500B may disagree about what that does (see
#   VerilogImpl/computer/ARCHITECTURE.md, C5). A ROM with no such site does not depend on the
#   answer. Each byte is (port << 4) | opcode; skz is opcode E, rtn is D.
# Output: per file, one line per mnemonic with the site count and the number of risky sites,
#   then the risky sites (address, mnemonic, port). Exit status 1 when any risky site exists.
# Clobbers: nothing.
#
# History:
#   v1.0 -- initial version. mcbasic v1.7 (19,668 B): 116 skz, 99 rtn, no risky site.
import sys

NAMES = "nopo ld ldc and andc or orc xnor sto stoc ien oen jmp rtn skz nopf".split()


def scan(path):
    """What: find skz/rtn sites and the instruction after each. Inputs: ROM file path.
    Outputs: list of (mnemonic, sites, risky list). Clobbers: nothing."""
    d = open(path, "rb").read()
    out = []
    for tag, op in (("skz", 0xE), ("rtn", 0xD)):
        sites = 0
        risky = []
        for i in range(len(d) - 1):
            if d[i] & 15 == op:
                sites += 1
                nxt = d[i + 1]
                if 1 <= (nxt >> 4) <= 4:
                    risky.append((i + 1, NAMES[nxt & 15], nxt >> 4))
        out.append((tag, sites, risky))
    return out


def main(argv):
    """What: scan each file named on the command line. Inputs: argv. Outputs: report on stdout.
    Clobbers: nothing."""
    if len(argv) < 2:
        print(__doc__.split("History:")[0])
        return 2
    bad = 0
    for path in argv[1:]:
        print(path)
        for tag, sites, risky in scan(path):
            print("  %s: %d sites, %d skip an instruction on ports 1-4" % (tag, sites, len(risky)))
            for a, m, p in risky:
                print("    %05x %s port %d" % (a, m, p))
            bad += len(risky)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
