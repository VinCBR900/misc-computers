#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# macrocheck.py -- v1.3
#
# Usage: python3 macrocheck.py <ASM dir> <old macros.txt> <new macros.txt> <case> [...]
#   Proves a rewritten macro equivalent to its original by exhaustive
#   simulation of the 1-bit ISA (a Python model of the MC14500 ops, the dia/dib
#   shift registers and the 16-cell scratchpad). Each case assembles the macro
#   with BOTH macro files through the real assembler (asm14500) and
#   compares the observable result for every input value (and carry-in).
#   Cases: eqli  (all 256 immediates x 256 values x dia/dib: zf only)
#          inc dec incc decc inc_nz dec_nz incc_nz decc_nz
#                (all 256 values x cf in: dob byte, cf out, and zf out unless
#                 the new macro is a *_nz variant, in which case zf is ignored)
#          adi sui (all 256 immediates x 256 values x cf in: dob, cf, zf)
#          xri_nz (vs xri), neg_nz (vs neg), xor_nz (vs xor), suc_nz (vs suc),
#                 sub_nz (vs sub), lsr_nz (vs lsr), rrc_nz (vs rrc): all 256 values (xor/suc/sub: all 65536
#                 dia,dib pairs) x cf in; dob and cf compared, zf ignored
#   Scratch cells 11-13 and RR are working storage and are not compared.
#   Env: ASMEXE (default <repo>/asm14500, built from ASM/asm14500.c when missing).
# Outputs: one PASS/FAIL line per case; exit status = number of failures.
# Clobbers: a temp directory only.
#
# History:
#   v1.3 -- reads the v1.2 assembler listing (-noopt -verbose rows "ADDR BYTE mnemonic arg");
#           runs the native C assembler asm14500 (no mono) and stops at its Symbols section.
#           Old version in archive/macrocheck_v1.2.py.
#   v1.2 -- added the zf-free lsr_nz / rrc_nz cases (vs lsr / rrc).
#   v1.1 -- added the zf-free xri_nz neg_nz xor_nz suc_nz sub_nz cases and the
#           two-operand (dia,dib) form.
#   v1.0 -- initial version.
import os, subprocess, sys, tempfile, shutil
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from asmexe import asm_path

ZF, CF = 8, 9

def run_lines(lines, dia, dib, cf, zf):
    """Execute expanded native instructions on the ISA model.
    Inputs: lines = [(mnemonic, arg)], dia/dib = byte values to preload,
            cf/zf = initial flags.
    Outputs: (dob_byte, scratch list[16])  (dob: first written bit is bit 0).
    Clobbers: none."""
    rr = 0
    ien = oen = 1
    sp = [0] * 16
    sp[CF] = cf
    sp[ZF] = zf
    shifters = {3: [(dia >> i) & 1 for i in range(8)],
                4: [(dib >> i) & 1 for i in range(8)]}
    dob = []
    def rd(a):
        if a == 0:
            return 1                       # undriven bus pulled up
        if a in shifters:
            sh = shifters[a]
            return sh.pop(0) if sh else 0  # shifted-in bits are 0 (DS=0)
        if a >= 8:
            return sp[a]
        return 1
    def wr(a, v):
        if a == 2:
            dob.append(v)
        elif a >= 8:
            sp[a] = v
    for m, a in lines:
        if m in ('nopo', 'nopf', 'ien', 'oen', 'jmp', 'rtn', 'skz'):
            continue
        d = rd(a) if m in ('ld', 'ldc', 'and', 'andc', 'or', 'orc', 'xnor') else 0
        if m == 'ld':    rr = d
        elif m == 'ldc': rr = 1 - d
        elif m == 'and': rr &= d
        elif m == 'andc': rr &= 1 - d
        elif m == 'or':  rr |= d
        elif m == 'orc': rr |= 1 - d
        elif m == 'xnor': rr = 1 - (rr ^ d)
        elif m == 'sto' and oen: wr(a, rr)
        elif m == 'stoc' and oen: wr(a, 1 - rr)
        else:
            raise SystemExit('model: unsupported ' + m)
    byte = sum(b << i for i, b in enumerate(dob[-8:])) if len(dob) >= 8 else None
    return byte, sp

def assemble(asmdir, macros, body, tmp):
    """Assemble `body` (list of source lines) with `macros`; return native lines.
    Inputs: ASM dir (for the assembler), macros file, source lines.
    Outputs: [(mnemonic, arg)] for every emitted instruction.
    Clobbers: files in tmp."""
    shutil.copy(os.path.abspath(macros), os.path.join(tmp, 'macros.txt'))
    src = os.path.join(tmp, 't.asm')
    open(src, 'w').write('\n'.join(body) + '\nend\n')
    exe = asm_path(os.path.join(os.path.abspath(asmdir), '..'))
    r = subprocess.run([exe, '-noopt', '-verbose', 't.asm'], cwd=tmp, capture_output=True, text=True)
    if 'rror' in r.stdout:
        raise SystemExit('assembler: ' + r.stdout)
    out = []
    seen = False
    for l in open(os.path.join(tmp, 't.lst')).read().split('\n'):
        if l.strip() == '' and not seen:
            seen = True
            continue
        if l.startswith('Symbols:'):
            break                            # the symbol table ends the listing
        if seen and l.strip():
            if l.startswith(';') or l.rstrip().endswith(':'):
                continue                     # comment rows (statement headers) and labels
            p = l.split()                    # ADDR BYTE mnemonic [argument]
            out.append((p[2], int(p[3]) if len(p) > 3 else 0))
    return out

