#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# fuzz_asmopt.py -- v1.2
#
# Usage: python3 fuzz_asmopt.py <MC14500 dir> [programs [first_seed [mode]]]
#   mode: callhi, slots, regs, dr or both (default: both, rotating by seed)
#   Differential test of the assembler's optimisations (asm14500). Each
#   random program is assembled twice, with -noopt and with the default options,
#   both ROMs run on the C simulator, and the serial output must be byte-identical;
#   the optimised ROM must not be longer than the plain one.
#   callhi: straight lines of calls to leaf routines (plain, with a conditional
#     branch, with a tail jump into a shared return), calls of non-leaf routines
#     through private return slots (calls / return H,L), labels, if-blocks, two-pass
#     loops (a label entered from above and from below) and runs of nop (0 to 300
#     bytes) that move a call across a 256-byte page boundary: "call X" becomes
#     "calllo X" when RAM[255] provably holds the right high byte.
#   slots: dense runs of "calls" of three private slots (a leaf routine, a routine that itself
#     calls another slot, a plain leaf), "call" of leaf routines, writes to a slot cell, labels
#     and runs of nop that move a site across a page boundary: "calls X,H,L" becomes
#     "callslo X,H,L" when RAM[H] provably holds the right high byte (asm14500 v1.1).
#   regs: the register optimiser (redundant ld 0, partial and rtn-assisted loads of
#     mar). Programs write and read many RAM cells chosen to give shift hits (cells
#     that share bit patterns, cells with trailing zero bits, repeated cells), with
#     ldmi, loda, lodb, str, read-modify-write, a pointer loaded into mar, rset, raw
#     ld 0 / ldc 0, raw skz followed by a one-instruction shift of mar or a load of RR,
#     raw rtn, conditional blocks, labels (join points), loops and calls. They end by
#     transmitting the whole of RAM page 0 (cells 0..249), so a write to a wrong cell
#     anywhere shows up.
#   dr: a random control-flow graph of 5 to 14 blocks that print their letter, count
#     steps, and end with conditional jumps (on bits of the step counter) to random blocks
#     forward and backward, calls of leaf routines and of a non-leaf routine through
#     private slots, and a final jmp; blocks are separated by 0 to 700 bytes of nop so
#     that the addresses of labels and return sites take every value. The partial dr
#     loads must leave the printed trace unchanged.
# Needs: asm14500 (env ASMEXE, default <MC14500 dir>/../asm14500, built from
#   ASM/asm14500.c when missing) and the C simulator (env SIM14500, default
#   <MC14500 dir>/../sim14500, built by runsim_c.sh). Env SIMFLAGS adds simulator options:
#   SIMFLAGS=--rtnskip runs the ROMs as a real MC14500B would (RTN also skips the next
#   instruction), which checks the optimiser's "rtn; nopo 0" mar loads.
# Outputs: one line per program (OK / DIFF, ROM sizes) and a total; exit status =
#   number of failures. A failing program's source is kept as
#   fuzz_asmopt_fail_<seed>.asm in the current directory.
# Clobbers: nothing outside a temporary directory.
#
# History:
#   v1.2 -- mode dr (random control-flow graphs for the partial dr loads of asm14500 v1.1) and
#           mode slots (dense calls / callslo runs); "both" rotates callhi, regs, dr, slots;
#           prints the callshi totals. Old version in archive/fuzz_asmopt_v1.1.py.
#   v1.1 -- env SIMFLAGS (e.g. --rtnskip); runs the native C assembler asm14500 (no mono).
#           Old version in archive/fuzz_asmopt_v1.0.py.
#   v1.0 -- initial version (replaces fuzz_callhi.py, which only had the callhi mode).
import os, random, re, shutil, subprocess, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from asmexe import asm_path

