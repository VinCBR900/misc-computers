; Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
; mcbasic.asm -- v1.0
; MC14500 Tiny BASIC. Assemble from the ASM directory:
;     mono asm.exe interp/mcbasic.asm
;
; Ported from  PicoBASIC6502 v2.1
; https://github.com/VinCBR900/65c02-Tiny-BASIC
; 
; Usage: serial terminal on the UART (UART_rx = I/O 10). The prompt is "> ".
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
;     LIST                  print the program (it does not stop a run)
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
; typed: <number lo> <number hi> <text with leading spaces removed> <CR>.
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
;     it searches from the first line each time, so a jump deep into a
;     program is slow (measured about 24,000 clocks per stored line passed,
;     against about 170,000 for a simple statement). No GOSUB/FOR.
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
;   - LIST prints the line number then one space, then the stored text.
;   - Serial timing constants are uncalibrated placeholders.
;
; Page-0 map (approved): 0-7 T0-T3 scratch words (lo,hi); 8-9 IP; 10-11 PE
; (program end); 12-13 LP (saved pointer); 14-30 misc scratch (30 = PDEP,
; parenthesis depth); 32-83 VARS A-Z;
; 84-124 IBUF; 154-249 stack; 250 SPADDR; 252-255 call slots. Software call
; stack: see instructions.md ("enter"/"leave").
;
; Cold start: PE = $0100 (empty program). The demo build (tools: mk_demo.py)
; omits that one `call newprog` line so a RAM image loaded by the testbench
; (+ram=) with PE preset to the end of a showcase program survives.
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
IDX equ 19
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

start:
	setup
	page 0
	ldmi SPADDR,250
	ldmi ERR,0
	call clrvars
	call newprog         ; COLD (the demo build removes this line)

main:
	ldmi IOCH,0x3E       ; '>'
	call putc
	ldmi IOCH,0x20       ; ' '
	call putc
	call getline
	ldmi IPLO,84
	ldmi IPHI,0
	call skipsp
	call isdigit
	jc m_stmt            ; cf = 1: not a digit
	call edit            ; numbered line: program editor
	jmp m_chk
m_stmt:
	ldmi JUMP,0
	call dispatch
	loda JUMP
	eqli dia,0
	jz m_chk
	call runlp           ; GOTO/RUN/END/NEW at the prompt: IP is set
m_chk:
	call errchk
	jmp main

; clrvars -- leaf. Zeroes VARS (52 bytes) so variables start at 0.
; Inputs: none   Outputs: RAM[VARS..VAREND-1] = 0
; Clobbers: dr, dia, dob, mar, cf, zf, rr, RAM[VAROFF, 254/255]
clrvars:
	ldmi VAROFF,VARS
cv_lp:
	loda VAROFF
	ldr mar,dia
	ldi rr,1             ; ldi dob needs RR=1; ldr mar leaves RR = last address bit
	ldi dob,0
	str
	loda VAROFF
	inc dia
	str VAROFF
	loda VAROFF
	eqli dia,VAREND
	jnz cv_lp
	return

; putc -- leaf. Transmits the byte in RAM[IOCH].
; Inputs: RAM[IOCH]   Outputs: one serial byte
; Clobbers: dr, dia, dob, mar, RAM[254/255] (via call/return)
putc:
	loda IOCH
	txd
	return

; crlf -- non-leaf. Transmits CR LF.
; Inputs: none   Outputs: two serial bytes   Clobbers: RAM[IOCH], putc's
crlf:
	enter
	ldmi IOCH,0x0D
	call putc
	ldmi IOCH,0x0A
	call putc
	leave

; errchk -- non-leaf. If RAM[ERR] != 0 print CR LF "!" code CR LF, clear ERR.
; Inputs: RAM[ERR] = 0 or an ASCII code ('0' syntax, '4' bad variable name)
; Outputs: message printed if ERR != 0; ERR = 0
; Clobbers: RAM[IOCH], crlf's/putc's
errchk:
	enter
	loda ERR
	eqli dia,0
	jz ec_end            ; no error
	call crlf
	ldmi IOCH,0x21       ; '!'
	call putc
	loda ERR
	cpy dia
	str IOCH
	call putc
	call crlf
	ldmi ERR,0
ec_end:
	leave

; rxbyte -- leaf. Receives one byte on UART_rx (I/O 10) into RAM[IOCH].
; Tight 3-instruction poll (ldi dr hoisted out of the loop) so every
; start-bit phase is caught.
; Inputs: none (polls I/O address 10)   Outputs: RAM[IOCH] = received byte
; Clobbers: dr, dob, dia, mar, RAM[IOCH, 254/255]
rxbyte:
	ldi dr,rx_wait
rx_wait:
	ld 10
	skz
	jmp
	rxdelh
	rxbit
	rxbit
	rxbit
	rxbit
	rxbit
	rxbit
	rxbit
	rxbit
	str IOCH
	return

; getline -- non-leaf. Reads a line into IBUF (84..124), echoing characters.
; CR ends the line: stored as the terminator, echoed as CR LF. Characters
; beyond 40 are ignored (and not echoed).
; Inputs: serial   Outputs: IBUF = text + CR   Clobbers: RAM[IDX, TMP, IOCH]
getline:
	enter
	ldmi IDX,0
gl_lp:
	call rxbyte
	loda IOCH
	eqli dia,0x0D
	jz gl_cr
	loda IDX
	eqli dia,40
	jz gl_lp             ; buffer full: ignore
	lodb IOCH
	loda IDX
	adi dia,IBUF
	tfr dia,TMP
	ldr mar,dia
	cpy dib
	str                  ; IBUF[IDX] = byte
	call putc            ; echo
	loda IDX
	inc dia
	str IDX
	jmp gl_lp
