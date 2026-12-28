#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# simbascheck.py -- v1.1
#
# Usage: python3 simbascheck.py [MC14500 dir]        (default: env MC14500_ROOT, else .)
#   Checks the --bas option of sim14500 (preload of a BASIC text file into the interpreter's
#   program store) against the interpreter itself: LIST must give back the showcase file and
#   RUN must run it, a short program typed line by line and preloaded must LIST and RUN
#   identically, a long line (over the 40-character
#   input buffer) must be stored intact, a store filled to the last byte is accepted, one more
#   line and a line over 253 characters are refused with an error. Also the command-line number
#   syntax (decimal, 0x hex, 0 octal; bad and oversized numbers refused).
#   The assembler and the simulator are built when missing or older than their source
#   ($CC $CFLAGS, default gcc -O2; env SIM14500 / ASMEXE name finished executables).
# Outputs: PASS / FAIL lines; exit status 0 when all pass. Clobbers: nothing in the tree
#   (works in a temporary directory; the executables next to the MC14500 dir may be rebuilt).
#
# History:
#   v1.1 -- number option checks for sim14500 v1.5 (own parser instead of strtoull, which Windows TCC
#           lacks). Old version in archive/simbascheck_v1.0.py.
#   v1.0 -- initial version: added with sim14500 v1.4, which fixed --bas writing lines without
#           the length byte L (every line lost its first character).
import os, shlex, shutil, subprocess, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from asmexe import asm_path

ROOT = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.environ.get('MC14500_ROOT', '.'))
HERE = os.path.dirname(os.path.abspath(__file__))
ASMEXE = asm_path(ROOT)
EXE = '.exe' if sys.platform.startswith(('win', 'cygwin', 'msys')) else ''
SIM = os.path.abspath(os.environ.get('SIM14500') or os.path.join(ROOT, '..', 'sim14500' + EXE))
fails = 0


def check(name, ok, detail=''):
    """Prints PASS/FAIL for one check and counts failures. Inputs: name, ok, optional detail. Clobbers: fails."""
    global fails
    print(('PASS ' if ok else 'FAIL ') + name + ('' if ok or not detail else ': ' + detail))
    if not ok:
        fails += 1


def build_sim():
    """Builds sim14500 from sim14500.c when it is missing or older. Inputs: none. Outputs: none. Clobbers: the executable."""
    src = os.path.join(HERE, 'sim14500.c')
    if os.environ.get('SIM14500'):
        return
    if not os.path.exists(SIM) or os.path.getmtime(src) > os.path.getmtime(SIM):
        cmd = shlex.split(os.environ.get('CC', 'gcc')) + shlex.split(os.environ.get('CFLAGS', '-O2')) + ['-o', SIM, src]
        if subprocess.call(cmd) != 0:
            print('BUILD FAILED: ' + ' '.join(cmd))
            sys.exit(3)


def sim(tmp, args, maxclk=400000000):
    """Runs the simulator on tmp/mc.bin with extra args. Outputs: (exit code, stdout text without CR, stderr text)."""
    r = subprocess.run([SIM, 'mc.bin', '--maxcycles', str(maxclk)] + args, cwd=tmp, capture_output=True)
    return r.returncode, r.stdout.replace(b'\r', b'').decode('latin1'), r.stderr.decode('latin1')


def after(text, marker):
    """The part of a transcript after the first `marker` (None when absent)."""
    return text.split(marker, 1)[1] if marker in text else None


