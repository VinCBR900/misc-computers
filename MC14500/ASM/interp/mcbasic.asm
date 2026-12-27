; Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
; mcbasic.asm -- v1.7
; MC14500 Tiny BASIC. Assemble from the ASM directory:
;     asm14500 interp/mcbasic.asm        (the C assembler, ASM/asm14500.c; the ROM is interp/mcbasic.bin,
;                                         the listing interp/mcbasic.lst)
;
; Ported from  PicoBASIC6502 v2.1
; https://github.com/VinCBR900/65c02-Tiny-BASIC
; 
; Usage: serial terminal on the UART (UART_rx = I/O 10). After reset it prints
; the banner "MC14500 pBASIC V1.7" and then the prompt "> ".
; A line is echoed as typed (CR ends it; the buffer holds 40 characters, extra
; ones are ignored; no backspace). A line starting with a number is stored in
; the program (see below); any other line is executed at once. Statements are
; recognised as in pBASIC (the SECOND character decides: not a letter A-Z
; means implicit assignment to the variable named by the first char; a letter
; means a keyword matched by its first letter only, the rest of the word is
; skipped):
;     A=<expr>              assignment, no LET keyword
;     PRINT item[;item...]  item = "text" or <expr>; a trailing ';' suppresses
;                           the final newline
;     WR <expr>             write the low byte of <expr> as one character
;     ASK <var>             read a line from the terminal (echoed, no prompt:
;                           PRINT one first, ending with ';') and store the
;                           value of that line, read as an <expr>, in <var>
;     IF <expr> <stmt>      run <stmt> if <expr> is not 0 (no THEN; nests)
;     GOTO <expr>           continue at that line number (also at the prompt:
;                           the program runs from that line)
;     RUN                   run the program from its first line
;     END                   stop the program
;     NEW                   erase the program (variables are kept)
;     LIST                  print the program, then end the run (like END)
;
; <expr>: decimal numbers, variables A-Z, one unary minus, parentheses (5
; deep), binary + - * / = < strictly left to right (no precedence); = and <
; yield -1 (true) or 0; < is a signed compare; / truncates toward zero.
; Values are signed 16-bit and wrap. Errors print "!c" on their own line
; (and stop a run): 0 syntax or bad expression, 1 undefined line, 2 division
; by zero, 3 program memory full, 4 bad variable name, 5 line-editing error.
; An expression stops at its first error.
;
; Program store: pages 1-7 of RAM ($0100-$07FF, 1,792 bytes), lines stored as
; typed: <number lo> <number hi> <L> <text with leading spaces removed> <CR>, where
; L = text length + 2 is the distance from the L byte to the next line's header
; (v1.4: GOTO hops from line to line instead of scanning every character; a line
; costs its text + 4 bytes).
; Typing "<number>" alone deletes that line. A typed line is accepted only if
; its number is greater than every stored number (appended) or equal to the
; LAST stored number (replaced); anything else gives !5 (as in pBASIC, so no
; sorting or moving is ever needed).
;
; KNOWN LIMITATIONS (keep in step with the code):
;   - 16-bit signed integers, no overflow detection; literals wrap mod 65536.
;   - Operators = + - * / < and one unary minus only, strictly left to right
;     (2+3*4 is 20, use 2+(3*4)); parentheses nest 5 deep (!0 beyond that or
;     if unbalanced); no > (write B<A for A>B). * wraps like
;     + and - (low 16 bits); -32768 / -1 gives -32768.
;   - Line numbers are 0..32767 (!5 otherwise). Lines can only be appended
;     or the last line replaced/deleted (!5 otherwise); to change an earlier
;     line, retype from it onwards or NEW. A full store gives !3 and the
;     line being entered is lost (a replaced last line is deleted).
;   - GOTO needs a line number (any expression) that exists exactly (!1);
;     it searches from the first line, hopping from line to line by the L byte
;     (about 3,900 clocks per stored line passed, against about 25,600 for
;     N=N+1), but starts at the previous GOTO's target when the new
;     one is not lower, so a loop's back-edge is found at once; NEW, any edit
;     and reset forget that target. No GOSUB/FOR.
;     A running program cannot be interrupted (reset).
;   - ASK is the INPUT statement (the word INPUT would run IF). It prints no
;     prompt; the line typed (at most 40 characters) is echoed and read as an
;     expression, so "12", "-5", "A+1" are all fine. A bad line (!0, or !2 for
;     a division by zero) leaves the variable unchanged and stops a run;
;     "ASK" without a letter after it is !4 and reads nothing.
;   - Keywords are matched by first letter only: "REM" or "RESET" would run the
;     program, "NOP" is NEW; there is no REM. Variables survive RUN and NEW.
;   - Variables A-Z, one letter; keywords matched by first letter only and
;     letters must be upper case (except inside PRINT strings).
;   - 40-character input line, no editing keys, no input buffering: the
;     terminal must send characters slowly enough for the echo to finish.
;   - LIST prints the line number then one space, then the stored text. It does
;     not save the interpreter pointer (that saves 148 bytes): when it is the
;     statement of a running program ("IF A LIST", or a line of the program) the
;     program stops after the listing, as with END; it cannot be used to list
;     part-way through a run.
;   - Serial timing constants are uncalibrated placeholders.
;   - The banner text is a literal in the `rset` line before `main:` (ROM cannot
;     be read as data): change the version in BOTH the header and the banner.
;     It is staged in IBUF (84..103) once, before the first prompt
;     and printed by entering the PRINT string loop (pr_str) directly.
;
; Page-0 map (approved): 0-7 T0-T3 scratch words (lo,hi); 8-9 IP; 10-11 PE
; (program end); 12-13 LP (saved pointer); 14-30 misc scratch (30 = PDEP,
; parenthesis depth); 32-83 VARS A-Z;
; 84-124 IBUF; 125-199 return slots (24 cells, see the equ block; the rest of the range is
; spare); 149 PTMP; 150-153 GOTO hint; 200-249 stack (parenthesis frames only: 10 bytes a
; level, 5 levels); 250 SPADDR; 252-255 call slots.
;
; Return slots (v1.2): `call` leaves the return address in RAM[255:254], which the
; next call overwrites, so a routine that calls others used to push it on the
; software stack (`enter`/`leave`, about 440 instructions a time). A routine
; is instead entered with `calls name,H,L` (macros.txt): the return address goes
; into its own cells H (MSB) and L (LSB), the routine's single exit is `return
; H,L`, and plain call/return inside it are unaffected. Rules: (1) the routine
; must not be active twice at once. The only cycle is expr1 / getrhs / atom /
; atom0, re-entered by atom0 at a '(' : there atom0 pushes T2 and the four
; slot pairs E1 GR AT A0 on the software stack and pops them after the nested
; expr1 (10 bytes a level, 5 levels; the push and pop are inline in atom0); (2) it must not tail-jump
; into a routine that ends with a plain `return` (the address is not in
; 254/255); (3) every call site uses `calls` (a plain `call` would return
; through stale cells); (4) a new routine that calls another gets a slot pair
; (two free cells of 125-199 other than 149-153, see the equ block). The routines are listed in the history entry v1.2. A
; routine that calls nothing is a plain leaf (call/return). There is no
; `enter`/`leave` use left (push_ret and leave_ret are gone).
;
; Cold start: PE = $0100 (empty program). The demo build (tools: mk_demo.py)
; omits the two lines marked COLD (PE = $0100) so a RAM image loaded by the
; testbench (+ram=) with PE preset to the end of a showcase program survives.
;
; Size (v1.1): code size was the goal -- same language, same behaviour, no
; hardware change. Routines with a single caller are inlined, shared tails and
; tail jumps replace call/leave pairs, and the shorter *_nz / ldr1 / cpw / eqli
; macros (macros.txt, instructions.md) replace the flag-computing ones. Rules
; that now hold across the source (keep them when editing):
;   - mar caching: a bare `loda`/`lodb`/`str` uses the mar left by the previous
;     instruction; tools/marlint.py checks every such use. call/enter/return
;     and labels reached from several places forget mar.
;   - `expr` returns zf = 1 iff ERR = 0 (so callers branch without reloading
;     ERR); `put` returns zf = 1 iff the store was full. leave_ret, return and
;     the helpers in between never touch zf.
;   - fetch leaves the byte in dob as well as in RAM[CHAR] (dob survives
;     `return`, never a `call`).
;   - isletter also leaves the variable's address in RAM[VAROFF].
;
; History:
;   v0.1 -- first immediate-mode interpreter (step 7c): getline, dispatch,
;           assignment, PRINT, WR, PRT16, error codes. Routines come from the
;           validated tests (page_ptr_test, pnum_test, expr_test); the
;           interpreter is tested by transcripts (interp_test.py).
;   v0.2 -- program store and line editor (append / replace last / delete),
;           RUN, GOTO, IF, END, NEW, LIST; errors !1 !3 !5; JUMP flag
;           protocol between statements and the run loop; main routes lines
;           that start with a digit to the editor.
;   v0.3 -- operators * / < (shift-and-add multiply, restoring divide, signed
;           compare), error 2, an expression stops at its first error.
;   v0.4 -- parentheses (nest 5 deep): expr = clear ERR + expr1; atom0 saves
;           the pending left operand T2 on the software stack around the
;           nested expr1 (popw).
;   v0.5 -- ASK <var> (pBASIC's INPUT): getline into IBUF, then the line is
;           evaluated by expr and stored like an assignment (stmt_ask).
;   v1.0 -- release label only (no code change from v0.5): functionally
;           equivalent to pBASIC65c02 (all its statements and operators,
;           plus errors !0 and !3, a 40-character line limit, parentheses).
;   v1.1 -- code-size refactor (behaviour unchanged, verified by the 22 regress
;           tests plus macro_size_test and a v1.0-vs-v1.1 fuzz): see "Size"
;           above. IF now loops inside dispatch instead of recursing.
;           Reset also prints the banner "MC14500 pBASIC V1.1": the statement
;           PR"<text> is staged in IBUF with one ldmi per character and run
;           through dispatch, so the PRINT string loop (pr_str) prints it
;           (+501 bytes; `ldmi IOCH,c` + `call putc` per character would cost 1,362).
;   v1.2 -- speed (clock counts from the demo build, reset to idle, C simulator):
;           1. private return slots. A routine that cannot be re-entered
;           (skipsp pnum findline crlf getline prdig prt16 dispatch) is called
;           with `calls name,H,L`, which writes the return address straight
;           into that routine's own two page-0 cells, and ends with `return
;           H,L`: no enter/leave, push_ret or leave_ret (about 440 instructions
;           per call). See "Return slots".
;           2. skipeol and add16 are leaves with fetch/incip and neg16/sub16
;           inlined (contributed version; they call nothing, so they use plain
;           call/return and end with `jmp ret_common`): +350 bytes, loop
;           benchmark -6.5%, Mandelbrot point -12.0%. add16 then uses the
;           add_nz / adc_nz chain directly instead of neg16 + sub16 (same size
;           chain, no negation): -136 bytes, loop -3.0%, Mandelbrot -2.4%.
;           3. '*' is LSB first with early exit (the loop ends when no
;           multiplier bits are left; a negative multiplier is negated and the
;           product negated back): the Mandelbrot point -12.5%. New macros
;           lsr_nz / rrc_nz (no zero flag).
;           4. the parenthesis cycle (expr1 getrhs atom atom0) uses slots too:
;           it saves its slots and T2 on the stack only when a '(' re-enters
;           it (par_save / par_rest, +1,073 bytes net after removing push_ret,
;           leave_ret and the enter/leave pairs): loop benchmark -13.9%,
;           Mandelbrot point -10.8%.
;           5. The banner is printed by entering pr_str directly (`calls
;           pr_str,DSPH,DSPL`, IP = IBUF+3): the `PR"` staging is gone, -54
;           bytes. The banner now says V1.2.
;           Total versus v1.1 (18,991 bytes): 20,337 bytes (+7.1%); loop
;           benchmark -41.0%, Mandelbrot point -46.9% (see BASIC/speed_report.md).
;   v1.3 -- the banner is staged with the assembler's `rset` directive
;           (contributed, asm v1.1) instead of 20 ldmi: 22 cells (the text, its CR
;           and IP) in 208 bytes instead of 396, which also drops the `PR"` prefix
;           cells; text at IBUF (84..103), IP = IBUF, found cheapest of the start
;           addresses 84..105. -188 bytes, 20,149 in all; no other change. The
;           banner says V1.3 so that a ROM that differs from v1.2 can be told apart.
;   v1.4 -- speed pass 4 (ROM 20,149 -> 23,059 bytes, +2,910; the loop benchmark runs
;           43% fewer clocks, the Mandelbrot point 54% fewer, a loop placed after 20
;           lines 72% fewer; output identical, tools/regress.sh 26/26). The Verilog
;           is unchanged. Banner V1.4.
;           1. Division: common factors of two of divisor and dividend are stripped
;              (x/64 needs no loop), the dividend is normalised (leading zeros are
;              skipped), then the unchanged restoring loop runs on what is left
;              (-15% on the Mandelbrot point, +530 bytes).
;           2. skipeol fetches without storing CHAR; incip, skipsp and skipeol touch
;              IP's high byte only when the low byte wraps; skipsp inlines its fetch
;              and incip (-12%, +80 bytes).
;           3. Stored lines are [number lo, number hi, L, text, CR] with L = text
;              length + 2: findline hops from line to line (about 960 instructions a
;              line instead of 4,000; fetch, incip, ipispe and sub16 are inlined, the
;              compare is wanted - stored - 1 so that the common "stored is lower"
;              case needs no zero test). The editor computes and stores L (header
;              written by a loop), LIST skips it, the run loop skips the 3-byte
;              header with an inline IP+3. interp_test.py v1.11 models the format
;              (a line costs len + 4 bytes; oom set re-derived).
;           4. GOTO hint: the line number and header address of the last GOTO target
;              (page 0 cells 150-153: the last free cells) are where findline starts
;              when the wanted line is not lower, so a loop's back-edge costs no scan;
;              start, NEW and any edit clear it (HPHI = 0). A loop placed after 20
;              lines runs 35% faster for it, the Mandelbrot point 5% (+467 bytes).
;           5. pnum takes the first digit from DIGIT (the callers have just tested
;              it), inlines fetch, isdigit, the shifts and incip and adds a digit with
;              an 8-bit add (shl16 is gone). atom0 no longer calls skipsp (atom does,
;              also after a unary minus) and inlines isdigit and isletter; getrhs and
;              the variable load inline incip. Together -45% on the Mandelbrot point
;              for +1,400 bytes: each call/return pair costs 103 instructions, and
;              the parser makes about 2,000 of them.

