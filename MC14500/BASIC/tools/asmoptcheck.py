#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# asmoptcheck.py -- v1.2
#
# Usage: python3 asmoptcheck.py [<MC14500 dir>]      (default: env MC14500_ROOT)
#   Checks of the assembler (asm14500) features that the board-level tests do not cover:
#     options   -help, an unknown option, -noopt/-nocallhi/-noregs/-nortn/-nodr all assemble,
#               the optimised ROM is not larger than the -noopt one, the .lst header
#               and options line, -verbose gives a longer listing
#     dr        a second "jz t" to the same label loses its dr load (15 bytes) and the
#               "Optimisation dr" report line appears; -nodr has neither
#     callshi   three "calls S,SH,SL" in one page: the 2nd and 3rd become callslo (16 bytes or
#               more each) and the "Optimisation callshi" line appears; with a routine in between
#               that calls S itself none is shortened; a hand-written callslo that cannot be
#               proven warns; -nocallhi and -noopt leave all calls in full
#     lint      the "sti assumes RR=1" warning: raised after a call return, not after
#               ldmi / a label reached by jmp, silenced by -nolint or by "ldi rr,1";
#               no warning for any program in the repository
#     tholin    Tholin's programs (hellorld, 13_hellorlds_advanced, mul, mandelbrot) run
#               on the C simulator give the same output built with every option set and
#               with the code shifted by 0..3 bytes (mul: the printed products are also
#               checked against Python's arithmetic; the others: the output common to
#               all builds, as they are cut off at a fixed clock count)
#     fuzz      fuzz_asmopt.py, 12 random programs (callhi, regs, dr, slots), also with the
#               simulator option --rtnskip (RTN skips the next instruction, as on a real
#               MC14500B)
# Needs: asm14500 (env ASMEXE, default <MC14500 dir>/../asm14500, built from
#   ASM/asm14500.c when missing) and the C simulator (env SIM14500, default
#   <MC14500 dir>/../sim14500; built from sim14500.c with gcc when missing).
# Outputs: PASS / FAIL line per check; exit status = number of failures.
# Clobbers: nothing outside a temporary directory.
#
# History:
#   v1.2 -- asm14500 v1.2: header check; a macros.txt without callslo is reported at start-up (and
#           -nocallhi / -noopt still assemble with it). Old version in archive/asmoptcheck_v1.1.py.
#   v1.1 -- asm14500 v1.1: header check, -nodr in the option and Tholin matrices, the dr and callshi
#           checks, the fuzz covers the dr and slots modes. Old version in archive/asmoptcheck_v1.0.py.
#   v1.0 -- initial version.
import os, re, shutil, subprocess, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from asmexe import asm_path

ROOT = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.environ.get('MC14500_ROOT', '.'))
HERE = os.path.dirname(os.path.abspath(__file__))
ASMEXE = asm_path(ROOT)
SIM = os.path.abspath(os.environ.get('SIM14500') or os.path.join(ROOT, '..', 'sim14500'))
PGMS = os.path.join(ROOT, 'ASM', 'test_pgms')
fails = 0

def check(name, ok, detail=''):
    """Prints PASS/FAIL for one check and counts failures. Inputs: name, ok, optional detail. Clobbers: fails."""
    global fails
    print(('PASS ' if ok else 'FAIL ') + name + ('' if ok or not detail else ': ' + detail))
    if not ok:
        fails += 1

def asm(tmp, src, flags=()):
    """Assembles tmp/src with the given options in tmp (macros.txt there).
    Outputs: (exit code, console text, ROM size or None). Clobbers: build products in tmp."""
    base = src[:-4]
    for e in ('.bin', '.txt', '.lst'):
        if os.path.exists(os.path.join(tmp, base + e)):
            os.remove(os.path.join(tmp, base + e))
    r = subprocess.run([ASMEXE] + list(flags) + [src], cwd=tmp, capture_output=True, text=True)
    b = os.path.join(tmp, base + '.bin')
    return r.returncode, r.stdout + r.stderr, (os.path.getsize(b) if os.path.exists(b) else None)

