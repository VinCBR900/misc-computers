/*
 * asm14500.c -- v1.2 (Dec 2026)
 *
 * MC14500 assembler: a single-file C port of Program.cs v1.2 (the C# assembler
 * TholinStuff.MC14500ASM), for compiling with gcc, clang or TCC on Windows/Linux.
 *
 * Copyright (c) 2023 Tholin (89Mods), licensed under the MIT License, see LICENSE
 * Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
 *
 * Build:
 *   gcc -O2 -o asm14500 asm14500.c
 *   tcc -o asm14500.exe asm14500.c
 *
 * Usage (run from the folder that holds macros.txt, normally MC14500/ASM):
 *   asm14500 [options] interp/mcbasic.asm        assemble
 *   asm14500 -help
 *
 * Options (before or after the source file name):
 *   -verbose   the listing expands every macro into its native instructions and
 *              lists what the optimiser removed; the console lists every register
 *              optimiser site
 *   -noopt     switch all assembler optimisations off (default: callhi, regs and dr on)
 *   -nocallhi  no callhi (see below);  -noregs  no register optimiser (see below)
 *   -nortn     the register optimiser does not use rtn + nopo 0 to clear mar
 *   -nodr      no partial dr loads (see below; part of the register optimiser)
 *   -nolint    no warnings for "sti"/"ldi dob" that assume RR=1 without setting it
 *   -help      print this summary (also -h, --help); a leading "--" is accepted on
 *              every option
 *
 * Input: one source file. A line that starts with a blank is an instruction (native,
 * macro from macros.txt, or the rset directive); any other line is a label ("name:")
 * or a symbol ("name equ value"); ';' starts a comment; "end" stops the assembly.
 * Macros are read from macros.txt in the current directory. The directives and the
 * macro set are documented in MC14500/ASM/instructions.md.
 *
 * Output, next to the source (the source name up to its last '.'): <name>.bin (raw ROM
 * image), <name>.txt (one hex byte per line, $readmemh format, followed by a line with
 * one blank) and <name>.lst (listing: header, symbol table, then every source statement
 * with its address and size, native instructions as address / byte / mnemonic rows;
 * -verbose adds the expansion of every macro; after that the Symbols section).
 * An assembly error prints a message, writes no files and still exits with status 0
 * (as the C# program did); a bad command line exits with status 1, and so does an
 * unreadable source or macros.txt, a malformed macros.txt and the few situations in
 * which the C# program crashed (those print "Unhandled Exception" on stderr).
 *
 * callhi optimisation (on by default): a plain "call X" stores the 15-bit return
 * address in RAM[255] (high byte) and RAM[254] (low byte) before jumping. When an
 * earlier call in the same straight line of code (no label in between, no instruction
 * that touches RAM[255], every callee in between a routine that makes no calls itself)
 * left the same high byte in RAM[255], the high-byte store is redundant and the call is
 * assembled as "calllo X" (macros.txt: the low-byte store only), 17 bytes shorter (34 against 51).
 * Which sites qualify depends on the final addresses (same 256-byte page), so the
 * assembler repeats layout and analysis until the choice is stable; if it cannot settle
 * it assembles every call in full. Every optimised site is reported on the console and
 * in the listing. A hand-written "calllo X" is accepted as is (a warning is printed when
 * the analysis cannot prove the high byte).
 * The same is done for the private return slots: "calls X,H,L" stores the high byte of the
 * return address in the cell RAM[H], then the low byte in RAM[L]. When an earlier calls with
 * the same H in the same straight line left the same high byte in RAM[H], and nothing in
 * between can have rewritten the cell, it is assembled as "callslo X,H,L" (no high-byte
 * store, 17 bytes shorter before the register optimiser). A call form can rewrite a cell
 * only through the routine it enters: the analysis follows every path from that routine
 * (through jumps and nested calls, calls and callb included) and collects the slots of the
 * calls it meets, so a routine that recurses into its own slot (or calls another routine
 * that does) clears the knowledge of that slot. A statement that names the cell number
 * (other than calls, callslo and return) clears it as well; a computed jump or an unknown
 * label counts as "may write every slot". This assumes, as for RAM[255], that no code
 * writes a slot cell by another way (a RAM-clearing loop, a pointer in mar). -nocallhi
 * switches both forms off; a hand-written "callslo" is accepted as is with a warning
 * when the high byte cannot be proven.
 *
 * regs optimisation (on by default): a forward sweep over the native instructions
 * after macro expansion tracks RR and MAR where they are known constants. It removes
 * "ld 0"/"ldc 0" when RR already has that value, shortens an 8-shift "ldi mar,X" to the
 * shifts that change MAR (MAR is a shift register: after k shifts only the k new bits
 * differ from (old >> k)), and starts a load with "rtn" + "nopo 0" (RTN clears MAR in the
 * hardware; the NOPO is the skipped slot of a real MC14500B) when that is shorter.
 * State is forgotten at labels, after jmp (so after every call return), inside rset
 * blocks, and the instruction after skz is never changed. Decisions depend only on
 * constants, not on addresses. The savings are reported on the console (per site with
 * -verbose) and in the listing. Timing caveat: a program that counts instructions for
 * delays must be assembled with -noregs.
 *
 * dr optimisation (on by default, part of the register optimiser): the jump register DR is
 * a 16-bit shift register (the newest bit enters at bit 0; bits 14..0 form the jump
 * address), so "ldi dr,X" (15 shifts) can start from what DR already holds: after k shifts
 * DR is (old << k) | (the last k bits of X), which equals X when the low 15-k bits of the
 * old value are the high 15-k bits of X. The sweep tracks DR as a constant and emits only
 * the last k shifts (k = 0 when DR already holds X). DR is known: after "ldi dr,X" until
 * another store to I/O address 0; after reset (0); and at the first instruction after an
 * unconditional jmp (so also after a call returns and at a routine entry that follows a
 * return or jmp), because a taken jmp loads the program counter from DR: DR then equals the
 * address of that instruction. A statement that follows a conditional jump keeps the
 * value (the jump was not taken). It is forgotten at labels that can be reached by
 * falling in, in rset blocks and by any store to I/O address 0 it cannot follow. Unlike
 * the mar loads the decisions depend on addresses, so the layout iteration damps them
 * (after 8 rounds a site whose length keeps changing is assembled in full). Every site is
 * reported on the console and in the listing. The assumption "the instruction after a
 * call is reached by the callee's return, which leaves DR = the return address" holds for
 * every callee that ends with the return macros; use -nodr for code that does not.
 *
 * lint: "sti bit,reg" (and "ldi dob,N", which uses it) assembles to sto/stoc, which
 * store RR or ~RR and so mean "store this constant" only while RR=1; unlike "ldi mar"
 * it does not load RR itself. The assembler warns where such a statement is reached
 * with RR not provably 1 (after a call return, a conditional or a data load). RR after
 * a call is the last return-address bit, so such code works or fails with the code
 * layout.
 *
 * rset <addr>=<value>[, <addr>=<value> ...]: RAM initialisation with the fewest
 * instructions (mar and dob are shift registers, so after one store the next store only
 * needs the bits that differ). <addr> and <value> are numbers, 0x../0b.. numbers, 'c'
 * characters or equ symbols (0..255); a <value> may be a "string" whose bytes go to
 * <addr>, <addr>+1, ... (escapes \" \\ \r \n \t \0 \xHH; comments start at the first
 * ';' and runs of blanks collapse to one, even inside a string: write \x3B for ';' and
 * \x20 for extra blanks). The order of the stores comes from a deterministic integer
 * search (fixed seed), so the same source always assembles to the same bytes.
 * Requires IEN and OEN = 1; writes the current RAM page; clobbers RR (left 1), mar and
 * dob. Addresses must be distinct.
 *
 * Symbols section of the listing (added by this C version): after the listing proper,
 * a blank line, "Symbols:", a line of dashes, then one row per user symbol:
 *   <name padded to 32> $<value, at least 4 hex digits> <label|equ> <USED|UNUSED>
 * Labels come first, sorted by address (ties by name), then the equ constants, sorted
 * by value (ties by name). USED means that some statement other than the definition
 * itself names the symbol: as an instruction or macro argument (also inside the
 * expansion of a macro), in an rset item, or in the value of another equ. The built-in
 * register names (dob, dia, ...) are not listed. The Symbols section ends the listing.
 *
 * Known differences from the C# program (all outside the bytes written):
 *   - -help prints the program name asm14500 instead of asm.exe;
 *   - the internal-error text "shouldn't be happening" uses a plain apostrophe;
 *   - where the C# program died with an unhandled exception (missing macros.txt or
 *     source file, malformed macros.txt, recursive macros, a macro argument that is
 *     not a number used with $x.bit, more than 65535 ROM bytes) this program prints
 *     "Unhandled Exception: ..." on stderr and exits with status 1, as mono does;
 *   - text outside the ASCII range is handled as plain bytes (only rset strings and
 *     'c' literals are decoded as UTF-8), and the first line of the listing names this
 *     program ("; MC14500 assembler asm14500 v1.2 -- listing of ...") instead of v1.2; the
 *     dr optimisation and its report exist only here (-nodr gives the C# bytes).
 *
 * VERSION HISTORY
 *   v1.2 (Dec 2026) -- a macros.txt that is older than the assembler (no calllo or callslo
 *           macro) is reported at start-up ("Error: macros.txt does not define 'callslo' ...",
 *           exit status 1, -nocallhi or -noopt still work) instead of failing in pass 4 with
 *           'Invalid expression' on a line the optimiser had rewritten. Bytes unchanged.
 *           Old version in archive/asm14500_v1.1.c.txt.
 *   v1.1 (Dec 2026) -- partial dr loads (-nodr switch); "Optimisation dr" report line and
 *           per-site notes; listing options line gains dr=; the layout iteration damps
 *           sites whose decisions keep changing. callhi also for the private return slots:
 *           "calls X,H,L" becomes the new macro "callslo X,H,L" (macros.txt) when RAM[H]
 *           provably holds the right high byte ("Optimisation callshi" report line).
 *           With -nodr -nocallhi the bytes are those of v1.0.
 *           Old version in archive/asm14500_v1.0.c.txt.
 *   v1.0 (Dec 2026) -- C port of Program.cs v1.2 (the C# assembler stays at v1.1 and is
 *           no longer maintained). .bin and .txt are byte-identical to Program.cs v1.2
 *           for every option set; the .lst is identical up to the new Symbols section
 *           (symbol table with USED/UNUSED flags) appended at its end.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>
#include <stdint.h>

#define VERSION "v1.2"         /* this program, as shown in the listing header */
#define MAX_ROM     65535      /* largest ROM image the C# program could write */

/* ------------------------------------------------------------------------- */
/* Options (set by main)                                                      */
/* ------------------------------------------------------------------------- */

static int g_optimise  = 1;    /* master switch: -noopt clears it */
static int g_verbose   = 0;
static int g_lint      = 1;
static int g_optCallhi = 1;    /* callhi optimisation (needs g_optimise) */
static int g_optRegs   = 1;    /* register optimiser (needs g_optimise) */
static int g_optRtn    = 1;    /* register optimiser may clear mar with rtn */
static int g_optDr     = 1;    /* register optimiser may load dr with fewer shifts (needs g_optRegs) */

/* ------------------------------------------------------------------------- */
/* Memory helpers: checked malloc, arenas, string buffers                     */
/* ------------------------------------------------------------------------- */

/*
 * die_oom -- report an allocation failure and stop.
 *   In: none.  Out: does not return (exit status 1).  Clobbers: stderr.
 */
static void die_oom(void) {
    fputs("asm14500: out of memory\n", stderr);
    exit(1);
}

/*
 * xmalloc -- malloc that never returns NULL.
 *   In: size.  Out: the block (uninitialised).  Clobbers: heap.
 */
static void *xmalloc(size_t n) {
    void *p = malloc(n ? n : 1);
    if (!p) die_oom();
    return p;
}
/*
 * xrealloc -- realloc that never returns NULL.
 *   In: block (or NULL), new size.  Out: the resized block.  Clobbers: heap (the old block).
 */
static void *xrealloc(void *p, size_t n) {
    void *q = realloc(p, n ? n : 1);
    if (!q) die_oom();
    return q;
}
/*
 * xcalloc -- calloc that never returns NULL.
 *   In: element count and size.  Out: the zero-filled block.  Clobbers: heap.
 */
static void *xcalloc(size_t cnt, size_t sz) {
    void *p = calloc(cnt ? cnt : 1, sz ? sz : 1);
    if (!p) die_oom();
    return p;
}

/* Append v to a growable array a with element count n and capacity cap. */
#define VEC_PUSH(a, n, cap, v) do { \
    if ((n) >= (cap)) { (cap) = (cap) ? (cap) * 2 : 64; (a) = xrealloc((a), (size_t)(cap) * sizeof(*(a))); } \
    (a)[(n)++] = (v); } while (0)

/* An arena: strings and small arrays are bump-allocated and freed all at once. */
typedef struct Blk { struct Blk *next; size_t cap; size_t used; size_t pad; } Blk;
typedef struct { Blk *head; } Arena;
#define ARENA_BLK 65536u

static Arena g_perm;           /* lives until the program ends: source text, macros, symbols, statements */
static Arena g_iter;           /* reset at the start of every layout iteration: expansions and analysis */

/*
 * arena_alloc -- allocate n bytes (8-byte aligned) from an arena.
 *   In: arena, size.  Out: pointer to uninitialised memory.  Clobbers: the arena.
 */
static void *arena_alloc(Arena *a, size_t n) {
    void *p;
    n = (n + 7u) & ~(size_t)7u;
    if (!a->head || a->head->cap - a->head->used < n) {
        size_t cap = n > ARENA_BLK ? n : ARENA_BLK;
        Blk *b = (Blk *)xmalloc(sizeof(Blk) + cap);
        b->next = a->head; b->cap = cap; b->used = 0; b->pad = 0;
        a->head = b;
    }
    p = (char *)(a->head + 1) + a->head->used;
    a->head->used += n;
    return p;
}

/*
 * arena_reset -- free every block of an arena.
 *   In: arena.  Out: none (the arena is empty again).  Clobbers: the arena.
 */
static void arena_reset(Arena *a) {
    while (a->head) {
        Blk *n = a->head->next;
        free(a->head);
        a->head = n;
    }
}

/*
 * arena_strn -- copy n bytes into an arena as a C string.
 *   In: arena, text, length.  Out: the NUL-terminated copy.  Clobbers: the arena.
 */
static char *arena_strn(Arena *a, const char *s, size_t n) {
    char *d = (char *)arena_alloc(a, n + 1);
    memcpy(d, s, n);
    d[n] = '\0';
    return d;
}
/*
 * arena_str -- copy a whole C string into an arena.
 *   In: arena, text.  Out: the copy.  Clobbers: the arena.
 */
static char *arena_str(Arena *a, const char *s) {
    return arena_strn(a, s, strlen(s));
}

/* A growable string buffer. */
typedef struct { char *s; size_t n; size_t cap; } SBuf;

/*
 * sb_clear -- empty a string buffer (the storage is kept).
 *   In: buffer.  Out: none.  Clobbers: the buffer.
 */
static void sb_clear(SBuf *b) { b->n = 0; }

/*
 * sb_reserve -- make room for extra more bytes plus a terminating NUL.
 *   In: buffer, byte count.  Out: none.  Clobbers: the buffer storage.
 */
static void sb_reserve(SBuf *b, size_t extra) {
    if (b->n + extra + 1 > b->cap) {
        size_t c = b->cap ? b->cap : 256;
        while (c < b->n + extra + 1) c *= 2;
        b->s = (char *)xrealloc(b->s, c);
        b->cap = c;
    }
}

/*
 * sb_putn -- append n bytes.
 *   In: buffer, bytes, count.  Out: none.  Clobbers: the buffer.
 */
static void sb_putn(SBuf *b, const char *s, size_t n) {
    sb_reserve(b, n);
    memcpy(b->s + b->n, s, n);
    b->n += n;
}

/*
 * sb_puts -- append a C string.
 *   In: buffer, string.  Out: none.  Clobbers: the buffer.
 */
static void sb_puts(SBuf *b, const char *s) { sb_putn(b, s, strlen(s)); }

/*
 * sb_putc -- append one character.
 *   In: buffer, character.  Out: none.  Clobbers: the buffer.
 */
static void sb_putc(SBuf *b, char c) { sb_putn(b, &c, 1); }

/*
 * sb_putu -- append an unsigned decimal number.
 *   In: buffer, value.  Out: none.  Clobbers: the buffer.
 */
static void sb_putu(SBuf *b, uint32_t v) {
    char t[16];
    int k = 0;
    do { t[k++] = (char)('0' + (int)(v % 10u)); v /= 10u; } while (v);
    while (k) sb_putc(b, t[--k]);
}

/*
 * sb_puti -- append a signed decimal number.
 *   In: buffer, value.  Out: none.  Clobbers: the buffer.
 */
static void sb_puti(SBuf *b, int v) {
    if (v < 0) { sb_putc(b, '-'); sb_putu(b, (uint32_t)(-(int64_t)v)); }
    else sb_putu(b, (uint32_t)v);
}

/*
 * sb_putx -- append an uppercase hex number, zero-padded to at least `digits` digits.
 *   In: buffer, value, digit count.  Out: none.  Clobbers: the buffer.
 */
static void sb_putx(SBuf *b, uint32_t v, int digits) {
    char t[16];
    int k = 0;
    do { t[k++] = "0123456789ABCDEF"[v & 15u]; v >>= 4; } while (v);
    while (k < digits) t[k++] = '0';
    while (k) sb_putc(b, t[--k]);
}

/*
 * sb_pad -- append blanks until the buffer holds at least w bytes.
 *   In: buffer, width.  Out: none.  Clobbers: the buffer.
 */
static void sb_pad(SBuf *b, size_t w) { while (b->n < w) sb_putc(b, ' '); }

/*
 * sb_cstr -- the buffer as a NUL-terminated C string (valid until the next append).
 *   In: buffer.  Out: the text.  Clobbers: the buffer's terminator byte.
 */
static const char *sb_cstr(SBuf *b) { sb_reserve(b, 0); b->s[b->n] = '\0'; return b->s; }

/*
 * utoa10 -- write an unsigned number in decimal into a buffer of at least 11 bytes.
 *   In: buffer, value.  Out: the buffer holds the NUL-terminated digits.  Clobbers: the buffer.
 */
static void utoa10(char *buf, uint32_t v) {
    char t[12];
    int k = 0, i = 0;
    do { t[k++] = (char)('0' + (int)(v % 10u)); v /= 10u; } while (v);
    while (k) buf[i++] = t[--k];
    buf[i] = '\0';
}

/*
 * crash -- emulate an unhandled exception of the C# program: message on stderr, exit 1.
 *   In: exception class name, message.  Out: does not return.  Clobbers: stdout (flushed).
 */
static void crash(const char *cls, const char *msg) {
    fflush(stdout);
    fprintf(stderr, "\nUnhandled Exception:\n%s: %s\n", cls, msg);
    exit(1);
}

/* ------------------------------------------------------------------------- */
/* Text helpers (the .NET string functions the C# program used)               */
/* ------------------------------------------------------------------------- */

/* One piece of text inside a longer string: not NUL-terminated. */
typedef struct { const char *p; size_t n; } Span;

/* The first two whitespace-separated tokens of a statement and how many there are (3 = three or more). */
typedef struct { int n; const char *t0; size_t l0; const char *t1; size_t l1; } Tok2;

/*
 * is_ws -- .NET whitespace for ASCII: space and TAB..CR.
 *   In: a character code.  Out: 1 if whitespace.  Clobbers: nothing.
 */
