<!--
  Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
-->

# MC14500 Tiny BASIC port — handover (v3.11, interpreter V1.7)

Project: porting a Tiny BASIC interpreter (pBASIC
style, reference source `pBASIC65c02.asm`) to 89Mods' MC14500-based computer
(github.com/89Mods/misc-computers/tree/main/MC14500).

V1.0 of the interpreter is done and runs on the 8bitworkshop simulator's engine
(section "8bitworkshop port"); the next phase is optimisation (sections near
the end). This supersedes `archive/HANDOVER_v3.10.md`, `archive/HANDOVER_v3.9.md`, `archive/HANDOVER_v3.8.md`, `archive/HANDOVER_v3.7.md`, `archive/HANDOVER_v3.6.md`, `archive/HANDOVER_v3.5.md`, `archive/HANDOVER_v3.4.md`, `archive/HANDOVER_v3.3.md`, `archive/HANDOVER_v3.2.md`, `archive/HANDOVER_v3.1.md`, `archive/HANDOVER_v3.0.md`, `archive/HANDOVER_v2.4.md`
and `archive/HANDOVER_v1.md` (kept for history). Everything marked
"validated" was run in the Verilator model against the real assembled
`.txt`, not reasoned by hand.

## Status in one line

**v3.11: two Windows build/run problems found by the owner.** (1) `asm14500` v1.2 reports a
`macros.txt` without `calllo` or `callslo` at start-up (exit 1; the old text was
`Error on line 877: Invalid expression "prdig,prdgh,prdgl"` in pass 4, because the optimiser
had rewritten `calls` into the missing macro `callslo`); the fix for the user is the current
`macros.txt` next to the exe, `-nocallhi` also works. (2) `sim14500` v1.5 no longer calls
`strtoull` (`tcc: error: undefined symbol 'strtoull'` on Windows); own 64-bit parser, tested
against `strtoull` on 200,000 numbers. Bytes of every ROM unchanged (19,668 B). Checks:
`asmoptcheck.py` v1.2 (stale macros), `simbascheck.py` v1.1 (number options).

**v3.10: 8bitworkshop top `mc14500_top.v` v0.7 drops a CR that follows a character in terminal
column 31** (the 32-column terminal wraps by itself, so each 32-character Mandelbrot row
of the showcase, BASIC line 830, was followed by a blank row). No BASIC, ROM or other
Verilog change; new check `tb_8bw/check_wrap.py` v1.0 (fails on v0.6, passes on v0.7),
`check.py` v1.2. The showcase RAM image `ram_pbasic.hex` is built by `mk_8bw_ram.py`
from the interpreter tests' image builder (line format `lo hi L text CR`), not by
`sim14500 --bas`, and matches `pbasic_showcase.bas` line for line.

**v3.9 (documentation and tools only; the interpreter is still V1.7, 19,668 B): size and
speed optimisation is closed, and the differences between the Verilog model, the KiCad
sheet and a real MC14500B are written down.** `optimisation_summary.md` has every pass in
one table (ROM 28,894 B for the straight port, 18,991 B at v1.1, 19,668 B now; loop
benchmark -70.6% and Mandelbrot point -78.3% clocks against v1.1), what each kind of
change cost, the ideas left and why they were not done. `VerilogImpl/computer/ARCHITECTURE.md`
v1.1 has the new section "Model, schematic and silicon": five differences between the chip
and `MC14500.v` (the important one: **a real MC14500B skips the instruction after `rtn`,
the model does not**), eight between the sheet and `computer.v` (the sheet clocks U22/U24
from CLK2, cannot clear the counters in reset as drawn, has no `S0_win` gate, no page latch
and no receive pin), with evidence and what each fix would change. Results that matter to
the software: the ROM is safe either way on the `rtn` question (the model with the skip
added passes all 29 tests, `tools/hwvariants.sh rtnskip`), no `skz` or `rtn` site in
`mcbasic.bin` skips an instruction on ports 1 to 4 (`tools/skipscan.py`), and the model's
timing is only right for one CPU clock phase (the sheet's DIA/DIB clock or the opposite CPU
phase fails 15 of 15 quick tests). Open: scope X1 against X2 on the board. New tools:
`hwvariants.sh` v1.0, `skipscan.py` v1.0, `regress.sh` v1.16 (`QUICK=1`). The Verilog is
unchanged.


**V1.7 (assembler pass 2: partial `dr` loads and `callslo`): `mcbasic.asm` v1.7 is 19,668 bytes
(-320 vs v1.6, -1.6%; 13,100 of the 32,768 free), banner `MC14500 pBASIC V1.7`,
`interp_test.py` v1.14, about 0.9% fewer clocks; `regress.sh` v1.15 29/29 (Verilator
and C simulator).** Loop benchmark 1,664,536 clocks (-0.9% vs v1.6), Mandelbrot point
8,883,732 (-0.9%), loop after 20 lines 2,260,336 (-0.9%), showcase up to one Mandelbrot
row 231,452,148 (-0.8%); output identical. The only change to the interpreter source is
the banner; the Verilog is unchanged. What changed (all in `asm14500.c` v1.1,
`macros.txt` and the tools):

- **`dr` partial loads** (switch `-nodr`): the jump register is a 16-bit shift register,
  so `ldi dr,X` (15 stores) only needs the last k stores when `dr` already holds the
  high 15-k bits of X, and none when it holds X. `dr` is known after reset, after an
  `ldi dr`, and at the instruction after a `jmp` (a taken `jmp` leaves `dr` = that
  address, so also after every call return). The decisions depend on addresses, so
  they are taken only against an address that is already final (or an exact match),
  with a safety margin for forward targets, iterated to a fixed point (4 rounds on
  `mcbasic.asm`, no forbidden sites) and verified against the final layout. 123 loads
  shortened (246 B) and 5 removed (75 B); `-nodr` assembles v1.7 to 19,938 B (-270 B).
  Assumption (documented): the instruction after a call is reached by the callee's
  `return`; code that returns another way needs `-nodr`.
- **`callslo`** (new macro, `calls` without the high-byte store): `calls X,H,L` becomes
  `callslo` when an earlier `calls` with the same H in the same straight line left the
  same high byte in RAM[H] and no callee in between can rewrite the cell (the assembler
  follows every path from the callee, through nested calls, and collects the slots it
  can reach; naming the cell, a computed jump or an unknown label also forget it).
  Only 3 of 50 `calls` sites qualify on `mcbasic.asm` (the `prdig` calls of `prt16`):
  the recursive group (`expr`, `getrhs`, `atom`, `atom0`) can rewrite its own cells, and
  most other sites are separated by labels or a page boundary. 51 B before the other
  passes; the end result is -32 B because callhi loses one `call` site to the shifted
  layout. Switched off by `-nocallhi`.
- Sizes of the v1.7 source by switch: `-noopt` 22,183; `-noregs` (callhi/callslo only)
  21,826; `-nocallhi` 19,833; `-nodr` 19,938; `-nodr -nocallhi` 20,150; `-nortn`
  19,913; default 19,668.
- Tooling: `asmoptcheck.py` v1.1 (dr and callshi cases, `-nodr` in the option and Tholin
  matrices, 12 builds each), `fuzz_asmopt.py` v1.2 (modes `dr`: random control-flow
  graphs, and `slots`: dense `calls` runs across page boundaries; mutants of the
  analysis that drop the callee, the cell-name or the label rule are all caught),
  `marlint.py` v1.3 (`callslo`). `interp_test.py` v1.14.
- **Simulator fix: `sim14500 --bas`** (v1.4). A user ran `sim14500 mcbasic.bin --bas
  showcase.bas` and `LIST` showed `RINT "..."`, `=5`, `F N=0 GOTO 80`: `--bas` (simulator
  v1.1 to v1.3) stored each line as `lo hi text CR`, without the length byte L that the
  interpreter has used since v1.4 (`lo hi L text CR`, L = text length + 2), so the first
  character of every line was read as L. Fixed (L written, a line costs text + 4 bytes of
  the 1,792-byte store, a line over 253 characters is refused); `simbascheck.py` v1.0 is
  new regress test 29 `sim_bas` (it fails on simulator v1.3 with 6 failed checks). Not an
  interpreter bug: `interp_test.py ram_image` and the 8bitworkshop images always had L.
- Measured and not done: `at_par` copy loops (the five slot pairs moved by a shared
  `par_copy` loop over contiguous cells, 8 bytes + T2 unrolled): -571 B (19,668 ->
  19,097) but the Mandelbrot point +12.4% clocks (8,855,880 -> 9,951,900), the
  showcase row +8.1%, the loop benchmark +1.2% (part of that, +1.1% and +137 B, is the
  loss of the tuned slot-cell placement alone). Decimal printing was left alone as
  requested (-250 to -350 B, number printing about 2.6x slower).
- Ideas left: register state joined at labels (dataflow), `par_copy` with a retuned
  cell placement (would recover about 140 B and 1% of the clocks of the above), decimal
  print by a /10 loop.

**V1.6 (assembler optimisation, size and speed pass 6): `mcbasic.asm` v1.6 is 19,988 bytes
(-2,387 vs v1.5, -10.7%; 12,780 of the 32,768 free), banner `MC14500 pBASIC V1.6`,
`interp_test.py` v1.13, and 8 to 9% fewer clocks; `regress.sh` v1.14 28/28.**
Loop benchmark 1,680,320 clocks (-9.3% vs v1.5), Mandelbrot point 8,961,768 (-8.4%),
loop after 20 lines 2,281,080 (-9.3%), showcase up to one Mandelbrot row 233,332,948
(-8.1%); output identical. The Verilog is unchanged. What changed:

- **Assembler: `asm14500.c` (v1.0)**, one C99 file (gcc, clang, tcc; no Mono) replaces
  the C# `Program.cs` (frozen at v1.1, the optimising C# draft it was ported from is
  `ASM/archive/Program_v1.2.cs.txt`; the two produce identical bytes). Optimisations
  on by default, each reported on the console and in the new listing (`.lst`:
  options, optimisation reports, symbol table, every statement with address and size,
  `-verbose` expands macros, closing `Symbols:` table with USED/UNUSED): **callhi**
  (a `call` whose RAM[255] already holds the right high byte becomes `calllo`: 18 of
  61 call sites) and **regs** (redundant `ld 0`/`ldc 0` removed, `mar` loads shifted
  only by the changed bits, `rtn` + `nopo 0` to clear `mar`). The v1.6 source is
  22,183 B with `-noopt`, 21,894 with callhi only, 20,150 with regs only and
  19,988 with both (the per-option savings overlap); on the unchanged v1.5 source
  the assembler alone takes 22,375 -> 20,564 B (-1,811), including the `call`
  macro loading its low block first. Options `-verbose -noopt -nocallhi -noregs -nortn -nolint
  -help`; `-noopt` gives the bytes of the old assembler. New RR lint (warns where
  `sti`/`ldi dob` assume RR = 1: it found a latent bug in Tholin's `mul.asm`, fixed
  with an `ldi rr,1`). Documented in `ASM/instructions.md` v1.10, section "The
  assembler (asm14500)", and `BASIC/tools/simulator_and_assembler.md` v1.1.
- Return-slot cells reassigned (high/low address bytes of a slot differ in few
  bits): -377 B (20,564 -> 20,187).
- **LIST does not save the interpreter pointer** (-148 B): a `LIST` that runs as
  a statement of a program ends the run like `END` (KNOWN LIMITATION, added to the
  header); at the prompt nothing changes. `interp_test.py` v1.14 models this; the
  fuzzer no longer stores `LIST` in program lines.
- **Fall-throughs** (-51 B, hottest path first): `dsp_sv` falls into `dispatch_ret`,
  `isletter` into `ret_common`, `put` into `incip`, the variable path of `atom0`
  into `atom0_ret`. Checked and not worth it: `dsp_list` into `dsp_stop` (the loop
  test needs its own jump either way) and the loop rotations. A skipped block is
  at least 36 bytes in `mcbasic.asm`, so a one-instruction `skz` skip has no site;
  `oen` gating covers only `sto`/`stoc` (`str`, `nopo`, `jmp` are not gated), so it
  has none either.
- Tooling: native `asm14500` everywhere (`asmexe.py` builds it on demand);
  `sim14500` v1.3 `--rtnskip`; `asmoptcheck.py` (options, lint, Tholin's programs
  `hellorld`, `13_hellorlds_advanced`, `mul`, `mandelbrot` built five ways and
  compared, random-program fuzz with and without `--rtnskip`) is regress test 28.
- Ideas measured or estimated and not done (the `calls` slot high-byte elision and the `dr`
  partial loads were done in V1.7): `calls` slot high-byte elision, `dr`
  partial loads (about -212 B, address dependent), register state joined at labels
  (dataflow), `at_par` copy loops (about -1,000 B, +10% on the Mandelbrot point),
  decimal print by a /10 loop (-250 to -350 B).

**V1.5 (size pass 5): `mcbasic.asm` v1.5 is 22,375 bytes (-684 vs v1.4, -3.0%;
10,393 of the 32,768 free), banner `MC14500 pBASIC V1.5`, `interp_test.py` v1.12,
and 1.6 to 2.3% fewer clocks, with no behaviour change.** Loop benchmark
1,852,448 clocks (-2.3%), Mandelbrot point 9,779,312 (-1.8%), loop after 20 lines
2,515,384 (-2.0%), showcase up to one Mandelbrot row 253,953,508 (-1.6%, output
identical to v1.3 and v1.4). The Verilog is unchanged. Brief: only steps that are
almost ROM-size free for speed, then size savings off the hot path
(`speed_report.md` v1.5 section, `size_report.md`). What changed:

- Speed, +27 B: the dispatch keyword compare order is `P I G W A E R N L`
  (most common statement first), the operator chain order is `+ < * / - =`
  (measured frequencies), and `ex_lp` tests bit 5 of `CHAR` with six `ld dia`
  reads before the compare chain (every operator character has bit 5 set; CR
  and letters, the usual ends of an expression, have it clear), so those skip
  the six `eqli` compares.
- Size: two consecutive conditional jumps to the same target share one
  `ldi dr` (`ipispe`, `findline`, `ex_eq` and the multiply and divide
  loops: -96 B);
  `par_save` / `par_rest` are inlined into `at_par` and `isdigit` into `main`
  (routines gone; `at_par` saves 240 instructions per `(`); `ldmi X,K` followed
  by the same constant becomes `str`; `IDX` is the absolute IBUF address; `ipispe`
  has one exit; `*` and `/` share the sign fix tail; `atom0`'s error tail is
  shared with "missing `)`"; `pnum` enters its loop through the `incip` that
  consumes the first digit (-114 B for +17 instructions per number).
- `ARCHITECTURE.md` (`ASM/interp/`) is v1.1 and describes the above. The
  hardware reference `VerilogImpl/computer/ARCHITECTURE.md` v1.0 and the doc
  fixes of the same PR (`instructions.md` v1.9 section "Skipped instructions
  and RTN", comment-only notes in `computer.v` and `MC14500.v`, KiCad status in
  the READMEs) were added alongside; no Verilog behaviour changed.
- Ideas measured or estimated and not done: `at_par` copy loops (about -1,000 B
  but about +10% on the Mandelbrot point), decimal print by a /10 loop (-250 to
  -350 B, number printing about 2.6x slower), leaf calls sharing the high-byte
  store (needs assembler support), `LIST` not restoring `IP` (-144 B, changes
  `LIST` inside a program), GOTO hint without the HN cells (about -80 B).

**V1.4 (speed pass 4): the program store carries a length byte per line, GOTO
remembers its last target, the number parser and the expression atoms are
inlined, division skips powers of two.** `mcbasic.asm` v1.4 is 23,059 bytes
(+2,910 vs v1.3, +14.4%; +21.4% vs v1.1), banner `MC14500 pBASIC V1.4`,
`interp_test.py` v1.11; versus v1.3 the loop benchmark takes 43.2% fewer clocks
(1,895,652), the Mandelbrot point 54.2% fewer (9,957,100) and a loop placed
after 20 lines 71.7% fewer (2,566,828); versus v1.1 -66.5% and -75.7%. The whole
pBASIC showcase up to one Mandelbrot row (`pbasic_showcase_1row.bas`, 32 points)
takes 258,095,140 clocks, v1.3 took 1,062,994,100 (-75.7%). Output is identical
to v1.3 on all four. The Verilog is unchanged. Details and the step
table are in `speed_report.md`. What changed in the design:

- **Stored line format is now `<number lo><number hi><L><text><CR>`** with
  `L` = text length + 2 (the distance from the L byte to the next header), so
  `findline` hops from line to line (about 960 instructions a line, was about
  4,000) and a line costs text + 4 bytes. The editor computes and writes `L`,
  `LIST` and the run loop skip three header bytes, `interp_test.py` v1.11
  builds RAM images in this format (`ram_image`) and its store model and `oom`
  set know the 4-byte overhead. Anything that builds program images by hand
  must write the `L` byte.
- **GOTO hint** in page-0 cells 150-153 (`HNLO/HNHI` line number, `HPLO/HPHI`
  header address; `HPHI = 0` = none; these were the last free cells, so the stress
  sentinel band now starts at 154): `findline` starts there when the wanted line
  is not lower than the hint, GOTO sets it, reset / `NEW` / any edit clear it.
  The `hint` set has cases for repeat, nearer and farther targets and for a hint
  left beyond or inside a rewritten program; mutation checks (hint not cleared by
  the editor or `NEW`) fail `interp_hint` (the new 27th test, `regress.sh` v1.13;
  its own set because the Verilator testbench takes at most 1,024 input bytes and
  `prog` is at 1,015).
- `pnum` takes its first digit from `RAM[DIGIT]` (callers: the main loop after
  its digit test, `atom0` with its inlined test) and inlines everything it called;
  `shl16` is gone. `atom0` expects `CHAR` = first non-space (`atom` skips, also
  after a unary minus). Division strips common factors of two and normalises the
  dividend. `incip`, `skipsp` and `skipeol` touch IP's high byte only on carry.
- Cost model change: a `call`/`return` pair is 103 instructions, and the
  parser makes about 2,000 per Mandelbrot point, which is why inlining the
  small leaves paid. The dearest step per clock saved is the GOTO hint
  (+467 bytes for -4.7% on the Mandelbrot point, but -35% on a loop placed after
  20 lines); see the table in `speed_report.md`.

