#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# arithcheck.py -- v1.0
#
# Usage: python3 arithcheck.py [-n RANDOM_PAIRS] [-o OPS] [rom.txt]
#   Checks the interpreter's '*', '+' and '-' operators (-o selects, default
#   '*+-') against Python (signed 16-bit wrap-around) on the C simulator: every pair of 25 edge values (0, 1, 2, 3,
#   powers and near-powers of two, +-12345, +-32767, -32768 ...) plus
#   RANDOM_PAIRS (default 300) random 16-bit pairs and 300 random pairs in
#   -300..300. Each pair is run as   A=<a> / B=<b> / PRINT A*B   so that
#   negative literals and -32768 (written -32767-1) go through the normal
#   parser (A*B, A+B or A-B for each selected operator). The pairs are split into batches that fit the simulator's 4096-byte
#   serial input queue.
#   rom.txt defaults to ../../ASM/interp/mcbasic.txt (assemble it first); the
#   simulator is built from sim14500.c next to this script if sim14500 does
#   not exist yet (env SIM14500 overrides the path).
# Outputs: per operator "op X: pairs N outputs M mismatch K" plus the first 10
#   mismatches as ((a, b), expected, got); exit status 1 if any mismatch or a missing output.
# Clobbers: <repo>/sim14500 (built if absent); nothing else.
#
# History:
#   v1.0 -- initial version (written for the LSB-first early-exit multiply and
#           the add_nz/adc_nz add16).
import os
import random
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, '..', '..', '..'))
EDGE = [0, 1, 2, 3, 5, 7, 8, 255, 256, 257, 1000, 4096, 12345, 32767,
        -1, -2, -3, -5, -128, -255, -256, -1000, -12345, -32767, -32768]
QUEUE_LIMIT = 3800          # simulator input queue is 4096 bytes


def s16(x):
    """Wrap x to a signed 16-bit value.
    Inputs: int. Outputs: int in -32768..32767. Clobbers: none."""
    x &= 0xFFFF
    return x - 65536 if x & 0x8000 else x


def lit(v):
    """BASIC source text for the 16-bit value v (-32768 has no literal).
    Inputs: int. Outputs: str. Clobbers: none."""
    if v >= 0:
        return str(v)
    return '-32767-1' if v == -32768 else str(v)


def sim_path():
    """Locate sim14500, building it from sim14500.c if it is missing.
    Inputs: env SIM14500 (optional). Outputs: path of the executable.
    Clobbers: <repo>/sim14500 when built."""
    p = os.environ.get('SIM14500', os.path.join(REPO, 'sim14500'))
    if not os.path.exists(p):
        subprocess.check_call(['gcc', '-O2', '-o', p, os.path.join(HERE, 'sim14500.c')])
    return p


def check(sim, rom, op, pairs):
    """Run A<op>B for every pair on the simulator and compare with Python.
    Inputs: simulator path, rom path, op in '*+-', list of (a, b).
    Outputs: prints the report line and mismatches; returns True if all match.
    Clobbers: none."""
    ref = {'*': lambda a, b: a * b, '+': lambda a, b: a + b, '-': lambda a, b: a - b}[op]
    triples = [['A=' + lit(a), 'B=' + lit(b), 'PRINT A%sB' % op] for a, b in pairs]
    got = []
    k = 0
    while k < len(triples):
        batch, size = [], 0
        while k < len(triples):
            sz = sum(len(x) + 1 for x in triples[k])
            if size + sz > QUEUE_LIMIT:
                break
            batch += triples[k]
            size += sz
            k += 1
        cmd = [sim, rom, '--maxcycles', '0', '--idleclks', '2000000']
        for line in batch:
            cmd += ['--input', line]
        out = subprocess.run(cmd, capture_output=True, text=True, timeout=900).stdout
        got += [int(x) for x in re.findall(r'^(-?\d+)\r?$', out, re.M)]
    bad = [(p, s16(ref(*p)), g) for p, g in zip(pairs, got) if s16(ref(*p)) != g]
    print('op %s: pairs %d outputs %d mismatch %d' % (op, len(pairs), len(got), len(bad)))
    for b in bad[:10]:
        print(b)
    return not bad and len(got) == len(pairs)


def main():
    """Build the pair list and check each operator. Inputs: argv.
    Outputs: report, exit status 0 only if every operator passes."""
    args = sys.argv[1:]
    nrand = 300
    ops = '*+-'
    while args[:1] in (['-n'], ['-o']):
        if args[0] == '-n':
            nrand = int(args[1])
        else:
            ops = args[1]
        args = args[2:]
    rom = args[0] if args else os.path.join(HERE, '..', '..', 'ASM', 'interp', 'mcbasic.txt')
    sim = sim_path()
    random.seed(5)
    pairs = [(a, b) for a in EDGE for b in EDGE]
    pairs += [(random.randint(-32768, 32767), random.randint(-32768, 32767)) for _ in range(nrand)]
    pairs += [(random.randint(-300, 300), random.randint(-300, 300)) for _ in range(300)]
    ok = True
    for op in ops:
        ok = check(sim, rom, op, pairs) and ok
    sys.exit(0 if ok else 1)

main()
