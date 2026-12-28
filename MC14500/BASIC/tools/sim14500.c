/*
 * sim14500.c  --  MC14500 "computer" simulator  (v1.5, Dec 2026)
 *
 * Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
 *
 * Behavioural (instruction-level) model of the 74xx-TTL computer in
 * VerilogImpl/computer/computer.v (Copyright (c) 2023 Tholin / 89Mods, MIT;
 * v1.1/v1.2 changes by V. Crabtree): one MC14500 ICU, a 32 KB ROM, the
 * bit-serial dr/mar/dob/dia/dib registers, the 8-bit scratchpad, the 3-bit RAM
 * page latch and the 2 KB 6116 RAM.  Built to develop and test MC14500 assembler
 * programs (macros.txt) without Verilator, in the same style as sim65c02.
 *
 * Build (one file, standard C99, no libraries):
 *   gcc -O2 -o sim14500 sim14500.c            Linux, macOS, MSYS2/MinGW (-> .exe)
 *   tcc -o sim14500.exe sim14500.c            Windows, Tiny C Compiler
 *
 * Usage:
 *   sim14500 <rom.txt | rom.bin> [options]
 *   sim14500 --help
 *
 * ROM FILES
 *   .bin   raw binary (the assembler's <name>.bin), loaded at --load-addr (0).
 *   other  text hex, as written by the assembler (<name>.txt) and used by the
 *          testbench's +rom=: one byte per token (normally one per line),
 *          '//' comments and '@hexaddr' lines allowed ($readmemh syntax).
 *          This is NOT Intel HEX.
 *   Execution starts at address 0 (the board's reset state).  Each ROM byte is
 *   {I/O address nibble, opcode nibble}; ROM is 15 bits (32 KB), unloaded
 *   bytes are 0 (NOPO 0).  A fetch of byte 0xF0 (NOPO 15) halts the simulator,
 *   as in the Verilator bench.
 *
 * Options:
 *   --input "line"     Queue a line of serial input (CR appended); repeatable.
 *                      Consumed in order, as if typed.  Max 4096 bytes total.
 *                      Takes precedence over stdin whenever given.
 *   --rxhex HEXBYTES   Queue raw input bytes as contiguous hex digits (like the
 *                      testbench's +rxhex=), e.g. 48490D.  Repeatable.
 *   --upper            Convert received a-z to A-Z (the interpreter needs
 *                      upper case; the 8bitworkshop port does this too).
 *   --maxcycles N      Clock limit before forced exit (default 4 000 000 000;
 *                      4 clocks per instruction, as the testbench's +maxclks).
 *                      0 = UNLIMITED: no clock cap and no input-exhaustion exit
 *                      (Ctrl-C, a halt or --idleclks are the ways out).
 *   --idleclks N       Exit cleanly after N clocks with no serial activity and
 *                      no input pending (the testbench's +idleclks).  0 = off.
 *   --hex              Print EVERY transmitted byte as "%02x " (the testbench's
 *                      +hex).  Default output keeps only bytes 1..127, which is
 *                      what the testbench prints without +hex.
 *   --raw              Write every transmitted byte to stdout unchanged.
 *   --verbose          Trace every instruction to stderr.  Very slow.
 *   --stats            Print clock/instruction counts and final state on exit.
 *   --rtnskip          Make RTN also skip the next instruction, as a real MC14500B
 *                      does (the Verilog model of the board does not: RTN just
 *                      clears mar there).  For checking that code written for the
 *                      board (assembler v1.2 starts mar loads with "rtn; nopo 0")
 *                      also runs on a real ICU.
 *   --load-addr N      Load address for a .bin ROM (default 0).
 *   --ram FILE         Preload the data RAM from text hex in LOGICAL order
 *                      (byte 0 = page 0 offset 0 ... byte 2047 = page 7 offset
 *                      255; '@addr' allowed) -- same file as the testbench's
 *                      +ram=.  Unlisted bytes are 0.
 *   --bas FILE         Preload a BASIC program (text, one numbered line per
 *                      line) into the interpreter's program store; see BASIC
 *                      PROGRAM PRELOAD below.  One file only.
 *   --ramdump FILE     At exit write the 2 KB RAM to FILE, 2048 hex bytes one
 *                      per line, logical order (the testbench's +ramdump=).
 *   -w ADDR            RAM write watchpoint (logical address 0..2047): log
 *                      every write to stderr, continue.  Repeatable.
 *   -W ADDR            Same, but halt on the first write.  Repeatable.
 *   -m ADDR LEN        Dump LEN RAM bytes from logical ADDR to stderr at exit.
 *                      Up to 4 -m options.
 *   --pctrace N        Print to stderr the first N program-counter changes as
 *                      "[sim] pc#I clk C addr A" (the testbench's +pctrace;
 *                      compare the addr column).
 *   --help             Print this help and exit.
 *   Numbers accept decimal, 0xHEX or 0octal.
 *
 * TYPICAL INVOCATION
 *   ./sim14500 hellorld.txt
 *   ./sim14500 mcbasic.txt --upper --input "PRINT 6*7"
 *   ./sim14500 mcbasic.txt --upper --input "10 A=A+1" --input "20 IF A<5 GOTO 10" \
 *              --input "RUN" --input "PRINT A"
 *   ./sim14500 mcbasic.txt --upper < script.txt          (live stdin, LF -> CR)
 *   ./sim14500 test.txt --hex --idleclks 400000 --maxcycles 30000000
 *   ./sim14500 mcbasic.txt --bas showcase.bas --input RUN --input 12
 *
 * BASIC PROGRAM PRELOAD (--bas)
 *   For mcbasic.asm.  The file is parsed into the interpreter's program store
 *   format -- pages 1-7 of RAM ($0100-$07FF, 1792 bytes), each line stored as
 *   <number lo> <number hi> <L> <text> <CR> (L = text length + 2, the distance
 *   from the L byte to the next line's header; a line costs its text + 4 bytes),
 *   with the program-end pointer PE written
 *   to RAM[10]/RAM[11] -- the same image interp_test.py builds for the
 *   testbench's +ram=.  Unlike +ram= it works with the normal ROM: mcbasic.asm
 *   sets PE = $0100 at cold start (the "demo build", interp/mk_demo.py, exists
 *   to avoid that), so the program is applied when the ROM first polls the
 *   serial input (I/O 10), i.e. after cold start and banner, at the first "> "
 *   prompt.  A program that never polls serial input never gets it (warning at
 *   exit).  The demo build works too.
 *   File rules (errors name the line): blank lines ignored; every other line
 *   starts with a number 0..32767, strictly ascending; spaces after the number
 *   and trailing blanks are dropped (as the line editor does); the rest is
 *   stored as is, printable ASCII only (no tabs); a bare number is an error.
 *   Lines longer than the 40-character input buffer are accepted (that is the
 *   point of preloading) but a lower-case letter outside "quotes" only warns:
 *   the interpreter needs upper case.  Windows line ends are accepted.
 *
 * SERIAL I/O -- TRAPPED, NOT TIMED  (like sim65c02's GETCH/PUTCH ports)
 *   The simulator never models baud-rate timing or the UART's idle line.
 *   TX: the program clocks bytes out on I/O 14 (UART_clk, scratchpad bit 6)
 *       with the data bit on I/O 15 (UART_tx, bit 7).  Each rising edge of I/O
 *       14 is trapped: 10 edges = start bit, 8 data bits LSB first, stop bit
 *       (what the testbench's TX capture does).  No delay loops are timed, so
 *       the udel/udeli NOP counts in the program are irrelevant here.
 *   RX: reads of I/O 10 (UART_rx) are trapped.  With no byte pending a read
 *       returns 1 (idle line).  When a byte is pending, the next read returns 0
 *       (the start bit the program polls for) and the 8 reads after it return
 *       the data bits, LSB first -- one read per bit, independent of how many
 *       NOPs (rxdelh/rxdel) the program spends between them.  Only instructions
 *       that use the bit (LD..XNOR, IEN, OEN) and are not skipped count as
 *       reads.  A program that reads I/O 10 for any other purpose mid-byte
 *       would desynchronise this; the interpreter and rx_test do not.
 *   Input: --input/--rxhex queues first; otherwise live stdin (blocking, LF ->
 *   CR, CR before LF dropped).  After 50 000 consecutive empty RX polls the
 *   simulator concludes input is exhausted and exits (not with --maxcycles 0).
 *
 * MODEL NOTES (what the netlist does that a datasheet would not say)
 *   - All of dr (16), mar (8), dob (8), dia/dib (8) are literal shift registers
 *     (bits arrive LSB of the value first; mar/dob hold the first bit in their
 *     top stage, so RAM is bit-reversed in the 6116 -- hidden here: logical
 *     order everywhere in files, -w, -m).
 *   - Only SKZ skips; RTN clears mar (it does not skip).
 *   - A skipped instruction still latches its I/O address nibble: it still
 *     shifts dia/dib when the address is 3/4 and still fires the dia/dib
 *     parallel load (as a NOPO) when the address is 1/2.
 *   - Reads of unused addresses (0,1,2,5,6,7) return 1 (bus pull-up); IEN and
 *     OEN are 0 at power-up until a program sets them (`setup`).
 *   - 4 clocks per instruction, no delay slot after JMP.
 *
 * PORTABILITY (Linux and Windows)
 *   - stdout is switched to binary mode on Windows, so the program's CR LF line
 *     ends reach files and pipes unchanged (text mode would write CR CR LF).
 *     --ramdump and file reads are binary too: dumps use LF line ends everywhere.
 *   - No printf length modifiers the Windows C runtimes lack (%zu, %llu): 64-bit
 *     counts are formatted by hand.
 *   - Ctrl-C: Linux/macOS interrupt a blocked stdin read at once.  On Windows the
 *     C runtime resets the handler after the first Ctrl-C, so a second Ctrl-C
 *     ends the process immediately; use it if a blocked console read does not
 *     return on the first (the stats/dump output is then skipped).
 *   - Piped or redirected stdin may use LF or CR LF line ends on both systems.
 *
 * VERSION HISTORY (Newest First)
 *
 * v1.5 -- FIXED: the command-line number parser (--maxcycles, --idleclks, -w, -m ...) no
 *        longer calls strtoull, which the msvcrt that Tiny C Compiler links on Windows does
 *        not have ("tcc: error: undefined symbol 'strtoull'"); it is a small 64-bit parser
 *        with the same syntax (decimal, 0x hex, 0 octal), rejects bad or too large numbers,
 *        and does not depend on the size of long. Old version in archive/sim14500_v1.4.c.
 *
 * v1.4 -- FIXED: --bas wrote lines as <lo> <hi> <text> <CR>, without the length
 *        byte L that mcbasic.asm has stored since v1.4 (<lo> <hi> <L> <text> <CR>,
 *        L = text length + 2): the interpreter read the first character of every
 *        line as L, so LIST showed "RINT" for "PRINT" and RUN ran off the rails.
 *        Lines now carry L and are charged text + 4 bytes against the 1792-byte
 *        store; a line over 253 characters is an error (L is one byte).  Checked
 *        against typing the same lines (regress test sim_bas).
 *        Old version in archive/sim14500_v1.3.c.
 *
 * v1.3 -- ADDED: --rtnskip (RTN also skips the next instruction, as on a real
 *        MC14500B), used to check the assembler's "rtn; nopo 0" mar loads.
 *        Default behaviour unchanged.  Old version in archive/sim14500_v1.2.c.
 *
 * v1.2 -- PORTABILITY: builds with strict -std=c99 and TCC; Windows stdout and
 *   --ramdump are binary (no CR CR LF / CRLF dumps); removed %zu/%llu; .bin
 *   extension test is case-insensitive.
 *
 * v1.1 -- ADDED: --bas FILE preloads a BASIC program into the interpreter's
 *   program store (applied at the first serial poll so the stock ROM works).
 *
 * v1.0 -- Initial version.
 *   - Instruction-level model of computer.v v1.2; trapped serial I/O; options
 *     modelled on sim65c02 and on the Verilator testbench (tb.v v1.4) so the two
 *     can be diffed.
 */