**V1.3: the banner is staged by the new assembler directive `rset`** (`ASM/Program.cs`
v1.1, documented in `instructions.md` v1.8): 22 cells in 208 bytes instead of 396,
`mcbasic.asm` v1.3 is 20,149 bytes (-188 vs v1.2; +6.1% vs v1.1), banner
`MC14500 pBASIC V1.3`, `interp_test.py` v1.10; clocks unchanged except 752 once per
reset. Assembler output for programs without `rset` is byte-identical to v1.0.
`regress.sh` v1.12 has 26 tests (added `rset_test`, the hardware check of the
directive, and `rset_errors`, `tools/rsetcheck.py`); 26/26 on Verilator and on
the C simulator. `tools/simulator_and_assembler.md` is the guide to the assembler
and the C simulator (build, source format, options, tests, gotchas).

**V1.2 (speed passes): private return slots, leaf inlining, LSB-first multiply,
parenthesis cycle on slots.**
`calls name,H,L` enters a routine with its return address in its own two cells
(no `enter`/`leave`); every routine that calls another one uses it (twelve),
including the formerly recursive `expr1`/`getrhs`/`atom`/`atom0` group: only a
`(` can re-enter that cycle, so `at_par` saves the slots (and T2) on the
software stack with `par_save` / `par_rest` and nests at most 5 deep (error
`!0` beyond). `skipeol` and `add16` are leaves with their callees inlined,
`add16` uses the native `add_nz`/`adc_nz` chain, `*` runs LSB first and stops
when the multiplier is used up (new macros `lsr_nz` / `rrc_nz`), and the banner
is printed by entering `pr_str` directly. `mcbasic.asm` v1.2 is 20,337 bytes
(+7.1% vs v1.1), banner `MC14500 pBASIC V1.2`; loop benchmark -41.0% clocks,
`interp_test.py` v1.9; Mandelbrot point -46.9%; regression 24/24 (v1.2). See
`speed_report.md` (also what is left) and `instructions.md` v1.7. The slots
are a cheaper variant of candidate 2 below; candidate 4 was done in v1.1.
A fast C simulator of `computer.v`
(`tools/sim14500.c`, run it with `RUNSIM=runsim_c.sh bash tools/regress.sh`) runs
the same regression in about 20 s and is cycle-accurate to within one clock on
the 64M / 92M-clock benchmark runs; Verilator stays the reference.
`tools/arithcheck.py` checks `*`, `+` and `-` against Python on 1,225+ operand pairs each.

**V1.1 (size pass): `mcbasic.asm` v1.1 is 18,991 bytes (28,894 for v1.0;
18,490 before the banner), same behaviour apart from the reset banner
`MC14500 pBASIC V1.1` (+501 bytes, printed through PRINT's `pr_str` loop; the
test model `interp_test.py` v1.7 expects it), ~25-30% fewer clocks, regression
23/23.** See `size_report.md`;
`ASM/instructions.md` v1.5 documents the macro changes (`call` 51 B, `eqli`
9 B, new `_nz` / `jmpr` / `ldr1` / `cpw`). Byte counts and the 74-byte
non-leaf cost quoted below are the v1.0 figures, and the sections below that describe `enter`/`leave`,
`push_ret` and `leave_ret` are the v1.0/v1.1 design (v1.2 no longer uses them; see
`speed_report.md`).

**V1.0: feature-complete against pBASIC65c02** (`ASM/interp/mcbasic.asm`
v1.0, 28,894 bytes of the 32,768 available, 3,874 free). Everything pBASIC
has is there (`A=expr`, `PRINT`, `WR`, `ASK`, `IF`, `GOTO`, `RUN`, `END`,
`NEW`, `LIST`, `+ - * / = <`, unary minus, line editing) plus `!0` and `!3`
errors, which pBASIC lists as unimplemented, a 40-character line limit instead
of a crash, and parentheses (5 deep). pBASIC's own showcase program ran
correctly on the simulator (one Mandelbrot row; see "Optimisation plan").
Not built: `>` (write `B<A`), GOSUB/FOR, backspace, break key (pBASIC has
none of these either; its GETLINE says "no Backspace support"). Regression: **22/22** (13 unit tests plus the interpreter run
as nine transcripts and checks: `imm`, `prog`, `arith`, `paren`, `ask`,
`stress` (+ a stack-depth check), `oom`, `show`), each compared with an
independent Python model and each shown to fail for deliberately broken
copies of the code. The built-in showcase program (`ASM/interp/showcase.bas`)
is preloaded into RAM by the testbench (`+ram=`) and runs correctly.
`mandelbrot.asm` still assembles byte-identical to the build with upstream's
`macros.txt` (macros.txt and instructions.md did not change after v2.3).
KNOWN LIMITATIONS lives in the `mcbasic.asm` header (keep it in step with
the code).

## How to resume (10 minutes)

This file lives in the fork `VinCBR900/misc-computers`, branch `main`
(upstream base: `89Mods/misc-computers` commit `88930ac`; `git diff 88930ac`
shows every change). Paths below are from the repository root.

1. `apt-get update && apt-get install -y gcc verilator` (used: gcc, Verilator
   5.020; Mono is no longer needed). `apt-get update` must come first in a
   fresh sandbox. `tcc` also compiles `asm14500.c` and `sim14500.c`.
2. Clone the fork.
3. Build and run the regression:
   ```
   bash MC14500/BASIC/tools/build.sh MC14500        # asm14500 (repo root, ignored by git) and VerilogImpl/computer/obj_dir/Vtb
   MC14500_ROOT=$PWD/MC14500 bash MC14500/BASIC/tools/regress.sh /tmp/out
   ```
   Expected last line: `passed=29 failed=0` (about 4 minutes on Verilator once built; `RUNSIM=runsim_c.sh` uses the C simulator and takes about 20 s). Use
   `bash` as shown. Single test: `MC14500_ROOT=$PWD/MC14500 bash MC14500/BASIC/tools/runsim.sh test_pgms/pnum_test.asm /tmp/o.out +hex +idleclks=400000 +maxclks=30000000`.
4. If any file you expect is missing, ask Vincent before rebuilding anything
   from memory (his standing rule).

## Decisions 

