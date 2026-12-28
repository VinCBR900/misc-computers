<!--
  Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
-->

# MC14500 assembler and C simulator -- v1.3

How to build and run the two tools that turn an MC14500 assembly program into a
ROM image and run it without the Verilator model: the assembler `asm14500`
(`MC14500/ASM/asm14500.c`, v1.2) and the instruction-level C simulator
`sim14500` (`MC14500/BASIC/tools/sim14500.c`, v1.5). The instruction and macro
reference is `MC14500/ASM/instructions.md` (v1.11); the interpreter that these
tools were built to test is `MC14500/ASM/interp/mcbasic.asm`.

History:
- v1.3 -- assembler v1.2: a `macros.txt` that is older than the assembler (no `calllo` or
  `callslo` macro) is reported at start-up with exit status 1 instead of failing in pass 4 with
  `Invalid expression` (`-nocallhi` / `-noopt` still work with an old file). Simulator v1.5: its own
  64-bit number parser instead of `strtoull`, which the Windows `tcc` runtime lacks
  (`undefined symbol 'strtoull'`). Checks: `asmoptcheck.py` v1.2, `simbascheck.py` v1.1.
  Old version archived as `archive/simulator_and_assembler_v1.2.md`.
- v1.2 -- simulator v1.4: `--bas` stores each line with the length byte L the interpreter has
  used since mcbasic v1.4 (before, every preloaded line lost its first character); new check
  `simbascheck.py` (regress test 29, `sim_bas`). Assembler v1.1: options `-nodr` (partial `dr` loads) and callhi for `calls` slots
  (`callslo`); `asmoptcheck.py` v1.1 and `fuzz_asmopt.py` v1.2 cover them (fuzz modes dr and
  slots). Old version archived as `archive/simulator_and_assembler_v1.1.md`.
- v1.1 -- the assembler is the C program `asm14500` (replaces the Mono `asm.exe`):
  options, the optimisations (callhi, regs), the register-state lint, the listing
  with its Symbols section; the simulator has `--rtnskip`; `runsim_c.sh` passes
  `ASMFLAGS` / `SIMFLAGS`; new checkers `asmoptcheck.py` and `fuzz_asmopt.py`.
  Old version archived as `archive/simulator_and_assembler_v1.0.md`.
- v1.0 -- first version (assembler v1.1 with `rset`, simulator v1.2).

## 1. The toolchain at a glance

```
 source.asm  --asm14500 + macros.txt-->  source.bin   raw ROM image (what sim14500 and the board load)
                                        source.txt   one hex byte per line ($readmemh; Verilator +rom=, 8bitworkshop .hex)
                                        source.lst   listing: symbol table, every statement with its address, Symbols
 source.txt/.bin --sim14500-->  serial output on stdout (TX), optional RAM dump
 source.txt      --Vtb (Verilator model of computer.v, the reference)-->  the same, gate level
```

Nothing here changes the Verilog: the model in `VerilogImpl/computer/computer.v`
is 74xx-series logic that could have been built in the 1970s, and `sim14500`
is a behavioural copy of it (checked against Verilator, section 6).

Build everything once (Linux; needs a C compiler, and Verilator only if you
want the reference model):

```
bash MC14500/BASIC/tools/build.sh MC14500      # asm14500 (repo root) + the Verilator model
gcc -O2 -o sim14500 MC14500/BASIC/tools/sim14500.c
```

Both C programs build with gcc, clang or tcc (Windows: `tcc -o asm14500.exe
MC14500/ASM/asm14500.c`). The scripts in this folder build them on demand when
they are missing or older than their source (`CC`, `CFLAGS` select the compiler,
default `gcc -O2`; `CFLAGS=` with tcc).

## 2. The assembler

### Build and run

```
gcc -O2 -o asm14500 MC14500/ASM/asm14500.c     # or: tcc -o asm14500.exe MC14500/ASM/asm14500.c
cd MC14500/ASM
../../asm14500 interp/mcbasic.asm              # Windows: ..\..\asm14500.exe interp\mcbasic.asm
```

- It must be started in the folder that holds `macros.txt` (it opens
  `macros.txt` in the current directory), normally `MC14500/ASM`. Use the `macros.txt` of the
  same release as `asm14500.c` and `mcbasic.asm`; the optimiser rewrites call lines into the
  macros `calllo` and `callslo`, and an old file without them is refused at start-up.
- One source file per run. The three outputs are written next to the source with
  the extension replaced: `.bin`, `.txt`, `.lst`.
