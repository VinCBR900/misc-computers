; Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
; echo_loop_test.asm -- v1.0
; Usage: Phase 3 step 1 building block for the MC14500 Tiny BASIC port.
; Repeatedly receives one byte and echoes it straight back, looping
; forever. Exercises `call`/`return` for the first time (rxbyte as a
; proper subroutine) alongside the RX path from rx_test.asm, proving both
; work together before building the real line-buffering REPL on top.
;
; History:
;   v1.0 -- initial version.
;   v1.1 -- fixed: `return` uses dia as its own scratch space to
;           reconstruct dr, clobbering it. rxbyte no longer tries to
;           leave the result in dia across the call; the main loop
;           reloads RAM[20] itself after `call rxbyte` returns.

start:
	setup
	page 0

loop:
	call rxbyte
	loda 20     ; return clobbers dia as its own scratch space, so
	txd         ; reload the received byte here rather than trust
	jmp loop    ; it survived the call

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
