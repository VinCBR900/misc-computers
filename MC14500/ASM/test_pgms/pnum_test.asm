; Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
; pnum_test.asm -- v1.1
; Usage: validates unsigned decimal parsing for the MC14500 Tiny BASIC port
; (the PNUM equivalent). Routines skipsp / isdigit / shl16 / mul10add / pnum
; and the math library neg16 / sub16 / add16 below are candidates for the
; interpreter. Run with +hex.
;
; pnum parses ASCII digits at IP into T0 (16-bit, wraps modulo 65536 like
; pBASIC's PNUM -- there is no overflow error), advances IP past the last
; digit and stops, without consuming it, at the first non-digit. V = V*10+d
; is done by shifts, V = (V<<3) + (V<<1) + d, not by ten repeated adds. The
; additions go through add16, which is sub16 of the negation (A+B = A-(0-B)),
; so the program has no 16-bit adder of its own, per Vincent's design.
; skipsp (separate, as in pBASIC where callers peek past spaces first)
; advances IP over spaces.
;
; Each case writes a string into the line buffer (page 0, address 84) and
; prints three bytes: T0 high, T0 low, IP low (IP high stays 0).
;
;   input     T0 hi lo   IP lo   (84 = 0x54 is the start of the buffer)
;   "0"       00 00      55
;   "7"       00 07      55
;   "12345"   30 39      59
;   "65535"   ff ff      59
;   "65536"   00 00      59     (wraps)
;   "99999"   86 9f      59     (wraps: 99999 - 65536 = 34463 = 0x869F)
;   "99X"     00 63      56     (stops at X)
;   "X"       00 00      54     (no digits: T0 = 0, IP unmoved)
;   "259"     01 03      57     (carry out of the low byte when adding the digit:
;                                    25*10 = 0xFA, + 9 = 0x103)
;   "5:"      00 05      55     (':' is 0x3A, the first char above '9')
;   "5/"      00 05      55     ('/' is 0x2F, the last char below '0')
;   "  42"    00 2a      58     (skipsp first, then pnum)
;
; RAM layout (page 0, per the approved map):
;   0,1     T0LO, T0HI   -- parse result (pBASIC's T0)
;   2,3     T1LO, T1HI   -- left operand / scratch (2*T0 during multiply)
;   8,9     IPLO, IPHI   -- text pointer
;   14      CHAR         -- last fetched character
;   15      DIGIT        -- CHAR xor '0'; the digit value when < 10
;   84..    line buffer used by the test
;   250     SPADDR       -- software stack pointer (empty = 250)
;   252-255 call slots B / A
;
; History:
;   v1.0 -- initial version (step 6 of the port). Archived as
;           archive/pnum_test_v1.0.asm.
;   v1.1 -- mul10add rebuilt on the math library (neg16, sub16, add16)
;           instead of inline add/adc, honouring the one-subtract-primitive
;           decision; mul10add 940 -> see HANDOVER.md for sizes. Output
;           unchanged (same 12 cases).

T0LO equ 0
T0HI equ 1
T1LO equ 2
T1HI equ 3
IPLO equ 8
IPHI equ 9
CHAR equ 14
DIGIT equ 15
SPADDR equ 250
B0 equ 84
B1 equ 85
B2 equ 86
B3 equ 87
B4 equ 88

start:
	setup
	page 0
	ldmi SPADDR,250

	; "0"
	ldmi B0,0x30
	ldmi B1,0x0D
	call run
	; "7"
	ldmi B0,0x37
	call run
	; "12345"
	ldmi B0,0x31
	ldmi B1,0x32
	ldmi B2,0x33
	ldmi B3,0x34
	ldmi B4,0x35
	ldmi 89,0x0D
	call run
	; "65535"
	ldmi B0,0x36
	ldmi B1,0x35
	ldmi B2,0x35
	ldmi B3,0x33
	ldmi B4,0x35
	call run
	; "65536"
	ldmi B4,0x36
	call run
	; "99999"
	ldmi B0,0x39
	ldmi B1,0x39
	ldmi B2,0x39
	ldmi B3,0x39
	ldmi B4,0x39
	call run
	; "99X"
	ldmi B2,0x58
	call run
	; "X"
	ldmi B0,0x58
	call run
	; "259"
	ldmi B0,0x32
	ldmi B1,0x35
	ldmi B2,0x39
	ldmi B3,0x0D
	call run
	; "5:"
	ldmi B0,0x35
	ldmi B1,0x3A
	call run
	; "5/"
	ldmi B1,0x2F
	call run
	; "  42"
	ldmi B0,0x20
	ldmi B1,0x20
	ldmi B2,0x34
	ldmi B3,0x32
	ldmi B4,0x0D
	call run2

halt:
	jmp halt

; run -- non-leaf. IP = 84, parse a number, report.
; Inputs: line buffer at 84   Outputs: serial T0hi, T0lo, IPlo
; Clobbers: everything pnum/report clobber, RAM[IPLO/IPHI]
run:
	enter
	ldmi IPLO,84
	ldmi IPHI,0
	call pnum
	call report
	leave

; run2 -- as run, but skips leading spaces first.
run2:
	enter
	ldmi IPLO,84
	ldmi IPHI,0
	call skipsp
	call pnum
	call report
	leave

; report -- leaf. Transmits T0 high, T0 low, IP low.
; Inputs: RAM[T0HI], RAM[T0LO], RAM[IPLO]   Outputs: 3 serial bytes
; Clobbers: dr, dia, dob, mar, RAM[254/255] (via call/return)
report:
	loda T0HI
	txd
	loda T0LO
	txd
	loda IPLO
	txd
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
