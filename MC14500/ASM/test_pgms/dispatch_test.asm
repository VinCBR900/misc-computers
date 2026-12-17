; Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
; dispatch_test.asm -- v1.0
; Usage: Phase 3 statement-dispatch test for the MC14500 Tiny BASIC port.
; Builds on repl_line_test.asm's read-line loop. After a line is read,
; matches the FIRST character of the buffer against the initial
; statement set (I=IF, P=PRINT, G=GOTO, W=WR, R=RUN), matching only the
; first character per pBASIC's convention. No match -> implicit LET
; (assignment). Doesn't execute anything yet -- echoes back a short
; label naming what it recognized, proving the dispatch chain works
; before real statement handlers are built on top of it.
;
; RAM layout (page 0): same as repl_line_test.asm --
;   20     -- scratch: last byte received (written by rxbyte)
;   21     -- line buffer write index
;   22     -- scratch: address/value round-trip (tfr)
;   30-45  -- 16-byte line buffer
;
; History:
;   v1.0 -- initial version.
;   v1.1 -- fixed: `loda $a` resets mar as a side effect, so reloading
;           the received byte via `loda RXADDR` right before `str` was
;           clobbering the just-computed buffer address -- the line
;           buffer was never actually written, which this file's own
;           dispatch comparisons exposed (always fell through to LET).
;           Character now parked in dib so nothing between
;           `ldr mar,dia` and `str` can touch mar.

BUFBASE equ 30
IDXADDR equ 21
RXADDR equ 20
ADDRTMP equ 22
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
	; NOTE: `loda $a` resets mar as a side effect (it's `ldi mar,$a` +
	; bare loda), so the received byte has to be parked in dib -- not
	; reloaded via loda -- or it clobbers the computed buffer address
	; right before the store ever runs.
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

; --- line complete: dispatch on buffer[0]'s first character.
; eqli consumes dia, so it's reloaded before every comparison attempt.
is_cr:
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

	txi 76   ; 'L'
	txi 69   ; 'E'
	txi 84   ; 'T'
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
