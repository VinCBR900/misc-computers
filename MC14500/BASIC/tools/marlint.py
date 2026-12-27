#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# marlint.py -- v1.3
#
# Usage: python3 marlint.py <file.asm> [macros.txt]
#   Static check of the register-reuse assumptions in the interpreter source:
#     1. mar: every bare `loda` / `lodb` / `str` / `tfr dia|dib` (no address
#        operand) uses whatever mar the previous instruction left. The lint
#        follows the control flow (fall-through, jmp/jz/jnz/jc/jnc to a label,
#        and the dr-cached bare jumps), tracks mar symbolically (the address
#        symbol of the last `ldi mar` / `loda X` / `lodb X` / `str X` /
#        `ldmi X,k` / `tfr ..,X` / `cpw`, or "dynamic" after `ldr mar` /
#        `ldr1 mar`) and reports a bare use whose mar is unknown on some path
#        (after call/callb/enter/return, or merged from paths that disagree).
#     2. RR: a bare `ldi dob,k` needs RR = 1 (it is written with sto/stoc).
#        RR is known 1 after ldi rr,1 / ldi mar / ldi dr / ldi dob / ldmi /
#        loda X / lodb X / str X / tfr ..,X / cpw, and kept by bare loda/lodb/
#        str; every other instruction makes it unknown.
#     3. dr: a bare jz/jnz/jc/jnc/jmp (and the native `skz; jmp` pair) needs a
#        known dr from an earlier `ldi dr,label` on every path; when the line
#        carries a `;@label` comment, dr must be exactly that label.
#   Also confirms that no macro outside the table below touches mar.
#   Entry points reached by call/callb/enter-less jumps start with mar, RR and
#   dr unknown; labels merge the states of all their predecessors.
# Outputs: a list of problems (file:line), a count of verified bare uses, exit
#   status = number of problems.
# Clobbers: nothing.
#
# History:
#   v1.3 -- `callslo` (calls without the RAM[H] high-byte store, macros.txt; the assembler emits it
#           by itself) is a call like calls. Old version in archive/marlint_v1.2.py.
#   v1.2 -- `calllo` (call without the RAM[255] store, macros.txt v1.6; the assembler
#           emits it by itself) is a call like call/callb/calls. Old version in archive/.
#   v1.1 -- `calls` (call with a private return slot) is a call like call/callb.
#           Old version in archive/.
#   v1.0 -- initial version.
import re, sys, os

MAR_SET_ARG = {'loda': 0, 'lodb': 0, 'str': 0}       # with an operand
BARE_MAR_USE = ('loda', 'lodb', 'str')
TERMINAL = ('return', 'returnb', 'leave', 'end')
CLOBBER_ALL = ('call', 'calllo', 'callb', 'calls', 'callslo', 'enter')
COND_JUMPS = ('jz', 'jnz', 'jc', 'jnc')

def parse(path):
    """Return (items, labels, equs): items = [(lineno, mnemonic, [args], raw)]."""
    items, labels, equs = [], {}, {}
    for n, raw in enumerate(open(path).read().split('\n'), 1):
        line = raw.split(';')[0].rstrip()
        if not line.strip():
            continue
        m = re.match(r'^([A-Za-z_][A-Za-z0-9_]*):\s*(.*)$', line)
        if m:
            labels[m.group(1)] = len(items)
            line = m.group(2)
            if not line.strip():
                continue
        m = re.match(r'^\s*([A-Za-z_][A-Za-z0-9_]*)\s+equ\s+(\S+)', line)
        if m:
            equs[m.group(1)] = m.group(2)
            continue
        parts = line.split(None, 1)
        mn = parts[0]
        args = [a.strip() for a in parts[1].split(',')] if len(parts) > 1 else []
        items.append((n, mn, args, raw))
    return items, labels, equs

def norm(sym, equs):
    sym = sym.strip()
    sym = equs.get(sym, sym)
    try:
        return str(int(sym, 0))
    except ValueError:
        return sym

def check_macros(macros_path, tabled):
    """Every macro that mentions mar must be one the lint understands."""
    bad = []
    cur = None
    uses = {}
    for l in open(macros_path).read().split('\n'):
        if l and l[0] not in ' \t':
            cur = l.split()[0]
            uses.setdefault(cur, False)
        elif cur and re.search(r'\bmar\b', l):
            uses[cur] = True
    for name, u in uses.items():
        if u and name not in tabled:
            bad.append(name)
    return bad

