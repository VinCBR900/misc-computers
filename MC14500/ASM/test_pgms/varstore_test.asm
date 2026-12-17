; Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
; varstore_test.asm -- v1.3
; Usage: Phase 3 building block for the MC14500 Tiny BASIC port. 26
; single-letter variables (A-Z), each 16-bit, stored at VARBASE..
; VARBASE+51 (2 bytes each, low then high). Validates the address
; computation ((letter-'A')*2 + VARBASE) by storing values into variables
; X, A, Y and Z, then reloading and transmitting each -- proving the
; variables don't collide, the offset math is right at an arbitrary letter,
; the first letter (A) and the last two (Y, Z), and that nothing is written
; just outside the block (guard bytes either side). varstore and varload are
; non-leaf (they call varaddr), so they use the software call stack
; (enter/leave, see instructions.md v1.2 and stack_test.asm).
;
; Test: X := 1234 (0x04D2: low=210, high=4), A := 999 (0x03E7: low=231,
; high=3), Y := 0x2211, Z := 0x4433.
; Expect (hex): d2 04   X (210,4)
;               e7 03   A (231,3)
;               11 22   Y
;               33 44   Z
;               ee ee   guard bytes at VARBASE-1 and VARBASE+52 untouched
;               fa      stack pointer back at 250 (push/pop balanced)
;
; RAM layout (page 0):
;   23,24   -- scratch: value/address round-trips (tfr)
;   25      -- scratch: (letter-'A')*2 offset
;   30      -- scratch: variable letter to operate on (not a line
;              buffer here -- this test doesn't read serial input)
;   60,61   -- scratch: 16-bit value, for varstore/varload's use
;   99      -- guard byte (0xEE)
;   100-151 -- 26 variables A-Z, 2 bytes each (low, high)
;   152     -- guard byte (0xEE)
;   248-249 -- software stack (grows down from 249)
;   250     -- SPADDR: stack pointer (250 = empty)
;   252-255 -- call slots B (252/253) and A (254/255)
;
; History:
;   v1.0 -- initial version.
;   v1.1 -- fixed: `end` stops the assembler reading the file entirely,
;           so it has to come after every label, not after the main
;           flow's own halt loop -- the same mistake already caught
;           once in echo_loop_test.asm, repeated here. Worth treating
;           as a standing checklist item before assembling a new file
;           with subroutines below main: is `end` really the last line?
;   v1.2 -- fixed: the VARBASEHI constant added after v1.0 was defined but
;           the two `adi dia,VARBASE+1` use sites were never changed, so the
;           file still failed to assemble ("Invalid expression varbase+1").
;           Both now use VARBASEHI. Previous version: archive/
;           varstore_test_v1.1.asm.
;           KNOWN ISSUE (not fixed there): varstore and varload each `call
;           varaddr`; `call` keeps ONE return address (RAM 254/255), so the
;           nested call overwrites the caller's return address and the test
;           hung with no output (confirmed in simulation).
;   v1.3 -- varstore/varload now start with `enter` and end with `leave`
;           (software call stack, push_ret/leave_ret helpers added), which
;           fixes the nested-call hang. Added Y and Z (end-of-range) and
;           guard bytes at VARBASE-1 / VARBASE+52, plus a final stack-
;           pointer byte. First four output bytes are unchanged from v1.0's
;           expected 210,4,231,3. Previous version: archive/
;           varstore_test_v1.2.asm.

SCRATCH1 equ 23
SCRATCH2 equ 24
VAROFF equ 25
VARLETTER equ 30
VALLO equ 60
VALHI equ 61
VARBASE equ 100
VARBASEHI equ 101  ; VARBASE+1 -- the assembler doesn't accept
                   ; SYMBOL+NUMBER expressions as a macro argument
GUARDLO equ 99     ; VARBASE-1
GUARDHI equ 152    ; VARBASE+52
SPADDR equ 250

start:
	setup
	page 0

	; stack empty: SP = 250
	ldi mar,SPADDR
	ldi dob,250
	str

	; guard bytes either side of the variable block
	ldmi GUARDLO,0xEE
	ldmi GUARDHI,0xEE

	; --- store 1234 into X ---
	ldi mar,VARLETTER
	ldi dob,0x58     ; 'X'
	str
	ldi mar,VALLO
	ldi dob,210
	str
	ldi mar,VALHI
	ldi dob,4
	str
	call varstore

	; --- store 999 into A ---
	ldi mar,VARLETTER
	ldi dob,0x41     ; 'A'
	str
	ldi mar,VALLO
	ldi dob,231
	str
	ldi mar,VALHI
	ldi dob,3
	str
	call varstore

	; --- store 0x2211 into Y ---
	ldi mar,VARLETTER
	ldi dob,0x59     ; 'Y'
	str
	ldi mar,VALLO
	ldi dob,0x11
	str
	ldi mar,VALHI
	ldi dob,0x22
	str
	call varstore

	; --- store 0x4433 into Z ---
	ldi mar,VARLETTER
	ldi dob,0x5A     ; 'Z'
	str
	ldi mar,VALLO
	ldi dob,0x33
	str
	ldi mar,VALHI
	ldi dob,0x44
	str
	call varstore

	; --- reload X and transmit both bytes ---
	ldi mar,VARLETTER
	ldi dob,0x58     ; 'X'
	str
	call varload
	loda VALLO
	txd
	loda VALHI
	txd

	; --- reload A and transmit both bytes ---
	ldi mar,VARLETTER
	ldi dob,0x41     ; 'A'
	str
	call varload
	loda VALLO
	txd
	loda VALHI
	txd

	; --- reload Y and transmit both bytes ---
	ldi mar,VARLETTER
	ldi dob,0x59     ; 'Y'
	str
	call varload
	loda VALLO
	txd
	loda VALHI
	txd

	; --- reload Z and transmit both bytes ---
	ldi mar,VARLETTER
	ldi dob,0x5A     ; 'Z'
	str
	call varload
	loda VALLO
	txd
	loda VALHI
	txd

	; --- guard bytes must still be 0xEE ---
	loda GUARDLO
	txd
	loda GUARDHI
	txd

	; --- stack pointer must be back at 250 ---
	loda SPADDR
	txd

halt:
	jmp halt

; varaddr -- leaf. Computes (VARLETTER-'A')*2, stores in RAM[VAROFF]
; Inputs: RAM[VARLETTER] = variable letter
; Outputs: RAM[VAROFF] = (letter-'A')*2
; Clobbers: dr, dia, dib, dob, mar, RAM[VAROFF], RAM[SCRATCH1/2], RAM[254/255]
varaddr:
	loda VARLETTER
	ldi dob,0x41     ; 'A'
	tfr dib,SCRATCH1
	sub              ; dob = letter - 'A'
	tfr dia,SCRATCH2 ; dia = letter-'A'
	lsl dia          ; dob = (letter-'A')*2
	ldi mar,VAROFF
	str
	return

; varstore -- non-leaf (calls varaddr). Stores RAM[VALLO]/RAM[VALHI] into
; the variable named by RAM[VARLETTER].
; Inputs: RAM[VARLETTER], RAM[VALLO], RAM[VALHI]
; Outputs: variable's RAM slot updated
; Clobbers: dr, dia, dib, dob, mar, cf, zf, RAM[SCRATCH1/2/VAROFF/SPADDR],
;           RAM[252-255]
varstore:
	enter
	call varaddr
	lodb VALLO
	loda VAROFF
	adi dia,VARBASE
	tfr dia,SCRATCH2
	ldr mar,dia
	cpy dib
	str

	lodb VALHI
	loda VAROFF
	adi dia,VARBASEHI
	tfr dia,SCRATCH2
	ldr mar,dia
	cpy dib
	str
	leave

; varload -- non-leaf (calls varaddr). Loads the variable named by
; RAM[VARLETTER] into RAM[VALLO]/RAM[VALHI].
; NOTE: after `ldr mar,[reg]` sets mar to a computed address, reading
; the byte AT that address must use bare `loda` (no argument) -- `loda
; $a` would reset mar back to $a first, same trap as everywhere else.
; Inputs: RAM[VARLETTER]
; Outputs: RAM[VALLO], RAM[VALHI]
; Clobbers: dr, dia, dib, dob, mar, cf, zf, RAM[SCRATCH1/2/VAROFF/SPADDR],
;           RAM[252-255]
varload:
	enter
	call varaddr
	loda VAROFF
	adi dia,VARBASE
	tfr dia,SCRATCH2
	ldr mar,dia      ; mar = variable's low-byte address
	loda             ; bare: dia = RAM[mar] (mar untouched)
	cpy dia
	ldi mar,VALLO
	str

	loda VAROFF
	adi dia,VARBASEHI
	tfr dia,SCRATCH2
	ldr mar,dia      ; mar = variable's high-byte address
	loda             ; bare: dia = RAM[mar] (mar untouched)
	cpy dia
	ldi mar,VALHI
	str
	leave

; push_ret -- leaf, reached by `enter` (call slot B). Pushes the primary
; return address RAM[255:254] onto the stack: SP -= 1, RAM[SP] = MSB;
; SP -= 1, RAM[SP] = LSB.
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

; leave_ret -- leaf, reached by `leave` (plain jmp). Pops the saved return
; address back into RAM[255:254], then returns through it.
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
