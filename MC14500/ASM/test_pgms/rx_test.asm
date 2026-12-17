; Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
; rx_test.asm -- v1.0
; Usage: validates the v1.1 UART_rx addition. Waits for one byte on the
; new async serial input (I/O address 10), then echoes it straight back
; out over the existing TX line. A correct receive shows up as the same
; byte reflected back.
;
; NOTE: rxdelh/rxdel (in macros.txt) use placeholder NOP counts, not yet
; calibrated against a real target clock frequency -- see accompanying
; notes. This test's stimulus timing (tb.v) is built to match those same
; placeholder counts, so it validates the *logic*, not real-hardware
; baud timing.
;
; History:
;   v1.0 -- initial version, for Vincent's MC14500 Tiny BASIC port.

start:
	setup
	page 0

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

	ldi mar,20
	str
	loda 20
	txd

halt:
	jmp halt
	end
