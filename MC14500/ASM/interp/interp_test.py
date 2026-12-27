#!/usr/bin/env python3
# Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
# interp_test.py -- v1.14
# Usage:
#   python3 interp_test.py [set] rx       serial input as hex (for +rxhex=)
#   python3 interp_test.py [set] expect   expected serial output as hex bytes
#   python3 interp_test.py [set] text     expected transcript as text
# set = imm (default: immediate-mode statements), prog (program store, RUN,
# GOTO, IF, LIST ...), hint (the GOTO hint of mcbasic v1.4), arith (* / < operators), paren (parentheses), ask (ASK), stress (deepest nesting; stack depth check), oom (store nearly full) and show (showcase.bas): the
# last two need the demo build (mk_demo.py) and the RAM image from
# `python3 interp_test.py <set> ram`.
#   python3 interp_test.py <set> ram   print the +ram= preload image (only for
#                                      sets that preload a program or sentinels)
#   python3 interp_test.py stress check <file>   check a +ramdump= file taken
#                                      after the stress run (see below)
# The expected transcript comes from an independent Python model of the
# interpreter's documented behaviour (mcbasic.asm header), not from the
# MC14500 code. tools/regress.sh feeds `rx` to the simulator (+rxhex=) and
# compares the +hex output with `expect`.
#
# Model summary: the banner BANNER + CR LF after reset, then prompt "> ", the typed line is echoed (first 40 characters
# only) and ended with CR LF; a line whose first non-space character is a
# digit is a program line (edit), anything else is a statement run at once.
# An error prints CR LF "!" code CR LF and stops a running program.
#
# History:
#   v1.14 -- banner V1.7 (mcbasic v1.7: assembler pass, no behaviour change). Old version in archive/.
#   v1.13 -- banner V1.6 and LIST of mcbasic v1.6: LIST does not save the interpreter
#           pointer, so a LIST inside a running program ends the run like END (a
#           KNOWN LIMITATION of the interpreter). The prog case "10 LIST ..." is
#           replaced by a program with "IF A LIST" and a final LIST (A=0 runs on to the
#           end, A=1 stops at the LIST); the +rxhex input is 1,020 of the 1,024 bytes
#           the Verilator testbench takes. Old version in archive/interp_test_v1.12.py.
#   v1.12 -- banner V1.5 (mcbasic v1.5; the model is otherwise unchanged: that
#           release changed no behaviour, only speed and size).
#   v1.11 -- banner V1.4; stored line format of mcbasic v1.4: [number lo, number hi, L, text, CR]
#           with L = len(text) + 2 (the distance from the L byte to the next line).
#           ram_image writes the L byte, the store model charges len + 4 bytes a
#           line, and the oom set is re-derived for the 4-byte overhead (same 16
#           bytes free, same layout trick: see OOM_PRELOAD). The stress sentinels
#           start at SENT_LO = 154 (page-0 cells 150-153 are the GOTO hint of
#           v1.4). New set hint: GOTO-hint cases (repeat, nearer and farther
#           targets; edits and NEW after a GOTO; a separate set because the
#           Verilator testbench takes at most 1024 input bytes and prog is at 1,015).
#   v1.10 -- banner V1.3 (mcbasic v1.3; the model is otherwise unchanged).
#   v1.9 -- the stress sentinels start at SENT_LO = 150 (page-0 cells 125-149 are
#           the interpreter's return slots and parenthesis scratch).
#   v1.8 -- banner V1.2; the stress sentinels start at SENT_LO = 145 (page-0 cells
#           125-144 are the interpreter's private return slots).
#   v1.7 -- the transcript starts with the banner "MC14500 pBASIC V1.1" + CR LF
#           (mcbasic v1.1 prints it after reset); BANNER is the one place to edit.
#   v1.6 -- ASK <var> (model of mcbasic v0.5): the model keeps the queue of
#           typed lines, so ASK takes the next typed line; set ask; the
#           showcase answers its ASK with '12'.
#   v1.0 -- initial version (step 7c): immediate mode.
#   v1.1 -- program store model (append / replace last / delete, !5 and !3),
#           IF GOTO RUN END NEW LIST, run loop; case sets imm and prog.
#   v1.5 -- set stress and `check <ramdump>` (stack stays above the spare area).
#   v1.4 -- parentheses (nest 5 deep), set paren (model of mcbasic v0.4).
#   v1.3 -- operators * / < and error '2'; an expression stops at its first
#           error (model of mcbasic v0.3); set arith.
#   v1.2 -- sets oom (store-full behaviour) and show (the showcase program),
#           both from preloaded RAM, plus a `ram` mode (RAM image generator
#           for tb.v +ram=).
import sys

