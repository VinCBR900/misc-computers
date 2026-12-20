<!--
  Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
-->

# Speed passes -- interpreter v1.2 and v1.3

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

## Verification

On the v1.3 ROM (20,149 bytes): regress 26/26 on Verilator and on the C
simulator; `marlint.py` 86 uses / 0 problems; `arithcheck.py` 0 mismatches for
`*`, `+` and `-` (1,225 pairs each); expression fuzz against the v1.0 reference
ROM (4 seeds of 800 random expressions, nested parentheses beyond 5 deep,
unbalanced parentheses, bad atoms): 0 differing batches; `fuzz_interp.py` (differential,
gate-level, 40 random typed sessions against the v1.0 reference): all identical
apart from the banner; 8bitworkshop `check.py` prog / arith / paren: TX and
screen match; `sync.sh check` clean. (Run the fuzz on a copy of the ROM
text: re-assembling `mcbasic.asm` while it runs gives a false difference.)

## What is left

Profile of v1.2 after step 4 (share of executed instructions; first 1.1M
instructions of the loop benchmark and first 5M of the Mandelbrot point; step 5
removes the first row):

| routine | loop | Mandelbrot |
|---|---|---|
| `leave_ret` + `push_ret` (software stack, expr1/atom/atom0/getrhs) | 17.6% | 18.8% |
| `fetch` + `incip` | 18.4% | 14.1% |
| `expr` (operator tests) | 3.6% | 14.6% |
| `sub16` | 1.7% | 8.5% |
| `skipeol` | 2.2% | 7.8% |
| `add16` | 6.3% | 5.9% |
| `getline` | 12.0% | - |

Candidates, estimates and not built:

- Merge `atom` into `atom0` (needs a negate flag saved at the `(`): one slot
  pair and about 100 instructions per atom less.
- Fuse `incip` + `fetch` pairs rather than inlining `fetch` (+1.8 KB).
- Test the operator characters in order of frequency in `expr`.
- GOTO line cache (`optimisation/goto_hint.patch` needs refreshing for v1.2,
  +570 B).