def gen_callhi(seed, dense=False):
    r = random.Random(seed)
    body = []
    n = [0]
    def lab(p):
        n[0] += 1
        return '%s%d' % (p, n[0])
    def emit(s):
        body.append('\t' + s)
    def label(s):
        body.append(s + ':')
    def stmt(depth, inloop):
        k = r.random()
        if dense and k < 0.74:
            j = k / 0.74
            if j < 0.10:
                emit('ldmi CHAR,%d' % r.choice(range(0x41, 0x5B)))
            elif j < 0.58:
                emit('calls %s' % r.choice(['N0,N0H,N0L'] * 3 + ['N1,N1H,N1L', 'N2,N2H,N2L', 'N2,N2H,N2L']))
            elif j < 0.66:
                emit('call %s' % r.choice(['L0', 'L1', 'L2']))
            elif j < 0.78:
                for _ in range(r.choice([1, 3, 20, 60, 100, 150, 200])):
                    emit('nop')
            elif j < 0.84:
                emit('ldmi %s,%d' % (r.choice(['N0H', 'N1H', 'N2H']), r.choice([0, 1, 2])))
            else:
                label(lab('m'))
            return
        if k < 0.16:
            emit('ldmi CHAR,%d' % r.choice(range(0x41, 0x5B)))
        elif k < 0.50:
            emit('call %s' % r.choice(['L0', 'L0', 'L1', 'L2', 'L3']))
        elif k < 0.58:
            emit('calls %s' % r.choice(['N0,N0H,N0L', 'N1,N1H,N1L']))
        elif k < 0.68:
            for _ in range(r.choice([1, 3, 20, 100, 200, 256, 300])):
                emit('nop')
        elif k < 0.74:
            label(lab('m'))
        elif k < 0.80:
            emit('ldmi FLAG,%d' % r.choice([0, 1]))
        elif k < 0.90 and depth < 3:
            end = lab('e')
            emit('loda FLAG')
            emit('eqli dia,0')
            emit('jz ' + end)
            for _ in range(r.randint(1, 5)):
                stmt(depth + 1, inloop)
            label(end)
        elif k < 0.95 and not inloop and depth < 3:
            top, done = lab('t'), lab('d')
            emit('ldmi CNT,0')
            label(top)
            for _ in range(r.randint(1, 5)):
                stmt(depth + 1, True)
            emit('loda CNT')
            emit('eqli dia,1')
            emit('jz ' + done)
            emit('ldmi CNT,1')
            emit('jmp ' + top)
            label(done)
        else:
            emit('call L0')
    for _ in range(r.randint(25, 70) if not dense else r.randint(40, 110)):
        stmt(0, False)
    pad = '\n'.join('\tnop' for _ in range(r.choice([0, 7, 100, 250])))
    src = '''; generated by fuzz_asmopt.py callhi seed %d
CHAR equ 20
FLAG equ 21
CNT equ 22
N0H equ 60
N0L equ 61
N1H equ 62
N1L equ 63
N2H equ 64
N2L equ 65

start:
	setup
	page 0
	ldmi CHAR,0x41
	ldmi FLAG,1
%s
halt:
	jmp halt
%s
L0:
	loda CHAR
	txd
	return
L1:
	loda CHAR
	txd
	jmp lret
L2:
	loda FLAG
	eqli dia,0
	jz l2b
	ldmi CHAR,0x2A
l2b:
	loda CHAR
	txd
	return
L3:
	loda CHAR
	txd
	ldmi CHAR,0x2D
	loda CHAR
	txd
lret:
	return
N0:
	ldmi CHAR,0x6E
	call L0
	call L1
	call L2
	return N0H,N0L
N1:
	call L0
	calls N0,N0H,N0L
	call L0
	call L3
	return N1H,N1L
N2:
	loda CHAR
	txd
	return N2H,N2L
''' % (seed, '\n'.join(body), pad)
    return src


def gen_dr(seed):
    """Random control-flow graph for the dr optimisation. Input: seed. Output: assembler source text."""
    r = random.Random(seed)
    nb = r.randint(5, 14)
    limit = r.randint(30, 90)
    out = []
    def pad():
        k = r.random()
        if k < 0.45: n = 0
        elif k < 0.75: n = r.randint(1, 9)
        elif k < 0.93: n = r.randint(10, 90)
        else: n = r.randint(200, 700)
        out.extend(['\tnop'] * n)
    for i in range(nb):
        pad()
        out.append('B%d:' % i)
        out += ['\tldmi CHAR,%d' % (0x41 + i), '\tloda CHAR', '\ttxd']
        out += ['\tloda CNT', '\tinc_nz dia', '\tstr CNT', '\tloda CNT', '\teqli dia,%d' % limit, '\tjz halt']
        for _ in range(r.randint(1, 5)):
            k = r.random()
            if k < 0.50:
                mask = r.choice([1, 2, 3, 4, 7, 8, 15])
                v = r.randrange(mask + 1) & mask
                out += ['\tloda CNT', '\tani dia,%d' % mask, '\teqli dia,%d' % v,
                        '\t%s B%d' % (r.choice(['jz', 'jnz', 'jz']), r.randrange(nb))]
            elif k < 0.80:
                out.append('\tcall H%d' % r.randrange(3))
            elif k < 0.88:
                out.append('\tcalls N0,N0H,N0L')
            elif k < 0.94:
                out += ['\tldmi CHAR,%d' % r.randrange(0x41, 0x5B), '\tloda CHAR', '\ttxd']
            else:
                out.append('\tcall H%d' % r.randrange(3))
        if r.random() < 0.7:
            out.append('\tjmp B%d' % r.randrange(nb))
    out.append('\tjmp B0')
    pad()
    src = """; generated by fuzz_asmopt.py dr seed %d
CHAR equ 20
CNT equ 22
HC equ 23
N0H equ 60
N0L equ 61

start:
	setup
	page 0
	ldmi CNT,0
	jmp B0
%s
halt:
	jmp halt
H0:
	ldmi HC,0x61
	loda HC
	txd
	return
H1:
	ldmi HC,0x62
	loda HC
	txd
	loda CNT
	ani dia,1
	eqli dia,1
	jz h1b
	ldmi HC,0x63
	loda HC
	txd
h1b:
	return
H2:
	ldmi HC,0x64
	loda HC
	txd
	jmp h2r
h2r:
	return
N0:
	call H0
	call H1
	return N0H,N0L
""" % (seed, '\n'.join(out))
    return src


