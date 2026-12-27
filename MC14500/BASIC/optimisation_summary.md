<!--
  Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
-->

# Size and speed optimisation: closing summary -- v1.0 (interpreter v1.0 to v1.7)

Dec 27, 2026 · Vincent Crabtree

**Status: closed at interpreter v1.7.** This page collects the numbers of every pass in
one place, what each kind of change cost and bought, and what was left undone and why. The
passes themselves are described in `size_report.md` and `speed_report.md`; the Verilog was
never changed (it models 1970s-buildable 7400 hardware), only `mcbasic.asm`, `macros.txt`,
the assembler `asm14500.c` and the tools.

History: v1.0 -- initial version, written when the optimisation work was closed (PR after #12).

## All versions

ROM is the assembled image; clocks are "reset to last TX byte" on the demo build (see
`speed_report.md` for the method; the earlier rows were measured on the gate-level model,
the later ones on the C simulator, which agrees to within one clock). Changes are against v1.1,
the first version with the banner and the first measured on these two programs.

| Version | What it was | ROM | vs v1.1 | `loop_baseline` clocks | vs v1.1 | `mandel_1point` clocks | vs v1.1 |
|---|---|---|---|---|---|---|---|
| v1.0 | straight port | 28,894 B | | | | | |
| v1.1 | new macros, source refactor, banner | 18,991 B | | 5,656,521 | | 40,951,181 | |
| v1.2 | private return slots, leaf routines, parentheses on slots | 20,337 B | +7.1% | 3,337,344 | -41.0% | 21,731,204 | -46.9% |
| v1.3 | banner staged by `rset` | 20,149 B | +6.1% | 3,336,592 | -41.0% | 21,730,452 | -46.9% |
| v1.4 | division, line length byte, inlining, GOTO hint | 23,059 B | +21.4% | 1,895,652 | -66.5% | 9,957,100 | -75.7% |
| v1.5 | cheap dispatch order, size steps | 22,375 B | +17.8% | 1,852,448 | -67.3% | 9,779,312 | -76.1% |
| v1.6 | assembler: `callhi`, register optimiser, fall-throughs | 19,988 B | +5.2% | 1,680,320 | -70.3% | 8,961,768 | -78.1% |
| v1.7 | assembler: partial `dr` loads, `callslo` | 19,668 B | +3.6% | 1,664,536 | -70.6% | 8,883,732 | -78.3% |

Over the whole run, against the straight port: ROM -31.9% (28,894 to 19,668 B, 13,100 B of
the 32 KB still free) and, against v1.1, a loop 3.4 times and a Mandelbrot point 4.6 times
faster. The showcase program up to one Mandelbrot row takes 231,452,148 clocks on v1.7.

## What bought what

| Lever | ROM | Clocks | Remark |
|---|---|---|---|
| Macros and source refactor (v1.0 to v1.1) | -10,404 B (-36%) | -24% to -31% (`interp_show`, `interp_prog`) | Cheapest pass: fewer instructions per `call` and arithmetic macro |
| Private return slots (v1.2) | -109 B | -24.3% loop, -20.8% Mandelbrot | Removed `push_ret` plumbing |
| All speed passes v1.2 to v1.4 together (the slots above, leaf routines, `pnum`, division, length byte, GOTO hint) | +4,068 B vs v1.1 | -66.5% loop, -75.7% Mandelbrot | Most of these cost ROM |
| Free steps and size steps (v1.5) | -684 B | -2.3% loop, -1.8% Mandelbrot | Dispatch and operator order cost nothing |
| Assembler pass 1 (v1.6) | -2,387 B (-10.7%) | -9.3% loop, -8.4% Mandelbrot | Fewer instructions that run and fewer that are stored |
| Assembler pass 2 (v1.7) | -320 B (-1.6%) | -0.9% / -0.9% | Instructions that no longer run |

Until v1.4 speed was bought with ROM. From the assembler on, size and speed moved together,
because a removed instruction is both a byte less and four clocks less every time it runs.
That is what has run out: the last pass returned 1.6% of the ROM and 0.9% of the clocks for
a large analysis and test effort, and the next ones would be smaller.

## What was not done, and why

| Idea | Measured or estimated | Why not |
|---|---|---|
| `at_par` copy loops (a shared `par_copy` for the parenthesis save and restore) | **Measured:** -571 B, but Mandelbrot point +12.4%, showcase row +8.1%, loop +1.2% | Slower on the benchmark that matters; the unrolled copies stay |
| The same with a retuned slot-cell placement | Estimate: recovers about 140 B and 1% of that slowdown | Still a net loss for the Mandelbrot point |
| Decimal output by repeated division by 10 | Estimate: -250 to -350 B, number printing about 2.6 times slower | Left alone on request |
| Register state joined at labels (dataflow in the optimiser) | Not measured | The passes so far each gave 1 to 2% of the ROM; the analysis is the riskiest piece of the assembler |
| Smaller call sequence than 51 B per site (135 sites) | Not measured | Needs a different calling convention, a larger change than any pass here |
| `skipsp` peek inline; `dispatch` second-character test; division loop with the subtract inline; second GOTO hint; shared tail for `incip` | Estimates in `speed_report.md` (about 100 instructions per `skipsp` call for about 90 B a site; +250 B for the division loop; -14 B a site for the `incip` tail) | Each is a fraction of a percent against more ROM |

## Verification of the final state

`regress.sh` v1.16 29 of 29 on Verilator and on the C simulator; `asmoptcheck.py`, `fuzz_asmopt.py`
(modes `callhi`, `slots`, `regs`, `dr`) and `marlint.py` pass, with the analysis mutants caught;
Tholin's original programs (`mandelbrot.asm` and the others) are assembled with every option
combination by `asmoptcheck.py`; the expression and interpreter fuzzers give identical output against a `-noopt` build
of the same source. Hardware: see `VerilogImpl/computer/ARCHITECTURE.md`, section "Model,
schematic and silicon", for what the optimised ROM assumes about the board (nothing outside the
model, apart from the open questions listed there).

## Recommendation

Stop optimising. ROM has 13,100 B free, the remaining size ideas all cost speed, and the
remaining speed ideas each give under 1% for new ROM. The better use of time is to settle the
board questions (`ARCHITECTURE.md`: clock phase, the three schematic differences, the page
latch) and then calibrate the serial timing on real hardware.