static int is_ws(int c) { return c == ' ' || (c >= 9 && c <= 13); }

/*
 * lower_c -- ASCII lower-casing of one character.
 *   In: character code.  Out: the lower-case code.  Clobbers: nothing.
 */
static int lower_c(int c) { return (c >= 'A' && c <= 'Z') ? c + 32 : c; }

/*
 * eq_ci -- ASCII case-insensitive equality of two C strings.
 *   In: two strings.  Out: 1 if equal.  Clobbers: nothing.
 */
static int eq_ci(const char *a, const char *b) {
    while (*a && *b) {
        if (lower_c((unsigned char)*a) != lower_c((unsigned char)*b)) return 0;
        a++; b++;
    }
    return *a == *b;
}

/*
 * span_is -- does the span equal the C string exactly?
 *   In: text, length, C string.  Out: 1 if equal.  Clobbers: nothing.
 */
static int span_is(const char *p, size_t n, const char *s) {
    return strlen(s) == n && memcmp(p, s, n) == 0;
}

/*
 * starts_with -- does s begin with prefix?
 *   In: two C strings.  Out: 1 if so.  Clobbers: nothing.
 */
static int starts_with(const char *s, const char *prefix) {
    return strncmp(s, prefix, strlen(prefix)) == 0;
}

/*
 * is_blank -- is the string empty or only whitespace?
 *   In: C string.  Out: 1 if blank.  Clobbers: nothing.
 */
static int is_blank(const char *s) {
    while (*s) { if (!is_ws((unsigned char)*s)) return 0; s++; }
    return 1;
}

/*
 * trim_dup -- copy of s without leading and trailing whitespace (String.Trim).
 *   In: arena, text, length.  Out: the trimmed copy.  Clobbers: the arena.
 */
static char *trim_dup(Arena *a, const char *s, size_t n) {
    while (n && is_ws((unsigned char)*s)) { s++; n--; }
    while (n && is_ws((unsigned char)s[n - 1])) n--;
    return arena_strn(a, s, n);
}

/*
 * tok2 -- split a statement on whitespace (Split(new char[0], RemoveEmptyEntries)) but keep
 *   only the first two tokens and the token count (capped at 3).
 *   In: C string, result record.  Out: the record.  Clobbers: nothing.
 */
static void tok2(const char *s, Tok2 *t) {
    const char *p = s;
    t->n = 0; t->t0 = ""; t->l0 = 0; t->t1 = ""; t->l1 = 0;
    for (;;) {
        const char *b;
        while (*p && is_ws((unsigned char)*p)) p++;
        if (!*p) break;
        b = p;
        while (*p && !is_ws((unsigned char)*p)) p++;
        if (t->n == 0) { t->t0 = b; t->l0 = (size_t)(p - b); }
        else if (t->n == 1) { t->t1 = b; t->l1 = (size_t)(p - b); }
        t->n++;
        if (t->n >= 3) break;
    }
}

/*
 * split_commas -- String.Split(","): every piece, empty ones included ("" gives one empty piece).
 *   In: arena for the result, text, length, pointer for the count.  Out: array of NUL-terminated
 *   pieces.  Clobbers: the arena.
 */
static char **split_commas(Arena *a, const char *s, size_t n, int *count) {
    size_t i, k = 1, start = 0;
    char **r;
    int j = 0;
    for (i = 0; i < n; i++) if (s[i] == ',') k++;
    r = (char **)arena_alloc(a, k * sizeof(char *));
    for (i = 0; i <= n; i++) {
        if (i == n || s[i] == ',') {
            r[j++] = arena_strn(a, s + start, i - start);
            start = i + 1;
        }
    }
    *count = (int)k;
    return r;
}

/*
 * utf8_units -- decode UTF-8 into UTF-16 code units (what a .NET string holds).
 *   In: text, length, output array (or NULL to only count), its capacity, optional array that receives
 *   the byte offset of the character each unit came from.  Out: number of units (invalid bytes give
 *   U+FFFD).  Clobbers: the output arrays.
 */
static size_t utf8_units(const char *s, size_t n, uint32_t *u, size_t cap, size_t *byteoff) {
    size_t i = 0, k = 0;
    while (i < n) {
        unsigned c = (unsigned char)s[i];
        uint32_t cp = 0xFFFDu;
        size_t len = 1;
        if (c < 0x80u) cp = c;
        else if (c >= 0xC2u && c <= 0xDFu && i + 1 < n && ((unsigned char)s[i + 1] & 0xC0u) == 0x80u) {
            cp = ((c & 0x1Fu) << 6) | ((unsigned char)s[i + 1] & 0x3Fu); len = 2;
        } else if (c >= 0xE0u && c <= 0xEFu && i + 2 < n) {
            uint32_t v = ((c & 0x0Fu) << 12) | (((unsigned char)s[i + 1] & 0x3Fu) << 6) | ((unsigned char)s[i + 2] & 0x3Fu);
            if (((unsigned char)s[i + 1] & 0xC0u) == 0x80u && ((unsigned char)s[i + 2] & 0xC0u) == 0x80u && v >= 0x800u && (v < 0xD800u || v > 0xDFFFu)) { cp = v; len = 3; }
        } else if (c >= 0xF0u && c <= 0xF4u && i + 3 < n) {
            uint32_t v = ((c & 0x07u) << 18) | (((unsigned char)s[i + 1] & 0x3Fu) << 12) | (((unsigned char)s[i + 2] & 0x3Fu) << 6) | ((unsigned char)s[i + 3] & 0x3Fu);
            if (((unsigned char)s[i + 1] & 0xC0u) == 0x80u && ((unsigned char)s[i + 2] & 0xC0u) == 0x80u && ((unsigned char)s[i + 3] & 0xC0u) == 0x80u && v >= 0x10000u && v <= 0x10FFFFu) { cp = v; len = 4; }
        }
        if (cp >= 0x10000u) {
            if (u && k + 1 < cap) { u[k] = 0xD800u + ((cp - 0x10000u) >> 10); u[k + 1] = 0xDC00u + ((cp - 0x10000u) & 0x3FFu); }
            if (byteoff && k + 1 < cap) { byteoff[k] = i; byteoff[k + 1] = i; }
            k += 2;
        } else {
            if (u && k < cap) u[k] = cp;
            if (byteoff && k < cap) byteoff[k] = i;
            k++;
        }
        i += len;
    }
    return k;
}

/*
 * dn_uint_tryparse -- uint.TryParse with the default style (optional blanks and sign around digits).
 *   In: text, length, result.  Out: 1 on success (a "-0" is accepted, other negatives are not).
 *   Clobbers: *res.
 */
static int dn_uint_tryparse(const char *s, size_t n, uint32_t *res) {
    uint64_t v = 0;
    int neg = 0, digits = 0;
    *res = 0;
    while (n && is_ws((unsigned char)*s)) { s++; n--; }
    while (n && is_ws((unsigned char)s[n - 1])) n--;
    if (n && (*s == '+' || *s == '-')) { neg = (*s == '-'); s++; n--; }
    while (n && *s >= '0' && *s <= '9') {
        v = v * 10u + (uint64_t)(*s - '0');
        if (v > 0xFFFFFFFFu) return 0;
        digits++; s++; n--;
    }
    if (n || !digits) return 0;
    if (neg && v != 0) return 0;
    *res = (uint32_t)v;
    return 1;
}

/*
 * hex_tryparse -- uint.TryParse(NumberStyles.HexNumber): hex digits with optional blanks around them.
 *   In: text, length, result.  Out: 1 on success (no sign, no "0x", at most 32 bits).  Clobbers: *res.
 */
static int hex_tryparse(const char *s, size_t n, uint32_t *res) {
    uint64_t v = 0;
    int digits = 0;
    *res = 0;
    while (n && is_ws((unsigned char)*s)) { s++; n--; }
    while (n && is_ws((unsigned char)s[n - 1])) n--;
    while (n) {
        int c = (unsigned char)*s, d;
        if (c >= '0' && c <= '9') d = c - '0';
        else if (c >= 'a' && c <= 'f') d = c - 'a' + 10;
        else if (c >= 'A' && c <= 'F') d = c - 'A' + 10;
        else return 0;
        v = v * 16u + (uint64_t)d;
        if (v > 0xFFFFFFFFu) return 0;
        digits++; s++; n--;
    }
    if (!digits) return 0;
    *res = (uint32_t)v;
    return 1;
}

/*
 * parse_num -- ParseNum of the C# program: 0b.. binary (no overflow check), 0x.. hex, 'c' character,
 *   or an unsigned decimal.
 *   In: text, length, result.  Out: 1 on success.  Clobbers: *res.
 */
static int parse_num(const char *s, size_t n, uint32_t *res) {
    uint32_t v;
    *res = 0;
    if (n >= 2 && s[0] == '0' && s[1] == 'b') {
        size_t i;
        v = 0;
        for (i = 2; i < n; i++) {
            v <<= 1;
            if (s[i] == '1') v += 1;
            else if (s[i] != '0') return 0;
        }
        *res = v;
        return 1;
    }
    if (n >= 2 && s[0] == '0' && s[1] == 'x') {
        if (!hex_tryparse(s + 2, n - 2, &v)) return 0;
        *res = v;
        return 1;
    }
    if (n >= 1 && s[0] == '\'') {
        uint32_t u[8];
        size_t k = utf8_units(s, n, u, 8, NULL);
        if (k != 3 || u[2] != '\'') return 0;
        *res = u[1];
        return 1;
    }
    {
        uint64_t acc = 0;
        size_t i;
        if (n == 0) return 0;
        for (i = 0; i < n; i++) {
            if (s[i] < '0' || s[i] > '9') return 0;
            acc = acc * 10u + (uint64_t)(s[i] - '0');
            if (acc > 0xFFFFFFFFu) return 0;
        }
        *res = (uint32_t)acc;
        return 1;
    }
}

/* ------------------------------------------------------------------------- */
/* Symbol table (insertion ordered, hashed by name)                           */
/* ------------------------------------------------------------------------- */

enum { SYM_BUILTIN = 0, SYM_LABEL = 1, SYM_EQU = 2 };

typedef struct {
    char *name;
    uint32_t value;
    int kind;          /* SYM_BUILTIN / SYM_LABEL / SYM_EQU */
    int used;          /* named by a statement other than its own definition */
    int addr_dep;      /* label, or equ defined as a label: its value follows the layout */
    int stmt;          /* label: index of the statement it precedes */
    int pcache;        /* label: 0 unknown, 1 = may write RAM[255], 2 = preserves it */
    int sdone;         /* label: smask is valid */
    uint64_t smask;    /* label: slot cells (bit per slot) the routine and everything it reaches may write */
} Sym;

static Sym *g_sym;
static int g_nsym, g_capsym;
static int *g_shash;           /* open addressing table of symbol indices (-1 = empty) */
static uint32_t g_shsize;

/*
 * hash_n -- FNV-1a hash of n bytes.
 *   In: bytes, length.  Out: hash.  Clobbers: nothing.
 */
static uint32_t hash_n(const char *s, size_t n) {
    uint32_t h = 2166136261u;
    while (n--) { h ^= (unsigned char)*s++; h *= 16777619u; }
    return h;
}

/*
 * sym_find -- look a name up in the symbol table (exact, case-sensitive match).
 *   In: name bytes, length.  Out: symbol index or -1.  Clobbers: nothing.
 */
static int sym_find(const char *s, size_t n) {
    uint32_t i;
    if (!g_shsize) return -1;
    i = hash_n(s, n) & (g_shsize - 1u);
    while (g_shash[i] >= 0) {
        const Sym *y = &g_sym[g_shash[i]];
        if (strlen(y->name) == n && memcmp(y->name, s, n) == 0) return g_shash[i];
        i = (i + 1u) & (g_shsize - 1u);
    }
    return -1;
}

/*
 * sym_add -- append a symbol (the caller has checked that the name is new).
 *   In: name, value, kind.  Out: its index.  Clobbers: g_sym, g_nsym, the hash table.
 */
static int sym_add(const char *name, uint32_t value, int kind) {
    Sym y;
    uint32_t i;
    if (g_nsym * 2 + 2 > (int)g_shsize) {
        int k;
        g_shsize = g_shsize ? g_shsize * 2u : 1024u;
        g_shash = (int *)xrealloc(g_shash, g_shsize * sizeof(int));
        for (i = 0; i < g_shsize; i++) g_shash[i] = -1;
        for (k = 0; k < g_nsym; k++) {
            i = hash_n(g_sym[k].name, strlen(g_sym[k].name)) & (g_shsize - 1u);
            while (g_shash[i] >= 0) i = (i + 1u) & (g_shsize - 1u);
            g_shash[i] = k;
        }
    }
    y.name = arena_str(&g_perm, name);
    y.value = value; y.kind = kind; y.used = 0; y.addr_dep = 0; y.stmt = -1; y.pcache = 0; y.sdone = 0; y.smask = 0;
    VEC_PUSH(g_sym, g_nsym, g_capsym, y);
    i = hash_n(name, strlen(name)) & (g_shsize - 1u);
    while (g_shash[i] >= 0) i = (i + 1u) & (g_shsize - 1u);
    g_shash[i] = g_nsym - 1;
    return g_nsym - 1;
}

/*
 * parse_instr_arg -- ParseInstrArg: a number, or the value of a symbol. A symbol that is found is
 *   marked used (this is what the listing's USED flag records).
 *   In: text, length, result.  Out: 1 on success.  Clobbers: *res, the used flag of the symbol.
 */
static int parse_instr_arg(const char *s, size_t n, uint32_t *res) {
    int k;
    if (parse_num(s, n, res)) return 1;
    k = sym_find(s, n);
    if (k >= 0) {
        g_sym[k].used = 1;
        *res = g_sym[k].value;
        return 1;
    }
    *res = 0;
    return 0;
}

/*
 * is_reserved -- is the name one of the register names mar rr dob dr dia dib zf cf (any case)?
 *   In: C string.  Out: 1 if reserved.  Clobbers: nothing.
 */
static int is_reserved(const char *s) {
    static const char *const names[8] = { "mar", "rr", "dob", "dr", "dia", "dib", "zf", "cf" };
    int i;
    for (i = 0; i < 8; i++) if (eq_ci(names[i], s)) return 1;
    return 0;
}

/* ------------------------------------------------------------------------- */
/* Source file reading                                                        */
/* ------------------------------------------------------------------------- */

typedef struct { char *buf; char **line; int n; } Lines;

/*
 * read_lines -- File.ReadAllLines: split a file on CRLF, LF or CR (no empty last line after a final
 *   line break); a UTF-8 byte order mark is dropped.
 *   In: path, result.  Out: 1 on success, 0 if the file cannot be opened.  Clobbers: *L (malloc'ed).
 */
static int read_lines(const char *path, Lines *L) {
    FILE *f = fopen(path, "rb");
    size_t n = 0, cap = 65536, i, start;
    char *buf;
    int cnt = 0, capl = 0;
    if (!f) return 0;
    buf = (char *)xmalloc(cap);
    for (;;) {
        size_t r;
        if (n + 8192 + 1 > cap) { cap *= 2; buf = (char *)xrealloc(buf, cap); }
        r = fread(buf + n, 1, 8192, f);
        if (r == 0) break;
        n += r;
    }
    fclose(f);
    buf[n] = '\0';
    L->buf = buf; L->line = NULL; L->n = 0;
    start = (n >= 3 && (unsigned char)buf[0] == 0xEF && (unsigned char)buf[1] == 0xBB && (unsigned char)buf[2] == 0xBF) ? 3 : 0;
    i = start;
    while (i < n) {
        size_t b = i;
        char *p;
        while (i < n && buf[i] != '\n' && buf[i] != '\r') i++;
        p = buf + b;
        if (i < n) {
            if (buf[i] == '\r' && i + 1 < n && buf[i + 1] == '\n') { buf[i] = '\0'; i += 2; }
            else { buf[i] = '\0'; i++; }
        }
        VEC_PUSH(L->line, cnt, capl, p);
    }
    L->n = cnt;
    return 1;
}

/* ------------------------------------------------------------------------- */
/* Macros (macros.txt)                                                        */
/* ------------------------------------------------------------------------- */

typedef struct { char *mn; int npieces; char **pieces; } MLine;   /* a body line, pre-split: mnemonic and the comma pieces of its second token */

typedef struct Macro {
    char *name;
    int nargs;             /* -1: the macro has no arguments */
    char **args;           /* argument patterns: "$a" (a variable), "[inreg]" or a literal */
    int nlines;
    char **text;           /* body lines as written (trimmed) */
    MLine *lines;
    int hnext;             /* next macro with the same name hash bucket */
    uint32_t len;          /* expanded length in native instructions, once computed */
    int len_state;         /* 0 not computed, 1 being computed, 2 done */
} Macro;

static Macro *g_mac;
static int g_nmac, g_capmac;
static int g_mhead[256], g_mtail[256];

/*
 * macro_add -- the Macro constructor: validate and store one macro definition.
 *   In: definition line ("name arg,arg"), body lines (trimmed), their count.  Out: none (a malformed
 *   definition ends the program like the C# exception).  Clobbers: g_mac, the name index.
 */
static void macro_add(const char *def, char **body, int nbody) {
    Macro m;
    Tok2 t;
    int i, bucket;
    SBuf msg;
    tok2(def, &t);
    if (t.n == 0 || t.n > 2 || t.t0[0] == '$') {
        memset(&msg, 0, sizeof msg);
        sb_puts(&msg, "Invalid macro definition: "); sb_puts(&msg, def);
        crash("System.Exception", sb_cstr(&msg));
    }
    memset(&m, 0, sizeof m);
    m.name = arena_strn(&g_perm, t.t0, t.l0);
    if (t.n == 1) { m.nargs = -1; m.args = NULL; }
    else {
        char **pc = split_commas(&g_perm, t.t1, t.l1, &m.nargs);
        m.args = pc;
        for (i = 0; i < m.nargs; i++) m.args[i] = trim_dup(&g_perm, pc[i], strlen(pc[i]));
    }
    for (i = 0; i < nbody; i++) {
        if (is_blank(body[i])) {
            memset(&msg, 0, sizeof msg);
            sb_puts(&msg, "Empty line in macro definition: "); sb_puts(&msg, def);
            crash("System.Exception", sb_cstr(&msg));
        }
    }
    m.nlines = nbody;
    m.text = (char **)arena_alloc(&g_perm, (size_t)(nbody ? nbody : 1) * sizeof(char *));
    m.lines = (MLine *)arena_alloc(&g_perm, (size_t)(nbody ? nbody : 1) * sizeof(MLine));
    for (i = 0; i < nbody; i++) {
        Tok2 b;
        m.text[i] = arena_str(&g_perm, body[i]);
        tok2(m.text[i], &b);
        m.lines[i].mn = arena_strn(&g_perm, b.t0, b.l0);
        if (b.n > 1) m.lines[i].pieces = split_commas(&g_perm, b.t1, b.l1, &m.lines[i].npieces);
        else { m.lines[i].pieces = NULL; m.lines[i].npieces = 0; }
    }
    m.hnext = -1;
    VEC_PUSH(g_mac, g_nmac, g_capmac, m);
    bucket = (int)(hash_n(m.name, strlen(m.name)) & 255u);
    if (g_mtail[bucket] < 0) g_mhead[bucket] = g_nmac - 1;
    else g_mac[g_mtail[bucket]].hnext = g_nmac - 1;
    g_mtail[bucket] = g_nmac - 1;
}

/*
 * load_macros -- parse macros.txt of the current directory: a line that does not start with a TAB
 *   starts a definition (and, right after a body, only ends the previous macro); TAB lines are the body.
 *   In: none.  Out: none (a missing file ends the program with status 1).  Clobbers: the macro table.
 */
