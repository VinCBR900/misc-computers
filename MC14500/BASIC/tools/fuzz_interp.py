#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# fuzz_interp.py -- v1.2
#
# Usage: python3 fuzz_interp.py <MC14500 dir> <reference rom.txt> <new rom.txt> [sessions] [seed] [banner]
#   Differential test of two builds of the interpreter ROM on the gate-level
#   Verilator model: random typed sessions (statements, expressions with every
#   operator, parentheses up to 7 deep, strings, program lines appended /
#   replaced / deleted / out of order, RUN LIST GOTO IF END NEW ASK, errors of
#   every kind, over-long lines) are fed to both ROMs (+rxhex=) and the
#   serial output of the two must be byte-identical. Programs only branch
#   forward or through a counted loop, so every session terminates.
#   Optional banner text: the new ROM must start its output with <banner> CR LF
#   (checked); that line is removed from both outputs before comparing, so a
#   v1.0 reference (no banner) can be compared with a ROM that prints one.
#   Used for the size refactor: reference = v1.0 + the original macros, new =
#   v1.1 + the shortened macros (assemble each in its own directory with its
#   own macros.txt, then pass the two .txt hex files).
# Outputs: one line per session (OK / DIFF / bytes compared); exit status =
#   number of differing sessions. Failing sessions are saved as
#   fuzz_fail_<seed>_<n>.hex in the current directory.
# Clobbers: nothing else.
#
# History:
#   v1.2 -- no LIST in stored program lines: mcbasic v1.6 does not save the interpreter
#           pointer in LIST, so a stored LIST ends the run (known limitation) where the
#           v1.5 reference continued. LIST typed at the prompt is still generated.
#           Old version in archive/fuzz_interp_v1.1.py.
#   v1.1 -- optional banner argument (see above). Old version in archive/.
#   v1.0 -- initial version.
import os, random, subprocess, sys

def expr(r, depth=0):
    atoms = ['A', 'B', 'C', 'Z', 'X', 'Q'] + [str(n) for n in (0, 1, 2, 3, 7, 10, 99, 255, 256, 1000, 32767, 32768, 40000, 65535, 65536, 70000)]
    ops = ['+', '-', '*', '/', '<', '=']
    def atom(d):
        k = r.random()
        if k < 0.12 and d < 7:
            return '(' + expr(r, d + 1) + ')'
        if k < 0.2:
            return '-' + r.choice(atoms)
        return r.choice(atoms)
    s = atom(depth)
    for _ in range(r.choice([0, 0, 1, 1, 2, 3])):
        s += r.choice(['', ' ']) + r.choice(ops) + r.choice(['', ' ']) + atom(depth)
    return s

def stmt(r):
    k = r.random()
    v = r.choice('ABCZXQY')
    if k < 0.30: return '%s=%s' % (v, expr(r))
    if k < 0.50: return 'PRINT ' + expr(r)
    if k < 0.58: return 'PRINT "%s";%s' % (r.choice(['hi', 'A=', 'x y', '']), expr(r))
    if k < 0.62: return 'PRINT %s;%s;' % (expr(r), expr(r))
    if k < 0.66: return 'WR %s' % expr(r)
    if k < 0.72: return 'IF %s %s=%s' % (expr(r), v, expr(r))
    if k < 0.75: return 'IF %s PRINT %s' % (expr(r), expr(r))
    if k < 0.78: return 'ASK ' + r.choice('ABCZ1')
    if k < 0.80: return 'PRINT "abc'
    if k < 0.82: return r.choice(['5=3', 'A 5', 'A=+', 'A=(', 'A=)', 'IF 1', 'PRINT (1+', 'BAD', 'REM X', 'PRINT 1/0', 'A=1/(2-2)'])
    if k < 0.84: return 'GOTO %s' % r.choice(['10', '20', '999', '0', '40000'])
    if k < 0.86: return r.choice(['LIST', 'LIST', 'NEW', 'END', 'RUN'])
    if k < 0.88: return 'X' * r.choice([41, 45, 60])
    return '%s=%s' % (v, r.choice(['0', '1', '5', '-3', '32767', '100']))