def main():
    build_sim()
    with tempfile.TemporaryDirectory() as tmp:
        shutil.copy(os.path.join(ROOT, 'ASM', 'macros.txt'), tmp)
        shutil.copy(os.path.join(ROOT, 'ASM', 'interp', 'mcbasic.asm'), os.path.join(tmp, 'mc.asm'))
        r = subprocess.run([ASMEXE, 'mc.asm'], cwd=tmp, capture_output=True, text=True)
        check('interpreter assembles', r.returncode == 0 and os.path.exists(os.path.join(tmp, 'mc.bin')), r.stdout[-200:])
        bas = os.path.join(ROOT, 'ASM', 'interp', 'showcase.bas')
        prog = [l.rstrip('\r\n') for l in open(bas) if l.strip()]
        shutil.copy(bas, os.path.join(tmp, 'show.bas'))

        # ---- the showcase: LIST must give back the file, RUN must run it ---------------------------
        tail = ['--input', 'LIST', '--input', 'RUN', '--input', '12']
        rc2, out2, _ = sim(tmp, ['--bas', 'show.bas'] + tail)
        b = after(out2, '> LIST\n')
        listed = b.split('\n> RUN')[0].split('\n')[:len(prog)] if b is not None else []
        check('--bas showcase: LIST gives back every line of the file (first character included)', listed == prog,
              repr([x for x in zip(listed, prog) if x[0] != x[1]][:2]))
        check('--bas showcase: RUN output', b is not None and '12 SQUARED IS 144' in b and 'LIFTOFF' in b and '-7/2=-3' in b)

        # ---- the same short program typed and preloaded --------------------------------------------
        small = ['10 PRINT "HI"', '20 A=6', '30 A=A*7', '40 PRINT A', '50 IF A=42 GOTO 70', '60 PRINT "NO"', '70 END']
        open(os.path.join(tmp, 'small.bas'), 'w').write('\n'.join(small) + '\n')
        tail = ['--input', 'LIST', '--input', 'RUN']
        typed = []
        for l in small:
            typed += ['--input', l]
        rc1, out1, _ = sim(tmp, typed + tail)
        rc2, out2, _ = sim(tmp, ['--bas', 'small.bas'] + tail)
        a, b = after(out1, '> LIST\n'), after(out2, '> LIST\n')
        check('--bas: LIST and RUN equal to typing the same lines', a is not None and a == b and 'HI\n42\n' in a, repr((b or out2)[:200]))

        # ---- a line longer than the input buffer, stored intact -----------------------------------
        long_text = 'PRINT "' + 'ABCDEFGHIJ' * 9 + '"'
        open(os.path.join(tmp, 'long.bas'), 'w').write('10 ' + long_text + '\n20 PRINT 7*6\n')
        rc, out, _ = sim(tmp, ['--bas', 'long.bas', '--input', 'LIST', '--input', 'RUN'])
        check('--bas: a line over 40 characters is stored intact and the next line is found',
              rc == 0 and ('10 ' + long_text + '\n20 PRINT 7*6\n') in out and ('ABCDEFGHIJ' * 9 + '\n42\n') in out, repr(out[-200:]))

        # ---- the program store: filled to the last byte, one more line refused ----------------------
        def bigfile(n):
            """n lines with 60 text characters: each costs 64 bytes, 28 lines fill the 1792 bytes."""
            return ''.join('%d PRINT "%s"\n' % (10 * (k + 1), ('%02d' % k) * 26) for k in range(n))
        open(os.path.join(tmp, 'full.bas'), 'w').write(bigfile(28))
        rc, out, err = sim(tmp, ['--bas', 'full.bas', '--input', 'LIST'])
        check('--bas: 28 lines of 60 characters (1792 bytes) fit', rc == 0 and '280 PRINT "' in out and '10 PRINT "' in out, repr((err + out)[-200:]))
        open(os.path.join(tmp, 'over.bas'), 'w').write(bigfile(29))
        rc, out, err = sim(tmp, ['--bas', 'over.bas', '--input', 'LIST'])
        check('--bas: a 29th line is refused (each line costs its text + 4 bytes)', rc == 2 and 'program store full' in err, repr(err[-200:]))
        open(os.path.join(tmp, 'wide.bas'), 'w').write('10 PRINT "' + 'X' * 246 + '"\n')
        rc, out, err = sim(tmp, ['--bas', 'wide.bas', '--input', 'LIST'])
        check('--bas: a line over 253 characters is refused (L is one byte)', rc == 2 and '253' in err, repr(err[-200:]))
        # ---- numbers on the command line (sim14500 v1.5: no strtoull) -----------------------------
        for txt, want in (('0x1F', 'after 32 clocks'), ('31', 'after 32 clocks'), ('010', 'after 8 clocks')):
            rc, out, err = sim(tmp, [], txt)
            check('number option %s is read as %s' % (txt, want.split()[1]), rc == 0 and want in err, repr(err[-120:]))
        rc, out, err = sim(tmp, [], '12x')
        check('number option: a bad digit is refused', rc == 2 and 'bad number' in err, repr(err[-120:]))
        rc, out, err = sim(tmp, [], '18446744073709551616')
        check('number option: a value above 2^64-1 is refused', rc == 2 and 'too large' in err, repr(err[-120:]))
    print('simbascheck: %s' % ('all PASS' if not fails else '%d FAILED' % fails))
    return 1 if fails else 0


if __name__ == '__main__':
    sys.exit(main())