static void load_macros(void) {
    Lines L;
    int i, inMacro = 0, nb = 0, cb = 0;
    const char *def = "$";
    char **body = NULL;
    for (i = 0; i < 256; i++) { g_mhead[i] = -1; g_mtail[i] = -1; }
    if (!read_lines("macros.txt", &L)) crash("System.IO.FileNotFoundException", "Could not find file \"macros.txt\"");
    for (i = 0; i <= L.n; i++) {
        const char *line = (i == L.n) ? "" : L.line[i];
        if (line[0] != '\t') {
            if (inMacro) {
                macro_add(def, body, nb);
                nb = 0; inMacro = 0;
            } else if (!is_blank(line)) {
                def = line;
                inMacro = 1;
            }
        } else if (inMacro) {
            char *t = trim_dup(&g_perm, line, strlen(line));
            VEC_PUSH(body, nb, cb, t);
        }
    }
    free(body);
    free(L.line);
    /* every macro line was copied into g_perm, so the file text can go */
    free(L.buf);
}

/*
 * macro_matches -- Macro.Matches: does the statement (tokens t) invoke macro m? The name must be equal;
 *   a "$x" pattern accepts anything, "[inreg]" accepts dia, dib, 3 or 4 (and, for the length calculation,
 *   the text [inreg] itself) and ends the comparison, any other pattern must equal the operand (ignoring case).
 *   In: macro, tokens.  Out: 1 on match.  Clobbers: nothing.
 */
static int macro_matches(const Macro *m, const Tok2 *t) {
    size_t i, start = 0, n;
    int idx = 0, np = 1;
    if (t->n == 0) return 0;
    if (!span_is(t->t0, t->l0, m->name)) return 0;
    if (t->n == 1) return m->nargs < 0;
    if (m->nargs < 0) return 0;
    n = t->l1;
    for (i = 0; i < n; i++) if (t->t1[i] == ',') np++;
    if (np != m->nargs) return 0;
    for (i = 0; i <= n; i++) {
        if (i == n || t->t1[i] == ',') {
            const char *pat = m->args[idx];
            size_t pl = i - start;
            const char *pc = t->t1 + start;
            if (pat[0] != '$') {
                if (!strcmp(pat, "[inreg]")) {
                    char tmp[16];
                    if (pl < sizeof tmp) {
                        memcpy(tmp, pc, pl); tmp[pl] = '\0';
                        if (eq_ci("[inreg]", tmp)) return 1;
                        if (!eq_ci("dia", tmp) && !eq_ci("dib", tmp) && strcmp("3", tmp) && strcmp("4", tmp)) return 0;
                        return 1;
                    }
                    return 0;
                }
                {
                    size_t k;
                    if (strlen(pat) != pl) return 0;
                    for (k = 0; k < pl; k++) if (lower_c((unsigned char)pat[k]) != lower_c((unsigned char)pc[k])) return 0;
                }
            }
            idx++;
            start = i + 1;
        }
    }
    return 1;
}

/*
 * find_macro -- the first macro (in macros.txt order) that a statement invokes.
 *   In: tokens of the statement.  Out: the macro or NULL for a native or built-in line.  Clobbers: nothing.
 */
static Macro *find_macro(const Tok2 *t) {
    int i;
    if (t->n == 0) return NULL;
    i = g_mhead[hash_n(t->t0, t->l0) & 255u];
    for (; i >= 0; i = g_mac[i].hnext)
        if (macro_matches(&g_mac[i], t)) return &g_mac[i];
    return NULL;
}

/*
 * check_macros -- the call optimiser rewrites "call X" into "calllo X" and "calls X,H,L" into
 *   "callslo X,H,L"; a macros.txt from before those macros existed makes pass 4 fail with
 *   'Invalid expression' on the rewritten line. Looks both macros up once, right after macros.txt
 *   is read, and says what is wrong. Only needed while the callhi optimisation is on.
 *   In: nothing (macro table, g_optimise, g_optCallhi).  Out: 1 if all is well, 0 after a message.
 *   Clobbers: nothing.
 */
static int check_macros(void) {
    static const char *const probe[] = { "calllo X", "callslo X,Y,Z" };
    static const char *const name[] = { "calllo", "callslo" };
    int i;
    if (!g_optimise || !g_optCallhi) return 1;
    for (i = 0; i < 2; i++) {
        Tok2 t;
        tok2(probe[i], &t);
        if (!find_macro(&t)) {
            printf("Error: macros.txt does not define '%s', which the call optimiser of this assembler (%s) needs.\n"
                   "       Your macros.txt is older than the assembler: copy the macros.txt of the same release\n"
                   "       (MC14500/ASM/macros.txt) next to it, or assemble with -nocallhi.\n", name[i], VERSION);
            return 0;
        }
    }
    return 1;
}

/*
 * macro_len -- GetMacroLengthRecursive: length in native instructions, nested macros included
 *   (cached; a macro that expands into itself ends the program like the stack overflow of the C# program).
 *   In: macro.  Out: length.  Clobbers: the macro's cache fields.
 */
static uint32_t macro_len(Macro *m) {
    uint32_t count = 0;
    int j;
    if (m->len_state == 2) return m->len;
    if (m->len_state == 1) crash("System.StackOverflowException", "macro expands into itself");
    m->len_state = 1;
    for (j = 0; j < m->nlines; j++) {
        Tok2 t;
        Macro *m2;
        tok2(m->text[j], &t);
        m2 = find_macro(&t);
        count += m2 ? macro_len(m2) : 1u;
    }
    m->len = count;
    m->len_state = 2;
    return count;
}

/*
 * line_length -- LineLength: expanded length in bytes of one source statement (macro length, or 1).
 *   In: statement text.  Out: length.  Clobbers: macro cache fields.
 */
static uint32_t line_length(const char *line) {
    Tok2 t;
    Macro *m;
    tok2(line, &t);
    m = find_macro(&t);
    return m ? macro_len(m) : 1u;
}

/*
 * dargs_find -- position of a key among a macro's argument patterns (a leading '$' is not part of the key).
 *   In: macro, key text, key length.  Out: index or -1.  Clobbers: nothing.
 */
static int dargs_find(const Macro *m, const char *key, size_t n) {
    int i;
    for (i = 0; i < m->nargs; i++) {
        const char *k = m->args[i];
        if (k[0] == '$') k++;
        if (span_is(key, n, k)) return i;
    }
    return -1;
}

/*
 * macro_resolve -- Macro.Resolve: substitute the arguments into the body lines. "$a" is argument a,
 *   "$a.N" its bit N ("$a.N!" inverted), "[inreg]" becomes 3 or 4, "[next]" the address of the following
 *   statement and "[next].N" its bit N.
 *   In: macro, argument values (decimal text or register names), their count, nextAddress (-1 inside a
 *   nested macro), arena for the result.  Out: one string per body line, or NULL if the arguments do not fit
 *   (the [next] case also prints a message).  Clobbers: the arena.
 */
static char **macro_resolve(const Macro *m, char **sargs, int nsargs, int nextAddress, Arena *ar) {
    char **res;
    int i, j, k;
    SBuf sb;
    if (m->nargs >= 0 && nsargs != m->nargs) return NULL;
    if (m->nargs < 0 && nsargs != 0) return NULL;
    for (i = 0; i < m->nargs; i++) {
        const char *ki = m->args[i];
        if (ki[0] == '$') ki++;
        for (k = 0; k < i; k++) {
            const char *kk = m->args[k];
            if (kk[0] == '$') kk++;
            if (!strcmp(ki, kk)) crash("System.ArgumentException", "An item with the same key has already been added.");
        }
    }
    memset(&sb, 0, sizeof sb);
    res = (char **)arena_alloc(ar, (size_t)(m->nlines ? m->nlines : 1) * sizeof(char *));
    for (i = 0; i < m->nlines; i++) {
        const MLine *ml = &m->lines[i];
        sb_clear(&sb);
        sb_puts(&sb, ml->mn);
        for (j = 0; j < ml->npieces; j++) {
            const char *part = ml->pieces[j];
            char num[16];
            if (part[0] == '$') {
                const char *key = part + 1;
                const char *dot = strchr(key, '.');
                if (dot) {
                    const char *bits = dot + 1;
                    size_t bl;
                    uint32_t val, bit;
                    int inv, ai;
                    if (strchr(bits, '.')) { free(sb.s); return NULL; }
                    ai = dargs_find(m, key, (size_t)(dot - key));
                    if (ai < 0) { free(sb.s); return NULL; }
                    if (!dn_uint_tryparse(sargs[ai], strlen(sargs[ai]), &val)) crash("System.FormatException", "Input string was not in a correct format.");
                    bl = strlen(bits);
                    inv = bl > 0 && bits[bl - 1] == '!';
                    if (inv) bl--;
                    if (!dn_uint_tryparse(bits, bl, &bit)) { free(sb.s); return NULL; }
                    val >>= (bit & 31u);
                    val &= 1u;
                    if (inv) val ^= 1u;
                    num[0] = (char)('0' + (int)val); num[1] = '\0';
                    part = num;
                } else {
                    int ai = dargs_find(m, key, strlen(key));
                    if (ai < 0) { free(sb.s); return NULL; }
                    part = sargs[ai];
                }
            } else if (!strcmp(part, "[inreg]")) {
                int ai = dargs_find(m, "[inreg]", 7);
                const char *reg;
                if (ai < 0) crash("System.Collections.Generic.KeyNotFoundException", "The given key was not present in the dictionary.");
                reg = sargs[ai];
                if (eq_ci("dia", reg) || !strcmp("3", reg)) part = "3";
                else if (eq_ci("dib", reg) || !strcmp("4", reg)) part = "4";
                else { free(sb.s); return NULL; }
            } else if (starts_with(part, "[next]")) {
                if (nextAddress == -1) {
                    printf("Unexpected error resolving [next]! This shouldn't be happening, please report a bug!\n");
                    free(sb.s);
                    return NULL;
                }
                if (strchr(part, '.')) {
                    const char *d1 = strchr(part, '.');
                    uint32_t bit;
                    int a;
                    if (strchr(d1 + 1, '.')) { free(sb.s); return NULL; }
                    if (!dn_uint_tryparse(d1 + 1, strlen(d1 + 1), &bit)) { free(sb.s); return NULL; }
                    a = nextAddress;
                    a >>= (bit & 31u);
                    a &= 1;
                    num[0] = (char)('0' + a); num[1] = '\0';
                    part = num;
                } else {
                    utoa10(num, (uint32_t)nextAddress);
                    part = num;
                }
            }
            if (j == 0) sb_putc(&sb, ' ');
            sb_puts(&sb, part);
            if (j != ml->npieces - 1) sb_putc(&sb, ',');
        }
        res[i] = arena_str(ar, sb_cstr(&sb));
    }
    free(sb.s);
    return res;
}

/* ------------------------------------------------------------------------- */
/* rset directive                                                             */
/* ------------------------------------------------------------------------- */

static int g_rc[256][256];     /* rset: cost of storing cell b right after cell a */

/*
 * bitrev8 -- reverse the 8 low bits of x (the physical shift register holds the first bit shifted in on top).
 *   In: x (0..255).  Out: reversed byte.  Clobbers: nothing.
 */
static uint32_t bitrev8(uint32_t x) {
    uint32_t r = 0;
    int i;
    for (i = 0; i < 8; i++) if (x & (1u << i)) r |= 0x80u >> i;
    return r;
}

/*
 * shift_bits -- fewest bits k to shift into an 8-bit shift register holding p so that it holds t.
 *   In: p, t (bytes).  Out: k in 0..8.  Clobbers: nothing.
 */
static int shift_bits(uint32_t p, uint32_t t) {
    int k;
    for (k = 0; k < 8; k++) if ((p & (0xFFu >> k)) == (t >> k)) return k;
    return 8;
}

/*
 * path_cost -- total cost of visiting the cells in order o.
 *   In: order, count (cost matrix g_rc).  Out: the sum.  Clobbers: nothing.
 */
static int path_cost(const int *o, int n) {
    int t = 0, i;
    for (i = 0; i + 1 < n; i++) t += g_rc[o[i]][o[i + 1]];
    return t;
}

/*
 * move_item -- take element a out of the order and insert it at position b (an "insertion" move).
 *   In: order array, a, b.  Out: none.  Clobbers: the array.
 */
static void move_item(int *nw, int a, int b) {
    int t = nw[a];
    if (a < b) memmove(nw + a, nw + a + 1, (size_t)(b - a) * sizeof(int));
    else memmove(nw + b + 1, nw + b, (size_t)(a - b) * sizeof(int));
    nw[b] = t;
}

/*
 * order_stores -- cheapest-found visiting order: threshold accepting with a fixed-seed integer PRNG, then a
 *   greedy polish (the same search as the C# program, so the bytes are identical).
 *   In: n cells (matrix g_rc), output order array.  Out: the order.  Clobbers: best[].
 */
static void order_stores(int n, int *best) {
    int o[256], nw[256];
    int i, bestCost, curCost, restart, it, iters, improved;
    uint32_t rng = 0x2545F491u;
    for (i = 0; i < n; i++) best[i] = i;
    if (n < 3) return;
    bestCost = path_cost(best, n);
    iters = 20000 + 2500 * n;
    for (restart = 0; restart < 8; restart++) {
        for (i = 0; i < n; i++) o[i] = i;
        for (i = n - 1; i > 0 && restart > 0; i--) {
            int j, t;
            rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5;
            j = (int)(rng % (uint32_t)(i + 1));
            t = o[i]; o[i] = o[j]; o[j] = t;
        }
        curCost = path_cost(o, n);
        for (it = 0; it < iters; it++) {
            int thr = (int)((int64_t)3 * (iters - it) / iters);
            int a, b, nc;
            rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5;
            a = (int)(rng % (uint32_t)n);
            rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5;
            b = (int)(rng % (uint32_t)n);
            if (a == b) continue;
            memcpy(nw, o, (size_t)n * sizeof(int));
            if (rng & 0x100u) { int t = nw[a]; nw[a] = nw[b]; nw[b] = t; }
            else move_item(nw, a, b);
            nc = path_cost(nw, n);
            if (nc <= curCost + thr) { memcpy(o, nw, (size_t)n * sizeof(int)); curCost = nc; }
            if (curCost < bestCost) { bestCost = curCost; memcpy(best, o, (size_t)n * sizeof(int)); }
        }
    }
    improved = 1;
    while (improved) {
        int a, b;
        improved = 0;
        for (a = 0; a < n; a++) for (b = 0; b < n; b++) {
            int nc;
            if (a == b) continue;
            memcpy(nw, best, (size_t)n * sizeof(int));
            move_item(nw, a, b);
            nc = path_cost(nw, n);
            if (nc < bestCost) { memcpy(best, nw, (size_t)n * sizeof(int)); bestCost = nc; improved = 1; }
        }
    }
}

/*
 * rset_hex2 -- uint.TryParse(2 characters, HexNumber): two hex digits, or one digit with a blank before or after.
 *   In: the two UTF-16 units, result.  Out: 1 on success.  Clobbers: *h.
 */
static int rset_hex2(uint32_t c1, uint32_t c2, uint32_t *h) {
    char t[2];
    if (c1 > 127u || c2 > 127u) return 0;
    t[0] = (char)c1; t[1] = (char)c2;
    return hex_tryparse(t, 2, h);
}

/*
 * const_parse -- ParseConst: a number, a 'c' literal or an equ symbol (symbols are matched in lower case).
 *   In: C string, result.  Out: 1 on success.  Clobbers: *val, used flag of the symbol.
 */
static int const_parse(const char *s, uint32_t *val) {
    size_t n = strlen(s), i;
    if (s[0] != '\'') {
        char *t = arena_strn(&g_perm, s, n);
        for (i = 0; i < n; i++) t[i] = (char)lower_c((unsigned char)t[i]);
        return parse_instr_arg(t, n, val);
    }
    return parse_instr_arg(s, n, val);
}

/*
 * expand_rset -- ExpandRset: parse "<addr>=<value>, ..." and produce the native instruction texts
 *   (ld 0, then per cell the sto/stoc mar and sto/stoc dob bit stream and nopf). Prints the size line,
 *   or an "Error on line N: rset: ..." message.
 *   In: text after "rset", source line number, result pointers.  Out: 1 on success with *outv (array of
 *   string constants) and *outn, 0 after an error message.  Clobbers: g_perm (temporary text), symbol used flags.
 */