M = 0xFFFF
BANNER = "MC14500 pBASIC V1.7"   # printed by mcbasic.asm after reset; keep in step
STORE = 1792          # bytes of program store (pages 1-7)

IMM = [
    "A=5+3", "PRINT A", "B=A-10", "PRINT B", "PRINT A;B", 'PRINT "A=";A;" B=";B',
    "PRINT 0", "PRINT 12345", "PRINT -12345", "PRINT 32767", "PRINT 32767+1",
    "PRINT 65535", "PRINT 40000", "PRINT 100", "PRINT 10", "PRINT 1;2;3",
    "PRINT 7-7", "Z=A=8", "PRINT Z", "A = 1 + 2", "PRINT A", 'PRINT "X";',
    "WR 72", "WR 105", "PRINT", "", "  PRINT  Q", "5=3", "A 5", "A=+", "PRINT A",
    'PRINT "abc', 'PRINT "A";+', "print a", "PRINT -A", "A=A-1", "PRINT A;",
    "PRINT 9;", "GOTO 10", "LIST",
    "X" * 45,
    "Y=30000+30000", "PRINT Y", "PRINT Y=-5536", "PRINT 99999",
    'PRINT "Q"; Z; "R"',
    "IF 1 X=5", "PRINT X", "IF 0 X=6", "PRINT X", "IF Z PRINT \"T\"", "IF 1",
    "IF 256 PRINT 1", "IF 255 PRINT 2", "IF -256 PRINT 3", "IF 0 PRINT 4",
    "IF +", "IF 1 +", "N=3", "NEW", "END", "RUN", "BAD", "E", "REM",
]

PROG = [
    '10 PRINT "HI"', "20 A=3", "30 IF A=0 GOTO 70", "40 PRINT A;", "50 A=A-1",
    "60 GOTO 30", "70 PRINT", "80 END", "LIST", "RUN",
    '80 PRINT "BYE"', "RUN", "80", "LIST", "75", "5 PRINT 1", "30 PRINT 2",
    "32768 X", "99999 X", "70", "RUN", "PRINT A",
    "NEW", "LIST", "RUN",
    '0 PRINT "Z"', "10    PRINT   5", "20 IF 1 IF 0 PRINT 9",
    "30 IF 1 IF 1 PRINT 8", "40 IF 0 PRINT 7", "50 PRINT 6", "  60   X=2", "LIST",
    "RUN", "PRINT X",
    "NEW", "10 A=A+1", "20 PRINT A;", "30 IF A=3 END", "40 RUN",
    '50 PRINT "NOTREACHED"', "RUN", "PRINT",
    "NEW", "A=0", "10 IF A LIST", '20 PRINT "Y"', "30 LIST", "RUN", "A=1", "RUN", "LIST",
    "NEW", '10 PRINT "A"', '20 PRINT "B"', '30 PRINT "C"', "GOTO 20", "GOTO 15",
    "GOTO 5+5+10+10", "END", "GOTO -1", "GOTO 65546",
    "40 B=2", "50 IF B=2 GOTO 25", "RUN", "20 GOTO 10", "20 GOTO 10 PRINT 3", "LIST",
    "10", "LIST", "20", "LIST", "30", "LIST", "10", "NEW", "7", "LIST",
    '1 PRINT "' + "ABCDEFGHIJ" * 4, "LIST", "RUN", "3 +", "RUN", "4 WR 65", "5 R",
    "6 Z=Z+1", "RUN", "NEW", "RUN",
    '10 PRINT "LONGER LINE"', '20 PRINT "ALSO LONG TEXT HERE"', "20 B=1", "LIST", "RUN",
    '20 PRINT "AGAIN A LONG LINE"', "LIST", "30 END", "RUN",
    "NEW", "10 A=1", "20 A=2", "30 A=3", "25 A=9", "LIST", "15 A=8", "LIST",
    "NEW", '266 PRINT "H"', "GOTO 10", "GOTO 266", "GOTO 522", "GOTO 10+256", "LIST",
    '300 PRINT "J"', "GOTO 300", "GOTO 44", "GOTO 300-256",
]

