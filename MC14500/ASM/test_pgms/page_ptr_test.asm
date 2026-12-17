; Copyright (c) 2026 Vincent Crabtree, licensed under the MIT License, see LICENSE
; page_ptr_test.asm -- v1.0
; Usage: validates 16-bit pointer access to paged RAM for the MC14500 Tiny
; BASIC port: the `pagr [reg]` macro (macros.txt, instructions.md v1.3) and the
; helpers fetch / store / incip / nextch below, which the interpreter will use
; for every access to program text (pages 1-7, flat $0100-$07FF).
;
; Pointer convention: a 16-bit pointer is two bytes in page 0, LSB first
; (IPLO at n, IPHI at n+1). IPHI[2:0] is the RAM page number, IPLO is the
; offset within the page. Bits 3-7 of IPHI are ignored by pagr (the caller
; must keep the pointer inside $0000-$07FF). Page 0 is reachable through the
; same pointer (IPHI = 0), so the line buffer needs no special case.
;
; Page rule: call/return/enter/leave use RAM 252-255 and the stack on the
; CURRENT page, so every routine that changes page restores page 0 before it
; returns (fetch and store do; this test proves a later return still works).
;
; Tests (expected output, hex; run with +hex):
;   T1 boundary  store 'W','X','Y','Z' at $01FF,$0200,$0201,$0202 via
;                store+incip, then read back via nextch (non-leaf: enter/leave)
;                                                 57 58 59 5a  "WXYZ"
;      final IPHI, IPLO (carry from $01FF->$0200 and 4 increments)
;                                                 02 03
;   T2 aliasing  store ('0'+page) at offset $C8 of every page 0..7, read back
;                                                 30 31 32 33 34 35 36 37
;                (a stuck or aliased page latch would repeat a digit)
;   T3 top       store 'E' at $07FF (last RAM byte), CHAR cleared, fetch it
;                                                 45
;   T4 stack     RAM[SPADDR] back at its initial value 250 (balanced)
;                                                 fa
;
; RAM layout (page 0, per the approved map):
;   8,9     IPLO, IPHI  -- test pointer
;   14      CHAR        -- byte moved by fetch/store, printed by putc
;   250     SPADDR      -- software stack pointer (empty = 250)
;   252-255 call slots B / A
;
; History:
;   v1.0 -- initial version (step 5 of the port: page-aware FETCH/STORE).

IPLO equ 8
IPHI equ 9
CHAR equ 14
SPADDR equ 250

start:
	setup
	page 0

	ldmi SPADDR,250

	; ---------- T1: cross the page 1 -> 2 boundary ----------
	ldmi IPLO,0xFF
	ldmi IPHI,1

	ldmi CHAR,0x57       ; 'W' at $01FF (last byte of page 1)
	call store
	call incip
	ldmi CHAR,0x58       ; 'X' at $0200 (first byte of page 2)
	call store
	call incip
	ldmi CHAR,0x59       ; 'Y'
	call store
	call incip
	ldmi CHAR,0x5A       ; 'Z'
	call store
	call incip

	ldmi IPLO,0xFF       ; rewind to $01FF
	ldmi IPHI,1
	call nextch
	call putc
	call nextch
	call putc
	call nextch
	call putc
	call nextch
	call putc

	loda IPHI            ; expect 02
	txd
	loda IPLO            ; expect 03
	txd

	; ---------- T2: same offset on every page ----------
	ldmi IPLO,0xC8
	ldmi IPHI,0
t2w:
	loda IPHI
	adi dia,0x30         ; dob = '0' + page
	str CHAR
	call store
	loda IPHI
	inc dia              ; dob = IPHI+1
	str IPHI
	loda IPHI
	eqli dia,8
	jnz t2w

	ldmi IPLO,0xC8
	ldmi IPHI,0
t2r:
	call fetch
	call putc
	loda IPHI
	inc dia
	str IPHI
	loda IPHI
	eqli dia,8
	jnz t2r

	; ---------- T3: last byte of RAM ----------
	ldmi IPLO,0xFF
	ldmi IPHI,7
	ldmi CHAR,0x45       ; 'E'
	call store
	ldmi CHAR,0          ; fetch must really reload it
	call fetch
	call putc

	; ---------- T4: stack balanced ----------
	loda SPADDR
	txd

halt:
	jmp halt