gl_cr:
	loda IDX
	adi dia,IBUF
	tfr dia,TMP
	ldr mar,dia
	ldi rr,1             ; ldi dob needs RR=1 (see clrvars)
	ldi dob,0x0D
	str                  ; IBUF[IDX] = CR
	call crlf
	leave

; isletter -- leaf. Classifies RAM[CHAR].
; Outputs: 'A'..'Z': cf = 0 and RAM[VAROFF] = CHAR-'A' (0..25); else cf = 1
; Clobbers: dr, dia, dob, mar, cf, zf, rr, RAM[VAROFF, 254/255]
isletter:
	loda CHAR
	sui dia,0x41         ; dob = CHAR-'A'; cf = 0 if CHAR < 'A'
	jnc il_no
	tfr dia,VAROFF
	sui dia,26           ; cf = 1 iff CHAR-'A' >= 26
	return
il_no:
	sec
	return

; varaddr -- leaf. RAM[VAROFF] = VARS + 2*RAM[VAROFF] (address of the low byte).
; Inputs: RAM[VAROFF] = 0..25   Outputs: RAM[VAROFF] = address
; Clobbers: dr, dia, dob, mar, cf, zf, rr, RAM[254/255]
varaddr:
	loda VAROFF
	lsl dia
	tfr dia,VAROFF
	adi dia,VARS
	str VAROFF
	return

; varload -- leaf. T0 = the variable whose low-byte address is RAM[VAROFF].
; Clobbers: dr, dia, dob, mar, cf, zf, rr, RAM[TMP, 254/255]
varload:
	loda VAROFF
	ldr mar,dia
	loda
	cpy dia
	str T0LO
	loda VAROFF
	inc dia
	tfr dia,TMP
	ldr mar,dia
	loda
	cpy dia
	str T0HI
	return

; varstore -- leaf. The variable whose low-byte address is RAM[VAROFF] = T0.
; Clobbers: dr, dia, dib, dob, mar, cf, zf, rr, RAM[TMP, 254/255]
varstore:
	lodb T0LO
	loda VAROFF
	ldr mar,dia
	cpy dib
	str
	lodb T0HI
	loda VAROFF
	inc dia
	tfr dia,TMP
	ldr mar,dia
	cpy dib
	str
	return

; atom0 -- non-leaf. Decimal number (pnum) or variable A..Z.
; Anything else: ERR = '0', T0 = 0, IP not advanced.
; Inputs: IP   Outputs: T0 = value, IP advanced, ERR
; Clobbers: everything pnum/varload/incip clobber
atom0:
	enter
	call skipsp
	loda CHAR
	eqli dia,0x28        ; '('
	jz at_par
	call isdigit
	jc at_nd             ; cf = 1: not a digit
	call pnum
	leave
at_par:
	loda PDEP
	eqli dia,5
	jz at_bad            ; nested too deep
	loda PDEP            ; (eqli used up dia)
	inc dia
	str PDEP
	call incip           ; consume '('
	loda T2LO
	cpy dia
	str 254
	loda T2HI
	cpy dia
	str 255              ; RAM[255:254] = the pending left operand
	callb push_ret       ; ... pushed on the software stack
	call expr1
	call popw            ; T2 = left operand again
	loda PDEP
	dec dia
	str PDEP
	call skipsp
	loda CHAR
	eqli dia,0x29        ; ')'
	jnz at_nopar
	call incip           ; consume ')'
	leave
at_nopar:
	loda ERR
	eqli dia,0
	jnz at_pend
	ldmi ERR,0x30        ; missing ')'
at_pend:
	leave
at_nd:
	call isletter        ; cf = 0: letter, VAROFF = index
	jc at_bad
	call varaddr
	call varload
	call incip           ; consume the variable letter
	leave
at_bad:
	ldmi ERR,0x30
	ldmi T0LO,0
	ldmi T0HI,0
	leave

; popw -- leaf. Pops a 16-bit value pushed with push_ret into T2.
; Inputs: RAM[SPADDR] = SP (LSB at [SP], MSB at [SP+1])
; Outputs: RAM[T2LO/HI], RAM[SPADDR] = SP+2
; Clobbers: dr, dia, dib, dob, mar, cf, zf, rr, RAM[254/255] (via call/return)
popw:
	loda SPADDR
	ldr mar,dia
	lodb
	cpy dib
	str T2LO
	loda SPADDR
	inc dia
	tfr dia,SPADDR
	ldr mar,dia
	lodb
	cpy dib
	str T2HI
	loda SPADDR
	inc dia
	tfr dia,SPADDR
	return

; skipword -- non-leaf. Advances IP over letters A-Z.
; Inputs: IP   Outputs: IP at the first non-letter, CHAR = that character
; Clobbers: everything fetch/isletter/incip clobber
skipword:
	enter
sw_lp:
	call fetch
	call isletter
	jc sw_end
	call incip
	jmp sw_lp
sw_end:
	leave

; prdig -- non-leaf. Divides one decimal digit out of the value in T2 by the
; power of ten in T3 (T2 -= T3 while T2 >= T3), printing the digit unless it
; is a leading zero (RAM[LZ] = 0 and RAM[FORCE] = 0 and the digit is 0).
; Inputs: T2 = remaining value, T3 = power of ten, RAM[LZ], RAM[FORCE]
; Outputs: T2 = remainder, digit printed, RAM[LZ] = 1 once a digit printed
; Clobbers: T0, T1, DIGIT, IOCH, sub16's/putc's
prdig:
	enter
	ldmi DIGIT,0