;   v1.5 -- size pass 5 (ROM 23,059 -> 22,375 bytes, -684 = -3.0%; the loop benchmark
;           runs 2.3% fewer clocks, the Mandelbrot point 1.8%, a loop after 20 lines
;           2.0%, the showcase up to one Mandelbrot row 1.6%; output identical,
;           tools/regress.sh 27/27, no behaviour change). The Verilog is unchanged.
;           Banner V1.5. Cheap speed first (+27 bytes), then size off the hot path:
;           1. dispatch compares keywords in the order P I G W A E R N L and the
;              operator chain runs + < * / - = (measured frequencies; 0 bytes).
;              ex_lp tests bit 5 of CHAR with six "ld dia" reads: it is set for every
;              operator, clear for CR and letters, which skip the six compares
;              (+27 bytes, loop -1.6%, Mandelbrot -0.5%).
;           2. Two conditional jumps in a row to one target share one "ldi dr"
;              (ipispe, findline, ex_eq, the multiply and divide loops; -96 bytes).
;           3. par_save / par_rest are inlined into at_par and isdigit into main
;              (one caller each; -240 bytes together with prt16 setting T3HI once;
;              at_par saves 240 instructions per "(", Mandelbrot -0.8%).
;           4. ldmi X,K followed by the same constant is a "str" (-24 bytes); IDX is
;              the absolute IBUF address of the next character, not an index
;              (-61); ipispe has one exit (-17); a dead jump is gone and atom0's
;              error tail serves the "missing )" path too (-52); * and / share the
;              sign-fix tail (-109); pnum is entered through the incip that consumes
;              its first digit (-114 bytes, +17 instructions per number, loop +0.2%).

;   v1.6 -- size and speed pass 6 (ROM 22,375 -> 19,988 bytes, -2,387 = -10.7%; the loop
;           benchmark runs 9.3% fewer clocks, the Mandelbrot point 8.4%, a loop after 20
;           lines 9.3%, the showcase up to one Mandelbrot row 8.1%; output identical,
;           tools/regress.sh 28/28). The Verilog is unchanged. Banner V1.6.
;           1. The assembler (asm14500 v1.0): "callhi" drops the high-byte half of a call
;              whose RAM[255] already holds the right value, "regs" drops redundant
;              "ld 0"/"ldc 0" and shifts only the changed bits of a mar load, and the
;              "call" macro loads the low block first (-1,811 bytes together, 0 changes
;              to this source; see ASM/instructions.md).
;           2. The return-slot cells (equ block) were reassigned so that the high/low
;              address bytes of a slot differ in few bits (-377 bytes).
;           3. LIST no longer saves and restores the interpreter pointer (-148 bytes and
;              the loop exits through dsp_stop). KNOWN LIMITATION: a LIST that runs as
;              a statement of a program ends the run like END.
;           4. Fall-throughs instead of jumps (-51 bytes, the hottest path first):
;              dsp_sv falls into dispatch_ret, isletter into ret_common, put into
;              incip and atom0's variable path into atom0_ret (the number and "(" paths
;              and the error tail jump). LIST into END's dsp_stop gains nothing (the
;              loop test needs its own jump either way) and a skipped block of at least
;              36 bytes leaves no room for the one-instruction "skz" skip or an "oen"
;              gated block (only sto/stoc are gated; str, nopo, jmp are not).
;
;   v1.7 -- assembler pass (ROM 19,988 -> 19,668 bytes, -320 = -1.6%; the loop benchmark runs
;           0.9% fewer clocks, the Mandelbrot point 0.9%, the showcase row 0.8%; output identical,
;           tools/regress.sh 29/29). The only change to this source is the banner V1.7. The
;           Verilog is unchanged.
;           1. asm14500 v1.1 "dr": an "ldi dr,X" is assembled as only the shifts that change the
;              jump register (it is a 16-bit shift register; DR is known after reset, after
;              "ldi dr" and at the instruction after a jmp / call return), 15 -> 1..14 stores,
;              or none when DR already holds X (-nodr assembles to 19,938 bytes: -270).
;           2. asm14500 v1.1 "callslo": a "calls X,H,L" whose slot cell RAM[H] already holds the
;              right high byte (same straight line, same 256-byte page, no callee that can
;              rewrite the cell) skips the high-byte store (3 of 50 sites; the others are
;              recursive slots or are separated by labels or a page boundary).
;           (Measured and not done: at_par copy loops: -571 bytes, but the Mandelbrot point
;           +12.4% clocks, the showcase row +8.1%; decimal printing is untouched.)