def gen_regs(seed):
    r = random.Random(seed)
    body = []
    n = [0]
    # cells: DPTR 235, FLAG 230, CNT 231, P 232, CHAR 233 are never in the pool
    base = [0, 1, 2, 3, 4, 6, 8, 12, 16, 24, 32, 40, 48, 64, 80, 96, 100, 112, 120, 127, 128, 129,
            130, 136, 144, 160, 192, 200, 224, 240, 248, 250]
    pool = r.sample(base, 12) + [r.randrange(5, 225) for _ in range(4)]
    last = [0]
    def lab(p):
        n[0] += 1
        return '%s%d' % (p, n[0])
    def emit(s):
        body.append('\t' + s)
    def label(s):
        body.append(s + ':')
    def cell():
        return r.choice(pool)
    def val():
        k = r.random()
        if k < 0.2: return 0
        if k < 0.3: return 255
        if k < 0.45: return last[0]
        last[0] = r.randrange(256)
        return last[0]
    def raw_x():
        return r.choice(['ldi rr,1', 'ldi rr,0', 'sto mar', 'stoc mar', 'rtn', 'nopo 1', 'ldi rr,1', 'sto mar'])
    def stmt(depth, inloop):
        k = r.random()
        if k < 0.26:
            emit('ldmi %d,%d' % (cell(), val()))
        elif k < 0.34:
            emit('loda %d' % cell()); emit('txd')
        elif k < 0.40:
            c = cell(); emit('loda %d' % c); emit('inc_nz dia'); emit('str %d' % c)
        elif k < 0.45:
            emit('lodb %d' % cell())
        elif k < 0.51:
            emit('str %d' % cell())
        elif k < 0.55:
            emit('ldi rr,1'); emit('ldi dob,%d' % val()); emit('str %d' % cell())
        elif k < 0.60:
            emit(r.choice(['ldi rr,1', 'ldi rr,0', 'ldi rr,1']))
        elif k < 0.64:
            emit('ldmi P,%d' % cell()); emit('loda P'); emit('ldr mar,dia'); emit('ldi rr,1')
            emit('ldi dob,%d' % val()); emit('str')
        elif k < 0.68:
            # ld 0 / ldc 0 then skz decides statically; or an unknown RR (eqli) then skz
            if r.random() < 0.5:
                emit(r.choice(['ldi rr,1', 'ldi rr,0']))
            else:
                emit('loda %d' % cell()); emit('eqli dia,%d' % val())
            emit('skz'); emit(raw_x())
        elif k < 0.70:
            # an RR operation between two ld 0: the second ldi rr,1 must stay
            emit('loda %d' % cell()); emit('ldi rr,1')
            emit(r.choice(['and dia', 'or dia', 'xnor dia', 'andc dia', 'orc dia']))
            emit('ldi rr,1'); emit(r.choice(['sto mar', 'stoc mar']))
        elif k < 0.72:
            emit('rtn')
        elif k < 0.75:
            label(lab('m'))
        elif k < 0.79:
            emit('call L0')
            emit('ldi rr,1'); emit('ldi dob,0')     # call leaves layout-dependent bits in dob (one bit of the return address)
        elif k < 0.83:
            a, b = r.sample(range(130, 230), 2)
            emit('rset %d=%d, %d=%d' % (a, val(), b, val()))
        elif k < 0.92 and depth < 3:
            end = lab('e')
            emit('loda %d' % cell())
            emit('eqli dia,%d' % r.choice([0, val()]))
            emit(r.choice(['jz ', 'jnz ']) + end)
            for _ in range(r.randint(1, 5)):
                stmt(depth + 1, inloop)
            label(end)
        elif k < 0.97 and not inloop and depth < 3:
            top, done = lab('t'), lab('d')
            emit('ldmi CNT,0')
            label(top)
            for _ in range(r.randint(1, 5)):
                stmt(depth + 1, True)
            emit('loda CNT')
            emit('eqli dia,1')
            emit('jz ' + done)
            emit('ldmi CNT,1')
            emit('jmp ' + top)
            label(done)
        else:
            emit('ldmi %d,%d' % (cell(), val()))
    for _ in range(r.randint(30, 80)):
        stmt(0, False)
    src = """; generated by fuzz_asmopt.py regs seed %d
FLAG equ 230
CNT equ 231
P equ 232
CHAR equ 233
DPTR equ 235

start:
	setup
	page 0
	ldmi CHAR,0x41
%s
	ldmi DPTR,0
dmp:
	loda DPTR
	ldr mar,dia
	loda
	txd
	loda DPTR
	inc_nz dia
	str DPTR
	loda
	eqli dia,250
	jnz dmp
halt:
	jmp halt
L0:
	loda CHAR
	txd
	return
""" % (seed, '\n'.join(body))
    return src