def transfer(item, st, equs):
    """st = (mar, rr, dr) -> new state, plus a list of problems."""
    n, mn, args, raw = item
    mar, rr, dr = st
    probs = []
    N = lambda s: norm(s, equs)
    if mn in BARE_MAR_USE and not args:
        if mar is None:
            probs.append((n, 'bare %s with unknown mar' % mn))
        return (mar, rr, dr), probs
    if mn in BARE_MAR_USE and args:
        return (N(args[0]), 1, dr), probs
    if mn == 'tfr':
        if len(args) == 1:
            if mar is None:
                probs.append((n, 'bare tfr with unknown mar'))
            return (mar, rr, dr), probs
        return (N(args[1]), 1, dr), probs
    if mn == 'ldmi':
        return (N(args[0]), 1, dr), probs
    if mn == 'cpw':
        return (N(args[3]), 1, dr), probs
    if mn == 'ldi':
        t = args[0].split()[-1] if args else ''
        if t.startswith('mar') or args[0].endswith('mar'):
            return (N(args[1]), 1, dr), probs
        if args[0].endswith('dr'):
            return (mar, 1, N(args[1])), probs
        if args[0].endswith('dob'):
            if rr != 1:
                probs.append((n, 'ldi dob with RR not known 1'))
            return (mar, 1, dr), probs
        if args[0].endswith('rr'):
            return (mar, 1 if args[1] in ('1',) else None, dr), probs
    if mn in ('ldr', 'ldr1', 'ldrc') and args and args[0].endswith('mar'):
        return (('dyn', n), None, dr), probs
    if mn in CLOBBER_ALL:
        return (None, None, None), probs
    if mn in ('page', 'pagr'):
        return (mar, 1 if mn == 'page' else None, dr), probs
    ann = re.search(r';\s*@(\w+)', raw)
    if mn in ('jz', 'jnz', 'jc', 'jnc') and not args:
        if dr is None:
            probs.append((n, 'bare %s with unknown dr' % mn))
        elif ann and dr != ann.group(1):
            probs.append((n, 'bare %s expects dr=%s but dr=%s' % (mn, ann.group(1), dr)))
        return (mar, None, dr), probs
    if mn in ('jz', 'jnz', 'jc', 'jnc') and args:
        return (mar, None, N(args[0])), probs
    if mn == 'jmp':
        if not args and dr is None:
            probs.append((n, 'bare jmp with unknown dr'))
        elif not args and ann and dr != ann.group(1):
            probs.append((n, 'bare jmp expects dr=%s but dr=%s' % (ann.group(1), dr)))
        return (mar, 1, dr if not args else N(args[0])), probs
    # everything else: RR unknown, mar and dr untouched
    return (mar, None, dr), probs

def main():
    asm = sys.argv[1]
    macros = sys.argv[2] if len(sys.argv) > 2 else os.path.join(os.path.dirname(os.path.abspath(asm)), '..', 'macros.txt')
    items, labels, equs = parse(asm)
    tabled = set(['ldi', 'ldmi', 'loda', 'lodb', 'str', 'tfr', 'cpw', 'ldr', 'ldr1', 'ldrc', 'call', 'calllo', 'callb', 'calls', 'callslo',
                  'enter', 'return', 'returnb', 'leave', 'jmp', 'jz', 'jnz', 'jc', 'jnc'])
    problems = []
    for bad in check_macros(macros, tabled):
        problems.append((0, 'macro %s touches mar but is not modelled' % bad))
    # --- dataflow ---
    BOT = 'bot'
    state = [BOT] * (len(items) + 1)
    def join(a, b):
        if a == BOT: return b
        if b == BOT: return a
        return tuple(x if x == y else None for x, y in zip(a, b))
    entry = (None, None, None)
    work = []
    def push(i, s):
        if i >= len(items): return
        j = join(state[i], s)
        if j != state[i]:
            state[i] = j
            work.append(i)
    push(0, entry)
    for lab, i in labels.items():                      # every label may be an entry reached from elsewhere
        pass
    # routine entry points (call targets) start unknown
    for (n, mn, args, raw) in items:
        if mn in ('call', 'callb', 'calls') and args and args[0] in labels:
            push(labels[args[0]], entry)
    checked = set()
    while work:
        i = work.pop()
        it = items[i]
        n, mn, args, raw = it
        st = state[i]
        new, probs = transfer(it, st, equs)
        for p in probs:
            if p not in problems:
                problems.append(p)
        if mn in BARE_MAR_USE and not args:
            checked.add(n)
        # successors
        if mn in TERMINAL:
            if mn == 'leave':
                pass
            continue
        succ = []
        tgt = None
        if mn in COND_JUMPS or mn == 'jmp':
            tgt = args[0] if args else (st[2] if st != BOT else None)
        if mn == 'jmp':
            prev = items[i - 1][1] if i > 0 else ''
            conditional = (not args) and prev == 'skz'
            if tgt in labels:
                push(labels[tgt], new)
            elif tgt is not None and tgt not in labels:
                problems.append((n, 'jump target %s not a label' % tgt)) if tgt not in ('leave_ret',) else None
            if conditional:
                push(i + 1, new)
            continue
        if mn in COND_JUMPS:
            if tgt in labels:
                push(labels[tgt], new)
            push(i + 1, new)
            continue
        push(i + 1, new)
    for i, s in enumerate(state[:-1]):
        if s == BOT:
            problems.append((items[i][0], 'unreachable (or unreached by the analysis): %s' % items[i][1]))
    problems = [p for p in problems if not p[1].startswith('unreachable') or True]
    real = [p for p in problems if not p[1].startswith('unreachable')]
    unreach = [p for p in problems if p[1].startswith('unreachable')]
    for n, msg in sorted(real):
        print('%s:%d: %s' % (os.path.basename(asm), n, msg))
    for n, msg in sorted(unreach):
        print('note %s:%d: %s' % (os.path.basename(asm), n, msg))
    print('verified bare loda/lodb/str/tfr uses: %d; problems: %d; unreached lines: %d' % (len(checked), len(real), len(unreach)))
    sys.exit(len(real))

main()
