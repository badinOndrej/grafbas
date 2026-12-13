; ============================================================================
; MBF32 Float-to-ASCII Formatting (RT_FTOA & RT_FTO_DIGS7)
; Separated from float32.asm so GBASC.COM does not link unused format routines.
; RT_FTOA reuses RT_FTO_DIGS7 (eliminating duplicate scaling/extraction code).
; ============================================================================

FP_1E7:         DB 80H, 96H, 18H, 98H   ; 10000000.0
FP_POW24_7:
    DB 40H,  42H, 0FH           ; 1000000
    DB 0A0H, 86H, 01H           ; 100000
    DB 10H,  27H, 00H           ; 10000
    DB 0E8H, 03H, 00H           ; 1000
    DB 64H,  00H, 00H           ; 100
    DB 0AH,  00H, 00H           ; 10
    DB 01H,  00H, 00H           ; 1

; ----------------------------------------------------------------------------
; RT_FTOA: Format FAC as NUL-terminated ASCII string at DE.
; Produces clean MBASIC-style output (6 significant digits, leading ' ' or '-',
; fixed-point for 0.01 <= |x| < 1e6, scientific notation E±nn otherwise).
; Returns: DE = start of buffer, C = length. Preserves FAC.
; ----------------------------------------------------------------------------
RT_FTOA:
    PUSH D                      ; Save buffer start
    PUSH D                      ; Save output cursor across RT_FTO_DIGS7
    CALL RT_FTO_DIGS7           ; Preserves FAC, fills FP_SIGN7/ISZ7/EXP10/DIGS[0..6]
    POP D
    LDA FP_ISZ7
    ORA A
    JZ .NONZERO
    MVI A, ' '
    STAX D
    INX D
    MVI A, '0'
    STAX D
    INX D
    XRA A
    STAX D
    POP D
    MVI C, 2
    RET
.NONZERO:
    LDA FP_SIGN7
    ORA A
    MVI A, ' '
    JZ .STORE_SIGN
    MVI A, '-'
.STORE_SIGN:
    STAX D
    INX D
    ; Round 7 digits in FP_DIGS[0..6] to 6 digits in FP_DIGS[0..5]
    LDA FP_DIGS + 6
    CPI '5'
    JC .RND_DONE
    LXI H, FP_DIGS + 5
    MVI B, 6
.RND_L:
    INR M
    MOV A, M
    CPI '9' + 1
    JC .RND_DONE
    MVI M, '0'
    DCX H
    DCR B
    JNZ .RND_L
    ; Carry out of most-significant digit: 999999 -> 100000, exp10++
    MVI A, '1'
    STA FP_DIGS
    LDA FP_EXP10
    INR A
    STA FP_EXP10
.RND_DONE:
    ; Strip trailing zeros from FP_DIGS[0..5] -> count in C (1..6)
    MVI C, 6
    LXI H, FP_DIGS + 5
.STRIP_Z:
    MOV A, C
    CPI 1
    JZ .STRIP_DONE
    MOV A, M
    CPI '0'
    JNZ .STRIP_DONE
    DCX H
    DCR C
    JMP .STRIP_Z
.STRIP_DONE:
    ; C = significant digits count (1..6), FP_EXP10 = decimal exponent (signed)
    LDA FP_EXP10
    ORA A
    JM .CHK_SMALL_NEG
    CPI 6
    JNC .SCI_FMT                ; exp >= 6 -> scientific notation
    ; Fixed-point with exp in 0..5: emit (exp+1) digits before '.', then rest
    MOV B, A
    INR B                       ; B = digits before decimal point (1..6)
    LXI H, FP_DIGS
.INT_PART:
    MOV A, C
    ORA A
    JZ .INT_ZERO
    MOV A, M
    INX H
    DCR C
    JMP .INT_PUT
.INT_ZERO:
    MVI A, '0'
.INT_PUT:
    STAX D
    INX D
    DCR B
    JNZ .INT_PART
    MOV A, C
    ORA A
    JZ .FINISH_STR
    MVI A, '.'
    STAX D
    INX D
.FRAC_PART:
    MOV A, M
    STAX D
    INX H
    INX D
    DCR C
    JNZ .FRAC_PART
    JMP .FINISH_STR
.CHK_SMALL_NEG:
    ; If exp == -1 (0.1..0.999) or -2 (0.01..0.099), emit fixed-point "0.xxx" / "0.0xxx"
    CPI 0FEH                    ; -2
    JC .SCI_FMT                 ; exp < -2 -> scientific notation
    MVI A, '0'
    STAX D
    INX D
    MVI A, '.'
    STAX D
    INX D
    LDA FP_EXP10
    CPI 0FFH
    JZ .SMALL_DIGS
    MVI A, '0'                  ; exp == -2 -> extra leading '0'
    STAX D
    INX D
.SMALL_DIGS:
    LXI H, FP_DIGS
.SM_LOOP:
    MOV A, M
    STAX D
    INX H
    INX D
    DCR C
    JNZ .SM_LOOP
    JMP .FINISH_STR
.SCI_FMT:
    ; Scientific notation: d.dddddE±nn
    LXI H, FP_DIGS
    MOV A, M
    STAX D
    INX H
    INX D
    DCR C
    JZ .SCI_E
    MVI A, '.'
    STAX D
    INX D
.SCI_D:
    MOV A, M
    STAX D
    INX H
    INX D
    DCR C
    JNZ .SCI_D