# hint: GOTO hint (mcbasic v1.4 remembers the last GOTO target): repeats, nearer and
# farther targets, and edits / NEW after a GOTO must not leave a stale hint. A
# separate set because the Verilator testbench takes at most 1024 input bytes.
HINT = [
    "NEW", "10 PRINT 1", "20 PRINT 2", "30 PRINT 3", "40 PRINT 4",
    "GOTO 30", "GOTO 30", "GOTO 40", "GOTO 20", "GOTO 40", "GOTO 10", "GOTO 25", "GOTO 41",
    "GOTO 30", "50 PRINT 5", "GOTO 50", "GOTO 30", "50 PRINT 55555", "GOTO 50", "50", "GOTO 50",
    "GOTO 40", "40 PRINT 44", "GOTO 40", "GOTO 30", "40", "GOTO 40", "GOTO 30",
    "NEW", "5 PRINT 666666", "10 PRINT 7", "30 PRINT 8", "GOTO 30", "GOTO 10", "GOTO 5",
    "NEW", "5 PRINT 9", "7 PRINT 1", "9 PRINT 2", "GOTO 9", "GOTO 7", "GOTO 9", "NEW",
    "300 PRINT 3", "301 PRINT 4", "GOTO 301", "GOTO 300", "GOTO 301", "GOTO 300-256",
    "NEW", "10 PRINT 1", "20 PRINT 2", "30 PRINT 3", "40 PRINT 4", "GOTO 40",
    "40", "30", "20", "50 PRINT 5", "GOTO 50", "GOTO 10",       # hint beyond the new end
    "NEW", "10 PRINT 1", "20 PRINT 2", "30 PRINT 3", "40 PRINT 4", "GOTO 40",
    "40", "30", "20", "25 PRINT 123456789012345", "GOTO 25", "GOTO 10",   # hint inside a new line
]
# oom: the store is preloaded (by the testbench, +ram=) with 42 lines filling
# $0100-$07EF exactly (PE = $07F0, 16 bytes free; a line takes len + 4 bytes).
# Line 6 is sized so that the line after it starts at $01F0, whose low byte
# equals PE's (end-of-program test must compare both bytes).
def _fill(n, size):
    return ("LINE%02d " % n + "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")[:size]
OOM_PRELOAD = [[n, _fill(n, 40)] for n in range(1, 6)]
OOM_PRELOAD.append([6, _fill(6, 16)])
OOM_PRELOAD += [[n, _fill(n, 39)] for n in range(7, 41)]
OOM_PRELOAD.append([41, _fill(41, 38)])
OOM_PRELOAD.append([42, "LAST LINE" + "-" * 19])
OOM = [
    "50 1234567890123",         # 13 characters = 17 bytes > 16 free: !3
    "50 123456789012",          # 12 characters = 16 bytes: fits exactly, store full ($0800)
    "60 X",                     # full: !3
    "70",                       # deleting a line that is not there: nothing
    "50 A",                     # replace the last line with a shorter one (5 bytes: 11 free)
    "55 12345678",              # 8 characters = 12 bytes > 11 free: !3
    "55 1234567",               # 7 characters = 11 bytes: fits exactly
    "LIST",
    '42 PRINT "BACK"',          # below the last line: !5
    "55 PRINT 1234567890123456789012345678901234",  # replace last, longer: !3, 55 lost
    "50 B",                     # 50 < ... line 55 is gone, 50 is the last: replace
    "60 A=1", "GOTO 60", "PRINT A", "LIST",
]
# show: the built-in showcase program (showcase.bas, next to this file) is
# preloaded into RAM by the testbench; the typed lines list and run it.
def _load_showcase():
    import os
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "showcase.bas")
    prog = []
    for raw in open(path).read().split("\n"):
        if raw.strip():
            num, text = raw.split(" ", 1)
            prog.append([int(num), text])
    return prog