def stored(r):
    """A statement for a stored program line: stmt() without LIST (see v1.2)."""
    s = stmt(r)
    return 'PRINT 7' if s == 'LIST' else s

def session(r):
    lines = []
    n = r.randint(18, 34)
    pc = 0
    for _ in range(n):
        k = r.random()
        if k < 0.38:
            lines.append(stmt(r))
        elif k < 0.62:
            pc += r.choice([1, 5, 10])
            body = stored(r)
            if body in ('RUN', 'NEW') and r.random() < 0.7:
                body = 'PRINT %d' % pc
            lines.append('%d %s' % (pc, body))
        elif k < 0.67:
            lines.append('%d %s' % (max(pc, 1), stored(r)))            # replace the last line
        elif k < 0.70:
            lines.append('%d' % max(pc, 1))                           # delete the last line
        elif k < 0.73:
            lines.append('%d %s' % (r.choice([1, 2, 3, 40000, 32768, 32767]), stored(r)))   # often out of order / range
        elif k < 0.80:
            lines.append(r.choice(['RUN', 'LIST', 'RUN', 'NEW']))
        elif k < 0.84:
            # counted loop template at fresh high line numbers
            base = 800 + 10 * r.randint(0, 5)
            lines += ['%d N=N+1' % base, '%d PRINT N;' % (base + 1), '%d IF N<%d GOTO %d' % (base + 2, 3, base), 'RUN']
        elif k < 0.90:
            lines.append(r.choice(['12', '-5', 'A+1', '3*(2+4)', '1/0', 'zz', '']))   # data for an ASK, or a bad statement
        else:
            lines.append(' ' * r.randint(1, 3) + stmt(r))
    lines.append('LIST')
    return lines

def run(root, rom, hexin, idle=3000000, maxclks=900000000, wall=280):
    vtb = os.path.join(root, 'VerilogImpl', 'computer', 'obj_dir', 'Vtb')
    p = subprocess.run([vtb, '+rom=' + rom, '+hex', '+idleclks=%d' % idle, '+maxclks=%d' % maxclks, '+rxhex=' + hexin],
                       cwd=os.path.dirname(vtb), capture_output=True, text=True, timeout=wall)
    return p.stdout, p.stderr

def main():
    root, ref, new = sys.argv[1:4]
    sessions = int(sys.argv[4]) if len(sys.argv) > 4 else 6
    seed = int(sys.argv[5]) if len(sys.argv) > 5 else 1
    banner = ['%02x' % ord(c) for c in sys.argv[6] + '\r\n'] if len(sys.argv) > 6 else None   # list of hex tokens
    root, ref, new = os.path.abspath(root), os.path.abspath(ref), os.path.abspath(new)
    bad = 0
    for s in range(sessions):
        r = random.Random(seed * 1000 + s)
        lines = session(r)
        hexin = ''.join('%02x' % ord(c) for l in lines for c in (l + '\r'))
        a, ea = run(root, ref, hexin)
        b, eb = run(root, new, hexin)
        has = True
        if banner:
            has = b.split()[:len(banner)] == banner       # the new ROM must print it
            a, b = [' '.join(t[len(banner):] if t[:len(banner)] == banner else t) for t in (a.split(), b.split())]
        fin = ('finish: idle' in ea) and ('finish: idle' in eb)
        same = has and (a == b) and fin and len(a.split()) > 40
        print('session %d (seed %d): %s, %d output bytes, %d lines in%s' % (
            s, seed, 'OK' if same else 'DIFF', len(a.split()), len(lines), '' if fin else ' (did not go idle)'))
        if not same:
            bad += 1
            open('fuzz_fail_%d_%d.hex' % (seed, s), 'w').write(hexin)
            open('fuzz_fail_%d_%d.ref' % (seed, s), 'w').write(a)
            open('fuzz_fail_%d_%d.new' % (seed, s), 'w').write(b)
    sys.exit(bad)

main()