- Options: `-verbose` (listing with every macro expanded), `-noopt` (no
  optimisation: the bytes of the original assembler), `-nocallhi`, `-noregs`,
  `-nortn`, `-nodr`, `-nolint`, `-help`. The optimisations (callhi, regs, dr), the lint and the
  listing format are described in `instructions.md`, section "The assembler
  (asm14500)". Optimised sites and warnings are printed on the console as well.
- It prints `Pass 1` ... `Pass 4` and any `rset` size lines. **An error stops
  the run with a message `Error on line N: ...` and a normal exit status (0), and
  writes no output files; a `.bin` left over from an earlier good run is still
  there.** Delete the outputs first (`runsim.sh` does) or look for the message.
  A bad command line, a missing file, a malformed `macros.txt` or a `macros.txt` older than
  the assembler exits with 1.
- The assembler does not limit the image to the board's size: the program
  counter is 15 bits wide, so the ROM is at most 32,768 bytes; a larger image
  assembles but cannot run.
- `ASM/Program.cs` (the C# assembler, v1.1) is no longer maintained; the
  optimising C# draft that `asm14500.c` was ported from is
  `ASM/archive/Program_v1.2.cs.txt` (the two give identical bytes).

### Source format

```
; a comment runs from the first ';' to the end of the line
SYM equ 40                 ; a symbol: name, equ, value (number or symbol already defined)
start:                     ; a label: name and ':' in column 0
	setup                  ; an instruction starts with a blank or a tab
	ldmi SYM,0x2A
	jmp start
end                        ; stops the assembly (optional)
```

- Instructions are indented; labels and symbols start in column 0. Names are
  case-insensitive: the whole line is lower-cased, **including character
  literals, so `ldmi X,'A'` stores 0x61 ('a')**; write `0x41` (the interpreter
  source does, with the character in a comment). Only `rset` keeps the case of its
  strings and character literals.
- Numbers: decimal, `0x1F`, `0b101`, `'a'`. There are **no expressions**:
  `SYM+1` is not valid in an argument. Use another `equ`, or a macro that takes
  the two cells as separate arguments (`cpw`).
- Labels may be used before they are defined (macro arguments are resolved in
  pass 2). An `equ` value may only use symbols that are already defined above it.
- A label or symbol may not start with a digit, `.` or `$`, may not contain
  `- + * / > < , \ ' % . $` or a blank, may not be one of the reserved names
  `mar rr dob dr dia dib zf cf`, and may be defined once.
- Predefined symbols: `dr`=0, `mar`=1, `dob`=2, `dia`=3, `dib`=4, `zf`=8, `cf`=9
  (the I/O addresses of the registers and flags; see `instructions.md`,
  "Registers").
- Blanks collapse to one, and trailing blanks are dropped, before a line is
  parsed.

### Native instructions

The 14500's 16 instructions are the opcode (low nibble); the high nibble is an
I/O address 0..15. The assembler writes `byte = (address << 4) | opcode`.

| op | mnemonic | op | mnemonic | op | mnemonic | op | mnemonic |
|---|---|---|---|---|---|---|---|
| 0 | `nopo` | 4 | `andc` | 8 | `sto` | 12 | `jmp` |
| 1 | `ld` | 5 | `or` | 9 | `stoc` | 13 | `rtn` |
| 2 | `ldc` | 6 | `orc` | 10 | `ien` | 14 | `skz` |
| 3 | `and` | 7 | `xnor` | 11 | `oen` | 15 | `nopf` |

Example: `sto 15` is `F8`; `ld 0` is `01`. In this computer `nopf` (usually
written as the macro `str`) is the RAM write strobe, `skz` skips the next
instruction when RR is 0, `jmp` loads the PC from the `dr` shift register, and
`nopo 1` / `nopo 2` load `dia` / `dib` from RAM (the macros `loda` / `lodb`).
Two forms exist only in the assembler: `ldi rr,0|1` becomes `ldc 0` / `ld 0`
and `sti 0|1,X` becomes `stoc X` / `sto X`.

### Macros (`macros.txt`)

Everything else (`ldi`, `call`, `return`, `jmp label`, `add`, `loda` ...) is a
macro. `macros.txt` has one macro per paragraph: an unindented definition line
`name arg,arg` and indented body lines, macros separated by blank lines. Macros
may use other macros (expanded repeatedly in pass 2). `macros.txt` has no
comment syntax (every unindented line starts a macro, and a blank line inside a
body is an error); the macro set is documented in `instructions.md`.

- An argument in a definition is either a literal word (`dia`, `mar`, `dob`:
  matches only that word), `$name` (matches anything), or `[inreg]` (`dia` or
  `dib`). The first definition that matches a source line wins, so a specific
  macro (`ldi mar,$a`) must come before a general one.
- A body line can use `$name` (the value), `$name.N` (bit N of it, 0 or 1),
  `$name.N!` (that bit inverted), `[inreg]`, and `[next]` / `[next].N` (the
  address of the instruction after the macro, used by `call`).
- A macro argument is a number or a symbol; it is converted to a number
  before the body is built, which is why it cannot contain arithmetic.
- Sizes of macros (a `call` is 51 bytes, an `add_nz` 130) are in `instructions.md`;
  they are the main cost of this machine: one instruction is one byte but a
  16-bit jump is 15 bit writes.

### `rset` -- RAM initialisation directive

`rset <addr>=<value>[, ...]` stores constants and strings into RAM cells with
fewer bytes than an `ldmi` list, by exploiting the shift registers `mar` and
`dob`:

```
	rset IPLO=IBUF, IPHI=0, IBUF="MC14500 pBASIC V1.7\r"    ; 22 cells, 208 bytes (ldmi: 396)
```

It writes the page selected by the last `page`, needs IEN = OEN = 1, and clobbers
RR, `mar` and `dob`. Full syntax, the escapes, the cost model, the error list
and the one catch (the comment and blank-run handling inside strings) are in
`instructions.md`, section `rset`. It is checked on the hardware model by
`test_pgms/rset_test.asm` (all of RAM page 1 compared after a mix of rsets) and
on the assembler side by `BASIC/tools/rsetcheck.py`.

### Output files

- `.bin` -- the ROM image, one byte per instruction; the board and `sim14500`
  load it at address 0.
- `.txt` -- the same bytes as hex, one per line, then a line with a blank. This is
  the `$readmemh` format the Verilator testbench (`+rom=`) reads and the
  8bitworkshop `.hex` files use; it is **not** Intel HEX. (The repository's
  `.gitignore` ignores `.bin`, `.lst` and `ASM/**/*.txt`.)
- `.lst` -- the listing: a header with the options, the ROM size and every
  optimisation report, `equ name decimal 0xHEX` for every symbol (labels
  included), then every source statement with its address and size and, as
  address / byte / mnemonic rows, its ROM bytes (with `-verbose` also the
  expansion of every macro), and last a `Symbols:` table (label or equ, address
  or value, USED/UNUSED). Use it to see what a macro really emitted and what the
  optimiser removed.

### Four passes

1. Read the file, drop comments, record labels and `equ`s, and count the length
   of every instruction (macros: recursively) to know each address.
2. Expand macros until none are left.
3. `ldi rr,N` and `sti N,X` become native instructions; the optimisers run (layout,
   callhi, expansion, regs and dr are repeated until the choices stop changing).
4. Encode the bytes and write `.lst`, `.bin` and `.txt`.

## 3. The C simulator `sim14500`

A behavioural, instruction-level model of the computer in `computer.v`: the
MC14500 ICU, up to 32 KB of ROM, the bit-serial `dr` / `mar` / `dob` / `dia` /
`dib` shift registers, the 8-bit scratchpad (flags, UART), the 3-bit RAM page
latch and the 2 KB 6116 RAM. One C99 file, no libraries, built for Linux, macOS
and Windows (MSYS2/MinGW or `tcc`).

```
gcc -O2 -o sim14500 MC14500/BASIC/tools/sim14500.c       # Windows, Tiny C: tcc -o sim14500.exe sim14500.c
```

### Typical runs

```
sim14500 MC14500/ASM/test_pgms/hellorld.txt                     # run an assembled ROM, show what it transmits
sim14500 mcbasic.txt --upper --input "PRINT 6*7"                # type a line (CR is added)
sim14500 mcbasic.txt --upper --input "10 A=A+1" --input "20 IF A<5 GOTO 10" --input RUN --input "PRINT A"
sim14500 mcbasic.txt --upper < script.txt                       # live stdin (LF becomes CR)
sim14500 mcbasic.txt --bas showcase.bas --input RUN             # preload a BASIC program
sim14500 test.txt --hex --idleclks 400000 --maxcycles 30000000  # as the testbench does for regress.sh
sim14500 prog.bin --pctrace 200 --stats                         # first 200 PC changes and final state
```

`mcbasic.txt` here is `ASM/interp/mcbasic.txt` (assemble `interp/mcbasic.asm`
first). The program starts at address 0, as the board does after reset.

### Options

| option | meaning |
|---|---|
| `<rom.txt \| rom.bin>` | The ROM: `.bin` is raw (loaded at `--load-addr`, default 0); anything else is text hex as the assembler's `.txt` (`$readmemh` syntax: `//` comments and `@hexaddr` lines allowed). A byte `0xF0` (`nopo 15`) halts the simulator. |
| `--input "line"` | Queue a line of serial input, CR added; repeatable; consumed in order as if typed. At most 4,096 bytes in total per run (split bigger inputs over several runs, as `arithcheck.py` does). Takes precedence over stdin. |
| `--rxhex HEX` | Queue raw input bytes as hex digits (`48490D`), like the testbench's `+rxhex=`. |
| `--upper` | Convert received a-z to A-Z (the interpreter wants upper case; the 8bitworkshop top does this too). |
| `--maxcycles N` | Stop after N clocks (default 4,000,000,000; 4 clocks per instruction). `0` = unlimited, and also switches off the "input exhausted" exit. |
| `--idleclks N` | Stop cleanly after N clocks with no serial activity and no input pending. |
| `--hex` | Print every transmitted byte as `%02x `. Without it only bytes 1..127 are printed (CR LF as the program sends them). |
| `--raw` | Write every transmitted byte to stdout unchanged. |
| `--verbose` | Trace every instruction to stderr (very slow). |
| `--stats` | Print clock and instruction counts and the final register state at exit. |
| `--load-addr N` | Load address of a `.bin` ROM. |
| `--ram FILE` | Preload the 2 KB RAM from text hex in logical order (byte 0 = page 0 offset 0 ... byte 2047 = page 7 offset 255; `@addr` allowed): the testbench's `+ram=`. |
| `--bas FILE` | Preload a BASIC program (one numbered line per line) into the interpreter's program store; applied at the first serial poll, so the ordinary ROM works. Each line is stored as `lo hi L text CR` (L = text length + 2) and costs its text + 4 bytes of the 1,792-byte store, exactly as typed lines do (v1.4 of the simulator; before, the L byte was missing). Lines may be longer than the 40-character input buffer (up to 253); the interpreter has no `REM` (the first letter selects the statement: `R` runs the program) and needs upper case: add `--upper` to type lower case at the console. |
| `--ramdump FILE` | At exit write the RAM as 2,048 hex bytes, one per line (`+ramdump=`). |
| `-w ADDR` / `-W ADDR` | Log every write to a logical RAM address (0..2047) / stop at the first write. Repeatable. |
| `-m ADDR LEN` | Dump LEN RAM bytes from ADDR to stderr at exit (up to four). |
| `--pctrace N` | Print the first N program-counter changes to stderr as `[sim] pc#I clk C addr A`. |
| `--rtnskip` | `rtn` also skips the next instruction, as the MC14500B datasheet says (default: it does not, like `MC14500.v`). Code from the assembler's `regs` optimiser (`rtn` + `nopo 0`) runs the same either way; `asmoptcheck.py` and `fuzz_asmopt.py` run both. |
| `--help` | Print the usage. Numbers accept decimal, `0xHEX` and `0octal`. |

Exit status 0 after a normal stop (halt, idle limit, clock limit, input
exhausted), 2 for a usage or file error. The reason is printed to stderr
(`[sim] stopped: idle ...`) when it is not a halt or when `--stats` is given.

### Serial I/O is trapped, not timed

The simulator does not model baud-rate timing. A rising edge on I/O 14
(`UART_clk`) is a transmit clock: ten edges are start bit, eight data bits LSB
first and stop bit; the program's delay loops cost clocks but are otherwise
irrelevant. A read of I/O 10 (`UART_rx`) returns 1 (idle) when no input is
pending; with a byte pending the next read returns the start bit (0) and the
eight reads after it return the data bits, one per read whatever the program
does in between. Consequences: clock counts from the simulator include the
program's own delay loops (so they match the real instruction stream) but TX
and RX never overlap or drop characters; a program that reads I/O 10 for any
other purpose in the middle of a byte would desynchronise it.

### Model notes (what the netlist does that a datasheet would not say)

- `dr` (16 bits), `mar`, `dob`, `dia`, `dib` (8 bits each) are literal shift
  registers; a value is shifted in LSB first. `mar` and `dob` keep the first bit
  in their top stage, so RAM is bit-reversed inside the 6116, which the simulator
  hides: all files and options use logical addresses.
- Only `skz` skips; `rtn` clears `mar` (it does not skip, unless `--rtnskip`).
- A skipped instruction still latches its I/O address nibble: it still shifts
  `dia`/`dib` for addresses 3/4 and still does the parallel load (as a `nopo`)
  for addresses 1/2.
- Reads of unused I/O addresses (0, 1, 2, 5, 6, 7) return 1. IEN and OEN are 0 at
  power-up until a program sets them (`setup`).
- 4 clocks per instruction, no delay slot after `jmp`.

### Speed and accuracy

About 800 million simulated clocks (200 million instructions) a second on a
desktop core: a run of 82 million clocks (one Mandelbrot point of the BASIC
interpreter, 21.7 million clocks, plus a 60-million-clock idle wait) takes 0.1 s.
Against the Verilator model of `computer.v` the clock counts agree to within one clock on
the 64 M and 92 M-clock benchmark runs, with identical output; the C simulator
runs the whole regression in about 20 s, against about 80 s. Verilator stays the
reference (it is the netlist); use it for a final run.

## 4. Testing a program

| what | tool |
|---|---|
| run one program on the gate-level model | `bash BASIC/tools/runsim.sh test_pgms/x.asm out +hex +idleclks=400000 +maxclks=30000000` (assembles, then runs `Vtb`) |
| the same on the C simulator | `bash BASIC/tools/runsim_c.sh test_pgms/x.asm out +hex ...` (the testbench plusargs are translated) |
| all validated tests (28) | `MC14500_ROOT=<MC14500 dir> bash BASIC/tools/regress.sh`; `RUNSIM=runsim_c.sh` for the C simulator |
| the interpreter against its Python model | `ASM/interp/interp_test.py` (sets imm, prog, arith, paren, ask, stress, oom, show), run by `regress.sh` |
| the `rset` directive | `test_pgms/rset_test.asm` (hardware) and `BASIC/tools/rsetcheck.py` (assembler errors, determinism, size) |
| the assembler's options, optimisations and lint | `BASIC/tools/asmoptcheck.py` (options, dr and callshi cases, lint cases, Tholin's programs built six ways, random programs `-noopt` against optimised, also with `--rtnskip`); `BASIC/tools/fuzz_asmopt.py` is its fuzzer (modes callhi / slots / regs / dr / both; env `SIMFLAGS`) |
| `--bas` preload against the interpreter's store format | `BASIC/tools/simbascheck.py` (LIST gives back the showcase file, typed and preloaded programs behave the same, a line over 40 characters, a store filled to the last byte, the two refusals; regress test `sim_bas`) |
| assemble and run in one step | `BASIC/tools/runsim_c.sh` (env `ASMFLAGS` = assembler options, `SIMFLAGS` = simulator options) |
| arithmetic of the interpreter | `BASIC/tools/arithcheck.py` (`*`, `+`, `-` against Python on 1,225+ pairs each) |
| a rewritten macro against its original | `BASIC/tools/macrocheck.py` (exhaustive over the operand values) |
| static check of `mar`, RR and `dr` assumptions | `BASIC/tools/marlint.py interp/mcbasic.asm` |
| two ROM builds against each other | `BASIC/tools/fuzz_interp.py` (random typed sessions on the gate-level model) |
| the 8bitworkshop port | `mc14500_8bitworkshop/sync.sh [check]` and `tb_8bw/check.py` |
| copyright notices | `BASIC/tools/copyright.py --check` |