pd_lp:
	loda T2LO
	cpy dia
	str T1LO
	loda T2HI
	cpy dia
	str T1HI             ; T1 = remaining value
	loda T3LO
	cpy dia
	str T0LO
	loda T3HI
	cpy dia
	str T0HI             ; T0 = power
	call sub16           ; T0 = value - power, cf = 1 if no borrow
	jnc pd_done
	loda T0LO
	cpy dia
	str T2LO
	loda T0HI
	cpy dia
	str T2HI             ; value = difference
	loda DIGIT
	inc dia
	str DIGIT
	jmp pd_lp
pd_done:
	loda DIGIT
	eqli dia,0
	jnz pd_prt           ; non-zero digit: print
	loda LZ
	eqli dia,0
	jnz pd_prt           ; after the first digit zeros are real
	loda FORCE
	eqli dia,0
	jz pd_end            ; leading zero: skip
pd_prt:
	ldmi LZ,1
	loda DIGIT
	adi dia,0x30
	str IOCH
	call putc
pd_end:
	leave

; prt16 -- non-leaf. Prints T0 as a signed decimal number (no newline).
; Inputs: T0   Outputs: serial text   Clobbers: T0-T3, DIGIT, LZ, FORCE, IOCH
prt16:
	enter
	ldmi LZ,0
	ldmi FORCE,0
	loda T0HI
	lsl dia              ; cf = sign bit
	jnc pt_pos
	ldmi IOCH,0x2D       ; '-'
	call putc
	call neg16           ; |T0| (-32768 stays $8000 = 32768 unsigned)
pt_pos:
	loda T0LO
	cpy dia
	str T2LO
	loda T0HI
	cpy dia
	str T2HI             ; T2 = value to print
	ldmi T3LO,0x10       ; 10000 = $2710
	ldmi T3HI,0x27
	call prdig
	ldmi T3LO,0xE8       ; 1000 = $03E8
	ldmi T3HI,0x03
	call prdig
	ldmi T3LO,100
	ldmi T3HI,0
	call prdig
	ldmi T3LO,10
	ldmi T3HI,0
	call prdig
	ldmi T3LO,1
	ldmi T3HI,0
	ldmi FORCE,1         ; last digit always prints
	call prdig
	leave

; stmt_let -- non-leaf. <var> = <expr>. On entry IP is just past the variable
; letter, which dispatch saved in RAM[FIRST].
; Outputs: variable stored; ERR = '4' (bad name / no '=') or '0' (bad expr),
;          in which case nothing is stored
; Clobbers: everything expr/varstore clobber, RAM[VSAVE]
stmt_let:
	enter
	loda FIRST
	cpy dia
	str CHAR
	call isletter
	jc sl_e4
	call varaddr
	loda VAROFF
	cpy dia
	str VSAVE            ; address survives expr (which clobbers VAROFF)
	call skipsp
	loda CHAR
	eqli dia,0x3D        ; '='
	jnz sl_e4
	call incip
	call expr
	loda ERR
	eqli dia,0
	jnz sl_end           ; bad expression: do not store
	loda VSAVE
	cpy dia
	str VAROFF
	call varstore
sl_end:
	leave
sl_e4:
	ldmi ERR,0x34
	leave

; stmt_ask -- non-leaf. ASK <var>: reads a line (getline: echoed, CR LF) and
; stores its value, read as an expression, in the variable. IP is just past
; the keyword. The variable letter is checked first (ERR '4', nothing read).
; IP is restored afterwards (the typed line replaces IBUF, so at the prompt
; the rest of the ASK line is simply gone). On a bad line nothing is stored.
; Outputs: variable stored; ERR '4', '0' or '2'
; Clobbers: everything getline/expr/varstore clobber, RAM[VSAVE, LP]
stmt_ask:
	enter
	call skipsp
	call isletter        ; CHAR = first non-space character after ASK
	jc ak_e4
	call varaddr
	loda VAROFF
	cpy dia
	str VSAVE            ; address survives getline and expr
	call ip2lp           ; LP = IP (at the variable letter: nothing reads it again)
	call getline         ; IBUF = typed line
	ldmi IPLO,84
	ldmi IPHI,0
	call expr
	call lp2ip           ; IP restored (also on error)
	loda ERR
	eqli dia,0
	jnz ak_end           ; bad line: do not store
	loda VSAVE
	cpy dia
	str VAROFF
	call varstore
ak_end:
	leave
ak_e4:
	ldmi ERR,0x34
	leave

; stmt_wr -- non-leaf. WR <expr>: transmits the low byte of the value.
; Outputs: one serial byte (nothing on error)   Clobbers: as expr, putc
stmt_wr:
	enter
	call expr
	loda ERR
	eqli dia,0
	jnz wr_end
	loda T0LO
	cpy dia
	str IOCH
	call putc
wr_end:
	leave

; stmt_print -- non-leaf. PRINT item{;item}: item = "text" or <expr>.
; A trailing ';' suppresses the newline; an unterminated string ends the line.
; Inputs: IP just past the keyword   Outputs: serial text; ERR on a bad expr
; Clobbers: everything expr/prt16/putc clobber
stmt_print:
	enter
pr_top:
	call skipsp
	loda CHAR
	eqli dia,0x0D
	jz pr_nl             ; end of line
	loda CHAR
	eqli dia,0x22        ; '"'
	jnz pr_expr
	call incip           ; consume opening quote
pr_str:
	call fetch
	loda CHAR
	eqli dia,0x22
	jz pr_close
	loda CHAR
	eqli dia,0x0D
	jz pr_nl             ; unterminated string
	loda CHAR
	cpy dia
	str IOCH
	call putc
	call incip
	jmp pr_str
pr_close:
	call incip           ; consume closing quote
	jmp pr_aft
pr_expr:
	call expr
	loda ERR
	eqli dia,0
	jnz pr_end           ; error: main reports it
	call prt16