SHOW = ["LIST", "RUN", "12", "PRINT N+K+X", "130 PRINT B", "PRINT P;D;Q;R"]
ARITH = [
    "PRINT 7*6", "PRINT 0*5", "PRINT 5*0", "PRINT 1*1", "PRINT 100*100", "PRINT 200*200",
    "PRINT 256*256", "PRINT 181*181", "PRINT -3*4", "PRINT 3*-4", "PRINT -3*-4",
    "PRINT 32767*2", "PRINT 255*255", "PRINT 257*255", "PRINT 12345*5", "PRINT 2*16384",
    "PRINT 1/1", "PRINT 7/2", "PRINT -7/2", "PRINT 7/-2", "PRINT -7/-2", "PRINT 0/5",
    "PRINT 100/7", "PRINT 32767/1", "PRINT 32767/32767", "PRINT 1/32767",
    "PRINT 32768/1", "PRINT 32768/-1", "PRINT 32768/32768", "PRINT 40000/200",
    "PRINT 65535/2", "PRINT 30000/256", "PRINT 256/256", "PRINT 255/256",
    "PRINT 1000/10/10", "PRINT 12345/123", "PRINT 65280/255", "PRINT 4096/16",
    "PRINT 1/0", "PRINT 0/0", "PRINT 5/0+", "PRINT +1/0", "PRINT 1/0/0", "A=7", "A=1/0",
    "PRINT A",
    "PRINT 2+3*4", "PRINT 10-2*3", "PRINT 100/7*7", "PRINT 7*6=42", "PRINT 100-100/10*10",
    "X=6", "Y=7", "PRINT X*Y", "Z=X*Y", "PRINT Z/X;Z/Y;Z/Z", "PRINT Z-Z/4*4",
    "PRINT 1<2", "PRINT 2<1", "PRINT 1<1", "PRINT -1<1", "PRINT 1<-1", "PRINT -2<-1",
    "PRINT -1<-2", "A=32767", "B=32768", "PRINT A<B", "PRINT B<A", "PRINT B<B",
    "PRINT 0<A", "PRINT 255<256", "PRINT 256<255", "PRINT 65535<0",
    "IF A<B PRINT 1", "IF B<A PRINT 2", "IF 3<4 PRINT 3<4", "PRINT 1<2<3", "PRINT 3<2<1",
    "PRINT 5*", "PRINT 5/", "PRINT 5<", "WR 6*11", "WR 7*9+2", "PRINT 2*3;4*5",
]

PAREN = [
    "PRINT (1)", "PRINT (1+2)*3", "PRINT 2*(3+4)", "PRINT 2+(3*4)", "PRINT (2+3)*(4+5)",
    "PRINT ((1))", "PRINT (((((1)))))", "PRINT ((((((1))))))", "PRINT -(2+3)",
    "PRINT 10-(2+3)", "PRINT 100/(2+3)", "PRINT 100/(5-5)", "PRINT (1", "PRINT (1+2",
    "PRINT 1)", "PRINT ()", "PRINT (+)", "PRINT 5*(", "A=3", "B=4", "PRINT (A+B)*(A-B)",
    "PRINT (A<B)*10", "PRINT (A=3)+(B=4)", "PRINT A*(B+(A*(B+1)))",
    "PRINT (1+2)*(3+4)*(5+6)", "PRINT 2*(3+4*(5+6))", "PRINT 1+(2+(3+(4+(5+6))))",
    "PRINT 100-(7*(2+1))", "PRINT 1*(2+3*(4+5*(6+7)))", "PRINT 9-(8-(7-(6-(5-4))))",
    "IF (A<B) PRINT 1", "IF (A=B) PRINT 2", "IF (A<B)*(B<5) PRINT 3", "WR (7*9)+2",
    "PRINT (3)(4)", "A=(B+1)*2", "PRINT A", "PRINT 1+(2", "PRINT 7*(-3)", "PRINT (-3)*(-3)",
    "PRINT 2*(3)+(4)", "PRINT 1+(2/0)", "PRINT (1/0)+(+)", "PRINT (  5  )", "PRINT (1+2 )*3",
    "PRINT ((1+2)*(3+4))+((5+6)*(7+8))", "PRINT (((((7)))))*(((((6)))))",
    "PRINT 1+((((((1))))))", "PRINT (1)+(2)+(3)+(4)+(5)+(6)+(7)", "PRINT 99-(1", "X=(1", "PRINT X", "X=(1)", "PRINT X;(2)", "PRINT 3;(4)*5",
]