#if !defined(_WIN32) && !defined(_POSIX_C_SOURCE)
#define _POSIX_C_SOURCE 200809L         /* sigaction() under strict -std=c99/c11 */
#endif

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <ctype.h>
#include <signal.h>
#ifdef _WIN32
#include <io.h>
#include <fcntl.h>
#endif

#define ROM_SIZE        32768
#define RAM_SIZE        2048
#define IN_MAX          4096
#define IDLE_POLLS      50000
#define CLKS_PER_INSTR  4
#define DEFAULT_MAXCLK  4000000000ULL
#define MAX_WATCH       16
#define MAX_DUMPS       4
#define BAS_BASE        0x0100          /* program store: pages 1-7 */
#define BAS_MAX         1792
#define PE_LO           10              /* RAM[10..11] = program end (mcbasic.asm) */

/* ---- machine state -------------------------------------------------------- */
static uint8_t  rom[ROM_SIZE];
static uint8_t  ram[RAM_SIZE];      /* logical order: index = page<<8 | offset */
static uint8_t  rev8[256];

static uint16_t pc, dr;             /* dr: bit 0 = newest bit shifted in        */
static uint8_t  rr, ien, oen, skip;
static uint8_t  mar, dob;           /* physical shift registers (bit 0 newest)  */
static uint8_t  dia, dib;           /* 74HC165s: bit 7 is the serial output     */
static uint8_t  sp;                 /* scratchpad, I/O 8..15 = bit 0..7         */
static uint8_t  psp;                /* page latch, I/O 0..7; page = bits 7:5    */
static uint64_t clks, instrs;

