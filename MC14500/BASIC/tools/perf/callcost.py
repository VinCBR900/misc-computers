#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# callcost.py -- v1.0
# Usage: callcost.py <listing.lst> <source.asm> <pctrace.txt> [skip_routine,...]
#   How much of a run is call/return plumbing. Reads a testbench +pctrace=
#   capture (see prof.py for how to take one) and, per routine, counts the
#   entries (executions of its first instruction) and the instructions
#   executed in its address range. A routine whose body contains `enter` is
#   "stack" (non-leaf, saved on the software stack); every other routine is
#   "plain" (a leaf, or a non-leaf with a private return slot via `calls`).
#   Modelled overhead per entry, in instructions (the macro sizes in
#   instructions.md v1.6): plain = call + return = 51 + 52; stack = call +
#   enter + push_ret + leave + leave_ret(+return) = 51 + 51 + 220 + 17 + 220.
#   (push_ret / leave_ret were measured at 220 each at mcbasic v1.1; re-measure
#   if they change.) Routines are the labels that follow a "; name --" header,
#   plus push_ret, leave_ret, start, main. Skipped routines (default getline:
#   the RX polling loop) are ignored so idle time does not dilute the figures.
# Outputs: total instructions, instructions in push_ret + leave_ret, the
#   modelled overhead and its share, then the 16 routines with most instructions.
# Clobbers: nothing.
#
# History:
#   v1.0 -- initial version.
import re, sys, collections, bisect

CALL, RET, ENTER, LEAVE, PUSH, LRET = 51, 52, 51, 17, 220, 220

def read_labels(lst):
    """Return {label: address} from an assembler listing (lines 'equ NAME ADDR 0x..')."""
    lab = {}
    for l in open(lst):
        p = l.split()
        if len(p) >= 4 and p[0] == 'equ' and p[3].startswith('0x') and p[1] not in lab:
            lab[p[1]] = int(p[2])
    return lab

def read_routines(src, lab):
    """Return {routine: has_enter} for the routines of the source (see header)."""
    routines, cur, pend = {}, None, None
    for l in open(src).read().split('\n'):
        m = re.match(r'^; ([a-z0-9_]+) --', l)
        if m:
            pend = m.group(1)
        m2 = re.match(r'^([a-z0-9_]+):', l)
        if m2 and m2.group(1) in lab and (m2.group(1) in ('push_ret', 'leave_ret', 'start', 'main') or m2.group(1) == pend):
            cur = m2.group(1)
            routines[cur] = False
        elif cur and l.strip() == 'enter':
            routines[cur] = True
    return routines

def main():
    lst, src, tr = sys.argv[1:4]
    skip = set((sys.argv[4] if len(sys.argv) > 4 else 'getline').split(','))
    lab = read_labels(lst)
    routines = read_routines(src, lab)
    rl = sorted((lab[r], r) for r in routines if r in lab)
    addrs = [a for a, _ in rl]
    cnt, ent, n = collections.Counter(), collections.Counter(), 0
    for l in open(tr):
        m = re.match(r'\[tb\] pc#\d+ clk \d+ addr (\d+)', l)
        if not m:
            continue
        a = int(m.group(1))
        i = bisect.bisect_right(addrs, a) - 1
        if i < 0 or rl[i][1] in skip:
            continue
        r = rl[i][1]
        cnt[r] += 1
        n += 1
        if a == rl[i][0]:
            ent[r] += 1
    ov_stack = CALL + ENTER + PUSH + LEAVE + LRET
    ov_plain = CALL + RET
    total = sum(ent[r] * (ov_stack if routines[r] else ov_plain)
                for r in cnt if r not in ('push_ret', 'leave_ret', 'start', 'main'))
    pl = cnt['push_ret'] + cnt['leave_ret']
    print('instructions %d' % n)
    print('push_ret + leave_ret executed: %d (%.1f%%)' % (pl, 100.0 * pl / n))
    print('modelled call/enter/leave/return overhead: %d (%.1f%%)' % (total, 100.0 * total / n))
    print('%-10s %7s %9s %8s %s' % ('routine', 'entries', 'instr', 'per-ent', 'kind'))
    for r, c in cnt.most_common(16):
        print('%-10s %7d %9d %8.0f %s' % (r, ent[r], c, c / max(ent[r], 1), 'stack' if routines[r] else 'plain'))

main()