static int expand_rset(const char *argText, int lineNum, const char ***outv, int *outn) {
    size_t alen = strlen(argText), p;
    char **items = NULL;
    int nitems = 0, capitems = 0, inStr = 0, it;
    SBuf cur;
    uint32_t addrs[256], vals[256];
    unsigned char seen[256];
    int n = 0, k;
    memset(&cur, 0, sizeof cur);
    memset(seen, 0, sizeof seen);
    for (p = 0; p < alen; p++) {
        char ch = argText[p];
        if (inStr) {
            sb_putc(&cur, ch);
            if (ch == '\\' && p + 1 < alen) { p++; sb_putc(&cur, argText[p]); }
            else if (ch == '"') inStr = 0;
        } else if (ch == '"') {
            inStr = 1;
            sb_putc(&cur, ch);
        } else if (ch == '\'' && p + 2 < alen && argText[p + 2] == '\'') {
            sb_putn(&cur, argText + p, 3);
            p += 2;
        } else if (ch == ',') {
            char *t = trim_dup(&g_perm, sb_cstr(&cur), cur.n);
            VEC_PUSH(items, nitems, capitems, t);
            sb_clear(&cur);
        } else sb_putc(&cur, ch);
    }
    if (inStr) {
        printf("Error on line %d: rset: unterminated string.\n", lineNum);
        free(cur.s); free(items);
        return 0;
    }
    { char *t = trim_dup(&g_perm, sb_cstr(&cur), cur.n); VEC_PUSH(items, nitems, capitems, t); }
    free(cur.s);

    for (it = 0; it < nitems; it++) {
        const char *item = items[it];
        size_t ilen = strlen(item), eq;
        const char *eqp = strchr(item, '=');
        char *as, *v;
        uint32_t addr, val;
        uint32_t *bytes;
        int nb = 0, b;
        if (!eqp) eq = 0; else eq = (size_t)(eqp - item);
        if (!eqp || eq == 0 || eq == ilen - 1) {
            printf("Error on line %d: rset: expected <addr>=<value>, got \"%s\".\n", lineNum, item);
            free(items);
            return 0;
        }
        as = trim_dup(&g_perm, item, eq);
        if (!const_parse(as, &addr) || addr > 255) {
            printf("Error on line %d: rset: bad address \"%s\" (need 0..255).\n", lineNum, as);
            free(items);
            return 0;
        }
        v = trim_dup(&g_perm, item + eq + 1, ilen - eq - 1);
        bytes = (uint32_t *)xmalloc((strlen(v) + 2) * sizeof(uint32_t));
        if (v[0] == '"') {
            size_t vl = strlen(v), nv;
            uint32_t *u = (uint32_t *)xmalloc((vl + 3) * sizeof(uint32_t));
            size_t *uo = (size_t *)xmalloc((vl + 3) * sizeof(size_t));
            nv = utf8_units(v, vl, u, vl + 2, uo);
            if (nv < 2 || v[vl - 1] != '"') {
                printf("Error on line %d: rset: text after the closing quote of a string.\n", lineNum);
                free(u); free(uo); free(bytes); free(items);
                return 0;
            }
            for (p = 1; p + 1 < nv; p++) {
                uint32_t ch = u[p];
                if (ch == '"') {
                    printf("Error on line %d: rset: unescaped quote inside a string (use \\\").\n", lineNum);
                    free(u); free(uo); free(bytes); free(items);
                    return 0;
                }
                if (ch != '\\') {
                    if (ch > 255) {
                        printf("Error on line %d: rset: character outside 0..255 in a string.\n", lineNum);
                        free(u); free(uo); free(bytes); free(items);
                        return 0;
                    }
                    bytes[nb++] = ch;
                    continue;
                }
                if (++p + 1 >= nv) {
                    printf("Error on line %d: rset: dangling backslash in a string.\n", lineNum);
                    free(u); free(uo); free(bytes); free(items);
                    return 0;
                }
                {
                    uint32_t e = u[p];
                    if (e == 'r') bytes[nb++] = 13;
                    else if (e == 'n') bytes[nb++] = 10;
                    else if (e == 't') bytes[nb++] = 9;
                    else if (e == '0') bytes[nb++] = 0;
                    else if (e == '"' || e == '\\') bytes[nb++] = e;
                    else if (e == 'x' && p + 2 < nv) {
                        uint32_t h;
                        if (!rset_hex2(u[p + 1], u[p + 2], &h)) {
                            printf("Error on line %d: rset: bad \\x escape in a string.\n", lineNum);
                            free(u); free(uo); free(bytes); free(items);
                            return 0;
                        }
                        bytes[nb++] = h;
                        p += 2;
                    } else {
                        size_t b0 = uo[p], b1 = vl;
                        size_t q;
                        printf("Error on line %d: rset: unknown escape \\", lineNum);
                        for (q = p + 1; q < nv; q++) if (uo[q] != b0) { b1 = uo[q]; break; }
                        fwrite(v + b0, 1, b1 - b0, stdout);
                        printf(" in a string.\n");
                        free(u); free(uo); free(bytes); free(items);
                        return 0;
                    }
                }
            }
            free(u); free(uo);
        } else {
            if (!const_parse(v, &val) || val > 255) {
                printf("Error on line %d: rset: bad value \"%s\" (need 0..255 or a \"string\").\n", lineNum, v);
                free(bytes); free(items);
                return 0;
            }
            bytes[nb++] = val;
        }
        for (b = 0; b < nb; b++) {
            uint32_t a = addr + (uint32_t)b;
            if (a > 255) {
                printf("Error on line %d: rset: string runs past address 255.\n", lineNum);
                free(bytes); free(items);
                return 0;
            }
            if (seen[a]) {
                printf("Error on line %d: rset: address %u given more than once.\n", lineNum, (unsigned)a);
                free(bytes); free(items);
                return 0;
            }
            seen[a] = 1;
            addrs[n] = a;
            vals[n] = bytes[b];
            n++;
        }
        free(bytes);
    }
    free(items);
    if (n == 0) {
        printf("Error on line %d: rset: nothing to store.\n", lineNum);
        return 0;
    }
    {
        uint32_t pa[256], pv[256], curA = 0, curV = 0;
        int order[256], a, b, cnt = 0, cap = 0;
        const char **res = NULL;
        for (k = 0; k < n; k++) { pa[k] = bitrev8(addrs[k]); pv[k] = bitrev8(vals[k]); }
        for (a = 0; a < n; a++) for (b = 0; b < n; b++)
            g_rc[a][b] = shift_bits(pa[a], pa[b]) + shift_bits(pv[a], pv[b]) + 1;
        order_stores(n, order);
        { const char *s = "ld 0"; VEC_PUSH(res, cnt, cap, s); }   /* RR = 1: sto writes a 1, stoc a 0 */
        for (k = 0; k < n; k++) {
            int idx = order[k];
            int ka = k == 0 ? 8 : shift_bits(curA, pa[idx]);
            int kv = k == 0 ? 8 : shift_bits(curV, pv[idx]);
            for (b = ka - 1; b >= 0; b--) { const char *s = ((pa[idx] >> b) & 1u) ? "sto mar" : "stoc mar"; VEC_PUSH(res, cnt, cap, s); }
            for (b = kv - 1; b >= 0; b--) { const char *s = ((pv[idx] >> b) & 1u) ? "sto dob" : "stoc dob"; VEC_PUSH(res, cnt, cap, s); }
            { const char *s = "nopf"; VEC_PUSH(res, cnt, cap, s); }
            curA = pa[idx];
            curV = pv[idx];
        }
        printf("rset (line %d): %d cells in %d bytes (ldmi would need %d).\n", lineNum, n, cnt, 18 * n);
        *outv = res;
        *outn = cnt;
    }
    return 1;
}

/* ------------------------------------------------------------------------- */
/* Statements, layout and per-line bookkeeping                                */
/* ------------------------------------------------------------------------- */

typedef struct {
    const char *line;      /* statement text (lower case) */
    int lineNum;           /* source line */
    int nextAddress;       /* address of the following statement (what [next] means) */
    const char *name;      /* first token */
    int nargs;             /* comma pieces of the second token */
    char **args;
} CodeLine;

typedef struct { int sym; int stmt; } LabelDef;
typedef struct { int sym; int target; } EquDep;

enum { KIND_NONE = 0, KIND_NATIVE = 1, KIND_MACRO = 2, KIND_RSET = 3 };

static CodeLine *g_lines;
static int g_nlines, g_caplines;
static uint32_t *g_lens;               /* expanded length of statement i */
static int g_nlens, g_caplens;
static LabelDef *g_labeldefs;
static int g_nlabeldefs, g_caplabeldefs;
static EquDep *g_equdeps;
static int g_nequdeps, g_capequdeps;
static int *g_rsetstarts;              /* index of the first generated statement of each rset */
static int g_nrsetstarts, g_caprsetstarts;
static unsigned char *g_rsetflag;      /* by statement: starts an rset */
static unsigned char *g_labelflag;     /* by statement: has a label */
static unsigned char *g_kind;          /* by source line: KIND_* */
static const char **g_optNote;         /* by source line: optimisation note */
static int g_nsrc;                     /* number of source lines */
static const char **g_report;          /* console / listing report lines */
static int g_nreport, g_capreport;
static int g_callhiSites, g_callshiSites;
static uint32_t g_callhiSaved, g_callshiSaved;

/*
 * report_add -- remember a report line for the listing header.
 *   In: text.  Out: none.  Clobbers: g_report.
 */
static void report_add(const char *s) {
    const char *c = arena_str(&g_perm, s);
    VEC_PUSH(g_report, g_nreport, g_capreport, c);
}

/*
 * say -- print one line on the console.
 *   In: text.  Out: none.  Clobbers: stdout.
 */
static void say(const char *s) {
    fputs(s, stdout);
    fputc('\n', stdout);
}

/*
 * cl_parse -- ParseStmt: split a statement into its name and its operands (cached in the CodeLine).
 *   In: CodeLine with line set.  Out: name, nargs, args filled in.  Clobbers: g_perm.
 */
static void cl_parse(CodeLine *cl) {
    Tok2 t;
    tok2(cl->line, &t);
    cl->name = t.n > 0 ? arena_strn(&g_perm, t.t0, t.l0) : "";
    if (t.n > 1) cl->args = split_commas(&g_perm, t.t1, t.l1, &cl->nargs);
    else { cl->args = NULL; cl->nargs = 0; }
}

/*
 * add_instruction -- AddInstruction: append one statement and its expanded length (pass 1).
 *   In: statement text (must stay valid), source line, address counter.  Out: *ptr advanced.
 *   Clobbers: g_lines, g_lens, g_kind.
 */
static void add_instruction(const char *line, int lineNum, uint32_t *ptr) {
    CodeLine cl;
    Tok2 t;
    Macro *m;
    uint32_t len = 1;
    memset(&cl, 0, sizeof cl);
    cl.line = line; cl.lineNum = lineNum; cl.nextAddress = -1;
    cl_parse(&cl);
    VEC_PUSH(g_lines, g_nlines, g_caplines, cl);
    tok2(line, &t);
    m = find_macro(&t);
    if (m) len = macro_len(m);
    *ptr += len;
    VEC_PUSH(g_lens, g_nlens, g_caplens, len);
    if (!g_kind[lineNum]) g_kind[lineNum] = m ? KIND_MACRO : KIND_NATIVE;
}

/*
 * is_call_name / is_slot_call / is_terminator / is_cond_jump -- classify a statement name: any call form; a
 *   private-slot call (calls, callslo); an unconditional jump or return; a conditional jump macro.
 *   In: statement name.  Out: 1 if it is in the class.  Clobbers: nothing.
 */
static int is_call_name(const char *n) { return !strcmp(n, "call") || !strcmp(n, "calllo") || !strcmp(n, "calls") || !strcmp(n, "callslo") || !strcmp(n, "callb"); }
static int is_slot_call(const char *n) { return !strcmp(n, "calls") || !strcmp(n, "callslo"); }
static int is_terminator(const char *n) { return !strcmp(n, "jmp") || !strcmp(n, "jmpr") || !strcmp(n, "return") || !strcmp(n, "returnb"); }
static int is_cond_jump(const char *n) { return !strcmp(n, "jz") || !strcmp(n, "jnz") || !strcmp(n, "jc") || !strcmp(n, "jnc"); }

/*
 * layout -- Layout: recompute the address of every statement from the current lengths, the nextAddress of
 *   every statement and the value of every label and of every equ that names a label.
 *   In: none (g_lens).  Out: none.  Clobbers: g_lines[].nextAddress, label and equ values in g_sym.
 */
static void layout(void) {
    int n = g_nlines, i;
    uint32_t *addr = (uint32_t *)xmalloc((size_t)(n + 1) * sizeof(uint32_t));
    uint32_t a = 0;
    for (i = 0; i < n; i++) { addr[i] = a; a += g_lens[i]; }
    addr[n] = a;
    for (i = 0; i < n; i++) g_lines[i].nextAddress = (int)addr[i + 1];
    for (i = 0; i < g_nlabeldefs; i++) g_sym[g_labeldefs[i].sym].value = addr[g_labeldefs[i].stmt];
    for (i = 0; i < g_nequdeps; i++) g_sym[g_equdeps[i].sym].value = g_sym[g_equdeps[i].target].value;
    free(addr);
}

/*
 * mentions255 -- true if one of the operands is a number or an equ symbol with the value 255 (a RAM cell the
 *   call macros use). Labels and equ symbols that name addresses are skipped.
 *   In: operands.  Out: 1 if one is 255.  Clobbers: used flags of symbols.
 */
static int mentions255(char **args, int nargs) {
    int i;
    for (i = 0; i < nargs; i++) {
        uint32_t v;
        int k = sym_find(args[i], strlen(args[i]));
        if ((k >= 0 && g_sym[k].addr_dep) || is_reserved(args[i])) continue;
        if (parse_instr_arg(args[i], strlen(args[i]), &v) && v == 255) return 1;
    }
    return 0;
}

static int *g_seen;                    /* preserves255: visit stamps by statement */
static int g_stamp;

/*
 * preserves255 -- true when the routine that starts at <label> provably leaves RAM[255] alone: following every
 *   path from the label (conditional jumps both ways, jmp/jmpr to a label, a bare jump to the label loaded by the
 *   last "ldi dr,label"), no call, calls, callb, enter, leave, no operand 255 and no rset is met. Anything the
 *   walk cannot follow counts as "may write". The result is cached per label.
 *   In: label name.  Out: 1 if RAM[255] is preserved.  Clobbers: g_seen, g_stamp, the cache in g_sym.
 */
static int preserves255(const char *label) {
    int k = sym_find(label, strlen(label));
    int ok = 1;
    int *work = NULL, nwork = 0, capwork = 0;
    if (k < 0 || g_sym[k].kind != SYM_LABEL) return 0;
    if (g_sym[k].pcache) return g_sym[k].pcache == 2;
    g_stamp++;
    VEC_PUSH(work, nwork, capwork, g_sym[k].stmt);
    while (ok && nwork > 0) {
        int i = work[--nwork];
        const char *curDr = NULL;
        while (ok && i < g_nlines && g_seen[i] != g_stamp) {
            const CodeLine *cl = &g_lines[i];
            const char *name = cl->name;
            int isReturn = !strcmp(name, "return") || !strcmp(name, "returnb");
            g_seen[i] = g_stamp;
            if (is_call_name(name) || !strcmp(name, "enter") || !strcmp(name, "leave") || g_rsetflag[i]) { ok = 0; break; }
            if (!isReturn && !is_cond_jump(name) && !is_terminator(name) && mentions255(cl->args, cl->nargs)) { ok = 0; break; }
            if (!strcmp(name, "ldi") && cl->nargs == 2 && !strcmp(cl->args[0], "dr")) { curDr = cl->args[1]; i++; continue; }
            if (is_cond_jump(name) || is_terminator(name)) {
                if (!isReturn) {
                    const char *target = cl->nargs == 1 ? cl->args[0] : (cl->nargs == 0 ? curDr : NULL);
                    int tk;
                    if (!target) { ok = 0; break; }
                    tk = sym_find(target, strlen(target));
                    if (tk < 0 || g_sym[tk].kind != SYM_LABEL) { ok = 0; break; }
                    VEC_PUSH(work, nwork, capwork, g_sym[tk].stmt);
                    curDr = target;
                }
                if (is_terminator(name)) break;
            }
            i++;
        }
    }
    free(work);
    g_sym[k].pcache = ok ? 2 : 1;
    return ok;
}

/* ---- slot cells (calls / callslo) ---------------------------------------- */

#define MAX_SLOTS 64
static int g_nslots;                   /* distinct high-byte cells named by calls statements (at most MAX_SLOTS) */
static uint32_t g_slotVal[MAX_SLOTS];  /* the cell number of each slot */
static int *g_slotOf;                  /* by statement: slot of a calls/callslo statement, -1 if none */
static uint64_t *g_slotTouch;          /* by statement: slots whose cell the statement names (not calls, callslo, return) */

/*
 * slot_mask_all -- the set of every slot.  In: none.  Out: bit mask.  Clobbers: nothing.
 */
static uint64_t slot_mask_all(void) { return g_nslots >= 64 ? ~(uint64_t)0 : (((uint64_t)1 << g_nslots) - 1u); }

/*
 * slot_setup -- find the slots: every "calls name,H,L" / "callslo name,H,L" whose H is a number or an equ that
 *   does not name an address gets the slot of that value. For every other statement (except return and returnb,
 *   which only read the cells) note which slot cells it names: such a statement may write the cell.
 *   In: none (g_lines).  Out: g_nslots, g_slotVal, g_slotOf and g_slotTouch (allocated here, freed by slot_free).
 *   Clobbers: used flags of symbols (read only).
 */
static void slot_setup(void) {
    int n = g_nlines, i, j, s;
    g_nslots = 0;
    g_slotOf = (int *)xcalloc((size_t)n + 1, sizeof(int));
    g_slotTouch = (uint64_t *)xcalloc((size_t)n + 1, sizeof(uint64_t));
    for (i = 0; i < n; i++) {
        const CodeLine *cl = &g_lines[i];
        uint32_t v;
        int k;
        g_slotOf[i] = -1;
        if (!is_slot_call(cl->name) || cl->nargs != 3) continue;
        k = sym_find(cl->args[1], strlen(cl->args[1]));
        if ((k >= 0 && g_sym[k].addr_dep) || is_reserved(cl->args[1]) || !parse_instr_arg(cl->args[1], strlen(cl->args[1]), &v)) continue;
        for (s = 0; s < g_nslots; s++) if (g_slotVal[s] == v) break;
        if (s == g_nslots) {
            if (g_nslots >= MAX_SLOTS) continue;
            g_slotVal[g_nslots++] = v;
        }
        g_slotOf[i] = s;
    }
    for (i = 0; i < n; i++) {
        const CodeLine *cl = &g_lines[i];
        if (is_slot_call(cl->name) || !strcmp(cl->name, "return") || !strcmp(cl->name, "returnb")) continue;
        for (j = 0; j < cl->nargs; j++) {
            uint32_t v;
            int k = sym_find(cl->args[j], strlen(cl->args[j]));
            if ((k >= 0 && g_sym[k].addr_dep) || is_reserved(cl->args[j])) continue;
            if (!parse_instr_arg(cl->args[j], strlen(cl->args[j]), &v)) continue;
            for (s = 0; s < g_nslots; s++) if (g_slotVal[s] == v) g_slotTouch[i] |= (uint64_t)1 << s;
        }
    }
    /* a calls whose cell is not a plain number (or past the 64th slot) may be writing any cell: it touches every slot */
    for (i = 0; i < n; i++) if (is_slot_call(g_lines[i].name) && g_slotOf[i] < 0) g_slotTouch[i] = slot_mask_all();
}

/*
 * slot_free -- release the tables of slot_setup.  In: none.  Out: none.  Clobbers: g_slotOf, g_slotTouch.
 */
static void slot_free(void) {
    free(g_slotOf); free(g_slotTouch);
    g_slotOf = NULL; g_slotTouch = NULL; g_nslots = 0;
}

/*
 * slot_reach -- the slot cells that the routine starting at <label> may write: walk every path from the label
 *   (fall through, conditional jumps both ways, jmp/jmpr to a label, a bare jmp to the label loaded by the last
 *   "ldi dr,label", and into the target of every call form, then on to the statement after it) and collect, for
 *   each statement met, the slots of a calls/callslo and the slots it names. A return ends a path. Anything the
 *   walk cannot follow (a computed jump, an unknown label) counts as "may write every slot". The result depends
 *   only on the program text, not on the layout, and is cached per label.
 *   In: label name.  Out: bit mask of slots.  Clobbers: g_seen, g_stamp, the cache in g_sym.
 */
static uint64_t slot_reach(const char *label) {
    uint64_t all = slot_mask_all(), mask = 0;
    int k = sym_find(label, strlen(label));
    int *work = NULL, nwork = 0, capwork = 0;
    if (g_nslots == 0) return 0;
    if (k < 0 || g_sym[k].kind != SYM_LABEL) return all;
    if (g_sym[k].sdone) return g_sym[k].smask;
    g_stamp++;
    VEC_PUSH(work, nwork, capwork, g_sym[k].stmt);
    while (mask != all && nwork > 0) {
        int i = work[--nwork];
        const char *curDr = NULL;
        while (mask != all && i < g_nlines && g_seen[i] != g_stamp) {
            const CodeLine *cl = &g_lines[i];
            const char *name = cl->name;
            const char *target = NULL;
            int stop = 0, follow = 0, tk;
            g_seen[i] = g_stamp;
            mask |= g_slotTouch[i];
            if (is_slot_call(name)) {
                if (g_slotOf[i] < 0) { mask = all; break; }
                mask |= (uint64_t)1 << g_slotOf[i];
            }
            if (is_call_name(name)) {
                if (cl->nargs < 1) { mask = all; break; }
                target = cl->args[0]; follow = 1;
            } else if (!strcmp(name, "enter")) {
                target = "push_ret"; follow = 1;
            } else if (!strcmp(name, "leave")) {
                target = "leave_ret"; follow = 1; stop = 1;
            } else if (!strcmp(name, "return") || !strcmp(name, "returnb")) {
                stop = 1;
            } else if (is_cond_jump(name) || is_terminator(name)) {
                target = cl->nargs == 1 ? cl->args[0] : (cl->nargs == 0 ? curDr : NULL);
                if (!target) { mask = all; break; }
                follow = 1;
                if (is_terminator(name)) stop = 1;
            } else if (!strcmp(name, "ldi") && cl->nargs == 2 && !strcmp(cl->args[0], "dr")) {
                curDr = cl->args[1];
            }
            if (follow) {
                tk = sym_find(target, strlen(target));
                if (tk < 0 || g_sym[tk].kind != SYM_LABEL) { mask = all; break; }
                VEC_PUSH(work, nwork, capwork, g_sym[tk].stmt);
                if (!strcmp(name, "jmp") || !strcmp(name, "jmpr") || is_cond_jump(name)) curDr = target;
            }
            if (stop) break;
            i++;
        }
    }
    free(work);
    g_sym[k].smask = mask;
    g_sym[k].sdone = 1;
    return mask;
}

