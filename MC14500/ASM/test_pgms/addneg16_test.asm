; Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
; addneg16_test.asm -- v1.0
; Usage: Phase 3 math-library building block. Validates NEGATE16(X) =
; 0 - X, and ADD16(A,B) = SUB16(A, NEGATE16(B)) -- both built entirely
; from the sub/suc chain validated in sub16_test.asm. Per Vincent's
; design, this is the whole addition primitive: there is no separate
; 16-bit add routine anywhere.
;
; Test 1: negate(300) -> expect 65236 (0xFED4: low=212, high=254)
; Test 2: 300 + 150 = 450, via 300 - negate(150) -> expect 450
;         (0x01C2: low=194, high=1)
;
; RAM layout (page 0): 40-49, all scratch, reused between the two tests.
;
; History:
;   v1.0 -- initial version.

start:
	setup
	page 0

	; --- Test 1: negate(300) = 0 - 300 ---
	ldi mar,40
	ldi dob,0
	str
	ldi mar,41
	ldi dob,0
	str
	ldi mar,42        ; B = 300 (low=44, high=1)
	ldi dob,44
	str
	ldi mar,43
	ldi dob,1
	str

	loda 40
	lodb 42
	sub
	ldi mar,44
	str
	loda 41
	lodb 43
	suc
	ldi mar,45
	str

	loda 44
	txd
	loda 45
	txd

	; --- Test 2: 300 + 150 via 300 - negate(150) ---
	ldi mar,40        ; A = 0 (for the negation)
	ldi dob,0
	str
	ldi mar,41
	ldi dob,0
	str
	ldi mar,42        ; B = 150 (low=150, high=0)
	ldi dob,150
	str
	ldi mar,43
	ldi dob,0
	str

	loda 40
	lodb 42
	sub
	ldi mar,44        ; negB_lo
	str
	loda 41
	lodb 43
	suc
	ldi mar,45        ; negB_hi
	str

	ldi mar,46        ; A2 = 300 (low=44, high=1)
	ldi dob,44
	str
	ldi mar,47
	ldi dob,1
	str

	loda 46
	lodb 44           ; A2 - negB = A2 + 150
	sub
	ldi mar,48
	str
	loda 47
	lodb 45
	suc
	ldi mar,49
	str

	loda 48
	txd
	loda 49
	txd

halt:
	jmp halt
	end
