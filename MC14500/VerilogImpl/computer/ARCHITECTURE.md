<!--
  Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
-->

# MC14500 computer: hardware architecture -- v1.1

Dec 21, 2026 (v1.1: Dec 27, 2026) · Vincent Crabtree

Hardware reference for the gate-level computer in this folder (`computer.v`).
Software architecture of the BASIC interpreter is in `ASM/interp/ARCHITECTURE.md`.

## Changelog
- v1.1: new section "Model, schematic and silicon" (every difference between the chip, `MC14500.v`,
  `computer.v` and the 2023 sheet, how it was established, what fixing it changes);
  `BASIC/tools/hwvariants.sh` repeats the experiments; the issue table below now carries
  the new evidence; 29 regress tests. Old version in `archive/ARCHITECTURE_v1.0.md`.
- v1.0: first version, written against `computer.v` v1.2 and the KiCad sheet of
  2023. Port names, wiring and the numbered issues below were checked against the
  Verilog, `sim14500.c`, the netlist of `KiCad/mc14500.kicad_sch` and the
  datasheet before it was added to the repository.

## Overview

This is a bit-serial computer built from one MC14500B 1-bit processor and 74-series logic. The Verilog model (v1.2) passes all 29 regression tests. The KiCad schematic differs from it in ways that matter, so do not build from the schematic as drawn. The section "Model, schematic and silicon" lists every difference and what fixing it changes.

| Item | Value |
| --- | --- |
| Processor | MC14500B, 1-bit, 16 opcodes |
| Program memory | 32 KB ROM (28C256), 15-bit program counter |
| Data memory | 2 KB SRAM (6116), 8 pages of 256 bytes |
| Single-bit storage | 8 addressable bits, holding flags, scratch and serial output |
| Serial | Bit-banged transmit and receive, no UART chip |
| Clock | 4 input clocks per instruction; 4 MHz on the schematic gives 1 MHz |