/* ---- options / run control ------------------------------------------------ */
static uint64_t maxclks = DEFAULT_MAXCLK, idleclks = 0;
static int opt_hex, opt_raw, opt_verbose, opt_stats, opt_upper, opt_rtnskip;
static uint32_t load_addr;
static long pctrace_n, pc_changes;
static const char *ramfile, *ramdumpfile, *basfile;
static uint8_t bas_img[BAS_MAX]; static int bas_len, bas_lines, bas_pending;
static uint16_t watch_addr[MAX_WATCH]; static int watch_halt[MAX_WATCH], n_watch;
static int dump_addr[MAX_DUMPS], dump_len[MAX_DUMPS], n_dump;

enum { RUN = 0, STOP_HALT, STOP_MAXCLK, STOP_IDLE, STOP_INPUT, STOP_WATCH, STOP_SIGINT };
static int stop = RUN;
static volatile sig_atomic_t g_sigint;

/* ---- serial --------------------------------------------------------------- */
static uint8_t  inq[IN_MAX]; static int in_head, in_tail, in_given;
static int      rx_state, rx_bitn, rx_idle;     /* 0 idle line, 1 sending data  */
static uint8_t  rx_byte;
static long     rx_count, tx_count;
static int      tx_recv, tx_ctr; static uint8_t tx_buf;
static uint64_t last_act;