`MC14500_ROOT` must point at the `MC14500` folder for the scripts that need it.

## 5. Gotchas

- `mar` is not set by magic: a bare `loda`/`lodb`/`str` uses whatever `mar` the
  previous instruction left. `marlint.py` checks the interpreter for this.
- `ldi dob,K` needs RR = 1. After `ldr mar,...` and the arithmetic macros RR holds
  the last bit processed; write `ldi rr,1` first.
- ROM cannot be read as data: a constant table has to be stored into RAM at start
  (`ldmi` or `rset`).
- `call`/`return` keep the return address in RAM 254/255 of the current page, so
  any call overwrites it; use `calls name,H,L` (private return cells) for a
  routine that calls another one.
- The assembler's exit status does not report errors (section 2); `runsim.sh` and
  `runsim_c.sh` check for the `.bin` instead and exit with 3 if it is missing.
- The optimiser changes instruction counts (`regs` removes loads, `rtn` + `nopo 0` replaces
  shifts): a program that times itself by counting instructions must be assembled
  with `-noregs`. Code with `sti` / `ldi dob` that depends on RR = 1 gets a lint warning.
- The simulator's input queue is 4,096 bytes per run; `--input` lines are echoed by
  the interpreter, so very long sessions are better split.
- `rset` strings: `;` starts a comment even inside a string, and runs of blanks
  collapse; write `\x3B` and `\x20` instead.
