<!--
  Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
-->

# MC14500 Tiny BASIC Interpreter -- Architecture -- v1.2

## Changelog
- v1.2: brought up to `mcbasic.asm` v1.6 and the C assembler `asm14500.c`
  (replaces `Program.cs`): the assembler section names the optimiser (callhi,
  regs, lint) and the listing; the return-slot cells are scattered over 125-199
  (the slot-cell reassignment) with the GOTO hint at 150-153 and the paren stack
  at 200-249; `LIST` no longer uses `LP` and keeps no interpreter pointer (it ends
  the run like `END`); section 4.1 lists the fall-throughs (`isletter` into
  `ret_common`, `put` into `incip`, `dsp_sv` into `dispatch_ret`, the variable
  path of `atom0` into `atom0_ret`). Old version in `archive/ARCHITECTURE_v1.1.md`.
- v1.1: brought up to `mcbasic.asm` v1.5. `par_save`/`par_rest` and `isdigit`
  are no longer routines (each had one caller and is now inline); `IDX` holds
  an address in `IBUF`, not an index; the keyword chain in `dispatch` and the
  operator chain in `expr1` are ordered by how often they run, and `expr1`
  tests bit 5 of the character first. No other change.
- v1.0 (this revision): first draft, written against `mcbasic.asm` v1.4,
  `instructions.md` v1.8, `macros.txt` and `Program.cs` v1.1 (all current
  `main` at the time of writing). Explains the two-layer architecture (native
  MC14500 + macro assembler) and the interpreter's own internal conventions.
  No source changed.

**Scope**: this document explains *how* `mcbasic.asm` works and *why* it is
built the way it is -- the 1-bit CPU underneath, the proprietary macro assembler
on top of it, and the conventions the interpreter itself layers on top of
that (return-address slots, paging, the program store). It is a companion to
`instructions.md` (the macro/ISA reference), not a replacement: this document
explains the design decisions, `instructions.md` is the instruction-by-
instruction reference, and `mcbasic.asm`'s own header is the authority on
BASIC syntax, the error codes and the known limitations. Read in whichever
order helps, but treat the source as ground truth over this document.

---

## 1. Two layers, one program

Everything in `mcbasic.asm` is written in a **macro assembly
language**, never in raw MC14500 opcodes. A source line is one of:

- a label (`name:`) or a symbol (`name equ value`);
- a **native** MC14500 instruction (16 of them, see section 2); or
- a call to a **macro** defined in `macros.txt` (see section 3), which expands
  -- possibly through several more macros -- into native instructions.

