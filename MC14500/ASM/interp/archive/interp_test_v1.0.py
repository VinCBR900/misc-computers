#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# interp_test.py -- v1.0
# Usage:
#   python3 interp_test.py rx        print the serial input as hex (for +rxhex=)
#   python3 interp_test.py expect    print the expected serial output as hex bytes
#   python3 interp_test.py text      print the expected transcript as text
# The expected transcript comes from an independent Python model of the
# interpreter's documented behaviour (mcbasic.asm header), not from the 6502
# or the MC14500 code. tools/regress.sh feeds `rx` to the simulator
# (+rxhex=) and compares the +hex output with `expect`.
#
# Model summary: prompt "> ", the typed line is echoed (first 40 characters
# only) and ended with CR LF; the statement runs; an error then prints
# CR LF "!" code CR LF. Statements: <var>=<expr>, PRINT, WR (see mcbasic.asm).
#
# History:
#   v1.0 -- initial version (step 7c).
import sys

M = 0xFFFF
LINES = [
    "A=5+3", "PRINT A", "B=A-10", "PRINT B", "PRINT A;B", 'PRINT "A=";A;" B=";B',
    "PRINT 0", "PRINT 12345", "PRINT -12345", "PRINT 32767", "PRINT 32767+1",
    "PRINT 65535", "PRINT 40000", "PRINT 100", "PRINT 10", "PRINT 1;2;3",
    "PRINT 7-7", "Z=A=8", "PRINT Z", "A = 1 + 2", "PRINT A", 'PRINT "X";',
    "WR 72", "WR 105", "PRINT", "", "  PRINT  Q", "5=3", "A 5", "A=+", "PRINT A",
    'PRINT "abc', 'PRINT "A";+', "print a", "PRINT -A", "A=A-1", "PRINT A;",
    "PRINT 9;", "GOTO 10",
    "X" * 45,
    "Y=30000+30000", "PRINT Y", "PRINT Y=-5536", "PRINT 99999",
    'PRINT "Q"; Z; "R"',
]


def signed(v):
    return v - 0x10000 if v & 0x8000 else v


def model(lines):
    out = []
    var = {chr(65 + k): 0 for k in range(26)}

    def letter(c):
        return 'A' <= c <= 'Z'

    def skip(b, i):
        while b[i] == ' ':
            i += 1
        return i

    def atom0(b, i):
        i = skip(b, i)
        c = b[i]
        if '0' <= c <= '9':
            v = 0
            while '0' <= b[i] <= '9':
                v = (v * 10 + int(b[i])) & M
                i += 1
            return v, i, ''
        if letter(c):
            return var[c], i + 1, ''
        return 0, i, '0'

    def atom(b, i):
        i = skip(b, i)
        if b[i] == '-':
            v, i, e = atom0(b, i + 1)
            return (-v) & M, i, e
        return atom0(b, i)

    def expr(b, i):
        acc, i, err = atom(b, i)
        while True:
            i = skip(b, i)
            c = b[i]
            if c not in '+-=':
                return acc, i, err
            r, i, e = atom(b, i + 1)
            err = err or e
            if c == '+':
                acc = (acc + r) & M
            elif c == '-':
                acc = (acc - r) & M
            else:
                acc = M if acc == r else 0

    def do_print(b, i):
        s = ''
        while True:
            i = skip(b, i)
            c = b[i]
            if c == '\r':
                return s + '\r\n', ''
            if c == '"':
                i += 1
                while True:
                    c = b[i]
                    if c == '"':
                        i += 1
                        break
                    if c == '\r':
                        return s + '\r\n', ''
                    s += c
                    i += 1
            else:
                v, i, e = expr(b, i)
                if e:
                    return s, e
                s += str(signed(v))
            i = skip(b, i)
            if b[i] != ';':
                return s + '\r\n', ''
            i = skip(b, i + 1)
            if b[i] == '\r':
                return s, ''

    def statement(b):
        i = skip(b, 0)
        if b[i] == '\r':
            return '', ''
        first = b[i]
        i += 1
        if letter(b[i]):                       # keyword, by first letter only
            if first not in 'PW':
                return '', '0'
            while letter(b[i]):
                i += 1
            if first == 'P':
                return do_print(b, i)
            v, i, e = expr(b, i)               # WR
            return ('', e) if e else (chr(v & 255), '')
        if not letter(first):                  # implicit assignment
            return '', '4'
        i = skip(b, i)
        if b[i] != '=':
            return '', '4'
        v, i, e = expr(b, i + 1)
        if e:
            return '', e
        var[first] = v
        return '', ''

    for line in lines:
        typed = line[:40]
        out.append('> ' + typed + '\r\n')
        text, err = statement(typed + '\r')
        out.append(text)
        if err:
            out.append('\r\n!' + err + '\r\n')
    out.append('> ')
    return ''.join(out)


if __name__ == "__main__":
    what = sys.argv[1] if len(sys.argv) > 1 else "text"
    if what == "rx":
        print(''.join('%02x' % ord(c) for c in ''.join(l + '\r' for l in LINES)))
    elif what == "expect":
        print(' '.join('%02x' % ord(c) for c in model(LINES)))
    else:
        sys.stdout.write(model(LINES).replace('\r', '\\r').replace('\n', '\\n\n'))
        print()