Reviewed: this folder at commit 4ae121f, the CPU model, the KiCad netlist and the [MC14500B datasheet](https://treasures.scss.tcd.ie/hardware/TCD-SCSS-T.20250919.001/Motorola-MC14500B-datasheet-MC14500Brev3.pdf). The design is by Tholin (89Mods), with changes by Vincent Crabtree.

## Block diagram and parts

MC14500 computer block diagram (Verilog v1.2): one 1-bit CPU and one DATA wire move words a bit at a time.

```mermaid
flowchart LR
  CLK["Clock phases<br/>74HC74, ÷4"] -->|X2| CPU["MC14500B<br/>1-bit processor"]
  PC["Program counter<br/>4 × 74x163"] -->|address| ROM["Program ROM<br/>28C256, 32 KB"]
  ROM -->|opcode, bits 3-0| CPU
  ROM -->|bits 7-4| IOA["I/O address<br/>74x175, 74x138<br/>picks the device on DATA"]
  DR["DR: jump target<br/>2 × 74HC164"] -->|on JMP| PC
  CPU <--> DATA(("DATA<br/>one wire,<br/>pulled high"))
  IOA -.-> DATA
  DATA --> DR
  DATA --> MAR["MAR<br/>74HC164"]
  DATA --> DOB["DOB<br/>74HC164, 244"]
  DATA --> PAGE["Page latch<br/>74HC259, 3 bits<br/>(Verilog only)"]
  SCR["Scratch bits<br/>74x259, 4051"] <--> DATA
  DIA["DIA, DIB<br/>2 × 74HC165"] --> DATA
  MAR -->|address 7-0| RAM["2 KB static RAM<br/>6116"]
  PAGE -->|address 10-8| RAM
  DOB -->|write data| RAM
  RAM -->|read data| DIA
```

Data and address paths only; clock phases and write strobes are not drawn. The page latch exists in Verilog, not on the schematic.

Reference designators follow the KiCad schematic.

| Ref | Part | Function |
| --- | --- | --- |
| U16 | MC14500B | 1-bit processor |
| U2 | 74HC74 | Two-stage ring counter making the clock phases |
| U9–U12 | 4 × 74x163 | Program counter |
| U13 | 28C256 | Program ROM |
| U27 | 74x175 | I/O address latch (`Ux` in Verilog) |
| U15 | 74x138 | Low I/O address decode |
| U6, U7 | 2 × 74HC164 | Destination register DR (jump target) |
| U17 | 74HC164 | Memory address register MAR |
| U18, U19 | 74HC164, 74HC244 | Data-out buffer DOB and its RAM bus driver |
| U22, U24 | 2 × 74HC165 | Data-in registers DIA and DIB |
| U14, U20 | 74x259, 74HC4051 | Scratch bits: write latch and read multiplexer |
| U21 | 6116 | Data RAM |
| U1, U3, U4, U5, U8, U25, U26 | 74x04, 00, 08, 32 | Glue logic |
| Verilog only | 74HC259, 74HC04, 74HC00 | RAM page latch `U_page` and its gating |

The schematic has 26 ICs. The Verilog page latch adds three more as modelled.

## CPU, instruction format and data path

Each ROM byte is one instruction: bits 7–4 select an I/O address and bits 3–0 are the MC14500B opcode. The 74x175 holds the address while the CPU executes.

| Code | Opcode | Hardware effect in this computer |
| --- | --- | --- |
| 0 | NOPO | At address 1 or 2, loads DIA or DIB from RAM |
| 1–7 | LD, LDC, AND, ANDC, OR, ORC, XNOR | Reads one bit from DATA into the logic unit |
| 8, 9 | STO, STOC | Writes RR, or its complement, to the addressed bit or shift register |
| A, B | IEN, OEN | Loads the input or output enable from DATA |
| C | JMP | Loads the program counter from DR |
| D | RTN | Clears MAR |
| E | SKZ | Skips the next instruction if RR is 0 |
| F | NOPF | Writes DOB into RAM |

**Program flow.** The program counter is four 4-bit counters with synchronous load. A jump has no delay slot. DR is shifted in most significant bit first; only 15 bits are used. Calls, returns and the stack are [assembler macros](../../ASM/instructions.md), not hardware.

**DATA bus.** One wire with a pull-up (R7). Read sources pull it low through diodes (D8, D10, D12), so an idle read returns 1. The Verilog models the scratch multiplexer as driving both levels; the board’s D8 only lets it pull low.

## Memory map and I/O

The address nibble picks one of 16 one-bit ports. Ports 0–7 serve the word registers and ports 8–15 the scratch bits.

| Port | Write (STO, STOC) | Read | Side effect |
| --- | --- | --- | --- |
| 0 | Shifts a bit into DR | 1 |  |
| 1 | Shifts a bit into MAR | 1 | NOPO loads DIA from RAM |
| 2 | Shifts a bit into DOB | 1 | NOPO loads DIB from RAM |
| 3 | No target | Next DIA bit | Each instruction advances DIA |
| 4 | No target | Next DIB bit | Each instruction advances DIB |
| 5–7 | RAM page bits 0–2 | 1 |  |
| 8 | Scratch bit; assembler symbol `zf` (zero flag) | Same bit |  |
| 9 | Scratch bit; assembler symbol `cf` (carry flag) | Same bit |  |
| 10 | Stored, not readable | Serial receive pin |  |
| 11–13 | Scratch for arithmetic macros | Same bit |  |
| 14 | Scratch | Same bit | Rising edge strobes the testbench’s transmit sampler |
| 15 | Serial transmit pin | Same bit |  |

**Advance rule.** DIA and DIB advance on any instruction with address 3 or 4, whatever the opcode. That includes skipped instructions.

**RAM address.** The address is the 3-bit page followed by the 8-bit MAR. MAR is cleared by RTN, not by reset.

**Bit order.** MAR and DOB fill least significant bit first, so logical bit 0 lands on RAM line 7. DIA and DIB undo this for data. It matters only when preloading or probing RAM, and `tb.v` handles that.

**RAM control.** Chip select is tied low. Output enable is FLAG F, so the RAM drives its data pins except during NOPF. Write enable is NOT (FLAG F AND /CLK2), and DOB drives the RAM data pins during NOPF.

## Clocking, reset and timing

A 74HC74 ring counter splits each instruction into four phases of one input clock each. The table shows the Verilog model’s behaviour.

| Phase | CLK1, CLK2 | What happens |
| --- | --- | --- |
| T0 | 1, 0 | CPU latches the opcode, 74x175 latches the address, first NOPF write pulse |
| T1 | 1, 1 | First NOPF write pulse ends |
| T2 | 0, 1 | CPU samples DATA and updates RR, IEN, OEN and skip |
| T3 | 0, 0 | Counter advances or loads, DIA or DIB shifts, STO and NOPO strobes fire, second NOPF write pulse |

`computer.v` calls T3 “S0”.

**Reset.** RST is active low. It clears the clock flip-flops, address latch, DR, DOB, scratch bits and page latch. MAR, DIA and DIB are not reset. The CPU sees RST inverted through U1. The counter clears synchronously, so U8D passes the input clock to it during reset.

| MC14500B at 5 V | [Datasheet](https://treasures.scss.tcd.ie/hardware/TCD-SCSS-T.20250919.001/Motorola-MC14500B-datasheet-MC14500Brev3.pdf) | This design at 4 MHz, as modelled |
| --- | --- | --- |
| Clock frequency | 1.0 MHz maximum | 1 MHz, at the limit |
| Clock pulse width | 400 ns minimum | 500 ns |
| Instruction setup | 400 ns minimum | 250 ns less counter and ROM delay |
| Clock to flag outputs | 400 ns maximum | 750 ns before a jump or load uses them |
| Clock to DATA | 500 ns maximum | 250 ns before the DR, MAR or DOB shift |

**Clock polarity is unconfirmed.** The datasheet times everything from X1, pin 14, and its pin table lists X1 as the oscillator output and X2, pin 13, as the oscillator input. The board drives X2 and leaves X1 open, which is the usual way to clock the chip. The model assumes X1 follows X2.

Neither the datasheet nor the [handbook text](https://archive.org/stream/bitsavers_motorola14alControlUnitHandbook1977_4934745/MC14500B_Industrial_Control_Unit_Handbook_1977_djvu.txt) states the polarity. The datasheet's one-resistor (RC) oscillator between the pins suggests X1 is an inverted copy of X2, which is an inference, not a statement in the datasheet. Clocking the model CPU on the opposite phase failed all three tests tried. Scope X1 against X2 before trusting any timing here.

## Model, schematic and silicon: what differs and what it means

Three different things have been called "the computer", and they are not the same:

1. **The silicon**: a real MC14500B (datasheet and 1977 handbook) on a real board.
2. **The model**: `computer.v` and `MC14500.v`. Zero delay, two-state, 4 clocks per instruction.
3. **The sheet**: `KiCad/mc14500.kicad_sch` (2023), which predates every v1.x change.

The model is what every test, the assembler's optimiser and the simulators were validated against. The sheet is a hand-wired board that the model was never checked against, and the datasheet is the only evidence for the chip. This section lists every difference found, how each was established, and what fixing it would change. The sheet was compared by extracting its netlist (wires, labels, junctions, power symbols) and checking each glue gate, shift register and bus net against `computer.v`; the chip by reading the datasheet and handbook text. Experiments are repeatable with `BASIC/tools/hwvariants.sh`.

### What matches

Net by net, the sheet and `computer.v` agree on: the clock ring U2 (data inputs cross-wired, outputs CLK1, CLK2 and their complements), the I/O address latch U27 clocked by CLK1, the decoder U15, all glue gates U1, U3, U4, U5, U8, U25 and U26 except the points listed in S2 and S3 below (the spare gates of U26 are grounded on both), the DR chain (U7 to U6 to the counters' load inputs; bit 15 of the counters goes only to a bar graph, so the ROM address is 15 bits), the program counter chain, MAR cleared by RTN (U3 pin 4 to U17 pin 9), DOB, its buffer U19 and the RAM data lines, the scratch latch U14 and mux U20, and the open-drain diode path (D10, D12 from U8 gates; D8 from the mux). The RAM address lines are wired differently but equivalently: on the sheet MAR bits 0 to 7 go to U21 A1 to A8 and A0, A9 and A10 are tied low. The Verilog uses A0 to A7 for MAR and A8 to A10 for the page. Both are a permutation of the same 2 KB, so software cannot tell; only a raw RAM dump or preload image would see the different layout.

### Differences: the CPU chip against `MC14500.v`

| # | Real MC14500B | `MC14500.v` | Established by | Effect on ROM, assembler, simulators |
| --- | --- | --- | --- | --- |
| C1 | `RTN` sets the RTN flag **and skips the next instruction** | does not skip | datasheet, handbook (table and timing figure) | The ROM contains 99 `rtn` sites, all written by the assembler's register optimiser as `rtn` + `nopo 0`; on a chip that skips, `nopo 0` is the skipped instruction. Measured: the model with the skip added passes all 29 regress tests (`hwvariants.sh rtnskip`), and the C simulator's `--rtnskip` is fuzzed in `asm_opt`. No source file (macros, interpreter, test programs) uses `rtn`; only the optimiser emits it. |
| C2 | Pin 13 (X2) is the oscillator **input** (external clock goes here, the board does this), pin 14 (X1) the oscillator **output**; all times are quoted from X1; X1 is held high during reset. The phase of X1 against X2 is not stated | `X1 = X2`; latch on falling X2, execute on rising X2, `WRITE` high while X2 is high | datasheet pin table, handbook "externally clocked at pin 13" | The board's wiring (clock into pin 13, pin 14 open) is the documented way. The phase is unknown. Moving the model's X2 to the other ring output fails every test (`cpu_phase`, 0 of 15), so the model's timing is only right for one phase. If silicon inverts, driving pin 13 from CLK1 instead of /CLK1 gives the model's timing again; nothing in the ROM changes. Needs a scope on X1 against X2. |
| C3 | Flags up to 400 ns, DATA up to 500 ns after the clock edge; 400 ns minimum instruction setup and clock pulse width, 1 MHz maximum | no delays | datasheet table (see timing table above) | Zero-delay simulation cannot show a timing failure. At 4 MHz input (1 MHz instructions) the margins on the board are thin or negative. A slower clock fixes it with no ROM change except the serial bit-time constants, which are uncalibrated anyway. |
| C4 | RST clears the registers, holds the flags low, and the oscillator restarts after reset; reset delay up to half a clock | RST sampled on rising X2: clears RR and holds skip; IEN and OEN are not reset | handbook, header of `MC14500.v` | Every program starts with `setup` (`ien`, `oen` twice) so the enables are set either way. |
| C5 | An instruction that is skipped is "ignored"; the documents do not say whether FLAG O is pulsed for it | the skipped instruction becomes a `nopo`, so FLAG O pulses and a skipped address 1 or 2 loads DIA or DIB | model source; datasheet silent | The ROM has 116 `skz` sites and none skips an instruction on ports 1 to 4 (`BASIC/tools/skipscan.py` on `mcbasic.bin`: 116 `skz` and 99 `rtn` sites), so the answer does not matter to it. Ports 3 and 4 shift DIA and DIB on a skipped instruction regardless, because that is board logic (U27 and the 165s' clock enable), not the CPU. |

### Differences: the sheet against `computer.v`

| # | Sheet | `computer.v` | Established by | What fixing it means |
| --- | --- | --- | --- | --- |
| S1 | U22 and U24 pin 2 (clock) are on CLK2 | `.CP(CLK2_b)` | netlist; model with CLK2 fails 0 of 15 (`dia_clk2`) | **Board fix:** two wires, move pins 2 to /CLK2 (U2 pin 8). Model and ROM unchanged. If a board built from the sheet works, the model's phase assumption (C2) is what is wrong: the zero-delay model cannot decide, only a scope can. |
| S2 | Counter clock pins go straight to /CLK2; the reset path is D3 and R4 (100 R) pulling that net low from U8 pin 11 | `ctr_clk` gate: counters see /CLK2 only when `rst OR clk`; the 163's clear is synchronous, so it needs a clock edge during reset | netlist; analysis; the HC74 model's power-up state hides it in simulation | Estimate, not measured: a 74LS32 output (about 0.4 V) behind a diode and 100 R cannot pull a driven-high 74HC74 output down to a valid low; the node stays at roughly 3 V or more, so there is no clock edge in reset. Without an edge the program counter is not cleared; after the ring stops, /Q2 is high half the time, so a reset would clear the PC only about half the time (reasoning from the ring, not measured). **Board fix:** drop D3 and R4, use spare gate U26D as the model's `ctr_clk`. ROM and model unchanged. |
| S3 | No `S0_win` gate: U26 pin 2 and U5 pin 13 take /CLK2 | DIA and DIB load strobes gated with `CLK2_b AND CLK1_b` (v1.2) | netlist | Without it a `nopo 1` or `nopo 2` that follows an instruction at a different address can pulse the old address's load pin briefly (a race between two gate paths). On HC parts that is a plausible glitch that reloads DIA or DIB with stale RAM data. **Board fix:** spare gate U26C. ROM unchanged. |
| S4 | No page latch, A8 to A10 pulled low (256 bytes of RAM); no serial receive input (U20 pin 15 is scratch bit 2) | page latch U_page, 2 KB, `UART_rx` | netlist | The sheet cannot run the interpreter at all: `page` macros select RAM pages and `rxbit` reads the pin. **Board fix:** one 74HC259 plus an inverter and a NAND (the model's `U_page`), page bits to U21 pins 8, 22 and 19, receive pin to U20 pin 15. ROM unchanged. |
| S5 | No reset button or power-on reset (R1 pull-up only); no serial connector | reset is an input pin | netlist | Add both. No software effect. |
| S6 | 74LS parts (U5, U8, U9 to U12, U14, U15, U26, U27) drive 74HC inputs | levels are not modelled | parts list | An LS output is only guaranteed to reach 2.7 V when high; an HC input needs about 3.15 V at 4.5 V supply. Fit HC or HCT versions. No software effect. |
| S7 | DATA is wired-AND with diodes D8, D10, D12 (low through a diode, about 0.7 V) and the CPU drives DATA too | U8 gates open-drain; the mux drives both levels | netlist | Logically identical. The low level on the bus is a diode drop above ground; check it against the chip's input low threshold. |
| S8 | Write enable and the DOB buffer turn off together after `nopf` | same, but the buffer path is one gate shorter in the model | netlist | Data hold at the RAM write; scope it. |

### What these experiments showed

`BASIC/tools/hwvariants.sh` copies the tree, changes one line of the Verilog copy, rebuilds the Verilator model and runs `regress.sh` on it:

| Variant | Edit | Result |
| --- | --- | --- |
| `base` | none | 15 of 15 (29 of 29 full) |
| `rtnskip` | `MC14500.v`: `skip <= ... \| ~RTN_i` | 15 of 15 (29 of 29 full) |
| `dia_clk2` | U22 and U24 clock from CLK2 as on the sheet | 0 of 15 |
| `cpu_phase` | CPU X2 from CLK1 instead of /CLK1 | 0 of 15 |

The S2 finding does not show up in simulation: with the `ctr_clk` gate removed and the counters preset to a non-zero value, the program counter still clears, because the model's 74HC74 starts with /Q low and its first reset clock gives the counters the one edge they need. A real HC74 powers up either way.

### What is safe on a real board

| Software feature | Depends on | Status |
| --- | --- | --- |
| `rtn` + `nopo 0` (`regs`) | RTN clears MAR; the following instruction may or may not be skipped | Safe both ways (C1) |
| `skz` over any instruction | skipped instructions on ports 1 to 4 | No such site in `mcbasic.bin` (C5) |
| `dr` partial loads | the jump register is only shifted by `dst_clk` and cleared by reset; a taken `jmp` does not change it | Plain digital logic, same on the sheet and the model |
| 15-bit `ldi dr`, 32 KB ROM | counter bit 15 not wired to the ROM | Sheet agrees |
| `callhi`, `callslo`, `calls` slots, `rset` | RAM contents only | Nothing hardware specific |
| `page`, serial receive | page latch and RX pin | Needs S4 |
| DIA, DIB loads and reads | S1 (clock) and S3 (strobe) | The assembler and the model assume the model's wiring; fix the board to match |
| Delay loops and instruction counts | the clock, and `-noregs` for exact counts | Serial timing constants are uncalibrated |

### Fix order

1. Scope X1 against X2 and DATA against the clock (C2, C3). Everything else depends on the answer.
2. S1, S2, S3: two rewired clock pins and two spare gates, so the board runs the model's circuit.
3. S4: the page latch and receive pin, so the interpreter can run at all.
4. S6, S5, S7, S8: electrical clean-up.
5. C1 is optional: the ROM works with or without it. Adding the skip to `MC14500.v` (and the matching copy under `mc14500_8bitworkshop/`) only makes the model agree with the chip. That edit is a change to the Verilog, so it is left for the owner to decide.

## Verification, tooling and open issues

The committed Verilog passes all 29 tests in `regress.sh` under Verilator. That does not check analog behaviour, schematic wiring or real CPU delays.

The repository already has a C# assembler (`ASM/Program.cs`), a C simulator (`BASIC/tools/sim14500.c`), a Verilator testbench (`tb.v`) and an 8bitworkshop port.

Issues are in priority order. Spare gates named here are on U26 of the schematic, where both have grounded inputs.

| # | Issue | Evidence | Fix |
| --- | --- | --- | --- |
| 1 | CPU clock polarity is unconfirmed | Opposite phase fails in simulation | Scope X1 against X2 |
| 2 | Sheet clocks U22 and U24 from CLK2; Verilog uses /CLK2 | Netlist; the model with CLK2 fails 0 of 15 tests (`hwvariants.sh dia_clk2`) | Settle issue 1, then likely rewire pin 2 of both |
| 3 | D3 and R4 may not clock the counter during reset | Estimate: the HC74 output (`/Q` high during reset) against 100 R and a diode drop leaves the node at roughly 3 to 4 V, too high for a 163 clock low | Remove D3 and R4. Use spare gate U26D (pins 12, 13 → 11) as AND of U8 pin 11 (reset OR clock) and /CLK2, feeding only the counter clocks U9 to U12 pin 2, as `ctr_clk` does in `computer.v` |
| 4 | The sheet has no `S0_win` gate (v1.2 glitch-free DIA/DIB load strobes): U26 pin 2 and U5 pin 13 take /CLK2. The pin numbers in the old `computer.v` note followed the Verilog gate order, not the sheet (note corrected together with this document) | Netlist | Put `S0_win` = /CLK2 AND /CLK1 on spare gate U26C (pins 9, 10 → 8, inputs moved off ground) and use it in place of /CLK2 on U26 pin 2 and U5 pin 13 |
| 5 | No reset button or power-on reset | RST has only pull-up R1 | Add one |
| 6 | No page latch or serial receive input on the sheet | Netlist | Add `U_page`; take page bits to U21 pins 8, 22, 19 in place of R14–R16; move U20 pin 15 to RX |
| 7 | No serial connector | UART\_TX reaches only U14, U20 and the LED bar | Add a header |
| 8 | A skipped NOPO 1 or 2 still loads DIA or DIB | Follows from the models (a skipped instruction runs as NOPO with its address latched); an ad hoc test read 00 instead of 0x55; `mcbasic.bin` has no `skz` or `rtn` site that skips ports 1 to 4 | Avoid in code; check on a real chip |
| 9 | RTN skips the next instruction on a real MC14500B | Datasheet and handbook; the Verilog and `sim14500` do not skip | Optional: with the skip added to the model all 29 regress tests still pass (`hwvariants.sh rtnskip`); no source uses RTN, only the assembler's `rtn` + `nopo 0` |
| 10 | Sheet lists 74LS parts that drive HC inputs | LS high output is not guaranteed to reach HC input level | Fit HC or HCT |
| 11 | CPU and U20 can both drive DATA during STO to 8–15 | Seen in simulation; D8 limits it to CPU high, bit low | Scope it; low risk |
| 12 | Write enable and the DOB buffer turn off together after NOPF | The buffer’s path is one gate shorter | Scope data hold; low risk |
