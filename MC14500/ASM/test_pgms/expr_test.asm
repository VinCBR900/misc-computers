; Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
; expr_test.asm -- v1.0
; Usage: validates the expression evaluator for the MC14500 Tiny BASIC port
; (EXPR/EXPR2 equivalents) together with the math library. Run with +hex.
; All routines here are candidates for the interpreter.
;
; Grammar (strictly left to right, no precedence, as pBASIC):
;     expr  := atom { ('+' | '-' | '=') atom }
;     atom  := [ '-' ] atom0                  (one unary minus; "--5" is not
;                                              supported until parentheses/
;                                              recursion land)
;     atom0 := decimal number | variable A..Z
; Spaces are skipped before every atom and operator. '=' yields $FFFF (true)
; or 0 (false), as in pBASIC. The result is in T0 (signed 16-bit, wraps);
; IP ends at the first character that is not part of the expression; RAM[ERR]
; is 0, or 1 if an atom was neither a digit nor a letter A-Z (that atom is 0
; and IP is not advanced past it). Math library: sub16 (T0 = T1 - T0) is the
; one subtract primitive; add16 = sub16 of neg16; there is no 16-bit adder.
;
; Each case writes the text to the line buffer (page 0, address 84) and prints
; four bytes: T0 high, T0 low, IP low (84 = 0x54 is the buffer start), ERR.
; Variables preset: A=10, B=300, Y=$1234, Z=-1 ($FFFF).
; Expected (value, IP low, ERR): computed by an independent Python reference
; evaluator (same grammar, written separately from this code), not read back
; from the program:
;
;   input          T0     IP  ERR
;   "5"            0005  55  00
;   "1+2"          0003  57  00
;   "10-3"         0007  58  00
;   "3-10"         fff9  58  00
;   "A+B"          0136  57  00
;   "-5"           fffb  56  00
;   "1+2-3+4"      0004  5b  00
;   "7 - 2 + 1"    0006  5d  00
;   "5=5"          ffff  57  00
;   "5=6"          0000  57  00
;   "A=10"         ffff  58  00
;   "1+2=3"        ffff  59  00
;   "1=1+1"        0000  59  00
;   "-A"           fff6  56  00
;   "65535+1"      0000  5b  00
;   "5 X"          0005  56  00
;   "Z+2"          0001  57  00
;   "+"            0000  55  01
;   "10-3-2"       0005  5a  00
;   "100+200+300"  0258  5f  00
;   "1000-1"       03e7  5a  00
;   "30000+30000"  ea60  5f  00
;   "Y"            1234  55  00
;   "Y-Z"          1235  57  00
;   "a"            0000  54  01
;   "@"            0000  54  01
;   "["            0000  54  01
;   "5="           0000  56  01
;   "  8+  1"      0009  5b  00
;   "0-0"          0000  57  00
;   "-0"           0000  56  00
;   "-256"         ff00  58  00
;   "32767+1"      8000  5b  00
;   "A-B"          fede  57  00
;   "B+B+B"        0384  59  00
;   "A"            000a  55  00
;   "Z"            ffff  55  00
;   "256=0"        0000  59  00
;   "0=256"        0000  59  00
;   "300=B"        ffff  59  00
;   then one last byte, fa = the stack pointer (250) back where it began.
;
; RAM layout (page 0, per the approved map):
;   0-1 T0 (result / right operand)   2-3 T1 (left operand for add/sub/eq)
;   4-5 T2 (left operand held across the right atom)
;   8-9 IP   14 CHAR   15 DIGIT   16 ERR   17 VAROFF
;   32-83 VARS (A..Z, lo then hi)   84.. line buffer   250 SPADDR
;   252-255 call slots B / A
;
; History:
;   v1.0 -- initial version (step 7a of the port).

T0LO equ 0
T0HI equ 1
T1LO equ 2
T1HI equ 3
T2LO equ 4
T2HI equ 5
IPLO equ 8
IPHI equ 9
CHAR equ 14
DIGIT equ 15
ERR equ 16
VAROFF equ 17
VARS equ 32
SPADDR equ 250