pr_aft:
	call skipsp
	loda CHAR
	eqli dia,0x3B        ; ';'
	jnz pr_nl
	call incip
	call skipsp
	loda CHAR
	eqli dia,0x0D
	jnz pr_top           ; more items
	jmp pr_end           ; trailing ';': no newline
pr_nl:
	call crlf
pr_end:
	leave

; dispatch -- non-leaf. Executes the statement at IP.
; pBASIC's rule: look at the SECOND character. Not a letter: implicit
; assignment to the variable named by the first. A letter: keyword by first
; letter (P PRINT, W WR, I IF, G GOTO, R RUN, E END, N NEW, L LIST, A ASK); the rest
; of the keyword's letters is skipped. Anything else: ERR '0'.
; Inputs: IP -> start of statement   Outputs: statement executed, ERR, JUMP
; Clobbers: everything the statements clobber, RAM[FIRST]
dispatch:
	enter
	call skipsp
	loda CHAR
	eqli dia,0x0D
	jz dsp_end           ; empty line
	loda CHAR
	cpy dia
	str FIRST
	call incip
	call fetch           ; CHAR = second character
	call isletter
	jc dsp_let
	call skipword        ; consume the rest of the keyword
	loda FIRST
	eqli dia,0x50        ; 'P'
	jz dsp_print
	loda FIRST
	eqli dia,0x57        ; 'W'
	jz dsp_wr
	loda FIRST
	eqli dia,0x49        ; 'I'
	jz dsp_if
	loda FIRST
	eqli dia,0x47        ; 'G'
	jz dsp_goto
	loda FIRST
	eqli dia,0x52        ; 'R'
	jz dsp_run
	loda FIRST
	eqli dia,0x45        ; 'E'
	jz dsp_stop
	loda FIRST
	eqli dia,0x4E        ; 'N'
	jz dsp_new
	loda FIRST
	eqli dia,0x4C        ; 'L'
	jz dsp_list
	loda FIRST
	eqli dia,0x41        ; 'A'
	jz dsp_ask
	ldmi ERR,0x30        ; unknown keyword
	leave
dsp_ask:
	call stmt_ask
	leave
dsp_print:
	call stmt_print
	leave
dsp_wr:
	call stmt_wr
	leave
dsp_if:
	call stmt_if
	leave
dsp_goto:
	call stmt_goto
	leave
dsp_run:
	call stmt_run
	leave
dsp_stop:
	call stmt_end
	leave
dsp_new:
	call stmt_new
	leave
dsp_list:
	call stmt_list
	leave
dsp_let:
	call stmt_let
dsp_end:
	leave

; ---------------------------------------------------------------------------
; Program store, editor and run loop (v0.2)
; ---------------------------------------------------------------------------

; newprog -- leaf. Empty program: PE = $0100.
; Outputs: RAM[PELO/PEHI]   Clobbers: dr, dia, dob, mar, rr, RAM[254/255]
newprog:
	ldmi PELO,0
	ldmi PEHI,1
	return

; ip2lp -- leaf. LP = IP.
; Clobbers: dr, dia, dob, mar, rr, RAM[254/255] (via call/return)
ip2lp:
	loda IPLO
	cpy dia
	str LPLO
	loda IPHI
	cpy dia
	str LPHI
	return

; lp2ip -- leaf. IP = LP.
; Clobbers: dr, dia, dob, mar, rr, RAM[254/255] (via call/return)
lp2ip:
	loda LPLO
	cpy dia
	str IPLO
	loda LPHI
	cpy dia
	str IPHI
	return

; ip2pe -- leaf. PE = IP.
; Clobbers: dr, dia, dob, mar, rr, RAM[254/255] (via call/return)
ip2pe:
	loda IPLO
	cpy dia
	str PELO
	loda IPHI
	cpy dia
	str PEHI
	return

; ipispe -- leaf. cf = 1 if IP == PE (end of the program text), else 0.
; Clobbers: dr, dia, dib, dob, mar, cf, zf, rr, RAM[254/255]
ipispe:
	loda IPLO
	lodb PELO
	xor                  ; zf = 1 iff equal
	jnz ip_ne
	loda IPHI
	lodb PEHI
	xor
	jnz ip_ne
	sec
	return
ip_ne:
	clc
	return

; store -- leaf. RAM[IPHI:IPLO] = CHAR (paged; page latch restored to 0).
; Clobbers: dr, dia, dib, dob, mar, rr, RAM[254/255] (via call/return)
store:
	loda CHAR
	cpy dia              ; dob = byte to write
	loda IPHI            ; dia = page number
	lodb IPLO            ; dib = offset
	pagr dia
	ldr mar,dib
	str                  ; RAM[page:offset] = dob
	page 0
	return

; getbody -- leaf. CHAR = RAM[BODY] (the next body character in IBUF, page 0).
; Clobbers: dr, dia, dob, mar, rr, RAM[254/255] (via call/return)
getbody:
	loda BODY
	ldr mar,dia
	loda
	cpy dia
	str CHAR
	return

; put -- non-leaf. Stores CHAR at IP and advances IP. If IP is already
; $0800 (store full) nothing is stored and ERR = '3'.
; Clobbers: everything store/incip clobber, plus RAM[SPADDR, 248-253]
put:
	enter
	loda IPHI
	eqli dia,8
	jnz pt_ok
	ldmi ERR,0x33
	leave
pt_ok:
	call store
	call incip
	leave

; skipeol -- non-leaf. Advances IP just past the next CR.
; Clobbers: everything fetch/incip clobber, plus RAM[SPADDR, 248-253]
skipeol:
	enter
se_lp:
	call fetch
	call incip
	loda CHAR
	eqli dia,0x0D
	jnz se_lp
	leave