`asm14500.c` (the assembler; `Program.cs` is its frozen C# predecessor) resolves this in four passes:

1. **Symbols** -- collect every label and `equ`.
2. **Macro expansion** -- repeatedly scan every line against every macro
   definition in `macros.txt` and replace a match with its body, substituting
   arguments, until no line matches a macro any more (a macro may expand into
   further macros).
3. **Built-in pseudo-ops** -- `ldi rr,0|1` and `sti bit,reg` are resolved
   *after* macro expansion into a real `ldc`/`ld` or `stoc`/`sto`, because
   which native instruction to emit depends on the value of an argument that
   has only just become a concrete number.
4. **Encoding** -- each remaining line is exactly one output byte:
   `(address << 4) | opcode`. Output is `<name>.bin` (raw ROM image),
   `<name>.txt` (one hex byte per line, for `$readmemh`) and `<name>.lst`
   (the listing: optimisation reports, symbol table, every statement with its
   address and size and its bytes, and a closing `Symbols:` table).

Between 2 and 4 the assembler also **optimises the native stream** (on by
default, `-noopt` turns it off): `callhi` turns a `call` into the shorter
`calllo` where RAM[255] provably already holds the high byte of the return
address, and `regs` tracks RR and `mar` through the native instructions to drop
redundant `ld 0`/`ldc 0` and to shift only the bits of `mar` that change (or clear
`mar` with `rtn` + `nopo 0`). Both repeat until the layout stops changing, since
which calls qualify depends on page boundaries. A lint warns where `sti`/`ldi dob`
need RR = 1 and RR is not provably 1. None of this appears in the source: the
interpreter assembles 2,195 bytes smaller than with `-noopt`.

So "the architecture" is really two architectures stacked: the real MC14500
hardware (section 2), and a software ISA built from it (section 3) that
`mcbasic.asm` is actually written against. Nothing above the macro layer
"knows" it is bit-serial underneath -- and almost nothing below it is visible
in the interpreter source at all.

## 2. The native layer: the MC14500 Industrial Control Unit

The MC14500 is a 1-bit CPU: every native instruction is one 8-bit ROM byte,
a 4-bit opcode and a 4-bit address, and processes exactly one bit per
instruction. The 16 opcodes (`asm14500.c`'s final encoding table) are
`nopo, ld, ldc, and, andc, or, orc, xnor, sto, stoc, ien, oen, jmp, rtn, skz,
nopf`. There is no 8-bit adder, no general register file and no stack in
hardware -- only a single one-bit result flip-flop (`rr`) and whatever is
wired to each of the 16 possible 4-bit addresses:

| Address | Name  | What it is |
|---|---|---|
| 0 | `dr`  | Destination Register -- 15-bit shift register, buffers a jump target for `jmp` |
| 1 | `mar` | Memory Address Register -- 8-bit shift register, address within the current page |
| 2 | `dob` | Data Out Buffer -- 8-bit shift register, value to store |
| 3 | `dia` | Data In A -- 8-bit shift register, read-only |
| 4 | `dib` | Data In B -- 8-bit shift register, read-only |
| 5-7 | page select | 3-bit page latch (not scratchpad RAM) |
| 8 | `zf`  | Zero flag -- a scratchpad RAM cell, not a flip-flop |
| 9 | `cf`  | Carry flag -- a scratchpad RAM cell, not a flip-flop |
| 10 | UART rx | async serial receive input |
| 11, 12, 13 | scratch | general scratch cells; 13 is also the `adc` macro's own carry bit (instructions.md flags this as a reuse trap, not spare capacity) |
| 14 | UART tx clock | software-toggled, framed by `udel`/`udeli` delay loops |
| 15 | UART tx data | serial transmit line |

Two things fall out of this that shape every routine in `mcbasic.asm`:

- **Registers are shift registers, not latches.** Loading an 8-bit value into
  `mar` or `dob`, or reading one out of `dia`/`dib`, takes one native
  instruction *per bit*, shifted in or out LSB first. A register is
  considered "used up" after being read, because the bits shifted out are
  gone and the shifted-in replacements are undefined. This is why almost
  every macro in `instructions.md` documents which register it "uses up",
  and why a value that is needed twice has to be copied (`cpy`/`tfr`) or
  re-loaded from RAM rather than re-read from the register.
- **Flags are RAM, not hardware state.** `zf`/`cf` are ordinary scratchpad
  cells at addresses 8 and 9. A macro "sets a flag" by executing a native
  `sto`/`stoc` to that address, and reads it back with a native `ld`/`ldc`.
  That is also why a routine can cheaply save and restore a flag around
  other work (`isletter` does exactly this with cell 12) -- it is just
  another memory location.

RAM itself is a flat 2 KB, but `mar` is only 8 bits, so it can only address
256 bytes at a time; the 3-bit page latch (addresses 5-7) selects which
256-byte page `mar`-based instructions see. Nothing in the native ISA knows
about "16-bit addresses" -- the page latch is entirely a convention the
macro and interpreter layers maintain (section 6).

## 3. The macro layer: a second assembler on top of the first

`macros.txt` holds nothing but macro bodies -- deliberately no comments
(its parser treats any line that is not tab-indented and non-empty as the
*start* of the next macro definition, so a comment line would be read as a
new macro header). All of the human-readable reference material --
semantics, changelog, worked examples -- lives in `instructions.md` instead.
A macro definition is a header line (`name arg1,arg2,...`) followed by
tab-indented body lines; `asm14500.c`'s macro table matches a source line
against a header by instruction name and argument count, then expands it by
substituting arguments into the body **as text**. Four substitution forms
appear in `macros.txt` and in `mcbasic.asm` itself:

- **`$a`** -- the whole argument, substituted verbatim.
- **`$a.N`** (and `$a.N!` for the inverted bit) -- bit `N` of the argument,
  evaluated once the argument has resolved to a concrete number. This is how
  an 8- or 15-bit immediate load becomes a flat list of one-bit `sti`
  (store-immediate-bit) lines -- `ldi dr,$a` is 15 `sti $a.N,dr` lines, one
  per bit, because the native layer has no way to load more than one bit at
  a time. The same mechanism builds `eqli` and the whole `_nz` arithmetic
  family out of the one-bit `ldk`/`ork`/`cmk` helpers.
- **`[inreg]`** -- a placeholder that only accepts `dia` or `dib` and resolves
  to that register's address (3 or 4). It is how a macro like `ldr
  [reg1],[reg2]` is written once and used with either source register,
  instead of two near-duplicate macros.
- **`[next]`** -- the address of the instruction immediately *after* this
  macro's own expansion, resolved at assemble time and hard-coded into the
  output bytes. This is how `call` captures a return address with no runtime
  computation at all: there is no program counter to read, so the return
  address has to be known to the assembler in advance. It is also why a
  macro invoked indirectly, from inside another macro's body rather than
  directly from a source line, gets the wrong value: `instructions.md`
  documents this as the reason `enter` inlines the call-slot write instead
  of wrapping `callb`.

Two restrictions on macro bodies -- not bugs, just what a flat text
substitution can do -- explain most of what looks unusual about
`mcbasic.asm` to someone used to a conventional macro assembler:

1. **A macro body cannot contain a label or a backward branch.** Every
   *loop* in the interpreter is therefore written out directly in
   `mcbasic.asm` as ordinary labelled native-looking code, never packaged
   into a reusable macro, even where the same handful of lines recur: the
   UART receive poll in `getline`, the digit-accumulation loop in `pnum`,
   the shift-and-add loop in `*`, the restoring-division loop in `/`, and
   every byte-at-a-time scan in `skipsp`/`skipeol`/`findline`/`fetch`'s
   callers are all hand-written, not macro calls. The serial-receive
   primitives (`rxdelh`/`rxdel`/`rxbit`) are a worked example of the same
   limit: they are one-shot bit primitives, not a "receive a byte" macro,
   because the start-bit wait loop that calls them needs a backward branch
   and has to live in the caller (`instructions.md`'s own example is
   `getline`'s `rx_wait` loop).
2. **A macro argument cannot carry arithmetic.** There is no `$a+1`. This is
   why `cpw {a},{b},{c},{d}` (word copy) takes four separate addresses
   instead of two plus an implied `+1`, and why the `rset` RAM-initialiser
   is an assembler *directive* living in `asm14500.c` rather than a macro --
   it has to parse string literals and choose a store order, neither of
   which text substitution can do.

The practical effect on `mcbasic.asm`'s own design history (its header's
"Size" notes and the `HANDOVER.md`/`speed_report.md` trail) is that almost
every "instruction" is really several to several dozen native bytes, so
trade-offs that are invisible in a normal assembly program are explicit and
load-bearing here: whether a flag is actually read again (swap in the `_nz`
sibling if not), whether a leaf is worth inlining to avoid a ~100-instruction
`call`/`return` pair, and which of two arithmetic algorithms costs fewer
*loop iterations*, because each iteration is itself dozens of one-bit native
steps.

## 4. Calling conventions: three mechanisms, chosen per routine

The MC14500 has no hardware call stack. The macro layer provides exactly two
RAM cells for it by convention (254 MSB / 255 LSB, written by `call`, read by
`return`) plus a general-purpose software-stack mechanism (`enter`/`leave`)
for routines that must be able to call themselves. `mcbasic.asm` uses three
different conventions, chosen per routine by whether it can ever be active
twice at once -- and does **not** use `enter`/`leave` at all (see the
header's v1.2 history: it used to, and dropped it for the private slots
below):

1. **Plain `call`/`return`** for leaves -- routines that make no calls of
   their own, e.g. `putc`/`putd`, `crlf`'s own calls to `putc`, `isletter`,
   `neg16`, `sub16`, `add16`, `incip`, `fetch`, `ipispe`, `put`. Their shared
   `return` is `ret_common` (`jmp ret_common`, 17 bytes instead of an inline 52);
   `isletter` is placed right in front of it and falls into it, and `put` falls
   into `incip`. In the same way the assignment store (`dsp_sv`) falls into
   `dispatch_ret` and the variable path of `atom0` into `atom0_ret`: each shared
   tail has one fall-through, given to the commonest path.
   The return address lives in the shared 254/255 pair, which is safe
   precisely because a leaf never calls anything that could overwrite it
   before it returns.
2. **Private return slots -- `calls name,H,L` / `return H,L`** for every
   non-leaf routine that is never re-entered while already running:
   `skipsp`, `pnum`, `findline`, `crlf`, `getline`, `prdig`, `prt16` and
   `dispatch` each own a reserved pair of page-0 cells (e.g. `PNUMH`/`PNUML`)
   for their return address, so a call into one of them can never clobber
   another pending return address. This is cheaper than a software stack
   purely by never needing one: a slot costs nothing at run time and about
   51-52 bytes once, against roughly 440 instructions per call for the
   `enter`+`push_ret`+`leave_ret` sequence the macro layer still offers.
3. **A hand-rolled mini software stack -- the push and pop inside `atom0`** -- for the
   single cycle of routines that genuinely can call themselves: `expr1` ->
   `getrhs` -> `atom` -> `atom0`, re-entered when `atom0` sees `(` and
   recurses into `expr1` for the parenthesised sub-expression. `at_par`
   pushes `T2` and all four of that cycle's return slots (10 bytes) onto a
   small descending stack in RAM (pointer in `SPADDR`) before the nested
   call, and pops them back after; both blocks are written out inline in
   `at_par` (they were the routines `par_save`/`par_rest` until v1.5, but
   each had a single caller, and the inline form saves 136 bytes and the
   240 instructions of two call/return sequences a `(`). Nesting is capped at 5 levels (`PDEP`,
   checked in `atom0`), which is why "parentheses nest 5 deep" is a fixed
   limit rather than "as much as free RAM allows" -- it is the one place in
   the interpreter where recursion is possible at all, and it is handled by
   hand rather than by the general software-stack macros.

## 5. Page-0 memory map

Page 0 is the interpreter's entire working set; pages 1-7 are the BASIC
program store (section 6). From `mcbasic.asm`'s own `equ` table:

| Range | Holds |
|---|---|
| 0-7 | `T0`-`T3`: four 16-bit scratch words (lo, hi), used by the expression evaluator and arithmetic routines |
| 8-9 | `IP`: interpreter pointer (page, offset) into the program store |
| 10-11 | `PE`: program-end pointer (one past the last stored line) |
| 12-13 | `LP`: a saved pointer (editor, `ASK`) |
| 14-30 | `CHAR`, `DIGIT`, `ERR`, `VAROFF`, `IOCH`, `IDX` (the `IBUF` address `getline` stores the next character at), `LZ`, `FORCE`, `TMP`, `FIRST`, `VSAVE`, `JUMP`, `BODY`, `FLN`, `MDSGN`, `MDCNT`, `PDEP` -- interpreter working cells (see each routine's own header comment for exact use) |
| 32-83 | `VARS`: the 26 BASIC variables `A`-`Z`, 2 bytes each |
| 84-124 | `IBUF`: the 40-character input line buffer (also where the startup banner is staged, see section 7) |
| 125-199 | the 24 private return-slot cells (12 slot pairs: 8 for the non-recursive non-leaf routines, section 4.2, and 4 for the recursion cycle, section 4.3), in cells chosen so that the high and low bytes differ in as few bits as possible and `return H,L` shifts less (see the `equ` block); the unused cells of the range are spare, except 149-153 below |
| 149 | `PTMP`: scratch pointer of `atom0`'s parenthesis push and pop |
| 150-153 | the GOTO hint (`HNLO/HNHI` line number, `HPLO/HPHI` header address; section 6) |
| 200-249 | the parenthesis software stack (5 levels x 10 bytes; section 4.3) |
| 250 | `SPADDR`: that stack's pointer |
| 252-255 | the `call`/`return` slot pairs (253/252 second slot, 255/254 default) |

## 6. The program store and paging

RAM is a flat 2 KB addressed as eight 256-byte pages (section 2); page 0 is
everything in section 5, and pages 1-7 (`$0100`-`$07FF`, 1,792 bytes) hold
the BASIC program's own text. A 16-bit pointer such as `IP` or `PE` is really
`{page, offset}`: its high byte doubles as the page number and is fed
through `pagr` before every `mar`-based access, which is why `fetch`,
`skipsp`, `skipeol`, `findline` and `put` all follow the same `loda
IPHI`/`lodb IPLO`/`pagr dia`/`ldr mar,dib` pattern (and restore page 0
afterwards, since `call`/`return` and the call slots must run on page 0 --
see `instructions.md`'s page rule).

A stored line is `<number lo><number hi><L><text...><CR>`, where `L` = text
length + 2 is the distance from the `L` byte to the next line's header.
This lets `findline` hop from line to line (about 960 instructions per line
skipped, versus roughly 4,000 to scan one character at a time) instead of
reading every character of every line it passes over. The **GOTO hint**
(`HNLO/HNHI`, `HPLO/HPHI`) remembers the line number and header address of
the last `GOTO` target, so a loop's back-edge starts the search there
instead of from the top of the program (`HPHI = 0` means "no hint"; it is
cleared by reset, `NEW` and any edit). The editor (`m_edit`) computes and
writes the `L` byte when a line is typed; `LIST` and the run loop both skip
the three-byte header the same way. `LIST` walks `IP` through the whole text and
ends at `PE`; since v1.6 it does not save `IP`, so it ends with `dsp_stop`'s
`IP = PE` and a `LIST` inside a running program ends the run (known limitation).

A typed numbered line can only be **appended** (a number greater than every
stored line) or used to **replace or delete the last stored line**
(`findline`'s `FLN` result distinguishes these cases); anything else is
error `!5`. This is a deliberate simplification -- it means the store never
needs to shift bytes to insert or reorder a line, at the cost of needing to
retype from an earlier point (or `NEW`) to change anything but the end.

## 7. Control flow: boot, REPL, run loop, error report

`start:` initialises the serial port and page 0 (`setup`, `page 0`), zeroes
every variable, sets `PE` to the empty-program value, then stages the
startup banner into `IBUF` with the `rset` directive and prints it by
jumping straight into `PRINT`'s string loop (`pr_str`) with `IP` pointing at
the staged text -- there is no separate "print a banner" routine; the
banner is simply fed through the statement the interpreter already has for
printing a string, which it can do because ROM cannot be read as data and
the text has to live in RAM regardless.

`main:` is the read-eval loop and never returns. It prints the prompt, reads
a line (`getline`), and looks at the first non-space character: a digit
routes to the program editor (`m_edit`); anything else is executed at once
through `dispatch`. After either path, `JUMP` (set by `GOTO`/`RUN`/`END`)
decides whether control falls back to the prompt or drops into `rl_top`, the
**run loop**: fetch and execute the next stored line, check `ERR`, and
either continue from wherever `dispatch` left `IP` (a `GOTO` or `RUN` just
executed) or skip to the following line's header (`skipeol`) and repeat.
`ipispe` (IP == PE?) is how the run loop notices it has reached the end of
the program. Any error, from any path, is reported in one place (`m_chk`):
if `ERR` is non-zero, print `!` and the code, clear `ERR`, and return to the
prompt.

## 8. Statement dispatch: the pBASIC convention

`dispatch` follows the pBASIC rule this was ported from: the **second**
character of a line decides what it is. If it is a letter, the **first**
letter is matched against one of nine keywords (`P`rint, `W`r, `I`f,
`G`oto, `R`un, `E`nd, `N`ew, `L`ist, `A`sk) and the rest of the word is
skipped over, character by character, as long as it keeps classifying as a
letter (`sw_lp`); if the second character is *not* a letter, the line is
read instead as an implicit assignment to the variable named by the first
character -- there is no `LET`. This is why `REM`, `RESET` and `RUN` are all
indistinguishable to the interpreter (all start `R`), why `NOP` runs `NEW`,
and why a keyword can be typed in full, abbreviated to two letters, or
anywhere in between, with identical effect. `IF` is a special case within
`dispatch`: a true condition loops back to `dsp_top` for its statement
instead of recursing, so nested `IF`s cost no extra call.

## 9. Expression evaluation

The grammar (decimal numbers, variables, one unary minus, parentheses
nested 5 deep, and the six binary operators `+ - * / = <`) is evaluated
**strictly left to right with no precedence** -- deliberately, since on this
CPU every extra call costs roughly 100 instructions, and a full
precedence-climbing parser would need several more routines and several
more calls per operator than the flat loop in `expr1` does. `atom0` parses a
single number, variable or parenthesised sub-expression; `atom` adds the
optional unary minus; `getrhs` consumes an operator and parses the next
atom; `expr1` is the loop that ties them together, with all six operators
inlined directly in its body (each ends `jmp ex_lp` to look for the next
operator). The loop first tests bit 5 of the next character, which every
operator has set and a CR or a letter (the usual ends of an expression) has
clear, so those skip the chain of compares; the compares themselves run in
the order `+ < * / - =`, because each one costs 29 instructions and the
first ones are met most often. `dispatch` orders its keyword compares the
same way (`P I G W A E R N L`). The parenthesis case is the one place this cycle calls itself,
handled by the mini stack in section 4.3.

Multiplication (`*`) is a shift-and-add algorithm, LSB first, that stops as
soon as no multiplier bits remain, rather than always running the full 16
steps; a negative multiplier is negated going in and the product negated
coming out (sign kept in `MDSGN`). Division (`/`) is restoring division on
the operands' magnitudes, MSB first: common factors of two between divisor
and dividend are stripped first (so `/64` needs no bit-at-a-time loop at
all), leading zero bits of the dividend are skipped before the loop proper
runs, and the result's sign is the XOR of the two operands' high bytes
(`MDSGN` reused). Both algorithms are shaped the way they are because, on
this CPU, a loop iteration is itself dozens of one-bit native instructions,
so skipping iterations the value doesn't need is worth real code and
real care (see the header's v1.4 history for the measured effect of each
step). 16-bit add and subtract are themselves built from the native layer's
one-bit `add_nz`/`adc_nz` and `sub_nz`/`suc_nz` chains (section 3) rather
than from a dedicated 16-bit adder, because there isn't one.

## 10. I/O: a bit-banged UART, not a peripheral

There is no UART instruction. Address 15 is the transmit data line and
address 14 a clock/strobe that the macro layer toggles by hand; `txi`/`txd`
(transmit an immediate byte / the byte in `dia`) are macros that emit a
start bit, each of the eight data bits framed by a clock toggle and a fixed
`udel`/`udeli` delay (7 or 8 `nop`s) for timing, and two stop-bit toggles --
a software UART, one macro call for the whole byte. Receive is the
asymmetric case forced by section 3's "no labels in a macro body" rule:
`rxdelh`/`rxdel`/`rxbit` are one-shot delay/sample primitives (`rxbit` is
one delay plus one sample of address 10 into `dob`), but the loop that
*waits* for a start bit has to be hand-written at the call site -- `getline`
polls address 10 directly, then calls `rxdelh` once and `rxbit` eight times
to land a received byte. `instructions.md` itself flags the delay counts as
uncalibrated placeholders, validated only in simulation against an
event-timed testbench, not against a real clock.

## 11. Invariants a future change must preserve

These are the conventions `mcbasic.asm`'s own header calls out as holding
across the whole source; an edit that breaks one of them will not show up
as an assembler error, only as a runtime bug on real timing or a code path
`tools/regress.sh` does not happen to exercise:

- **`mar` caching.** A bare `loda`/`lodb`/`str` (no address argument) relies
  on `mar` already holding the right value from the previous instruction;
  `tools/marlint.py` checks every such use mechanically. `call`/`enter`/
  `return` and any label reached from more than one place must not assume
  anything about `mar` on entry.
- **`expr`'s zf contract.** `expr` (and therefore `expr1`) returns with
  `zf = 1` if and only if `ERR = 0`, so every caller can branch on the error
  without a separate reload of `ERR`. `put` similarly returns `zf = 1` iff
  the program store was full. `leave_ret`, plain `return` and everything in
  between never touch `zf`, so this contract survives a `return` undisturbed.
- **`dob` survives `return`, never `call`.** `return` does not touch `dob`,
  so a value placed in `dob` before returning is still valid in the caller;
  `call` does overwrite it, so `dob` can never be used to pass a value
  *into* a routine.
- **`fetch`'s side effect.** `fetch` leaves the byte it read in both
  `RAM[CHAR]` and in `dob` (which, per the previous point, survives the
  `return`); several callers rely on the `dob` copy rather than re-reading
  `CHAR`.
- **`isletter`'s side effect.** Beyond its documented `cf` result,
  `isletter` also leaves the variable's computed address in `RAM[VAROFF]`,
  which every caller that accepts a letter relies on immediately afterward.

## 12. Where to look next

- **`instructions.md`** -- the macro/ISA reference this document assumes:
  every native instruction and macro, its inputs, outputs, clobbered
  registers and affected flags, plus the `rset` directive and its own
  changelog.
- **`macros.txt`** -- the macro bodies themselves (no comments possible; see
  section 3).
- **`asm14500.c`** -- the assembler (`Program.cs` is the frozen C# one);
  `BASIC/tools/simulator_and_assembler.md` is the usage guide (build, run,
  source format, output files) and `instructions.md` documents its options.
- **`mcbasic.asm`'s own header** -- BASIC syntax, the expression grammar,
  every known limitation, the error codes, and the full version history
  with measured size/speed deltas for each optimisation pass.
- **`HANDOVER.md`, `size_report.md`, `speed_report.md`** -- project status,
  and the detailed before/after numbers behind the header's history entries.
- **`tools/regress.sh`** (22+ hardware-model regression programs),
  **`tools/macrocheck.py`** (exhaustive equivalence checks for the `_nz`
  macro family), **`tools/marlint.py`** (the `mar`-caching check from
  section 11), **`tools/rsetcheck.py`** (the `rset` directive) and
  **`tools/fuzz_interp.py`** (differential fuzzing between interpreter
  versions) -- the validation this design relies on instead of a type
  system or a conventional debugger.