/* ---- small helpers -------------------------------------------------------- */
static const char *OPN[16] = { "nopo","ld","ldc","and","andc","or","orc","xnor",
                               "sto","stoc","ien","oen","jmp","rtn","skz","nopf" };

static void die(const char *m, const char *a) { fprintf(stderr, "sim14500: %s%s%s\n", m, a ? ": " : "", a ? a : ""); exit(2); }

/* Decimal text of a 64-bit value.  Avoids %llu/%I64u, which not every Windows C
 * runtime accepts.  Four rotating buffers: one printf may use several. */
static const char *u64s(uint64_t v) {
    static char buf[4][24];
    static int k;
    char *p = buf[k = (k + 1) & 3] + 23;
    *p = 0;
    do { *--p = (char)('0' + (int)(v % 10)); v /= 10; } while (v);
    return p;
}

static int page_of(void) { return (psp >> 5) & 7; }
static int ram_index(void) { return (page_of() << 8) | rev8[mar]; }

static void on_sigint(int s) { (void)s; g_sigint = 1; }

/* ---- input queue ---------------------------------------------------------- */
static void inq_put(int c) {
    if (in_tail >= IN_MAX) die("--input/--rxhex: more than 4096 bytes queued", NULL);
    inq[in_tail++] = (uint8_t)c;
}

static int stdin_char(void) {
    int c = fgetc(stdin);
    if (c == EOF) { clearerr(stdin); return -1; }
    if (c == '\r') {
        int n = fgetc(stdin);
        if (n == '\n') return '\r';
        if (n != EOF) ungetc(n, stdin);
        return '\r';
    }
    if (c == '\n') return '\r';
    return c;
}

static int rx_next(void) {
    int c;
    if (in_head < in_tail) c = inq[in_head++];
    else if (!in_given)    { c = stdin_char(); if (c < 0) return -1; }
    else                   return -1;
    if (opt_upper && c >= 'a' && c <= 'z') c -= 32;
    return c;
}

static int rx_pending(void) { return rx_state != 0 || in_head < in_tail; }

/* --bas: copy the parsed program into the program store and set PE. */
static void apply_bas(void) {
    int end = BAS_BASE + bas_len;
    memcpy(ram + BAS_BASE, bas_img, (size_t)bas_len);
    ram[PE_LO] = (uint8_t)(end & 255); ram[PE_LO + 1] = (uint8_t)(end >> 8);
    bas_pending = 0;
    if (opt_stats || opt_verbose)
        fprintf(stderr, "[sim] --bas: %d lines, %d bytes loaded at clock %s (PE=$%04X)\n",
                bas_lines, bas_len, u64s(clks), end);
}

/* One read of I/O 10 that is used by an instruction (see header). */
static int rx_read(void) {
    if (rx_state == 0) {
        int c;
        if (bas_pending) apply_bas();
        c = rx_next();
        if (c < 0) {
            if (++rx_idle > IDLE_POLLS && maxclks) stop = STOP_INPUT;
            return 1;
        }
        rx_idle = 0; rx_byte = (uint8_t)c; rx_bitn = 0; rx_state = 1;
        rx_count++; last_act = clks;
        return 0;                                   /* start bit */
    }
    {
        int b = (rx_byte >> rx_bitn) & 1;
        if (++rx_bitn == 8) rx_state = 0;
        last_act = clks;
        return b;
    }
}

/* ---- transmit ------------------------------------------------------------- */
static void tx_out(uint8_t c) {
    tx_count++;
    if (opt_hex) { printf("%02x ", c); }
    else if (opt_raw) { putchar(c); }
    else if (c != 0 && !(c & 0x80)) { putchar(c); }
    fflush(stdout);
}

/* Rising edge of UART_clk (I/O 14); UART_tx (I/O 15) is sampled. */
static void tx_edge(int tx) {
    last_act = clks;
    if (!tx_recv) {
        tx_recv = 1; tx_ctr = 0; tx_buf = 0;
        if (tx) fprintf(stderr, "Invalid start bit on UART.\n");
    } else if (tx_ctr == 8) {
        tx_recv = 0;
        tx_out(tx_buf);
    } else {
        tx_buf = (uint8_t)((tx_buf >> 1) | (tx << 7));
        tx_ctr++;
    }
}

