; Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
; varstore_test.asm -- v1.2
; Usage: Phase 3 building block for the MC14500 Tiny BASIC port. 26
; single-letter variables (A-Z), each 16-bit, stored at VARBASE..
; VARBASE+51 (2 bytes each, low then high). Validates the address
; computation ((letter-'A')*2 + VARBASE) by storing a value into
; variable 'X' and a different value into variable 'A', then reloading
; and transmitting both -- proving the two don't collide and the
; offset math is right at both an arbitrary letter and the very first
; one.
;
; Test: X := 1234 (0x04D2: low=210, high=4), A := 999 (0x03E7: low=231,
; high=3). Expect bytes, in order: 210, 4, 231, 3.
;
; RAM layout (page 0):
;   23,24   -- scratch: value/address round-trips (tfr)
;   25      -- scratch: (letter-'A')*2 offset
;   30      -- scratch: variable letter to operate on (not a line
;              buffer here -- this test doesn't read serial input)
;   60,61   -- scratch: 16-bit value, for varstore/varload's use
;   100-151 -- 26 variables A-Z, 2 bytes each (low, high)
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
;           KNOWN ISSUE (not fixed here): varstore and varload each `call
;           varaddr`; `call` keeps ONE return address (RAM 254/255), so the
;           nested call overwrites the caller's return address. See the
;           MC14500 plan step 1/2 (software call stack).

SCRATCH1 equ 23
SCRATCH2 equ 24
VAROFF equ 25
VARLETTER equ 30
VALLO equ 60
VALHI equ 61
VARBASE equ 100
VARBASEHI equ 101  ; VARBASE+1 -- the assembler doesn't accept
                   ; SYMBOL+NUMBER expressions as a macro argument

start:
	setup
	page 0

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

	; --- reload X (into VALLO/VALHI) and transmit both bytes ---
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

halt:
	jmp halt

; varaddr -- computes (VARLETTER-'A')*2, stores in RAM[VAROFF]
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

; varstore -- stores RAM[VALLO]/RAM[VALHI] into the variable named by
; RAM[VARLETTER].
; Inputs: RAM[VARLETTER], RAM[VALLO], RAM[VALHI]
; Outputs: variable's RAM slot updated
; Clobbers: dr, dia, dib, dob, mar, RAM[SCRATCH1/2], RAM[254/255]
varstore:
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
	return

; varload -- loads the variable named by RAM[VARLETTER] into
; RAM[VALLO]/RAM[VALHI].
; NOTE: after `ldr mar,[reg]` sets mar to a computed address, reading
; the byte AT that address must use bare `loda` (no argument) -- `loda
; $a` would reset mar back to $a first, same trap as everywhere else.
; Inputs: RAM[VARLETTER]
; Outputs: RAM[VALLO], RAM[VALHI]
; Clobbers: dr, dia, dib, dob, mar, RAM[SCRATCH1/2], RAM[254/255]
varload:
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
	return
	end
