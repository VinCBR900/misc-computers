# Speed pass 1 -- interpreter v1.2 (private return slots)

Goal: fewer executed instructions (4 clocks each) without touching the Verilog.
Measured on the gate-level Verilator model, demo build, `BASIC/optimisation/`
programs.

| benchmark | v1.1 | v1.2 | change |
|---|---|---|---|
| `loop_baseline.bas` (20 x `N=N+1`, `IF N<20 GOTO 20`), clocks | 5,656,521 | 4,284,829 | **-24.3%** |
| `mandel_1point.bas` (one non-escaping Mandelbrot point), clocks | 40,951,181 | 32,438,769 | **-20.8%** |
| ROM image | 18,991 B | 18,882 B | -109 B |

Both transcripts match the Python model; the activity time is the last TX
clock minus the idle limit.

## Where the time went (v1.1)

`tools/perf/callcost.py` on a +pctrace capture: 57-64% of all executed
instructions were call / enter / leave / return plumbing, 34-38% of them
`push_ret` + `leave_ret` alone. A leaf call costs 103 instructions (`call` 51
+ `return` 52); a non-leaf routine cost 559 (+ `enter` 51, `push_ret` 220,
`leave` 17, `leave_ret` 220).

## What changed

`calls name,H,L` (macros.txt, instructions.md v1.6) is `call` that writes the
return address into the routine's own two page-0 cells instead of RAM[255:254];
the routine ends with the existing `return H,L`. A routine entered this way
needs no `enter`/`leave` and no helper call, so a non-leaf routine now costs
the same 103 instructions as a leaf. It is valid for any routine that can never
be active twice at once. The call graph (`mcbasic.asm` header, "Return
slots") has exactly one recursive group -- `expr1`, `atom`, `atom0`, `getrhs`
(parentheses) -- which keeps the software stack. Ten routines were converted:
`skipsp add16 pnum findline skipeol crlf getline prdig prt16 dispatch`
(cells 125-144). `test_pgms/slot_call_test.asm` checks the macro (and was shown
to fail when a slot routine is entered with a plain `call`); the interpreter
stress test's sentinel band now starts at 145.

Verification: regress 24/24, `marlint.py` 68 uses / 0 problems, fuzz 25/25
sessions identical to v1.0 apart from the banner.

## What is left (v1.2 profile, loop benchmark)

1,069,630 instructions (was 1,412,757); call/return plumbing is still about
half (53%), now mostly the 103-instruction leaf calls (`fetch` 950 entries,
`incip` 689, `sub16`, `neg16`, `shl16`, `isdigit`, `isletter`) and the
remaining stack frames of the parenthesis group.

Next candidates, by estimated gain per byte (estimates from the v1.1 traces, not
built): inline the small leaves `shl16` / `isdigit` / `neg16` / `isletter` / the
divide loop's `sub16` (about -11%, roughly +0.3 KB); a multiply that runs
least-significant bit first and stops when the multiplier is exhausted (the
operands of the Mandelbrot point average 4.5 bits against the fixed 16
iterations, about 72% fewer iterations); inlining `fetch` (-12% together with
`incip`, but `incip` is 64 B larger per site, +1.8 KB in all, so fuse `incip` +
`fetch` pairs instead); a GOTO line cache (`optimisation/goto_hint.patch` needs
refreshing for v1.2, +570 B).