/*
 * set_call_form -- rewrite statement i between the full form and the form without the high-byte store:
 *   "call X" / "calllo X" (lo = 1), "calls X,H,L" / "callslo X,H,L" (lo = 1). Updates its length.
 *   In: statement index, form.  Out: none.  Clobbers: g_lines[i], g_lens[i], g_perm.
 */
static void set_call_form(int i, int lo) {
    CodeLine *cl = &g_lines[i];
    int slotForm = is_slot_call(cl->name);
    const char *want = slotForm ? (lo ? "callslo" : "calls") : (lo ? "calllo" : "call");
    SBuf sb;
    int j;
    if (!strcmp(cl->name, want)) return;
    memset(&sb, 0, sizeof sb);
    sb_puts(&sb, want);
    sb_putc(&sb, ' ');
    for (j = 0; j < cl->nargs; j++) { if (j) sb_putc(&sb, ','); sb_puts(&sb, cl->args[j]); }
    cl->line = arena_str(&g_perm, sb_cstr(&sb));
    free(sb.s);
    cl_parse(cl);
    g_lens[i] = line_length(cl->line);
}

static const char **g_warns;           /* callhi warnings of the current layout iteration */
static int g_nwarns, g_capwarns;

/*
 * warn_manual -- add a callhi warning for a hand-written calllo / callslo whose high byte cannot be proven.
 *   In: statement, what the form is called, the cell ("RAM[255]" or "RAM[H]" text), the high byte expected.
 *   Out: none.  Clobbers: g_warns, g_iter.
 */
static void warn_manual(const CodeLine *cl, const char *form, const char *cell, int hiNext) {
    SBuf sb;
    const char *w;
    memset(&sb, 0, sizeof sb);
    sb_puts(&sb, "Warning on line "); sb_puti(&sb, cl->lineNum);
    sb_puts(&sb, ": "); sb_puts(&sb, form); sb_puts(&sb, ", but "); sb_puts(&sb, cell);
    sb_puts(&sb, " is not known to hold $"); sb_putx(&sb, (uint32_t)hiNext, 2);
    sb_puts(&sb, " here (assembled as written).");
    w = arena_str(&g_iter, sb_cstr(&sb));
    free(sb.s);
    VEC_PUSH(g_warns, g_nwarns, g_capwarns, w);
}

/*
 * scan_calls -- one forward scan over the statements in the current layout. Tracks which high byte RAM[255] is
 *   known to hold (-1 = unknown), and for every slot which high byte its cell RAM[H] is known to hold. A call
 *   whose return address has that high byte needs no high-byte store; neither does a calls whose slot cell
 *   already holds it. A call form can change a slot cell only through the routine it enters (slot_reach), and a
 *   statement that names the cell may write it. Manual calllo / callslo statements are trusted; one whose high
 *   byte cannot be proven adds a warning.
 *   In: forbid and manual flags by statement, setBy output (line of the call that set the byte).
 *   Out: per statement, whether it should be assembled as calllo / callslo (allocated in g_iter).
 *   Clobbers: g_warns, setBy[].
 */
static unsigned char *scan_calls(const unsigned char *forbid, const unsigned char *manual, int *setBy) {
    int n = g_nlines, i, s, known = -1, by = 0;
    int kn[MAX_SLOTS], kby[MAX_SLOTS];
    unsigned char *want = (unsigned char *)arena_alloc(&g_iter, (size_t)n + 1);
    memset(want, 0, (size_t)n + 1);
    for (s = 0; s < MAX_SLOTS; s++) { kn[s] = -1; kby[s] = 0; }
    for (i = 0; i < n; i++) {
        const CodeLine *cl = &g_lines[i];
        const char *name = cl->name;
        uint64_t reach = 0, touch = g_slotTouch[i];
        if (g_labelflag[i] || g_rsetflag[i]) {
            known = -1;
            for (s = 0; s < g_nslots; s++) kn[s] = -1;
        }
        if (is_slot_call(name)) {
            int hiNext = (cl->nextAddress >> 8) & 0x7F;
            int sl = g_slotOf[i];
            if (sl >= 0) {
                if (manual[i]) {
                    want[i] = 1;
                    if (kn[sl] != hiNext) {
                        char cell[48];
                        snprintf(cell, sizeof cell, "RAM[%u]", (unsigned)g_slotVal[sl]);
                        warn_manual(cl, "callslo", cell, hiNext);
                        kn[sl] = -1;
                    }
                } else if (kn[sl] == hiNext && !forbid[i]) {
                    want[i] = 1;
                    setBy[i] = kby[sl];
                } else {
                    kn[sl] = hiNext;
                    kby[sl] = cl->lineNum;
                }
            } else if (manual[i]) {
                char cell[] = "its slot cell";
                warn_manual(cl, "callslo", cell, hiNext);
            }
            reach = cl->nargs >= 1 ? slot_reach(cl->args[0]) : slot_mask_all();
            if (cl->nargs < 1 || !preserves255(cl->args[0]) || mentions255(cl->args, cl->nargs)) known = -1;
        } else if (!strcmp(name, "call") || !strcmp(name, "calllo")) {
            int hiNext = (cl->nextAddress >> 8) & 0x7F;
            if (manual[i]) {
                want[i] = 1;
                if (known != hiNext) {
                    warn_manual(cl, "calllo", "RAM[255]", hiNext);
                    known = -1;
                }
            } else if (known == hiNext && !forbid[i]) {
                want[i] = 1;
                setBy[i] = by;
            } else {
                known = hiNext;
                by = cl->lineNum;
            }
            if (cl->nargs != 1 || !preserves255(cl->args[0])) known = -1;
            reach = cl->nargs >= 1 ? slot_reach(cl->args[0]) : slot_mask_all();
        } else if (!strcmp(name, "callb")) {
            if (cl->nargs < 1 || !preserves255(cl->args[0]) || mentions255(cl->args, cl->nargs)) known = -1;
            reach = cl->nargs >= 1 ? slot_reach(cl->args[0]) : slot_mask_all();
        } else if (!strcmp(name, "enter") || !strcmp(name, "leave") || is_terminator(name)) {
            known = -1;
            reach = slot_mask_all();
        } else if (!is_cond_jump(name) && mentions255(cl->args, cl->nargs)) {
            known = -1;
        }
        for (s = 0; s < g_nslots; s++) if (((reach | touch) >> s) & 1u) kn[s] = -1;   /* what the callee / statement may write */
    }
    return want;
}

/* ------------------------------------------------------------------------- */
/* Macro expansion into native instructions                                   */
/* ------------------------------------------------------------------------- */

/* One native instruction after macro expansion, as pass 4 encodes it. */
typedef struct {
    const char *line;      /* "mnemonic [argument]" */
    int lineNum;           /* source line it came from */
    int stmt;              /* index of the source statement it came from */
    const char *mn;        /* first token */
    const char *a1;        /* second token or NULL */
    int nparts;            /* number of tokens (3 = three or more) */
    int arg;               /* register optimiser: argument value 0..15, -1 none, -2 not a number */
    int sti;               /* lowered from "sti": a constant store (sto/stoc) that assumes RR=1 */
    int gen;               /* added by the register optimiser (rtn + nopo 0): does not change RR */
} NatLine;

typedef struct { NatLine *v; int n; int cap; } NatList;

/*
 * nat_make -- build a NatLine for a native instruction text.
 *   In: text (must stay valid), source line, statement index, sti flag.  Out: the record.
 *   Clobbers: g_iter (token copies).
 */
static NatLine nat_make(const char *text, int lineNum, int stmt, int sti) {
    NatLine nl;
    Tok2 t;
    tok2(text, &t);
    nl.line = text; nl.lineNum = lineNum; nl.stmt = stmt;
    nl.mn = arena_strn(&g_iter, t.t0, t.l0);
    nl.a1 = t.n > 1 ? arena_strn(&g_iter, t.t1, t.l1) : NULL;
    nl.nparts = t.n;
    nl.arg = -1; nl.sti = sti; nl.gen = 0;
    return nl;
}

/*
 * expand_stmt -- ExpandStmt: expand one statement into native instruction lines. A macro is expanded
 *   recursively, then the built-ins "ldi rr,0/1" and "sti bit,reg" become ld/ldc and sto/stoc.
 *   nextAddress is what [next] means in a top-level macro (-1 inside a nested one).
 *   In: statement text, source line, nextAddress, statement index, output list, nesting depth.
 *   Out: 1 on success, 0 after an error message.  Clobbers: out, g_iter, symbol used flags.
 */
static int expand_stmt(const char *line, int lineNum, int nextAddress, int stmt, NatList *out, int depth) {
    Tok2 t;
    Macro *m;
    const char *text;
    int isSti = 0;
    if (!line[0]) return 1;
    if (depth > 1000) crash("System.StackOverflowException", "macro expands into itself");
    tok2(line, &t);
    m = find_macro(&t);
    if (m) {
        char **res;
        int k;
        if (t.n == 2) {
            int nm, j;
            char **margs = split_commas(&g_iter, t.t1, t.l1, &nm);
            char **sargs = (char **)arena_alloc(&g_iter, (size_t)nm * sizeof(char *));
            for (j = 0; j < nm; j++) {
                if (is_reserved(margs[j])) sargs[j] = margs[j];
                else {
                    uint32_t ival;
                    SBuf sb;
                    if (!parse_instr_arg(margs[j], strlen(margs[j]), &ival)) {
                        printf("Error on line %d: Invalid expression \"%s\".\n", lineNum, margs[j]);
                        return 0;
                    }
                    memset(&sb, 0, sizeof sb);
                    sb_putu(&sb, ival);
                    sargs[j] = arena_str(&g_iter, sb_cstr(&sb));
                    free(sb.s);
                }
            }
            res = macro_resolve(m, sargs, nm, nextAddress, &g_iter);
        } else {
            res = macro_resolve(m, NULL, 0, nextAddress, &g_iter);
        }
        if (!res) {
            printf("Error on line %d: Error expanding macro.\n", lineNum);
            return 0;
        }
        for (k = 0; k < m->nlines; k++)
            if (!expand_stmt(res[k], lineNum, -1, stmt, out, depth + 1)) return 0;
        return 1;
    }
    text = line;
    if (span_is(t.t0, t.l0, "ldi") && t.n == 2) {
        int na;
        char **a = split_commas(&g_iter, t.t1, t.l1, &na);
        if (eq_ci(a[0], "rr")) {
            uint32_t val;
            if (na != 2) {
                printf("Error on line %d: Expected exactly one argument to instruction\n", lineNum);
                return 0;
            }
            if (!parse_instr_arg(a[1], strlen(a[1]), &val)) {
                printf("Error on line %d: Invalid expression \"%s\".\n", lineNum, a[1]);
                return 0;
            }
            if (val == 0) text = "ldc 0";
            else if (val == 1) text = "ld 0";
            else {
                printf("Error on line %d: Instruction argument does not resolve to 0 or 1.\n", lineNum);
                return 0;
            }
        }
    } else if (span_is(t.t0, t.l0, "sti")) {
        int na;
        char **a;
        uint32_t val;
        if (t.n != 2) {
            printf("Error on line %d: Expected exactly two arguments to instruction 'sti'\n", lineNum);
            return 0;
        }
        a = split_commas(&g_iter, t.t1, t.l1, &na);
        if (!parse_instr_arg(a[0], strlen(a[0]), &val)) {
            printf("Error on line %d: Invalid expression \"%s\".\n", lineNum, a[0]);
            return 0;
        }
        if (na != 2) {
            printf("Error on line %d: Expected exactly two arguments to instruction 'sti'\n", lineNum);
            return 0;
        }
        isSti = 1;
        if (val == 0 || val == 1) {
            SBuf sb;
            memset(&sb, 0, sizeof sb);
            sb_puts(&sb, val == 0 ? "stoc " : "sto ");
            sb_puts(&sb, a[1]);
            text = arena_str(&g_iter, sb_cstr(&sb));
            free(sb.s);
        } else {
            printf("Error on line %d: First instruction argument does not resolve to 0 or 1.\n", lineNum);
            return 0;
        }
    }
    {
        NatLine nl = nat_make(text, lineNum, stmt, isSti);
        VEC_PUSH(out->v, out->n, out->cap, nl);
    }
    return 1;
}

/*
 * expand_all -- expand every statement in the current layout into the native instruction list.
 *   In: output list (emptied first).  Out: 1 on success, 0 after an error message.
 *   Clobbers: the list, g_iter, symbol used flags.
 */
static int expand_all(NatList *out) {
    int i;
    out->n = 0;
    for (i = 0; i < g_nlines; i++)
        if (!expand_stmt(g_lines[i].line, g_lines[i].lineNum, g_lines[i].nextAddress, i, out, 0)) return 0;
    return 1;
}

/* ------------------------------------------------------------------------- */
/* Register optimiser ("regs")                                                */
/* ------------------------------------------------------------------------- */

typedef struct { const char *t; int dr; } RegNote;   /* dr = 1: a note of the dr optimisation */
typedef struct { int n, cap; RegNote *v; int saved; int dsaved; } RegLine;

static RegLine *g_reg;                 /* by source line: what was removed there */
static int rLd0, rBLd0, rPart, rBPart, rRtn, rBRtn, rDead, rBDead;
static int rDrPart, rBDrPart, rDrZero, rBDrZero, rDrDead, rBDrDead;   /* dr optimisation counters */
static unsigned char *g_drForbid;      /* by statement: a dr load that is always assembled in full (damping) */
static unsigned char *g_drEver;        /* by statement: a dr load that was shortened in some round */

/*
 * is_rr_op -- does the mnemonic change RR (load or logic operation)?
 *   In: mnemonic.  Out: 1 if so.  Clobbers: nothing.
 */
static int is_rr_op(const char *mn) {
    return !strcmp(mn, "ld") || !strcmp(mn, "ldc") || !strcmp(mn, "and") || !strcmp(mn, "andc") ||
           !strcmp(mn, "or") || !strcmp(mn, "orc") || !strcmp(mn, "xnor");
}

/*
 * regnotes_clear -- forget all register optimiser notes.
 *   In: none.  Out: none.  Clobbers: g_reg.
 */
static void regnotes_clear(void) {
    int i;
    for (i = 0; i < g_nsrc + 2; i++) { g_reg[i].n = 0; g_reg[i].saved = 0; g_reg[i].dsaved = 0; }
}

/*
 * reg_note -- RegNote: record what the register optimiser removed on a source line.
 *   In: source line, text, bytes saved.  Out: none.  Clobbers: g_reg.
 */
static void reg_note(int lineNum, const char *text, int saved) {
    RegLine *r = &g_reg[lineNum];
    RegNote c;
    c.t = arena_str(&g_iter, text); c.dr = 0;
    VEC_PUSH(r->v, r->n, r->cap, c);
    r->saved += saved;
}

/*
 * dr_note -- record what the dr optimisation removed on a source line (shown as "dr:" in the listing).
 *   In: source line, text, bytes saved.  Out: none.  Clobbers: g_reg.
 */
static void dr_note(int lineNum, const char *text, int saved) {
    RegLine *r = &g_reg[lineNum];
    RegNote c;
    c.t = arena_str(&g_iter, text); c.dr = 1;
    VEC_PUSH(r->v, r->n, r->cap, c);
    r->dsaved += saved;
}

/*
 * stmt_addr -- address of the first byte of a statement.
 *   In: statement index.  Out: the address.  Clobbers: nothing.
 */
static int stmt_addr(int s) { return s <= 0 ? 0 : g_lines[s - 1].nextAddress; }

/* What a sweep knows about addresses when it decides a dr load (see dr_true). */
typedef struct {
    const int *A;          /* assumed start address of every statement (g_nlines + 1 entries): what the baked bits mean */
    const int *P;          /* start position of every statement in the previous sweep */
    const int *kprev;      /* shifts per dr load in the previous sweep (by statement; 15 = full) */
    int *RS;               /* start position of every statement in this sweep, -1 = not reached yet */
    int ns;                /* number of statements */
    int cur;               /* statement being processed */
} DrCtx;

static unsigned char *g_drBad;         /* by statement: a shortened dr load that is not valid for the baked addresses */
static int g_drBadCount;
static int *g_drK;                     /* by statement: shifts chosen for its dr load in the last sweep (15 = full) */
static int *g_drKlast;                 /* by statement: the choices of the last round (what the layout was built with) */

/*
 * dr_true -- predict where an address will be once this sweep's savings are in. An address that is the start
 *   of a statement already reached is exact (the number of bytes emitted before it); a later one is its
 *   position in the previous sweep moved by the difference seen so far and by this load's own change.
 *   A value that is not a statement start (a plain constant) is returned unchanged.
 *   In: context, value, change of this load's own length (new shifts - shifts in the previous sweep), and
 *   where to store how far the prediction can be trusted: 1 exact, 0 a prediction that later savings can still
 *   move (then *dist is how many bytes lie between the load and the address).
 *   Out: the predicted address.  Clobbers: *exact, *dist.
 */
static int dr_true(const DrCtx *x, int v, int kdiff, int *exact, int *dist) {
    int lo = 0, hi = x->ns + 1, t, u;
    *exact = 1; *dist = 0;
    if (v < 0) return v;
    while (lo < hi) { int mid = (lo + hi) / 2; if (x->A[mid] < v) lo = mid + 1; else hi = mid; }
    t = lo;
    if (t > x->ns || x->A[t] != v) return v;
    if (t <= x->cur) {
        for (u = t; u <= x->cur; u++) if (x->RS[u] >= 0) return x->RS[u];
    }
    *exact = 0; *dist = x->A[t] - x->A[x->cur];
    return x->P[t] + (x->RS[x->cur] - x->P[x->cur]) + kdiff;
}

/*
 * peephole_sweep -- one forward sweep of the register optimiser: one forward sweep over the native instructions that tracks what RR,
 *   mar and dr hold and removes work that changes nothing (see the header comment). The ld 0 and mar
 *   decisions depend only on constants; the dr decisions depend on addresses (settle damps them).
 *   In: native list (its mn/arg fields are filled in here), result list, opaque flags by statement, address context.
 *   Out: the optimised list in res, x->RS filled in, g_drK and g_drBad set.  Clobbers: nat[].arg, res, g_reg, the r* counters.
 */