# stress: the deepest call nesting the grammar allows (IF chains, 5 levels of
# parentheses with pending operands, large literals). The run starts from a
# RAM image with 0xA5 in page-0 bytes 125-249 (spare area and stack); `check`
# then verifies from the +ramdump= file that the spare area 125-153 was never
# touched, i.e. the 96-byte stack (154-249) did not overflow into IBUF.
STRESS = [
    "IF 1 IF 1 IF 1 IF 1 PRINT (((((1)))))",
    "IF 1 IF 1 A=1+(1+(1+(1+(1+(1+65535)))))",
    "A=1+(1+(1+(1+(1+(1+65535)))))",
    "IF 1 IF 1 IF 1 IF 1 IF 1 IF 1 IF 1 IF 1 PRINT 5",
    "PRINT A",
    "IF 1 IF 1 IF 1 PRINT 1*(2+3*(4+5*(6+7*(8+9))))",
    "PRINT 1+(2+(3+(4+(5+65535))))",
    "IF 1 PRINT 65535/(65535/(65535/(1+1)))",
]
ASK = [
    "ASK A", "42", "PRINT A",
    "ASK B", "A+1", "PRINT B",
    "ASK C", "-5*(2+3)", "PRINT C",
    "ASK D", "  7 ", "PRINT D",
    "ASK 5", "PRINT 1",                  # !4: nothing is read, the next line runs
    "ASK", "PRINT 2",
    "ask a", "PRINT 3",
    "ASK D", "+", "PRINT D",             # bad line: !0, D unchanged
    "ASK D", "", "PRINT D",              # empty line: !0
    "ASK D", "1/0", "PRINT D",           # !2
    "ASK E", "1+1+1+1+1+1+1+1+1+1+1+1+1+1+1+1+1+1+1+1+1+1+1+1+1+1", "PRINT E",
    "AS F", "99", "PRINT F",             # keyword matched by its first letter
    "ASKF", "98", "PRINT F",             # all letters are the keyword: !4
    "ASK  Z", "Z+1", "PRINT Z",
    "IF 1 ASK G", "9", "PRINT G",
    "IF 0 ASK G", "PRINT G",             # not run: nothing is read
    "A=3", "PRINT A",                    # still an assignment
    '10 PRINT "N=";', "20 ASK N", "30 PRINT N*2", "40 IF N GOTO 10", "50 END",
    "RUN", "5", "7", "0",
    "RUN", "+",                          # !0 stops the run
    "PRINT N",
    "ASK H", "5", "ASK H", "H*H", "PRINT H",
    "WR 65",
]
STACK_LIMIT = 154      # lowest address the stack may reach
SENT_LO = 154          # sentinel band 154..249 = the stack (125-148 return slots, 149 scratch, 150-153 GOTO hint)
SETS = {"imm": IMM, "prog": PROG, "hint": HINT, "oom": OOM, "show": SHOW, "arith": ARITH, "ask": ASK, "paren": PAREN,
        "stress": STRESS}
PRELOADS = {"oom": OOM_PRELOAD, "show": _load_showcase()}


def ram_image(prog):
    """+ram= image (logical order): program lines from $0100 ([lo, hi, L, text, CR]), PE at 10/11."""
    img = {}
    a = 0x100
    for n, t in prog:
        for byte in [n & 255, n >> 8, len(t) + 2] + [ord(c) for c in t] + [13]:
            img[a] = byte
            a += 1
    img[10], img[11] = a & 255, a >> 8
    lines = []
    for addr in sorted(img):
        lines.append("@%04X %02X" % (addr, img[addr]))
    return "\n".join(lines) + "\n"


