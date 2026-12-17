#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# ============================================================================
# mk_8bw_ram.py -- v1.0
#
# WHAT: turns a BASIC program (one "<line number> <text>" per line) into the
#   RAM preload file of the 8bitworkshop project: 2048 lines of two hex digits,
#   in the order of the 6116 model's memory array (physical address =
#   {page, bitrev8(offset)}, physical data = bitrev8(byte); see tb.v +ram=),
#   for $readmemh. The image holds the program text from $0100 and the
#   program-end pointer PE at $000A/$000B (the demo build of the interpreter
#   keeps them; see ASM/interp/mk_demo.py). Everything else is 00.
# USAGE: python3 mk_8bw_ram.py <program.bas> <out.hex>
# INPUTS: the program; the image layout comes from ASM/interp/interp_test.py
#   (ram_image) so it cannot drift from the interpreter tests.
# OUTPUTS: <out.hex>. Exit status 1 if the program does not fit
#   (program store is pages 1..7, 1792 bytes, minus the end marker).
# CLOBBERS: <out.hex> only.
#
# HISTORY
#   v1.0 -- first version.
# ============================================================================
import importlib.util, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..", "..")            # MC14500 directory
spec = importlib.util.spec_from_file_location("it", os.path.join(ROOT, "ASM", "interp", "interp_test.py"))
it = importlib.util.module_from_spec(spec)
spec.loader.exec_module(it)

# bitrev8(v): v with its 8 bits in reverse order. Inputs: v 0..255. Output: int.
def bitrev8(v):
    return int("{:08b}".format(v)[::-1], 2)

# main(): reads the program, builds the logical image, writes the physical one.
def main():
    prog = []
    for raw in open(sys.argv[1]).read().split("\n"):
        if raw.strip():
            n, t = raw.split(" ", 1)
            prog.append([int(n), t])
    logical = [0] * 2048
    for line in it.ram_image(prog).split("\n"):
        m = re.match(r"@([0-9A-F]+) ([0-9A-F]{2})$", line)
        if m:
            logical[int(m.group(1), 16)] = int(m.group(2), 16)
    pe = logical[10] | (logical[11] << 8)
    if pe >= 0x800:
        sys.exit("mk_8bw_ram: program is too long for the 2 KB RAM (end at 0x%04X)" % pe)
    phys = [0] * 2048
    for i in range(2048):
        phys[(i & 0x700) | bitrev8(i & 0xFF)] = bitrev8(logical[i])
    open(sys.argv[2], "w").write("".join("%02x\n" % b for b in phys))
    print("%s: %d lines, program end at 0x%04X" % (sys.argv[2], len(prog), pe))

main()
