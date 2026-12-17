; Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
; page_test.asm -- v1.0
; Usage: validates the v1.1 page-select RAM extension.
; Writes 'A' (0x41) to RAM address 10 on page 0, then 'Z' (0x5A) to the
; SAME RAM address 10 on page 1, then reads both back and transmits them
; over serial. A working page register prints "AZ"; if paging were broken
; (e.g. the page bits aliasing some other register) both reads would come
; back identical instead.
;
; History:
;   v1.0 -- initial version, for Vincent's MC14500 Tiny BASIC port.

start:
	setup

	page 0
	ldi mar,10
	ldi dob,0x41
	str

	page 1
	ldi mar,10
	ldi dob,0x5A
	str

	page 0
	loda 10
	txd

	page 1
	loda 10
	txd

halt:
	jmp halt
	end