start:
	setup
	page 0
	ldmi SPADDR,250

	; variables
	ldmi 32,10           ; A = 10
	ldmi 33,0
	ldmi 34,44           ; B = 300 = $012C
	ldmi 35,1
	ldmi 80,0x34         ; Y = $1234
	ldmi 81,0x12
	ldmi 82,0xFF         ; Z = -1
	ldmi 83,0xFF

	; "5"
	ldmi 84,0x35
	ldmi 85,0x0D
	call run
	; "1+2"
	ldmi 84,0x31
	ldmi 85,0x2B
	ldmi 86,0x32
	ldmi 87,0x0D
	call run
	; "10-3"
	ldmi 84,0x31
	ldmi 85,0x30
	ldmi 86,0x2D
	ldmi 87,0x33
	ldmi 88,0x0D
	call run
	; "3-10"
	ldmi 84,0x33
	ldmi 85,0x2D
	ldmi 86,0x31
	ldmi 87,0x30
	ldmi 88,0x0D
	call run
	; "A+B"
	ldmi 84,0x41
	ldmi 85,0x2B
	ldmi 86,0x42
	ldmi 87,0x0D
	call run
	; "-5"
	ldmi 84,0x2D
	ldmi 85,0x35
	ldmi 86,0x0D
	call run
	; "1+2-3+4"
	ldmi 84,0x31
	ldmi 85,0x2B
	ldmi 86,0x32
	ldmi 87,0x2D
	ldmi 88,0x33
	ldmi 89,0x2B
	ldmi 90,0x34
	ldmi 91,0x0D
	call run
	; "7 - 2 + 1"
	ldmi 84,0x37
	ldmi 85,0x20
	ldmi 86,0x2D
	ldmi 87,0x20
	ldmi 88,0x32
	ldmi 89,0x20
	ldmi 90,0x2B
	ldmi 91,0x20
	ldmi 92,0x31
	ldmi 93,0x0D
	call run
	; "5=5"
	ldmi 84,0x35
	ldmi 85,0x3D
	ldmi 86,0x35
	ldmi 87,0x0D
	call run
	; "5=6"
	ldmi 84,0x35
	ldmi 85,0x3D
	ldmi 86,0x36
	ldmi 87,0x0D
	call run
	; "A=10"
	ldmi 84,0x41
	ldmi 85,0x3D
	ldmi 86,0x31
	ldmi 87,0x30
	ldmi 88,0x0D
	call run
	; "1+2=3"
	ldmi 84,0x31
	ldmi 85,0x2B
	ldmi 86,0x32
	ldmi 87,0x3D
	ldmi 88,0x33
	ldmi 89,0x0D
	call run
	; "1=1+1"
	ldmi 84,0x31
	ldmi 85,0x3D
	ldmi 86,0x31
	ldmi 87,0x2B
	ldmi 88,0x31
	ldmi 89,0x0D
	call run
	; "-A"
	ldmi 84,0x2D
	ldmi 85,0x41
	ldmi 86,0x0D
	call run
	; "65535+1"
	ldmi 84,0x36
	ldmi 85,0x35
	ldmi 86,0x35
	ldmi 87,0x33
	ldmi 88,0x35
	ldmi 89,0x2B
	ldmi 90,0x31
	ldmi 91,0x0D
	call run
	; "5 X"
	ldmi 84,0x35
	ldmi 85,0x20
	ldmi 86,0x58
	ldmi 87,0x0D
	call run
	; "Z+2"
	ldmi 84,0x5A
	ldmi 85,0x2B
	ldmi 86,0x32
	ldmi 87,0x0D
	call run
	; "+"
	ldmi 84,0x2B
	ldmi 85,0x0D
	call run
	; "10-3-2"
	ldmi 84,0x31
	ldmi 85,0x30
	ldmi 86,0x2D
	ldmi 87,0x33
	ldmi 88,0x2D
	ldmi 89,0x32
	ldmi 90,0x0D
	call run
	; "100+200+300"
	ldmi 84,0x31
	ldmi 85,0x30
	ldmi 86,0x30
	ldmi 87,0x2B
	ldmi 88,0x32
	ldmi 89,0x30
	ldmi 90,0x30
	ldmi 91,0x2B
	ldmi 92,0x33
	ldmi 93,0x30
	ldmi 94,0x30
	ldmi 95,0x0D
	call run
	; "1000-1"
	ldmi 84,0x31
	ldmi 85,0x30
	ldmi 86,0x30
	ldmi 87,0x30
	ldmi 88,0x2D
	ldmi 89,0x31
	ldmi 90,0x0D
	call run
	; "30000+30000"
	ldmi 84,0x33
	ldmi 85,0x30
	ldmi 86,0x30
	ldmi 87,0x30
	ldmi 88,0x30
	ldmi 89,0x2B
	ldmi 90,0x33
	ldmi 91,0x30
	ldmi 92,0x30
	ldmi 93,0x30
	ldmi 94,0x30
	ldmi 95,0x0D
	call run
	; "Y"
	ldmi 84,0x59
	ldmi 85,0x0D
	call run
	; "Y-Z"
	ldmi 84,0x59
	ldmi 85,0x2D
	ldmi 86,0x5A
	ldmi 87,0x0D
	call run
	; "a"
	ldmi 84,0x61
	ldmi 85,0x0D
	call run
	; "@"
	ldmi 84,0x40
	ldmi 85,0x0D
	call run
	; "["
	ldmi 84,0x5B
	ldmi 85,0x0D
	call run
	; "5="
	ldmi 84,0x35
	ldmi 85,0x3D
	ldmi 86,0x0D
	call run
	; "  8+  1"
	ldmi 84,0x20
	ldmi 85,0x20
	ldmi 86,0x38
	ldmi 87,0x2B
	ldmi 88,0x20
	ldmi 89,0x20
	ldmi 90,0x31
	ldmi 91,0x0D
	call run
	; "0-0"
	ldmi 84,0x30
	ldmi 85,0x2D
	ldmi 86,0x30
	ldmi 87,0x0D
	call run
	; "-0"
	ldmi 84,0x2D
	ldmi 85,0x30
	ldmi 86,0x0D
	call run
	; "-256"
	ldmi 84,0x2D
	ldmi 85,0x32
	ldmi 86,0x35
	ldmi 87,0x36
	ldmi 88,0x0D
	call run
	; "32767+1"
	ldmi 84,0x33
	ldmi 85,0x32
	ldmi 86,0x37
	ldmi 87,0x36
	ldmi 88,0x37
	ldmi 89,0x2B
	ldmi 90,0x31
	ldmi 91,0x0D
	call run
	; "A-B"
	ldmi 84,0x41
	ldmi 85,0x2D
	ldmi 86,0x42
	ldmi 87,0x0D
	call run
	; "B+B+B"
	ldmi 84,0x42
	ldmi 85,0x2B
	ldmi 86,0x42
	ldmi 87,0x2B
	ldmi 88,0x42
	ldmi 89,0x0D
	call run
	; "A"
	ldmi 84,0x41
	ldmi 85,0x0D
	call run
	; "Z"
	ldmi 84,0x5A
	ldmi 85,0x0D
	call run
	; "256=0"
	ldmi 84,0x32
	ldmi 85,0x35
	ldmi 86,0x36
	ldmi 87,0x3D
	ldmi 88,0x30
	ldmi 89,0x0D
	call run
	; "0=256"
	ldmi 84,0x30
	ldmi 85,0x3D
	ldmi 86,0x32
	ldmi 87,0x35
	ldmi 88,0x36
	ldmi 89,0x0D
	call run
	; "300=B"
	ldmi 84,0x33
	ldmi 85,0x30
	ldmi 86,0x30
	ldmi 87,0x3D
	ldmi 88,0x42
	ldmi 89,0x0D
	call run

	; stack must be balanced
	loda SPADDR
	txd

