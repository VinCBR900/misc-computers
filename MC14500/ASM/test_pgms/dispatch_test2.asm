; Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
; dispatch_test2.asm -- v1.0
; Usage: Phase 3 statement-dispatch test for the MC14500 Tiny BASIC port.
; Corrects dispatch_test.asm's dispatch algorithm to match pBASIC's real
; one (reviewed from pBASIC65c02.asm's MATCH_DISPATCH/DO_LET):
;
;   - Peek the SECOND character of the line. If it is NOT a letter
;     (A-Z), the line can't be a multi-letter keyword -- vars are a
;     single letter, so this is an implicit assignment: buffer[0] IS
;     the variable name. There is no "LET" keyword anywhere, typed or
;     dispatched to -- pBASIC's DO_LET is just that routine's name.
;   - Only if the second character IS a letter does it even attempt a
;     keyword match, comparing the FIRST character against the initial
;     statement set (I/P/G/W/R).
;
; The letter test is pBASIC's own SBC+CMP trick, carried over to this
; chip's one arithmetic primitive: compute (buffer[1]-'A'); if that
; naturally wraps because buffer[1]<'A', the wrapped value is also
; >=26, so a single "diff>=26" check (via a second subtract) correctly
; rejects both out-of-range directions in one comparison -- no need for
; two independent bounds checks.
;
; Doesn't execute anything yet -- for a keyword match, echoes the
; statement name recognized; for implicit assignment, echoes "VAR="
; using the actual variable letter typed, proving the discrimination
; genuinely depends on the second character and not just the first.
;
; RAM layout (page 0): same as dispatch_test.asm, plus:
;   23     -- scratch: value round-trip for the letter-range check
;   24     -- scratch: second round-trip for the letter-range check
;
; History:
;   v1.0 -- initial version, replacing dispatch_test.asm's first-attempt
;           (first-character-only, with a "LET" fallback) dispatch.

BUFBASE equ 30
BUF1 equ 31
IDXADDR equ 21
RXADDR equ 20
ADDRTMP equ 22
SCRATCH1 equ 23
SCRATCH2 equ 24
CR equ 13
LF equ 10

start:
	setup
	page 0

newline:
	txi 0x3E   ; '>'
	txi 0x20   ; ' '

	ldi mar,IDXADDR
	ldi dob,0
	str            ; index = 0

readchar:
	call rxbyte
	loda RXADDR
	eqli dia,CR
	jz is_cr       ; zf=1 (equal) -> it IS CR

	; --- normal character: store at buffer[index], echo it, index++
	lodb RXADDR       ; dib = received byte (mar=RXADDR, irrelevant yet)

	loda IDXADDR
	adi dia,BUFBASE   ; dob = BUFBASE + index
	tfr dia,ADDRTMP   ; dia = dob (round trip via RAM[22])
	ldr mar,dia       ; mar = BUFBASE + index (nothing after this may
	                  ; touch mar before the str below)

	cpy dib           ; dib -> dob (doesn't touch mar)
	str               ; RAM[mar] = received byte

	loda RXADDR       ; reload for echo
	txd

	loda IDXADDR
	adi dia,1         ; dob = index + 1
	ldi mar,IDXADDR
	str               ; index = index + 1

	jmp readchar

; --- line complete: is buffer[1] a letter? (pBASIC's real test)
is_cr:
	loda BUF1
	ldi dob,65          ; 'A'
	tfr dib,SCRATCH1
	sub                  ; dob = buffer[1] - 'A' (wraps if buffer[1]<'A')
	tfr dia,SCRATCH2       ; dia = that difference
	ldi dob,26
	tfr dib,SCRATCH1
	sub                      ; dob = diff - 26; cf=1 if diff>=26
	jc not_letter             ; not in 'A'-'Z' -> implicit assignment

	; --- buffer[1] IS a letter: try the keyword set (first char only)
	loda BUFBASE
	eqli dia,73     ; 'I'
	jz do_if
	loda BUFBASE
	eqli dia,80     ; 'P'
	jz do_print
	loda BUFBASE
	eqli dia,71     ; 'G'
	jz do_goto
	loda BUFBASE
	eqli dia,87     ; 'W'
	jz do_wr
	loda BUFBASE
	eqli dia,82     ; 'R'
	jz do_run

	txi 0x3F   ; '?' -- letter-shaped but no keyword matched (not a
	jmp done_dispatch ; case pBASIC's grammar defines either; flag it)

not_letter:
	; implicit assignment: buffer[0] is the variable name
	loda BUFBASE
	txd              ; echo the variable letter itself
	txi 0x3D         ; '='
	jmp done_dispatch

do_if:
	txi 73
	txi 70   ; 'F'
	jmp done_dispatch
do_print:
	txi 80
	txi 82
	jmp done_dispatch
do_goto:
	txi 71
	txi 79   ; 'O'
	jmp done_dispatch
do_wr:
	txi 87
	txi 82
	jmp done_dispatch
do_run:
	txi 82
	txi 85   ; 'U'

done_dispatch:
	txi CR
	txi LF
	jmp newline

; rxbyte -- receives one byte over UART_rx and leaves it in RAM[20].
; NOTE: does not leave the byte in dia -- return clobbers dia as its own
; scratch space to reconstruct dr, so the caller must reload RAM[20]
; itself after the call returns.
; Inputs: none (polls I/O address 10 directly)
; Outputs: received byte in RAM[20]
; Clobbers: dr, dob, dia, mar, RAM[20], RAM[254], RAM[255]
rxbyte:
rx_wait:
	ldi dr,rx_wait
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
	str 20
	return
	end