; findline -- non-leaf. Scans the stored program from $0100 for the first
; line whose number is >= T2 (unsigned compare).
; Inputs:  T2 = line number wanted, RAM[PE]
; Outputs: IP = start of that line's header (or PE); RAM[FLN] = 0 no such
;          line (IP = PE), 1 line number equal, 2 first line number greater
; Clobbers: T0, T1, CHAR, LP, everything fetch/incip/sub16 clobber
findline:
	enter
	ldmi IPLO,0
	ldmi IPHI,1
fl_lp:
	call ipispe
	jnc fl_more
	ldmi FLN,0
	leave
fl_more:
	call ip2lp           ; LP = this line's header
	call fetch
	loda CHAR
	cpy dia
	str T1LO
	call incip
	call fetch
	loda CHAR
	cpy dia
	str T1HI             ; T1 = stored line number
	call incip           ; IP -> body
	loda T2LO
	cpy dia
	str T0LO
	loda T2HI
	cpy dia
	str T0HI             ; T0 = wanted
	call sub16           ; T0 = stored - wanted; cf = 0 if stored < wanted
	jnc fl_skip
	call lp2ip           ; IP = header of the candidate line
	loda T0LO
	eqli dia,0
	jnz fl_gt
	loda T0HI
	eqli dia,0
	jnz fl_gt
	ldmi FLN,1
	leave
fl_gt:
	ldmi FLN,2
	leave
fl_skip:
	call skipeol
	jmp fl_lp

; edit -- non-leaf. Handles a typed line that starts with a number: IP at
; the first digit (in IBUF). Number > all stored: append. Number == the last
; stored line: replace it. Empty text: delete (last line only). Otherwise !5.
; Inputs: IP, IBUF   Outputs: program store / PE updated; ERR '5' or '3'
; Clobbers: T0-T2, CHAR, BODY, FLN, LP, everything the calls clobber
edit:
	enter
	call pnum            ; T0 = line number
	loda T0HI
	lsl dia
	jc ed_e5             ; bit 15 set: number above 32767
	loda T0LO
	cpy dia
	str T2LO
	loda T0HI
	cpy dia
	str T2HI             ; T2 = line number
	call skipsp
	loda IPLO
	cpy dia
	str BODY             ; BODY = IBUF address of the first text character
	call findline
	loda FLN
	eqli dia,0
	jz ed_wr             ; none >= : append at PE
	loda FLN
	eqli dia,1
	jnz ed_e5            ; a greater line exists: out of order
	call ip2lp           ; equal: legal only for the LAST line
	call incip
	call incip
	call skipeol
	call ipispe
	jnc ed_e5            ; not the last line
	call lp2ip           ; IP = start of the last line
ed_wr:
	call ip2pe           ; PE = start of the new line (old last line gone)
	call getbody
	loda CHAR
	eqli dia,0x0D
	jz ed_end            ; empty text: deleted
	loda T2LO
	cpy dia
	str CHAR
	call put
	loda ERR
	eqli dia,0
	jnz ed_end
	loda T2HI
	cpy dia
	str CHAR
	call put
ed_cp:
	call getbody
	call put
	loda ERR
	eqli dia,0
	jnz ed_end           ; store full: line not added
	loda CHAR
	eqli dia,0x0D
	jz ed_done
	loda BODY
	inc dia
	str BODY
	jmp ed_cp
ed_done:
	call ip2pe           ; PE = end of the new line
ed_end:
	leave
ed_e5:
	ldmi ERR,0x35
	leave

; runlp -- non-leaf. Runs the program from the line header IP points at.
; Ends at the end of the program, on an error, or when a statement leaves IP
; = PE (END/NEW). A statement that sets JUMP (GOTO/RUN) has set IP to the
; next line's header, otherwise the rest of the current line is skipped.
; Inputs: IP = header of the first line to run   Outputs: ERR, JUMP
; Clobbers: everything the statements clobber
runlp:
	enter
rl_top:
	call ipispe
	jc rl_end
	call incip
	call incip           ; skip the line-number header
	ldmi JUMP,0
	call dispatch
	loda ERR
	eqli dia,0
	jnz rl_end
	loda JUMP
	eqli dia,0
	jnz rl_top           ; IP already at the target header
	call skipeol
	jmp rl_top
rl_end:
	leave

; stmt_if -- non-leaf. IF <expr> <stmt>: runs <stmt> if <expr> is not 0.
; Clobbers: everything expr/dispatch clobber
stmt_if:
	enter
	call expr
	loda ERR
	eqli dia,0
	jnz if_end
	loda T0LO
	eqli dia,0
	jnz if_true
	loda T0HI
	eqli dia,0
	jnz if_true
	leave                ; false: rest of the line is ignored
if_true:
	call dispatch
if_end:
	leave

; stmt_goto -- non-leaf. GOTO <expr>: IP = header of that line, JUMP = 1.
; ERR '1' if the line does not exist. Clobbers: as expr/findline
stmt_goto:
	enter
	call expr
	loda ERR
	eqli dia,0
	jnz go_end
	loda T0LO
	cpy dia
	str T2LO
	loda T0HI
	cpy dia
	str T2HI
	call findline
	loda FLN
	eqli dia,1
	jz go_ok
	ldmi ERR,0x31
	leave
go_ok:
	ldmi JUMP,1
go_end:
	leave

; stmt_new -- leaf. NEW: PE = $0100, then as RUN (which then ends at once).
; stmt_run -- leaf. RUN: IP = $0100, JUMP = 1.
; stmt_end -- leaf. END: IP = PE, JUMP = 1 (the run loop sees the end).
; Clobbers: dr, dia, dob, mar, rr, RAM[254/255]
stmt_new:
	ldmi PELO,0
	ldmi PEHI,1
stmt_run:
	ldmi IPLO,0
	ldmi IPHI,1
	ldmi JUMP,1
	return
stmt_end:
	loda PELO
	cpy dia
	str IPLO
	loda PEHI
	cpy dia
	str IPHI
	ldmi JUMP,1
	return

