; ============================================================================
; 16-bit Signed Integer Arithmetic & Formatting (Intel 8080)
; ============================================================================

; ----------------------------------------------------------------------------
; RT_INEG: HL = -HL (16-bit two's complement negate)
; Clobbers: A
; ----------------------------------------------------------------------------
RT_INEG:
    MOV A, H
    CMA
    MOV H, A
    MOV A, L
    CMA
    MOV L, A
    INX H
    RET

; ----------------------------------------------------------------------------
; RT_IABS: HL = ABS(HL)
; Clobbers: A
; ----------------------------------------------------------------------------
RT_IABS:
    MOV A, H
    ORA A
    RP
    JMP RT_INEG

; ----------------------------------------------------------------------------
; RT_ISUB: HL = DE - HL
; Clobbers: A
; ----------------------------------------------------------------------------
RT_ISUB:
    MOV A, E
    SUB L
    MOV L, A
    MOV A, D
    SBB H
    MOV H, A
    RET

; ----------------------------------------------------------------------------
; RT_ICMP: Signed 16-bit compare DE vs HL
; Returns:
;   Z=1 if DE == HL
;   CY=1 if DE < HL (signed)
;   CY=0, Z=0 if DE > HL (signed)
; Preserves: DE, HL, BC
; ----------------------------------------------------------------------------
RT_ICMP:
    MOV A, D
    XRA H
    JP .SAME_SIGN
    ; Different signs: if D is negative (bit 7 = 1), DE < HL -> CY=1, Z=0
    MOV A, D
    ORA A                       ; Sets S=1 if D<0
    JM .RET_LT
    ; D >= 0 and H < 0 -> DE > HL -> CY=0, Z=0
    XRA A
    INR A                       ; Z=0, CY=0 (INR preserves CY, XRA cleared CY!)
    RET
.RET_LT:
    XRA A
    INR A                       ; Z=0
    STC                         ; CY=1
    RET
.SAME_SIGN:
    MOV A, D
    CMP H
    RNZ
    MOV A, E
    CMP L
    RET

; ----------------------------------------------------------------------------
; RT_IMUL: Signed/unsigned 16x16 -> 16-bit low product: HL = DE * HL
; Clobbers: A, BC, DE
; ----------------------------------------------------------------------------
RT_IMUL:
    MOV B, H
    MOV C, L                    ; BC = multiplier
    LXI H, 0                    ; HL = accumulator
    MVI A, 16
.MLOOP:
    PUSH PSW
    MOV A, B
    ORA A
    RAR
    MOV B, A
    MOV A, C
    RAR
    MOV C, A                    ; Shift BC right -> LSB in CY
    JNC .NO_ADD
    DAD D                       ; HL += DE
.NO_ADD:
    XCHG
    DAD H                       ; DE <<= 1
    XCHG
    POP PSW
    DCR A
    JNZ .MLOOP
    RET

; ----------------------------------------------------------------------------
; RT_UDIV: Unsigned 16-bit division: DE / HL -> quotient in HL, remainder in DE
; If HL == 0, sets CY=1 (division by zero). Otherwise CY=0.
; Clobbers: A, BC
; ----------------------------------------------------------------------------
RT_UDIV:
    MOV A, H
    ORA L
    JNZ .NOT_ZERO
    STC
    RET
.NOT_ZERO:
    ; Divisor = BC = HL, Dividend = DE, Quotient shifted into DE, Remainder = HL
    MOV B, H
    MOV C, L
    LXI H, 0
    MVI A, 16
.DLOOP:
    PUSH PSW
    ; Shift (HL:DE) left by 1
    XCHG
    DAD H                       ; DE <<= 1, MSB -> CY
    XCHG
    MOV A, L
    RAL
    MOV L, A
    MOV A, H
    RAL
    MOV H, A
    ; Compare remainder HL with divisor BC (trial subtract HL - BC)
    MOV A, L
    SUB C
    MOV L, A
    MOV A, H
    SBB B
    MOV H, A
    JNC .SET_Q1
    ; Restore HL += BC
    DAD B
    JMP .NEXT
.SET_Q1:
    INX D                       ; Set bit 0 of quotient (which was 0 after DAD H)
.NEXT:
    POP PSW
    DCR A
    JNZ .DLOOP
    ; Now DE = quotient, HL = remainder -> swap so HL = quotient, DE = remainder
    XCHG
    ORA A                       ; CY = 0
    RET

; ----------------------------------------------------------------------------
; RT_IDIV: Signed 16-bit division: DE / HL -> quotient in HL, remainder in DE
; Sets CY=1 on division by zero.
; ----------------------------------------------------------------------------
RT_IDIV:
    MOV A, H
    ORA L
    JNZ .OK
    STC
    RET
.OK:
    MOV A, D
    XRA H
    PUSH PSW                    ; Bit 7 = quotient sign
    MOV A, D
    PUSH PSW                    ; Bit 7 = remainder sign (same as dividend)
    ; Make DE >= 0
    MOV A, D
    ORA A
    JP .DE_POS
    XCHG
    CALL RT_INEG
    XCHG
.DE_POS:
    ; Make HL >= 0
    MOV A, H
    ORA A
    JP .HL_POS
    CALL RT_INEG
.HL_POS:
    CALL RT_UDIV                ; HL = |q|, DE = |r|
    POP PSW
    ORA A
    JP .R_POS
    XCHG
    CALL RT_INEG
    XCHG
.R_POS:
    POP PSW
    ORA A
    JP .Q_POS
    CALL RT_INEG
.Q_POS:
    ORA A                       ; CY = 0
    RET

; ----------------------------------------------------------------------------
; RT_ITOA: Convert signed 16-bit integer in HL to NUL-terminated ASCII at DE.
; Leading space for non-negative numbers if A != 0 (BASIC style), else no space.
; Returns: DE = start of buffer, HL = end (points to NUL), C = length
; ----------------------------------------------------------------------------
RT_ITOA:
    PUSH D                      ; Save start ptr
    MOV B, A                    ; B = leading-space flag
    MVI C, 0                    ; C = length
    MOV A, H
    ORA A
    JP .POS
    ; Negative: emit '-' and negate HL
    MVI A, '-'
    STAX D
    INX D
    INR C
    CALL RT_INEG
    JMP .DIGITS
.POS:
    MOV A, B
    ORA A
    JZ .DIGITS
    MVI A, ' '
    STAX D
    INX D
    INR C
.DIGITS:
    ; Subtract powers of 10: 10000, 1000, 100, 10, 1
    PUSH B                      ; Save C (len) and B
    MVI B, 0                    ; B = printed_nonzero flag
    LXI B, 10000
    ; Use table of powers of 10
    POP B
    PUSH D                      ; Save current out ptr
    LXI D, .POW10
    MVI B, 0                    ; B = started flag (0 = suppress leading zeros)
.PLOOP:
    LDAX D
    MOV C, A
    INX D
    LDAX D
    INX D
    PUSH D                      ; Save table ptr
    MOV D, A
    MOV E, C                    ; DE = power of 10 (10000..1)
    MOV A, D
    ORA E
    JZ .PDONE                   ; Sentinel 0
    ; Count how many times DE fits in HL
    MVI C, '0'
.SUBL:
    MOV A, L
    SUB E
    MOV A, H
    SBB D
    JC .EMIT
    MOV A, L
    SUB E
    MOV L, A
    MOV A, H
    SBB D
    MOV H, A
    INR C
    JMP .SUBL
.EMIT:
    ; If C != '0' or B != 0 or DE == 1, emit C
    MOV A, C
    CPI '0'
    JNZ .DO_EMIT
    MOV A, B
    ORA A
    JNZ .DO_EMIT
    MOV A, E
    CPI 1
    JNZ .SKIP_EMIT
    MOV A, D
    ORA A
    JNZ .SKIP_EMIT
.DO_EMIT:
    MVI B, 1
    POP D                       ; Table ptr
    XTHL                        ; HL = out ptr, stack top = remaining value
    MOV M, C
    INX H
    XTHL                        ; Stack top = out ptr, HL = remaining value
    JMP .PLOOP
.SKIP_EMIT:
    POP D
    JMP .PLOOP
.PDONE:
    POP D                       ; Discard saved table ptr
    POP H                       ; HL = out ptr
    MVI M, 0                    ; NUL terminate
    POP D                       ; DE = start ptr
    ; Compute length C = HL - DE
    MOV A, L
    SUB E
    MOV C, A
    RET
.POW10:
    DW 10000, 1000, 100, 10, 1, 0

; ----------------------------------------------------------------------------
; RT_IHEX: Convert 16-bit HL into 4 uppercase hex digits + NUL at DE
; ----------------------------------------------------------------------------
RT_IHEX:
    PUSH D
    MOV A, H
    CALL .HEX_BYTE
    MOV A, L
    CALL .HEX_BYTE
    XRA A
    STAX D
    POP D
    RET
.HEX_BYTE:
    PUSH PSW
    RRC
    RRC
    RRC
    RRC
    CALL .HEX_NIB
    POP PSW
.HEX_NIB:
    ANI 0FH
    ADI '0'
    CPI '9' + 1
    JC .HEX_ST
    ADI 7
.HEX_ST:
    STAX D
    INX D
    RET

; ----------------------------------------------------------------------------
; RT_IEQV: HL = NOT (DE XOR HL)  (MBASIC-80 EQV logical operator)
; ----------------------------------------------------------------------------
RT_IEQV:
    MOV A, L
    XRA E
    CMA
    MOV L, A
    MOV A, H
    XRA D
    CMA
    MOV H, A
    RET

; ----------------------------------------------------------------------------
; RT_IIMP: HL = (NOT DE) OR HL   (MBASIC-80 IMP logical operator)
; ----------------------------------------------------------------------------
RT_IIMP:
    MOV A, E
    CMA
    ORA L
    MOV L, A
    MOV A, D
    CMA
    ORA H
    MOV H, A
    RET

; ----------------------------------------------------------------------------
; RT_IOCT: Convert unsigned 16-bit HL into octal ASCII (no leading zeros) + NUL at DE
; Matches MBASIC-80 OCT$(24) = "30", OCT$(0) = "0".
; Returns: DE = buffer start, C = length.
; ----------------------------------------------------------------------------
RT_IOCT:
    PUSH D
    ; Extract 6 octal digits: top bit (bit 15), then 5 groups of 3 bits
    MVI B, 0                    ; B = started flag (suppress leading zeros)
    MOV A, H
    RLC
    ANI 1
    JZ .O_LOOP_INIT
    ADI '0'
    STAX D
    INX D
    MVI B, 1
.O_LOOP_INIT:
    ; Shift bit 15 out so bits 14..0 sit in top 15 bits of HL
    DAD H
    MVI C, 5                    ; 5 remaining 3-bit octal digits
.O_LOOP:
    ; Pull top 3 bits of HL into A
    XRA A
    DAD H
    RAL
    DAD H
    RAL
    DAD H
    RAL
    ORA A
    JNZ .O_EMIT
    MOV A, B
    ORA A
    JNZ .O_EMIT_0
    MOV A, C
    CPI 1                       ; Always emit final digit (for 0)
    JNZ .O_SKIP
.O_EMIT_0:
    XRA A
.O_EMIT:
    ADI '0'
    STAX D
    INX D
    MVI B, 1
.O_SKIP:
    DCR C
    JNZ .O_LOOP
    XRA A
    STAX D
    POP H                       ; HL = buffer start
    MOV A, E
    SUB L
    MOV C, A
    XCHG                        ; DE = buffer start
    RET

; ----------------------------------------------------------------------------
; RT_ATOI_OCT: Parse unsigned octal string at HL -> 16-bit value in DE,
; advances HL past octal digits ('0'..'7').
; ----------------------------------------------------------------------------
RT_ATOI_OCT:
    LXI D, 0
.LOOP:
    MOV A, M
    CPI '0'
    RC
    CPI '8'
    RNC
    SUI '0'
    PUSH H
    ; DE = DE * 8 + A
    XCHG
    DAD H
    DAD H
    DAD H
    MOV C, A
    MVI B, 0
    DAD B
    XCHG
    POP H
    INX H
    JMP .LOOP
