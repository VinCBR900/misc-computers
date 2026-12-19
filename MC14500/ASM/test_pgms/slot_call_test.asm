; Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
; slot_call_test.asm -- v1.0
; Usage: validates `calls name,H,L` (macros.txt, instructions.md v1.6): a call
; that writes the return address into a routine's OWN two cells H (MSB) and L
; (LSB) instead of RAM[255:254], so a non-leaf routine needs no enter/leave.
; The routine returns with `return H,L`.
;
; Test: outer (slot OUTH/OUTL) prints 'a', calls inner (slot INH/INL), and
;   leaves through one of two exits depending on FLAG. inner prints 'b' 'B'.
;   Every putc is a plain call, so RAM[255:254] is overwritten while outer and
;   inner are active; their own slots must still return correctly.
;   (1) FLAG=1: calls outer              -> a b B A
;   (2) FLAG=0: calls outer from a second site, early exit -> a b B
;   (3) plain call of putc from main     -> M
;   (4) calls inner directly from main   -> b B
;   (5) final 'Z' proves main resumed.
; Expect (hex): 61 62 42 41 61 62 42 4d 62 42 5a
;
; RAM layout (page 0): 20 CHAR, 21 FLAG, 60/61 OUTH/OUTL, 62/63 INH/INL,
;   254/255 call slot A (plain call/return).
;
; History:
;   v1.0 -- initial version.

CHAR equ 20
FLAG equ 21
OUTH equ 60
OUTL equ 61
INH equ 62
INL equ 63

start:
	setup
	page 0
	ldmi FLAG,1
	calls outer,OUTH,OUTL        ; (1)
	ldmi FLAG,0
	calls outer,OUTH,OUTL        ; (2) a second call site
	ldmi CHAR,0x4D               ; 'M'
	call putc                    ; (3)
	calls inner,INH,INL          ; (4) directly from main
	ldmi CHAR,0x5A               ; 'Z'
	call putc                    ; (5)
halt:
	jmp halt

; outer -- non-leaf with a private return slot (OUTH/OUTL).
; Inputs: RAM[FLAG] (0: skip the final 'A')   Outputs: serial "abB" + "A" if FLAG
; Clobbers: dr, dia, dib, dob, mar, rr, RAM[CHAR, 254/255, INH, INL]
outer:
	ldmi CHAR,0x61               ; 'a'
	call putc
	calls inner,INH,INL
	loda FLAG
	eqli dia,0
	jz out_ret                   ; FLAG = 0: early exit
	ldmi CHAR,0x41               ; 'A'
	call putc
out_ret:
	return OUTH,OUTL

; inner -- non-leaf with a private return slot (INH/INL).
; Inputs: none   Outputs: serial "bB"
; Clobbers: dr, dia, dib, dob, mar, rr, RAM[CHAR, 254/255]
inner:
	ldmi CHAR,0x62               ; 'b'
	call putc
	ldmi CHAR,0x42               ; 'B'
	call putc
	return INH,INL

; putc -- leaf. Transmits the byte in RAM[CHAR].
; Inputs: RAM[CHAR]   Outputs: one serial byte
; Clobbers: dr, dia, dob, mar, RAM[254/255] (via call/return)
putc:
	loda CHAR
	txd
	return