def signed(v):
    return v - 0x10000 if v & 0x8000 else v


class Interp:
    def __init__(self, prog=None):
        self.var = {chr(65 + k): 0 for k in range(26)}
        self.prog = [list(p) for p in (prog or [])]   # [number, text]
        self.out = []
        self.depth = 0
        self.inq = []                  # typed lines not yet consumed

    # ---- helpers on the text of one line (b ends with '\r') ----
    @staticmethod
    def letter(c):
        return 'A' <= c <= 'Z'

    @staticmethod
    def skip(b, i):
        while b[i] == ' ':
            i += 1
        return i

    def atom0(self, b, i):
        i = self.skip(b, i)
        c = b[i]
        if c == '(':
            if self.depth >= 5:
                return 0, i, '0'
            self.depth += 1
            v, i, e = self.expr1(b, i + 1)
            self.depth -= 1
            i = self.skip(b, i)
            if b[i] == ')':
                return v, i + 1, e
            return v, i, e or '0'
        if '0' <= c <= '9':
            v = 0
            while '0' <= b[i] <= '9':
                v = (v * 10 + int(b[i])) & M
                i += 1
            return v, i, ''
        if self.letter(c):
            return self.var[c], i + 1, ''
        return 0, i, '0'

    def atom(self, b, i):
        i = self.skip(b, i)
        if b[i] == '-':
            v, i, e = self.atom0(b, i + 1)
            return (-v) & M, i, e
        return self.atom0(b, i)

    def expr(self, b, i):
        self.depth = 0
        return self.expr1(b, i)

    def expr1(self, b, i):
        acc, i, err = self.atom(b, i)
        while True:
            if err:
                return acc, i, err               # stops at the first error
            i = self.skip(b, i)
            c = b[i]
            if c not in '+-=*/<':
                return acc, i, err
            r, i, e = self.atom(b, i + 1)
            if e:
                return acc, i, e
            if c == '+':
                acc = (acc + r) & M
            elif c == '-':
                acc = (acc - r) & M
            elif c == '=':
                acc = M if acc == r else 0
            elif c == '*':
                acc = (acc * r) & M
            elif c == '<':
                acc = M if signed(acc) < signed(r) else 0
            else:                                # '/': truncate toward zero
                if r == 0:
                    return 0, i, '2'
                q = abs(signed(acc)) // abs(signed(r))
                if (signed(acc) < 0) != (signed(r) < 0):
                    q = -q
                acc = q & M

    def emit(self, s):
        self.out.append(s)

    def do_print(self, b, i):
        while True:
            i = self.skip(b, i)
            c = b[i]
            if c == '\r':
                self.emit('\r\n')
                return ''
            if c == '"':
                i += 1
                while True:
                    c = b[i]
                    if c == '"':
                        i += 1
                        break
                    if c == '\r':
                        self.emit('\r\n')
                        return ''
                    self.emit(c)
                    i += 1
            else:
                v, i, e = self.expr(b, i)
                if e:
                    return e
                self.emit(str(signed(v)))
            i = self.skip(b, i)
            if b[i] != ';':
                self.emit('\r\n')
                return ''
            i = self.skip(b, i + 1)
            if b[i] == '\r':
                return ''

    # ---- one statement: returns (error, control) ----
    # control: None | ('goto', index) | ('end',)
    def statement(self, b, i=0):
        i = self.skip(b, i)
        if b[i] == '\r':
            return '', None
        first = b[i]
        i += 1
        if self.letter(b[i]):                    # keyword, by first letter only
            while self.letter(b[i]):
                i += 1
            if first == 'P':
                return self.do_print(b, i), None
            if first == 'W':
                v, i, e = self.expr(b, i)
                if e:
                    return e, None
                self.emit(chr(v & 255))
                return '', None
            if first == 'I':
                v, i, e = self.expr(b, i)
                if e:
                    return e, None
                if v == 0:
                    return '', None
                return self.statement(b, i)
            if first == 'G':
                v, i, e = self.expr(b, i)
                if e:
                    return e, None
                for k, (n, _) in enumerate(self.prog):
                    if n == v:
                        return '', ('goto', k)
                return '1', None
            if first == 'R':
                return '', ('goto', 0)
            if first == 'E':
                return '', ('end',)
            if first == 'N':
                self.prog = []
                return '', ('end',)
            if first == 'L':
                for n, t in self.prog:
                    self.emit('%d %s\r\n' % (n, t))
                return '', ('end',)              # LIST keeps no interpreter pointer: the run ends
            if first == 'A':                     # ASK <var>
                i = self.skip(b, i)
                if not self.letter(b[i]):
                    return '4', None
                name = b[i]
                typed = self.inq.pop(0)[:40]     # getline: echoed, then CR LF
                self.emit(typed + '\r\n')
                v, _, e = self.expr(typed + '\r', 0)
                if e:
                    return e, None
                self.var[name] = v
                return '', None
            return '0', None
        if not self.letter(first):               # implicit assignment
            return '4', None
        i = self.skip(b, i)
        if b[i] != '=':
            return '4', None
        v, i, e = self.expr(b, i + 1)
        if e:
            return e, None
        self.var[first] = v
        return '', None

    def run(self, k):
        while k < len(self.prog):
            err, ctl = self.statement(self.prog[k][1] + '\r')
            if err:
                return err
            if ctl is None:
                k += 1
            elif ctl[0] == 'goto':
                k = ctl[1]
            else:
                return ''
        return ''

    def edit(self, b, i):
        num = 0
        while '0' <= b[i] <= '9':
            num = (num * 10 + int(b[i])) & M
            i += 1
        if num & 0x8000:
            return '5'
        i = self.skip(b, i)
        text = b[i:-1]
        last = self.prog[-1][0] if self.prog else -1
        if num < last:
            return '5'
        if num == last:
            self.prog.pop()                      # the old last line is gone
        if text == '':
            return ''
        used = sum(len(t) + 4 for _, t in self.prog)
        if used + len(text) + 4 > STORE:
            return '3'
        self.prog.append([num, text])
        return ''

    def line(self, typed):
        typed = typed[:40]
        self.emit('> ' + typed + '\r\n')
        b = typed + '\r'
        i = self.skip(b, 0)
        if '0' <= b[i] <= '9':
            err = self.edit(b, i)
        else:
            err, ctl = self.statement(b)
            if not err and ctl is not None:
                if ctl[0] == 'goto':
                    err = self.run(ctl[1])
        if err:
            self.emit('\r\n!' + err + '\r\n')