/* ---- I/O space ------------------------------------------------------------ */
static int bus_read(int addr) {
    switch (addr) {
    case 3:  return dia >> 7;
    case 4:  return dib >> 7;
    case 10: return rx_read();
    default: return addr >= 8 ? (sp >> (addr & 7)) & 1 : 1;   /* pull-up */
    }
}

static void bus_write(int addr, int v) {
    if (addr < 8) {
        psp = (uint8_t)((psp & ~(1 << addr)) | (v << addr));
        if (addr == 0)      dr  = (uint16_t)((dr << 1) | v);
        else if (addr == 1) mar = (uint8_t)((mar << 1) | v);
        else if (addr == 2) dob = (uint8_t)((dob << 1) | v);
    } else {
        uint8_t old = sp;
        sp = (uint8_t)((sp & ~(1 << (addr & 7))) | (v << (addr & 7)));
        if ((old ^ sp) & 0x40) {                    /* UART_clk changed */
            last_act = clks;
            if (sp & 0x40) tx_edge((sp >> 7) & 1);
        }
    }
}

static void ram_write(void) {
    int i = ram_index();
    uint8_t v = rev8[dob];
    int k;
    for (k = 0; k < n_watch; k++) {
        if (watch_addr[k] != i) continue;
        fprintf(stderr, "WATCH: RAM[$%04X] <= $%02X (was $%02X) at PC=$%04X\n", i, v, ram[i], pc & 0x7FFF);
        if (watch_halt[k]) stop = STOP_WATCH;
    }
    ram[i] = v;
}

/* ---- one instruction ------------------------------------------------------ */
static void step(void) {
    uint8_t  b    = rom[pc & 0x7FFF];
    int      addr = b >> 4;
    int      op   = skip ? 0 : (b & 15);            /* skipped => NOPO          */
    int      d    = 1, data, uses = (op >= 1 && op <= 7) || op == 10 || op == 11;
    int      next_skip = 0;
    uint16_t next_pc = (uint16_t)(pc + 1);

    if (b == 0xF0) { stop = STOP_HALT; return; }    /* bench: NOPO 15 = finish  */

    if (pctrace_n && pc_changes < pctrace_n)
        fprintf(stderr, "[sim] pc#%ld clk %s addr %u\n", pc_changes++,
                u64s(clks), (unsigned)(pc & 0x7FFF));

    if (opt_verbose)
        fprintf(stderr, "%04X: %02X %-4s %-2d%s rr=%d ien=%d oen=%d mar=%02X dob=%02X dia=%02X dib=%02X pg=%d\n",
                pc & 0x7FFF, b, OPN[b & 15], addr, skip ? " (skipped)" : "",
                rr, ien, oen, mar, dob, dia, dib, page_of());

    if (uses) d = bus_read(addr);
    data = d & ien;

    switch (op) {
    case 0:  if (addr == 1) dia = rev8[ram[ram_index()]];   /* NOPO 1: load dia */
             else if (addr == 2) dib = rev8[ram[ram_index()]]; /* NOPO 2: dib   */
             break;
    case 1:  rr = (uint8_t)data; break;
    case 2:  rr = (uint8_t)!data; break;
    case 3:  rr &= data; break;
    case 4:  rr &= !data; break;
    case 5:  rr |= data; break;
    case 6:  rr |= !data; break;
    case 7:  rr = (uint8_t)!(rr ^ data); break;
    case 8:  if (oen) bus_write(addr, rr); break;
    case 9:  if (oen) bus_write(addr, !rr); break;
    case 10: ien = (uint8_t)d; break;               /* raw DATA, not gated      */
    case 11: oen = (uint8_t)d; break;
    case 12: next_pc = dr; break;
    case 13: mar = 0; next_skip = opt_rtnskip; break;   /* RTN clears mar; skips only with --rtnskip */
    case 14: next_skip = (rr == 0); break;
    case 15: ram_write(); break;
    }

    /* dia/dib shift once for ANY instruction slot whose address is 3/4 (the
     * address nibble is not gated by skip). */
    if (addr == 3) dia = (uint8_t)(dia << 1);
    else if (addr == 4) dib = (uint8_t)(dib << 1);

    skip = (uint8_t)next_skip;
    pc = next_pc;
    clks += CLKS_PER_INSTR; instrs++;
}

/* ---- file loading --------------------------------------------------------- */
static int hexval(int c) { return isdigit(c) ? c - '0' : (tolower(c) - 'a' + 10); }