; stmt_list -- non-leaf. LIST: prints every stored line as "<number> <text>".
; IP is saved in LP and restored, so LIST also works inside a running program.
; Clobbers: T0, T2, T3, CHAR, IOCH, LP, everything prt16/fetch/putc clobber
stmt_list:
	enter
	call ip2lp
	ldmi IPLO,0
	ldmi IPHI,1
sli_lp:
	call ipispe
	jc sli_end
	call fetch
	loda CHAR
	cpy dia
	str T0LO
	call incip
	call fetch
	loda CHAR
	cpy dia
	str T0HI
	call incip
	call prt16           ; line number (clobbers T0-T3; LP is untouched)
	ldmi IOCH,0x20
	call putc
sli_ch:
	call fetch
	call incip
	loda CHAR
	eqli dia,0x0D
	jz sli_nl
	loda CHAR
	cpy dia
	str IOCH
	call putc
	jmp sli_ch
sli_nl:
	call crlf
	jmp sli_lp
sli_end:
	call lp2ip
	leave

; fetch -- leaf. CHAR = RAM[IPHI:IPLO] (page IPHI[2:0], offset IPLO).
; Inputs:  RAM[IPLO], RAM[IPHI] (page 0)
; Outputs: RAM[CHAR] (page 0) = the byte; page latch back at 0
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

; incip -- leaf. IP = IP + 1 (16-bit; carry from IPLO into IPHI).
; Inputs:  RAM[IPLO], RAM[IPHI]
; Outputs: RAM[IPLO], RAM[IPHI] incremented; cf = carry out of IPHI
; Clobbers: dr, dia, dob, mar, cf, zf, rr, RAM[254/255] (via call/return)
incip:
	loda IPLO
	inc dia
	str IPLO
	loda IPHI
	incc dia
	str IPHI
	return

; skipsp -- non-leaf. Advances IP over spaces (0x20); on return CHAR is the
; first non-space character at IP (IP points at it).
; Inputs:  RAM[IPLO], RAM[IPHI]
; Outputs: IP advanced; RAM[CHAR]
; Clobbers: everything fetch and incip clobber, plus RAM[SPADDR, 248-253]
skipsp:
	enter
sk_lp:
	call fetch
	loda CHAR
	eqli dia,0x20
	jnz sk_done          ; not a space
	call incip
	jmp sk_lp
sk_done:
	leave

; isdigit -- leaf. Classifies RAM[CHAR].
; Inputs:  RAM[CHAR]
; Outputs: cf = 0 and RAM[DIGIT] = 0..9 if CHAR is '0'..'9'; cf = 1 otherwise
;          (CHAR xor '0' is < 10 exactly for the ten digits, as in pBASIC)
; Clobbers: dr, dia, dob, mar, cf, zf, rr, RAM[DIGIT, 254/255]
isdigit:
	loda CHAR
	xri dia,0x30         ; dob = CHAR xor '0'
	tfr dia,DIGIT        ; RAM[DIGIT] = dob; dia = DIGIT
	sui dia,10           ; cf = 1 (no borrow) iff DIGIT >= 10
	return

; shl16 -- leaf. T0 = T0 << 1 (16-bit).
; Inputs: RAM[T0LO], RAM[T0HI]   Outputs: shifted; cf = bit shifted out
; Clobbers: dr, dia, dob, mar, cf, zf, rr, RAM[254/255] (via call/return)
shl16:
	loda T0LO
	lsl dia
	str T0LO
	loda T0HI
	rlc dia
	str T0HI
	return