static void peephole_sweep(NatList *nat, NatList *res, const unsigned char *opaque, DrCtx *x) {
    int n = nat->n, k, p, rr = -1, mar = -1, prot = 0, lastStmt = -1;
    int dr = 0, afterJmp = 0, jmpNow;       /* dr: 0 after reset; afterJmp: the previous native was an unconditional jmp */
    const char *drWhy = "after reset";
    regnotes_clear();
    rLd0 = rBLd0 = rPart = rBPart = rRtn = rBRtn = rDead = rBDead = 0;
    rDrPart = rBDrPart = rDrZero = rBDrZero = rDrDead = rBDrDead = 0;
    res->n = 0;
    for (k = 0; k <= x->ns; k++) { x->RS[k] = -1; g_drK[k] = 15; g_drBad[k] = 0; }
    g_drBadCount = 0;
    x->cur = 0;
    for (k = 0; k < n; k++) {
        NatLine *c = &nat->v[k];
        c->arg = -1;
        if (c->nparts == 2) {
            uint32_t v;
            c->arg = (parse_instr_arg(c->a1, strlen(c->a1), &v) && v <= 15) ? (int)v : -2;
        } else if (c->nparts > 2) c->arg = -2;
    }
    p = 0;
    while (p < n) {
        NatLine *c = &nat->v[p];
        const char *mn;
        int cur;
        jmpNow = afterJmp; afterJmp = 0;
        if (c->stmt != lastStmt) {
            int u;
            for (u = lastStmt + 1; u <= c->stmt; u++) x->RS[u] = res->n;
            x->cur = c->stmt;
            lastStmt = c->stmt;
            if (opaque[c->stmt] || g_labelflag[c->stmt]) { rr = -1; mar = -1; dr = -1; }
            if (jmpNow && !opaque[c->stmt]) {
                /* every way into this statement is a taken jmp (the one before it, a jump to its label, a return
                   to it): the program counter was loaded from dr, so dr is this statement's own address */
                dr = stmt_addr(c->stmt) & 0x7FFF;
                drWhy = g_labelflag[c->stmt] ? "entered by a jmp" : "after a call returns";
            }
        }
        cur = prot;
        prot = 0;
        mn = c->mn;
        if (opaque[c->stmt]) { VEC_PUSH(res->v, res->n, res->cap, *c); p++; continue; }
        if (cur != 0) {
            /* the instruction after an skz (or rtn): kept as it is; what it does to the state is uncertain */
            VEC_PUSH(res->v, res->n, res->cap, *c); p++;
            if (cur == 1) {
                if (is_rr_op(mn)) rr = -1;
                else if ((!strcmp(mn, "sto") || !strcmp(mn, "stoc")) && c->arg != 1 && c->arg != -1) { if (c->arg == 0 || c->arg == -2) dr = -1; }
                else if (!strcmp(mn, "sto") || !strcmp(mn, "stoc")) { mar = -1; dr = -1; }
                else if (!strcmp(mn, "rtn")) mar = -1;
                else if (!strcmp(mn, "skz")) { rr = -1; mar = -1; prot = 1; }
                else if (!strcmp(mn, "jmp") || !strcmp(mn, "nopo") || !strcmp(mn, "nopf")) { }   /* a conditional jump: the fall-through keeps the state */
                else if ((!strcmp(mn, "ien") || !strcmp(mn, "oen")) && c->arg == 0) { }
                else { rr = -1; mar = -1; dr = -1; }
            }
            continue;
        }
        if (!strcmp(mn, "ld") || !strcmp(mn, "ldc")) {
            if (c->arg == 0) {
                int want = !strcmp(mn, "ld") ? 1 : 0;
                if (rr == want) {
                    SBuf sb;
                    memset(&sb, 0, sizeof sb);
                    rLd0++; rBLd0++;
                    sb_puts(&sb, "removed "); sb_puts(&sb, mn); sb_puts(&sb, " 0: RR already "); sb_puti(&sb, want);
                    reg_note(c->lineNum, sb_cstr(&sb), 1);
                    free(sb.s);
                    p++;
                    continue;
                }
                rr = want;
            } else rr = -1;
            VEC_PUSH(res->v, res->n, res->cap, *c); p++;
            continue;
        }
        if (is_rr_op(mn)) { rr = -1; VEC_PUSH(res->v, res->n, res->cap, *c); p++; continue; }
        if (!strcmp(mn, "sto") || !strcmp(mn, "stoc")) {
            int q, len, skip, X, bestK, rtnK, useRtn, keep, saved, j;
            int *bits;
            if (c->arg < 0) { mar = -1; dr = -1; VEC_PUSH(res->v, res->n, res->cap, *c); p++; continue; }
            if (c->arg == 0) {
                /* a run of stores to dr (I/O address 0): follow it, and shorten a full 15-bit load */
                int dq = p, dlen, dskip, dkeep = 15, dsaved, dj, dx = 0, dv, site;
                int *dbits;
                while (dq < n) {
                    const NatLine *d = &nat->v[dq];
                    if (opaque[d->stmt]) break;
                    if (dq > p && d->stmt != nat->v[dq - 1].stmt) break;
                    if (!((!strcmp(d->mn, "sto") || !strcmp(d->mn, "stoc")) && d->arg == 0)) break;
                    dq++;
                }
                dlen = dq - p;
                if (rr < 0) {
                    for (k = p; k < dq; k++) VEC_PUSH(res->v, res->n, res->cap, nat->v[k]);
                    dr = -1; p = dq; continue;
                }
                dbits = (int *)xmalloc((size_t)dlen * sizeof(int));
                for (k = 0; k < dlen; k++) dbits[k] = !strcmp(nat->v[p + k].mn, "sto") ? rr : 1 - rr;
                if (dlen < 15) {
                    /* a short hand-written load: just follow it */
                    if (dr >= 0) {
                        dv = dr;
                        for (k = 0; k < dlen; k++) dv = ((dv << 1) | dbits[k]) & 0x7FFF;
                        dr = dv; drWhy = "an earlier dr load";
                    } else dr = -1;
                    for (k = p; k < dq; k++) VEC_PUSH(res->v, res->n, res->cap, nat->v[k]);
                    free(dbits);
                    p = dq; continue;
                }
                dskip = dlen - 15;         /* shifts at the start that the last fifteen overwrite */
                for (dj = 0; dj < 15; dj++) dx |= dbits[dskip + dj] << (14 - dj);
                free(dbits);
                site = nat->v[dq - 1].stmt;
                if (g_optDr && !g_drForbid[site] && dr >= 0) {
                    int kp = x->kprev[site];
                    for (k = 0; k < 15; k++) {
                        int oE, oD, xE, xD, oT, xT, mask = (1 << (15 - k)) - 1, margin;
                        if (k == 0 && dr == dx) { dkeep = 0; break; }        /* the same address: valid wherever it lands */
                        oT = dr_true(x, dr, k - kp, &oE, &oD);
                        xT = dr_true(x, dx, k - kp, &xE, &xD);
                        if (!oE) continue;               /* the low bits of an address that later savings still move: no decision */
                        if (!xE) {                       /* the high bits of one that they move a little: only when far from a boundary */
                            margin = xD / 4 + 4;
                            if (((xT - margin) & 0x7FFF) >> k != ((xT + margin) & 0x7FFF) >> k) continue;
                        }
                        if (((oT & 0x7FFF) & mask) == ((xT & 0x7FFF) >> k)) { dkeep = k; break; }
                    }
                    if (dkeep < 15 && (dr & ((1 << (15 - dkeep)) - 1)) != (dx >> dkeep)) { g_drBad[site] = 1; g_drBadCount++; }
                }
                g_drK[site] = dkeep;
                for (k = dq - dkeep; k < dq; k++) VEC_PUSH(res->v, res->n, res->cap, nat->v[k]);
                dsaved = dlen - dkeep;
                {
                    SBuf sb;
                    int ln = nat->v[dq - 1].lineNum;
                    memset(&sb, 0, sizeof sb);
                    if (dkeep < 15) {
                        sb_puts(&sb, "dr load $"); sb_putx(&sb, (uint32_t)dx, 4);
                        if (dkeep == 0) {
                            sb_puts(&sb, " removed: dr already holds it (");
                            rDrZero++; rBDrZero += dsaved;
                        } else {
                            sb_puts(&sb, ": dr holds $"); sb_putx(&sb, (uint32_t)dr, 4); sb_puts(&sb, " (");
                            rDrPart++; rBDrPart += dsaved;
                        }
                        sb_puts(&sb, drWhy); sb_puts(&sb, ")");
                        if (dkeep) { sb_puts(&sb, ", "); sb_puti(&sb, dkeep); sb_puts(&sb, " shift(s) instead of "); sb_puti(&sb, dlen); }
                        sb_puts(&sb, " (saves "); sb_puti(&sb, dsaved); sb_putc(&sb, ')');
                        dr_note(ln, sb_cstr(&sb), dsaved);
                        g_drEver[nat->v[dq - 1].stmt] = 1;
                    } else if (dskip > 0) {
                        rDrDead++; rBDrDead += dskip;
                        sb_puts(&sb, "dr load $"); sb_putx(&sb, (uint32_t)dx, 4);
                        sb_puts(&sb, ": "); sb_puti(&sb, dskip);
                        sb_puts(&sb, " shift(s) overwritten by the next fifteen removed (saves "); sb_puti(&sb, dskip); sb_putc(&sb, ')');
                        dr_note(ln, sb_cstr(&sb), dskip);
                    }
                    free(sb.s);
                }
                dr = dx; drWhy = "an earlier dr load";
                p = dq; continue;
            }
            if (c->arg != 1) { VEC_PUSH(res->v, res->n, res->cap, *c); p++; continue; }
            q = p;
            while (q < n) {
                const NatLine *d = &nat->v[q];
                if (opaque[d->stmt]) break;
                if (q > p && d->stmt != nat->v[q - 1].stmt && g_labelflag[d->stmt]) break;
                if (!((!strcmp(d->mn, "sto") || !strcmp(d->mn, "stoc")) && d->arg == 1)) break;
                q++;
            }
            len = q - p;
            if (rr < 0) {
                for (k = p; k < q; k++) VEC_PUSH(res->v, res->n, res->cap, nat->v[k]);
                mar = -1; p = q; continue;
            }
            bits = (int *)xmalloc((size_t)len * sizeof(int));
            for (k = 0; k < len; k++) bits[k] = !strcmp(nat->v[p + k].mn, "sto") ? rr : 1 - rr;
            if (len < 8) {
                /* a partial load (not one of the 8-bit loads this pass shortens): just follow it */
                if (mar >= 0) { int nm = mar >> len; for (k = 0; k < len; k++) nm |= bits[k] << (8 - len + k); mar = nm; }
                else mar = -1;
                for (k = p; k < q; k++) VEC_PUSH(res->v, res->n, res->cap, nat->v[k]);
                free(bits);
                p = q; continue;
            }
            skip = len - 8;            /* shifts at the start that the last eight overwrite */
            X = 0;
            for (j = 0; j < 8; j++) X |= bits[skip + j] << j;
            free(bits);
            bestK = 8;
            if (mar >= 0) for (k = 0; k < 8; k++) if ((mar >> k) == (X & ((1 << (8 - k)) - 1))) { bestK = k; break; }
            rtnK = -1;
            if (g_optRtn) {
                if (X == 0) rtnK = 0;
                else { int tz = 0; while (((X >> tz) & 1) == 0) tz++; rtnK = 8 - tz; }
            }
            useRtn = rtnK >= 0 && 2 + rtnK < bestK;
            keep = useRtn ? rtnK : bestK;
            if (useRtn) {
                NatLine g1 = nat_make("rtn", c->lineNum, c->stmt, 0);
                NatLine g2 = nat_make("nopo 0", c->lineNum, c->stmt, 0);
                g1.gen = 1; g2.gen = 1;
                VEC_PUSH(res->v, res->n, res->cap, g1);
                VEC_PUSH(res->v, res->n, res->cap, g2);
            }
            for (k = q - keep; k < q; k++) VEC_PUSH(res->v, res->n, res->cap, nat->v[k]);
            saved = len - (useRtn ? 2 : 0) - keep;
            {
                SBuf sb;
                memset(&sb, 0, sizeof sb);
                if (useRtn && saved > 0) {
                    rRtn++; rBRtn += saved;
                    sb_puts(&sb, "mar load $"); sb_putx(&sb, (uint32_t)X, 2);
                    sb_puts(&sb, ": rtn + nopo 0 clear mar, then "); sb_puti(&sb, keep);
                    sb_puts(&sb, " shift(s) instead of "); sb_puti(&sb, len);
                    sb_puts(&sb, " (saves "); sb_puti(&sb, saved); sb_putc(&sb, ')');
                    reg_note(c->lineNum, sb_cstr(&sb), saved);
                } else if (!useRtn && bestK < 8) {
                    rPart++; rBPart += saved;
                    if (bestK == 0) {
                        sb_puts(&sb, "mar load $"); sb_putx(&sb, (uint32_t)X, 2);
                        sb_puts(&sb, " removed: mar already holds $"); sb_putx(&sb, (uint32_t)X, 2);
                        sb_puts(&sb, " (saves "); sb_puti(&sb, saved); sb_putc(&sb, ')');
                    } else {
                        sb_puts(&sb, "mar load $"); sb_putx(&sb, (uint32_t)X, 2);
                        sb_puts(&sb, ": mar holds ");
                        if (mar >= 0) { sb_putc(&sb, '$'); sb_putx(&sb, (uint32_t)mar, 2); } else sb_putc(&sb, '?');
                        sb_putc(&sb, ','); sb_putc(&sb, ' '); sb_puti(&sb, bestK);
                        sb_puts(&sb, " shift(s) instead of "); sb_puti(&sb, len);
                        sb_puts(&sb, " (saves "); sb_puti(&sb, saved); sb_putc(&sb, ')');
                    }
                    reg_note(c->lineNum, sb_cstr(&sb), saved);
                } else if (skip > 0) {
                    rDead++; rBDead += skip;
                    sb_puts(&sb, "mar load $"); sb_putx(&sb, (uint32_t)X, 2);
                    sb_puts(&sb, ": "); sb_puti(&sb, skip);
                    sb_puts(&sb, " shift(s) overwritten by the next eight removed (saves "); sb_puti(&sb, skip); sb_putc(&sb, ')');
                    reg_note(c->lineNum, sb_cstr(&sb), skip);
                }
                free(sb.s);
            }
            mar = X;
            p = q; continue;
        }
        if (!strcmp(mn, "skz")) { VEC_PUSH(res->v, res->n, res->cap, *c); p++; if (rr != 1) prot = rr == 0 ? 2 : 1; continue; }
        if (!strcmp(mn, "jmp")) { VEC_PUSH(res->v, res->n, res->cap, *c); p++; rr = -1; mar = -1; dr = -1; afterJmp = 1; continue; }
        if (!strcmp(mn, "rtn")) { VEC_PUSH(res->v, res->n, res->cap, *c); p++; rr = -1; mar = -1; prot = 1; continue; }
        if (!strcmp(mn, "nopo") || !strcmp(mn, "nopf")) { VEC_PUSH(res->v, res->n, res->cap, *c); p++; continue; }
        if ((!strcmp(mn, "ien") || !strcmp(mn, "oen")) && c->arg == 0) { VEC_PUSH(res->v, res->n, res->cap, *c); p++; continue; }
        VEC_PUSH(res->v, res->n, res->cap, *c); p++; rr = -1; mar = -1; dr = -1;   /* ien/oen from another port, an unknown mnemonic: forget everything */
    }
    x->RS[x->ns] = res->n;
    for (k = x->ns - 1; k >= 0; k--) if (x->RS[k] < 0) x->RS[k] = x->RS[k + 1];   /* statements without natives take no room */
}

/*
 * peephole -- the register optimiser. The sweeps over the same native list are repeated while the dr loads
 *   chosen in one sweep change where later addresses are (each sweep predicts them from the one before), so
 *   the choices agree with the layout they produce; without the dr optimisation it is a single sweep.
 *   In: native list (its mn/arg fields are filled in here), result list, opaque flags by statement.
 *   Out: the optimised list in res, g_drK, g_drBad.  Clobbers: nat[].arg, res, g_reg, the r* counters, g_drForbid.
 */
static void peephole(NatList *nat, NatList *res, const unsigned char *opaque) {
    int ns = g_nlines, t, sweep, changed;
    int *A = (int *)xmalloc((size_t)(ns + 2) * sizeof(int));
    int *P = (int *)xmalloc((size_t)(ns + 2) * sizeof(int));
    int *RS = (int *)xmalloc((size_t)(ns + 2) * sizeof(int));
    int *kprev = (int *)xmalloc((size_t)(ns + 2) * sizeof(int));
    DrCtx x;
    for (t = 0; t <= ns; t++) { A[t] = stmt_addr(t); P[t] = A[t]; kprev[t] = g_drKlast[t]; }
    x.A = A; x.P = P; x.kprev = kprev; x.RS = RS; x.ns = ns; x.cur = 0;
    for (sweep = 0; sweep < 16; sweep++) {
        peephole_sweep(nat, res, opaque, &x);
        if (!g_optDr) break;
        changed = 0;
        for (t = 0; t < ns; t++) if (g_drK[t] != kprev[t]) changed = 1;
        for (t = 0; t <= ns; t++) { P[t] = RS[t]; kprev[t] = g_drK[t]; }
        if (!changed) break;
        if (sweep == 15) {
            /* the choices do not agree with themselves: assemble the loads that still change in full */
            for (t = 0; t < ns; t++) if (g_drK[t] != 15 && g_drEver[t]) g_drForbid[t] = 1;
            peephole_sweep(nat, res, opaque, &x);
        }
    }
    for (t = 0; t <= ns; t++) g_drKlast[t] = g_drK[t];
    free(A); free(P); free(RS); free(kprev);
}

/*
 * lint_rr -- lint: "sti" (and so "ldi dob,N" and every macro that uses it) is lowered to sto/stoc, which store RR
 *   or its complement: it only means "store this constant" while RR is 1. Sweeps the final native list and
 *   warns where an sti is reached with RR not provably 1. Warns once per statement. Each warning is printed
 *   and added to the listing report.
 *   In: native list.  Out: number of warnings.  Clobbers: g_report, stdout.
 */
static int lint_rr(const NatList *natives) {
    int rr = -1, lastStmt = -1, warnedStmt = -1, prot = 0, count = 0, prevJmp = 0, prevCall = 0, i;
    for (i = 0; i < natives->n; i++) {
        const NatLine *c = &natives->v[i];
        const char *mn;
        int zeroArg;
        if (c->gen) continue;          /* the optimiser's rtn + nopo 0 leave RR alone */
        if (c->stmt != lastStmt) {
            lastStmt = c->stmt;
            if (g_kind[g_lines[c->stmt].lineNum] == KIND_RSET) rr = -1;
            else if (g_labelflag[c->stmt]) {
                /* a label is reached by jmp (the jmp macros load DR with ld 0, and a conditional jmp is taken only with
                   RR=1: RR=1 on arrival) or by falling through; arriving from a call's return jump RR is arbitrary */
                if (prevJmp) rr = prevCall ? -1 : 1;
                else if (rr != 1) rr = -1;
            }
        }
        prevJmp = 0;
        mn = c->mn;
        zeroArg = c->nparts == 2 && !strcmp(c->a1, "0");
        if (c->sti && rr != 1 && warnedStmt != c->stmt) {
            SBuf sb;
            const char *st = g_lines[c->stmt].line;
            size_t sl;
            warnedStmt = c->stmt;
            count++;
            while (is_ws((unsigned char)*st)) st++;
            sl = strlen(st);
            while (sl && is_ws((unsigned char)st[sl - 1])) sl--;
            memset(&sb, 0, sizeof sb);
            sb_puts(&sb, "Warning line "); sb_puti(&sb, c->lineNum);
            sb_puts(&sb, ": \""); sb_putn(&sb, st, sl);
            sb_puts(&sb, "\" stores a constant with "); sb_puts(&sb, mn);
            sb_puts(&sb, ", which needs RR=1, but RR is not known to be 1 here (after a label, jump, call return or conditional): add \"ldi rr,1\" before it");
            report_add(sb_cstr(&sb));
            say(sb_cstr(&sb));
            free(sb.s);
        }
        if (prot != 0) {
            prot = 0;
            if (!strcmp(mn, "jmp") || !strcmp(mn, "nopo") || !strcmp(mn, "nopf") || !strcmp(mn, "sto") || !strcmp(mn, "stoc") ||
                !strcmp(mn, "ien") || !strcmp(mn, "oen")) continue;
            rr = -1;
            if (!strcmp(mn, "skz")) prot = 1;
            continue;
        }
        if (!strcmp(mn, "ld") || !strcmp(mn, "ldc")) rr = zeroArg ? (!strcmp(mn, "ld") ? 1 : 0) : -1;
        else if (is_rr_op(mn)) rr = -1;
        else if (!strcmp(mn, "skz")) prot = 1;
        else if (!strcmp(mn, "jmp")) {
            const char *st = g_lines[c->stmt].line;
            rr = -1; prevJmp = 1;
            while (is_ws((unsigned char)*st)) st++;
            prevCall = starts_with(st, "call");
        } else if (!strcmp(mn, "rtn")) { rr = -1; prot = 1; }
        else if (!strcmp(mn, "sto") || !strcmp(mn, "stoc") || !strcmp(mn, "nopo") || !strcmp(mn, "nopf") ||
                 !strcmp(mn, "ien") || !strcmp(mn, "oen")) { }
        else rr = -1;
    }
    return count;
}

