<!--
  Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
-->

# MC14500 Tiny BASIC

The gate-level MC14500 computer from `MC14500/VerilogImpl` (74xx logic, one
MC14500 ICU, 2 KB 6116 RAM) running the MC14500 Tiny BASIC interpreter
(`MC14500/ASM/interp/mcbasic.asm`) in the [8bitworkshop](https://8bitworkshop.com/redir.html?platform=verilog&githubURL=https%3A//github.com/VinCBR900/misc-computers/tree/main/mc14500_8bitworkshop&file=mc14500_top.v)
IDE, with the IDE's keyboard and a 32-column green text display.

The CPU board is the real netlist, not a behavioural stand-in. Only the ROM
image (`$readmemh`), the terminal, the keyboard shim and the video timing in
`mc14500_top.v` are simulation-environment glue.

## Run it

Open (the repository's default branch must contain this folder):

[https://8bitworkshop.com/redir.html?platform=verilog&githubURL=https%3A//github.com/VinCBR900/misc-computers/tree/main/mc14500_8bitworkshop&file=mc14500_top.v](https://8bitworkshop.com/redir.html?platform=verilog&githubURL=https%3A//github.com/VinCBR900/misc-computers/tree/main/mc14500_8bitworkshop&file=mc14500_top.v)

or, in the IDE: platform **Verilog**, menu *File > Import from GitHub*, URL
`https://github.com/VinCBR900/misc-computers/tree/main/mc14500_8bitworkshop`,
then select `mc14500_top.v` as the main file. Press Run, click the display and
type. Lower case is converted to upper case.

A showcase program is already in RAM at power-up (pBASIC's showcase, ending
with the Mandelbrot picture): type `LIST` to see it and `RUN` to run it. The
Mandelbrot is very slow (about 10 s of simulated time per character even at
full speed, hours for the picture); the earlier sections print within seconds.
`NEW` empties the program store. See "Showcase preload" below to change the
program.

Why this folder is at the repository root, flat, with copies of the board
sources: the IDE's GitHub import reads exactly one directory level (the
repository root, or one top-level folder), ignores sub-folders, and always uses
the repository's default branch (the branch in the URL is ignored).
`sync.sh` refreshes the copies (`sync.sh check` reports stale ones).

Example session (type each line, then Enter):

    NEW
    10 A=5
    20 PRINT A
    30 A=A*2
    40 IF A<100 GOTO 20
    RUN

See the header of `MC14500/ASM/interp/mcbasic.asm` for the statements
(`A=expr`, PRINT, WR, ASK, IF, GOTO, RUN, END, NEW, LIST) and the known
limitations.

## Limits of this port

- 32 columns by 30 rows; a longer line wraps.
- No backspace (the interpreter has no editing keys); no break key.
- Only Enter and printable characters reach the interpreter. The IDE sends a
  key event for Shift, Ctrl, Alt and Caps Lock themselves (codes 16, 17, 18,
  20), which the shim drops. It cannot tell the arrow, Home/End, Page, Insert,
  Delete and function keys from characters (they arrive as `%&'(`, `$`, `#`,
  `!`, `"`, `-`, `.`, `p`..`{`): do not press them while typing.
- Type-ahead is a 32-key FIFO; a key typed while the interpreter is busy waits
  there. The interpreter has no input buffering of its own, so the shim starts
  each received byte only while the CPU is polling the receive pin.
- Lower case is turned into upper case before it reaches the interpreter
  (so `PRINT "hello"` prints `HELLO`). Set `parameter UPPER = 0` in
  `mc14500_top.v` to disable it.
- The keyboard is ignored for 131072 clocks after reset (more than one video
  frame), because the simulator randomises inputs at power-up.
- Speed: one board clock per video pixel clock (about 4.86 MHz), 4 clocks per
  instruction. A simple statement takes about 170,000 clocks (about 35 ms).

## Files and Folder

| File | What |
|---|---|
| `BASIC/HANDOVER.md` | Handover document to get you up and running |
| `BASIC/optimisation_summary.md` | Closing summary of the size and speed optimisation (all versions in one table, what was not done and why) |
| `ASM/Program.cs` | Assembler |
| `ASM/instructions.md` | Instruction set overview |
| `ASM/macros.txt` | Macro definitions (no comments allowed) |
| `ASM/interp/mcbasic.asm`| Tiny BASIC interpreter |
| `ASM/interp/ARCHITECTURE.md` | How the interpreter is built: the 1-bit CPU, the macro layer and the interpreter's own conventions |
| `BASIC/optimisation/pbasic_showcase.bas` | Preloaded Demo BASIC program including mandelbrot |
| `VerilogImpl/mc14500` | MC14500 1-bit CPU verilog |
| `VerilogImpl/computer`| Tholin's extended Computer Design |
| `VerilogImpl/computer/ARCHITECTURE.md` | Hardware reference: block diagram, I/O ports, clocking, open issues, and every difference between the real MC14500B, the Verilog model and the KiCad sheet with what fixing each changes |
| `../mc14500_8bitworkshop` | Working directory for 8bitworkshop simulator which needs all files together |
| `../mc14500_8bitworkshop/mc14500_top.v` | Top level verilog code that wraps `computer.v` with an IDE VDU terminal  |
| `../mc14500_8bitworkshop/LICENSE` | Copy of the repository's MIT licence (the IDE ignores it) |

## Showcase preload

A simulation-only test aid (the hardware has no preloaded RAM): `mc14500_top.v`
loads a program into the 6116 model's memory array with `$readmemh`, as the
testbench's `+ram=` does, and the project uses the demo ROM, whose cold start
keeps the program store instead of emptying it. To change the program edit the
RAM `$readmemh("ram_pbasic.hex", ...)` line in `mc14500_top.v` (`ram_pbasic.hex` or
`ram_features.hex`; keep the file name a quoted literal, the IDE finds its data
files by scanning for that); to
use the production ROM and an empty store define `NO_SHOWCASE` (the Verilator
checks do). The images are made by `sync.sh` with
`MC14500/BASIC/tools/mk_8bw_ram.py <program.bas> <out.hex>`; the program must
fit the 1792-byte program store, so both showcases cannot be loaded at once.

## Board change needed for the IDE

`computer.v` v1.2 gates the DIA/DIB parallel-load strobes with `CLK2_b & CLK1_b`
(phase S0 only; one spare gate of an existing 74HC08, no new package). With the
old gating, a `NOPO n` that followed an instruction with a different I/O
address could pulse the old address's load pin, because the address latch and
the instruction register change on the same clock edge. Verilator 5 never
showed it; the IDE's simulator evaluates the netlist in a different order and
did (the interpreter lost results after about 45,000 clocks). It is a real
race between two propagation paths, so the fix applies to hardware too. The
KiCad files in this repository (last changed in 2023) are not updated, and
are behind more than this fix: they have no RAM page latch and no UART
receive input (both v1.1), and they clock the DIA/DIB shift registers from
CLK2 where `computer.v` uses /CLK2. Treat `computer.v` as the reference
design.

## How it was checked

- Native Verilator 5: all 29 regression programs pass
  (`MC14500/BASIC/tools/regress.sh`), and the typed test sets (`imm`, `prog`,
  `arith`, `paren`, `ask`) give the expected transmit bytes and the expected
  screen (`tb_8bw/check.py`); the showcase preload prints what the model
  predicts (`tb_8bw/check_show.py`); modifier-key codes mixed into the typing
  are ignored (`tb_8bw/check_keys.py`); a 32-character line followed by CR gives one row
  break, not two (`tb_8bw/check_wrap.py`, see "Terminal" below); every data file is found by the IDE's own
  dependency scan (`tb_8bw/check_ide_deps.py`, also run by `sync.sh check`).
- The IDE's own toolchain (its Verilator 4.205 front end and its HDL
  WebAssembly simulator, run headless in Node with randomised power-up state):
  the same sets, the showcase preload and the modifier-key typing give
  byte-identical output. The IDE in a browser is not reachable from the
  build environment; a first run there by the repository owner showed typing,
  LIST and NEW working, and the Shift-key problem above was found from it.

## Terminal

`signetics_term.v` is 32 columns wide. It moves to the next row after drawing column 31
and a CR starts yet another row, so a line of exactly 32 characters followed by CR (every
row of the Mandelbrot picture, BASIC line 830 of the showcase) used to leave a blank row.
`mc14500_top.v` v0.7 drops a CR that directly follows a character drawn in column 31, the
deferred wrap of a real terminal. The terminal module, the BASIC programs and the ROM are
unchanged. The serial output of the board still contains the CR LF; only the display
differs.

## Licence

MIT, as the repository (`LICENSE`, copied here by `sync.sh`): the board files
and `HC*.v`/`HY6116A.v`/`MC14500.v` are Copyright (c) 2023 Tholin (89Mods),
`computer.v` also has modifications by Vincent Crabtree (2026), and
`mc14500_top.v`, the tests and the scripts are Copyright (c) 2026 Vincent
Crabtree. The three Mango One files (`font_cp437_8x8.v`, `hvsync_generator.v`,
`signetics_term.v`) are CC0, by Steven E. Hugg / 8bitworkshop; each carries an
attribution line.
