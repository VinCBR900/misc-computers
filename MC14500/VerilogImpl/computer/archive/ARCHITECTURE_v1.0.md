<!--
  Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
-->

# MC14500 computer: hardware architecture -- v1.0

Dec 21, 2026 · Vincent Crabtree

Hardware reference for the gate-level computer in this folder (`computer.v`).
Software architecture of the BASIC interpreter is in `ASM/interp/ARCHITECTURE.md`.

## Changelog
- v1.0: first version, written against `computer.v` v1.2 and the KiCad sheet of
  2023. Port names, wiring and the numbered issues below were checked against the
  Verilog, `sim14500.c`, the netlist of `KiCad/mc14500.kicad_sch` and the
  datasheet before it was added to the repository.

## Overview

This is a bit-serial computer built from one MC14500B 1-bit processor and 74-series logic. The Verilog model (v1.2) passes all 27 regression tests. The KiCad schematic differs from it in ways that matter, so do not build from the schematic as drawn.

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

## Verification, tooling and open issues

The committed Verilog passes all 27 tests in `regress.sh` under Verilator. That does not check analog behaviour, schematic wiring or real CPU delays.

The repository already has a C# assembler (`ASM/Program.cs`), a C simulator (`BASIC/tools/sim14500.c`), a Verilator testbench (`tb.v`) and an 8bitworkshop port.

Issues are in priority order. Spare gates named here are on U26 of the schematic, where both have grounded inputs.

| # | Issue | Evidence | Fix |
| --- | --- | --- | --- |
| 1 | CPU clock polarity is unconfirmed | Opposite phase fails in simulation | Scope X1 against X2 |
| 2 | Sheet clocks U22 and U24 from CLK2; Verilog uses /CLK2 | Netlist; CLK2 gives wrong output in simulation | Settle issue 1, then likely rewire pin 2 of both |
| 3 | D3 and R4 may not clock the counter during reset | Estimate: the HC74 output (`/Q` high during reset) against 100 R and a diode drop leaves the node at roughly 3 to 4 V, too high for a 163 clock low | Remove D3 and R4. Use spare gate U26D (pins 12, 13 → 11) as AND of U8 pin 11 (reset OR clock) and /CLK2, feeding only the counter clocks U9 to U12 pin 2, as `ctr_clk` does in `computer.v` |
| 4 | The sheet has no `S0_win` gate (v1.2 glitch-free DIA/DIB load strobes): U26 pin 2 and U5 pin 13 take /CLK2. The pin numbers in the old `computer.v` note followed the Verilog gate order, not the sheet (note corrected together with this document) | Netlist | Put `S0_win` = /CLK2 AND /CLK1 on spare gate U26C (pins 9, 10 → 8, inputs moved off ground) and use it in place of /CLK2 on U26 pin 2 and U5 pin 13 |
| 5 | No reset button or power-on reset | RST has only pull-up R1 | Add one |
| 6 | No page latch or serial receive input on the sheet | Netlist | Add `U_page`; take page bits to U21 pins 8, 22, 19 in place of R14–R16; move U20 pin 15 to RX |
| 7 | No serial connector | UART\_TX reaches only U14, U20 and the LED bar | Add a header |
| 8 | A skipped NOPO 1 or 2 still loads DIA or DIB | Follows from the models (a skipped instruction runs as NOPO with its address latched); an ad hoc test read 00 instead of 0x55 | Avoid in code; check on a real chip |
| 9 | RTN skips the next instruction on a real MC14500B | Datasheet; the Verilog and `sim14500` do not skip | Fix both models; macros and interpreter do not use RTN |
| 10 | Sheet lists 74LS parts that drive HC inputs | LS high output is not guaranteed to reach HC input level | Fit HC or HCT |
| 11 | CPU and U20 can both drive DATA during STO to 8–15 | Seen in simulation; D8 limits it to CPU high, bit low | Scope it; low risk |
| 12 | Write enable and the DOB buffer turn off together after NOPF | The buffer’s path is one gate shorter | Scope data hold; low risk |
