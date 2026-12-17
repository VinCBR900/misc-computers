#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# progrun.py -- v1.0
# Usage: progrun.py <program.bas> <outprefix> [typed line ...]   (default line: RUN)
#   Builds <prefix>.ram (+ram= image with the program preloaded, for the demo
#   build), <prefix>.rx (+rxhex= typed lines) and <prefix>.exp / .txt (the
#   transcript the Python model expects), using ASM/interp/interp_test.py.
#   <program.bas> has one "<number> <text>" line per line.
# Example (clock count of a program, demo build):
#   python3 progrun.py loop.bas loop RUN
#   ./Vtb +rom=interp/gen/mcbasic_demo.txt +hex +idleclks=20000000 \
#         +maxclks=1500000000 +rxhex=$(cat loop.rx) +ram=loop.ram
#   The testbench prints "finish: idle for N clks (at clk X)"; activity = X - N.
# Outputs: the four files. Clobbers: those files.
import sys, os, importlib.util
here = os.path.dirname(os.path.abspath(__file__))
root = os.environ.get('MC14500_ROOT', os.path.join(here, '..', '..'))
spec = importlib.util.spec_from_file_location('it', os.path.join(root, 'ASM', 'interp', 'interp_test.py'))
it = importlib.util.module_from_spec(spec); spec.loader.exec_module(it)
bas, pre = sys.argv[1], sys.argv[2]
lines = sys.argv[3:] or ['RUN']
prog = []
for raw in open(bas).read().split('\n'):
    if raw.strip():
        n, t = raw.split(' ', 1); prog.append([int(n), t])
open(pre + '.ram', 'w').write(it.ram_image(prog))
open(pre + '.rx', 'w').write(''.join('%02x' % ord(c) for c in ''.join(l + '\r' for l in lines)))
open(pre + '.exp', 'w').write(' '.join('%02x' % ord(c) for c in it.model(lines, prog)))
open(pre + '.txt', 'w').write(it.model(lines, prog))