.SCI_E:
    MVI A, 'E'
    STAX D
    INX D
    LDA FP_EXP10
    ORA A
    JM .SCI_NEG
    MVI B, '+'
    JMP .SCI_ESIGN
.SCI_NEG:
    CMA
    INR A
    MVI B, '-'
.SCI_ESIGN:
    PUSH PSW
    MOV A, B
    STAX D
    INX D
    POP PSW
    ; Output 2 decimal digits of A (0..38)
    MVI B, '0'
.SCI_TENS:
    CPI 10
    JC .SCI_ONES
    SUI 10
    INR B
    JMP .SCI_TENS
.SCI_ONES:
    PUSH PSW
    MOV A, B
    STAX D
    INX D
    POP PSW
    ADI '0'
    STAX D
    INX D
.FINISH_STR:
    XRA A
    STAX D                      ; NUL terminate
    POP H                       ; HL = buffer start
    MOV A, E
    SUB L
    MOV C, A                    ; C = length
    XCHG                        ; DE = buffer start
    RET

; ----------------------------------------------------------------------------
; RT_FTO_DIGS7: Extract 7 rounded decimal digits of |FAC| (for RT_FTOA & USING).
; Output:
;   FP_SIGN7 = 0 (positive/zero) or 80H (negative)
;   FP_ISZ7  = 1 if FAC == 0, else 0
;   FP_EXP10 = signed decimal exponent (|FAC| ~= d0.d1..d6 * 10^FP_EXP10)
;   FP_DIGS[0..6] = 7 ASCII digits '0'..'9' (all '0' and FP_EXP10=0 if zero)
; Preserves FAC.
; ----------------------------------------------------------------------------
RT_FTO_DIGS7:
    LXI H, FAC
    LXI D, FP_SAVE_FAC
    CALL RT_FMOV4
    LDA FAC+3
    ORA A
    JNZ .NZ7
    XRA A
    STA FP_SIGN7
    STA FP_EXP10
    INR A
    STA FP_ISZ7
    LXI H, FP_DIGS
    MVI B, 7
    MVI A, '0'
.Z7:
    MOV M, A
    INX H
    DCR B
    JNZ .Z7
    RET
.NZ7:
    XRA A
    STA FP_ISZ7
    LDA FAC+2
    ANI 80H
    STA FP_SIGN7
    CALL RT_FABS
    ; Scale FAC into [1000000, 10000000) -> 7 digits, initial FP_EXP10 = 6
    MVI A, 6
    STA FP_EXP10
.SD7:
    CALL RT_FMOV_FA
    LXI H, FP_1E7
    CALL RT_FLDF
    CALL RT_FCMP
    JC .SU7_P
    LXI H, FP_TEN
    CALL RT_FLDF
    CALL RT_FDIV
    LDA FP_EXP10
    INR A
    STA FP_EXP10
    JMP .SD7
.SU7_P:
    CALL RT_FMOV_AF
.SU7:
    CALL RT_FMOV_FA
    LXI H, FP_1E6
    CALL RT_FLDF
    CALL RT_FCMP
    JNC .SC7
    LXI H, FP_TEN
    CALL RT_FLDF
    CALL RT_FMUL
    LDA FP_EXP10
    DCR A
    STA FP_EXP10
    JMP .SU7
.SC7:
    CALL RT_FMOV_AF
    ; Add 0.5 for rounding at 7th digit
    CALL RT_FMOV_FA
    LXI H, FP_HALF
    CALL RT_FLDF
    CALL RT_FADD
    CALL RT_FMOV_FA
    LXI H, FP_1E7
    CALL RT_FLDF
    CALL RT_FCMP
    JC .NR7
    LXI H, FP_TEN
    CALL RT_FLDF
    CALL RT_FDIV
    LDA FP_EXP10
    INR A
    STA FP_EXP10
    JMP .EX7
.NR7:
    CALL RT_FMOV_AF
.EX7:
    CALL FP_UNPACK_F
    LDA UF_E
    MOV B, A
    MVI A, 98H
    SUB B
    JZ .EX7_D
    MOV B, A
.EX7_S:
    LDA UF_M2
    ORA A
    RAR
    STA UF_M2
    LDA UF_M1
    RAR
    STA UF_M1
    LDA UF_M0
    RAR
    STA UF_M0
    DCR B
    JNZ .EX7_S
.EX7_D:
    LXI H, FP_POW24_7
    LXI D, FP_DIGS
    MVI C, 7
.D7_L:
    PUSH B
    MOV A, M
    STA FP_P
    INX H
    MOV A, M
    STA FP_P+1
    INX H
    MOV A, M
    STA FP_P+2
    INX H
    PUSH H
    MVI B, '0'
.D7_S:
    LDA FP_P
    MOV C, A
    LDA UF_M0
    SUB C
    MOV L, A
    LDA FP_P+1
    MOV C, A
    LDA UF_M1
    SBB C
    MOV H, A
    LDA FP_P+2
    MOV C, A
    LDA UF_M2
    SBB C
    JC .D7_E
    STA UF_M2
    MOV A, H
    STA UF_M1
    MOV A, L
    STA UF_M0
    INR B
    JMP .D7_S
.D7_E:
    MOV A, B
    STAX D
    INX D
    POP H
    POP B
    DCR C
    JNZ .D7_L
    ; Restore original FAC
    LXI H, FP_SAVE_FAC
    JMP RT_FLDF

FP_SIGN7:       DB 0
FP_ISZ7:        DB 0
FP_DIGS:        DS 8
FP_SAVE_FAC:    DS 4