def split_chunks(lines, n_each, count):
    """Split `lines` into `count` equal chunks; chunks differ per macro size so
    callers pass the per-instance length measured from a one-instance build."""
    return [lines[i * n_each:(i + 1) * n_each] for i in range(count)]

def case_eqli(asmdir, old, new, tmp):
    fails = 0
    for reg, name in ((3, 'dia'), (4, 'dib')):
        body = ['\teqli %s,%d' % (name, k) for k in range(256)]
        for tag, mf in (('old', old), ('new', new)):
            lines = assemble(asmdir, mf, body, tmp)
            n = len(lines) // 256
            assert n * 256 == len(lines)
            if tag == 'old': o_ch, o_n = split_chunks(lines, n, 256), n
            else: n_ch, n_n = split_chunks(lines, n, 256), n
        for k in range(256):
            for v in range(256):
                for z0 in (0, 1):
                    a = run_lines(o_ch[k], v if reg == 3 else 0, v if reg == 4 else 0, 0, z0)
                    b = run_lines(n_ch[k], v if reg == 3 else 0, v if reg == 4 else 0, 0, z0)
                    if a[1][ZF] != b[1][ZF] or a[1][CF] != b[1][CF] or a[1][ZF] != int(v == k):
                        fails += 1
        print('eqli %s: old %d new %d bytes' % (name, o_n, n_n))
    return fails

def case_arith(asmdir, old, new, tmp, mac, form, nzok):
    """mac: macro name; form: 'one' (m dia), 'imm' (m dia,k: 256 immediates) or
    'two' (bare m: dia and dib operands)."""
    fails = 0
    ks = range(256) if form == 'imm' else [None]
    def call(m, k):
        return '\t%s dia,%d' % (m, k) if form == 'imm' else ('\t%s' % m if form == 'two' else '\t%s dia' % m)
    res = {}
    for tag, mf in (('old', old[0]), ('new', new)):
        m = mac if tag == 'new' else old[1]
        b = [call(m, k) for k in ks]
        lines = assemble(asmdir, mf, b, tmp)
        n = len(lines) // len(b)
        assert n * len(b) == len(lines), (m, len(lines), len(b))
        res[tag] = (split_chunks(lines, n, len(b)), n)
    ws = range(256) if form == 'two' else [0]
    for i, k in enumerate(ks):
        for v in range(256):
            for w in ws:
                for c in (0, 1):
                    a = run_lines(res['old'][0][i], v, w, c, 0)
                    b = run_lines(res['new'][0][i], v, w, c, 0)
                    bad = a[0] != b[0] or a[1][CF] != b[1][CF]
                    if not nzok and a[1][ZF] != b[1][ZF]: bad = True
                    fails += bad
    print('%s: old %d new %d bytes per site' % (mac, res['old'][1], res['new'][1]))
    return fails

def main():
    asmdir, oldm, newm = sys.argv[1:4]
    cases = sys.argv[4:]
    tmp = tempfile.mkdtemp()
    bad = 0
    try:
        for c in cases:
            if c == 'eqli':
                f = case_eqli(asmdir, oldm, newm, tmp)
            else:
                # (old macro name to compare against, zf compared?)
                table = {'inc': ('inc', 'one', 0), 'dec': ('dec', 'one', 0), 'incc': ('incc', 'one', 0), 'decc': ('decc', 'one', 0),
                         'inc_nz': ('inc', 'one', 1), 'dec_nz': ('dec', 'one', 1), 'incc_nz': ('incc', 'one', 1), 'decc_nz': ('decc', 'one', 1),
                         'adi': ('adi', 'imm', 0), 'sui': ('sui', 'imm', 0), 'adi_nz': ('adi', 'imm', 1), 'sui_nz': ('sui', 'imm', 1),
                         'xri_nz': ('xri', 'imm', 1), 'neg_nz': ('neg', 'one', 1), 'xor_nz': ('xor', 'two', 1),
                         'suc_nz': ('suc', 'two', 1), 'sub_nz': ('sub', 'two', 1),
                         'lsr_nz': ('lsr', 'one', 1), 'rrc_nz': ('rrc', 'one', 1),
                         'neg': ('neg', 'one', 0), 'xor': ('xor', 'two', 0)}
                oldname, imm, nz = table[c]
                f = case_arith(asmdir, (oldm, oldname), newm, tmp, c, imm, nz)
            print('%s %s (%d mismatches)' % ('PASS' if f == 0 else 'FAIL', c, f))
            bad += (f != 0)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    sys.exit(bad)

main()