; fetch -- leaf. CHAR = RAM[IPHI:IPLO] (page IPHI[2:0], offset IPLO).
; Inputs:  RAM[IPLO], RAM[IPHI] (page 0)
; Outputs: RAM[CHAR] (page 0) = the byte; page latch back at 0
; Clobbers: dr, dia, dib, dob, mar, rr, RAM[254/255] (via call/return)
fetch:
	loda IPHI            ; dia = page number
	lodb IPLO            ; dib = offset
	pagr dia             ; select page (page 0 unreachable until restored)
	ldr mar,dib          ; mar = offset
	loda                 ; dia = RAM[page:offset]
	cpy dia              ; dob = byte
	page 0
	str CHAR
	return

; store -- leaf. RAM[IPHI:IPLO] = CHAR.
; Inputs:  RAM[CHAR], RAM[IPLO], RAM[IPHI] (page 0)
; Outputs: the byte in paged RAM; page latch back at 0
; Clobbers: dr, dia, dib, dob, mar, rr, RAM[254/255] (via call/return)
store:
	loda CHAR
	cpy dia              ; dob = byte to write
	loda IPHI            ; dia = page number
	lodb IPLO            ; dib = offset
	pagr dia
	ldr mar,dib          ; mar = offset
	str                  ; RAM[page:offset] = dob
	page 0
	return

; incip -- leaf. IP = IP + 1 (16-bit; carry from IPLO into IPHI).
; Inputs:  RAM[IPLO], RAM[IPHI]
; Outputs: RAM[IPLO], RAM[IPHI] incremented; cf = carry out of IPHI
; Clobbers: dr, dia, dob, mar, cf, zf, rr, RAM[254/255] (via call/return)
incip:
	loda IPLO
	inc dia              ; dob = IPLO+1, cf = carry
	str IPLO
	loda IPHI
	incc dia             ; dob = IPHI + carry
	str IPHI
	return

; nextch -- non-leaf. CHAR = RAM[IP]; IP = IP + 1.  (The interpreter's
; "get next character" primitive.)
; Inputs:  RAM[IPLO], RAM[IPHI]
; Outputs: RAM[CHAR] = byte, IP advanced
; Clobbers: everything fetch and incip clobber, plus RAM[SPADDR, 248-253]
nextch:
	enter
	call fetch
	call incip
	leave

; putc -- leaf. Transmits the byte in RAM[CHAR].
; Inputs:  RAM[CHAR]   Outputs: one serial byte
; Clobbers: dr, dia, dob, mar, RAM[254/255] (via call/return)
putc:
	loda CHAR
	txd
	return

; push_ret -- leaf, reached by `enter` (slot B). Pushes the primary return
; address RAM[255:254] onto the stack: SP -= 1, RAM[SP] = MSB; SP -= 1,
; RAM[SP] = LSB.
; Inputs: RAM[254], RAM[255] = return address to save; RAM[SPADDR] = SP
; Outputs: RAM[SPADDR] = SP-2; stack holds the saved address
; Clobbers: dr, dia, dib, dob, mar, cf, zf, RAM[SPADDR]
push_ret:
	loda SPADDR
	dec dia              ; dob = SP-1
	tfr dia,SPADDR       ; RAM[SPADDR] = SP-1; dia = SP-1
	lodb 255             ; dib = MSB of saved address
	ldr mar,dia          ; mar = SP-1
	cpy dib
	str                  ; RAM[SP-1] = MSB
	loda SPADDR
	dec dia              ; dob = SP-2
	tfr dia,SPADDR       ; RAM[SPADDR] = SP-2; dia = SP-2
	lodb 254             ; dib = LSB of saved address
	ldr mar,dia          ; mar = SP-2
	cpy dib
	str                  ; RAM[SP-2] = LSB
	returnb

; leave_ret -- leaf, reached by `leave` (plain jmp). Pops the saved return
; address back into RAM[255:254], then returns through it.
; Inputs: RAM[SPADDR] = SP (LSB at [SP], MSB at [SP+1])
; Outputs: RAM[254/255] restored; RAM[SPADDR] = SP+2; control returns to the
;          caller of the routine that executed `leave`
; Clobbers: dr, dia, dib, dob, mar, cf, zf, RAM[SPADDR/254/255]
leave_ret:
	loda SPADDR
	ldr mar,dia          ; mar = SP
	lodb                 ; dib = RAM[SP] = LSB
	cpy dib
	str 254              ; RAM[254] = LSB
	loda SPADDR
	inc dia              ; dob = SP+1
	tfr dia,SPADDR       ; RAM[SPADDR] = SP+1; dia = SP+1
	ldr mar,dia          ; mar = SP+1
	lodb                 ; dib = RAM[SP+1] = MSB
	cpy dib
	str 255              ; RAM[255] = MSB
	loda SPADDR
	inc dia              ; dob = SP+2
	tfr dia,SPADDR       ; RAM[SPADDR] = SP+2
	return
	end