def model(lines, prog=None):
    m = Interp(prog)
    m.inq = list(lines)
    m.emit(BANNER + '\r\n')
    while m.inq:
        m.line(m.inq.pop(0))
    m.emit('> ')
    return ''.join(m.out)


if __name__ == "__main__":
    args = sys.argv[1:]
    which = args.pop(0) if args and args[0] in SETS else "imm"
    what = args[0] if args else "text"
    lines = SETS[which]
    pre = PRELOADS.get(which)
    if what == "ram" and which == "stress":
        sys.stdout.write("".join("@%04X A5\n" % a for a in range(SENT_LO, 250)))
    elif what == "check":
        d = [int(x, 16) for x in open(args[1]).read().split()]
        low = min([a for a in range(SENT_LO, 250) if d[a] != 0xA5] or [250])
        ok = len(d) == 2048 and low >= STACK_LIMIT
        print("%s stack reached %d (limit %d), depth %d of %d bytes" %
              ("PASS" if ok else "FAIL", low, STACK_LIMIT, 250 - low, 250 - STACK_LIMIT))
        sys.exit(0 if ok else 1)
    elif what == "ram":
        sys.stdout.write(ram_image(pre))
    elif what == "rx":
        print(''.join('%02x' % ord(c) for c in ''.join(l + '\r' for l in lines)))
    elif what == "expect":
        print(' '.join('%02x' % ord(c) for c in model(lines, pre)))
    else:
        sys.stdout.write(model(lines, pre).replace('\r', '\\r').replace('\n', '\\n\n'))
        print()