def main():
    root = os.path.abspath(sys.argv[1])
    count = int(sys.argv[2]) if len(sys.argv) > 2 else 20
    first = int(sys.argv[3]) if len(sys.argv) > 3 else 1
    mode = sys.argv[4] if len(sys.argv) > 4 else 'both'
    asmexe = asm_path(root)
    sim = os.environ.get('SIM14500', os.path.join(root, '..', 'sim14500'))
    fails = 0
    sites = shortened = 0
    ssites = sshort = 0
    saved = 0
    drsaved = 0
    for seed in range(first, first + count):
        kind = mode if mode != 'both' else ('callhi', 'regs', 'dr', 'slots')[seed % 4]
        tmp = tempfile.mkdtemp(prefix='asmopt')
        try:
            shutil.copy(os.path.join(root, 'ASM', 'macros.txt'), tmp)
            src = gen_callhi(seed) if kind == 'callhi' else gen_callhi(seed, True) if kind == 'slots' else gen_regs(seed) if kind == 'regs' else gen_dr(seed)
            outs = {}
            for tag, flags in (('plain', ['-noopt']), ('opt', [])):
                name = 't_%s' % tag
                open(os.path.join(tmp, name + '.asm'), 'w').write(src)
                a = subprocess.run([asmexe] + flags + [name + '.asm'], cwd=tmp, capture_output=True, text=True)
                if 'rror' in a.stdout or not os.path.exists(os.path.join(tmp, name + '.txt')):
                    print('seed %d (%s): ASSEMBLY FAILED (%s)\n%s' % (seed, kind, tag, a.stdout[-400:]))
                    outs[tag] = None
                    continue
                size = os.path.getsize(os.path.join(tmp, name + '.bin'))
                s = subprocess.run([sim, name + '.txt', '--hex', '--idleclks', '300000', '--maxcycles', '200000000'] + os.environ.get('SIMFLAGS', '').split(),
                                   cwd=tmp, capture_output=True, text=True)
                outs[tag] = (size, s.stdout.split())
                if tag == 'opt':
                    m = re.search(r'callhi: (\d+) of (\d+) call sites', a.stdout)
                    if m:
                        shortened += int(m.group(1)); sites += int(m.group(2))
                    m = re.search(r'callshi: (\d+) of (\d+) calls sites', a.stdout)
                    if m:
                        sshort += int(m.group(1)); ssites += int(m.group(2))
                    m = re.search(r'regs: (\d+) bytes saved', a.stdout)
                    if m:
                        saved += int(m.group(1))
                    m = re.search(r'dr: (\d+) bytes saved', a.stdout)
                    if m:
                        drsaved += int(m.group(1))
            p, o = outs.get('plain'), outs.get('opt')
            want = 250 if kind == 'regs' else 10 if kind == 'dr' else 1
            if not p or not o or p[1] != o[1] or o[0] > p[0] or len(p[1]) < want:
                print('seed %d (%s): DIFF (plain %s bytes out, opt %s)' % (seed, kind, p and len(p[1]), o and len(o[1])))
                open('fuzz_asmopt_fail_%d.asm' % seed, 'w').write(src)
                fails += 1
            else:
                print('seed %d (%s): OK, %d output bytes, ROM %d -> %d' % (seed, kind, len(p[1]), p[0], o[0]))
        finally:
            shutil.rmtree(tmp, ignore_errors=True)
    print('programs=%d failed=%d, call sites shortened %d of %d, calls sites shortened %d of %d, regs bytes saved %d, dr bytes saved %d' % (count, fails, shortened, sites, sshort, ssites, saved, drsaved))
    sys.exit(min(fails, 255))

main()
