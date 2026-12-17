#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# prof.py -- v1.0
# Usage: prof.py <listing.lst> <source.asm> <pctrace.txt> [skip_routine,...]
#   Per-routine instruction counts from a testbench +pctrace= capture
#   ("[tb] pc#N clk C addr A" lines on stderr). A routine is any label that
#   follows a "; name --" header comment in the source (plus push_ret,
#   leave_ret, start, main). Instructions in skipped routines (default
#   rxbyte, the RX polling loop) are ignored so idle time does not dilute
#   the figures.
# Example:
#   ./Vtb +rom=interp/gen/mcbasic_demo.txt +hex +idleclks=3000000 \
#         +rxhex=<hex> +ram=<ram.hex> +pctrace=3000000 2> trace.txt
#   python3 prof.py interp/gen/mcbasic_demo.lst interp/gen/mcbasic_demo.asm trace.txt
# Outputs: the 28 busiest routines with instruction counts and shares.
# Clobbers: nothing.
import re, sys, collections, bisect
lst, src, tr = sys.argv[1:4]
skip = set((sys.argv[4] if len(sys.argv) > 4 else 'rxbyte').split(','))
lab = {}
for l in open(lst):
    p = l.split()
    if len(p) >= 4 and p[0] == 'equ' and p[3].startswith('0x') and p[1] not in lab:
        lab[p[1]] = int(p[2])
routines = set(r for r in ('push_ret', 'leave_ret', 'start', 'main') if r in lab)
for l in open(src):
    m = re.match(r'^; ([a-z0-9_]+) --', l)
    if m and m.group(1) in lab:
        routines.add(m.group(1))
rl = sorted((lab[r], r) for r in routines)
addrs = [a for a, _ in rl]
cnt = collections.Counter(); n = 0
for l in open(tr):
    m = re.match(r'\[tb\] pc#\d+ clk (\d+) addr (\d+)', l)
    if not m:
        continue
    i = bisect.bisect_right(addrs, int(m.group(2))) - 1
    r = rl[i][1] if i >= 0 else '?'
    if r in skip:
        continue
    cnt[r] += 1; n += 1
print('instructions', n)
for k, v in cnt.most_common(28):
    print('%-12s %8d %5.1f%%' % (k, v, 100.0 * v / n))
