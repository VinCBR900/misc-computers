<!--
  Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
-->

# Speed passes -- interpreter v1.2 to v1.7

Goal: fewer executed instructions (4 clocks each) without touching the Verilog.
Measured on the demo build with the `BASIC/optimisation/` programs; clocks are
"reset to last TX byte" (the idle limit is subtracted). The first row set was
measured on the gate-level Verilator model, the later ones on the C simulator
`tools/sim14500.c`, which agrees with Verilator to within one clock on these
runs (64M and 92M clocks) and produces identical output.

| step | loop_baseline clocks | mandel_1point clocks | ROM |
|---|---|---|---|
| v1.1 (merged, PR #6) | 5,656,521 | 40,951,181 | 18,991 B |
| 1. private return slots | 4,284,829 (-24.3%) | 32,438,769 (-20.8%) | 18,882 B (-109) |
| 2. `skipeol` / `add16` as leaves | 4,006,640 (-6.5%) | 28,540,508 (-12.0%) | 19,232 B (+350) |
| 3. LSB-first multiply, banner via `pr_str` | 3,996,336 (-0.3%) | 24,966,924 (-12.5%) | 19,400 B (+168) |
| 4. native `add_nz`/`adc_nz` in `add16` | 3,877,744 (-3.0%) | 24,365,804 (-2.4%) | 19,264 B (-136) |
| 5. parenthesis cycle on slots (`par_save` / `par_rest`) | 3,337,344 (-13.9%) | 21,731,204 (-10.8%) | 20,337 B (+1,073) |
| **v1.2 total vs v1.1** | **-41.0%** | **-46.9%** | **+1,346 B (+7.1%)** |
| 6. v1.3: banner staged by `rset` (size only; 752 clocks once per reset) | 3,336,592 (-0.0%) | 21,730,452 (-0.0%) | 20,149 B (-188) |
| **v1.3 total vs v1.1** | **-41.0%** | **-46.9%** | **+1,158 B (+6.1%)** |
| 7. division strips powers of two and skips leading zeros | 3,336,592 | 18.4M (-15.3%) | +530 B |
| 8. `skipeol` / `incip` / `skipsp` touch IP's high byte only on carry (step 7 and 8 together, pass 4a) | 2,987,880 (-10.5%) | 16,178,760 (-25.5%) | 20,760 B (+611) |
| 9. line length byte; `findline`, editor, run loop, `pnum` inlined (pass 4b) | 2,334,604 (-21.9%) | 12,400,588 (-23.4%) | 22,088 B (+1,328) |
| 10. `atom0` without its own `skipsp`, `isdigit` / `isletter` inline | 2,181,164 (-6.6%) | 11,541,104 (-6.9%) | 22,277 B (+189) |
| 11. `pnum` takes the first digit from `DIGIT` | 1,942,364 (-10.9%) | 10,713,264 (-7.2%) | 22,434 B (+157) |
| 12. GOTO hint | 1,928,620 (-0.7%) | 10,209,928 (-4.7%) | 22,901 B (+467) |
| 13. `incip` inline in `getrhs` and the variable load | 1,895,652 (-1.7%) | 9,957,100 (-2.5%) | 23,059 B (+158) |
| **v1.4 total vs v1.3** | **-43.2%** | **-54.2%** | **+2,910 B (+14.4%)** |
| **v1.4 total vs v1.1** | **-66.5%** | **-75.7%** | **+4,068 B (+21.4%)** |

Row 7 is a step inside row 8 (measured alone; its loop clocks are not
separable). `loop_after_20_lines.bas` (the same loop behind 20 other lines, the
case a GOTO cache is for) takes 9,060,604 clocks on v1.3 and 2,566,828 on v1.4
(-71.7%). The v1.4 rows were measured on the C simulator with the demo build; the
RAM image of the program is built in the stored line format of the ROM under test
(v1.4 adds a length byte per line, so v1.3 runs use an image from `interp_test.py`
v1.10). Output is identical to v1.3 on all three programs.

`loop_baseline.bas` is 20 x `N=N+1` with `IF N<20 GOTO 20`; `mandel_1point.bas`
is one non-escaping Mandelbrot point. Every transcript matches the Python
model. Step 3 is two changes: the multiply costs +222 B and the banner change
saves 54 B (its clock effect is about 10,000 clocks, once per reset).

## Where the time went (v1.1)

`tools/perf/callcost.py` on a +pctrace capture: 57-64% of all executed
instructions were call / enter / leave / return plumbing, 34-38% of them
`push_ret` + `leave_ret` alone. A leaf call costs 103 instructions (`call` 51
+ `return` 52); a non-leaf routine cost 559 (+ `enter` 51, `push_ret` 220,
`leave` 17, `leave_ret` 220).

## 1. Private return slots

`calls name,H,L` (macros.txt, instructions.md v1.6) is `call` that writes the
return address into the routine's own two page-0 cells instead of RAM[255:254];
the routine ends with the existing `return H,L`. A routine entered this way
needs no `enter`/`leave` and no helper call, so a non-leaf routine now costs
the same 103 instructions as a leaf. It is valid for any routine that can never
be active twice at once. The call graph (`mcbasic.asm` header, "Return
slots") has exactly one recursive group -- `expr1`, `atom`, `atom0`, `getrhs`
(parentheses), which step 5 below moves onto slots as well. Step 1 used slots for eight routines:
`skipsp pnum findline crlf getline prdig prt16 dispatch` (cells 125-126,
129-132, 135-144). `test_pgms/slot_call_test.asm` checks the macro (and was
shown to fail when a slot routine is entered with a plain `call`); the
interpreter stress test's sentinel band now starts at 145.

## 2. Leaf versions of `skipeol` and `add16`

From the attached `mcbasic` (inlined `fetch`+`incip` in `skipeol`, `neg16`+
`sub16` in `add16`): neither routine calls anything any more, so both are plain
leaves again (`call` / `jmp ret_common`; their two slot pairs, 127-128 and
133-134, are free). +350 B for -6.5% on the loop and -12.0% on the Mandelbrot
point (`add16` is called from `pnum`, the expression evaluator and the
multiply, `skipeol` from `findline` and the run loop). Judged worth the ROM:
13 KB of the 32 KB address space is still free.

## 3. LSB-first multiply with early exit

`ex_mul` shifted all 16 multiplier bits MSB first (about 10,000 instructions
a multiply: `shl16` and a counter every step). It now shifts the multiplier's
magnitude right, adds the multiplicand when the bit is set, doubles the
multiplicand, and stops as soon as the multiplier is used up; a negative
multiplier is negated first and the product negated at the end (-32768 becomes
$8000, which is right modulo 65536). The Mandelbrot operands average 4.5 bits.
The shifts use the new zero-flag-free macros `lsr_nz` / `rrc_nz` (macros.txt,
instructions.md v1.7), proven equal to `lsr` / `rrc` by `macrocheck.py`.
`tools/arithcheck.py` compares `*` (and `+`, `-`) with Python on 1,225 operand pairs (every pair
of 25 edge values including -32768, plus random pairs) with 0 mismatches, and a
mutated build (final negate skipped) fails it.

## 4. Native add in `add16`

The macro file already had `add_nz` / `adc_nz`, the same size as `sub_nz` /
`suc_nz` (130 / 128 instructions). `add16` had been written as -(T0) then
subtract, in the days of the one-subtract-chain rule, and the contributed
leaf version inlined both. With the native chain it is just
`loda/lodb/add_nz/str` for each byte: 134 fewer instructions and 136 fewer
bytes per call and per copy. `arithcheck.py -o +` passes, and a build with the
high-byte `adc_nz` swapped for `add_nz` fails it (832 of 1,225 pairs wrong).

## 5. Parenthesis cycle on slots

After step 4 the software stack (`push_ret` + `leave_ret`) was still 17.6% /
18.8% of all executed instructions, paid by the four routines `expr1`,
`getrhs`, `atom`, `atom0` on every call. Only a `(` re-enters that cycle, so
each of the four now has its own slot pair (cells 127-128, 133-134, 145-146,
147-148) and `calls`/`return H,L`; `at_par` calls the new leaf `par_save`
(SP -= 10, pushes T2 and the E1, GR, AT, A0 pairs) before the inner `expr1` and
`par_rest` after it. `push_ret`, `leave_ret` and every `enter`/`leave` pair are
gone from the program (the macros stay defined). The six statement-level
callers use `calls expr,E1H,E1L`. Nesting depth is unchanged (5 levels, error
`!0` beyond; 10 bytes of stack a level). Cost: `par_save` and `par_rest` are
about 900 B each (they must use the flag-free `adi_nz`/`sui_nz`, `ldr`/`ldr1`
and byte-wide macros), net +1,073 B after the removed helpers and pairs;
benefit: -13.9% on the loop, -10.8% on the Mandelbrot point. The two
routines could be shrunk with a loop over the slot pairs (not built, not
measured). Checks: differential expression fuzz (10 seeds of 600-3,000 random
expressions each, with nested parentheses beyond 5 deep, unbalanced
parentheses and bad atoms) against the
v1.0 reference ROM: 0 differences; the same test with a build that restores
A0L instead of A0H fails.

## Banner

`calls pr_str,DSPH,DSPL` with IP at the first text character replaces the
`PR"` staging and the call to `dispatch`: the PRINT string loop ends with
`return DSPH,DSPL` through `pr_nl`, so entering it with `calls` returns
correctly. (A plain `call pr_str` -- tried as the submitted variant -- prints
the banner but then returns through a stale or empty slot: on the v1.1 build it
pops an empty software stack, on the slot build it restarts from reset in a
loop.) -54 B.

## 6. Banner staged by `rset` (v1.3)

The banner text, its CR and IP were 22 cells written with `ldmi` (396 bytes).
`rset IPLO=IBUF, IPHI=0, IBUF="MC14500 pBASIC V1.3\r"` (the assembler directive
from `ASM/Program.cs` v1.1, `instructions.md` v1.8) stores them in 208 bytes
by shifting only the bits that change from one cell to the next: -188 bytes, and
752 fewer clocks once per reset. Of the start addresses 84..105 in IBUF, 84
(IBUF itself) is the cheapest (208 bytes; the others 214..229). The banner now
says V1.3 so that a ROM that differs from v1.2 can be told apart. The assembler
output for every source that does not use `rset` is byte-identical to v1.0's
(checked on every `.asm` in `ASM/`), and the directive is covered by
`test_pgms/rset_test.asm` (all 256 cells of RAM page 1 compared after nine rset
lines; a mutated assembler fails it) and `tools/rsetcheck.py`.

## v1.4: speed pass 4

Profile after step 8 (the 4.6M instructions of the Mandelbrot point, share of
executed instructions; `getline`'s fixed serial wait is another 12%): `ret_common`
8.8% (7,779 leaf returns of 52 instructions each; with the 51 of every `call`
the call/return pair costs 103 instructions, about 20% of the run), `skipeol`
8.7%, `add16` 7.6%, `skipsp` 7.5%, `pnum` 5.8%, and `findline` 14.7% (19 calls,
35,493 instructions each: every GOTO rescanned from line 1, about 4,000
instructions per stored line). The steps below went after those, each measured
against the ROM before it (the benchmark output must stay identical).

### 7. Division (+530 B, -15.3% on the Mandelbrot point)

Before the restoring loop, common factors of two are stripped from divisor and
dividend (`dv_st`: `x/64` then needs no loop at all), and the dividend is
normalised: `dv_nrm` shifts it left while its top bit is 0 and counts the loop
down from 16 (`MDCNT`), so small dividends run few iterations. The loop itself
is unchanged. Instructions for `a/b`: /64 15.1k -> 4.6k, /10 15.5k -> 14.2k, /1
3.5k. `arithcheck.py` v1.1 covers `/` (2,023 pairs plus extra divisors).

### 8. `skipeol`, `incip`, `skipsp` (+81 B, about -12%)

`skipeol` fetches without storing `CHAR` (-18 B, -1.9%); `incip` (and the
copies of it) stores the high byte only when the low byte wraps and then uses
the plain `inc_nz` since the carry is known; `skipsp` inlines its fetch and
`incip` (+99 B, -10.4% together with the first).

### 9. Line length byte, inlined scan (+1,119 B)

Lines are stored `[number lo, number hi, L, text, CR]` with `L` = text length
+ 2. `findline` reads the number, compares, and adds `L` to hop to the next
header (about 960 instructions a line, was about 4,000; fetch, incip, ipispe
and sub16 inlined: the call version of the same loop was 1,670 a line). The
compare computes wanted - stored - 1 with the borrow in, so the common
"stored is lower" case needs no zero test; the equal / greater decision is
made once, when the line is found. The editor computes `L` from `IDX` and
`BODY` and writes the three header cells with a loop; `LIST` skips `L`; the run
loop skips the 3-byte header with an inline `IP+3` (cheaper than the two
`incip` calls it replaces). Cost: one more byte per stored line (a line is text
+ 4 bytes) and, in `interp_test.py` v1.11, a model change. Measured in steps:

| step | loop | Mandelbrot | ROM |
|---|---|---|---|
| line length byte, calls to fetch / incip / ipispe / sub16 | 2,970,892 | 15,079,968 | 21,719 B |
| scan loop inlined | 2,868,140 | 14,476,976 | 22,023 B |
| borrow-in compare, inline run-loop skip, editor header loop | 2,789,056 | 14,177,276 | 21,900 B |

### 10. Parsing: `pnum`, `atom0`, `getrhs` (+713 B in all; 209 of them are in row 9)

`pnum` was about 1,500 instructions a digit (fetch call, isdigit call, three
`shl16` calls, `cpw`, two `add16` calls, `incip` call). Now: the digit is added
with an 8-bit add (+130 B, -3.3%), the three shifts are inline (+27 B, -4.1%),
fetch / isdigit / incip are inline (+52 B, `shl16` deleted: -5.7%), and the first
digit is taken straight from `DIGIT`, which both callers have just computed
(`pnum` is only entered on a digit: +157 B, -7.2% - every number saves one full
multiply-by-ten). `atom0` called `skipsp` again although `atom` had just done
it (the redundant call is gone; `atom` now also skips after a unary minus) and
inlines the digit and letter tests (+189 B, -6.9%); `getrhs` and the variable
load inline `incip` (+158 B, -2.5%). The profile had `skipsp` called three times
per atom (`atom`, `atom0`, the operator test in `expr`).

### 11. GOTO hint (+467 B)

Page-0 cells 150-153 (the last free ones): the line number and header address of
the last GOTO target. `findline` starts there when the wanted line is not lower
(`sub16` against the hint number), else from the first line; GOTO sets the hint,
reset, `NEW` and every edit clear it (`HPHI = 0`: none). A loop's back-edge is
found without a scan: `loop_after_20_lines` -35% (3,995,140 -> 2,616,276 clocks
on the build without it), the Mandelbrot point -4.7% (14 of its 19 GOTOs are the
inner loop's back-edge to the same line). A GOTO to a line lower than the last
target rescans from line 1 (a program that alternates between two loops has
only the inner one helped). `optimisation/goto_hint.patch`
(the v1.0 prototype in cells 125-129) is superseded.

The hint tests are their own set (`interp_test.py hint`, `regress.sh` v1.13): the
Verilator testbench accepts at most 1,024 input bytes and `prog` is at 1,015.
Mutation checks: removing the clear in the editor or in `NEW` fails
`interp_hint`.

## Verification

On the v1.4 ROM (23,059 bytes): regress 27/27 on Verilator and on the C
simulator (the Verilator run needs `interp_hint` as its own set: the testbench
takes at most 1,024 input bytes); `marlint.py` 130 uses / 0 problems;
`arithcheck.py` 0 mismatches for `*`, `+`, `-` (1,225 pairs each) and `/` (2,023
pairs); expression fuzz against the v1.0 reference ROM (8 seeds, 4,000 random
expressions incl. nested parentheses beyond 5 deep, unbalanced parentheses and
bad atoms): 0 differing batches; `fuzz_interp.py` (differential, gate-level,
40 random typed sessions with edits, deletes, RUN, LIST, GOTO, IF, NEW and ASK
against the v1.0 reference): all identical apart from the banner; 8bitworkshop
`check.py` prog / arith / paren / hint and `check_show.py pbasic`: TX and screen
match; `sync.sh check` and `copyright.py --check` clean. Mutation checks: no
hint reset in the editor, or none in `NEW`, fails `interp_hint`. The
whole pBASIC showcase up to and including one Mandelbrot row (32 points,
`pbasic_showcase_1row.bas`) prints the same bytes on v1.3 and v1.4 and takes
1,062,994,100 clocks on v1.3 and 258,095,140 on v1.4 (-75.7%). (Run the fuzz on
a copy of the ROM text: re-assembling `mcbasic.asm` while it runs gives a false
difference.)

## v1.5: size pass 5 and the free speed steps

The request was: only speed steps that cost almost no ROM (dispatch order,
operator order), then ROM size off the hot path. Measured as above (C simulator,
demo build, benchmark output compared with v1.3; "-" = not measured alone).

| step | loop_baseline clocks | mandel_1point clocks | ROM |
|---|---|---|---|
| v1.4 (merged, PR #9) | 1,895,652 | 9,957,100 | 23,059 B |
| 14. keyword order `P I G W A E R N L`, operator order `+ < * / - =` | 1,882,080 (-0.7%) | 9,900,724 (-0.6%) | 23,059 B (0) |
| 15. bit-5 test before the operator compares | 1,851,120 (-1.6%) | 9,848,944 (-0.5%) | 23,086 B (+27) |
| 16. paired conditional jumps share one `ldi dr` | 1,849,840 (-0.1%) | 9,841,456 (-0.1%) | 22,990 B (-96) |
| 17. `par_save` / `par_rest` inline in `at_par` | - | 9,764,656 (-0.8%) | 22,854 B (-136) |
| 18-25. size steps (`isdigit`, `IDX`, `ipispe`, sign tail, `pnum` entry through `incip`, ...) | 1,852,440 (+0.1%) | 9,779,304 (+0.2%) | 22,373 B (-481) |
| banner V1.5 | 1,852,448 | 9,779,312 | 22,375 B (+2) |
| **v1.5 total vs v1.4** | **-2.3%** | **-1.8%** | **-684 B (-3.0%)** |

`loop_after_20_lines.bas`: 2,566,828 -> 2,515,384 (-2.0%). The showcase up to one
Mandelbrot row (`pbasic_showcase_1row.bas`): 258,095,140 -> 253,953,508 (-1.6%);
the output is byte-identical to v1.3 apart from the banner digit.

Why each speed step pays: the keyword compares in `dispatch` and the operator
compares in `expr1` are chains (an operator test is 29 instructions), so putting
the common statements (`PRINT`, `IF`, `GOTO`) and operators (`+`, `<`, `*`) first
shortens the average chain (measured operator frequencies on the Mandelbrot point: `*` 96,
`/` 80, `<` 69, `+` 66, `-` 16, `=` 1; the loop: `+` 20, `<` 20). The bit-5 test is
six one-instruction `ld dia` reads plus a store, 27 B: every operator character
has bit 5 set while CR, letters and the other expression terminators have it
clear, so those skip all six compares. Step 17 removes two call/return pairs
from every `(` (240 instructions) and the routines' 136 B. The `pnum` step (in
rows 18-25) is the one trade: -114 B for +17 instructions per number parsed, a
loop of 20 `N=N+1` +0.14%.

Verification on the v1.5 ROM (22,375 bytes): regress 27/27 on Verilator and on
the C simulator; `marlint.py` 130 uses / 0 problems; `arithcheck.py` for
`*`, `+`, `-`, `/`; expression fuzz against the v1.0 reference ROM; differential
`fuzz_interp.py` against the v1.0 reference (banner differs); 8bitworkshop
`check.py` and `check_show.py pbasic`; `sync.sh check` and `copyright.py --check`
clean. The Verilog is unchanged (the same PR adds comment-only notes to
`computer.v` and `MC14500.v`; the code is identical once comments are removed).

## v1.6: the assembler, the slot cells and `LIST`

No instruction was added to the hot path: the clocks fall because the assembler
generates fewer instructions (the `regs` optimiser removes redundant loads and
shortens `mar` loads, `callhi` removes the seven-`sti` high-byte store of the
leaf calls) and because the slot cells were renumbered (`return H,L` shifts fewer
bits). Measured as above (C simulator, demo build, output identical to v1.5 on all
four programs):

| step | loop_baseline | mandel_1point | loop after 20 lines | showcase row | ROM |
|---|---|---|---|---|---|
| v1.5 (merged, PR #10) | 1,852,448 | 9,779,312 | 2,515,384 | 253,953,508 | 22,375 B |
| asm14500 on the v1.5 source (callhi, regs, call order) | 1,730,380 (-6.6%) | 9,200,136 (-5.9%) | 2,351,860 (-6.5%) | 238,530,172 (-6.1%) | 20,564 B |
| + slot cells reassigned, `LIST` without `IP` save | 1,695,620 (-8.5%) | 9,011,816 (-7.8%) | 2,301,820 (-8.5%) | 234,531,584 (-7.6%) | 20,039 B |
| + four fall-throughs (**v1.6**) | **1,680,320 (-9.3%)** | **8,961,768 (-8.4%)** | **2,281,080 (-9.3%)** | **233,332,948 (-8.1%)** | **19,988 B** |

The fall-throughs saved a `jmp` (and a `ldi dr` where it was the only jumper) on
`isletter` -> `ret_common`, `put` -> `incip`, the assignment store and the
variable path of `atom0`: 51 B and about 0.9% of the clocks. The jump profile
(PC traces of the four benchmarks) chose which jumper gets each fall-in slot.

Timing caveat: the `regs` optimiser clears `mar` with `rtn` + `nopo 0` in 99 places.
The model's `rtn` does not skip; the real chip's does, so on real silicon those
places run one instruction fewer. `-nortn` assembles the `ld 0` / `sto mar` form
instead (+287 B), and `sim14500 --rtnskip` runs the skipping behaviour for a check.
The assembler never changes the instruction after a `skz`, and a program that
times itself by counting instructions must use `-noregs`.

## What is left

Profile of v1.4 (share of the instructions executed between the first and the
last program line of the Mandelbrot point, 2,459,147 of them; the serial wait
of `getline` is not in it):

| routine | share |
|---|---|
| `expr` (operator tests, `*` and `/` loops) | 19.3% |
| `atom0` | 11.2% |
| `skipsp` | 10.4% |
| `pnum` | 8.5% |
| `add16` | 6.5% |
| `dispatch` | 5.9% |
| `ret_common` (leaf returns) | 4.6% |
| `atom` / `getrhs` | 4.5% / 4.3% |
| `skipeol` | 3.7% |
| `isletter` | 3.6% |
| `findline` | 3.2% |
| `par_save` + `par_rest` | 5.6% |

Candidates, estimates and not built:

- `skipsp` is still called twice per atom (`atom`, and the operator test in
  `expr`) and costs about 200 instructions even when there is no space:
  peeking at the character inline and calling only on a space would save
  about 100 instructions per call for about 90 bytes a site.
- `dispatch`: the statement start fetches, tests the second character with
  `isletter` and, for an assignment, tests the first one again in `dsp_let`
  (about 1,900 instructions a statement).
- Test the operator characters in `expr` in order of frequency; merge `atom`
  into `atom0` (needs a negate flag saved at the `(`).
- Division loop: inline the subtract (+250 B, about 170 instructions an
  iteration, only for divisors that are not powers of two).
- A second GOTO hint entry (nested loops alternate between two targets), or a
  hint that is also used by `IF ... GOTO` forward jumps from the current line.
- `par_save` / `par_rest` (10 bytes a level through the software stack) run at
  every `(`.
- Size: the inline `incip` copy is 149 bytes, 65 of them the rarely taken carry
  branch; a shared tail would save about 14 bytes a site.

## v1.7: partial `dr` loads and `callslo`

Same method (C simulator, demo build, output identical to v1.6 on all four programs).
The shortened `ldi dr` loads and the dropped high-byte stores are instructions that no
longer run, and `ldi dr` is executed at almost every jump:

| step | loop_baseline | mandel_1point | loop after 20 lines | showcase row | ROM |
|---|---|---|---|---|---|
| v1.6 (merged, PR #11) | 1,680,320 | 8,961,768 | 2,281,080 | 233,332,948 | 19,988 B |
| `dr` + `callslo` (**v1.7**) | **1,664,536 (-0.9%)** | **8,883,732 (-0.9%)** | **2,260,336 (-0.9%)** | **231,452,148 (-0.8%)** | **19,668 B** |

The saving is small: a shortened load still costs one instruction per remaining store.
The build before the banner change measured 1,657,164 / 8,855,880 / 2,250,964 / 230,794,340 (-1.4% / -1.2%
/ -1.3% / -1.1%): the numbers move by about 0.4% with the layout, because which sites
share a page (`callhi`, `callslo`) and which `dr` loads qualify depends on the addresses.

The `at_par` copy-loop variant (-571 B) runs the Mandelbrot point 12.4% slower and the
showcase row 8.1% slower (details in `size_report.md`), so it stays unrolled.

