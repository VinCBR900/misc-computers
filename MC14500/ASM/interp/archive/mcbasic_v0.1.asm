; Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
; mcbasic.asm -- v0.1
; MC14500 Tiny BASIC (pBASIC-derived), immediate mode. Assemble from the ASM
; directory:  mono asm.exe interp/mcbasic.asm
;
; Usage: serial terminal on the UART (UART_rx = I/O 10). The prompt is "> ".
; A line is echoed as typed (CR ends it; the buffer holds 40 characters, extra
; ones are ignored; no backspace). Statements, recognised as in pBASIC (the
; SECOND character decides: not a letter A-Z means implicit assignment, a
; letter means a keyword matched by its first letter only):
;     A=<expr>              assignment, no LET keyword
;     PRINT item[;item...]  item = "text" or <expr>; a trailing ';' suppresses
;                           the final newline
;     WR <expr>             write the low byte of <expr> as one character
;     (IF, GOTO, RUN are recognised later; today they give !0)
; <expr>: decimal numbers, variables A-Z, one unary minus, binary + - =
; strictly left to right (no precedence); = yields -1 (true) or 0. Values are
; signed 16-bit and wrap. Errors print "!c" on their own line: 0 syntax or
; bad expression, 4 bad variable name (pBASIC's codes).
;
; KNOWN LIMITATIONS (keep in step with the code):
;   - 16-bit signed integers, no overflow detection; literals wrap mod 65536.
;   - Operators = + - and one unary minus only; no parentheses, * or /.
;   - Immediate mode only (no program store yet): IF, GOTO, RUN, LIST absent.
;   - Variables A-Z, one letter; keywords matched by first letter only.
;   - 40-character input line, no editing keys, no input buffering: the
;     terminal must send characters slowly enough for the echo to finish.
;   - Serial timing constants are uncalibrated placeholders.
;
; Page-0 map (approved): 0-7 T0-T3 scratch words (lo,hi); 8-9 IP; 14.. misc
; scratch; 32-83 VARS A-Z; 84-124 IBUF; 154-249 stack; 250 SPADDR; 252-255 call
; slots. Software call stack: see instructions.md ("enter"/"leave").
;
; History:
;   v0.1 -- first immediate-mode interpreter (step 7c): getline, dispatch,
;           assignment, PRINT, WR, PRT16, error codes. Routines come from the
;           validated tests (page_ptr_test, pnum_test, expr_test); the
;           interpreter is tested by transcripts (test_pgms/interp_test.sh
;           cases, see HANDOVER.md).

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

main:
	ldmi IOCH,0x3E       ; '>'
	call putc
	ldmi IOCH,0x20       ; ' '
	call putc
	call getline
	ldmi IPLO,84
	ldmi IPHI,0
	call dispatch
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
	call isdigit
	jc at_nd             ; cf = 1: not a digit
	call pnum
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

; dispatch -- non-leaf. Executes the statement in IBUF (IP = 84).
; pBASIC's rule: look at the SECOND character. Not a letter: implicit
; assignment to the variable named by the first. A letter: keyword by first
; letter (P = PRINT, W = WR); others are not implemented yet (ERR '0').
; Inputs: IP -> start of line   Outputs: statement executed, ERR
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
	loda FIRST
	eqli dia,0x50        ; 'P'
	jz dsp_print
	loda FIRST
	eqli dia,0x57        ; 'W'
	jz dsp_wr
	ldmi ERR,0x30        ; I, G, R and anything else: not yet
	leave
dsp_print:
	call skipword
	call stmt_print
	leave
dsp_wr:
	call skipword
	call stmt_wr
	leave
dsp_let:
	call stmt_let
dsp_end:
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

; expr -- non-leaf. Evaluates an expression at IP into T0 (grammar above).
; Inputs:  RAM[IPLO], RAM[IPHI]
; Outputs: RAM[T0LO/HI] = value, IP advanced, RAM[ERR] = 0/1
; Clobbers: everything atom/getrhs/add16/sub16/eq16 clobber
expr:
	enter
	ldmi ERR,0
	call atom
ex_lp:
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