halt:
	jmp halt

; run -- non-leaf. IP = 84 (page 0), evaluate, report.
; Inputs: line buffer at 84   Outputs: serial T0hi, T0lo, IPlo, ERR
; Clobbers: everything expr/report clobber, RAM[IPLO/IPHI]
run:
	enter
	ldmi IPLO,84
	ldmi IPHI,0
	call expr
	call report
	leave

; report -- leaf. Transmits T0 high, T0 low, IP low, ERR.
; Inputs: RAM[T0HI], RAM[T0LO], RAM[IPLO], RAM[ERR]   Outputs: 4 serial bytes
; Clobbers: dr, dia, dob, mar, RAM[254/255] (via call/return)
report:
	loda T0HI
	txd
	loda T0LO
	txd
	loda IPLO
	txd
	loda ERR
	txd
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

; atom0 -- non-leaf. Decimal number (pnum) or variable A..Z (varload).
; Anything else: ERR = 1, T0 = 0, IP not advanced.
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
	call varload         ; cf = 1: not a letter (ERR set, T0 = 0)
	jc at_end
	call incip           ; consume the variable letter
at_end:
	leave

; varload -- leaf. T0 = value of the variable named by RAM[CHAR].
; Inputs:  RAM[CHAR]
; Outputs: letter 'A'..'Z': T0 = variable, cf = 0.  Otherwise ERR = 1,
;          T0 = 0, cf = 1.
; Clobbers: dr, dia, dib, dob, mar, cf, zf, rr, RAM[VAROFF, 254/255]
varload:
	loda CHAR
	sui dia,0x41         ; dob = CHAR-'A'; cf = 0 if CHAR < 'A'
	jnc vl_bad
	tfr dia,VAROFF       ; RAM[VAROFF] = CHAR-'A'
	sui dia,26           ; cf = 1 if CHAR-'A' >= 26
	jc vl_bad
	loda VAROFF
	lsl dia              ; dob = 2*(CHAR-'A')
	tfr dia,VAROFF
	adi dia,VARS         ; dob = address of the low byte
	tfr dia,VAROFF
	ldr mar,dia          ; mar = address of the low byte
	loda                 ; bare: dia = RAM[mar]
	cpy dia
	str T0LO
	loda VAROFF
	inc dia              ; dob = address of the high byte
	tfr dia,VAROFF
	ldr mar,dia
	loda
	cpy dia
	str T0HI
	clc
	return
vl_bad:
	ldmi ERR,1
	ldmi T0LO,0
	ldmi T0HI,0
	sec
	return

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