/* $readmemh-style text: returns highest address written + 1; dies on error. */
static size_t load_text(const char *fn, uint8_t *buf, size_t size) {
    FILE *f = fopen(fn, "rb");
    size_t a = 0, top = 0;
    int c;
    if (!f) die("cannot open", fn);
    while ((c = fgetc(f)) != EOF) {
        if (isspace(c)) continue;
        if (c == '/') {
            int n = fgetc(f);
            if (n == '/') { while ((c = fgetc(f)) != EOF && c != '\n') { /* skip to end of line */ } continue; }
            if (n == '*') { int p = 0; while ((c = fgetc(f)) != EOF && !(p == '*' && c == '/')) p = c; continue; }
            die("bad comment in", fn);
        }
        if (c == '@') {
            a = 0; while (isxdigit(c = fgetc(f))) a = a * 16 + hexval(c);
            if (c != EOF) ungetc(c, f);
            continue;
        }
        if (isxdigit(c)) {
            int v = hexval(c);
            c = fgetc(f);
            if (isxdigit(c)) { v = v * 16 + hexval(c); c = fgetc(f); }
            if (c != EOF && !isspace(c)) die("not a one-byte-per-token hex file", fn);
            if (a >= size) die("data beyond the end of memory in", fn);
            buf[a++] = (uint8_t)v;
            if (a > top) top = a;
            continue;
        }
        die("unexpected character in", fn);
    }
    fclose(f);
    return top;
}

static int is_bin(const char *fn) {           /* ".bin" in any case (Windows) */
    size_t n = strlen(fn), k;
    if (n <= 4) return 0;
    for (k = 0; k < 4; k++) if (tolower((unsigned char)fn[n - 4 + k]) != ".bin"[k]) return 0;
    return 1;
}

static size_t load_rom(const char *fn) {
    if (is_bin(fn)) {
        FILE *f = fopen(fn, "rb");
        size_t got;
        if (!f) die("cannot open", fn);
        if (load_addr >= ROM_SIZE) die("--load-addr beyond ROM", NULL);
        got = fread(rom + load_addr, 1, ROM_SIZE - load_addr, f);
        if (fgetc(f) != EOF) die("ROM larger than 32 KB:", fn);
        fclose(f);
        return got + load_addr;
    }
    return load_text(fn, rom, ROM_SIZE);
}

static void bas_err(const char *fn, int ln, const char *m) {
    fprintf(stderr, "sim14500: %s line %d: %s\n", fn, ln, m);
    exit(2);
}

/* Parse a BASIC text file into bas_img (see BASIC PROGRAM PRELOAD). */
static void load_bas(const char *fn) {
    FILE *f = fopen(fn, "rb");
    char line[512];
    int ln = 0, last = -1;
    if (!f) die("cannot open", fn);
    while (fgets(line, sizeof line, f)) {
        char *p = line, *e;
        long num = 0; size_t n, k; int q = 0, warned = 0;
        ln++;
        if (!strchr(line, '\n') && !feof(f)) bas_err(fn, ln, "line too long");
        e = line + strlen(line);
        while (e > line && (e[-1] == '\n' || e[-1] == '\r' || e[-1] == ' ' || e[-1] == '\t')) *--e = 0;
        while (*p == ' ' || *p == '\t') p++;
        if (!*p) continue;
        if (ln == 1 && (unsigned char)p[0] == 0xEF) bas_err(fn, ln, "UTF-8 byte-order mark: save as plain ASCII");
        if (!isdigit((unsigned char)*p)) bas_err(fn, ln, "does not start with a line number");
        while (isdigit((unsigned char)*p)) {
            num = num * 10 + (*p++ - '0');
            if (num > 32767) bas_err(fn, ln, "line number above 32767");
        }
        while (*p == ' ' || *p == '\t') p++;
        if (!*p) bas_err(fn, ln, "empty line (a bare number deletes the line)");
        if (num <= last) bas_err(fn, ln, "line number not greater than the previous line's");
        n = strlen(p);
        if (n + 2 > 255) bas_err(fn, ln, "line text longer than 253 characters (the length byte L is one byte)");
        if (bas_len + 4 + (int)n > BAS_MAX) bas_err(fn, ln, "program store full (1792 bytes, $0100-$07FF)");
        bas_img[bas_len++] = (uint8_t)(num & 255);
        bas_img[bas_len++] = (uint8_t)(num >> 8);
        bas_img[bas_len++] = (uint8_t)(n + 2);
        for (k = 0; k < n; k++) {
            unsigned char c = (unsigned char)p[k];
            if (c < 0x20 || c > 0x7E) bas_err(fn, ln, "character outside printable ASCII (tab?)");
            if (c == '"') q = !q;
            else if (!q && c >= 'a' && c <= 'z' && !warned) {
                fprintf(stderr, "sim14500: warning: %s line %d: lower-case letter outside quotes (the interpreter needs upper case)\n", fn, ln);
                warned = 1;
            }
            bas_img[bas_len++] = c;
        }
        bas_img[bas_len++] = 13;
        last = (int)num; bas_lines++;
    }
    fclose(f);
    if (!bas_lines) die("no program lines in", fn);
    bas_pending = 1;
}