T0LO equ 0
T0HI equ 1
T1LO equ 2
T1HI equ 3
T2LO equ 4
T2HI equ 5
T3LO equ 6
T3HI equ 7
IPLO equ 8
IPHI equ 9
PELO equ 10
PEHI equ 11
LPLO equ 12
LPHI equ 13
CHAR equ 14
DIGIT equ 15
ERR equ 16
VAROFF equ 17
IOCH equ 18
IDX equ 19            ; getline: address in IBUF of the next character (84..124)
LZ equ 20
FORCE equ 21
TMP equ 22
FIRST equ 23
VSAVE equ 24
JUMP equ 25
BODY equ 26
FLN equ 27
MDSGN equ 28
MDCNT equ 29
PDEP equ 30
VARS equ 32
VAREND equ 84
IBUF equ 84
SPADDR equ 250
; private return slots (page 0): MSB, LSB of the return address of each routine. The cells
; are not adjacent pairs: they were chosen (local search with the real assembler, v1.6) so
; that the mar loads of neighbouring slot accesses differ in few bits and the assembler's
; regs optimiser can shorten them; any free cell of 125-199 (except 149-153) would work.
SKSPH equ 128
SKSPL equ 192
PNUMH equ 141
PNUML equ 198
FNDLH equ 130
FNDLL equ 193
CRLFH equ 136
CRLFL equ 196
GETLH equ 125
GETLL equ 190
PRDGH equ 144
PRDGL equ 164
PR16H equ 142
PR16L equ 199
DSPH equ 133
DSPL equ 194
; the recursive group's slots (saved and restored around a '(' by atom0)
E1H equ 160
E1L equ 168
GRH equ 176
GRL equ 172
ATH equ 162
ATL equ 186
A0H equ 138
A0L equ 197
PTMP equ 149          ; scratch pointer of atom0's parenthesis push and pop
; GOTO hint (v1.4): the line number and header address of the last GOTO target, so a
; loop's back-edge need not scan the program from the top (HPHI = 0: no hint)
HNLO equ 150
HNHI equ 151
HPLO equ 152
HPHI equ 153

start:
	setup
	page 0
	ldmi SPADDR,250
	ldmi ERR,0
	str HPHI             ; no GOTO hint
	ldmi VAROFF,VARS     ; clear the variables: zero RAM[VARS..VAREND-1]
cv_lp:
	loda VAROFF
	ldr mar,dia          ; mar = pointer
	ldi rr,1             ; ldi dob needs RR=1; ldr mar leaves RR = last address bit
	ldi dob,0
	str                  ; RAM[pointer] = 0
	loda VAROFF
	inc_nz dia
	str                  ; pointer + 1 (mar is still VAROFF)
	loda
	eqli dia,VAREND
	jnz cv_lp
	ldmi PELO,0          ; COLD: PE = $0100, empty program (the demo build removes
	ldmi PEHI,1          ; COLD: both COLD lines)

; banner -- printed once after reset (the demo build prints it too). ROM cannot be
; read as data, so the text and its CR are written into IBUF by `rset` (an assembler
; directive, see ASM/instructions.md: it stores the cells in the order that needs the
; fewest shift-register bits, 208 bytes for these 22 cells against 396 for ldmi) and
; printed by PRINT's string loop (pr_str), entered directly with IP at the first
; character: the missing closing quote ends the string at the CR, and the loop's
; exit (pr_nl) prints CR LF and leaves through dispatch's `return DSPH,DSPL`,
; which is why pr_str is entered with `calls ...,DSPH,DSPL` (a plain call would
; return through stale cells). IBUF is free until getline fills it. rset needs
; IEN = OEN = 1 (after `setup`), writes the current page (0) and clobbers RR, mar
; and dob. Keep the text in step with the version in the header.
	rset IPLO=IBUF, IPHI=0, IBUF="MC14500 pBASIC V1.7\r"
	calls pr_str,DSPH,DSPL

; main -- the read-eval loop; falls through the editor, run loop and error
; report (all inlined here, each had a single caller). Never returns.
main:
	ldmi IOCH,0x3E       ; '>'
	call putc
	ldmi IOCH,0x20       ; ' '
	call putc
	calls getline,GETLH,GETLL         ; IBUF = the line, IP = IBUF
	calls skipsp,SKSPH,SKSPL
	loda CHAR            ; isdigit, inlined (one caller): DIGIT = CHAR xor '0', cf = 0 iff < 10
	xri_nz dia,0x30
	tfr dia,DIGIT
	sui_nz dia,10
	jnc m_edit           ; cf = 0: a digit, numbered line: program editor
	ldmi JUMP,0
	calls dispatch,DSPH,DSPL
	loda JUMP
	eqli dia,0
	jz m_chk
rl_top:                  ; run loop (GOTO/RUN/END/NEW at the prompt: IP is set)
	call ipispe
	jc m_chk             ; end of the program
	loda IPLO            ; IP + 3: skip the 3-byte header (number, L)
	adi_nz dia,3
	str
	jnc rl_hd
	loda IPHI
	inc_nz dia           ; (cf is 1 here)
	str
rl_hd:
	ldmi JUMP,0
	calls dispatch,DSPH,DSPL
	loda ERR
	eqli dia,0
	jnz m_chk
	loda JUMP
	eqli dia,0
	jnz rl_top           ; IP already at the target header
	call skipeol
	jmp rl_top

; editor: a typed line that starts with a number: IP at the first digit (in
; IBUF). Number > all stored: append. Number == the last stored line: replace
; it. Empty text: delete (last line only). Otherwise !5.
m_edit:
	calls pnum,PNUMH,PNUML            ; T0 = line number
	loda T0HI
	lsl_nz dia           ; cf = bit 15
	jc ed_e5             ; number above 32767
	calls skipsp,SKSPH,SKSPL
	loda IPLO
	cpy dia
	str BODY             ; BODY = IBUF address of the first text character
	calls findline,FNDLH,FNDLL        ; T1 = the line number (kept)
	loda FLN
	eqli dia,0
	jz ed_wr             ; none >= : append at PE
	loda
	eqli dia,1
	jnz ed_e5            ; a greater line exists: out of order
	cpw IPLO,IPHI,LPLO,LPHI   ; equal: legal only for the LAST line
	call incip
	call incip
	call incip
	call skipeol
	call ipispe
	jnc ed_e5            ; not the last line
	cpw LPLO,LPHI,IPLO,IPHI   ; IP = start of the last line
ed_wr:
	ldmi HPHI,0          ; the program changes: no GOTO hint
	cpw IPLO,IPHI,PELO,PEHI   ; PE = start of the new line (old last line gone)
	loda BODY
	ldr mar,dia
	loda
	eqli dia,0x0D
	jz m_chk             ; empty text: deleted
	loda IDX             ; L = text length + 2 = IDX - BODY + 2 (IDX = address of the CR)
	adi_nz dia,2
	tfr dia,TMP
	lodb BODY
	sub_nz
	str T2LO
	ldmi TMP,T1LO        ; store the header: cells T1LO, T1HI, T2LO = number lo, hi, L
ed_hd:
	loda TMP
	ldr mar,dia
	loda
	cpy dia
	str CHAR
	call put
	jz m_chk             ; store full (ERR '3')
	loda TMP
	inc_nz dia
	str
	loda
	eqli dia,5           ; T2LO + 1
	jnz ed_hd
ed_cp:
	loda BODY
	ldr mar,dia
	loda
	cpy dia
	str CHAR             ; CHAR = the next body character
	call put
	jz m_chk
	loda CHAR
	eqli dia,0x0D
	jz ed_done
	loda BODY
	inc_nz dia
	str
	jmp ed_cp
ed_done:
	cpw IPLO,IPHI,PELO,PEHI   ; PE = end of the new line
	jmp m_chk
ed_e5:
	ldmi ERR,0x35

; error report: if RAM[ERR] != 0 print CR LF "!" code CR LF, clear ERR.
m_chk:
	loda ERR
	eqli dia,0
	jz main              ; no error
	calls crlf,CRLFH,CRLFL
	ldmi IOCH,0x21       ; '!'
	call putc
	loda ERR
	call putd
	calls crlf,CRLFH,CRLFL
	ldmi ERR,0
	jmp main

; putc / putd -- leaf. Transmits a byte: putc the byte in RAM[IOCH]; putd the
; byte already in dia.
; Inputs: RAM[IOCH] (putc) or dia (putd)   Outputs: one serial byte
; Clobbers: dr, dia, dob, mar, RAM[254/255] (via call/return)
putc:
	loda IOCH
putd:
	txd
	jmp ret_common

; crlf -- non-leaf. Transmits CR LF.
; Inputs: none   Outputs: two serial bytes   Clobbers: RAM[IOCH], putc's
crlf:
	ldmi IOCH,0x0D
	call putc
	ldmi IOCH,0x0A
	call putc
crlf_ret:
	return CRLFH,CRLFL

; getline -- non-leaf. Reads a line into IBUF (84..124), echoing characters
; (the byte receive loop is inline: UART_rx = I/O 10, 3-instruction poll with
; ldi dr hoisted out of it so every start-bit phase is caught). CR ends the
; line: stored as the terminator, echoed as CR LF. Characters beyond 40 are
; ignored (and not echoed). The zf of the CR test is kept across the store.
; Inputs: serial   Outputs: IBUF = text + CR, IP = IBUF
; Clobbers: RAM[IDX, IOCH, IPLO, IPHI]
getline:
	ldmi IDX,IBUF        ; IDX = the address the next character goes to
gl_lp:
	ldi dr,rx_wait
rx_wait:
	ld 10
	skz
	jmp                  ;@rx_wait
	rxdelh
	rxbit
	rxbit
	rxbit
	rxbit
	rxbit
	rxbit
	rxbit
	rxbit
	str IOCH             ; RAM[IOCH] = received byte
	loda
	eqli dia,0x0D
	jz gl_st             ; CR: always stored (zf = 1)
	loda IDX
	eqli dia,124         ; IBUF + 40
	jz gl_lp             ; buffer full: ignore (falls through with zf = 0)
gl_st:
	lodb IOCH
	loda IDX
	ldr mar,dia
	cpy dib
	str                  ; RAM[IDX] = byte (zf still = "byte is CR")
	jz gl_cr
	call putc            ; echo
	loda IDX
	inc_nz dia
	str
	jmp gl_lp
gl_cr:
	calls crlf,CRLFH,CRLFL
	ldmi IPLO,84
	ldmi IPHI,0          ; IP = IBUF
getline_ret:
	return GETLH,GETLL

; isletter -- leaf. Classifies RAM[CHAR] and computes the variable address.
; Outputs: 'A'..'Z': cf = 0 and RAM[VAROFF] = VARS + 2*(CHAR-'A') (address of
;          the variable's low byte); else cf = 1 (VAROFF is garbage)
; Clobbers: dr, dia, dob, mar, cf, rr, RAM[VAROFF, 254/255], I/O 12
isletter:
	loda CHAR
	sui_nz dia,0x41      ; dob = CHAR-'A' (mod 256)
	tfr dia,VAROFF       ; RAM[VAROFF] = dob; dia = it
	sui_nz dia,26        ; cf = 1 iff CHAR-'A' >= 26 (not a letter)
	ld cf
	sto 12               ; save cf while the address is computed
	loda VAROFF
	lsl_nz dia
	tfr dia,VAROFF
	adi_nz dia,VARS
	str                  ; RAM[VAROFF] = VARS + 2*(CHAR-'A')
	ld 12
	sto cf               ; (falls through into ret_common: isletter is the hottest leaf)

; ret_common -- the shared plain `return` that leaf routines end with (`jmp ret_common`:
; 17 bytes instead of an inline 52-byte return). Never changes zf.
ret_common:
	return

; atom0 -- slot routine (A0). Decimal number (pnum), variable A..Z or '(' expr ')'.
; Anything else: ERR = '0', T0 = 0, IP not advanced.
; Inputs: IP, RAM[CHAR] = the character at IP (atom has skipped the spaces)
; Outputs: T0 = value, IP advanced, ERR
; Clobbers: everything pnum/incip/expr1 clobber, DIGIT, VAROFF (isdigit and isletter
;           are inlined)
atom0:
	loda CHAR            ; the caller (atom) has skipped the spaces
	eqli dia,0x28        ; '('
	jz at_par
	loda
	xri_nz dia,0x30      ; isdigit, inlined
	tfr dia,DIGIT
	sui_nz dia,10
	jc at_nd             ; cf = 1: not a digit
	calls pnum,PNUMH,PNUML
	jmp atom0_ret
at_nd:
	loda CHAR            ; isletter, inlined: VAROFF = VARS + 2*(CHAR-'A')
	sui_nz dia,0x41
	tfr dia,VAROFF
	sui_nz dia,26
	jc at_bad            ; cf = 1: not a letter
	loda VAROFF
	lsl_nz dia
	tfr dia,VAROFF
	adi_nz dia,VARS
	str
	loda VAROFF
	ldr mar,dia
	loda
	cpy dia
	str T0LO
	loda VAROFF
	ldr1 mar,dia         ; address + 1 (variable addresses are even)
	loda
	cpy dia
	str T0HI
	loda IPLO            ; incip, inlined: consume the variable letter
	inc_nz dia
	str
	jnc at_vi
	loda IPHI
	inc_nz dia           ; (cf is 1 here)
	str
at_vi:                   ; (falls through into atom0_ret: variables are the commonest atom)
atom0_ret:
	return A0H,A0L
at_par:
	loda PDEP
	eqli dia,5
	jz at_bad            ; nested too deep
	loda
	inc_nz dia
	str                  ; PDEP + 1
	call incip           ; consume '('
; Save: push T2 and the return slots of the recursive cycle (expr1, getrhs, atom,
; atom0) as five address pairs: SP -= 10, then RAM[SP+2k] = LSB, RAM[SP+2k+1] = MSB
; for k = 0..4 in the order T2, E1, GR, AT, A0. The nested expression re-enters all
; four routines and would overwrite their slots. (Inline since v1.5: each of the two
; blocks has one caller, so a call/return pair, 120 instructions, is gone.)
; Inputs: RAM[SPADDR] = SP (even)   Outputs: RAM[SPADDR] = SP-10, five pairs on the stack
; Clobbers: dr, dia, dib, dob, mar, cf, RAM[SPADDR, PTMP]
	loda SPADDR
	sui_nz dia,10
	tfr dia,SPADDR       ; RAM[SPADDR] = SP-10; dia = SP-10
	lodb T2LO
	ldr mar,dia
	cpy dib
	str                  ; RAM[SP] = T2LO
	lodb T2HI
	loda SPADDR
	ldr1 mar,dia
	cpy dib
	str                  ; RAM[SP+1] = T2HI
	loda SPADDR
	adi_nz dia,2
	tfr dia,PTMP         ; PTMP = SP+2
	lodb E1L
	ldr mar,dia
	cpy dib
	str
	lodb E1H
	loda PTMP
	ldr1 mar,dia
	cpy dib
	str
	loda SPADDR
	adi_nz dia,4
	tfr dia,PTMP         ; PTMP = SP+4
	lodb GRL
	ldr mar,dia
	cpy dib
	str
	lodb GRH
	loda PTMP
	ldr1 mar,dia
	cpy dib
	str
	loda SPADDR
	adi_nz dia,6
	tfr dia,PTMP         ; PTMP = SP+6
	lodb ATL
	ldr mar,dia
	cpy dib
	str
	lodb ATH
	loda PTMP
	ldr1 mar,dia
	cpy dib
	str
	loda SPADDR
	adi_nz dia,8
	tfr dia,PTMP         ; PTMP = SP+8
	lodb A0L
	ldr mar,dia
	cpy dib
	str
	lodb A0H
	loda PTMP
	ldr1 mar,dia
	cpy dib
	str
	calls expr1,E1H,E1L
; Restore: undo the save above: pop the five pairs into T2 and the four return
; slots, SP += 10.
; Inputs: RAM[SPADDR] = SP (the stack holds the pairs)
; Outputs: T2 and the slots restored; RAM[SPADDR] = SP+10
; Clobbers: dr, dia, dib, dob, mar, cf, RAM[SPADDR, PTMP]
	loda SPADDR
	ldr mar,dia
	lodb
	cpy dib
	str T2LO
	loda SPADDR
	ldr1 mar,dia
	lodb
	cpy dib
	str T2HI
	loda SPADDR
	adi_nz dia,2
	tfr dia,PTMP
	ldr mar,dia
	lodb
	cpy dib
	str E1L
	loda PTMP
	ldr1 mar,dia
	lodb
	cpy dib
	str E1H
	loda SPADDR
	adi_nz dia,4
	tfr dia,PTMP
	ldr mar,dia
	lodb
	cpy dib
	str GRL
	loda PTMP
	ldr1 mar,dia
	lodb
	cpy dib
	str GRH
	loda SPADDR
	adi_nz dia,6
	tfr dia,PTMP
	ldr mar,dia
	lodb
	cpy dib
	str ATL
	loda PTMP
	ldr1 mar,dia
	lodb
	cpy dib
	str ATH
	loda SPADDR
	adi_nz dia,8
	tfr dia,PTMP
	ldr mar,dia
	lodb
	cpy dib
	str A0L
	loda PTMP
	ldr1 mar,dia
	lodb
	cpy dib
	str A0H
	loda SPADDR
	adi_nz dia,10
	str
	loda PDEP
	dec_nz dia
	str
	calls skipsp,SKSPH,SKSPL
	loda CHAR
	eqli dia,0x29        ; ')'
	jnz at_np
	call incip           ; consume ')'
	jmp atom0_ret
at_np:
	loda ERR
	eqli dia,0
	jnz atom0_ret        ; an error is already set
at_bad:                  ; not a number, variable or '(' (also: missing ')',
	ldmi ERR,0x30        ; nested too deep): ERR '0', T0 = 0
	ldmi T0LO,0
	str T0HI
	jmp atom0_ret

; prdig -- non-leaf. Divides one decimal digit out of the value in T1 by the
; power of ten in T3 (T1 -= T3 while T1 >= T3), printing the digit unless it
; is a leading zero (RAM[LZ] = 0 and the digit is 0).
; Inputs: T1 = remaining value, T3 = power of ten, RAM[LZ]
; Outputs: T1 = remainder, digit printed, RAM[LZ] = 1 once a digit printed
; Clobbers: T0, DIGIT, IOCH, sub16's/putc's
prdig:
	ldmi DIGIT,0
pd_lp:
	cpw T3LO,T3HI,T0LO,T0HI   ; T0 = power
	call sub16           ; T0 = value - power, cf = 1 if no borrow
	jnc pd_done
	cpw T0LO,T0HI,T1LO,T1HI   ; value = difference
	loda DIGIT
	inc_nz dia
	str
	jmp pd_lp
pd_done:
	loda DIGIT
	eqli dia,0
	jnz pd_prt           ; non-zero digit: print
	loda LZ
	eqli dia,0
	jz prdig_ret         ; leading zero: skip
pd_prt:
	ldmi LZ,1
	loda DIGIT
	adi_nz dia,0x30
	str IOCH
	call putc
prdig_ret:
	return PRDGH,PRDGL

; prt16 -- non-leaf. Prints T0 as a signed decimal number (no newline).
; Inputs: T0   Outputs: serial text   Clobbers: T0-T3, DIGIT, LZ, IOCH
prt16:
	ldmi LZ,0
	loda T0HI
	lsl_nz dia           ; cf = sign bit
	jnc pt_pos
	ldmi IOCH,0x2D       ; '-'
	call putc
	call neg16           ; |T0| (-32768 stays $8000 = 32768 unsigned)
pt_pos:
	cpw T0LO,T0HI,T1LO,T1HI   ; T1 = value to print
	ldmi T3LO,0x10       ; 10000 = $2710
	ldmi T3HI,0x27
	calls prdig,PRDGH,PRDGL
	ldmi T3LO,0xE8       ; 1000 = $03E8
	ldmi T3HI,0x03
	calls prdig,PRDGH,PRDGL
	ldmi T3HI,0          ; (prdig keeps T3: the high byte stays 0 for 100, 10 and 1)
	ldmi T3LO,100
	calls prdig,PRDGH,PRDGL
	ldmi T3LO,10
	calls prdig,PRDGH,PRDGL
	ldmi T3LO,1
	str LZ               ; last digit always prints (LZ = 1)
	calls prdig,PRDGH,PRDGL
prt16_ret:
	return PR16H,PR16L

; dispatch -- non-leaf. Executes the statement at IP; every statement is
; inline here. pBASIC's rule: look at the SECOND character. Not a letter:
; implicit assignment to the variable named by the first. A letter: keyword
; by first letter (P PRINT, W WR, I IF, G GOTO, R RUN, E END, N NEW, L LIST,
; A ASK); the rest of the keyword's letters is skipped. Anything else: ERR '0'.
; IF loops back to dsp_top for its statement instead of recursing.
; Inputs: IP -> start of statement   Outputs: statement executed, ERR, JUMP
; Clobbers: everything the statements clobber, RAM[FIRST, VSAVE, LP, BODY...]
dispatch:
dsp_top:
	calls skipsp,SKSPH,SKSPL
	loda CHAR
	eqli dia,0x0D
	jz dispatch_ret         ; empty line
	loda
	cpy dia
	str FIRST
	call incip
	call fetch           ; CHAR = second character
	call isletter
	jc dsp_let
sw_lp:                   ; skip the rest of the keyword (letters A-Z)
	call incip
	call fetch
	call isletter
	jnc sw_lp
	loda FIRST
	eqli dia,0x50        ; 'P'   (order = how often a statement runs: the first
	jz dsp_print         ;        compare costs 29 instructions, each later one 29 more)
	loda
	eqli dia,0x49        ; 'I'
	jz dsp_if
	loda
	eqli dia,0x47        ; 'G'
	jz dsp_goto
	loda
	eqli dia,0x57        ; 'W'
	jz dsp_wr
	loda
	eqli dia,0x41        ; 'A'
	jz dsp_ask
	loda
	eqli dia,0x45        ; 'E'
	jz dsp_stop
	loda
	eqli dia,0x52        ; 'R'
	jz dsp_run
	loda
	eqli dia,0x4E        ; 'N'
	jz dsp_new
	loda
	eqli dia,0x4C        ; 'L'
	jz dsp_list
	ldmi ERR,0x30        ; unknown keyword
	jmp dispatch_ret

; <var> = <expr>. IP is just past the variable letter, saved in RAM[FIRST].
; ERR = '4' (bad name / no '=') or '0' (bad expr), then nothing is stored.
dsp_let:
	loda FIRST
	cpy dia
	str CHAR
	call isletter
	jc dsp_e4
	loda VAROFF
	cpy dia
	str VSAVE            ; address survives expr (which clobbers VAROFF)
	calls skipsp,SKSPH,SKSPL
	loda CHAR
	eqli dia,0x3D        ; '='
	jnz dsp_e4
	call incip
	calls expr,E1H,E1L
; store T0 in the variable whose address is RAM[VSAVE], unless ERR != 0
; (zf from expr)
dsp_sv:
	jnz dispatch_ret        ; bad expression: do not store
	lodb T0LO
	loda VSAVE
	ldr mar,dia
	cpy dib
	str
	lodb T0HI
	loda VSAVE
	ldr1 mar,dia
	cpy dib
	str                  ; (falls through into dispatch_ret: the commonest statement)

; dispatch_ret -- the one return of dispatch; the statements end with `jmp dispatch_ret`
; (17 bytes instead of an inline return), the assignment store above falls into it.
dispatch_ret:
	return DSPH,DSPL

dsp_e4:
	ldmi ERR,0x34
	jmp dispatch_ret

; ASK <var>: reads a line (getline: echoed, CR LF) and stores its value, read
; as an expression, in the variable. The variable letter is checked first
; (ERR '4', nothing read). IP is restored afterwards (the typed line replaces
; IBUF, so at the prompt the rest of the ASK line is simply gone). On a bad
; line nothing is stored.
dsp_ask:
	calls skipsp,SKSPH,SKSPL
	call isletter        ; CHAR = first non-space character after ASK
	jc dsp_e4
	loda VAROFF
	cpy dia
	str VSAVE            ; address survives getline and expr
	cpw IPLO,IPHI,LPLO,LPHI   ; LP = IP (at the variable letter)
	calls getline,GETLH,GETLL         ; IBUF = typed line, IP = IBUF
	calls expr,E1H,E1L
	cpw LPLO,LPHI,IPLO,IPHI   ; IP restored (also on error; keeps zf)
	jmp dsp_sv

; WR <expr>: transmits the low byte of the value.
dsp_wr:
	calls expr,E1H,E1L
	jnz dispatch_ret
	loda T0LO
	call putd
	jmp dispatch_ret

; PRINT item{;item}: item = "text" or <expr>. A trailing ';' suppresses the
; newline; an unterminated string ends the line.
dsp_print:
pr_top:
	calls skipsp,SKSPH,SKSPL
	loda CHAR
	eqli dia,0x0D
	jz pr_nl             ; end of line
	loda
	eqli dia,0x22        ; '"'
	jnz pr_expr
	call incip           ; consume opening quote
pr_str:
	call fetch
	loda CHAR
	eqli dia,0x22
	jz pr_close
	loda
	eqli dia,0x0D
	jz pr_nl             ; unterminated string
	loda
	call putd
	call incip
	jmp pr_str
pr_close:
	call incip           ; consume closing quote
	jmp pr_aft
pr_expr:
	calls expr,E1H,E1L
	jnz dispatch_ret        ; error: main reports it
	calls prt16,PR16H,PR16L
pr_aft:
	calls skipsp,SKSPH,SKSPL
	loda CHAR
	eqli dia,0x3B        ; ';'
	jnz pr_nl
	call incip
	calls skipsp,SKSPH,SKSPL
	loda CHAR
	eqli dia,0x0D
	jnz pr_top           ; more items
	jmp dispatch_ret                ; trailing ';': no newline
pr_nl:
	calls crlf,CRLFH,CRLFL
	jmp dispatch_ret

; IF <expr> <stmt>: runs <stmt> if <expr> is not 0 (loops to dsp_top).
dsp_if:
	calls expr,E1H,E1L
	jnz dispatch_ret
	loda T0LO
	eqli dia,0
	ldi dr,dsp_top
	jnz                  ;@dsp_top
	loda T0HI
	eqli dia,0
	jnz                  ;@dsp_top
	jmp dispatch_ret                ; false: rest of the line is ignored

; GOTO <expr>: IP = header of that line, JUMP = 1. ERR '1' if no such line.
dsp_goto:
	calls expr,E1H,E1L
	jnz dispatch_ret
	calls findline,FNDLH,FNDLL        ; T0 = the line number
	loda FLN
	eqli dia,1
	jnz go_e1
	cpw T1LO,T1HI,HNLO,HNHI           ; hint = this line (T1 = its number)
	cpw IPLO,IPHI,HPLO,HPHI
	ldmi JUMP,1
	jmp dispatch_ret
go_e1:
	ldmi ERR,0x31
	jmp dispatch_ret

; NEW: PE = $0100, then as RUN (which then ends at once).
; RUN: IP = $0100, JUMP = 1.
; END: IP = PE, JUMP = 1 (the run loop sees the end).
dsp_new:
	ldmi HPHI,0          ; no GOTO hint
	str PELO
	ldi dob,1
	str PEHI
dsp_run:
	ldmi IPLO,0
	ldi dob,1
	str IPHI
	str JUMP
	jmp dispatch_ret
dsp_stop:
	cpw PELO,PEHI,IPLO,IPHI
	ldmi JUMP,1
	jmp dispatch_ret

; LIST: prints every stored line as "<number> <text>", then ends the run like END
; (IP is not saved: it walks the program text and finishes at PE, so the jump out
; of the loop goes to dsp_stop, whose IP = PE is then a no-op).
dsp_list:
	ldmi IPLO,0
	ldi dob,1
	str IPHI
sli_lp:
	call ipispe
	jc dsp_stop
	call fetch
	str T0LO
	call incip
	call fetch
	str T0HI
	call incip
	call incip           ; skip the L byte
	calls prt16,PR16H,PR16L           ; line number (clobbers T0-T3; LP is untouched)
	ldmi IOCH,0x20
	call putc
sli_ch:
	call fetch
	call incip
	loda CHAR
	eqli dia,0x0D
	jz sli_nl
	loda
	call putd
	jmp sli_ch
sli_nl:
	calls crlf,CRLFH,CRLFL
	jmp sli_lp

; ipispe -- leaf. cf = 1 if IP == PE (end of the program text), else 0.
; Clobbers: dr, dia, dib, dob, mar, cf, zf, rr, RAM[254/255]
ipispe:
	clc                  ; cf = 0 unless both bytes turn out equal (xor keeps cf)
	loda IPLO
	lodb PELO
	xor                  ; zf = 1 iff equal
	ldi dr,ip_ne         ; one jump-register load serves both tests
	jnz
	loda IPHI
	lodb PEHI
	xor
	jnz                  ;@ip_ne
	sec
ip_ne:
	jmp ret_common

; put -- leaf. Stores CHAR at IP (paged; page latch restored to 0) and
; advances IP. If IP is already $0800 (store full) nothing is stored and
; ERR = '3'.
; Inputs: RAM[CHAR], IP   Outputs: zf = 1 iff the store was full (ERR '3')
; Clobbers: dr, dia, dib, dob, mar, cf, rr, RAM[254/255]
put:
	loda IPHI
	eqli dia,8           ; zf = 1 iff full
	jz pt_full
	loda CHAR
	cpy dia              ; dob = byte to write
	loda IPHI            ; dia = page number
	lodb IPLO            ; dib = offset
	pagr dia
	ldr mar,dib
	str                  ; RAM[page:offset] = dob
	page 0               ; (falls through into incip: IP + 1, returns to the caller, zf = 0)

; incip -- leaf. IP = IP + 1 (16-bit). The high byte is only touched when the low
; byte wraps (1 time in 256), and then with a plain inc_nz (the carry is known to
; be 1), which saves the instructions of incc_nz on the other 255 times.
; Inputs:  RAM[IPLO], RAM[IPHI]
; Outputs: RAM[IPLO], RAM[IPHI] incremented; cf = carry out of IPLO (so 0 unless
;          IPLO wrapped); zf kept
; Clobbers: dr, dia, dob, mar, cf, rr, RAM[254/255] (via call/return)
incip:
	loda IPLO
	inc_nz dia
	str
	jnc ret_common       ; no carry into the high byte
	loda IPHI
	inc_nz dia           ; (cf is 1 here)
	str
	jmp ret_common

pt_full:                 ; put: the store is full
	ldmi ERR,0x33
	jmp ret_common

; skipeol -- leaf. Advances IP just past the next CR. The loop makes no calls and
; does not store CHAR (the byte is only compared); IP is incremented before the
; branch because the increment keeps zf, so each character costs one jump.
; Inputs:  RAM[IPLO], RAM[IPHI]
; Outputs: IP just past the CR; RAM[CHAR] = 0x0D
; Clobbers: dr, dia, dib, dob, mar, cf, zf, rr, RAM[CHAR, 254/255] (via call/return)
skipeol:
se_lp:
	loda IPHI            ; fetch
	lodb IPLO
	pagr dia
	ldr mar,dib
	loda                 ; dia = the byte at IP
	page 0
	eqli dia,0x0D        ; zf = 1 iff CR (the increment keeps zf)
	loda IPLO            ; incip
	inc_nz dia
	str
	jnc se_nc
	loda IPHI            ; carry into the high byte (1 time in 256)
	inc_nz dia           ; (cf is 1 here)
	str
se_nc:
	jnz se_lp
	ldmi CHAR,0x0D
	jmp ret_common

; findline -- non-leaf (slot FNDL). Scans the stored program from $0100 for the
; first line whose number is >= T0 (unsigned compare). A stored line is
; [number lo, number hi, L, text..., CR] with L = (text length + 2) = the distance
; from the L byte to the next line's header, so a line that is passed costs one
; pass of the loop (no scan of its characters).
; Inputs:  T0 = line number wanted, RAM[PE]
; Outputs: IP = start of that line's header (or PE); RAM[FLN] = 0 no such
;          line (IP = PE), 1 line number equal, 2 first line number greater;
;          T1 = the wanted number (kept)
; Clobbers: T0, CHAR, everything fetch/incip clobber
findline:
	cpw T0LO,T0HI,T1LO,T1HI   ; T1 = wanted
	loda HPHI
	eqli dia,0
	jz fl_top            ; no hint
	cpw HNLO,HNHI,T0LO,T0HI
	call sub16           ; T0 = wanted - hint number; cf = 1 iff wanted >= it
	jnc fl_top
	cpw HPLO,HPHI,IPLO,IPHI   ; start at the hinted line
	jmp fl_lp
fl_top:
	ldmi IPLO,0
	ldi dob,1
	str IPHI
fl_lp:
	loda IPLO            ; IP == PE ? (ipispe inlined; the high bytes are only
	lodb PELO            ; compared when the low bytes are equal)
	xor
	ldi dr,fl_more       ; one jump-register load serves both tests
	jnz
	loda IPHI
	lodb PEHI
	xor
	jnz                  ;@fl_more
	ldmi FLN,0           ; end of the program: none
	jmp findline_ret
fl_more:
	loda IPHI            ; T0LO = number lo (fetch, then incip, inlined)
	lodb IPLO
	pagr dia
	ldr mar,dib
	loda
	cpy dia
	page 0
	str T0LO
	loda IPLO
	inc_nz dia
	str
	jnc fl_h
	loda IPHI
	inc_nz dia           ; (cf is 1 here)
	str
fl_h:
	loda IPHI            ; T0HI = number hi
	lodb IPLO
	pagr dia
	ldr mar,dib
	loda
	cpy dia
	page 0
	str T0HI
	loda IPLO
	inc_nz dia
	str
	jnc fl_l
	loda IPHI
	inc_nz dia           ; (cf is 1 here)
	str
fl_l:
	loda IPHI            ; CHAR = L, IP -> the L byte
	lodb IPLO
	pagr dia
	ldr mar,dib
	loda
	cpy dia
	page 0
	str CHAR
	loda T1LO            ; T0 = wanted - stored - 1 (inline sub16, borrow in)
	lodb T0LO
	clc
	suc_nz
	str
	loda T1HI
	lodb T0HI
	suc_nz
	str
	jnc fl_fnd           ; borrow: stored >= wanted
fl_skip:
	loda IPLO            ; IP = next line's header (L bytes on)
	lodb CHAR
	add_nz
	str IPLO
	jnc fl_lp
	loda IPHI
	inc_nz dia           ; (cf is 1 here)
	str
	jmp fl_lp
fl_fnd:
	ldmi FLN,2           ; the difference is $FFFF iff stored == wanted
	loda T0LO
	eqli dia,0xFF
	ldi dr,fl_f
	jnz
	loda T0HI
	eqli dia,0xFF
	jnz                  ;@fl_f
	ldmi FLN,1           ; equal
fl_f:
	loda IPLO            ; IP = the header: back over the L byte and the number
	sui_nz dia,2
	str
	jc findline_ret      ; no borrow
	loda IPHI
	dec_nz dia
	str
findline_ret:
	return FNDLH,FNDLL

; fetch -- leaf. CHAR = RAM[IPHI:IPLO] (page IPHI[2:0], offset IPLO).
; Inputs:  RAM[IPLO], RAM[IPHI] (page 0)
; Outputs: RAM[CHAR] (page 0) = the byte, dob = the byte too (dob survives
;          return); page latch back at 0
; Clobbers: dr, dia, dib, dob, mar, rr, RAM[254/255] (via call/return)
fetch:
	loda IPHI
	lodb IPLO
	pagr dia
	ldr mar,dib
	loda
	cpy dia
	page 0
	str CHAR
	return

; skipsp -- slot routine (SKSP) without calls: fetch and incip are inlined, so a
; call costs one pass of the loop (about 100 instructions) when there is nothing to
; skip. Advances IP over spaces (0x20); on return CHAR is the first non-space
; character at IP (IP points at it).
; Inputs:  RAM[IPLO], RAM[IPHI]
; Outputs: IP advanced; RAM[CHAR]; zf, dob, dia clobbered
; Clobbers: dr, dia, dib, dob, mar, cf, zf, rr
skipsp:
sk_lp:
	loda IPHI            ; fetch
	lodb IPLO
	pagr dia
	ldr mar,dib
	loda                 ; dia = the byte at IP
	cpy dia              ; dob = the byte
	loda                 ; dia = the byte again (page latch still on IP's page)
	eqli dia,0x20        ; zf = 1 iff space (dob is not touched)
	page 0
	str CHAR             ; CHAR = the byte (zf kept)
	jnz skipsp_ret       ; not a space
	loda IPLO            ; incip
	inc_nz dia
	str
	jnc sk_lp
	loda IPHI
	inc_nz dia           ; (cf is 1 here)
	str
	jmp sk_lp
skipsp_ret:
	return SKSPH,SKSPL

; neg16 -- leaf. T0 = -T0 (two's complement, 16-bit).
; Inputs: RAM[T0LO/HI]   Outputs: negated in place; cf = carry out
; Clobbers: dr, dia, dob, mar, cf, rr, RAM[254/255] (via call/return)
neg16:
	loda T0LO
	sec
	neg_nz dia           ; dob = -T0LO; cf = 1 only if T0LO was 0
	str
	loda T0HI
	neg_nz dia           ; dob = ~T0HI + carry
	str
	jmp ret_common

; sub16 -- leaf. T0 = T1 - T0 (16-bit, the one subtract primitive).
; Inputs: RAM[T1LO/HI] = minuend, RAM[T0LO/HI] = subtrahend
; Outputs: RAM[T0LO/HI] = difference; cf = 1 if no borrow; T1 unchanged
; Clobbers: dr, dia, dib, dob, mar, cf, rr, RAM[254/255] (via call/return)
sub16:
	loda T1LO
	lodb T0LO
	sub_nz
	str
	loda T1HI
	lodb T0HI
	suc_nz
	str
	jmp ret_common

; add16 -- leaf. T0 = T1 + T0 with the add_nz / adc_nz chain (the same size as
; the sub_nz / suc_nz chain; the earlier neg16 + sub16 form cost 134 more
; instructions per call and 136 more bytes).
; Inputs: RAM[T1LO/HI], RAM[T0LO/HI]   Outputs: RAM[T0LO/HI] = sum (mod 65536)
; Clobbers: dr, dia, dib, dob, mar, cf, rr, RAM[254/255] (via call/return)
add16:
	loda T1LO
	lodb T0LO
	add_nz
	str
	loda T1HI
	lodb T0HI
	adc_nz
	str
	jmp ret_common

; pnum -- non-leaf. Parses unsigned decimal digits at IP into T0. The first digit is
; taken from RAM[DIGIT] (T0 = DIGIT); every further digit does T0 = 10*T0 + digit
; (2T0 -> T1, 8T0 -> T0, T0 += T1, T0 += digit with an 8-bit add).
; Inputs:  RAM[IPLO], RAM[IPHI] -> first character, which must be a digit, and
;          RAM[DIGIT] = its value (the inlined tests in main and atom0 leave it)
; Outputs: RAM[T0LO/HI] = value mod 65536; IP -> first non-digit (not consumed);
;          RAM[CHAR] = that character
; Clobbers: T1, CHAR, DIGIT, everything add16 clobbers. fetch, isdigit, the shifts and
;           incip are inlined (v1.4: each call cost 103 instructions of call/return).
pnum:
	loda DIGIT           ; the first digit: both callers have just classified the
	cpy dia              ; character at IP, so T0 = DIGIT without the multiply
	str T0LO
	ldmi T0HI,0
	jmp pn_in            ; consume the first digit with the loop's own incip
pn_lp:
	loda IPHI            ; fetch and isdigit, inlined
	lodb IPLO
	pagr dia
	ldr mar,dib
	loda
	cpy dia
	page 0
	tfr dia,CHAR         ; CHAR = the byte, dia = the byte
	xri_nz dia,0x30      ; dob = CHAR xor '0'
	tfr dia,DIGIT
	sui_nz dia,10        ; cf = 1 iff not a digit
	jc pnum_ret
	loda T0LO
	lsl_nz dia
	str
	loda T0HI
	rlc_nz dia
	str           ; T0 = 2*T0
	cpw T0LO,T0HI,T1LO,T1HI   ; T1 = 2*T0
	loda T0LO
	lsl_nz dia
	str
	loda T0HI
	rlc_nz dia
	str
	loda T0LO
	lsl_nz dia
	str
	loda T0HI
	rlc_nz dia
	str
	call add16           ; T0 = 10*old T0
	loda T0LO            ; T0 += DIGIT (8-bit add, carry into T0HI)
	lodb DIGIT
	add_nz
	str T0LO
	jnc pn_nc
	loda T0HI
	inc_nz dia           ; (cf is 1 here)
	str
pn_nc:
pn_in:
	loda IPLO            ; incip, inlined
	inc_nz dia
	str
	jnc pn_lp
	loda IPHI
	inc_nz dia           ; (cf is 1 here)
	str
	jmp pn_lp
pnum_ret:
	return PNUMH,PNUML

; expr -- non-leaf. Evaluates an expression at IP into T0 (grammar above).
; Inputs:  RAM[IPLO], RAM[IPHI]
; Outputs: RAM[T0LO/HI] = value, IP advanced, RAM[ERR] = 0 or the first error
;          code ('0' bad atom, '2' division by zero); zf = 1 iff ERR = 0
; Clobbers: everything atom/getrhs/add16/sub16 and the operators clobber
; expr clears ERR and PDEP, then falls into expr1 (same inputs and outputs).
; expr1 is entered by atom0 for a parenthesised sub-expression. Every
; operator block starts with getrhs and ends with jmp ex_lp. The six
; operators are inline here (their routines each had one caller).
expr:
	ldmi ERR,0
	str PDEP
expr1:
	calls atom,ATH,ATL
ex_lp:
	loda ERR
	eqli dia,0
	jnz expr1_ret        ; stop at the first error (zf = 0)
	calls skipsp,SKSPH,SKSPL          ; CHAR = next non-space character
	loda CHAR
	ld dia
	ld dia
	ld dia
	ld dia
	ld dia
	ld dia               ; rr = bit 5 of CHAR: set for every operator, clear for CR and
	sto zf               ; letters (the usual ends of an expression), which skip the compares
	jnz ex_nop
	loda
	eqli dia,0x2B        ; '+'   (order = how often the operator is met: each compare
	jz ex_add            ;        costs 29 instructions, so the common ones go first)
	loda
	eqli dia,0x3C        ; '<'
	jz ex_lt
	loda
	eqli dia,0x2A        ; '*'
	jz ex_mul
	loda
	eqli dia,0x2F        ; '/'
	jz ex_div
	loda
	eqli dia,0x2D        ; '-'
	jz ex_sub
	loda
	eqli dia,0x3D        ; '='
	jz ex_eq
ex_nop:
	ldi rr,1
	sto zf               ; not an operator: expression ends, zf = 1 (ERR = 0)
expr1_ret:
	return E1H,E1L
ex_add:
	calls getrhs,GRH,GRL
	call add16
	jmp ex_lp
ex_sub:
	calls getrhs,GRH,GRL
	call sub16
	jmp ex_lp
; '=': T0 = ($FFFF if T1 == T0 else 0)
ex_eq:
	calls getrhs,GRH,GRL
	loda T1LO
	lodb T0LO
	xor                  ; zf = 1 iff the low bytes are equal
	ldi dr,ex_f
	jnz
	loda T1HI
	lodb T0HI
	xor
	jnz                  ;@ex_f
ex_t:
	ldmi T0LO,0xFF
	str T0HI
	jmp ex_lp
; '<': T0 = ($FFFF if T1 < T0 as signed numbers else 0). Both sign bits are
; flipped, which turns the signed order into the unsigned order that sub16's
; carry reports (cf = 0: borrow, i.e. T1 < T0).
ex_lt:
	calls getrhs,GRH,GRL
	loda T1HI
	xri_nz dia,0x80
	str
	loda T0HI
	xri_nz dia,0x80
	str
	call sub16
	jnc ex_t
ex_f:
	ldmi T0LO,0
	str T0HI
	jmp ex_lp

; '*': T0 = T1 * T0 (low 16 bits; identical for signed and unsigned
; operands). Shift-and-add on the multiplier's magnitude, bits LSB first:
; P += X when the bit is set, X = 2X every step, and the loop ends as soon as
; no multiplier bits are left, so a small multiplier costs few steps (the old
; MSB-first loop always ran 16). A negative multiplier is negated first and
; the product negated at the end (MDSGN holds the multiplier's sign; -32768
; becomes $8000, which is right modulo 65536). P lives in T0 (so add16
; applies directly), X = T1, the multiplier is shifted out of T3.
ex_mul:
	calls getrhs,GRH,GRL
	loda T0HI
	cpy dia
	str MDSGN            ; bit 7 = multiplier sign
	loda
	lsl_nz dia
	jnc mu_p
	call neg16           ; T0 = |multiplier|
mu_p:
	cpw T0LO,T0HI,T3LO,T3HI   ; T3 = |multiplier|
	ldmi T0LO,0
	str T0HI             ; P = 0
mu_lp:
	loda T3HI
	lsr_nz dia
	str
	loda T3LO
	rrc_nz dia
	str                  ; T3 >>= 1, cf = the multiplier bit just consumed
	jnc mu_nx
	call add16           ; P += X
mu_nx:
	loda T1LO
	lsl_nz dia
	str
	loda T1HI
	rlc_nz dia
	str                  ; X = 2X
	loda T3LO
	eqli dia,0
	ldi dr,mu_lp
	jnz                  ; multiplier bits left (low byte)
	loda T3HI
	eqli dia,0
	jnz                  ;@mu_lp  multiplier bits left (high byte)
mu_sg:                   ; ex_div ends here too: negate T0 if MDSGN bit 7 is set
	loda MDSGN
	lsl_nz dia
	jnc ex_lp
	call neg16           ; negative multiplier (or operand signs differ): negate
	jmp ex_lp

; '/': T0 = T1 / T0, signed, truncated toward zero. Restoring division on
; the magnitudes, dividend bits MSB first: R (T1) is shifted left taking the
; next dividend bit from Q (T3), and when R >= D (T2) D is subtracted and a 1
; enters Q. The result is negated if the operand signs differ (MDSGN holds
; T1HI xor T0HI). ERR = '2' (unless an error is already set) and T0 = 0 if
; the divisor is 0.
ex_div:
	calls getrhs,GRH,GRL
	loda T0LO
	eqli dia,0
	ldi dr,dv_nz
	jnz
	loda T0HI
	eqli dia,0
	jnz                  ;@dv_nz
	loda ERR
	eqli dia,0
	jnz ex_lp            ; the right operand was already an error: keep it
	ldmi ERR,0x32        ; division by zero (T0 is already 0)
	jmp ex_lp
dv_nz:
	loda T1HI
	lodb T0HI
	xor_nz               ; dob = T1HI xor T0HI: bit 7 = result sign
	str MDSGN
	loda T0HI
	lsl_nz dia
	jnc dv_d1
	call neg16           ; T0 = |divisor|
dv_d1:
	cpw T0LO,T0HI,T2LO,T2HI   ; T2 = |divisor|
	cpw T1LO,T1HI,T0LO,T0HI   ; T0 = dividend
	loda T0HI
	lsl_nz dia
	jnc dv_n1
	call neg16           ; T0 = |dividend|
dv_n1:
	cpw T0LO,T0HI,T3LO,T3HI   ; T3 = Q = |dividend|
; Common factors of two: while D is even, D = D/2 and Q = Q/2 (floor, so the
; quotient is unchanged: floor(floor(n/2)/m) = floor(n/2m) for magnitudes). D is
; never 0 here. A power of two (/2 /64 ...) ends with D = 1: no long division.
dv_st:
	loda T2LO
	lsr_nz dia           ; cf = bit 0 of D
	jc dv_odd
	loda T2HI
	lsr_nz dia
	str
	loda T2LO
	rrc_nz dia
	str                  ; D >>= 1
	loda T3HI
	lsr_nz dia
	str
	loda T3LO
	rrc_nz dia
	str                  ; Q >>= 1
	jmp dv_st
dv_odd:
	loda T2LO
	eqli dia,1
	jnz dv_gen
	loda T2HI
	eqli dia,0
	jz dv_q              ; D = 1: the quotient is Q
dv_gen:
	loda T3LO
	eqli dia,0
	jnz dv_g2
	loda T3HI
	eqli dia,0
	jz dv_q              ; Q = 0: the quotient is 0
dv_g2:
	ldmi T1LO,0
	str T1HI             ; R = 0
	ldmi MDCNT,16
; Leading zero bits of Q would only shift R = 0 along: shift them out first and
; count them off, so the loop below runs once per significant bit of Q.
dv_nrm:
	loda T3HI
	lsl_nz dia           ; cf = bit 15 of Q
	jc dv_lp
	loda T3LO
	lsl_nz dia
	str
	loda T3HI
	rlc_nz dia
	str                  ; Q <<= 1
	loda MDCNT
	dec_nz dia
	str
	jmp dv_nrm
dv_lp:
	loda T3LO
	lsl_nz dia
	str
	loda T3HI
	rlc_nz dia
	str                  ; Q <<= 1, cf = its old top bit
	loda T1LO
	rlc_nz dia
	str
	loda T1HI
	rlc_nz dia
	str                  ; R = 2R + that bit
	cpw T2LO,T2HI,T0LO,T0HI   ; T0 = D
	call sub16           ; T0 = R - D, cf = 1 if R >= D
	jnc dv_nx
	cpw T0LO,T0HI,T1LO,T1HI   ; R = R - D
	loda T3LO
	inc_nz dia
	str                  ; Q |= 1 (the bit just shifted in is 0)
dv_nx:
	loda MDCNT
	dec_nz dia
	str
	loda
	eqli dia,0
	jnz dv_lp
dv_q:
	cpw T3LO,T3HI,T0LO,T0HI   ; T0 = quotient magnitude
	jmp mu_sg            ; negate it if the operand signs differ

; getrhs -- non-leaf. Consumes the operator at IP, then T1 = T0 (left
; operand) and T0 = next atom (right operand). The left operand is held in
; T2 meanwhile because pnum uses T1 as scratch.
; Inputs: IP -> operator, T0 = left operand
; Outputs: T1 = left, T0 = right, IP past the right atom
; Clobbers: everything atom clobbers, plus RAM[T1LO/HI, T2LO/HI]
getrhs:
	loda IPLO            ; incip, inlined
	inc_nz dia
	str
	jnc gr_ni
	loda IPHI
	inc_nz dia           ; (cf is 1 here)
	str
gr_ni:
	cpw T0LO,T0HI,T2LO,T2HI
	calls atom,ATH,ATL
	cpw T2LO,T2HI,T1LO,T1HI
	return GRH,GRL

; atom -- non-leaf. Optional unary '-' then atom0; result in T0.
; Inputs: IP   Outputs: T0 = value, IP advanced
; Clobbers: everything atom0 and neg16 clobber
atom:
	calls skipsp,SKSPH,SKSPL
	loda CHAR
	eqli dia,0x2D
	jnz at_pos           ; not '-'
	call incip           ; consume unary '-'
	calls skipsp,SKSPH,SKSPL          ; atom0 expects CHAR = the first non-space
	calls atom0,A0H,A0L
	call neg16
	jmp atom_ret
at_pos:
	calls atom0,A0H,A0L
atom_ret:
	return ATH,ATL
	end
