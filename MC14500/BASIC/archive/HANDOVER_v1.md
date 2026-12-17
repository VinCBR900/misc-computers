<!--
  Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
-->

# MC14500 Tiny BASIC port — handover

For: Vincent. Project: porting a Tiny BASIC interpreter (in pBASIC's
style) to 89Mods' MC14500-based computer design
(github.com/89Mods/misc-computers/tree/main/MC14500).

This conversation got long and detail-dense enough that continuing
fresh is the safer move. Everything below is what the next session
needs to pick up exactly where this one left off, without re-deriving
anything.

## Status in one line

Phase 0 (hardware: RAM paging + serial RX) is done and validated.
Phase 3 (the interpreter itself) has statement dispatch and 16-bit
arithmetic both validated; variable storage is mid-rework following a
memory-layout correction that arrived just as context ran out.

## Architecture decisions made so far (all Vincent's calls)

- RAM: full 2KB via page-select register, not a flat 11-bit MAR.
- Page-select: a **new dedicated 3-bit latch** at I/O addresses 5, 6, 7
  (previously-unconnected `IO_mux[5:7]` outputs). **Not** scratchpad
  bits 11-13 — those are the `adc` macro's own internal full-adder
  scratch; reusing them corrupts RAM addressing during arithmetic
  (found and fixed via simulation, see below).
- Serial input: new `UART_rx` pin on `computer.v`, I/O address 10 in
  the scratchpad-read mux. Async bit-banged receive (`rxdelh`/`rxdel`/
  `rxbit` in macros.txt). **The NOP-count delay constants are still
  placeholders** — not calibrated against a real target clock
  frequency. That calibration is still outstanding.
- Integers: **signed 16-bit**.
- Operators: **`=` `+` `-` only for now** (no `*` or `/` yet).
- Initial statements: **IF, PRINT, GOTO, WR, RUN** (first character
  only, pBASIC-style — see dispatch algorithm below).
- Expression evaluation: **strict left to right, no operator
  precedence** (matches pBASIC's own convention).
- Math library: **one subtract-with-borrow-chain primitive only**.
  `A+B` is computed as `A-(0-B)` — there is no 16-bit add routine
  anywhere. Multiply from repeated add and divide from repeated
  subtract are specified but **not yet built**.
- Statement dispatch algorithm (reviewed directly from the uploaded
  `pBASIC65c02.asm`'s `MATCH_DISPATCH`/`DO_LET`): **peek the line's
  second character**. Not a letter (A-Z) → implicit assignment, the
  first character *is* the one-letter variable name — there is no
  "LET" keyword anywhere, typed or dispatched to. Is a letter → only
  then try matching the first character against the statement set.
  This specifically has to handle `"P=5"` as assignment-to-P, not
  PRINT — that's the case that proves the algorithm, since first-
  character-only matching gets it wrong.
- Memory layout (**just corrected, not yet implemented** — this is the
  next concrete task): page 0 should have fixed scratch + the 26
  variables (A-Z, 2 bytes each, 52 bytes total) growing **up** from
  low addresses, and a **stack growing down from the top** of the
  page. This mirrors pBASIC's own zero-page layout (`T0`-`T3`, `IP`,
  `PE`, `LP` scratch words then `VARS` growing up from address 0) and
  is consistent with something already true of the base MC14500
  toolchain: `call`/`return` already use addresses 254/255 — the very
  top of the page — for the return address. A real multi-level stack,
  if/when one is needed, should extend down from just below that slot,
  not be scattered among the scratch addresses the way the current
  (soon-to-be-reworked) test files do it.

## Validated building blocks (all confirmed via Verilator simulation
against the real assembled `.bin`, not reasoned about by hand)

All of these are new files in `MC14500/ASM/test_pgms/`, on top of the
original repo. None of this required any further changes to
`computer.v` beyond the Phase 0 hardware work.