static void dump_ram(const char *fn) {
    FILE *f = fopen(fn, "wb");              /* binary: LF line ends on every OS */
    int i;
    if (!f) die("cannot write", fn);
    for (i = 0; i < RAM_SIZE; i++) fprintf(f, "%02x\n", ram[i]);
    fclose(f);
}

/* ---- command line --------------------------------------------------------- */
static void usage(FILE *o) {
    fputs(
    "Usage: sim14500 <rom.txt | rom.bin> [options]\n"
    "  --input \"line\"     queue a line of serial input (CR appended); repeatable\n"
    "  --rxhex HEX        queue raw input bytes given as hex digits; repeatable\n"
    "  --upper            convert received a-z to A-Z\n"
    "  --maxcycles N      clock limit (default 4000000000; 4 clocks/instruction);\n"
    "                     0 = unlimited (no cap, no input-exhaustion exit)\n"
    "  --idleclks N       exit after N clocks with no serial activity (0 = off)\n"
    "  --hex              print every transmitted byte as \"%02x \"\n"
    "  --raw              print every transmitted byte unchanged\n"
    "  --verbose          trace every instruction to stderr (very slow)\n"
    "  --stats            print counts and final state on exit\n"
    "  --rtnskip          RTN also skips the next instruction (real MC14500B)\n"
    "  --load-addr N      load address of a .bin ROM (default 0)\n"
    "  --ram FILE         preload data RAM (logical order text hex, like tb +ram=)\n"
    "  --bas FILE         preload a BASIC program into the interpreter's store\n"
    "  --ramdump FILE     write the 2 KB RAM to FILE at exit (like tb +ramdump=)\n"
    "  -w ADDR / -W ADDR  RAM write watchpoint: log / log and halt (repeatable)\n"
    "  -m ADDR LEN        dump LEN RAM bytes at exit (up to 4)\n"
    "  --pctrace N        print the first N PC changes to stderr (like tb +pctrace=)\n"
    "  --help             this text\n"
    "Serial I/O is trapped at I/O 14/15 (TX) and I/O 10 (RX); see the file header.\n"
    "ROM text format: one hex byte per line (the assembler's .txt); not Intel HEX.\n", o);
}

/*
 * num -- parse a command-line number: decimal, 0x hex or 0 octal, up to 64 bits (what strtoull
 *   did; written out because Windows TCC has no strtoull).
 *   In: text.  Out: the value; stops the program with "bad number" for an empty string, a bad
 *   digit or a value above 2^64-1.  Clobbers: nothing.
 */
static unsigned long long num(const char *s) {
    unsigned long long v = 0;
    unsigned base = 10;
    const char *p = s;
    if (p[0] == '0' && (p[1] == 'x' || p[1] == 'X')) { base = 16; p += 2; }
    else if (p[0] == '0' && p[1]) { base = 8; p++; }
    if (*p == 0) die("bad number", s);
    for (; *p; p++) {
        unsigned d;
        if (*p >= '0' && *p <= '9') d = (unsigned)(*p - '0');
        else if (*p >= 'a' && *p <= 'f') d = (unsigned)(*p - 'a') + 10u;
        else if (*p >= 'A' && *p <= 'F') d = (unsigned)(*p - 'A') + 10u;
        else d = 99u;
        if (d >= base) die("bad number", s);
        if (v > (~0ULL - d) / base) die("number too large", s);
        v = v * base + d;
    }
    return v;
}

static const char *need(int argc, char **argv, int *i) {
    if (*i + 1 >= argc) die("missing value after", argv[*i]);
    return argv[++*i];
}

