; Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
; sub16_test.asm -- v1.0
; Usage: Phase 3 math-library building block. Validates a 16-bit
; subtract-with-borrow-chain built from the existing 8-bit sub/suc
; macros (sub for the low byte, bare suc for the high byte, letting cf
; carry the borrow across) -- confirmed to be the chaining convention
; mandelbrot.asm itself already uses for its 32-bit math (sub once,
; suc for each further byte).
;
; This is the one primitive the whole 16-bit math library is built on
; per Vincent's design: A+B is computed as A-(0-B), so there is no
; separate 16-bit add routine to write or validate -- only this
; subtract chain, plus a negate (0-X) built from the same chain. Mul
; from repeated add, div from repeated subtract, come later.
;
; Computes 1000 - 300 = 700 using fixed RAM operands, and prints the
; result as two raw bytes (low then high) -- there's no decimal-to-ASCII
; routine yet, so this only proves the arithmetic, not any output
; formatting.
;
; RAM layout (page 0):
;   40,41 -- operand A, low/high (1000 = 0x03E8)
;   42,43 -- operand B, low/high (300  = 0x012C)
;   44,45 -- result,   low/high (expect 700 = 0x02BC: low=188, high=2)
;
; History:
;   v1.0 -- initial version.

start:
	setup
	page 0

	; A = 1000 (0x03E8): low=232, high=3
	ldi mar,40
	ldi dob,232
	str
	ldi mar,41
	ldi dob,3
	str

	; B = 300 (0x012C): low=44, high=1
	ldi mar,42
	ldi dob,44
	str
	ldi mar,43
	ldi dob,1
	str

	; low byte: A_lo - B_lo (sub sets up the initial borrow itself)
	loda 40
	lodb 42
	sub
	ldi mar,44
	str          ; result_lo = dob

	; high byte: A_hi - B_hi - borrow (suc reuses cf from the sub above)
	loda 41
	lodb 43
	suc
	ldi mar,45
	str          ; result_hi = dob

	; print result bytes raw (low then high)
	loda 44
	txd
	loda 45
	txd

halt:
	jmp halt
	end