- **`page_test.asm`** — proves the page-select RAM: writes 'A' to page
  0 and 'Z' to page 1 at the same offset, reads both back → "AZ" (vs.
  "ZZ" on the original unpaged hardware, confirming it's real).
- **`rx_test.asm`** — proves `UART_rx` + `rxbit`: receives one byte
  (0x42), echoes it back → "B".
- **`echo_loop_test.asm`** — proves `call`/`return` alongside RX, in a
  genuine loop (not a one-shot): receives and echoes two bytes in
  sequence → "BK".
- **`repl_line_test.asm`** — a real line-reading REPL skeleton: prints
  `"> "`, reads characters into an indexed RAM buffer (echoing each),
  stops on CR, prints CRLF, loops → `"> HI\r\n> "` for typed "HI".
- **`dispatch_test.asm`** — first attempt at statement dispatch
  (first-character-only). **Superseded by `dispatch_test2.asm`** —
  kept only as a record of the wrong algorithm; don't build on it.
- **`dispatch_test2.asm`** — the corrected dispatch algorithm (second-
  character-is-a-letter test, described above). Validated with the
  case that distinguishes it from the first attempt: typed "P=" →
  "P=" (assignment to P), typed "PR" → "PR" (matches PRINT), typed
  "X=" → "X=" (assignment to X).
- **`sub16_test.asm`** — the 16-bit subtract-with-borrow-chain:
  1000 − 300 = 700 → bytes `188, 2` (0x02BC). Correct.
- **`addneg16_test.asm`** — negate and add-via-subtract-of-negate:
  `negate(300)` → `212, 254` (0xFED4 = −300 as 16-bit two's
  complement); `300 + 150` via `300 - negate(150)` → `194, 1` (450).
  Both correct.
- **`varstore_test.asm`** — **in progress, not yet fully validated.**
  Computes a variable's RAM address from its letter and stores/loads a
  16-bit value there. Last known state: fixed an assembler error
  (`VARBASE+1` isn't a valid macro argument — the assembler only
  accepts a single symbol or number, not an expression; needed a
  separate named constant `VARBASEHI equ 101` instead). **Has not been
  reassembled or simulated since that fix.** More importantly, its
  whole memory layout (scratch at 23-25, letter at 30, value at 60-61,
  vars at 100+) needs to be redone under the new up/down layout above
  before finishing validation — don't just patch the old addresses.

## General lessons — apply to every future routine on this chip

Found by actually running assembled code against the Verilator model
each time, not by reading macro definitions and trusting they compose
the way they look like they should. Worth treating as a standing
checklist:

1. **`return` clobbers `dia`.** It uses `dia` as its own scratch to
   reconstruct `dr` from RAM[255]/RAM[254]. A subroutine can't hand a
   result back in `dia` across a `return` — leave it in RAM, have the
   caller reload it after the call returns.
2. **`txd` transmits `dia`, not `dob`.** `ldi dob,X` alone never
   reaches `dia`. Use `txi X` for an immediate — it writes the TX line
   directly, touching neither register.
3. **`loda`/`lodb` reset `mar`** as a side effect (`loda $a` really is
   `ldi mar,$a` + bare `loda`). A sequence that computes a target
   address into `mar` and then needs another value fetched before
   storing has to park that value in whichever of `dia`/`dib` isn't
   doing the address math — never by calling `loda`/`lodb` again.
   **Corollary just learned:** bare `loda` / bare `lodb` (no argument)
   do *not* touch `mar` — they re-trigger a load using whatever `mar`
   currently is. That's exactly how to read back the byte at a just-
   computed address (`ldr mar,dia` then bare `loda`) without clobbering
   it.
4. **`end` stops the assembler reading the file entirely.** It has to
   be the true last line, after every subroutine — not placed after
   the main flow's own halt loop with subroutines following it. Hit
   this twice (`echo_loop_test.asm` first, then `varstore_test.asm`
   again) — worth a checklist item before assembling any new file that
   has subroutines below the main flow: is `end` really last?
5. **Macro arguments must be a single symbol or a number** — the
   assembler doesn't evaluate expressions like `VARBASE+1`. Define a
   separate named constant instead.
6. Scratchpad addresses 11-13 are **not spare** — they're `adc`'s
   internal full-adder scratch bits. Address 10 is now `UART_rx`. Only
   use the Phase-0-added addresses 5/6/7 (page select) for anything
   new, or genuinely unused ones if any turn up.

## Toolchain reminder (for whoever continues this)

A working build/test environment was set up in the sandbox for this
conversation (Mono to build the real C# assembler from
`ASM/Program.cs`, Verilator to simulate `computer.v` against the
assembled `.bin`/`.txt` output, with event-driven testbench stimuli
for RX rather than blind timing delays). That environment doesn't
persist between conversations — whoever picks this up will need to
reinstall both (`apt-get install -y mono-mcs verilator`) and re-derive
the build commands, which are visible in this conversation's tool
calls if needed, or can just be rebuilt from `computer/build.sh`'s own
invocation as a starting point.

## Immediate next steps, in order

1. Redesign page 0's memory map: fixed interpreter scratch + the 26
   variables growing up from low addresses; a stack reserved at the
   top (built around the existing call/return slot at 254/255),
   growing down; the line buffer sized to fit what's left in between.
2. Rework `varstore_test.asm` under that layout and actually finish
   validating it (assemble + simulate — it hasn't been run since the
   last fix).
3. Decimal digit parsing for expression literals. Needs ×10, which
   doesn't need a general multiply yet — `lsl`/`rlc` (already in
   macros.txt, already understood) give ×8 and ×2 via shifts, and
   ×10 = ×8+×2.
4. Wire a real (if minimal) expression evaluator into
   `dispatch_test2.asm`'s `not_letter` branch, replacing the current
   "just echo the variable letter" placeholder with an actual
   assignment.
5. Multiply (repeated add) and divide (repeated subtract), once
   something actually needs them.

## Files changed or added so far (for packaging / applying to a clone)

- `MC14500/VerilogImpl/computer/computer.v` — modified (Phase 0)
- `MC14500/ASM/macros.txt` — modified (Phase 0: `page`, `rxdelh`,
  `rxdel`, `rxbit`)
- `MC14500/ASM/instructions.md` — modified (Phase 0 documentation)
- `MC14500/ASM/test_pgms/` — 9 new files, listed above