/*
 * report_regs -- ReportRegs: print (and keep for the listing) the register optimiser summary; with -verbose
 *   also one console line per site.
 *   In: none (the r* counters).  Out: none.  Clobbers: g_report, stdout.
 */
static void report_regs(void) {
    int total = rBLd0 + rBPart + rBRtn + rBDead, i, j;
    SBuf sb;
    memset(&sb, 0, sizeof sb);
    sb_puts(&sb, "Optimisation regs: "); sb_puti(&sb, total);
    sb_puts(&sb, " bytes saved: "); sb_puti(&sb, rLd0);
    sb_puts(&sb, " redundant ld 0 / ldc 0 removed ("); sb_puti(&sb, rBLd0);
    sb_puts(&sb, "), "); sb_puti(&sb, rPart);
    sb_puts(&sb, " mar loads shortened to the changed bits ("); sb_puti(&sb, rBPart);
    sb_puts(&sb, "), "); sb_puti(&sb, rRtn);
    sb_puts(&sb, " mar loads started with rtn ("); sb_puti(&sb, rBRtn);
    sb_puts(&sb, "), "); sb_puti(&sb, rDead);
    sb_puts(&sb, " overwritten mar shifts removed ("); sb_puti(&sb, rBDead);
    sb_puts(&sb, ").");
    report_add(sb_cstr(&sb));
    say(sb_cstr(&sb));
    if (g_optDr) {
        int dtotal = rBDrPart + rBDrZero + rBDrDead;
        sb_clear(&sb);
        sb_puts(&sb, "Optimisation dr: "); sb_puti(&sb, dtotal);
        sb_puts(&sb, " bytes saved: "); sb_puti(&sb, rDrPart);
        sb_puts(&sb, " dr loads shortened to the changed bits ("); sb_puti(&sb, rBDrPart);
        sb_puts(&sb, "), "); sb_puti(&sb, rDrZero);
        sb_puts(&sb, " dr loads removed because dr already held the address ("); sb_puti(&sb, rBDrZero);
        sb_puts(&sb, "), "); sb_puti(&sb, rDrDead);
        sb_puts(&sb, " overwritten dr shifts removed ("); sb_puti(&sb, rBDrDead);
        sb_puts(&sb, ") (switch off with -nodr).");
        report_add(sb_cstr(&sb));
        say(sb_cstr(&sb));
    }
    free(sb.s);
    if (g_verbose)
        for (i = 0; i < g_nsrc + 2; i++)
            for (j = 0; j < g_reg[i].n; j++) printf("Optimisation %s line %d: %s\n", g_reg[i].v[j].dr ? "dr" : "regs", i, g_reg[i].v[j].t);
}

/*
 * natlist_free -- release the buffer of a native list.
 *   In: list.  Out: none.  Clobbers: the list.
 */
static void natlist_free(NatList *l) {
    free(l->v);
    l->v = NULL; l->n = 0; l->cap = 0;
}

/*
 * settle -- Settle (pass 1b/2/3): settle the layout and produce the final native instruction list. Without
 *   optimisation this is a single expansion. With it, layout, call analysis (callhi), expansion and the
 *   register optimiser repeat until nothing changes: which call sites qualify depends on the addresses (same
 *   256-byte page), and the addresses depend on what the register optimiser removes. If it cannot settle,
 *   everything is assembled without optimisation.
 *   In: output list.  Out: 1 on success, 0 after an error message.
 *   Clobbers: statements (call forms), lengths, symbol values, g_iter, notes, reports, console.
 */
static int settle(NatList *natives) {
    int n = g_nlines, i, k, iter, nsites = 0, capsites = 0, settled = 0, autoSites, autoSlotSites;
    int callhiOn = g_optimise && g_optCallhi;
    int regsOn = g_optimise && g_optRegs;
    int *sites = NULL, *setBy, *plen = NULL, ok = 1;
    unsigned char *manual, *elide, *forbid, *isSite, *measured, *opaque;
    NatList raw, opt, *optp = NULL;
    SBuf sb;
    memset(&raw, 0, sizeof raw);
    memset(&opt, 0, sizeof opt);
    memset(&sb, 0, sizeof sb);
    layout();
    say("Pass 2");
    if (!callhiOn && !regsOn) {
        if (!expand_all(natives)) return 0;
        say("Pass 3");
        return 1;
    }
    manual = (unsigned char *)xcalloc((size_t)n + 1, 1);
    elide = (unsigned char *)xcalloc((size_t)n + 1, 1);
    forbid = (unsigned char *)xcalloc((size_t)n + 1, 1);
    isSite = (unsigned char *)xcalloc((size_t)n + 1, 1);
    measured = (unsigned char *)xcalloc((size_t)n + 1, 1);
    opaque = (unsigned char *)xcalloc((size_t)n + 1, 1);
    g_drForbid = (unsigned char *)xcalloc((size_t)n + 1, 1);
    g_drEver = (unsigned char *)xcalloc((size_t)n + 1, 1);
    g_drBad = (unsigned char *)xcalloc((size_t)n + 1, 1);
    g_drK = (int *)xcalloc((size_t)n + 1, sizeof(int));
    g_drKlast = (int *)xcalloc((size_t)n + 1, sizeof(int));
    for (i = 0; i <= n; i++) g_drK[i] = g_drKlast[i] = 15;
    setBy = (int *)xcalloc((size_t)n + 1, sizeof(int));
    slot_setup();
    for (i = 0; i < n; i++) {
        const char *name = g_lines[i].name;
        if (callhiOn && (!strcmp(name, "call") || (!strcmp(name, "calls") && g_slotOf[i] >= 0))) { VEC_PUSH(sites, nsites, capsites, i); isSite[i] = 1; }
        else if (callhiOn && (!strcmp(name, "calllo") || !strcmp(name, "callslo"))) { VEC_PUSH(sites, nsites, capsites, i); isSite[i] = 1; manual[i] = 1; elide[i] = 1; }
        opaque[i] = g_kind[g_lines[i].lineNum] == KIND_RSET;
    }
    for (i = 0; i < g_nsym; i++) { g_sym[i].pcache = 0; g_sym[i].sdone = 0; }
    for (iter = 0; iter < 80 && !settled; iter++) {
        unsigned char *want;
        int *nl;
        arena_reset(&g_iter);
        natlist_free(&raw);
        natlist_free(&opt);
        for (k = 0; k < nsites; k++) set_call_form(sites[k], elide[sites[k]]);
        if (plen) for (i = 0; i < n; i++) if (!isSite[i] || measured[i] == elide[i]) g_lens[i] = (uint32_t)plen[i];
        layout();
        g_nwarns = 0;
        want = callhiOn ? scan_calls(forbid, manual, setBy) : elide;
        if (!expand_all(&raw)) { ok = 0; goto done; }
        if (regsOn) { peephole(&raw, &opt, opaque); optp = &opt; }
        else optp = &raw;
        nl = (int *)xcalloc((size_t)n + 1, sizeof(int));
        for (i = 0; i < optp->n; i++) nl[optp->v[i].stmt]++;
        /* damping: a dr load whose length keeps changing from round to round is assembled in full from now on */
        if (iter >= 8) for (i = 0; i < n; i++) if (g_drEver[i] && !g_drForbid[i] && (uint32_t)nl[i] != g_lens[i]) g_drForbid[i] = 1;
        settled = 1;
        for (k = 0; k < nsites; k++) {
            i = sites[k];
            if (want[i] != elide[i]) {
                settled = 0;
                if (elide[i] && iter >= 3) forbid[i] = 1;    /* it was valid once and is not now: stop it flip-flopping */
            }
        }
        for (i = 0; i < n && settled; i++) if ((uint32_t)nl[i] != g_lens[i]) settled = 0;
        if (settled && regsOn && g_drBadCount > 0) {
            /* a shortened dr load that is not valid for the addresses of the layout it was built with: assemble it in full */
            for (i = 0; i < n; i++) if (g_drBad[i]) g_drForbid[i] = 1;
            settled = 0;
        }
        if (!settled) {
            free(plen);
            plen = nl;
            for (k = 0; k < nsites; k++) measured[sites[k]] = elide[sites[k]];
            if (want != elide) memcpy(elide, want, (size_t)n);
        } else free(nl);
    }
    if (!settled) {
        const char *m = "Optimisation: the layout did not settle; assembled without callhi and regs.";
        for (k = 0; k < nsites; k++) { i = sites[k]; elide[i] = manual[i]; set_call_form(i, elide[i]); }
        for (i = 0; i < n; i++) g_lens[i] = line_length(g_lines[i].line);
        layout();
        report_add(m);
        say(m);
        regnotes_clear();
        arena_reset(&g_iter);
        natlist_free(&raw);
        natlist_free(&opt);
        if (!expand_all(natives)) ok = 0;
        else say("Pass 3");
        goto done;
    }
    *natives = *optp;
    if (optp == &opt) memset(&opt, 0, sizeof opt); else memset(&raw, 0, sizeof raw);
    natlist_free(&raw);
    natlist_free(&opt);
    say("Pass 3");
    for (k = 0; k < g_nwarns; k++) { report_add(g_warns[k]); say(g_warns[k]); }
    autoSites = 0; autoSlotSites = 0;
    for (k = 0; k < nsites; k++) {
        const CodeLine *cl;
        uint32_t saved;
        int hiNext, j, isSlot;
        i = sites[k];
        if (manual[i]) continue;
        cl = &g_lines[i];
        isSlot = is_slot_call(cl->name);
        if (isSlot) autoSlotSites++; else autoSites++;
        if (!elide[i]) continue;
        sb_clear(&sb);
        sb_puts(&sb, isSlot ? "calls " : "call ");
        for (j = 0; j < cl->nargs; j++) { if (j) sb_putc(&sb, ','); sb_puts(&sb, cl->args[j]); }
        saved = line_length(sb_cstr(&sb)) - line_length(cl->line);
        hiNext = (cl->nextAddress >> 8) & 0x7F;
        sb_clear(&sb);
        sb_puts(&sb, "Optimisation callhi line "); sb_puti(&sb, cl->lineNum);
        sb_puts(&sb, isSlot ? ": calls " : ": call ");
        for (j = 0; j < cl->nargs; j++) { if (j) sb_putc(&sb, ','); sb_puts(&sb, cl->args[j]); }
        if (isSlot) {
            sb_puts(&sb, " -> callslo: RAM["); sb_puti(&sb, g_slotVal[g_slotOf[i]]); sb_puts(&sb, "] already holds $");
        } else sb_puts(&sb, " -> calllo: RAM[255] already holds $");
        sb_putx(&sb, (uint32_t)hiNext, 2);
        sb_puts(&sb, " (stored by the call on line "); sb_puti(&sb, setBy[i]);
        sb_puts(&sb, "); "); sb_putu(&sb, saved); sb_puts(&sb, " bytes saved");
        g_optNote[cl->lineNum] = "callhi: high-byte store omitted";
        report_add(sb_cstr(&sb));
        say(sb_cstr(&sb));
        if (isSlot) { g_callshiSites++; g_callshiSaved += saved; }
        else { g_callhiSites++; g_callhiSaved += saved; }
    }
    if (autoSites > 0) {
        sb_clear(&sb);
        sb_puts(&sb, "Optimisation callhi: "); sb_puti(&sb, g_callhiSites);
        sb_puts(&sb, " of "); sb_puti(&sb, autoSites);
        sb_puts(&sb, " call sites shortened, "); sb_putu(&sb, g_callhiSaved);
        sb_puts(&sb, " bytes saved (switch off with -noopt or -nocallhi).");
        report_add(sb_cstr(&sb));
        say(sb_cstr(&sb));
    }
    if (autoSlotSites > 0) {
        sb_clear(&sb);
        sb_puts(&sb, "Optimisation callshi: "); sb_puti(&sb, g_callshiSites);
        sb_puts(&sb, " of "); sb_puti(&sb, autoSlotSites);
        sb_puts(&sb, " calls sites shortened, "); sb_putu(&sb, g_callshiSaved);
        sb_puts(&sb, " bytes saved before the register optimiser (switch off with -noopt or -nocallhi).");
        report_add(sb_cstr(&sb));
        say(sb_cstr(&sb));
    }
    if (regsOn) report_regs();
done:
    natlist_free(&raw);
    natlist_free(&opt);
    free(sb.s);
    free(plen); free(sites); free(setBy); free(manual); free(elide); free(forbid); free(isSite); free(measured); free(opaque);
    slot_free();
    free(g_drForbid); free(g_drEver); free(g_drBad); free(g_drK); free(g_drKlast);
    g_drForbid = g_drEver = g_drBad = NULL; g_drK = g_drKlast = NULL;
    return ok;
}

/* ------------------------------------------------------------------------- */
/* Listing                                                                    */
/* ------------------------------------------------------------------------- */

/* The rows of the final ROM image (one per native instruction). */
typedef struct { uint32_t addr; uint32_t byte; const char *mnem; int arg; } Row;

/*
 * cmp_label_def -- qsort comparator: label definitions by address, ties in definition order.
 *   In: two LabelDef pointers.  Out: -1, 0 or 1.  Clobbers: nothing.
 */
static int cmp_label_def(const void *pa, const void *pb) {
    const LabelDef *a = (const LabelDef *)pa, *b = (const LabelDef *)pb;
    uint32_t va = g_sym[a->sym].value, vb = g_sym[b->sym].value;
    if (va != vb) return va < vb ? -1 : 1;
    return a->sym < b->sym ? -1 : (a->sym > b->sym ? 1 : 0);    /* definition order */
}

/*
 * cmp_sym_value_name -- qsort comparator: symbol indices by value, ties by name.
 *   In: two pointers to symbol indices.  Out: -1, 0 or 1.  Clobbers: nothing.
 */
static int cmp_sym_value_name(const void *pa, const void *pb) {
    const Sym *a = &g_sym[*(const int *)pa], *b = &g_sym[*(const int *)pb];
    if (a->value != b->value) return a->value < b->value ? -1 : 1;
    return strcmp(a->name, b->name);
}

/*
 * put_row -- format one native row "ADDR  BYTE  mnemonic [argument]" (hex address and byte, mnemonic padded to 5).
 *   In: buffer, row.  Out: none.  Clobbers: the buffer.
 */
static void put_row(SBuf *sb, const Row *r) {
    size_t st;
    sb_putx(sb, r->addr, 4);
    sb_puts(sb, "  ");
    sb_putx(sb, r->byte, 2);
    sb_puts(sb, "  ");
    st = sb->n;
    sb_puts(sb, r->mnem);
    sb_pad(sb, st + 5);
    if (r->arg >= 0) { sb_putc(sb, ' '); sb_putu(sb, (uint32_t)r->arg); }
}

/*
 * write_listing -- WriteListing: write the .lst file. Rows: native instruction = "ADDR  BYTE  mnemonic [argument]"
 *   (hex); statements that are macros or rset (or that an optimisation changed) are shown as a comment row with
 *   their size, and with -verbose followed by what the optimiser removed and by their native rows. After the
 *   listing comes the Symbols section (labels by address, then equ constants by value, each USED or UNUSED).
 *   In: path, source name as given, original source lines, native list, rows.  Out: 1 on success, 0 if the file
 *   cannot be created.  Clobbers: the file.
 */
static int write_listing(const char *path, const char *source, char **rawIn, int nRaw, const NatList *natives,
                         const Row *rows, uint32_t total) {
    FILE *f = fopen(path, "w");
    SBuf sb;
    LabelDef *lab;
    int i, ns = g_nlines, s0, nl, li = 0;
    int *first;
    long lastPrinted = -1;
    int *idx = NULL, nidx = 0, capidx = 0;
    if (!f) return 0;
    memset(&sb, 0, sizeof sb);
    fprintf(f, "; MC14500 assembler asm14500 %s -- listing of %s\n", VERSION, source);
    fprintf(f, "; options: verbose=%s, optimise=%s", g_verbose ? "on" : "off", g_optimise ? "on" : "off");
    if (g_optimise) fprintf(f, " (callhi=%s, regs=%s, rtn=%s, dr=%s)", g_optCallhi ? "on" : "off", g_optRegs ? "on" : "off", g_optRtn ? "on" : "off", g_optDr ? "on" : "off");
    fprintf(f, "\n");
    fprintf(f, "; ROM image: %u bytes", (unsigned)total);
    if (total > 0) fprintf(f, " ($0000-$%04X)", (unsigned)(total - 1));
    fprintf(f, "\n");
    for (i = 0; i < g_nreport; i++) fprintf(f, "; %s\n", g_report[i]);
    fprintf(f, ";\n");
    fprintf(f, "; Rows after the blank line: \"ADDR  BYTE  mnemonic [argument]\" is one ROM byte (hex);\n");
    fprintf(f, "; \"name:\" marks a label; lines starting with \";\" are comments: a macro (or rset) statement is\n");
    fprintf(f, "; shown as \"; ADDR  +size  line N: source\" and, with -verbose, followed by its native rows.\n");
    fprintf(f, "; A \"[callhi: ...]\" or \"[regs: -N bytes]\" tag marks a statement the optimiser shortened; -verbose\n");
    fprintf(f, "; lists what was removed. \"equ name decimal 0xHEX\" rows are the symbol table (labels and equ symbols).\n");
    fprintf(f, ";\n");
    for (i = 0; i < g_nsym; i++)
        fprintf(f, "equ\t%s\t\t%u\t\t0x%04X\n", g_sym[i].name, (unsigned)g_sym[i].value, (unsigned)g_sym[i].value);
    fprintf(f, " \n");
    /* labels in address order (ties in definition order) */
    nl = g_nlabeldefs;
    lab = (LabelDef *)xmalloc((size_t)(nl ? nl : 1) * sizeof(LabelDef));
    if (nl > 0) {
        memcpy(lab, g_labeldefs, (size_t)nl * sizeof(LabelDef));
        qsort(lab, (size_t)nl, sizeof(LabelDef), cmp_label_def);
    }
    /* natives are in statement order: first[i] = index of the first native of statement i */
    first = (int *)xcalloc((size_t)ns + 2, sizeof(int));
    for (i = 0; i < natives->n; i++) first[natives->v[i].stmt + 1]++;
    for (i = 0; i < ns; i++) first[i + 1] += first[i];
    s0 = 0;
    while (s0 < ns) {
        int ln = g_lines[s0].lineNum, s1 = s0, r0, r1, rsaved, dsaved;
        uint32_t a0;
        int kind;
        const char *text;
        size_t tl;
        const char *note1, *note2 = NULL;
        while (s1 < ns && g_lines[s1].lineNum == ln) s1++;
        r0 = first[s0]; r1 = first[s1];
        a0 = (uint32_t)r0 < total ? rows[r0].addr : total;
        while (li < nl && g_sym[lab[li].sym].value < a0) li++;
        if ((long)a0 != lastPrinted) {
            lastPrinted = (long)a0;
            while (li < nl && g_sym[lab[li].sym].value == a0) { fprintf(f, "%s:\n", g_sym[lab[li].sym].name); li++; }
        }
        kind = g_kind[ln] ? g_kind[ln] : KIND_NATIVE;
        if (ln >= 1 && ln <= nRaw) {
            text = rawIn[ln - 1];
            while (is_ws((unsigned char)*text)) text++;
            tl = strlen(text);
            while (tl && is_ws((unsigned char)text[tl - 1])) tl--;
        } else { text = ""; tl = 0; }
        note1 = g_optNote[ln];
        rsaved = g_reg[ln].saved;
        dsaved = g_reg[ln].dsaved;
        (void)note2;
        if (kind == KIND_NATIVE && r1 - r0 == 1 && rsaved == 0 && dsaved == 0) {
            sb_clear(&sb);
            put_row(&sb, &rows[r0]);
            sb_pad(&sb, 30);
            fwrite(sb.s, 1, sb.n, f);
            fprintf(f, "; line %d: ", ln);
            fwrite(text, 1, tl, f);
            fputc('\n', f);
        } else {
            fprintf(f, "; %04X  +%d  line %d: ", (unsigned)a0, r1 - r0, ln);
            fwrite(text, 1, tl, f);
            if (note1) fprintf(f, "   [%s]", note1);
            if (rsaved > 0) fprintf(f, "   [regs: -%d bytes]", rsaved);
            if (dsaved > 0) fprintf(f, "   [dr: -%d bytes]", dsaved);
            fputc('\n', f);
            if (g_verbose) {
                int k;
                for (k = 0; k < g_reg[ln].n; k++) fprintf(f, ";           %s: %s\n", g_reg[ln].v[k].dr ? "dr" : "regs", g_reg[ln].v[k].t);
                for (k = r0; k < r1; k++) {
                    sb_clear(&sb);
                    put_row(&sb, &rows[k]);
                    fwrite(sb.s, 1, sb.n, f);
                    fputc('\n', f);
                }
            }
        }
        s0 = s1;
    }
    if (lastPrinted != (long)total) {
        while (li < nl && g_sym[lab[li].sym].value < total) li++;
        while (li < nl && g_sym[lab[li].sym].value == total) { fprintf(f, "%s:\n", g_sym[lab[li].sym].name); li++; }
    }

    /* Symbols section: labels by address, then equ constants by value */
    fprintf(f, "\nSymbols:\n--------\n");
    for (i = 0; i < g_nsym; i++) if (g_sym[i].kind == SYM_LABEL) VEC_PUSH(idx, nidx, capidx, i);
    if (nidx > 1) qsort(idx, (size_t)nidx, sizeof(int), cmp_sym_value_name);
    for (i = 0; i < nidx; i++)
        fprintf(f, "%-32s $%04X %s %s\n", g_sym[idx[i]].name, (unsigned)g_sym[idx[i]].value, "label", g_sym[idx[i]].used ? "USED" : "UNUSED");
    nidx = 0;
    for (i = 0; i < g_nsym; i++) if (g_sym[i].kind == SYM_EQU) VEC_PUSH(idx, nidx, capidx, i);
    if (nidx > 1) qsort(idx, (size_t)nidx, sizeof(int), cmp_sym_value_name);
    for (i = 0; i < nidx; i++)
        fprintf(f, "%-32s $%04X %s %s\n", g_sym[idx[i]].name, (unsigned)g_sym[idx[i]].value, "equ", g_sym[idx[i]].used ? "USED" : "UNUSED");
    free(idx);
    free(first);
    free(lab);
    free(sb.s);
    fclose(f);
    return 1;
}