; neg16 -- leaf. T0 = -T0 (two's complement, 16-bit).
; Inputs: RAM[T0LO/HI]   Outputs: negated in place; cf = carry out
; Clobbers: dr, dia, dob, mar, cf, zf, rr, RAM[254/255] (via call/return)
neg16:
	loda T0LO
	sec
	neg dia              ; dob = -T0LO; cf = 1 only if T0LO was 0
	str T0LO
	loda T0HI
	neg dia              ; dob = ~T0HI + carry
	str T0HI
	return

; sub16 -- leaf. T0 = T1 - T0 (16-bit, the one subtract primitive).
; Inputs: RAM[T1LO/HI] = minuend, RAM[T0LO/HI] = subtrahend
; Outputs: RAM[T0LO/HI] = difference; cf = 1 if no borrow
; Clobbers: dr, dia, dib, dob, mar, cf, zf, rr, RAM[254/255] (via call/return)
sub16:
	loda T1LO
	lodb T0LO
	sub
	str T0LO
	loda T1HI
	lodb T0HI
	suc
	str T0HI
	return

; add16 -- non-leaf. T0 = T1 + T0, computed as T1 - (-T0).
; Inputs: RAM[T1LO/HI], RAM[T0LO/HI]   Outputs: RAM[T0LO/HI] = sum (mod 65536)
; Clobbers: everything neg16 and sub16 clobber, plus RAM[SPADDR, 248-253]
add16:
	enter
	call neg16
	call sub16
	leave

; mul10add -- non-leaf. T0 = T0*10 + DIGIT (16-bit, wraps).
; Method: T0 = 2*T0; T1 = T0; T0 = 8*old T0 (two more shifts);
; T0 = T1 + T0 (add16); T1 = DIGIT; T0 = T1 + T0 (add16).
; Inputs:  RAM[T0LO/HI], RAM[DIGIT]
; Outputs: RAM[T0LO/HI] updated, RAM[T1LO/HI] = DIGIT
; Clobbers: dr, dia, dib, dob, mar, cf, zf, rr, RAM[SPADDR, 248-255]
mul10add:
	enter
	call shl16           ; T0 = 2*T0
	loda T0LO
	cpy dia
	str T1LO
	loda T0HI
	cpy dia
	str T1HI             ; T1 = 2*T0
	call shl16
	call shl16           ; T0 = 8*old T0
	call add16           ; T0 = 10*old T0
	loda DIGIT
	cpy dia
	str T1LO
	ldmi T1HI,0          ; T1 = DIGIT
	call add16           ; T0 += DIGIT
	leave

; pnum -- non-leaf. Parses unsigned decimal digits at IP into T0.
; Inputs:  RAM[IPLO], RAM[IPHI] -> first character
; Outputs: RAM[T0LO/HI] = value mod 65536 (0 if no digits); IP -> first
;          non-digit (not consumed); RAM[CHAR] = that character
; Clobbers: everything fetch/isdigit/mul10add/incip clobber
pnum:
	enter
	ldmi T0LO,0
	ldmi T0HI,0
pn_lp:
	call fetch
	call isdigit
	jc pn_done           ; cf = 1: not a digit
	call mul10add
	call incip
	jmp pn_lp
pn_done:
	leave

; eq16 -- leaf. T0 = ($FFFF if T1 == T0 else 0).
; Inputs: RAM[T1LO/HI], RAM[T0LO/HI]   Outputs: RAM[T0LO/HI]
; Clobbers: dr, dia, dib, dob, mar, zf, rr, RAM[254/255] (via call/return)
eq16:
	loda T1LO
	lodb T0LO
	xor                  ; zf = 1 iff the low bytes are equal
	jnz eq_f
	loda T1HI
	lodb T0HI
	xor
	jnz eq_f
	ldmi T0LO,0xFF
	ldmi T0HI,0xFF
	return
eq_f:
	ldmi T0LO,0
	ldmi T0HI,0
	return

; mul16 -- non-leaf. T0 = T1 * T0 (low 16 bits; identical for signed and
; unsigned operands). Shift-and-add, multiplier bits MSB first: P = 2P, and
; P += T1 when the bit is set. P lives in T0 (so shl16/add16 apply directly),
; the multiplier is shifted out of T3.
; Inputs: RAM[T1LO/HI] = multiplicand, RAM[T0LO/HI] = multiplier
; Outputs: RAM[T0LO/HI] = product mod 65536
; Clobbers: T3, MDCNT, everything shl16/add16 clobber
mul16:
	enter
	loda T0LO
	cpy dia
	str T3LO
	loda T0HI
	cpy dia
	str T3HI             ; T3 = multiplier
	ldmi T0LO,0
	ldmi T0HI,0          ; P = 0
	ldmi MDCNT,16
ml_lp:
	call shl16           ; P = 2P
	loda T3LO
	lsl dia
	str T3LO
	loda T3HI
	rlc dia
	str T3HI             ; cf = next multiplier bit
	jnc ml_nx
	call add16           ; P += T1
ml_nx:
	loda MDCNT
	dec dia
	tfr dia,MDCNT
	eqli dia,0
	jnz ml_lp
	leave

; div16 -- non-leaf. T0 = T1 / T0, signed, truncated toward zero.
; Restoring division on the magnitudes, dividend bits MSB first: R (T1) is
; shifted left taking the next dividend bit from Q (T3), and when R >= D
; (T2) D is subtracted and a 1 enters Q. The result is negated if the
; operand signs differ (MDSGN holds T1HI xor T0HI).
; Inputs: RAM[T1LO/HI] = dividend, RAM[T0LO/HI] = divisor
; Outputs: RAM[T0LO/HI] = quotient; ERR = '2' (unless an error is already set)
;          and T0 = 0 if the divisor is 0
; Clobbers: T1, T2, T3, MDSGN, MDCNT, everything neg16/sub16 clobber
div16:
	enter
	loda T0LO
	eqli dia,0
	jnz dv_nz
	loda T0HI
	eqli dia,0
	jnz dv_nz
	loda ERR
	eqli dia,0
	jnz dv_z             ; the right operand was already an error: keep it
	ldmi ERR,0x32        ; division by zero (T0 is already 0)
dv_z:
	leave
dv_nz:
	loda T1HI
	lodb T0HI
	xor                  ; dob = T1HI xor T0HI: bit 7 = result sign
	str MDSGN
	loda T0HI
	lsl dia
	jnc dv_d1
	call neg16           ; T0 = |divisor|
dv_d1:
	loda T0LO
	cpy dia
	str T2LO
	loda T0HI
	cpy dia
	str T2HI             ; T2 = |divisor|
	loda T1LO
	cpy dia
	str T0LO
	loda T1HI
	cpy dia
	str T0HI             ; T0 = dividend
	loda T0HI
	lsl dia
	jnc dv_n1
	call neg16           ; T0 = |dividend|
dv_n1:
	loda T0LO
	cpy dia
	str T3LO
	loda T0HI
	cpy dia
	str T3HI             ; T3 = Q = |dividend|
	ldmi T1LO,0
	ldmi T1HI,0          ; R = 0
	ldmi MDCNT,16
dv_lp:
	loda T3LO
	lsl dia
	str T3LO
	loda T3HI
	rlc dia
	str T3HI             ; Q <<= 1, cf = its old top bit
	loda T1LO
	rlc dia
	str T1LO
	loda T1HI
	rlc dia
	str T1HI             ; R = 2R + that bit
	loda T2LO
	cpy dia
	str T0LO
	loda T2HI
	cpy dia
	str T0HI             ; T0 = D
	call sub16           ; T0 = R - D, cf = 1 if R >= D
	jnc dv_nx
	loda T0LO
	cpy dia
	str T1LO
	loda T0HI
	cpy dia
	str T1HI             ; R = R - D
	loda T3LO
	inc dia
	str T3LO             ; Q |= 1 (the bit just shifted in is 0)
dv_nx:
	loda MDCNT
	dec dia
	tfr dia,MDCNT
	eqli dia,0
	jnz dv_lp
	loda T3LO
	cpy dia
	str T0LO
	loda T3HI
	cpy dia
	str T0HI             ; T0 = quotient magnitude
	loda MDSGN
	lsl dia
	jnc dv_end
	call neg16
dv_end:
	leave

; lt16 -- non-leaf. T0 = ($FFFF if T1 < T0 as signed numbers else 0).
; Both sign bits are flipped, which turns the signed order into the unsigned
; order that sub16's carry reports (cf = 0: borrow, i.e. T1 < T0).
; Inputs: RAM[T1LO/HI], RAM[T0LO/HI]   Outputs: RAM[T0LO/HI]
; Clobbers: T1HI, everything sub16 clobbers
lt16:
	enter
	loda T1HI
	xri dia,0x80
	str T1HI
	loda T0HI
	xri dia,0x80
	str T0HI
	call sub16
	jnc lt_t
	ldmi T0LO,0
	ldmi T0HI,0
	leave
lt_t:
	ldmi T0LO,0xFF
	ldmi T0HI,0xFF
	leave

; expr -- non-leaf. Evaluates an expression at IP into T0 (grammar above).
; Inputs:  RAM[IPLO], RAM[IPHI]
; Outputs: RAM[T0LO/HI] = value, IP advanced, RAM[ERR] = 0 or the first error
;          code ('0' bad atom, '2' division by zero)
; Clobbers: everything atom/getrhs/add16/sub16/eq16 clobber
expr:
	enter
	ldmi ERR,0
	ldmi PDEP,0
	call expr1
	leave

; expr1 -- non-leaf. expr without clearing ERR/PDEP: used by atom0 for a
; parenthesised sub-expression. Same inputs, outputs and clobbers as expr.
expr1:
	enter
	call atom
ex_lp:
	loda ERR
	eqli dia,0
	jnz ex_end           ; stop at the first error
	call skipsp          ; CHAR = next non-space character
	loda CHAR
	eqli dia,0x2B        ; '+'
	jz ex_add
	loda CHAR
	eqli dia,0x2D        ; '-'
	jz ex_sub
	loda CHAR
	eqli dia,0x3D        ; '='
	jz ex_eq
	loda CHAR
	eqli dia,0x2A        ; '*'
	jz ex_mul
	loda CHAR
	eqli dia,0x2F        ; '/'
	jz ex_div
	loda CHAR
	eqli dia,0x3C        ; '<'
	jz ex_lt
ex_end:
	leave                ; not an operator: expression ends
ex_add:
	call getrhs
	call add16
	jmp ex_lp
ex_sub:
	call getrhs
	call sub16
	jmp ex_lp
ex_eq:
	call getrhs
	call eq16
	jmp ex_lp
ex_mul:
	call getrhs
	call mul16
	jmp ex_lp
ex_div:
	call getrhs
	call div16
	jmp ex_lp
ex_lt:
	call getrhs
	call lt16
	jmp ex_lp

; getrhs -- non-leaf. Consumes the operator at IP, then T1 = T0 (left
; operand) and T0 = next atom (right operand). The left operand is held in
; T2 meanwhile because pnum uses T1 as scratch.
; Inputs: IP -> operator, T0 = left operand
; Outputs: T1 = left, T0 = right, IP past the right atom
; Clobbers: everything atom clobbers, plus RAM[T1LO/HI, T2LO/HI]
getrhs:
	enter
	call incip
	loda T0LO
	cpy dia
	str T2LO
	loda T0HI
	cpy dia
	str T2HI
	call atom
	loda T2LO
	cpy dia
	str T1LO
	loda T2HI
	cpy dia
	str T1HI
	leave

; atom -- non-leaf. Optional unary '-' then atom0; result in T0.
; Inputs: IP   Outputs: T0 = value, IP advanced
; Clobbers: everything atom0 and neg16 clobber
atom:
	enter
	call skipsp
	loda CHAR
	eqli dia,0x2D
	jnz at_pos           ; not '-'
	call incip           ; consume unary '-'
	call atom0
	call neg16
	leave
at_pos:
	call atom0
	leave

; push_ret -- leaf, reached by `enter` (slot B). Pushes the primary return
; address RAM[255:254] onto the stack: SP -= 1, RAM[SP] = MSB; SP -= 1,
; RAM[SP] = LSB.
; Inputs: RAM[254], RAM[255] = return address to save; RAM[SPADDR] = SP
; Outputs: RAM[SPADDR] = SP-2; stack holds the saved address
; Clobbers: dr, dia, dib, dob, mar, cf, zf, RAM[SPADDR]
push_ret:
	loda SPADDR
	dec dia
	tfr dia,SPADDR
	lodb 255
	ldr mar,dia
	cpy dib
	str
	loda SPADDR
	dec dia
	tfr dia,SPADDR
	lodb 254
	ldr mar,dia
	cpy dib
	str
	returnb

; leave_ret -- leaf, reached by `leave` (plain jmp). Pops the saved return
; address back into RAM[255:254], then returns through it.
; Inputs: RAM[SPADDR] = SP (LSB at [SP], MSB at [SP+1])
; Outputs: RAM[254/255] restored; RAM[SPADDR] = SP+2; control returns to the
;          caller of the routine that executed `leave`
; Clobbers: dr, dia, dib, dob, mar, cf, zf, RAM[SPADDR/254/255]
leave_ret:
	loda SPADDR
	ldr mar,dia
	lodb
	cpy dib
	str 254
	loda SPADDR
	inc dia
	tfr dia,SPADDR
	ldr mar,dia
	lodb
	cpy dib
	str 255
	loda SPADDR
	inc dia
	tfr dia,SPADDR
	return
	end
