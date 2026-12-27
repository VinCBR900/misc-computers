<!--
  Copyright (c) 2023 Tholin (89Mods), licensed under the MIT License, see LICENSE
  Modifications Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
-->

# Macro / ISA documentation -- v1.12

## Changelog
- v1.12 (this revision): documentation only. "Skipped instructions and RTN" now carries the
  measured results (the model with the datasheet's RTN skip passes all 29 regress tests; no
  `skz` or `rtn` site in `mcbasic.bin` skips an instruction on ports 1 to 4) and points to
  `VerilogImpl/computer/ARCHITECTURE.md` v1.1 for the full list of differences between the
  chip, the model and the KiCad sheet. The statement that the assembler does not use `rtn`
  was stale and is corrected. Old version in `archive/instructions_pre_hwdiff.md`.
- v1.11: assembler `asm14500.c` v1.1. New optimisation `dr` (partial
  `ldi dr` loads, switch `-nodr`) and `callhi` for the private return slots: new macro
  `callslo [addr],{msb},{lsb}` (`calls` without the high-byte store, 34 bytes; the assembler
  chooses it by itself). Optimisation rounds 60 -> 80. Section "Optimisations" and the
  listing example updated; `interp/mcbasic.asm` v1.7 is 19,668 bytes. Previous text
  archived as `archive/instructions_pre_dr.md`.
- v1.10: the assembler is now the single-file C program
  `asm14500.c` (v1.0; gcc, clang or tcc, no mono). New section "The assembler
  (asm14500)": options, the optimisations `callhi` and `regs`, the register-state
  lint, the listing with its symbol table. New macro `calllo [addr]` (the low half of
  `call`, 34 bytes) and `call` now stores the low-address block first (same size, 51
  bytes, lets the second `mar` load shift fewer bits). `rtn` is now used by the
  assembler (`rtn` + `nopo 0` clears `mar`, see "Skipped instructions and RTN").
  Previous text archived as `archive/instructions_pre_asm14500.md`; the macro file
  before `calllo` is in git history (`call` assembles to the same size).
  `Program.cs` (v1.1) is no longer maintained; the optimising C# draft the C program
  was ported from is `archive/Program_v1.2.cs.txt`.
- v1.9: documentation only. New section "Skipped instructions
  and RTN" (side effects of skipped instructions; `rtn` does not skip in the
  models); `dr` width corrected to 16 bits (15 used by the program counter).
- v1.8: new assembler directive `rset <addr>=<value>[, ...]`
  (assembler v1.1, `Program.cs`): initialises RAM cells with the fewest
  instructions by exploiting that `mar` and `dob` are shift registers (see the
  `rset` section after `ldmi`). 22 banner cells cost 208 bytes instead of the 396
  of an `ldmi` list; `interp/mcbasic.asm` v1.3 uses it (-188 bytes). Programs
  that do not use `rset` assemble to the same bytes as with v1.0 (checked on
  every `.asm` in `ASM/`). Checked by `test_pgms/rset_test.asm` (run on the
  hardware model by `BASIC/tools/regress.sh`) and `BASIC/tools/rsetcheck.py`.
  The assembler and the C simulator are described in
  `BASIC/tools/simulator_and_assembler.md`. Previous text archived as
  `archive/instructions_pre_rset.md`; `macros.txt` is unchanged.
- v1.7: new zero-flag-free `lsr_nz [reg]` and `rrc_nz [reg]`
  (22 and 20 bytes against 40 and 38 for `lsr`/`rrc`); same result in dob and
  the same carry out, zf is left undefined. Proven equivalent to `lsr`/`rrc`
  for all 256 values and both carry-ins by `BASIC/tools/macrocheck.py`
  (cases `lsr_nz`, `rrc_nz`). Used by the LSB-first multiply in
  `interp/mcbasic.asm` v1.2. Previous text archived as
  `archive/instructions_pre_shr_nz.md`, the macro file as
  `archive/macros_pre_shr_nz.txt`.
- v1.6: new `calls [addr],{msb},{lsb}` (call with a private
  return slot, see after the software call stack). Nothing else changed.
  Validated by `test_pgms/slot_call_test.asm`; the interpreter (v1.2) uses it for
  every routine that calls another one (twelve), and no longer uses
  `enter`/`leave`/`callb`/`returnb`, which stay defined. Previous text archived as `archive/instructions_pre_slots.md`;
  the macro file before the addition as `archive/macros_pre_slots.txt`.
- v1.5: code-size pass over `macros.txt` (interpreter ROM
  28,894 -> 18,490 bytes together with `interp/mcbasic.asm` v1.1). No macro
  changed meaning, but some contracts were tightened:
  - `ldi dr` is 15 bits (PC bit 15 is not connected, ROM <= 32 KB);
    `call`, `callb`, `enter` drop that bit and a redundant `ldi rr,1`
    (56 -> 51 bytes); `return`/`returnb` 53 -> 52; `ldi dr` 17 -> 16;
    `jmp`/`jz`/`jnz`/`jc`/`jnc` one byte shorter.
  - `eqli` shrinks from 34 to 9 bytes. It still sets zf, but the register
    is consumed (`ldk`/`ork`, see below) and dob is untouched.
  - new: `jmpr`, `ldk`/`ork`/`cmk` (constant-bit helpers), flag-free `_nz`
    variants of the arithmetic macros, `xri_nz`, `neg_nz`, `xor_nz`,
    `suc_nz`, `sub_nz`, `ldr1`, `cpw`. All are exhaustively checked against
    the originals by `BASIC/tools/macrocheck.py`; the original macro file is
    kept as `archive/macros_pre_size.txt`.
  - hardware test `test_pgms/macro_size_test.asm` covers `eqli` and the
    `_nz` inc/dec/adi/sui family on the gate-level model.
  Previous text archived as `archive/instructions_pre_size.md`.