/* ------------------------------------------------------------------------- */
/* Assemble                                                                   */
/* ------------------------------------------------------------------------- */

/*
 * ws_tokens -- split on whitespace (RemoveEmptyEntries), at most max tokens kept; the count may reach max.
 *   In: text, output spans, max.  Out: number of tokens found (stops counting at max).  Clobbers: out[].
 */
static int ws_tokens(const char *s, Span *out, int max) {
    int n = 0;
    const char *p = s;
    while (n < max) {
        const char *b;
        while (*p && is_ws((unsigned char)*p)) p++;
        if (!*p) break;
        b = p;
        while (*p && !is_ws((unsigned char)*p)) p++;
        out[n].p = b; out[n].n = (size_t)(p - b);
        n++;
    }
    return n;
}

/*
 * starts_with_ci -- does s begin with prefix, ignoring ASCII case?
 *   In: two C strings.  Out: 1 if so.  Clobbers: nothing.
 */
static int starts_with_ci(const char *s, const char *prefix) {
    while (*prefix) {
        if (!*s || lower_c((unsigned char)*s) != lower_c((unsigned char)*prefix)) return 0;
        s++; prefix++;
    }
    return 1;
}

/*
 * preprocess_line -- remove the comment (from the first ';'), trailing blanks, and collapse every run of
 *   whitespace (leading blanks included) to one blank.
 *   In: source line.  Out: the processed copy (g_perm).  Clobbers: g_perm.
 */
static char *preprocess_line(const char *raw) {
    size_t n = strlen(raw), i, k = 0;
    const char *semi = strchr(raw, ';');
    char *out;
    int inWs = 0;
    if (semi) n = (size_t)(semi - raw);
    while (n && is_ws((unsigned char)raw[n - 1])) n--;
    out = (char *)arena_alloc(&g_perm, n + 1);
    for (i = 0; i < n; i++) {
        if (is_ws((unsigned char)raw[i])) {
            if (!inWs) out[k++] = ' ';
            inWs = 1;
        } else { out[k++] = raw[i]; inWs = 0; }
    }
    out[k] = '\0';
    return out;
}

/*
 * ends_with_colon / label checks -- helpers for the label and equ definitions of pass 1.
 *   In: name.  Out: the offending character (0 if none) or 1/0 flags.  Clobbers: nothing.
 */
static int forbidden_char(const char *name) {
    static const char bad[] = { '-', '+', '*', '/', '>', '<', ',', '\\', '\'', '%', '.', '$' };
    size_t i;
    for (i = 0; i < sizeof bad; i++) if (strchr(name, bad[i])) return bad[i];
    return 0;
}

/*
 * assemble -- Assemble: pass 1 (read the source, labels, equ, rset, statement lengths), settle the layout and expand
 *   the macros (callhi and regs optimisations), lint, pass 4 (encode), then write <name>.lst, .bin and .txt. An
 *   error prints a message and returns without writing any file.
 *   In: source file name.  Out: none.  Clobbers: all assembler state, the console, the output files.
 */
static void assemble(const char *source) {
    Lines L;
    char **proc;
    uint32_t ptr = 0;
    int i, ok = 1;
    NatList natives;
    Row *rows = NULL;
    int nrows = 0, caprows = 0;
    uint32_t *outData = NULL;
    memset(&natives, 0, sizeof natives);
    if (!read_lines(source, &L)) {
        SBuf msg;
        memset(&msg, 0, sizeof msg);
        sb_puts(&msg, "Could not find file \""); sb_puts(&msg, source); sb_putc(&msg, '"');
        crash("System.IO.FileNotFoundException", sb_cstr(&msg));
    }
    g_nsrc = L.n;
    g_kind = (unsigned char *)xcalloc((size_t)L.n + 2, 1);
    g_optNote = (const char **)xcalloc((size_t)L.n + 2, sizeof(char *));
    g_reg = (RegLine *)xcalloc((size_t)L.n + 2, sizeof(RegLine));
    proc = (char **)xcalloc((size_t)L.n + 1, sizeof(char *));
    for (i = 0; i < L.n; i++) proc[i] = preprocess_line(L.line[i]);

    sym_add("dob", 2, SYM_BUILTIN);
    sym_add("dia", 3, SYM_BUILTIN);
    sym_add("dib", 4, SYM_BUILTIN);
    sym_add("mar", 1, SYM_BUILTIN);
    sym_add("dr", 0, SYM_BUILTIN);
    sym_add("zf", 8, SYM_BUILTIN);
    sym_add("cf", 9, SYM_BUILTIN);

    say("Pass 1");
    for (i = 0; i < L.n && ok; i++) {
        char *line = proc[i];
        int lineNum = i + 1;
        const char *ln;
        if (!line[0]) continue;
        ln = line;
        while (is_ws((unsigned char)*ln)) ln++;
        if (eq_ci(ln, "end")) break;
        if (line[0] == '\t' || line[0] == ' ') {
            /* instruction */
            /* rset directive: needs the original-case text (strings), so it is handled before lower-casing */
            if (starts_with_ci(ln, "rset ") || eq_ci(ln, "rset")) {
                const char **gen = NULL;
                int ngen = 0, g;
                char *argText = trim_dup(&g_perm, ln + 4, strlen(ln + 4));
                if (!expand_rset(argText, lineNum, &gen, &ngen)) { ok = 0; break; }
                VEC_PUSH(g_rsetstarts, g_nrsetstarts, g_caprsetstarts, g_nlines);
                for (g = 0; g < ngen; g++) add_instruction(gen[g], lineNum, &ptr);
                g_kind[lineNum] = KIND_RSET;
                free((void *)gen);
                continue;
            }
            {
                char *lc = arena_str(&g_perm, ln);
                size_t k;
                for (k = 0; lc[k]; k++) lc[k] = (char)lower_c((unsigned char)lc[k]);
                add_instruction(lc, lineNum, &ptr);
            }
        } else {
            /* label or equ */
            char *lc = arena_str(&g_perm, line);
            size_t k, ll;
            const char *name = NULL, *equTok = NULL;
            uint32_t val = 0;
            int isLabel = 0, bad;
            for (k = 0; lc[k]; k++) lc[k] = (char)lower_c((unsigned char)lc[k]);
            if (strchr(lc, ' ')) {
                Span tk[4];
                int nt = ws_tokens(lc, tk, 4);
                if (nt != 3 || !span_is(tk[1].p, tk[1].n, "equ")) {
                    printf("Error on line %d: Not an instruction, label or symbol definition.\n", lineNum);
                    ok = 0; break;
                }
                name = arena_strn(&g_perm, tk[0].p, tk[0].n);
                equTok = arena_strn(&g_perm, tk[2].p, tk[2].n);
                if (!parse_instr_arg(equTok, strlen(equTok), &val)) {
                    printf("Error on line %d: Parse error on symbol value: not a number.\n", lineNum);
                    ok = 0; break;
                }
            } else if ((ll = strlen(lc)) > 0 && lc[ll - 1] == ':') {
                lc[ll - 1] = '\0';
                if (strchr(lc, ' ') || strchr(lc, '\t') || lc[0] == '\0') {
                    printf("Error on line %d: Label name cannot contain spaces or be empty.\n", lineNum);
                    ok = 0; break;
                }
                name = lc;
                val = ptr;
                isLabel = 1;
            } else {
                printf("Error on line %d: Not an instruction, label or symbol definition.\n", lineNum);
                ok = 0; break;
            }
            bad = forbidden_char(name);
            if (bad) {
                printf("Error on line %d: Forbidden character '%c' in label/symbol name.\n", lineNum, bad);
                ok = 0; break;
            }
            if ((name[0] >= '0' && name[0] <= '9') || name[0] == '.' || name[0] == '$') {
                printf("Error on line %d: Forbidden label/symbol name.\n", lineNum);
                ok = 0; break;
            }
            if (is_reserved(name)) {
                printf("Error on line %d: Reserved label/symbol name.\n", lineNum);
                ok = 0; break;
            }
            if (sym_find(name, strlen(name)) >= 0) {
                printf("Error on line %d: Redefinition of symbol %s\n", lineNum, name);
                ok = 0; break;
            }
            {
                int si = sym_add(name, val, isLabel ? SYM_LABEL : SYM_EQU);
                if (isLabel) {
                    LabelDef d;
                    d.sym = si; d.stmt = g_nlines;
                    g_sym[si].stmt = g_nlines;
                    g_sym[si].addr_dep = 1;
                    VEC_PUSH(g_labeldefs, g_nlabeldefs, g_caplabeldefs, d);
                } else {
                    int ti = sym_find(equTok, strlen(equTok));
                    if (ti >= 0 && g_sym[ti].kind == SYM_LABEL) {
                        EquDep d;
                        d.sym = si; d.target = ti;
                        g_sym[si].addr_dep = 1;
                        VEC_PUSH(g_equdeps, g_nequdeps, g_capequdeps, d);
                    }
                }
            }
        }
    }
    if (!ok) goto out;

    g_rsetflag = (unsigned char *)xcalloc((size_t)g_nlines + 2, 1);
    g_labelflag = (unsigned char *)xcalloc((size_t)g_nlines + 2, 1);
    g_seen = (int *)xcalloc((size_t)g_nlines + 2, sizeof(int));
    for (i = 0; i < g_nrsetstarts; i++) g_rsetflag[g_rsetstarts[i]] = 1;
    for (i = 0; i < g_nlabeldefs; i++) g_labelflag[g_labeldefs[i].stmt] = 1;

    /* Pass 1b..3: settle the layout, expand the macros, optimise (callhi, regs) */
    if (!settle(&natives)) goto out;
    if (g_lint) {
        int lw = lint_rr(&natives);
        if (lw > 0) printf("Warning: %d statement(s) assume RR=1 without setting it (switch the check off with -nolint).\n", lw);
    }

    say("Pass 4");
    /* Actually assemble the code */
    outData = (uint32_t *)xmalloc((size_t)(MAX_ROM + 1) * sizeof(uint32_t));
    ptr = 0;
    for (i = 0; i < natives.n; i++) {
        const NatLine *c = &natives.v[i];
        uint32_t instr = 0, arg = 0;
        Row r;
        if (c->nparts > 2) {
            printf("Error on line %d: Expected no more than two arguments to instruction\n", c->lineNum);
            goto out;
        }
        if (c->nparts == 2) {
            if (!parse_instr_arg(c->a1, strlen(c->a1), &arg)) {
                printf("Error on line %d: Invalid expression \"%s\".\n", c->lineNum, c->a1);
                goto out;
            }
            if (arg > 15) {
                printf("Error on line %d: Value overflow in expression \"%s\" (%u).\n", c->lineNum, c->a1, (unsigned)arg);
                goto out;
            }
        }
        {
            static const char *const mnems[16] = { "nopo", "ld", "ldc", "and", "andc", "or", "orc", "xnor", "sto", "stoc", "ien", "oen", "jmp", "rtn", "skz", "nopf" };
            int m;
            for (m = 0; m < 16; m++) if (!strcmp(c->mn, mnems[m])) { instr = (uint32_t)m; break; }
            if (m == 16) {
                printf("Error on line %d: Invalid instruction \"%s\".\n", c->lineNum, c->mn);
                goto out;
            }
        }
        if (ptr >= MAX_ROM) crash("System.IndexOutOfRangeException", "Index was outside the bounds of the array.");
        outData[ptr] = (arg << 4) | instr;
        ptr++;
        r.addr = ptr - 1; r.byte = outData[ptr - 1]; r.mnem = c->mn; r.arg = c->nparts == 2 ? (int)arg : -1;
        VEC_PUSH(rows, nrows, caprows, r);
    }
    {
        char *pre;
        char *path;
        const char *dot = strrchr(source, '.');
        size_t pl = dot ? (size_t)(dot - source) : 0;
        FILE *f;
        pre = (char *)xmalloc(pl + 8);
        memcpy(pre, source, pl);

        memcpy(pre + pl, ".lst", 5);
        path = pre;
        if (!write_listing(path, source, L.line, L.n, &natives, rows, ptr)) {
            SBuf msg;
            memset(&msg, 0, sizeof msg);
            sb_puts(&msg, "Could not write file \""); sb_puts(&msg, path); sb_putc(&msg, '"');
            crash("System.IO.IOException", sb_cstr(&msg));
        }
        memcpy(pre + pl, ".bin", 5);
        f = fopen(path, "wb");
        if (!f) {
            SBuf msg;
            memset(&msg, 0, sizeof msg);
            sb_puts(&msg, "Could not write file \""); sb_puts(&msg, path); sb_putc(&msg, '"');
            crash("System.IO.IOException", sb_cstr(&msg));
        }
        for (i = 0; i < (int)ptr; i++) fputc((int)(outData[i] & 0xFFu), f);
        fclose(f);
        memcpy(pre + pl, ".txt", 5);
        f = fopen(path, "w");
        if (!f) {
            SBuf msg;
            memset(&msg, 0, sizeof msg);
            sb_puts(&msg, "Could not write file \""); sb_puts(&msg, path); sb_putc(&msg, '"');
            crash("System.IO.IOException", sb_cstr(&msg));
        }
        for (i = 0; i < (int)ptr; i++) fprintf(f, "%02X\n", (unsigned)(outData[i] & 0xFFu));
        fprintf(f, " \n");
        fclose(f);
        free(pre);
    }
out:
    free(outData);
    free(rows);
    natlist_free(&natives);
    free(proc);
    free(L.line);
    free(L.buf);
}

/* ------------------------------------------------------------------------- */
/* Command line                                                               */
/* ------------------------------------------------------------------------- */

/*
 * usage -- print the option summary (-help).
 *   In: none.  Out: none.  Clobbers: stdout.
 */
static void usage(void) {
    say("Usage: asm14500 [options] source.asm   (run in the folder that holds macros.txt)");
    say("  -verbose   the listing expands every macro into its native instructions and lists what the optimiser removed");
    say("  -noopt     no assembler optimisation at all (default: callhi, regs and dr are on)");
    say("  -nocallhi  no callhi (a call / calls skips the high-byte store when it already holds the right high byte)");
    say("  -noregs    no register optimiser (redundant ld 0, partial or rtn-assisted mar loads)");
    say("  -nortn     the register optimiser does not use rtn to clear mar");
    say("  -nodr      no partial dr loads (dr is tracked; a load shifts in only the bits that change)");
    say("  -nolint    no warnings for sti / ldi dob that assume RR=1 without setting it");
    say("  Writes <source>.bin, .txt (hex bytes) and .lst (listing).");
}

/*
 * match_opt -- does the argument equal -name or --name?
 *   In: argument, option name without dashes.  Out: 1 on match.  Clobbers: nothing.
 */
static int match_opt(const char *a, const char *name) {
    if (a[0] != '-') return 0;
    if (!strcmp(a + 1, name)) return 1;
    return a[1] == '-' && !strcmp(a + 2, name);
}

/*
 * main -- parse the options (in order, like the C# Main), load macros.txt and assemble the one source file.
 *   In: command line.  Out: exit status 0 (also after assembly errors), 1 for command line errors.
 *   Clobbers: option flags, all assembler state.
 */
int main(int argc, char **argv) {
    const char *src = NULL;
    int i;
    for (i = 1; i < argc; i++) {
        const char *a = argv[i];
        if (match_opt(a, "verbose")) g_verbose = 1;
        else if (match_opt(a, "noopt")) g_optimise = 0;
        else if (match_opt(a, "nocallhi")) g_optCallhi = 0;
        else if (match_opt(a, "noregs")) g_optRegs = 0;
        else if (match_opt(a, "nortn")) g_optRtn = 0;
        else if (match_opt(a, "nodr")) g_optDr = 0;
        else if (match_opt(a, "nolint")) g_lint = 0;
        else if (!strcmp(a, "-help") || !strcmp(a, "-h") || !strcmp(a, "--help")) {
            usage();
            return 0;
        } else if (a[0] == '-') {
            printf("Error: Unknown option %s (try -help)\n", a);
            return 1;
        } else if (src == NULL) src = a;
        else {
            printf("Error: Only one input file allowed\n");
            return 1;
        }
    }
    if (src == NULL) {
        printf("Error: Must specify an input file\n");
        return 1;
    }
    load_macros();
    if (!check_macros()) return 1;
    assemble(src);
    return 0;
}