def run_rom(tmp, base, maxclk, idle=200000):
    """Runs tmp/base.txt on the C simulator; returns the text it transmitted. Clobbers: none."""
    r = subprocess.run([SIM, base + '.txt', '--maxcycles', str(maxclk), '--idleclks', str(idle)],
                       cwd=tmp, capture_output=True)
    return r.stdout.replace(b'\r', b'').decode('latin1')

def lines_of(text):
    """Complete lines of a transcript (a line cut off by the clock limit is dropped)."""
    p = text.split('\n')
    return p[:-1]

def main():
    if not os.path.exists(SIM):
        subprocess.run(['gcc', '-O2', '-o', SIM, os.path.join(HERE, 'sim14500.c')], check=True)
    with tempfile.TemporaryDirectory() as tmp:
        shutil.copy(os.path.join(ROOT, 'ASM', 'macros.txt'), tmp)
        # ---- options ------------------------------------------------------------------
        r = subprocess.run([ASMEXE, '-help'], cwd=tmp, capture_output=True, text=True)
        check('options: -help', r.returncode == 0 and 'Usage' in r.stdout)
        shutil.copy(os.path.join(PGMS, 'hellorld.asm'), os.path.join(tmp, 'h.asm'))
        r = subprocess.run([ASMEXE, '-bogus', 'h.asm'], cwd=tmp, capture_output=True, text=True)
        check('options: unknown option rejected', r.returncode == 1 and 'Error' in r.stdout)
        sizes = {}
        for tag, fl in (('default', []), ('-noopt', ['-noopt']), ('-nocallhi', ['-nocallhi']),
                        ('-noregs', ['-noregs']), ('-nortn', ['-nortn']), ('-nodr', ['-nodr'])):
            rc, out, sz = asm(tmp, 'h.asm', fl)
            sizes[tag] = sz
            check('options: ' + tag + ' assembles', rc == 0 and sz is not None and 'rror' not in out)
        check('options: optimised ROM not larger than -noopt', sizes['default'] <= sizes['-noopt'])
        asm(tmp, 'h.asm', [])
        lst = open(os.path.join(tmp, 'h.lst')).read()
        check('options: listing header', lst.startswith('; MC14500 assembler asm14500 v1.2 -- listing of h.asm') and '; ROM image:' in lst and '\nSymbols:\n' in lst and 'dr=on' in lst.split('\n')[1])
        n1 = len(lst.split('\n'))
        asm(tmp, 'h.asm', ['-verbose'])
        n2 = len(open(os.path.join(tmp, 'h.lst')).read().split('\n'))
        check('options: -verbose lengthens the listing', n2 > n1, f'{n1} vs {n2} lines')

        # ---- dr ----------------------------------------------------------------------
        open(os.path.join(tmp, 'd.asm'), 'w').write(
            'start:\n\tsetup\n\tpage 0\n\tloda 20\n\teqli dia,0\n\tjz t\n\tloda 21\n\teqli dia,0\n\tjz t\n\tldmi 22,1\nt:\n\tjmp t\n')
        rc1, out1, s1 = asm(tmp, 'd.asm', [])
        rc2, out2, s2 = asm(tmp, 'd.asm', ['-nodr'])
        check('dr: a second jz to the same label loses its dr load', rc1 == 0 and rc2 == 0 and s1 is not None and s2 is not None and s2 - s1 >= 15
              and 'Optimisation dr:' in out1 and 'Optimisation dr:' not in out2, f'{s1} vs {s2}: {out1[-200:]}')
        rc3, out3, s3 = asm(tmp, 'd.asm', ['-noopt'])
        check('dr: -noopt has no dr report', rc3 == 0 and 'Optimisation dr' not in out3)

        # ---- callshi (calls -> callslo) ---------------------------------------------------
        hdr = 'SH equ 60\nSL equ 61\nTH equ 62\nTL equ 63\nstart:\n\tsetup\n\tpage 0\n'
        open(os.path.join(tmp, 'c.asm'), 'w').write(hdr +
            '\tcalls S,SH,SL\n\tcalls S,SH,SL\n\tcalls S,SH,SL\nhalt:\n\tjmp halt\nS:\n\treturn SH,SL\n')
        rc1, out1, s1 = asm(tmp, 'c.asm', [])
        rc2, out2, s2 = asm(tmp, 'c.asm', ['-nocallhi'])
        rc3, out3, s3 = asm(tmp, 'c.asm', ['-noopt'])
        check('callshi: 2nd and 3rd calls of a slot become callslo', rc1 == 0 and s1 is not None and s2 is not None and s2 - s1 >= 32
              and 'callshi: 2 of 3 calls sites' in out1 and '-> callslo' in out1, f'{s1} vs {s2}: {out1[-300:]}')
        check('callshi: -nocallhi and -noopt keep them in full', rc2 == 0 and rc3 == 0 and 'callshi' not in out2 and 'callshi' not in out3)
        open(os.path.join(tmp, 'c.asm'), 'w').write(hdr +
            '\tcalls S,SH,SL\n\tcalls T,TH,TL\n\tcalls S,SH,SL\nhalt:\n\tjmp halt\nS:\n\treturn SH,SL\nT:\n\tcalls S,SH,SL\n\treturn TH,TL\n')
        rc1, out1, s1 = asm(tmp, 'c.asm', [])
        rc2, out2, s2 = asm(tmp, 'c.asm', ['-nocallhi'])
        check('callshi: a routine in between that calls the slot itself blocks it', rc1 == 0 and s1 == s2 and 'callslo' not in out1, f'{s1} vs {s2}: {out1[-300:]}')
        open(os.path.join(tmp, 'c.asm'), 'w').write(hdr +
            '\tcallslo S,SH,SL\nhalt:\n\tjmp halt\nS:\n\treturn SH,SL\n')
        rc1, out1, s1 = asm(tmp, 'c.asm', [])
        check('callshi: a hand-written callslo that cannot be proven warns', rc1 == 0 and 'Warning on line 8: callslo, but RAM[60] is not known' in out1, out1[-300:])

        # ---- a macros.txt older than the assembler (no callslo) ----------------------------------
        stale = os.path.join(tmp, 'stale')
        os.makedirs(stale, exist_ok=True)
        shutil.copy(os.path.join(ROOT, 'ASM', 'archive', 'macros_pre_callslo.txt'), os.path.join(stale, 'macros.txt'))
        open(os.path.join(stale, 'c.asm'), 'w').write(hdr + '\tcalls S,SH,SL\n\tcalls S,SH,SL\nhalt:\n\tjmp halt\nS:\n\treturn SH,SL\n')
        rc1, out1, s1 = asm(stale, 'c.asm', [])
        check('stale macros.txt: reported at start-up, no ROM', rc1 == 1 and s1 is None and "does not define 'callslo'" in out1 and 'Invalid expression' not in out1, out1[-300:])
        rc2, out2, s2 = asm(stale, 'c.asm', ['-nocallhi'])
        rc3, out3, s3 = asm(stale, 'c.asm', ['-noopt'])
        check('stale macros.txt: -nocallhi and -noopt still assemble', rc2 == 0 and rc3 == 0 and s2 is not None and s3 is not None, out2[-200:] + out3[-200:])

        # ---- lint ---------------------------------------------------------------------
        def lint_case(name, body, expect, flags=()):
            open(os.path.join(tmp, 'l.asm'), 'w').write(body)
            rc, out, sz = asm(tmp, 'l.asm', flags)
            n = len(re.findall(r'^Warning line', out, re.M))
            check('lint: ' + name, rc == 0 and sz is not None and n == expect, f'{n} warnings, want {expect}: {out[-300:]}')
        pre = 'start:\n\tsetup\n'
        post = '\tstr 20\nspin:\n\tjmp spin\nf:\n\treturn\n'
        lint_case('ldi dob after a call return warns', pre + '\tcall f\n\tldi dob,0\n' + post, 1)
        lint_case('... also with -noopt', pre + '\tcall f\n\tldi dob,0\n' + post, 1, ['-noopt'])
        lint_case('... -nolint silences it', pre + '\tcall f\n\tldi dob,0\n' + post, 0, ['-nolint'])
        lint_case('ldi rr,1 first: no warning', pre + '\tcall f\n\tldi rr,1\n\tldi dob,0\n' + post, 0)
        lint_case('ldmi then ldi dob: no warning', pre + '\tcall f\n\tldmi 20,5\n\tldi dob,0\n' + post, 0)
        lint_case('label reached by jmp or ldmi: no warning',
                  pre + '\tldmi 21,1\n\tjmp a\n\tldmi 22,2\na:\n\tldi dob,3\n' + post, 0)
        lint_case('label after a call: warns', pre + '\tcall f\nb:\n\tldi dob,0\n' + post, 1)
        lint_case('loda leaves RR alone: no warning', pre + '\tloda 20\n\tldi dob,0\n' + post, 0)
        lint_case('after ld 3 (data bit into RR): warns', pre + '\tloda 20\n\tld 3\n\tldi dob,0\n' + post, 1)
        bad = 0; seen = 0; names = []
        for d in ('ASM/test_pgms', 'ASM/interp'):
            for f in sorted(os.listdir(os.path.join(ROOT, d))):
                if f.endswith('.asm') and 'gen' not in d:
                    names.append((d, f))
        for d, f in names:
            shutil.copy(os.path.join(ROOT, d, f), os.path.join(tmp, 'p.asm'))
            rc, out, sz = asm(tmp, 'p.asm', [])
            if sz is None:
                continue                                 # does not assemble (stale mnemonics): not ours
            seen += 1
            if 'Warning line' in out:
                bad += 1
                print('   warning in', d, f)
        check(f'lint: no warning in {seen} assembling repository programs', bad == 0 and seen >= 20, f'{bad} with warnings, {seen} seen')

        # ---- Tholin's programs on the simulator -----------------------------------------
        modes = [('default', []), ('-noopt', ['-noopt']), ('-nocallhi', ['-nocallhi']),
                 ('-noregs', ['-noregs']), ('-nortn', ['-nortn']), ('-nodr', ['-nodr'])]
        for prog, clk in (('hellorld', 200000), ('13_hellorlds_advanced', 12000000), ('mul', 20000000), ('mandelbrot', 60000000)):
            outs = {}
            for pad in (0, 1, 2, 3):
                src = ('\tnopo 0\n' * pad) + open(os.path.join(PGMS, prog + '.asm')).read()
                open(os.path.join(tmp, 't.asm'), 'w').write(src)
                for tag, fl in modes:
                    if pad and tag != 'default' and tag != '-noopt':
                        continue
                    rc, out, sz = asm(tmp, 't.asm', fl)
                    if sz is None:
                        outs[(pad, tag)] = None
                        continue
                    outs[(pad, tag)] = run_rom(tmp, 't', clk, 0 if prog == 'mandelbrot' else 200000)   # a pixel takes >200k idle clocks
            if any(v is None for v in outs.values()):
                check(f'tholin {prog}: assembles in every mode', False)
                continue
            n = min(len(v) for v in outs.values())
            ref = outs[(0, '-noopt')][:n]
            same = all(v[:n] == ref for v in outs.values())
            check(f'tholin {prog}: same output in {len(outs)} builds (options, layout shifts), {n} characters', same and n >= 40)
            if prog == 'mul':
                want = ['1A*2E=%04X' % (0x1A * 0x2E), '1B*07AC3D12=%010X' % (0x1B * 0x07AC3D12),
                        '07AC3D12*28A7C08B=%016X' % (0x07AC3D12 * 0x28A7C08B), '-07AC3D12*06C91856=-%016X' % (0x07AC3D12 * 0x06C91856)]
                check('tholin mul: products correct in every build', all(lines_of(v)[:4] == want for v in outs.values()), str(lines_of(list(outs.values())[0])[:4]))

        # ---- differential fuzz ------------------------------------------------------------
        for flags in ('', '--rtnskip'):
            env = dict(os.environ, ASMEXE=ASMEXE, SIM14500=SIM, SIMFLAGS=flags)
            r = subprocess.run([sys.executable, os.path.join(HERE, 'fuzz_asmopt.py'), ROOT, '12', '1', 'both'],
                               cwd=tmp, capture_output=True, text=True, env=env)
            last = r.stdout.strip().split('\n')[-1] if r.stdout.strip() else ''
            check('fuzz_asmopt 12 programs' + (' (sim ' + flags + ')' if flags else ''), r.returncode == 0 and 'failed=0' in last, last)

if __name__ == '__main__':
    main()
    print('failed=%d' % fails)
    sys.exit(fails)