- v1.4: documentation only, no macro changed: `ldi dob,[imm]`
  requires RR = 1 on entry (see `ldi`). Found when the interpreter stored
  CR as `F2` and variables as `FF` after `ldr mar,dia`. Previous text archived
  as `archive/instructions_pre_rr.md`.
- v1.3: added `pagr [reg]`, a register-driven page select
  (see after `page [page]`). Validated by `test_pgms/page_ptr_test.asm`.
- v1.2: added a software call stack so routines can nest and
  recurse: `callb [addr]`, `returnb`, `enter`, `leave` (see "Software call
  stack" below, after `return`). `enter` expands the call-slot write inline
  instead of wrapping `callb` because the assembler only resolves `[next]`
  for macros invoked directlyfrom a source line (a nested macro gets
  nextAddress -1 and fails).
- v1.1: added `page [page]` (RAM page-select, see Registers)
  and `rxdelh` / `rxdel` / `rxbit` (async serial receive primitives, see
  the serial I/O section below).
- v1.0: original 89Mods documentation.

**Usage**: how to build and run the assembler and the C simulator, the source
format, the output files and the directives are in
`BASIC/tools/simulator_and_assembler.md`; this file documents the instructions,
macros and the `rset` directive.

**Note**: `macros.txt` itself can't hold a comment header -- its parser
  treats any non-tab-indented, non-empty line as the start of a new macro
  definition -- so version history for the macro set is tracked here
  instead.
  
# The assembler (asm14500)

`asm14500.c` is one C99 file that needs only the C library. Build it with any C compiler:

```
gcc -O2 -o asm14500 asm14500.c         # Linux, macOS, MSYS2
tcc -o asm14500.exe asm14500.c         # Windows (Tiny C Compiler)
```

The scripts under `BASIC/tools/` and `mc14500_8bitworkshop/sync.sh` build it on demand into the repository root (`asm14500`, `asm14500.exe` on Windows; both are ignored by git) with `$CC $CFLAGS` (default `gcc -O2`; use `CFLAGS=` with tcc). Run it in the folder that holds `macros.txt` (normally `MC14500/ASM`):

```
cd MC14500/ASM
../../asm14500 interp/mcbasic.asm            # writes interp/mcbasic.bin, .txt and .lst
../../asm14500 -verbose -noopt test_pgms/mul.asm
```

| option | effect |
|---|---|
| `-verbose` | the listing expands every macro into its native instructions and lists what the optimisers removed; the console lists every register-optimiser site |
| `-noopt` | no assembler optimisation at all (the bytes are exactly those of the original assembler) |
| `-nocallhi` | no `callhi` (neither for `call` nor for `calls`) |
| `-noregs` | no register optimiser |
| `-nortn` | the register optimiser does not use `rtn` + `nopo 0` to clear `mar` |
| `-nodr` | no partial `dr` loads (part of the register optimiser; use it for code whose `jmp` is not reached through the return macros, see `dr`) |
| `-nolint` | no warnings for `sti` / `ldi dob` that assume RR = 1 |
| `-help` | print the options (`-h`, `--help`; every option also accepts a leading `--`) |

Output, next to the source (its name up to the last `.`): `.bin` (raw ROM image, what `sim14500` and the board load), `.txt` (one hex byte per line, then a line holding one blank: `$readmemh` format) and `.lst` (below). An assembly error is printed and no file is written; the exit status is 0 for these (as with the original C# assembler) and 1 for a bad command line or an unreadable file.

## Optimisations (on by default)

The assembler repeats layout and analysis until the choices are stable (at most 80 rounds; if it cannot settle it assembles without them and says so). Each switch can be turned off separately, `-noopt` turns everything off. Together they take the unchanged v1.5 interpreter source from 22,375 to 20,564 bytes (-1,811) and the v1.7 source from 22,183 (`-noopt`) to 19,668, and save about 9% of the clocks, with no change to the source.

- **callhi.** `call X` stores the high return-address byte in RAM[255] and the low byte in RAM[254]. When an earlier `call` in the same straight line of code already left the same high byte in RAM[255] (no label between, no instruction touching RAM[255], every callee in between a leaf), the call is assembled as `calllo X`: 17 bytes shorter. Which calls qualify depends on the final addresses (same 256-byte page), hence the iteration. Every site is reported (`Optimisation callhi line N: call X -> calllo: RAM[255] already holds $HH (stored by the call on line M); 17 bytes saved`).
- **callhi for slots.** `calls X,H,L` writes the high byte of the return address to its own cell RAM[H], then the low byte to RAM[L]. When an earlier `calls` with the same H in the same straight line left the same high byte in RAM[H] (same 256-byte page, no label between), the high-byte store is dropped and the statement is assembled as `callslo X,H,L` (17 bytes shorter before the register optimiser). A call form can change a slot cell only through the routine it enters, so the assembler follows every path from that routine (jumps, nested `call` / `calls` / `callb`) and forgets the slots of every `calls` it meets: a routine that recurses into its own slot (`getrhs` -> `expr` -> `atom` -> `getrhs`) never qualifies, a leaf slot routine (`skipsp`, `prdig`, `crlf`) does. A statement that names the cell number (other than `calls`, `callslo` and `return`) forgets it too, a computed jump or an unknown label forgets every slot. As for RAM[255] it is assumed that nothing else writes a slot cell (a RAM-clearing loop, a pointer in `mar`). Reported as `Optimisation callhi line N: calls X,H,L -> callslo: RAM[H] already holds $HH (...)` and a line `Optimisation callshi: n of m calls sites shortened`. A hand-written `callslo` is accepted as written, with a warning when the high byte cannot be proven.
- **dr.** `dr`, the jump register, is a 16-bit shift register (the newest bit enters at bit 0; bits 14..0 are the jump address), so `ldi dr,X` (15 shifts) can start from what `dr` already holds: after k shifts `dr` is (old << k) | the last k bits of X, which is X when the low 15-k bits of the old value are the high 15-k bits of X. The sweep tracks `dr` as a constant and emits only the last k shifts (none when `dr` already holds X). `dr` is known after reset (0), after `ldi dr,X` until another store to I/O address 0, and at the first instruction after an unconditional `jmp` (so after a call returns, and at a routine entered by falling in after a `jmp` or `return`): a taken `jmp` loads the program counter from `dr`, so `dr` then equals the address of that instruction. A conditional jump that is not taken keeps its value. It is forgotten at labels that can be fallen into, in `rset` blocks and at any store to I/O address 0 the sweep cannot follow. Unlike the `mar` loads these decisions depend on addresses (the old and the new value are addresses), so a site is only shortened when the previous value is an address that is already final or `dr` simply holds X, and the iteration damps sites that keep changing (after 8 rounds a site whose length changes is assembled in full) and verifies each shortened load against the final layout. The assumption "the instruction after a call is reached by the callee's `return`, which leaves `dr` = the return address" holds for every callee that ends with the return macros; code that returns another way must be assembled with `-nodr`. Every site is reported (per site with `-verbose`) and `Optimisation dr: N bytes saved: ...`.
- **regs.** A forward sweep over the native instructions tracks RR and `mar` where they are known constants: it removes `ld 0` / `ldc 0` when RR already has that value, shortens `ldi mar,X` (8 shifts) to the shifts that change `mar` (a shift register: after k shifts only the k newest bits differ from the old value shifted), and starts a load with `rtn` + `nopo 0` (RTN clears `mar`) when that is shorter. State is forgotten at labels, after `jmp` (so after every call return), inside `rset`, and the instruction after `skz` is never changed. Timing caveat: instruction counts change, so a program that times itself by counting instructions must use `-noregs`.
- **call order.** `call` loads the low address block first (see `call`): the second `mar` load is then a one-shift partial load.

## Lint

`sti bit,reg` (and `ldi dob,N`, which is made of it) assembles to `sto`/`stoc`, which store RR or ~RR: they mean "store this constant" only while RR = 1, and unlike `ldi mar` they do not load RR themselves. After a `call` RR is the last bit of the return address, so such code may work or fail depending on the code layout (Tholin's `test_pgms/mul.asm` had exactly this: fixed with an `ldi rr,1`). The assembler warns where such a statement is reached with RR not provably 1 (after a label that is not a jump target, after a call return or a conditional): `Warning line N: "ldi dob,0" stores a constant with sto|stoc, which needs RR=1, but RR is not known to be 1 here (...): add "ldi rr,1" before it`, and a summary line. `-nolint` silences it.

## The listing (.lst)

```
; MC14500 assembler asm14500 v1.1 -- listing of interp/mcbasic.asm
; options: verbose=off, optimise=on (callhi=on, regs=on, rtn=on, dr=on)
; ROM image: 19668 bytes ($0000-$4CD3)
; Optimisation callhi line 1071: call incip -> calllo: ... 17 bytes saved   (one line per site, then totals)
; Optimisation regs: 1888 bytes saved: 307 redundant ld 0 / ldc 0 removed (307), ...
;
; (a short legend of the row formats)
;
equ	dob		2		0x0002        (symbol table: the built-in names, equ symbols and labels,
equ	atom0_ret	6727		0x1A47         in definition order: name, decimal, hex)
start:                                    (a label)
; 0000  +17  line 12: ldi dr,main         (a macro statement: address, size, line, source)
0000  80  sto mar                         (native rows: address, ROM byte, mnemonic)
...
Symbols:
--------
start                            $0000 label UNUSED
main                             $01DB label USED
```

Native rows are the ROM bytes; with `-verbose` each macro statement is followed by its native rows, and `[callhi: ...]` / `[regs: -N bytes]` tags mark a statement the optimiser shortened. The closing **Symbols** section lists every user symbol with its value and whether any statement other than its definition uses it: labels first, sorted by address (ties by name), then `equ` constants sorted by value; the built-in register names are not listed.

# Registers

To make processing of 8-bit words possible, several 8-bit wide shift-registers exist in this MC14500 computer. Accessing them will shift in or out data one bit at a time, LSB first, allowing for bit-serial processing of data. These are:

`dia` - Data In A (read-only)
`dib` - Data In B (read-only)
`mar` - Memory Address Register (write-only)
`dob` - Data Out Buffer (write-only)
`dr` - Destination Register (write-only)

There are also two flags "registers", which are actually locations in the 8-bit scratchpad memory.

`zf` - Zero Flag
`cf` - Carry Flag

Most of these registers act as a way to access data in RAM, which as of v1.1 is a full 2KB, addressed as 8 pages of 256 bytes each (see `page` below) -- previously only the first 256-byte page was wired up. The mar holds an address *within the currently-selected page* to use during load and store instructions. dia and dib are used to hold data read from RAM before processing, and dob is used to buffer data before being written into RAM. All store instructions implicitly use mar and dob as the address and value for the operation.

## page [page]

Selects which 256-byte page of RAM subsequent mar-based instructions (`loda`, `lodb`, `str`, `ldmi`, `ldr mar,[reg]`, etc.) address. Takes effect immediately and stays selected until the next `page` call; defaults to page 0 on reset. Backed by a dedicated 3-bit latch (not the scratchpad -- addresses 11-13 looked spare but are actually the `adc` macro's own full-adder scratch bits, confirmed by simulation to corrupt RAM addressing if reused this way), written via I/O addresses 5, 6 and 7.

Valid pages: 0-7

Example: `page 1`

## pagr [reg]

Like `page`, but the page number comes from a register at run time: `reg` is `dia` or `dib`, and its low 3 bits (bit 0 first) are shifted out into the page latch (I/O addresses 5, 6 and 7); bits 3-7 are ignored. It expands to `ld reg` / `sto 5` / `ld reg` / `sto 6` / `ld reg` / `sto 7` (6 bytes; `page` is 4). The register is left used up like after any other read, so reload it before reusing the value.

Example: `loda IPHI` / `lodb IPLO` / `pagr dia` / `ldr mar,dib` / `loda`  -- loads the byte at 16-bit pointer {IPHI,IPLO}; a pointer's high byte is its page number.

Page rule (see also the software call stack section): `pagr` makes page 0 unreachable, and `call`/`return`/`enter`/`leave` and the stack use the *current* page. Restore with `page 0` before any of them. Reference helpers are in `test_pgms/page_ptr_test.asm`: `fetch` and `store` (126 bytes each, leaves), `incip` (16-bit increment with carry, 243 bytes) and `nextch` (fetch then increment, a non-leaf, 186 bytes).

Overwrites registers: none apart from rr; the source register (`dia`/`dib`) is consumed. The reference helpers additionally use dia, dib, mar, dob and (`incip` only) cf and zf.

Most instructions will write their result into dob, though mar is also a possible destination.

As data is processed serially by shifting it out of dia and dib one bit at a time, and the shifted-in bits are considered undefined, dia and/or dib are considered to be "used up" by instructions that operate on them, meaning they no longer contain defined values after the operation.

Future revisions of this computer may use ring-shifters for dia and dib to preserve their original values.

The Destination Register, dr, is special as it is 16 bits wide (the program counter uses 15 of them), and bits need to be shifted in MSB first. It buffers the value the program counter will be set to when a `jmp` is executed by the MC14500.

The `rtn` instruction of the MC14500 has been wired to clear the mar to 0, to make address setup faster, and the assembler's register optimiser uses this (`regs`, below) to skip shifting in the leading zeroes of an address.

## Skipped instructions and RTN

Only `skz` skips. The CPU runs a skipped instruction as a `nopo`, but its I/O address nibble is still latched and decoded, so on this board:

- a skipped instruction with address 3 or 4 still shifts `dia` or `dib` by one bit;
- a skipped instruction with address 1 or 2 still loads `dia` or `dib` from RAM, as `nopo 1` or `nopo 2` would.

Do not skip over an instruction that addresses ports 1 to 4 unless that is intended. `computer.v` and `sim14500` both behave this way. Whether a real MC14500B pulses FLAG O for a skipped instruction has not been checked.

On a real MC14500B the datasheet says `rtn` also skips the next instruction. The CPU model in `MC14500.v` does not implement that skip, and `sim14500` only does with `--rtnskip`. The assembler's register optimiser (`regs`, below) uses `rtn` to clear `mar` and always writes `rtn` followed by `nopo 0`: on the models `nopo 0` is an ordinary no-op, on a real MC14500B it is the instruction `rtn` skips, so the code is the same on both. The one visible difference is timing (`rtn` + `nopo 0` is two instructions where the removed shifts were up to eight); a program that counts instructions for a delay must be assembled with `-noregs`. `sim14500 --rtnskip` runs the same code with the datasheet behaviour; `BASIC/tools/regress.sh` (test `asm_opt`) fuzzes both. The gate-level model passes all 29 regress tests with the skip added to `MC14500.v` (`BASIC/tools/hwvariants.sh rtnskip`, run on a copy; the repository's Verilog is unchanged), and `BASIC/tools/skipscan.py mcbasic.bin` finds 116 `skz` and 99 `rtn` sites, none of which skips an instruction on ports 1 to 4. Neither the model nor the datasheet settles whether a real chip pulses FLAG O for a skipped instruction, so code that skips an instruction on port 1 or 2 should be avoided. The full list of differences between the chip, the model and the KiCad sheet is in `VerilogImpl/computer/ARCHITECTURE.md`, "Model, schematic and silicon".

## ldi [reg],[imm]

Loads immediate value into specified register. Immediate value is 8-bits wide, unless the register is the Destination Register, which is 15 bits wide: PC bit 15 is not connected (`rom_addr = PC[14:0]`), so ROM is limited to 32 KB and `ldi dr` / `call` / `jmp` need not write bit 15.

Valid Registers: dr, mar, dob

Example: `ldi mar,66`

**Caution -- RR must be 1 for `ldi dob`.** The macros `ldi dr` and `ldi mar` begin by setting RR = 1, but `ldi dob` does not: it is eight `sti` instructions, and `sti` writes RR (for a 1 bit) or its complement (for a 0 bit) to the register. If RR happens to be 0, the value comes out bitwise inverted (`ldi dob,0x0D` stores `0xF2`). `ldi mar,..` / `ldmi` first, or `loda`/`lodb`, leave RR = 1, which is why most code is fine; but `ldr mar,[reg]` and the arithmetic macros leave RR = the last bit processed. Write `ldi rr,1` before a bare `ldi dob` that follows them.

## ldmi [addr],[imm]

Stores immediate value into specified memory location. Immediate value is 8-bits wide.

Overwrites registers: mar, dob

Example: `ldmi 10,0`

## rset <addr>=<value>[, <addr>=<value> ...]

An assembler directive (not a macro: it needs the text of strings and chooses an order, so it lives in the assembler, `asm14500.c`). Initialises RAM cells in the **current page** with the fewest instructions. `ldmi` costs 18 bytes a cell (`ldi mar` 9, `ldi dob` 8, `str` 1), because every cell is shifted in completely. But `mar` and `dob` are shift registers, so after one store the next store only has to shift in as many new bits as it takes for the register to hold the next value (often fewer than eight, because the bits already in the register move along), and `sto`/`stoc` write one bit of that stream each. `rset` stores the cells in the order that needs the fewest bit-stream instructions and expands to

```
ld 0                    ; RR = 1, so sto writes a 1 and stoc a 0
sto/stoc mar  x n       ; only the new address bits, k <= 8
sto/stoc dob  x m       ; only the new value bits, k <= 8
nopf                    ; store (the same one-byte instruction as `str`)
...                     ; and again for the next cell
```

A cell costs one `nopf` plus the number of differing address and value bits (at most 17 bytes, a lone cell 18 with the `ld 0`); cells whose addresses or values share bit patterns with the previous one cost much less.

Syntax: a list of `<addr>=<value>` items separated by commas; blanks are free.
- `<addr>`: a number (`10`, `0x0A`, `0b1010`), a character literal (`'A'`) or an `equ` symbol, 0..255. No expressions.
- `<value>`: the same kinds of constant (one byte, 0..255), or a `"string"`: its bytes go to `<addr>`, `<addr>+1`, ... Escapes: `\"` `\\` `\r` `\n` `\t` `\0` `\xHH`. A character literal may be `','` (the comma is not a separator inside quotes).
- The assembler strips comments at the first `;` and collapses runs of blanks to one *before* it parses the line, even inside a string: write `\x3B` for `;` and `\x20` for extra blanks.
- Every address (including each string byte) may appear only once per `rset`; a string must not run past 255.

Example (the interpreter's banner: text at IBUF, CR as the end, and the interpreter pointer `IP` set to the text):

```
	rset IPLO=IBUF, IPHI=0, IBUF="MC14500 pBASIC V1.7\r"
```

The assembler prints `rset (line N): n cells in B bytes (ldmi would need 18*n)`. Measured: banner 22 cells 208 bytes (396), 64 random bytes 559 (1,152), 40 random cell/value pairs 371 (720). The order is found by a deterministic integer search (fixed seed, no floating point), so the same source always assembles to the same bytes; it is a good order, not proven the best one. Moving a table to a different start address can change the size by several percent: try a few (the banner is cheapest at IBUF itself, 208 bytes, against 214..229 for the other starts 85..105).

Requirements and effects:
- IEN and OEN must be 1 (after `setup`, as for every store).
- Writes the page selected by the last `page`; it does not select one.
- Clobbers RR (left at 1), `mar` and `dob`; `dia`, `dib`, `dr` and the flags are untouched.
- The expansion contains only native instructions, so its size never depends on a later label. Unlike `ldmi` it cannot take label or `equ` arithmetic, and the addresses and values must be known when the line is read.

Errors (the assembler stops and writes no output): `expected <addr>=<value>`, `bad address`, `bad value`, `unterminated string`, `unescaped quote inside a string`, `dangling backslash`, `unknown escape`, `bad \x escape`, `text after the closing quote`, `string runs past address 255`, `address N given more than once`, `nothing to store`, `character outside 0..255 in a string`.

## eqli [reg],[imm]

Compares value in specified register against immediate value. Immediate value is 8-bits wide. Zero flag is set if both values are equal, and cleared otherwise. dob is not written to.

Valid Registers: dia, dib

Uses up specified register (it is read serially, as with `ldk`/`ork`)

Affected flags: zf

Size: 9 bytes (`ldk` of bit 0, `ork` of bits 1-7, then `stoc zf`); was 34.

Example: `eqli dia,33`

## txi [imm]

Transmits an 8-bit immediate value over the serial port.

Example: `txi 'a'`

## txd

Transmits contents of dia over the serial port.

Uses up registers: dia

## rxdelh / rxdel / rxbit

Receive primitives for the new UART_rx input (I/O address 10), added in v1.1. There is no raw receive instruction -- these are the building blocks; the start-bit wait loop itself has to be written in the calling program, not a macro, because macro bodies can't contain labels or backward branches (see `rx_test.asm` for a worked example: it polls address 10 in a loop, then on detecting a low start bit calls `rxdelh` once followed by `rxbit` eight times, landing the assembled byte in dob).

`rxdelh` is a half-bit-period delay (for landing mid-start-bit before the first sample); `rxdel` is a full-bit-period delay, used inside `rxbit`, which delays then samples one bit from address 10 into dob. Call `rxbit` 8 times in a row to receive one byte, LSB first, same convention as `ldi dob,[imm]`.

NOTE: `rxdelh` (3 nop) and `rxdel` (7 nop, matching `udel`'s count for TX/RX symmetry) are placeholder delay counts. They have not been calibrated against a real target clock frequency -- do that before trusting real-hardware timing. Validated logically correct in simulation against an event-timed testbench stimulus (not included here, since it hardcodes test-specific timing assumptions).

Uses up registers: dob is overwritten bit by bit; previous contents lost.

Example:
```
rx_wait:
	ldi dr,rx_wait
	ld 10
	skz
	jmp
	rxdelh
	rxbit
	rxbit
	rxbit
	rxbit
	rxbit
	rxbit
	rxbit
	rxbit
```

## tfr [reg],{addr}

Copies value in dob to either dia or dib by storing it in memory at [mar], then immediately loading it again. Specifying an address overwrites [mar] beforehand.

Valid Registers: dia, dib

Overwrites registers: mar (if addr specified)

Example: `tfr dib,0`

## call [addr]

Backs up the address of following instruction into memory locations 255 (MSB) and 254 (LSB), then transfers program control to the specified address. Note that the location of the following instruction is determined during assembly, and hard-coded into the binary. 51 bytes (15-bit addresses, see `ldi`).

Overwrites registers: mar, dob

Example: `call a_subroutine`

`call` stores the low address block (RAM[254]) first and the high block (RAM[255]) second, so the second `mar` load is a one-shift partial load. `calllo [addr]` is the same without the RAM[255] store (34 bytes): it is correct only when RAM[255] already holds the high byte of the return address. The assembler chooses it by itself (`callhi`, below); writing it by hand is accepted.

## return {addr, addr}

Returns to subroutine callee by reading a return address from the specified address pair (MSB first). If no addresses are specified, the default pair of 255 (MSB) and 254 (LSB) is used, equivalent to an operation of `return 255,254`.

Overwrites registers: mar, dia

Example: `return`

52 bytes. `return` does not touch dob, so dob written before a `return` is still valid in the caller (but `call` overwrites dob, so dob can never be passed *into* a routine). It does not touch the flags either.

## Software call stack: callb [addr] / returnb / enter / leave

`call` keeps a single return address (RAM 254/255), so a routine that makes a call of its own overwrites the address it must return to. These four macros fix that without changing `call`/`return`:

- `callb [addr]` -- like `call`, but saves the return address in a second slot, RAM 253 (MSB) / 252 (LSB).
- `returnb` -- like `return`, but through that second slot (`return 253,252`).
- `enter` -- first instruction of every *non-leaf* routine (one that executes `call`). Saves the following instruction's address in slot B and jumps to the program-supplied helper `push_ret`, which pushes RAM[255:254] onto a descending software stack and finishes with `returnb`.
- `leave` -- last instruction of a non-leaf routine, replacing `return`. Jumps to the program-supplied helper `leave_ret`, which pops the saved address back into RAM[255:254] and executes `return`.

The program must supply `push_ret` and `leave_ret` (reference implementations are in `test_pgms/stack_test.asm`) and a stack-pointer byte in RAM (the test uses address 250, initialised to 250; first push lands at 249). Helpers must be leaves: they use slot B only. Leaf routines keep using plain `call`/`return`. Non-leaf routines may call anything, including themselves, to a depth limited only by free RAM below the stack pointer.

Page rule: all of the slots and the stack live on the currently selected page (the RAM address is {page, mar}), so any code that changes page must restore page 0 before `call`, `return`, `enter` or `leave`.

Overwrites registers (macros themselves): mar, dob, dr. The helpers additionally use dia, dib, cf and zf.

Cost (assembled bytes, measured): `callb` 51, `enter` 51, `leave` 17, `returnb` 52, so each non-leaf routine pays 68 bytes; the helpers are one-off, `push_ret` and `leave_ret` about 220 each in the interpreter (they use `sui_nz`/`adi_nz` and `ldr1`; the `stack_test.asm` reference versions are larger). Before v1.5: 56 / 56 / 18 / 53, 74 per routine, 333 and 343 for the helpers.

Example: `a_routine:` / `enter` / `call something` / `leave`

## Private return slots: calls [addr],{msb},{lsb}

`call` puts the return address in RAM 255/254, so a routine that calls another loses it (the software call stack above fixes that for routines that can recurse, at about 440 instructions per call: `enter` + `push_ret` + `leave_ret`). A routine that can never be active twice at once needs no stack: give it two RAM cells of its own and enter it with `calls`:

- `calls [addr],{msb},{lsb}` -- like `call`, but the return address is written into RAM[msb] (bits 14..8) and RAM[lsb] (bits 7..0) instead of 255/254. 51 bytes, the same as `call`.
- `callslo [addr],{msb},{lsb}` -- `calls` without the RAM[msb] store (34 bytes): correct only when RAM[msb] already holds the high byte of the return address. The assembler chooses it by itself (`callhi`, above); writing it by hand is accepted.
- The routine ends with the existing `return {msb},{lsb}` (52 bytes, same as `return`), which reads the address back from its own cells. Calls and returns made inside it with plain `call`/`return` do not disturb the slot.

No `enter`/`leave` and no helper routines: the whole cost over a leaf routine is zero. Example (`test_pgms/slot_call_test.asm`): `calls outer,OUTH,OUTL` ... `outer:` ... `return OUTH,OUTL`.

Rules: (1) the routine must not be reachable from itself, directly or through the routines it calls -- a second entry would overwrite its slot; (2) every call site must use `calls` with the same cells; (3) it must not tail-jump into a routine that ends with a plain `return` (that returns through 255/254, which does not hold this routine's caller); (4) the cells are on the currently selected page, so page 0 must be selected, as for `call`.

Overwrites registers: mar, dob (as `call`).

## jmp {addr}

Transfers program control unconditionally to the address stored in dr. If an address is specified with the instruction, dr is overwritten beforehand.

Overwrites registers: dr (if address specified)

Example: `jmp a_label`

## jz {addr}

Transfers program control conditionally in the same manner as `jmp`, but only if the Zero Flag is set. Otherwise, the next instruction in sequence is executed.

Overwrites registers: dr (if address specified)

Example: `jz only_if_zero`

## jnz {addr}

Transfers program control conditionally in the same manner as `jmp`, but only if the Zero Flag is clear. Otherwise, the next instruction in sequence is executed.

Overwrites registers: dr (if address specified)

Example: `jnz not_zero`

## jc {addr}

Transfers program control conditionally in the same manner as `jmp`, but only if the Carry Flag is set. Otherwise, the next instruction in sequence is executed.

Overwrites registers: dr (if address specified)

Example: `jc we_have_a_carry`

## jnc {addr}

Transfers program control conditionally in the same manner as `jmp`, but only if the Carry Flag is clear. Otherwise, the next instruction in sequence is executed.

Overwrites registers: dr (if address specified)

Example: `jnc all_good`

## setup

Sets up the MC14500 for macro program execution. Inputs and Outputs are enabled, and the serial port reset. Must be the first instruction in a program, but may also be used any time as a soft reset.

## nop

Directly translates into a `ien 0` instruction. As inputs are expected by the assembler to always be enabled anyways, this acts as a nop. The actual MC14500 nopo and nopf instructions cannot be used for this purpose, as their flag signals are used to drive memory hardware.

## str {addr}

Stores the contents of dob into memory at [mar]. If an address if specified with the instruction, mar is overwritten with the given value beforehand.

Overwrites registers: mar (if address specified)

Example: `str 10`

## loda {addr}

Loads from memory at [mar] into dia. If an address is specified with the instruction, mar is overwritten with the given value beforehand.

Overwrites registers: dia, mar (if address specified)

Example: `loda 11`

## lodb {addr}

Loads from memory at [mar] into dib. If an address is specified with the instruction, mar is overwritten with the given value beforehand.

Overwrites registers: dib, mar (if address specified)

Example: `lodb 12`

## ldr [reg1],[reg2]

Copies value from reg2 into reg1.

Valid registers for reg1: dob, mar

Valid registers for reg2: dia, dib

Overwrites register specified in reg1

Uses up register specified in reg2

Example: `ldr mar,dia`

## ldrc [reg1],[reg2]

Copies the complemented value in reg2 into reg2.

Valid registers for reg1: dob, mar

Valid registers for reg2: dia, dib

Overwrites register specified in reg1

Uses up register specified in reg2

Example: `ldr dob,dib`

## lsl [reg]

Performs a logical shift left on the value in specified register, storing the result in dob. The Zero Flag is set if the result is 0, cleared otherwise and the Carry Flag is loaded from the most significant bit of the input. A 0 is shifted into the least significant bit.

Valid registers: dia, dib

Uses up specified register

Overwrites registers: dob

Affected flags: zf, cf

Example: `lsl dia`

## rlc [reg]

Performs a rotate left through carry on the value in the specified register, storing the result in dob. The Zero Flag is set if the result is 0, cleared otherwise and the Carry Flag is loaded from the most significant bit of the input. The previous Carry Flag value is shifted into the least significant bit.

Valid registers: dia, dib

Uses up specified register

Overwrites registers: dob

Affected flags: zf, cf

Example: `rlc dib`

## lsr [reg]

Performs a logical shift right on the value in specified register, storing the result in dob. The Zero Flag is set if the result is 0, cleared otherwise and the Carry Flag is loaded from the least significant bit of the input. A 0 is shifted into the most significant bit.

Valid registers: dia, dib

Uses up specified register

Overwrites registers: dob

Affected flags: zf, cf

Example: `lsr dib`

## rrc [reg]

Performs a rotate right through carry on the value in the specified register, storing the result in dob. The Zero Flag is set if the result is 0, cleared otherwise and the Carry Flag is loaded from the least significant bit of the input. The previous Carry Flag value is shifted into the most significant bit.

Valid registers: dia, dib

Uses up specified register

Overwrites registers: dob

Affected flags: zf, cf

Example: `rrc dia`

## lsr_nz [reg] / rrc_nz [reg]

Like `lsr` and `rrc` (same dob result, same carry out from the least significant bit; `rrc_nz` takes the old carry into the most significant bit, `lsr_nz` shifts in a 0) but the Zero Flag is not computed and is undefined afterwards. 22 and 20 bytes instead of 40 and 38. Use them when the result is not tested, e.g. the 16-bit shift right in the interpreter's multiply: `loda T3HI` / `lsr_nz dia` / `str` / `loda T3LO` / `rrc_nz dia` / `str` leaves the old bit 0 of T3 in cf. Scratch cell 13 is working storage (as in `rrc`).

Valid registers: dia, dib

Uses up specified register

Overwrites registers: dob

Affected flags: cf (zf undefined)

Example: `rrc_nz dia`

## and

Logic ANDs the values in dia and dib, storing the result in dob. The Zero Flag is set if the result is 0, cleared otherwise.

Uses up registers: dia, dib

Overwrites registers: dob

Affected flags: zf

## ani [reg],[imm]

Logic ANDs the value in the specified register with an immediate value. The Zero Flag is set if the result is 0, cleared otherwise.

Uses up specified register

Overwrites registers: dob

Affected flags: zf

Example: `ani dia,128`

## xor

Logic XORs the values in dia and dib, storing the result in dob. The Zero Flag is set if the result is 0, cleared otherwise.

Uses up registers: dia, dib

Overwrites registers: dob

Affected flags: zf

## xri [reg],[imm]

Logic XORs the value in the specified register with an immediate value, storing the result in dob. The Zero Flag is set if the result is 0, cleared otherwise.

Uses up specified register

Overwrites registers: dob

Affected flags: zf

Example: `xri dib,0x55`

## add

Adds the values in dia and dib, storing the result in dob. If the addition results in a carry, the Carry Flag is set, cleared otherwise. If the result is 0, the Zero Flag is set, cleared otherwise.

Uses up registers: dia, dib

Overwrites registers: dob

Affected flags: zf, cf

## adc

Adds the values in dia and dib and the Carry Flag, storing the result in dob. If the addition results in a carry, the Carry Flag is set, cleared otherwise. If the result is 0, the Zero Flag is set, cleared otherwise.

Uses up registers: dia, dib

Overwrites registers: dob

Affected flags: zf, cf

## sub

Subtracts the value in dib from the value in dia, storing the result in dob. If the subtraction results in a borrow, the Carry Flag is cleared, set otherwise. If the result is 0, the Zero Flag is set, cleared otherwise.

Uses up registers: dia, dib

Overwrites registers: dob

Affected flags: zf, cf

## suc

Subtracts the value in dib from the value in dia minus the complement of the Carry Flag, storing the result in dob. If the subtraction results in a borrow, the Carry Flag is cleared, set otherwise. If the result is 0, the Zero Flag is set, cleared otherwise.

Uses up registers: dia, dib

Overwrites registers: dob

Affected flags: zf, cf

## adi [reg],[imm]

Adds an immediate value onto the value in the specified register, storing the result in dob. If the addition results in a carry, the Carry Flag is set, cleared otherwise. If the result is 0, the Zero Flag is set, cleared otherwise.

Uses up specified register

Overwrites registers: dob

Affected flags: zf, cf

Example: `adi dia,33`

## aci [reg],[imm]

Adds an immediate value and the Carry Flag onto the value in the specified register, storing the result in dob. If the addition results in a carry, the Carry Flag is set, cleared otherwise. If the result is 0, the Zero Flag is set, cleared otherwise.

Uses up specified register

Overwrites registers: dob

Affected flags: zf, cf

Example: `aci dib,0b00010110`

## sui [reg],[imm]

Subtracts an immediate value from the specified register, storing the result in dob. If the subtraction results in a borrow, the Carry Flag is cleared, set otherwise. If the result if 0, the Zero Flag is set, cleared otherwise.

Uses up specified register

Overwrites registers: dob

Affected flags: zf, cf

Example: `sui dib,21`

## sci [reg],[imm]

Subtracts an immediate value minus the complement of the Carry Flag from the specified register, storing the result in dob. If the subtraction results in a borrow, the Carry Flag is cleared, set otherwise. If the result is 0, the Zero Flag is set, cleared otherwise.

Uses up specified register

Overwrites registers: dob

Affected flags: zf, cf

Example: `sci dia,0x05`

## cpy [reg]

Shorthand for `ldr dob,[reg]`

## cpl [reg]

Shorthand for `ldrc dob,[reg]`

## clc

Clears the Carry Flag.

Affected flags: cf

## sec

Sets the Carry Flag.

Affected flags: cf

## neg [reg]

Complements the specified register‘s value and adds the Carry Flag to it. If the Carry Flag is set beforehand, this results in a two’s complement negation. The Carry Flag is set if the addition results in a carry, cleared otherwise. This usage of the Carry Flag allows for numbers consisting of multiple bytes to be negated. The Zero Flag is set if the result is 0, cleared otherwise.

Uses up specified register

Overwrites registers: dob

Affected flags: zf, cf

Example: `neg dib`

## inc [reg]

Adds 1 to the value in the specified register, storing the result in dob. The Carry Flag is set if the addition resulted in a carry, cleared otherwise. The Zero Flag is set if the result is 0, cleared otherwise.

Uses up specified register

Overwrites registers: dob

Affected flags: zf, cf

Example: `inc dia`

Note: this instruction uses half adders instead of full adders, making it faster and more compact than `adi dia,1`.

## incc [reg]

Adds the Carry Flag to the value in the specified register, storing the result in dob. The Carry Flag is set if the addition resulted in a carry, cleared otherwise. The Zero Flag is set if the result is 0, cleared otherwise.

Uses up specified register

Overwrites registers: dob

Affected flags: zf, cf

Example: `incc dib`

Note: this instruction uses half adders instead of full adders, making it faster and more compact than `aci dib,1`.

## dec [reg]

Subtracts 1 from the value in the specified register, storing the result in dob. The Carry Flag is cleared if the subtraction results in a borrow, set otherwise. The Zero Flag is set if the result is 0, cleared otherwise.

Uses up specified register

Overwrites registers: dob

Affected flags: zf, cf

Example: `dec dia`

Note: this instruction uses half adders instead of full adders, making it faster and more compact than `sui dia,1`.

## decc [reg]

Subtracts the complement of the Carry Flag from the value in the specified register, storing the result in dob. The Carry Flag is cleared if the subtraction results in a borrow, set otherwise. The Zero Flag is set if the result is 0, cleared otherwise.

Uses up specified register

Overwrites registers: dob

Affected flags: zf, cf

Example: `decc dia`

Note: this instruction uses half adders instead of full adders, making it faster and more compact than `sci dia,1`.

## inc_nc [reg]

Adds 1 to the value in the specified register, storing the result in dob. The Carry Flag is not affected. The Zero Flag is set if the result is 0, cleared otherwise.

Uses up specified register

Overwrites registers: dob

Affected flags: zf

Example: `inc_nc dia`

# Size-oriented helper macros (v1.5)

These were added to shrink the interpreter. All sizes are assembled bytes. The `_nz` ("no zero flag") variants compute exactly the same result as their namesake but do not update zf (and, where noted, cf); use them when the flag is dead, which is the common case when the result is just stored. Equivalence with the originals for every operand value is proven by `BASIC/tools/macrocheck.py`.

## jmpr {addr}

`jmp` without the leading `ldi rr,1`: 15 `sti` instructions into dr and the jump, 16 bytes (`jmp` is 17). RR must already be 1 -- after `ldmi`, `ldi mar`, `loda`, `lodb`, `ldi dr`, and so on, but not after `ldr mar,..` or the arithmetic macros. `BASIC/tools/marlint.py` checks the interpreter's uses.

## ldk K,[reg] / ork K,[reg] / cmk K

Constant-bit helpers: the first argument is one bit (0 or 1) of an immediate, selected in the macro bodies as `$a.N`. They are the building blocks of `eqli` and the `_nz` arithmetic.

- `ldk 0,[reg]` = `ld [reg]`, `ldk 1,[reg]` = `ldc [reg]`: RR = "this bit of the register differs from the constant bit".
- `ork 0,[reg]` = `or [reg]`, `ork 1,[reg]` = `orc [reg]`: the same, ORed into RR.
- `cmk 0` = `and 13`, `cmk 1` = `orc 13`: combines RR with the scratch bit in I/O 13 for a carry chain; used by `aci_nz`/`sci_nz`.

Each reads the register serially, so the register is consumed like any other `dia`/`dib` access.

## inc_nz / dec_nz / incc_nz / decc_nz [reg]

`inc`, `dec`, `incc`, `decc` without the zero-flag computation: 45 / 45 / 48 / 48 bytes (was 76 / 76 / 74 / 74). Result in dob; cf is still produced by the `c` variants.

## adi_nz / sui_nz / aci_nz / sci_nz [reg],[imm]

`adi`, `sui`, `aci`, `sci` without zf: 50 / 50 / 48 / 48 bytes (was 140 / 140 / 138 / 138).

## sub_nz / suc_nz / neg_nz / xor_nz

`sub`, `suc`, `neg`, `xor` without zf: 130 / 128 / 56 / 24 bytes (was 148 / 146 / 74 / 42).

## xri_nz [reg],[imm]

`xri` without zf: 16 bytes (was 42): `ldk [imm bit i],[reg]` then `sto dob`, eight times.

## ldr1 mar,[reg]

Like `ldr mar,[reg]`, but forces the low bit of the pointer to 1 (mar = value | 1) and leaves RR = 1. 17 bytes. Used to address the MSB byte of a word whose LSB address is even (the software stack, SP always even).

## cpw {a},{b},{c},{d}

Word copy: `loda a; cpy dia; str c; loda b; cpy dia; str d` -- copies RAM[a] to RAM[c] and RAM[b] to RAM[d]. 72 bytes. Takes four separate arguments because the assembler does not evaluate `a+1` inside a macro argument.

Overwrites registers: mar, dia, dob (as `loda`/`str`).