int main(int argc, char **argv) {
    const char *romfn = NULL;
    size_t rom_top;
    int i, k;
    const char *why[] = { "", "halt (NOPO 15)", "clock limit reached", "idle (no serial activity)",
                          "input exhausted", "watchpoint", "interrupted (Ctrl-C)" };

    for (i = 0; i < 256; i++) {
        int r = 0, j;
        for (j = 0; j < 8; j++) if (i & (1 << j)) r |= 0x80 >> j;
        rev8[i] = (uint8_t)r;
    }

    for (i = 1; i < argc; i++) {
        const char *a = argv[i], *v;
        if (!strcmp(a, "--help") || !strcmp(a, "-h")) { usage(stdout); return 0; }
        else if (!strcmp(a, "--input")) {
            v = need(argc, argv, &i); in_given = 1;
            while (*v) inq_put((unsigned char)*v++);
            inq_put('\r');
        }
        else if (!strcmp(a, "--rxhex")) {
            v = need(argc, argv, &i); in_given = 1;
            for (k = 0; v[k] && v[k + 1]; k += 2) {
                if (!isxdigit((unsigned char)v[k]) || !isxdigit((unsigned char)v[k + 1])) die("bad --rxhex", v);
                inq_put(hexval(v[k]) * 16 + hexval(v[k + 1]));
            }
        }
        else if (!strcmp(a, "--upper"))     opt_upper = 1;
        else if (!strcmp(a, "--maxcycles")) maxclks = num(need(argc, argv, &i));
        else if (!strcmp(a, "--idleclks"))  idleclks = num(need(argc, argv, &i));
        else if (!strcmp(a, "--hex"))       opt_hex = 1;
        else if (!strcmp(a, "--raw"))       opt_raw = 1;
        else if (!strcmp(a, "--verbose"))   opt_verbose = 1;
        else if (!strcmp(a, "--stats"))     opt_stats = 1;
        else if (!strcmp(a, "--rtnskip"))   opt_rtnskip = 1;
        else if (!strcmp(a, "--load-addr")) load_addr = (uint32_t)num(need(argc, argv, &i));
        else if (!strcmp(a, "--ram"))       ramfile = need(argc, argv, &i);
        else if (!strcmp(a, "--ramdump"))   ramdumpfile = need(argc, argv, &i);
        else if (!strcmp(a, "--bas")) {
            if (basfile) die("more than one --bas file given", NULL);
            basfile = need(argc, argv, &i);
        }
        else if (!strcmp(a, "--pctrace"))   pctrace_n = (long)num(need(argc, argv, &i));
        else if (!strcmp(a, "-w") || !strcmp(a, "-W")) {
            unsigned long long ad = num(need(argc, argv, &i));
            if (n_watch >= MAX_WATCH) die("too many watchpoints", NULL);
            if (ad >= RAM_SIZE) die("watch address beyond 2 KB RAM", argv[i]);
            watch_addr[n_watch] = (uint16_t)ad; watch_halt[n_watch++] = (a[1] == 'W');
        }
        else if (!strcmp(a, "-m")) {
            unsigned long long ad = num(need(argc, argv, &i)), ln = num(need(argc, argv, &i));
            if (n_dump >= MAX_DUMPS) die("too many -m options", NULL);
            if (ad >= RAM_SIZE) die("-m address beyond 2 KB RAM", NULL);
            dump_addr[n_dump] = (int)ad; dump_len[n_dump++] = (int)(ln > RAM_SIZE - ad ? RAM_SIZE - ad : ln);
        }
        else if (a[0] == '-' && a[1]) die("unknown option", a);
        else if (!romfn) romfn = a;
        else die("more than one ROM file given", a);
    }
    if (!romfn) { usage(stderr); return 2; }

    rom_top = load_rom(romfn);
    if (ramfile) load_text(ramfile, ram, RAM_SIZE);
    if (basfile) load_bas(basfile);

#ifdef _WIN32
    _setmode(_fileno(stdout), _O_BINARY);   /* else the program's CR LF becomes CR CR LF */
    signal(SIGINT, on_sigint);              /* CRT resets it after firing: 2nd Ctrl-C kills */
#else
    { struct sigaction sa; memset(&sa, 0, sizeof sa); sa.sa_handler = on_sigint; sigemptyset(&sa.sa_mask);
      sigaction(SIGINT, &sa, NULL); }                /* no SA_RESTART: interrupts a blocked stdin read */
#endif

    while (stop == RUN) {
        if (g_sigint)                     { stop = STOP_SIGINT; break; }
        if (maxclks && clks >= maxclks)   { stop = STOP_MAXCLK; break; }
        if (idleclks && clks - last_act >= idleclks && !rx_pending()) { stop = STOP_IDLE; break; }
        step();
    }

    fflush(stdout);
    if (stop != STOP_HALT || opt_stats) fprintf(stderr, "\n[sim] stopped: %s at PC=$%04X after %s clocks (%s instructions)\n",
                                                why[stop], pc & 0x7FFF, u64s(clks), u64s(instrs));
    if (opt_stats) {
        fprintf(stderr, "[sim] ROM %lu bytes loaded; TX bytes %ld, RX bytes %ld\n", (unsigned long)rom_top, tx_count, rx_count);
        fprintf(stderr, "[sim] rr=%d ien=%d oen=%d skip=%d page=%d mar=$%02X dob=$%02X dia=$%02X dib=$%02X dr=$%04X sp=$%02X\n",
                rr, ien, oen, skip, page_of(), mar, dob, dia, dib, dr, sp);
    }
    if (bas_pending)
        fprintf(stderr, "[sim] warning: --bas program was never loaded: the ROM never polled serial input (I/O 10)\n");
    for (k = 0; k < n_dump; k++) {
        int j;
        for (j = 0; j < dump_len[k]; j++) {
            if (j % 16 == 0) fprintf(stderr, "%sRAM[$%04X]:", j ? "\n" : "", dump_addr[k] + j);
            fprintf(stderr, " %02X", ram[dump_addr[k] + j]);
        }
        fprintf(stderr, "\n");
    }
    if (ramdumpfile) dump_ram(ramdumpfile);
    return 0;
}
