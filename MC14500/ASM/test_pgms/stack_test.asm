; Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
; stack_test.asm -- v1.0
; Usage: validates the software call stack for the MC14500 Tiny BASIC port
; (macros callb/returnb/enter/leave in macros.txt, documented in
; instructions.md v1.2, plus the push_ret/leave_ret helpers below).
;
; Background: `call` keeps ONE return address (RAM 254/255), so a routine that
; itself calls another routine loses its own return address. A non-leaf
; routine therefore starts with `enter` (pushes RAM[254/255] onto a
; descending stack whose pointer lives in RAM[SPADDR]) and ends with `leave`
; (pops it back into 254/255 and does the `return`). The two helpers are
; reached through a SECOND call slot (RAM 252/253, `callb`/`returnb`), which
; is why they can run without disturbing slot 254/255. Helpers are leaves.
;
; Test: (1) a -> b -> c, each non-leaf, printing on the way down and up;
;       (2) rec(): recursion to a depth of 6 (dynamic depth, not unrolled);
;       (3) print the final stack pointer to prove push/pop are balanced.
; Expect (hex): 61 62 63 43 42 41   "abcCBA"
;               2a 2a 2a 2a 2a      "*****"  (descending)
;               23 23 23 23 23      "#####"  (unwinding)
;               4d                  "M"      (main resumed)
;               fa                  SP = 250 again (balanced)
;
; RAM layout (page 0):
;   20      -- CHAR: character for putc
;   21      -- CNT: recursion counter for rec
;   248-249 -- stack (first push lands at 249 hi / 248 lo; grows downward)
;   250     -- SPADDR: stack pointer (value 250 = empty)
;   252,253 -- call slot B (LSB, MSB), used only by enter/callb
;   254,255 -- call slot A (LSB, MSB), used by call/return
;
; History:
;   v1.0 -- initial version.

CHAR equ 20
CNT equ 21
SPADDR equ 250

start:
	setup
	page 0

	; stack empty: SP = 250
	ldi mar,SPADDR
	ldi dob,250
	str

	; --- part 1: three-deep nesting ---
	call a

	; --- part 2: recursion, depth 6 ---
	ldi mar,CNT
	ldi dob,5
	str
	call rec

	; --- main resumed ---
	ldi mar,CHAR
	ldi dob,0x4D     ; 'M'
	str
	call putc

	; --- part 3: stack pointer must be back at 250 ---
	loda SPADDR
	txd

halt:
	jmp halt

; a -- non-leaf. Prints 'a', calls b, prints 'A'.
; Inputs: none   Outputs: serial "aA" around b's output
; Clobbers: dr, dia, dib, dob, mar, cf, zf, RAM[CHAR/SPADDR/252-255]
a:
	enter
	ldi mar,CHAR
	ldi dob,0x61     ; 'a'
	str
	call putc
	call b
	ldi mar,CHAR
	ldi dob,0x41     ; 'A'
	str
	call putc
	leave

; b -- non-leaf. Prints 'b', calls c, prints 'B'.
; Inputs: none   Outputs: serial "bB" around c's output
; Clobbers: as a
b:
	enter
	ldi mar,CHAR
	ldi dob,0x62     ; 'b'
	str
	call putc
	call c
	ldi mar,CHAR
	ldi dob,0x42     ; 'B'
	str
	call putc
	leave

; c -- non-leaf (it calls putc). Prints 'c' then 'C'.
; Inputs: none   Outputs: serial "cC"
; Clobbers: as a
c:
	enter
	ldi mar,CHAR
	ldi dob,0x63     ; 'c'
	str
	call putc
	ldi mar,CHAR
	ldi dob,0x43     ; 'C'
	str
	call putc
	leave

; rec -- recursive, non-leaf. While RAM[CNT] != 0: CNT -= 1, print '*',
; call rec, print '#'. Stops (without printing) when CNT is 0.
; Inputs: RAM[CNT] = remaining depth
; Outputs: CNT '*' on the way down, then CNT '#' on the way back up
; Clobbers: dr, dia, dib, dob, mar, cf, zf, RAM[CNT/CHAR/SPADDR/252-255]
rec:
	enter
	loda CNT
	eqli dia,0
	jz rec_done
	loda CNT
	dec dia          ; dob = CNT-1
	tfr dia,CNT      ; RAM[CNT] = CNT-1
	ldi mar,CHAR
	ldi dob,0x2A     ; '*'
	str
	call putc
	call rec
	ldi mar,CHAR
	ldi dob,0x23     ; '#'
	str
	call putc
rec_done:
	leave

; putc -- leaf. Transmits the byte in RAM[CHAR].
; Inputs: RAM[CHAR]   Outputs: one serial byte
; Clobbers: dr, dia, dob, mar, RAM[254/255] (via call/return)
putc:
	loda CHAR
	txd
	return

; push_ret -- leaf, reached by `enter` (slot B). Pushes the primary return
; address RAM[255:254] onto the stack: SP -= 1, RAM[SP] = MSB; SP -= 1,
; RAM[SP] = LSB. (LSB therefore sits at the lower address.)
; Inputs: RAM[254], RAM[255] = return address to save; RAM[SPADDR] = SP
; Outputs: RAM[SPADDR] = SP-2; stack holds the saved address
; Clobbers: dr, dia, dib, dob, mar, cf, zf, RAM[SPADDR]
push_ret:
	loda SPADDR
	dec dia          ; dob = SP-1
	tfr dia,SPADDR   ; RAM[SPADDR] = SP-1; dia = SP-1
	lodb 255         ; dib = MSB of saved address
	ldr mar,dia      ; mar = SP-1
	cpy dib
	str              ; RAM[SP-1] = MSB
	loda SPADDR
	dec dia          ; dob = SP-2
	tfr dia,SPADDR   ; RAM[SPADDR] = SP-2; dia = SP-2
	lodb 254         ; dib = LSB of saved address
	ldr mar,dia      ; mar = SP-2
	cpy dib
	str              ; RAM[SP-2] = LSB
	returnb

; leave_ret -- leaf, reached by `leave` (plain jmp, no slot needed). Pops the
; saved return address back into RAM[255:254], then returns through it.
; Inputs: RAM[SPADDR] = SP (LSB at [SP], MSB at [SP+1])
; Outputs: RAM[254/255] restored; RAM[SPADDR] = SP+2; control returns to the
;          caller of the routine that executed `leave`
; Clobbers: dr, dia, dib, dob, mar, cf, zf, RAM[SPADDR/254/255]
leave_ret:
	loda SPADDR
	ldr mar,dia      ; mar = SP
	lodb             ; bare: dib = RAM[SP] = LSB
	cpy dib
	str 254          ; RAM[254] = LSB
	loda SPADDR
	inc dia          ; dob = SP+1
	tfr dia,SPADDR   ; RAM[SPADDR] = SP+1; dia = SP+1
	ldr mar,dia      ; mar = SP+1
	lodb             ; bare: dib = RAM[SP+1] = MSB
	cpy dib
	str 255          ; RAM[255] = MSB
	loda SPADDR
	inc dia          ; dob = SP+2
	tfr dia,SPADDR   ; RAM[SPADDR] = SP+2
	return
	end
