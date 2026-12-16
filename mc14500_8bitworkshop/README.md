# MC14500 Tiny BASIC on the 8bitworkshop Verilog simulator

The gate-level MC14500 computer from `MC14500/VerilogImpl` (74xx logic, one
MC14500 ICU, 2 KB 6116 RAM) running the MC14500 Tiny BASIC interpreter
(`MC14500/ASM/interp/mcbasic.asm`) in the [8bitworkshop](https://8bitworkshop.com)
IDE, with the IDE's keyboard and a 32-column green text display.

The CPU board is the real netlist, not a behavioural stand-in. Only the ROM
image (`$readmemh`), the terminal, the keyboard shim and the video timing in
`mc14500_top.v` are simulation-environment glue.

## Run it

Open (the repository's default branch must contain this folder):

    https://8bitworkshop.com/redir.html?platform=verilog&githubURL=https%3A//github.com/VinCBR900/misc-computers/tree/main/mc14500_8bitworkshop&file=mc14500_top.v

or, in the IDE: platform **Verilog**, menu *File > Import from GitHub*, URL
`https://github.com/VinCBR900/misc-computers/tree/main/mc14500_8bitworkshop`,
then select `mc14500_top.v` as the main file. Press Run, click the display and
type. Lower case is converted to upper case.

Why this folder is at the repository root, flat, with copies of the board
sources: the IDE's GitHub import reads exactly one directory level (the
repository root, or one top-level folder), ignores sub-folders, and always uses
the repository's default branch (the branch in the URL is ignored).
`sync.sh` refreshes the copies (`sync.sh check` reports stale ones).

Example session (type each line, then Enter):

    10 PRINT "HELLO"
    20 GOTO 10
    RUN

See the header of `MC14500/ASM/interp/mcbasic.asm` for the statements
(`A=expr`, PRINT, WR, ASK, IF, GOTO, RUN, END, NEW, LIST) and the known
limitations.

## Limits of this port

- 32 columns by 30 rows; a longer line wraps.
- No backspace (the interpreter has no editing keys); no break key.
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

## Files

| File | What |
|---|---|
| `mc14500_top.v` | 8bitworkshop top level: board, ROM, TX capture, key FIFO and UART-RX generator, terminal, video |
| `computer.v`, `HC*.v`, `HY6116A.v`, `MC14500.v` | copies of the board from `MC14500/VerilogImpl` (see `sync.sh`) |
| `mcbasic.hex` | ROM image, one hex byte per line (assembler output of `mcbasic.asm`) |
| `hvsync_generator.v`, `font_cp437_8x8.v`, `signetics_term.v` | video timing, font and terminal from [Mango One](https://github.com/8bitworkshop/mango_one) (CC0) |
| `sync.sh` | refreshes the copies and the ROM image |
| `tb_8bw/` | tests in plain Verilator (not imported by the IDE) |

## Board change needed for the IDE

`computer.v` v1.2 gates the DIA/DIB parallel-load strobes with `CLK2_b & CLK1_b`
(phase S0 only; one spare gate of an existing 74HC08, no new package). With the
old gating, a `NOPO n` that followed an instruction with a different I/O
address could pulse the old address's load pin, because the address latch and
the instruction register change on the same clock edge. Verilator 5 never
showed it; the IDE's simulator evaluates the netlist in a different order and
did (the interpreter lost results after about 45,000 clocks). It is a real
race between two propagation paths, so the fix applies to hardware too. The
KiCad files in this repository are not updated.

## How it was checked

- Native Verilator 5: all 22 regression programs pass
  (`MC14500/BASIC/tools/regress.sh`), and the typed test sets (`imm`, `prog`,
  `arith`, `paren`, `ask`) give the expected transmit bytes and the expected
  screen (`tb_8bw/check.py`).
- The IDE's own toolchain (its Verilator 4.205 front end and its HDL
  WebAssembly simulator, run headless in Node with randomised power-up state):
  the same sets give byte-identical output. The IDE in a browser was not
  reachable from the build environment, so the page itself has not been seen
  running; the engine has.

## Licence

`mc14500_top.v` and the board follow the repository licence (MIT). The three
Mango One files are CC0.