Carried over from v1:
- RAM: full 2 KB through a page-select register (8 pages x 256 bytes), not
  a flat 11-bit MAR. The latch is a dedicated 3-bit register at I/O 5/6/7
  (scratchpad 11-13 are `adc`'s own full-adder scratch — never reuse them).
- Serial input `UART_rx` at I/O address 10; async bit-banged receive
  (`rxdelh`/`rxdel`/`rxbit`). **Delay constants are placeholders** (see
  Open items).
- Integers signed 16-bit. Operators `= + - * / <` (v0.3), parentheses (v0.4).
  Statements IF, PRINT, GOTO, WR, RUN (+ END, NEW, LIST). Evaluation strictly
  left to right, no precedence.
- Math library: one subtract-with-borrow primitive; `A+B` is `A-(0-B)`.
  `*` and `/` were added in v0.3 (see below).
- Statement dispatch: peek the line's *second* character; not a letter
  (A-Z) means implicit assignment to the one-letter variable in character 1
  (no LET keyword); a letter means try the first character against the
  statement set. `P=5` is assignment, `PR` is PRINT (`dispatch_test2.asm`).

New this session:
- **Page-0 map**

  | Address | Name | Purpose |
  |---|---|---|
  | 0-7 | T0-T3 | 16-bit scratch words (lo, hi); T0 is the evaluator/PNUM result |
  | 8-9 / 10-11 / 12-13 | IP / PE / LP | 16-bit pointers (lo, hi); hi = RAM page |
  | 14-31 | misc scratch | CHAR=14, DIGIT=15 so far; rest free (VAROFF, VARLETTER, error code...) |
  | 32-83 | VARS | A-Z, 2 bytes each, lo then hi |
  | 84-124 | IBUF | 41-byte input line |
  | 125-153 | spare | slack |
  | 154-249 | stack | 96 bytes, grows down from 249 |
  | 250 | SPADDR | software stack pointer (250 = empty) |
  | 251 | spare | |
  | 252-253 | call slot B | `callb`/`returnb`/`enter` (LSB, MSB) |
  | 254-255 | call slot A | `call`/`return` (LSB, MSB) |

  Program text lives flat in pages 1-7 = `$0100`-`$07FF` (1,792 bytes),
  addressed by 16-bit pointers whose high byte is the page number (bits 3-7
  ignored by `pagr`, so the caller must keep pointers inside `$0000`-`$07FF`).
  The line buffer is page 0, i.e. pointer high byte 0 — no special case.
  **Note:** `varstore_test.asm` still uses its old ad-hoc layout
  (VARBASE=100); the interpreter will use VARS=32 above. Re-base when integrating.
- **Software call stack** (`callb`, `returnb`, `enter`, `leave` in
  `macros.txt`, helpers `push_ret`/`leave_ret` supplied by the program):
  `call` keeps ONE return address, so any routine that calls another must
  start with `enter` and end with `leave` (non-leaf). Leaf routines use plain
  `call`/`return`. `push_ret`/`leave_ret` are reached through the second slot
  (252/253) so they are leaves. Reference copies: `stack_test.asm`.
  Cost per non-leaf routine: 74 bytes; helpers 333 + 343 bytes once.
- **Page rule:** `call`/`return`/`enter`/`leave` and the stack use the
  *currently selected* page. Any routine that changes page (`pagr`/`page n`)
  must restore `page 0` before it returns. `fetch` and `store` do.
- **`pagr [dia|dib]`** (new macro, 6 bytes): sets the page from a register
  (low 3 bits, LSB first to I/O 5,6,7). `instructions.md` is now v1.3.
- **Decimal literals:** `T0 = T0*10 + digit` via shifts, wrapping mod 65536
  (like pBASIC, no overflow error); a value of 40000 therefore reads as
  -25536 once printed signed.
- **RX poll loop:** new code must use the tight three-instruction poll with
  the `ldi dr,rx_wait` hoisted out of the loop (see Lessons 12).

- **Math library (resolved):** the evaluator follows the one-subtract-
  primitive decision. `sub16` (T0 = T1 - T0) is the only chain; `neg16`
  (T0 = -T0, needed for unary minus anyway) and `add16` (= `neg16` then
  `sub16`, so A+B = A-(0-B)) sit on top. (v1.2 relaxed this for speed: `add16`
  is now a leaf with its own `add_nz`/`adc_nz` chain, the same size as the
  inlined `sub_nz` chain it replaced.) `mul10add` in `pnum` now uses
  `add16` instead of its own inline add/adc (940 -> 480 bytes).
- **Evaluator (step 7a, `expr_test.asm`):** `expr := atom {(+|-|=) atom}`,
  `atom := [-] atom0`, `atom0 := number | A-Z`. Result in T0; `=` gives $FFFF
  / 0 like pBASIC; left operand parked in T2 while the right atom is parsed
  (pnum uses T1 as scratch); RAM[ERR]=1 if an atom is neither digit nor
  letter (that atom reads as 0, IP not advanced) — callers check ERR, the
  error *message* comes at step 8. Only one unary minus ("--5" is not
  supported). Parentheses need a data stack for the left operand: step 7b,
  built in mcbasic v0.4 (below).

- **Program store and run loop (step 8, `mcbasic.asm` v0.2):** lines are
  stored as `<number lo><number hi><text><CR>` from `$0100` (v1.4 adds an `L` byte after the number, see Status); `PE` (10/11) is
  the end. Editing is append-only like pBASIC: a typed number must be
  greater than every stored one, or equal to the LAST one (replace / delete
  with empty text); otherwise `!5`. Numbers are 0..32767 (unsigned compare
  through `sub16`'s carry). `IP` is the single working pointer for scanning
  (`findline`), listing and running; `LP` saves a position or `IP` itself.
  Statements that change flow set `IP` to a line header and `JUMP = 1`
  (`GOTO` found line, `RUN` = `$0100`, `END` = `PE`, `NEW` = `PE:=$0100`
  then `RUN`); `runlp` loops until `IP == PE`, `ERR`, or a jump. `IF` calls
  `dispatch` recursively. The store is bounds-checked (`put`, `!3`).
- **Operators `* / <` (mcbasic v0.3, my choice within "do as you prefer"):**
  `mul16` is MSB-first shift-and-add (product in T0, multiplier copy in T3,
  16 iterations, `shl16` + `add16`), wrapping like `+`. `div16` is restoring
  division on magnitudes (remainder T1, divisor T2, quotient T3, `sub16` with
  its carry as the compare), result sign = sign(left) xor sign(right) kept in
  `MDSGN`; truncates toward zero; `-32768 / -1` gives -32768. Division by 0
  gives error `!2`, but an error already set (e.g. `5/` with a missing right
  operand, `!0`) is kept. `lt16` flips both sign bits and uses `sub16`, so
  `<` is a signed compare giving -1 / 0 like `=`. `expr1` stops at the first
  error (checks `ERR` each iteration), so one bad expression prints one `!c`.
  `>` was not built (write `B<A`).
- **Parentheses (mcbasic v0.4):** `expr` = clear `ERR` and `PDEP`, then `expr1`
  (the loop). `atom0` on `(` checks `PDEP` < 5 (else `!0`), increments it,
  pushes the pending left operand T2 on the software stack (copy to RAM
  254/255, then `callb push_ret`), calls `expr1` recursively, `popw` (new
  leaf, 16-bit pop into T2) restores T2, decrements `PDEP`, and requires `)`
  (else `!0`). Measured stack use of the deepest nesting I could construct
  (`interp_test.py stress`): 78 of 96 bytes (lowest address 172, limit 154);
  random stress lines reached 76. The spare area 125-153 stayed intact
  (sentinel `$A5` bytes preloaded, dumped with `+ramdump=`).
- **ASK (mcbasic v0.5, V1.0):** pBASIC's INPUT. `dispatch` sends first letter
  `A` (second character a letter) to `stmt_ask`: skip spaces, the next
  character must be a letter (else `!4`, nothing read), remember the variable
  address in `VSAVE`, save `IP` in `LP`, call the normal `getline` (echoed,
  CR LF, no prompt), point `IP` at `IBUF`, evaluate with `expr`, restore `IP`,
  and store unless `ERR` is set (a bad line gives `!0`/`!2`, leaves the
  variable alone and stops a run). The model takes the NEXT typed line as the
  ASK input, so test sets can interleave answers. It costs 888 bytes (nine
  `call`s at 56 bytes each is most of it). The showcase asks for a number
  near its end (`615`-`617`) and the `show` set answers `12`.
- **Demo build / RAM preload:** the assembler has no conditionals, so
  `interp/mk_demo.py` produces `mcbasic_demo.asm` = `mcbasic.asm` without
  the one `call newprog ; COLD` line, so `PE` preloaded by `+ram=` survives
  reset. `interp_test.py <set> ram` writes the `+ram=` image (`PE` at page 0
  offsets 10/11, program text from `$0100`).

## Tests (all in `ASM/test_pgms/`, run with `+hex`)

Expected output is hex bytes of everything transmitted. Default tb mode
(no `+hex`) silently drops bytes that are 0 or have bit 7 set — that is
stock `tb.v` behaviour, not a bug in the programs.

| Test | Version | Validates | Expected (hex) | Extra plusargs | ROM bytes |
|---|---|---|---|---|---|
| `page_test` | 1.0 | paged RAM | `41 5a` | | 481 |
| `rx_test` | 1.0 | UART_rx + rxbit | `42` | `+rxhex=42` | 336 |
| `echo_loop_test` | 1.0 | call/return + RX loop | `42 4b` | `+rxhex=424b` | 445 |
| `repl_line_test` | 1.0 | line reader | `3e 20 48 49 0d 0a 3e 20` | `+rxhex=48490d` | 1,717 |
| `dispatch_test` | - | **superseded** first-char dispatch (do not build on) | not run | | 4,753 |
| `dispatch_test2` | 1.0 | corrected dispatch | `> P=P=\r\n> PRPR\r\n> X=X=\r\n> ` | `+rxhex=503d0d50520d583d0d` | 5,146 |
| `sub16_test` | 1.0 | 16-bit subtract chain | `bc 02` (700) | | 859 |
| `addneg16_test` | 1.0 | negate, add via sub | `d4 fe c2 01` | | 2,079 |
| `varstore_test` | 1.3 | variable address math, X A Y Z + guards, stack balanced | `d2 04 e7 03 11 22 33 44 ee ee fa` | | 5,079 |
| `stack_test` | 1.0 | nested calls, recursion depth 6, SP balanced | `61 62 63 43 42 41 2a 2a 2a 2a 2a 23 23 23 23 23 4d fa` | | 2,601 |
| `page_ptr_test` | 1.0 | `pagr`, fetch/store/incip/nextch, page 1->2 boundary, all 8 pages distinct, `$07FF`, SP balanced | `57 58 59 5a 02 03 30 31 32 33 34 35 36 37 45 fa` | | 4,265 |
| `pnum_test` | 1.1 | skipsp/isdigit/shl16/mul10add/pnum + neg16/sub16/add16, 12 cases (wrap, carry, `/` `:` boundaries); v1.0 archived (inline add) | 36 bytes, see file header | | 5,908 |
| `ram_preload_test` | 1.0 | tb `+ram=` preload lands at the right (page, offset), unlisted bytes are 0 | `11 22 33 44 a5 55 00` | `+ram=test_pgms/ram_preload_test.hex` | 1,392 |
| `expr_test` | 1.0 | evaluator: 40 expressions (literals, variables incl. A/Z/Y, unary minus, `+ - =`, left-to-right, spaces, wrap, errors `a` `@` `[` `+` `5=`, equality hi-byte cases) + SP balanced | 161 bytes; table in the file header (from an independent Python reference) | | 13,935 |
| `interp_transcript` | mcbasic v1.0 | set `imm`: 65 typed immediate lines (assignment, PRINT forms, WR, numbers, wrap, errors, IF, blank/long lines, a digit-first line stores a program line) -> echo/response transcript | `interp_test.py imm expect` (independent Python model) | `+rxhex=` from `interp_test.py imm rx`, `+idleclks=3000000` | 28,894 |
| `interp_prog` | mcbasic v1.0 | set `prog`: line entry, replace/delete last, `!5` cases, LIST, RUN, GOTO (incl. hi-byte line numbers 266/300/522), IF nesting, END/NEW/RUN/LIST inside programs, `!1` mid-run | `interp_test.py prog expect` | as above with `prog` | 28,894 |
| `interp_hint` | mcbasic v1.4 | set `hint`: the GOTO hint - repeated, nearer and farther targets, edits / deletes / `NEW` after a GOTO (a hint left beyond or inside a rewritten program must not be used) | `interp_test.py hint expect` | as above with `hint` | 23,059 |
| `interp_arith` | mcbasic v1.0 | set `arith` (84 lines): `* / <` incl. signs, wrap, 32768 / 65535 operands, divide by 0 (`!2`, also in `A=1/0`), a missing right operand (`5*`, `5/`, `5<` give `!0`), no precedence (`2+3*4`), chains, `IF`/`WR` with the new operators | `interp_test.py arith expect` | as above with `arith` | 28,894 |
| `interp_paren` | mcbasic v1.0 | set `paren` (55 lines): nesting 1-5 (depth 6 gives `!0`), missing `)`, stray `)`, `()`, `(+)`, `5*(`, adjacent groups `(3)(4)`, unary minus, `IF`/`WR`/assignment with parentheses, divide by 0 inside parentheses, spaces inside | `interp_test.py paren expect` | as above with `paren` | 28,894 |
| `interp_ask` | mcbasic v1.0 | set `ask` (64 typed lines incl. answers): ASK with a number, an expression using variables, `-5*(2+3)`, spaces; `ASK 5` / `ASK` / `ask a` / `ASKF` (`!4`, nothing read); bad answers `+`, empty, `1/0` (variable unchanged); a 45-character answer (cut at 40); `AS F` (first-letter keyword); `IF 1 ASK G` and `IF 0 ASK G`; `A=3` still an assignment; a program that loops on ASK and ends on 0; a bad answer stopping a run; two ASKs in a row | `interp_test.py ask expect` | as above with `ask` | 28,894 |
| `interp_stress` | mcbasic v1.0 | set `stress`: 8 deepest-nesting lines with the page-0 stack band preloaded with `$A5` (125-249 up to v1.3, 154-249 from v1.4: cells 150-153 are the GOTO hint); transcript compare | `interp_test.py stress expect` | `+ram=` from `interp_test.py stress ram`, `+ramdump=<file>` | 28,894 |
| `interp_stack` | mcbasic v1.0 | same run as `interp_stress`: the dumped RAM must show the call stack never went below address 154 and the spare area intact (reached 172, 78 of 96 bytes) | `interp_test.py stress check <dump>` | | 28,894 |
| `interp_oom` | mcbasic v1.0 demo build | set `oom`: store preloaded to `$07F0` (a line boundary shares PE's low byte), exact fits, `!3`, replace-last-too-long loses the line | `interp_test.py oom expect` | demo build, `+ram=` from `interp_test.py oom ram` | 28,838 |
| `interp_show` | mcbasic v1.0 demo build | set `show`: `showcase.bas` preloaded (with `* / <`, parentheses and an ASK answered `12`); LIST, RUN, `12`, edit, RUN again | `interp_test.py show expect` | demo build, `+ram=` from `interp_test.py show ram`, `+idleclks=20000000` (GOTO scans are slow; run is about 296M clocks, ~50 s of wall time) | 28,838 |

Test sensitivity was checked by mutation: `page_ptr_test` fails (no output
or repeated digits) with the page select removed, stuck on page 1, or the
page restore removed; `pnum_test` fails for a dropped digit-add carry, a
digit limit of 11, a missing digit add, and a dropped inter-byte shift carry;
the interpreter transcripts failed for ten faults at v0.1 (no variable-address restore, no leading-zero logic, 41-char buffer, the `ldi rr,1` fix removed, trailing `;` newline, no negate in `prt16`, `WR` high byte, last-digit force, no `=` check, no keyword skip) and for 20 more at v0.2 (inverted line compare, no last-line check, a greater line accepted as the last, no store-full check, `IF` ignoring the low or high byte, no end-of-line skip in `runlp`, no 32767 limit, `LIST` not restoring `IP`, `GOTO` accepting a greater line, `PE` not moved at start or end of an edit, equality on the low byte only, end-of-program test on the low byte only, `JUMP` not cleared, header skip of one byte, `END` without `JUMP`, `NEW` without resetting `PE`, error not kept after `IF`, spaces not skipped before the stored text); one of them (a greater line accepted as the last) first survived and led to the added `25 A=9` case. At v0.3, 19 more faults were caught (`*` never adding, 15 iterations, no shift of the product, `/` without the dividend or divisor magnitude, no final sign, no carry into the remainder, no quotient bit, reversed compare, a zero check on the low byte only, an existing error overwritten by `!2`, 15 division iterations, sign from the dividend only, `<` without the sign flip on either side or inverted, no early exit after an error, `*` as `+`, `/` as `-`). At v0.4, 11 more (no push, no pop, no depth limit, limit 4, `)` not consumed, `(` not consumed, missing `)` accepted, no depth decrement, `popw` bytes swapped, wrong register pushed, inner expression clearing `ERR`). At v0.5, 13 more (ASK without the letter check, without `getline`, `IP` set to `IBUF+1`, `IP` not restored, `LP` not saved, storing after an error, variable address not restored, no store, variable address not saved, no `expr`, wrong error code, no `dispatch` entry, wrong dispatch letter); the 14th, a redundant `incip` after the variable letter, survived because it was equivalent, so I deleted it. Removing the `PDEP` clear from `expr` is an equivalent mutant in simulation (RAM starts as zeros); it stays for hardware. `expr_test` fails for eight faults (no high-byte compare in `eq16`, sub as
add, no unary negate, wrong left operand, letter range limits 26/27 and
`@`, no carry in `neg16`, variable high byte).

## Testbench (`VerilogImpl/computer/tb.v` v1.4, `bench.cpp` v1.1)

Stock v1.0 and v1.1, v1.2, v1.3 are archived under `VerilogImpl/computer/archive/`.
v1.2 raised the `+rxhex` limit from 256 to 1024 bytes. v1.3 adds `+ram=<file>`:
a `$readmemh` image in LOGICAL order (byte 0 = page 0 offset 0 ... 2047 =
page 7 offset 255, `@addr` allowed) written into the 6116 model's memory
array before reset, applying the board's bit reversal (physical address =
`{page, bitrev8(offset)}`, physical data = `bitrev8(byte)`, because MAR and
DOB are MSB-first shift registers). v1.4 adds `+ramdump=<file>`: at a clean finish (`+idleclks`/`+maxclks`) it writes the 2048 RAM bytes in the same logical order, one hex byte per line (used by `interp_stack` to check stack depth). Usage (all plusargs optional; none = stock behaviour): `+rom=<file.txt>`,
`+hex`, `+rxhex=<hex bytes>`, `+bitclks=N` (default 36), `+rxdelay=N`,
`+rxgap=N`, `+idleclks=N`, `+maxclks=N`, `+pctrace=N`, `+ram=<file>`, `+ramdump=<file>`. RX stimulus is
time-based like a real terminal and only starts a byte once the PC is at a
`ld 10` poll. `+idleclks`/`+maxclks` end the run cleanly through a new `done`
output (otherwise halt-loop tests only end at the wall-clock timeout).
Timing: 4 clk posedges per instruction; RX bit period 36 clks = 9
instructions. Why the tb was rewritten: the stock tb has no `UART_rx` and
drops bytes 0 / >=0x80; the handover's own tb was not in the zip or upstream
(Vincent approved writing a new one).

## Measured ROM cost (bytes, from assembled listings)

Macros: `jmp` 18, `call` 56, `return` 53, `callb` 56, `returnb` 53, `enter`
56, `leave` 18, `ldi mar`+`str` 10, `ldi dob` 8, `loda`/`lodb n` 10, `tfr`
11, `ldr mar,dia` 16, `cpy` 16, `inc`/`dec dia` 76, `adi`/`sui` 140,
`add`/`sub` 148, `lsl` 35, `eqli` 34, `ldmi` 18, `jz`/`jnz` 20, `page` 4,
`pagr` 6, `setup` 7, `txi` 202, `txd` 192, `rxdelh`+8x`rxbit` 75.
Routines: `push_ret` 333, `leave_ret` 343, `fetch` 126, `store` 126,
`incip` 243, `nextch` 186, `skipsp` 268, `isdigit` 256, `shl16` 161,
Interpreter routines (mcbasic v0.2 measurement): `main` 714, `start` 159, `getline` 893,
`dispatch` 1,670 (eight keywords), `stmt_print` 1,284, `stmt_let` 702,
`stmt_wr` 286, `stmt_if` 396, `stmt_goto` 440, `stmt_list` 1,084,
`stmt_run`/`new`/`end` 107/36/143, `edit` 1,769, `findline` 1,034, `runlp`
538, `skipeol` 250, `put` 286, `ipispe` 274, `getbody` 106, `ip2lp`/`lp2ip`/
`ip2pe` 125 each, `newprog` 89, `prt16` 855, `prdig` 924, `errchk` 434,
`isletter` 429, `atom0` 596, `skipword` 280, `varaddr` 259, `varload`/
`varstore` 246 each, `clrvars` 267, `rxbyte` 158, `crlf` 222, `putc` 255. `mul10add` 480 (was 940 with inline add), `pnum` 372, `neg16` 243,
`sub16` 407, `add16` 186, `eq16` 342, `varload` 895 (big: worth a squeeze
later), `atom0` 412, `atom` 436, `getrhs` 330, `expr` 786, `report`
(4 x `txd`) 861. Added in v0.3 / v0.4 (span between listing labels): `mul16` 591, `div16` 1,760, `lt16` 364, `expr` wrapper 166, `popw` 343, `*` `/` `<` cases in `expr1`/`atom0` about 600 (v0.3 total +3.3 KB, 26,605 bytes; v0.4 +1.4 KB, 28,006 bytes; v1.0 adds ASK, 888 bytes, 28,894).
Where the 28,006 bytes of v0.4 go, exactly (instruction sites times macro size):
`call` 171 x 56 = 9,576; `enter` 30 x 56 = 1,680; `return` 28 x 53 = 1,484;
`leave` 53 x 18 = 954; `callb`/`returnb` 109; so call/return overhead is
13,803 bytes, 49%. Then `loda` 184 x 10, `str` 103 x 10, `ldmi` 76 x 18, `cpy`
74 x 16 (together about 5.9 KB, 21%); `eqli` 63 x 34 = 2,142; jumps 2,176;
arithmetic macros (`inc`, `dec`, `adi`, `sui`, `lsl`, `rlc`, ...) 3,680, 13%. ROM ceiling is 32 KB (15-bit address); upstream
`mandelbrot` is 19,182 bytes. Because `txd`/`txi` are ~200 bytes inline,
all output must go through one shared transmit routine. Budget the ROM
again at step 8.

## Lessons (standing checklist; items 1-6 are from v1)

1. `return` clobbers `dia`; pass results in RAM across a return.
2. `txd` sends `dia`, not `dob`; use `txi X` for an immediate.
3. `loda n`/`lodb n` set `mar`; bare `loda`/`lodb` reload from the current
   `mar` (so `ldr mar,dia` then bare `loda` reads back a computed address).
   `lodb` does not clobber `dia`; park the second value in whichever of
   `dia`/`dib` is not used for the address math.
4. `end` stops the assembler reading the file; it must be the very last line.
5. Macro arguments must be one symbol or number — no `VARBASE+1`; define a
   named constant. (`equ` names such as `B0`..`B4` are the usual workaround.)
6. Scratchpad 11-13 are `adc` scratch; 10 is `UART_rx`.
7. `call` has one return slot: nested calls silently overwrite it (symptom:
   output repeats or hangs, no crash). Use `enter`/`leave` in non-leaf routines.
8. `[next]` in a macro only resolves when the macro is invoked directly from
   a source line; a macro called from inside another macro fails ("nextAddress
   -1"). That is why `enter` repeats the slot-write sequence instead of
   wrapping `callb`.
9. `macros.txt` has no comment syntax (any non-tab, non-empty line starts a
   new macro); version history for it lives in `instructions.md`.
10. `dia`/`dib` are used up after any operation; reload before reuse. `dob`
    keeps its value across `str`. `tfr dia,addr` means: store `dob` at `addr`,
    then reload `dia` from it. `inc`/`dec`/`lsl`/`add`... write their result to
    `dob`, so the idiom is `op dia` then `str addr`.
11. Carry conventions: `sui`/`sub` leave `cf`=1 when there was NO borrow (like
    6502 SBC), so after `sui dia,10` `cf`=0 means value < 10. `incc`/`rlc`/`adc`
    take `cf` as carry-in, so 16-bit chains are `op lo`, `str lo`, `loda hi`,
    `opc hi`, `str hi`; `cf` survives the `str`/`loda`/`call`/`return`.
12. RX phase: the original poll loop (`ldi dr,rx_wait` inside the loop = 20
    instructions = 80 clks vs a 36-clk bit) only catches 20 of 80 start-bit
    phases in simulation (failures are right-shifted bytes such as a1/d0/f4).
    A tight 3-instruction poll with `ldi dr` hoisted out of the loop passes
    80/80. Bit-period tolerance with the tight loop (rough, model only):
    36 and 38 clks pass, 34 passes half, <=32 or >=40 fail. The existing
    `rx_test`/`echo_loop_test`/`repl_line_test`/`dispatch_test2` still use the
    loose loop and pass only at the default phase; leave them unless Vincent
    says to retrofit.
13. Debug method that worked for `varstore_test`: list root-cause hypotheses,
    test the cheapest first. H-a assembler error (confirmed), H-b nested-call
    return clobber (confirmed: `nest_test` kept printing `b` then `a` and
    never reached the code after the nested call), H-c address-math bug (refuted: the same code without nesting
    printed the right values).
14. When verifying tests, mutate the code under test and confirm the test
    fails — a mutation that targets the wrong occurrence (e.g. the first
    `incc dia` in a file) can survive for a legitimate reason; check the diff.

15. `jc`/`jnc`/`jz`/`jnz` right after a `call` work: `cf`/`zf` survive
    `call`/`return`, so a leaf can return a status in `cf` (used by `varload`).
    `eqli dia,N` sets `zf` when equal (so `jz` = equal, `jnz` = different);
    `xor` sets `zf` when two registers are equal (used by `eq16`).
16. `neg dia` after `sec` is the 8-bit two's-complement negate; for 16 bits
    do `sec`, `neg dia`/`str lo`, `loda hi`, `neg dia`/`str hi` (carry flows).

17. **`ldi dob,N` needs RR = 1.** Unlike `ldi mar`/`ldi dr` it does not set
    RR itself; with RR = 0 the value is bitwise inverted. `ldr mar,[reg]` and
    the arithmetic macros leave RR = the last bit processed, so write
    `ldi rr,1` before a bare `ldi dob` that follows them (found via CR stored
    as `F2` and variables initialised to `FF`; documented in
    `instructions.md` v1.4). `ldmi` is safe (its `ldi mar` sets RR first).
18. Byte moves into paged/indirect RAM: put the DATA in `dib` (`lodb`), the
    address in `dia` (`ldr mar,dia`), then `cpy dib` / `str` — computing the
    address with `inc`/`adi` writes `dob`, so data must not be parked there.
19. Transcript testing: feed lines with `+rxhex=` and compare the whole
    echo/response stream to a separately written model; this found the RR bug
    that no unit test had touched.
20. A test run that ends with "idle for N clks" can be a slow program, not a
    hang: `GOTO` scans the program from line 1 at roughly 600 clocks per
    stored character, so the showcase needs `+idleclks=40000000`.
21. For test sets with preloaded RAM the demo build is needed (see Decisions);
    a mutation that survives is worth a new case — `edit` accepting a
    "greater" line when it happened to be the last was only caught after
    adding `25 A=9` between lines 20 and 30.
22. `eqli dia,N` (like every operation) uses up `dia`: after `eqli dia,5`
    reload with `loda X` before `inc dia` (the paren-depth limit silently did
    not work until a mutation test showed it).
23. An expression must stop at its first error: a later error (`div16` by
    zero after a syntax error, `5/`) must not overwrite an earlier code, and
    the loop checks `ERR` each iteration, so one bad expression prints one `!c`.
24. Stack depth is measured, not assumed: preload the spare area with a
    sentinel (`$A5`) through `+ram=`, run the deepest-nesting lines, dump RAM
    with `+ramdump=` and find the lowest touched stack address (172 = 78 of 96
    bytes; spare 125-153 untouched). Analytic bound about 82-90 bytes.
25. Parallel mutation runs need separate output files (`tset`-style names
    derived from asm and set); long runs go in the background (nohup) so a
    10-minute tool timeout does not kill them.

26. Measure before optimising: a dynamic profile (`BASIC/tools/perf/prof.py` on a
    `+pctrace=` capture) showed 41% of all executed instructions inside
    `push_ret`/`leave_ret`, not in the arithmetic, and that 16-bit macros
    would not help (macros are unrolled inline; shared routines are the saving).

## Open items

- **Baud / delay calibration** against a real clock frequency (`rxdelh` 3
  nops, `rxdel` 7 nops, `udel(i)` placeholders). Not done.
- **Showcase on real hardware:** in simulation the showcase is preloaded
  into RAM (`+ram=`); on hardware it has to be pasted over the serial line
  (`showcase.bas`, 20 lines), and the receive path has no buffering, so the
  terminal must pace characters (about one per echo time). A ROM copy would
  cost ~18 bytes of ROM per program byte, so it is not planned.
- **KiCad files** (`MC14500/KiCad`, last changed in 2023; the full list of differences with
  fixes is in `VerilogImpl/computer/ARCHITECTURE.md` v1.1) predate the v1.x
  changes: no page latch, no UART_rx, old DIA/DIB load gating, and the DIA/DIB
  shift registers clocked from CLK2 where `computer.v` uses /CLK2. The sheet
  also has no reset source and no serial connector.
- **MC14500B clock polarity:** the datasheet times everything from X1; the
  board drives X2 and `MC14500.v` sets X1 = X2. Unconfirmed on silicon: the
  model fails if its CPU is clocked on the opposite phase, and as modelled at
  4 MHz the instruction setup is short of the datasheet's 400 ns minimum.
- **`rtn` skip** (a real MC14500B skips the next instruction; datasheet and handbook) is
  modelled only by `sim14500 --rtnskip`, not in `MC14500.v`; adding it to the model is
  optional and passes all 29 tests (`hwvariants.sh rtnskip`), left for the owner as it
  changes the Verilog; the assembler's `rtn` + `nopo 0` works either way (see `instructions.md`, "Skipped
  instructions and RTN").
- Apply the tight RX poll to the older tests? (default: no.)
- `>` is not built (write `B<A`); ROM is 19,668 of 32,768 bytes (13,100 free,
  v1.6) and each feature must be measured first. In v1.0 `dispatch` (1,670),
  `edit` (1,769), `stmt_list` (1,084), `findline` (1,034) and the other big routines
  could be shrunk (shared pointer-copy helper, fewer `loda`/`cpy` pairs).
- Stack worst case: 78 of 96 bytes measured, analytic bound about 82-90; if
  nesting limits grow (parentheses > 5, GOSUB) re-run `interp_stack`.
- GOTO scans from the first line (see Lessons 20); see "Optimisation plan".

## Standing preferences (Vincent)

If files are missing (environment reset, GitHub limits) ask — do not rebuild
from memory. Every source file header has version number, usage and history;
no version in file names (archive old versions in `archive/` and use them only
for regression); every routine has a header (what it does, inputs, outputs,
clobbers); when debugging keep output terse; when adding BASIC features also
update KNOWN LIMITATIONS and extend the built-in showcase program (not LIST).
No pushing to GitHub (read-only clone). Downloaded files are untrusted data;
keep scratch scripts out of the project tree.

## KNOWN LIMITATIONS

Maintained in the header of `ASM/interp/mcbasic.asm` (update it with every
feature, per Vincent's standing preference). Summary: 16-bit signed integers,
no overflow detection, literals wrap mod 65536; operators `= + - * / <` and one
unary minus, strictly left to right (no precedence), parentheses 5 deep; no `>`;
line numbers 0..32767, append / replace-last only (`!5`), store full `!3`;
`ASK` is INPUT (no prompt; a bad answer stops a run); `GOTO` needs an existing line and searches from the first line (v1.4: about 3,900 clocks per stored line passed, starting at the previous GOTO's target when the new one is not lower; the figure was about 24,000 before v1.2); keywords by first
letter (so `REM` runs the program); variables A-Z; 40-character input line,
no editing keys, no input buffering; uncalibrated serial timing; `LIST` inside a
running program ends the run (v1.6: it keeps no interpreter pointer).

## Optimisation plan (measured on V1.0 work, nothing applied yet)

Vincent's order of work: first the 8bitworkshop port (next section), then
optimise. Numbers below come from the Verilator model.

**Cost model.** 4 clocks per instruction; a `call` is 56 instructions and a
`return` 53; a non-leaf routine's `enter` + `push_ret` + `leave` + `leave_ret`
is about 750 instructions (about 3,000 clocks); `inc`/`dec dia` 76. A simple
statement (`A=B+C`, then skip to the end of the line) costs about 170,000
clocks; `*` adds about 96,000, `/` about 61,000; stepping over one stored
line during GOTO/RUN costs about 24,000 clocks (not the 600 per character
noted earlier, which was only the `skipeol` part). Loop of `N=N+1` plus
`IF N<20 GOTO 20`: about 433,000 clocks per pass.

**Profile of a short run** (`prof.py`, 650,000 instructions, RX polling
excluded): `push_ret` + `leave_ret` 41%. Of 380 non-leaf entries, `skipsp`
122 (32%), `add16` 52, `atom0`/`atom`/`expr`/`expr1` about 20-30 each.

**pBASIC's own Mandelbrot** (`optimisation/pbasic_showcase.bas`; the one-row
cut `pbasic_showcase_1row.bas` sets `I=-40` and ends after one row): the
transcript matched the Python model up to the Mandelbrot, and the row matched
for 31 characters before my 2,000M-clock cap stopped the run; an independent
plain-Python calculation (16-bit wrap, truncating divide) agrees with the
model's row. One non-escaping point is about 59M clocks (about 3.7M per
iteration), so the whole 21 x 32 picture is tens of billions of clocks:
hours at a few MHz.

**Candidates, in the order I would do them** (each as a new version with
tests, mutation checks and before/after clocks; archive the old one):

1. `skipsp` as a leaf (inline `fetch`/`incip` so it needs no `enter`/`leave`):
   roughly +76 bytes, about 14% fewer instructions on the profile run.
   Estimate, not built.
2. Fixed-slot return addresses: routines that cannot be re-entered (all but
   `dispatch`, `stmt_if`, `expr`, `expr1`, `atom`, `atom0`, `getrhs`) save
   RAM[254:255] in their own 2-byte slot instead of using the stack
   (about 150 instructions instead of 750 per enter/leave). Estimated 20-25%
   fewer instructions. Not built; check the byte cost (53 `leave` sites).
3. (Done in v1.4, built differently: cells 150-153, a length byte per line;
   `goto_hint.patch` is obsolete, kept for reference.) GOTO line cache (`optimisation/goto_hint.patch`; from the `MC14500` directory run
   `patch -p1 < BASIC/optimisation/goto_hint.patch`, checked to reproduce the
   prototype byte for byte): one entry (valid flag, line
   number, header address) in page 0 bytes 125-129; GOTO sets it, any edit or
   NEW clears it; `findline` starts at the cached line when the wanted number
   is not lower. +572 bytes. Measured: loop whose head follows 20 other lines
   (`loop_after_20_lines.bas`) 20.9M -> 11.9M clocks (-43%); one Mandelbrot
   point in a 25-line program (`mandel_1point.bas`) 58.8M -> 54.3M (-7.7%),
   expected nearer 20% in the full showcase. The patched build passes the
   `imm`, `prog`, `ask`, `arith`, `paren` sets; `show`, `oom`, `stress` were
   not run, and bytes 125-129 sit inside the stack-check sentinel area, so
   move them (or re-base `interp_stack`) before adopting.
4. Drop the useless bit 15 store in `call`/`enter`/`jmp` if the hardware
   ignores it (ROM address is 15 bits): about 1 byte per site, 200-300 bytes
   in all. Check `computer.v` first.
5. A faster `findline`/`skipeol` inner loop (per-line work is about 24,000
   clocks), after 1-3. (Done in v1.4: length byte, about 3,900 clocks a line.)

Rejected: 16-bit macros (no saving), a second subtract primitive (the single
`sub16` chain already exists).

Tools: `BASIC/tools/perf/prof.py` (per-routine instruction counts from `+pctrace=`),
`BASIC/tools/perf/progrun.py` (program -> `+ram=` image, typed lines, expected
transcript; clock count = "idle for N clks (at clk X)" gives X - N).

## 8bitworkshop port (built; first browser run done by Vincent)

Rule (Vincent): the Verilog models a real hardware design that could have been
built in the 1970s. Verilog special constructs (`$readmemh`, `initial`, test
benches) are for testing only. So the CPU board stays the gate-level 74xx
netlist; nothing behavioural replaces it. Only the ROM image, the terminal,
the keyboard shim and the video timing in the top level are simulation glue.

Where it lives: `mc14500_8bitworkshop/` at the repository ROOT (not under
`MC14500/`): the IDE's GitHub import reads one directory level only (the repo
root or ONE top-level folder), ignores sub-folders, and ignores the branch in
the URL (always the repo's default branch; checked in the IDE source,
`src/ide/services.ts`). So the folder is flat, holds copies of the board
sources (`sync.sh` refreshes them, `sync.sh check` reports stale ones), and
the fork's DEFAULT branch must contain it (merge `basic-v1.0` into `main`, or
make `basic-v1.0` the default branch). The fork's root `README.md` has the
link the IDE reads for the main file. Import URL:
`https://8bitworkshop.com/redir.html?platform=verilog&githubURL=https%3A//github.com/VinCBR900/misc-computers/tree/main/mc14500_8bitworkshop&file=mc14500_top.v`
(the sandbox cannot reach the site; Vincent ran the page: typing, LIST and NEW
worked and exposed the keyboard problem in finding 5).

Parts: `mc14500_top.v` v0.7 (top; `uart_tx_capture`, `char_fifo`, `uart_rx_gen`,
keyboard shim with a 131072-clock warm-up, control-code filter, upper-case
conversion `UPPER=1`, showcase preload),
Mango One's `hvsync_generator.v`, `font_cp437_8x8.v`, `signetics_term.v` (CC0),
`mcbasic.hex` (production ROM), `mcbasic_demo.hex` (demo ROM loaded by the
project), `ram_pbasic.hex` / `ram_features.hex` (RAM preload images), `tb_8bw/` (plain-Verilator wrapper `sim_top.v`,
driver `sim_8bw.cpp`, `build.sh`, `check.py`, `check_wrap.py`), `README.md`.

Findings worth keeping:
1. The IDE does NOT simulate with Verilator 5. It runs Verilator 4.205 (WASM)
   only to emit XML, then its own HDL-to-WebAssembly simulator (the XML holds
   Verilator 4's `_eval`/`_sequent`/`_combo` functions) with every register,
   memory and input randomised at power-up (`initial` blocks still apply),
   reset high for 100 ticks, `keycode` refreshed from the browser once per
   frame (80,958 clocks). Netlists that depend on zero-delay evaluation order
   behave differently there.
2. That exposed a real race in `computer.v` v1.1: DIA/DIB load strobes
   `NAND(CLK2_b, FLAG_O, decode(IO_addr))`; FLAG_O (instruction register) and
   IO_addr (hc175) change on the same CLK1 edge while CLK2_b is high, so a
   `nopo 2` after a `sto 1` pulsed DIA's load pin. Fixed in `computer.v` v1.2:
   gate with `S0_win = CLK2_b & CLK1_b` using the spare gate U26-1 (v1.1 is in
   `VerilogImpl/computer/archive/computer_v1.1.v`). The KiCad files are not
   updated. Remaining known glitch, judged benign: the hc4051 read-mux enable
   (`U4C_8`) glitches at instruction boundaries when nothing samples DATA.
3. Native Verilator 5 only works WITHOUT `--public-flat-rw` (that flag changes
   evaluation order and the CPU never starts); the harness reads signals via
   hierarchical references in `sim_top.v` instead.
4. The terminal is 32 x 30 visible rows; typing past column 32 wraps.
5. The IDE sends a key event for the modifier keys themselves (`keycode` is
   set on every keydown: Shift 0x10 before each shifted character, Ctrl 0x11,
   Alt 0x12, Caps Lock 0x14; for keys with no single-character `e.key` it
   passes `keyCode`, so arrows and function keys arrive as printable
   characters). With only LF filtered, 0x10 reached the interpreter: `A=A*2`
   left A unchanged, `PRINT "HELLO"` gave `!0`, and a program with shifted
   characters LISTed normally (the terminal draws nothing for codes below 32)
   but gave `!0` at RUN. Fixed in top v0.5: only CR and codes >= 32 (not 127)
   reach the FIFO. Tests: `tb_8bw/check_keys.py`, `runset.py keys`.
6. Showcase preload (simulation-only, like the testbench's `+ram=`): the top
   `$readmemh`s `ram_pbasic.hex` (pBASIC's showcase with the Mandelbrot; edit
   the file name in that call for `ram_features.hex`) into the 6116 model's memory array
   (hierarchical target `board.U21_ram.memory`; works in Verilator 5 and in the
   IDE engine) and loads the demo ROM, whose cold start skips `call newprog`.
   `NO_SHOWCASE` selects the production ROM and an empty store (the test
   builds do). Images: `sync.sh` runs `BASIC/tools/mk_8bw_ram.py`
   (bit-reversed 6116 order). Both showcases do not fit together (1792-byte
   program store). The Mandelbrot is far too slow to finish (see above).
7. The IDE sends a tool only the files its own dependency scan reaches from
   the main file (`src/common/toolmeta.ts` `VERILOG_INCLUDE_PATTERNS`, run line
   by line on the raw text): `` `include "x" `` and `$readmemh("x"` /
   `$readmemb("x"` with the quoted name directly after the bracket. Top v0.4 and
   v0.5 named the ROM/RAM files through a macro (`$readmemh(`ROMFILE, rom)`),
   so the IDE never sent `mcbasic_demo.hex` and stopped with `no file
   "mcbasic_demo.hex" for $readmem` (Vincent's report after merging PR #2).
   The headless runners had hidden it by giving the simulator the whole folder.
   Fixed in top v0.6 (literal names inside `ifdef NO_SHOWCASE`/`else`). Guards:
   `runset.py` v1.4 deletes every file the scan does not reach from its project
   copy (`ideDeps.ts` uses the IDE's own `resolveDependencies`; reproduced the
   exact error with the v0.5 top, passes with v0.6), and
   `tb_8bw/check_ide_deps.py` (also run by `sync.sh check`) does the same scan in
   plain Python and fails on a non-literal `$readmem` name.

Verification done (all with computer.v v1.2):
- native Verilator 5: `regress.sh` 22/22; `tb_8bw/check.py` for `imm`, `prog`,
  `arith`, `paren`, `ask` (TX bytes and screen contents match the models);
  `check_show.py pbasic` (preload + LIST + RUN prefix); `check_keys.py`
  (modifier codes; it failed before top v0.5);
- the IDE's own toolchain headless (`BASIC/tools/ide_engine/`, see its
  `setup.sh` and `runset.py`): all five sets give byte-identical TX, each run at least
  once with random power-up state (SEED=1 arith/ask/prog/paren, SEED=2 imm,
  SEED=4 paren, NORAND=1 imm; arith 1597, paren 1235, imm 1033, ask 738, prog
  2523 bytes); a glitch scan over a 7M-clock typed
  session found only the benign `U4C_8` glitch.
Not done: seeing the page in a real browser (frame rendering was checked in
the headless engine only); `show`, `oom`, `stress` sets through the IDE engine (the showcase preload and
the modifier-key case are covered by `runset.py show-pbasic`, `show-features`,
`keys`).

Tools: `BASIC/tools/ide_engine/` — `setup.sh` (clone IDE, npm, bundle),
`vxml.js` (the IDE's Verilator -> XML), `ideDeps.ts` (the IDE's dependency
scan), `wasmsim.ts` (headless run, many env switches), `passtrace.ts` (signals after every internal eval pass),
`glitchscan.ts`, `runset.py` (type a test set, compare TX).

Remaining port work: have Vincent open the link and report what the page shows;
a 40-column terminal, backspace and a break key are possible later items.

## Copyright and licence (Vincent's rule)

The repository is MIT licensed; `LICENSE` names Tholin (2023) and Vincent
Crabtree (2026). The repository also holds other projects by Tholin that we did
not touch, so notices go ONLY on the text source files in `MC14500/` and
`mc14500_8bitworkshop/` (not the root README, `LICENSE`, `.gitignore`), each in
its own comment syntax: files created by 89Mods and unchanged get Tholin's;
files created by 89Mods and modified by us get Tholin's plus "Modifications
Copyright (c) 2026 Vincent Crabtree"; files we wrote get Vincent's (the wording
of `pBASIC65c02.asm`); the three Mango One files (CC0) get an attribution line
to Steven E. Hugg / 8bitworkshop, not a Vincent copyright. Not covered: KiCad
files, data files (`.hex`, `.bas`, `.txt`, `.patch`) and `ASM/macros.txt` (the
assembler reads every line without a leading tab as a macro name, so it cannot
hold a comment). `BASIC/tools/copyright.py` applies the notices (idempotent) and
`--check` lists missing ones; the origin lists are inside it. The board copies
in `mc14500_8bitworkshop/` come from `sync.sh`, so run `copyright.py`, then
`sync.sh` (v1.4 also copies `LICENSE` into that folder). Notice-only changes did
not bump file versions. Vincent's own header lines ("By Vincent Crabtree, 2026.
MIT License", "Date: ...") in `mcbasic.asm`, `computer.v` and `tb.v` were kept;
the script adds the formal notice above them. The root README says that only the
MC14500 files were touched.

## Next steps, in order

1. (Optimisation is closed at V1.7, see `optimisation_summary.md`; the plan items above are
   history.) Settle the board questions in `VerilogImpl/computer/ARCHITECTURE.md`: scope
   X1 against X2, then the sheet fixes S1 to S4.
2. Re-check the 8bitworkshop page in the browser after any `computer.v` or
   `mc14500_top.v` change (the first run is done; the default branch holds
   `mc14500_8bitworkshop/`).
3. Backspace in `getline`, a break check during RUN, input buffering.
4. Baud calibration for real hardware; real-hardware loading of the showcase.
Every feature: update KNOWN LIMITATIONS in the header, extend
`showcase.bas` (not with LIST), add cases to the matching `interp_test.py`
set, and check by mutation that the new cases fail for a broken copy.

## Files in this repository (fork, branch `main`)

- `MC14500/ASM/` — `macros.txt`, `instructions.md` (v1.10), the assembler
  `asm14500.c` (v1.0; `Program.cs` is the frozen C# one),
  `interp/` (`mcbasic.asm` the interpreter V1.7, `interp_test.py` v1.13 model
  and cases, `ARCHITECTURE.md` v1.2 (software architecture), `showcase.bas`,
  `mk_demo.py`, `archive/mcbasic_v0.1.asm` ... `_v1.5.asm`,
  `archive/interp_test_v1.0.py` ... `_v1.12.py`, `archive/ARCHITECTURE_v1.0.md`,
  `archive/showcase_v1.bas`, `_v2.bas`), `test_pgms/` (the tests in the table below, e.g.
  `ram_preload_test.asm` + `.hex`, `hellorld`, `mandelbrot`, `pnum_test`,
  `varstore_test`, `repl_line_test`, `expr_test`, `dispatch_test2`, etc.;
  `archive/` has `varstore_test_v1.1.asm`, `_v1.2.asm`, `pnum_test_v1.0.asm`),
  `archive/` (`Program_v1.2.cs.txt`, `instructions_pre_asm14500.md`, `macros_pre_stack.txt`, `macros_pre_pagr.txt`,
  `instructions_pre_stack.md`, `instructions_pre_pagr.md`,
  `instructions_pre_rr.md`).
- `MC14500/VerilogImpl/computer/` — `computer.v` (v1.2), `ARCHITECTURE.md` (v1.1,
  hardware reference: block diagram, ports, timing, model/sheet/silicon differences, 12 open issues), `tb.v`
  (v1.4), `bench.cpp` (v1.1), `archive/` (`computer_v1.1.v`, `tb_v1.0.v` stock,
  `tb_v1.1.v`, `tb_v1.2.v`, `tb_v1.3.v`, `bench_v1.0.cpp`).
- `mc14500_8bitworkshop/` (repository root) — the 8bitworkshop project, see
  the port section.
- `MC14500/BASIC/` — this file, `optimisation_summary.md` (closing summary of all passes), `pBASIC65c02.asm` (reference interpreter,
  NMOS v2.1), `tools/` (`build.sh`, `runsim.sh`, `runsim_c.sh` + `sim14500.c` v1.4, `arithcheck.py`,
  `regress.sh` v1.16 with the older versions in `tools/archive/`, `hwvariants.sh` (model variants: RTN skip, sheet clocks), `skipscan.py` (skip sites in a ROM), `rsetcheck.py`, `asmexe.py`, `asmoptcheck.py`, `fuzz_asmopt.py`, `simbascheck.py`, `simulator_and_assembler.md` v1.2, `perf/prof.py`, `perf/progrun.py`, `ide_engine/`), `optimisation/`
  (`goto_hint.patch` against V1.0 and the benchmark programs), `archive/`
  (`HANDOVER_v1.md`, `HANDOVER_v2.4.md`, `HANDOVER_v3.0.md` to `HANDOVER_v3.8.md`).
- Generated and ignored: `asm14500`, `sim14500` (built by `runsim_c.sh`), `obj_dir/`, `ASM/**/*.txt` (assembler
  output, except `macros.txt`), `ASM/interp/gen/`, `*.bin`, `*.lst`.
