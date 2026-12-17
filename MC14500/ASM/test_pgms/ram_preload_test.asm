; Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
; ram_preload_test.asm -- v1.0
; Usage: checks the testbench's +ram=<file> preload (tb.v v1.3): the bytes in the
; hex image, given in LOGICAL (page, offset) order, must be read back by the
; program at those addresses. Run with +hex +ram=<image> where the image is
; test_pgms/ram_preload_test.hex.
;
; Image: page 0 offsets 0,1 = 11 22; page 1 offsets 0,1 = 33 44; page 1
; offset 0x55 = A5; page 7 offset 0xFF = 55. Page 2 offset 5 is not in the
; image and must read 00.
;
; Expected output (hex):  11 22 33 44 a5 55 00
;
; History:
;   v1.0 -- initial version.

IPLO equ 8
IPHI equ 9
CHAR equ 14

start:
	setup
	page 0
	ldmi IPLO,0
	ldmi IPHI,0
	call fetch
	call putc
	ldmi IPLO,1
	call fetch
	call putc
	ldmi IPLO,0
	ldmi IPHI,1
	call fetch
	call putc
	ldmi IPLO,1
	call fetch
	call putc
	ldmi IPLO,0x55
	call fetch
	call putc
	ldmi IPLO,0xFF
	ldmi IPHI,7
	call fetch
	call putc
	ldmi IPLO,5
	ldmi IPHI,2
	call fetch
	call putc
halt:
	jmp halt

; fetch -- leaf. CHAR = RAM[IPHI:IPLO].
; Inputs: RAM[IPLO], RAM[IPHI]   Outputs: RAM[CHAR]; page latch back at 0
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

; putc -- leaf. Transmits RAM[CHAR].
; Clobbers: dr, dia, dob, mar, RAM[254/255] (via call/return)
putc:
	loda CHAR
	txd
	return
	end
