; ============================================================================
; 32-bit Floating Point Library (Microsoft Binary Format - MBF32)
; Compatible with MBASIC-80 single-precision format:
;   Byte 0: Mantissa bits 0..7   (LSB)
;   Byte 1: Mantissa bits 8..15
;   Byte 2: Sign (bit 7) | Mantissa bits 16..22 (implicit bit 23 = 1)
;   Byte 3: Biased Exponent (exp + 128; 0 = value 0.0)
;   Value = (-1)^S * (0.1[m22..m0]_2) * 2^(EXP - 128)
;   Examples:
;     0.0  = 00 00 00 00
;     0.5  = 00 00 00 80
;     1.0  = 00 00 00 81
;    -1.0  = 00 00 80 81
;     2.0  = 00 00 00 82
;     3.0  = 00 00 40 82
;    10.0  = 00 00 20 84
; ============================================================================

; --- Primary & Secondary Floating-Point Accumulators (packed 4 bytes) ---
FAC:            DS 4            ; Primary accumulator
FARG:           DS 4            ; Secondary argument

; --- Unpacked working registers ---
UF_G:           DS 1            ; Guard byte (rounding)
UF_M0:          DS 1            ; Mantissa low
UF_M1:          DS 1            ; Mantissa mid
UF_M2:          DS 1            ; Mantissa high (bit 7 = explicit 1)
UF_S:           DS 1            ; Sign (00H = +, 80H = -)
UF_E:           DS 2            ; 16-bit signed biased exponent

UA_G:           DS 1
UA_M0:          DS 1
UA_M1:          DS 1
UA_M2:          DS 1
UA_S:           DS 1
UA_E:           DS 2

; Scratch for mul/div/parse/format
FP_P:           DS 6            ; 48-bit product / quotient scratch
FP_R:           DS 4            ; 32-bit remainder for FDIV
FP_CNT:         DS 1
FP_TMP:         DS 4            ; Temp packed float
FP_TMP2:        DS 4
FP_EXP10:       DS 1            ; Decimal exponent for F_TO_STR / STR_TO_F
FP_NEG:         DS 1

; --- Common MBF32 Constants ---
FP_ZERO:        DB 00H, 00H, 00H, 00H       ; 0.0
FP_HALF:        DB 00H, 00H, 00H, 80H       ; 0.5
FP_ONE:         DB 00H, 00H, 00H, 81H       ; 1.0
FP_TWO:         DB 00H, 00H, 00H, 82H       ; 2.0
FP_TEN:         DB 00H, 00H, 20H, 84H       ; 10.0
FP_TENTH:       DB 0CDH, 0CCH, 4CH, 7DH     ; 0.1  (0.8 * 2^-3)
FP_1E6:         DB 00H, 24H, 74H, 94H       ; 1000000.0 (1e6)
FP_1E5:         DB 00H, 50H, 43H, 91H       ; 100000.0  (1e5)

; ----------------------------------------------------------------------------
; Load / Store / Move / Push / Pop helpers
; ----------------------------------------------------------------------------

; RT_FLDF: Load 4-byte MBF32 from (HL) into FAC
RT_FLDF:
    LXI D, FAC
    JMP RT_FMOV4

; RT_FLDA: Load 4-byte MBF32 from (HL) into FARG
RT_FLDA:
    LXI D, FARG
    JMP RT_FMOV4

; RT_FSTF: Store FAC to (HL)
RT_FSTF:
    XCHG
    LXI H, FAC
    JMP RT_FMOV4

; RT_FMOV_FA: Copy FAC -> FARG
RT_FMOV_FA:
    LXI H, FAC
    LXI D, FARG
    JMP RT_FMOV4

; RT_FMOV_AF: Copy FARG -> FAC
RT_FMOV_AF:
    LXI H, FARG
    LXI D, FAC

; RT_FMOV4: Copy 4 bytes from (HL) to (DE)
RT_FMOV4:
    MOV A, M
    STAX D
    INX H
    INX D
    MOV A, M
    STAX D
    INX H
    INX D
    MOV A, M
    STAX D
    INX H
    INX D
    MOV A, M
    STAX D
    RET

; RT_FZERO: Set FAC = 0.0
RT_FZERO:
    XRA A
    STA FAC
    STA FAC+1
    STA FAC+2
    STA FAC+3
    RET

; RT_FNEG: FAC = -FAC
RT_FNEG:
    LDA FAC+3
    ORA A
    RZ
    LDA FAC+2
    XRI 80H
    STA FAC+2
    RET

; RT_FABS: FAC = ABS(FAC)
RT_FABS:
    LDA FAC+2
    ANI 7FH
    STA FAC+2
    RET

; RT_FSGN: Returns HL = -1, 0, or +1 according to sign of FAC
RT_FSGN:
    LDA FAC+3
    ORA A
    JNZ .NZ
    LXI H, 0
    RET
.NZ:
    LDA FAC+2
    ORA A
    JM .NEG
    LXI H, 1
    RET
.NEG:
    LXI H, 0FFFFH
    RET

; RT_FPUSH: Push FAC (4 bytes) onto CPU stack (preserving return address)
RT_FPUSH:
    POP B                       ; Return address in BC
    LHLD FAC+2
    PUSH H
    LHLD FAC
    PUSH H
    PUSH B
    RET

; RT_FPOP_A: Pop 4 bytes from CPU stack into FARG
RT_FPOP_A:
    POP B                       ; Return address in BC
    POP H
    SHLD FARG
    POP H
    SHLD FARG+2
    PUSH B
    RET

; RT_FPOP_F: Pop 4 bytes from CPU stack into FAC
RT_FPOP_F:
    POP B
    POP H
    SHLD FAC
    POP H
    SHLD FAC+2
    PUSH B
    RET

; ----------------------------------------------------------------------------
; Internal Unpack / Pack
; ----------------------------------------------------------------------------
FP_UNPACK_F:
    XRA A
    STA UF_G
    STA UF_E+1
    LDA FAC+3
    STA UF_E
    ORA A
    JNZ .NZ
    STA UF_M0
    STA UF_M1
    STA UF_M2
    STA UF_S
    RET
.NZ:
    LDA FAC
    STA UF_M0
    LDA FAC+1
    STA UF_M1
    LDA FAC+2
    MOV B, A
    ANI 80H
    STA UF_S
    MOV A, B
    ORI 80H                     ; Restore implicit leading 1
    STA UF_M2
    RET

FP_UNPACK_A:
    XRA A
    STA UA_G
    STA UA_E+1
    LDA FARG+3
    STA UA_E
    ORA A
    JNZ .NZ
    STA UA_M0
    STA UA_M1
    STA UA_M2
    STA UA_S
    RET
.NZ:
    LDA FARG
    STA UA_M0
    LDA FARG+1
    STA UA_M1
    LDA FARG+2
    MOV B, A
    ANI 80H
    STA UA_S
    MOV A, B
    ORI 80H
    STA UA_M2
    RET

; FP_NORM_PACK: Normalize (UF_M2:M1:M0:G), round, check exp range, pack to FAC.
; Sets CY=1 on overflow, CY=0 on success.
FP_NORM_PACK:
    ; Check if all 32 mantissa+guard bytes are zero
    LDA UF_M2
    MOV B, A
    LDA UF_M1
    ORA B
    MOV B, A
    LDA UF_M0
    ORA B
    MOV B, A
    LDA UF_G
    ORA B
    JNZ .NORM_LOOP
    CALL RT_FZERO
    ORA A                       ; CY=0
    RET
.NORM_LOOP:
    LDA UF_M2
    ORA A
    JM .ROUND                   ; Bit 7 set -> normalized!
    ; Shift (M2:M1:M0:G) left 1 bit
    LDA UF_G
    ADD A
    STA UF_G
    LDA UF_M0
    RAL
    STA UF_M0
    LDA UF_M1
    RAL
    STA UF_M1
    LDA UF_M2
    RAL
    STA UF_M2
    ; Decrement 16-bit exponent UF_E
    LHLD UF_E
    DCX H
    SHLD UF_E
    JMP .NORM_LOOP
.ROUND:
    ; Round to nearest if UF_G >= 80H
    LDA UF_G
    ORA A
    JP .CHK_EXP
    LDA UF_M0
    ADI 1
    STA UF_M0
    LDA UF_M1
    ACI 0
    STA UF_M1
    LDA UF_M2
    ACI 0
    STA UF_M2
    JNC .CHK_EXP
    ; Carry out of bit 23: set M2=80H, increment exponent
    MVI A, 80H
    STA UF_M2
    LHLD UF_E
    INX H
    SHLD UF_E
.CHK_EXP:
    LHLD UF_E
    ; If H < 0 or (H == 0 and L == 0) -> underflow to 0.0
    MOV A, H
    ORA A
    JM .UNDERFLOW
    JNZ .OVERFLOW               ; H > 0 -> exp >= 256 -> overflow!
    MOV A, L
    ORA A
    JZ .UNDERFLOW
    ; Pack into FAC
    STA FAC+3
    LDA UF_M0
    STA FAC
    LDA UF_M1
    STA FAC+1
    LDA UF_M2
    ANI 7FH
    MOV B, A
    LDA UF_S
    ORA B
    STA FAC+2
    ORA A                       ; CY=0
    RET
.UNDERFLOW:
    CALL RT_FZERO
    ORA A                       ; CY=0
    RET
.OVERFLOW:
    ; Clamp to max float and signal CY=1
    MVI A, 0FFH
    STA FAC
    STA FAC+1
    STA FAC+3
    LDA UF_S
    ORI 7FH
    STA FAC+2
    STC
    RET

; ----------------------------------------------------------------------------
; RT_ITOF: Convert signed 16-bit integer in HL to MBF32 in FAC
; ----------------------------------------------------------------------------
RT_ITOF:
    MOV A, H
    ORA L
    JNZ .NZ
    JMP RT_FZERO
.NZ:
    XRA A
    STA UF_S
    STA UF_M0
    STA UF_G
    STA UF_E+1
    MOV A, H
    ORA A
    JP .POS
    MVI A, 80H
    STA UF_S
    CALL RT_INEG                ; HL = |val| (works even for -32768 -> 8000H!)
.POS:
    MOV A, H
    STA UF_M2
    MOV A, L
    STA UF_M1
    ; Value is (UF_M2:UF_M1) * 2^0 = ((UF_M2:UF_M1:00) / 2^24) * 2^16
    ; So biased exponent = 128 + 16 = 144 = 90H
    MVI A, 90H
    STA UF_E
    JMP FP_NORM_PACK

; ----------------------------------------------------------------------------
; RT_FTOI: Truncate/convert FAC toward zero (FIX) to signed 16-bit int in HL.
; Sets CY=1 if out of int16 range (-32768..32767).
; ----------------------------------------------------------------------------
RT_FTOI:
    LDA FAC+3
    ORA A
    JNZ .NZ
    LXI H, 0
    ORA A
    RET
.NZ:
    CPI 81H                     ; If exp < 81H (|x| < 1.0), result is 0
    JNC .GE1
    LXI H, 0
    ORA A
    RET
.GE1:
    CPI 91H                     ; If exp > 90H (|x| >= 65536), overflow
    JNC .OVF
    CALL FP_UNPACK_F
    ; Shift count right = 90H - UF_E (0..15)
    LDA UF_E
    MOV B, A
    MVI A, 90H
    SUB B
    MOV B, A                    ; B = shifts right (0..15)
    LDA UF_M2
    MOV H, A
    LDA UF_M1
    MOV L, A
    MOV A, B
    ORA A
    JZ .SHIFTED
.SLOOP:
    MOV A, H
    ORA A
    RAR
    MOV H, A
    MOV A, L
    RAR
    MOV L, A
    DCR B
    JNZ .SLOOP
.SHIFTED:
    LDA UF_S
    ORA A
    JM .NEG_CHK
    ; Positive: must be <= 7FFFH
    MOV A, H
    ORA A
    JM .OVF
    ORA A                       ; CY=0
    RET
.NEG_CHK:
    ; Negative: magnitude must be <= 8000H
    MOV A, H
    CPI 80H
    JC .DO_NEG
    JNZ .OVF
    MOV A, L
    ORA A
    JNZ .OVF
    ; Exactly -32768 -> HL = 8000H, CY=0
    ORA A
    RET
.DO_NEG:
    CALL RT_INEG
    ORA A
    RET
.OVF:
    LXI H, 0
    STC
    RET

; ----------------------------------------------------------------------------
; RT_FFLOOR: FAC = INT(FAC) (largest integer <= FAC, i.e., floor)
; ----------------------------------------------------------------------------
RT_FFLOOR:
    LDA FAC+3
    ORA A
    RZ                          ; INT(0) = 0
    CPI 98H                     ; If exp >= 128+24 (|x| >= 2^23), already integer!
    RNC
    ; Remember if negative and had fractional bits
    CALL FP_UNPACK_F
    LDA UF_E
    CPI 81H
    JNC .GE1
    ; |x| < 1.0: if positive -> 0.0, if negative -> -1.0
    LDA UF_S
    ORA A
    JM .RET_M1
    JMP RT_FZERO
.RET_M1:
    LXI H, FP_ONE
    CALL RT_FLDF
    JMP RT_FNEG
.GE1:
    ; Integer bits count = UF_E - 80H (1..23); fractional bits to clear = 24 - int_bits = 98H - UF_E
    MOV B, A
    MVI A, 98H
    SUB B                       ; A = frac_bits (1..23)
    MOV C, A
    MVI D, 0                    ; D = OR of cleared fractional bits
    ; Mask off C lowest bits of (UF_M2:UF_M1:UF_M0)
    ; Shift right C bits into temp? Even simpler: clear bit-by-bit in a 3-byte mask!
    ; Build 24-bit mask of C ones from LSB:
    LXI H, 0                    ; H:L = mask1:mask0
    MVI E, 0                    ; E = mask2
.MLOOP:
    STC
    MOV A, L
    RAL
    MOV L, A
    MOV A, H
    RAL
    MOV H, A
    MOV A, E
    RAL
    MOV E, A
    DCR C
    JNZ .MLOOP
    ; Test if any fractional bits were set
    LDA UF_M0
    ANA L
    MOV D, A
    LDA UF_M1
    ANA H
    ORA D
    MOV D, A
    LDA UF_M2
    ANA E
    ORA D
    MOV D, A                    ; D != 0 if had fraction
    ; Clear fractional bits
    MOV A, L
    CMA
    MOV B, A
    LDA UF_M0
    ANA B
    STA UF_M0
    MOV A, H
    CMA
    MOV B, A
    LDA UF_M1
    ANA B
    STA UF_M1
    MOV A, E
    CMA
    MOV B, A
    LDA UF_M2
    ANA B
    STA UF_M2
    PUSH D
    CALL FP_NORM_PACK
    POP D
    ; If negative and had fraction, subtract 1.0
    MOV A, D
    ORA A
    RZ
    LDA FAC+2
    ORA A
    RP
    ; FAC = FAC - 1.0
    CALL RT_FMOV_FA             ; FARG = FAC
    LXI H, FP_ONE
    CALL RT_FLDF                ; FAC = 1.0
    JMP RT_FSUB                 ; FAC = FARG - 1.0

; ----------------------------------------------------------------------------
; RT_FFIX: FAC = FIX(FAC) (truncate fractional part toward zero)
; ----------------------------------------------------------------------------
RT_FFIX:
    LDA FAC+2
    ORA A
    JP RT_FFLOOR
    CALL RT_FNEG
    CALL RT_FFLOOR
    JMP RT_FNEG

; ----------------------------------------------------------------------------
; RT_FSUB: FAC = FARG - FAC
; ----------------------------------------------------------------------------
RT_FSUB:
    CALL RT_FNEG
    ; Fall through into RT_FADD!

; ----------------------------------------------------------------------------
; RT_FADD: FAC = FARG + FAC
; Sets CY=1 on overflow, CY=0 otherwise.
; ----------------------------------------------------------------------------
RT_FADD:
    LDA FARG+3
    ORA A
    RZ                          ; FARG == 0 -> return FAC (CY=0 from ORA)
    LDA FAC+3
    ORA A
    JNZ .BOTH_NZ
    CALL RT_FMOV_AF             ; FAC == 0 -> FAC = FARG
    ORA A
    RET
.BOTH_NZ:
    CALL FP_UNPACK_F
    CALL FP_UNPACK_A
    ; Ensure UF_E >= UA_E (swap UF and UA if UA_E > UF_E)
    LDA UF_E
    MOV B, A
    LDA UA_E
    CMP B
    JC .NO_SWAP
    JZ .NO_SWAP
    ; Swap UF (7 bytes) and UA (7 bytes)
    LXI H, UF_G
    LXI D, UA_G
    MVI C, 7
.SWLOOP:
    MOV A, M
    MOV B, A
    LDAX D
    MOV M, A
    MOV A, B
    STAX D
    INX H
    INX D
    DCR C
    JNZ .SWLOOP
.NO_SWAP:
    ; diff = UF_E - UA_E
    LDA UA_E
    MOV B, A
    LDA UF_E
    SUB B
    JZ .ALIGNED
    CPI 25
    JC .DO_SHIFT
    ; UA too small -> pack UF as result
    JMP FP_NORM_PACK
.DO_SHIFT:
    MOV B, A
.SHLOOP:
    LDA UA_M2
    ORA A
    RAR
    STA UA_M2
    LDA UA_M1
    RAR
    STA UA_M1
    LDA UA_M0
    RAR
    STA UA_M0
    LDA UA_G
    RAR
    STA UA_G
    DCR B
    JNZ .SHLOOP
.ALIGNED:
    ; Check if signs match
    LDA UF_S
    MOV B, A
    LDA UA_S
    XRA B
    JM .DIFF_SIGN
    ; Same sign: add 32-bit (UF_M2:M1:M0:G) + (UA_M2:M1:M0:G)
    LDA UF_G
    MOV B, A
    LDA UA_G
    ADD B
    STA UF_G
    LDA UF_M0
    MOV B, A
    LDA UA_M0
    ADC B
    STA UF_M0
    LDA UF_M1
    MOV B, A
    LDA UA_M1
    ADC B
    STA UF_M1
    LDA UF_M2
    MOV B, A
    LDA UA_M2
    ADC B
    STA UF_M2
    JNC .PACK
    ; Carry out -> shift right 1 bit with carry=1 into bit 23, inc exponent
    STC
    LDA UF_M2
    RAR
    STA UF_M2
    LDA UF_M1
    RAR
    STA UF_M1
    LDA UF_M0
    RAR
    STA UF_M0
    LDA UF_G
    RAR
    STA UF_G
    LHLD UF_E
    INX H
    SHLD UF_E
.PACK:
    JMP FP_NORM_PACK

.DIFF_SIGN:
    ; Compare magnitudes (UF_M2:M1:M0:G) vs (UA_M2:M1:M0:G)
    LDA UF_M2
    MOV B, A
    LDA UA_M2
    CMP B
    JC .SUB_F_A                 ; UA < UF
    JNZ .SUB_A_F                ; UA > UF
    LDA UF_M1
    MOV B, A
    LDA UA_M1
    CMP B
    JC .SUB_F_A
    JNZ .SUB_A_F
    LDA UF_M0
    MOV B, A
    LDA UA_M0
    CMP B
    JC .SUB_F_A
    JNZ .SUB_A_F
    LDA UF_G
    MOV B, A
    LDA UA_G
    CMP B
    JC .SUB_F_A
    JNZ .SUB_A_F
    ; Equal magnitudes with opposite signs -> exact 0.0!
    CALL RT_FZERO
    ORA A
    RET
.SUB_F_A:
    ; UF = UF - UA
    LDA UA_G
    MOV B, A
    LDA UF_G
    SUB B
    STA UF_G
    LDA UA_M0
    MOV B, A
    LDA UF_M0
    SBB B
    STA UF_M0
    LDA UA_M1
    MOV B, A
    LDA UF_M1
    SBB B
    STA UF_M1
    LDA UA_M2
    MOV B, A
    LDA UF_M2
    SBB B
    STA UF_M2
    JMP FP_NORM_PACK
.SUB_A_F:
    ; UF = UA - UF, sign = UA_S
    LDA UA_S
    STA UF_S
    LDA UF_G
    MOV B, A
    LDA UA_G
    SUB B
    STA UF_G
    LDA UF_M0
    MOV B, A
    LDA UA_M0
    SBB B
    STA UF_M0
    LDA UF_M1
    MOV B, A
    LDA UA_M1
    SBB B
    STA UF_M1
    LDA UF_M2
    MOV B, A
    LDA UA_M2
    SBB B
    STA UF_M2
    JMP FP_NORM_PACK

; ----------------------------------------------------------------------------
; RT_FMUL: FAC = FARG * FAC
; Sets CY=1 on overflow, CY=0 otherwise.
; ----------------------------------------------------------------------------
RT_FMUL:
    LDA FAC+3
    ORA A
    JZ .RET_ZERO
    LDA FARG+3
    ORA A
    JZ .RET_ZERO
    CALL FP_UNPACK_F
    CALL FP_UNPACK_A
    ; Result sign
    LDA UF_S
    MOV B, A
    LDA UA_S
    XRA B
    STA UF_S
    ; Result exponent = UF_E + UA_E - 128
    LHLD UF_E
    XCHG
    LHLD UA_E
    DAD D
    LXI D, 0FF80H               ; -128
    DAD D
    SHLD UF_E
    ; 24x24 -> 32 top bits in FP_P+0..3 (P0=guard, P1=M0, P2=M1, P3=M2)
    XRA A
    STA FP_P
    STA FP_P+1
    STA FP_P+2
    STA FP_P+3
    ; Shift-and-add over 24 bits of UF_M2:M1:M0 (LSB first)
    MVI A, 24
    STA FP_CNT
.MLOOP:
    ; Shift multiplier UF_M right 1 -> LSB in CY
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
    JNC .SHIFT_P
    ; Add UA_M2:M1:M0 into top 24 bits FP_P+3:P+2:P+1
    LDA FP_P+1
    MOV B, A
    LDA UA_M0
    ADD B
    STA FP_P+1
    LDA FP_P+2
    MOV B, A
    LDA UA_M1
    ADC B
    STA FP_P+2
    LDA FP_P+3
    MOV B, A
    LDA UA_M2
    ADC B
    STA FP_P+3
    ; Carry from addition is shifted into bit 7 of FP_P+3!
    JMP .SHIFT_P_CY
.SHIFT_P:
    ORA A                       ; CY = 0
.SHIFT_P_CY:
    LDA FP_P+3
    RAR
    STA FP_P+3
    LDA FP_P+2
    RAR
    STA FP_P+2
    LDA FP_P+1
    RAR
    STA FP_P+1
    LDA FP_P
    RAR
    STA FP_P
    LDA FP_CNT
    DCR A
    STA FP_CNT
    JNZ .MLOOP
    ; Move product into UF_M2:M1:M0:G and normalize+pack!
    LDA FP_P
    STA UF_G
    LDA FP_P+1
    STA UF_M0
    LDA FP_P+2
    STA UF_M1
    LDA FP_P+3
    STA UF_M2
    JMP FP_NORM_PACK
.RET_ZERO:
    CALL RT_FZERO
    ORA A
    RET

; ----------------------------------------------------------------------------
; RT_FDIV: FAC = FARG / FAC
; Sets CY=1 on division by zero or overflow.
; ----------------------------------------------------------------------------
RT_FDIV:
    LDA FAC+3
    ORA A
    JNZ .NZ_DIV
    STC                         ; Division by zero!
    RET
.NZ_DIV:
    LDA FARG+3
    ORA A
    JNZ .BOTH_NZ
    CALL RT_FZERO
    ORA A
    RET
.BOTH_NZ:
    CALL FP_UNPACK_F            ; Divisor = UF_M
    CALL FP_UNPACK_A            ; Dividend = UA_M
    ; Result sign
    LDA UF_S
    MOV B, A
    LDA UA_S
    XRA B
    STA UF_S
    ; Result exp = UA_E - UF_E + 128
    LHLD UF_E
    XCHG
    LHLD UA_E
    ; HL = HL - DE
    MOV A, L
    SUB E
    MOV L, A
    MOV A, H
    SBB D
    MOV H, A
    LXI D, 128
    DAD D
    SHLD UF_E
    ; Copy dividend UA_M into 32-bit remainder FP_R+0..3 (R3=0, R2=M2, R1=M1, R0=M0)
    LDA UA_M0
    STA FP_R
    LDA UA_M1
    STA FP_R+1
    LDA UA_M2
    STA FP_R+2
    XRA A
    STA FP_R+3
    ; Clear 25-bit quotient in FP_P+0..3 (P3=M2, P2=M1, P1=M0, P0 bit 7=guard)
    STA FP_P
    STA FP_P+1
    STA FP_P+2
    STA FP_P+3
    ; Check if dividend >= divisor; if so inc exp, else shift dividend left 1
    CALL .CMP_REM_DIV
    JC .SHIFT_FIRST
    LHLD UF_E
    INX H
    SHLD UF_E
    JMP .START_DIV
.SHIFT_FIRST:
    CALL .SHL_REM
.START_DIV:
    ; Run 25 iterations: produce 24 mantissa bits + 1 guard bit (into bit 7 of UF_G)
    MVI A, 25
    STA FP_CNT
.DLOOP:
    ; Shift quotient left 1 (bit 0 becomes 0)
    LDA FP_P
    ADD A
    STA FP_P
    LDA FP_P+1
    RAL
    STA FP_P+1
    LDA FP_P+2
    RAL
    STA FP_P+2
    LDA FP_P+3
    RAL
    STA FP_P+3
    ; Compare FP_R with UF_M (divisor)
    CALL .CMP_REM_DIV
    JC .NO_SUB
    ; FP_R -= UF_M
    LDA UF_M0
    MOV B, A
    LDA FP_R
    SUB B
    STA FP_R
    LDA UF_M1
    MOV B, A
    LDA FP_R+1
    SBB B
    STA FP_R+1
    LDA UF_M2
    MOV B, A
    LDA FP_R+2
    SBB B
    STA FP_R+2
    LDA FP_R+3
    SBI 0
    STA FP_R+3
    ; Set bit 0 of quotient
    LDA FP_P
    ORI 1
    STA FP_P
.NO_SUB:
    CALL .SHL_REM
    LDA FP_CNT
    DCR A
    STA FP_CNT
    JNZ .DLOOP
    ; After 25 shifts left into 32-bit FP_P+3:P2:P1:P0:
    ; Bit 24 is at bit 0 of FP_P+3! Shift left 7 more bits?
    ; Better: shift right 1 bit -> bits 24..1 in FP_P+2:P1:P0? Wait:
    ; Let's check exact bit positions after 25 iterations!
    ; Iter 1 puts b24 at P0.0 -> after 24 more shifts, b24 is at bit 24 = P3.0!
    ; b23..b17 are at P2.7..P2.1, ..., b1 is at P0.1, b0 (guard) is at P0.0!
    ; So: guard bit = P0.0 -> shift P3:P2:P1:P0 right 1 bit:
    ;   P0.0 -> CY -> RAR into UF_G (so guard bit is in bit 7 of UF_G!)
    ;   P2:P1:P0 now hold b24..b1!
    LDA FP_P+3
    ORA A
    RAR
    LDA FP_P+2
    RAR
    STA UF_M2
    LDA FP_P+1
    RAR
    STA UF_M1
    LDA FP_P
    RAR
    STA UF_M0
    MVI A, 0
    RAR                         ; Guard bit -> bit 7 of A (80H or 00H)
    STA UF_G
    JMP FP_NORM_PACK

.SHL_REM:
    LDA FP_R
    ADD A
    STA FP_R
    LDA FP_R+1
    RAL
    STA FP_R+1
    LDA FP_R+2
    RAL
    STA FP_R+2
    LDA FP_R+3
    RAL
    STA FP_R+3
    RET

; Compare 32-bit FP_R vs 24-bit UF_M. Returns CY=1 if FP_R < UF_M.
.CMP_REM_DIV:
    LDA FP_R+3
    ORA A
    RNZ                         ; R3 > 0 -> R >= M (CY=0 from ORA!)
    LDA UF_M2
    MOV B, A
    LDA FP_R+2
    CMP B
    RNZ
    LDA UF_M1
    MOV B, A
    LDA FP_R+1
    CMP B
    RNZ
    LDA UF_M0
    MOV B, A
    LDA FP_R
    CMP B
    RET

; ----------------------------------------------------------------------------
; RT_FCMP: Compare FARG vs FAC.
; Returns A = 0 (Z=1) if FARG == FAC
;         A = 1 (CY=0, Z=0) if FARG > FAC
;         A = FFH (CY=1, Z=0) if FARG < FAC
; ----------------------------------------------------------------------------
RT_FCMP:
    LDA FARG+3
    MOV B, A
    LDA FAC+3
    ORA B
    JNZ .NOT_BOTH_ZERO
    XRA A                       ; Both 0.0 -> equal (A=0, Z=1, CY=0)
    RET
.NOT_BOTH_ZERO:
    ; Check signs (treat 0.0 as positive)
    LDA FARG+3
    ORA A
    JZ .A_POS
    LDA FARG+2
    ANI 80H
.A_POS:
    MOV B, A                    ; B = sign of FARG (00H or 80H)
    LDA FAC+3
    ORA A
    JZ .F_POS
    LDA FAC+2
    ANI 80H
.F_POS:
    MOV C, A                    ; C = sign of FAC (00H or 80H)
    CMP B
    JZ .SAME_SIGN
    ; Different signs: if B=80H (FARG < 0 <= FAC) -> FARG < FAC
    MOV A, B
    ORA A
    JM .RET_LT
    JMP .RET_GT
.SAME_SIGN:
    ; Compare magnitudes: byte 3 (exp), byte 2 (& 7FH), byte 1, byte 0
    LDA FAC+3
    MOV D, A
    LDA FARG+3
    CMP D
    JNZ .MAG_DIFF
    LDA FAC+2
    ANI 7FH
    MOV D, A
    LDA FARG+2
    ANI 7FH
    CMP D
    JNZ .MAG_DIFF
    LDA FAC+1
    MOV D, A
    LDA FARG+1
    CMP D
    JNZ .MAG_DIFF
    LDA FAC
    MOV D, A
    LDA FARG
    CMP D
    JNZ .MAG_DIFF
    XRA A                       ; Equal!
    RET
.MAG_DIFF:
    ; CY=1 means |FARG| < |FAC|. If both negative (B=80H), invert result!
    JC .MAG_LT
    ; |FARG| > |FAC|
    MOV A, B
    ORA A
    JM .RET_LT
    JMP .RET_GT
.MAG_LT:
    MOV A, B
    ORA A
    JM .RET_GT
.RET_LT:
    MVI A, 0FFH
    ORA A                       ; Z=0
    STC                         ; CY=1
    RET
.RET_GT:
    MVI A, 1
    ORA A                       ; Z=0, CY=0
    RET

; ----------------------------------------------------------------------------
; RT_ATOF: Parse ASCII float string at (HL) into FAC.
; Advances HL past parsed number. Supports optional sign, decimal point, E±nn.
; ----------------------------------------------------------------------------
RT_ATOF:
    ; Skip leading spaces
.SKIP_SP:
    MOV A, M
    CPI ' '
    JNZ .SIGN
    INX H
    JMP .SKIP_SP
.SIGN:
    XRA A
    STA FP_NEG
    STA FP_EXP10
    MOV A, M
    CPI '-'
    JNZ .CHK_PLUS
    MVI A, 1
    STA FP_NEG
    INX H
    JMP .INIT_ACC
.CHK_PLUS:
    CPI '+'
    JNZ .INIT_ACC
    INX H
.INIT_ACC:
    PUSH H
    CALL RT_FZERO
    POP H
    MVI C, 0                    ; C = seen_dot flag
.DLOOP:
    MOV A, M
    CPI '.'
    JNZ .CHK_DIG
    MOV A, C
    ORA A
    JNZ .CHK_EXP                ; Second dot stops parse
    MVI C, 1
    INX H
    JMP .DLOOP
.CHK_DIG:
    CPI '0'
    JC .CHK_EXP
    CPI '9' + 1
    JNC .CHK_EXP
    SUI '0'
    PUSH H
    PUSH B
    PUSH PSW
    ; FAC = FAC * 10 + digit
    CALL RT_FMOV_FA
    LXI H, FP_TEN
    CALL RT_FLDF
    CALL RT_FMUL
    CALL RT_FMOV_FA
    POP PSW
    MOV L, A
    MVI H, 0
    CALL RT_ITOF
    CALL RT_FADD
    POP B
    POP H
    ; If after decimal point, decrement FP_EXP10
    MOV A, C
    ORA A
    JZ .NEXT_D
    LDA FP_EXP10
    DCR A
    STA FP_EXP10
.NEXT_D:
    INX H
    JMP .DLOOP
.CHK_EXP:
    MOV A, M
    CALL RT_TOUPPER
    CPI 'E'
    JNZ .APPLY_EXP
    INX H
    MVI B, 0                    ; B = exp sign (0=+, 1=-)
    MOV A, M
    CPI '-'
    JNZ .E_PLUS
    MVI B, 1
    INX H
    JMP .E_DIGS
.E_PLUS:
    CPI '+'
    JNZ .E_DIGS
    INX H
.E_DIGS:
    MVI C, 0                    ; C = parsed exponent
.ELOOP:
    MOV A, M
    CPI '0'
    JC .E_DONE
    CPI '9' + 1
    JNC .E_DONE
    SUI '0'
    MOV D, A
    ; C = C * 10 + D
    MOV A, C
    ADD A
    ADD A
    ADD C
    ADD A
    ADD D
    MOV C, A
    INX H
    JMP .ELOOP
.E_DONE:
    MOV A, B
    ORA A
    JZ .E_ADD
    MOV A, C
    CMA
    INR A
    MOV C, A
.E_ADD:
    LDA FP_EXP10
    ADD C
    STA FP_EXP10
.APPLY_EXP:
    PUSH H                      ; Save ending string pointer
    LDA FP_EXP10
    ORA A
    JZ .APPLY_SIGN
    JM .NEG_EXP
    MOV B, A
.POS_EXP:
    PUSH B
    CALL RT_FMOV_FA
    LXI H, FP_TEN
    CALL RT_FLDF
    CALL RT_FMUL
    POP B
    DCR B
    JNZ .POS_EXP
    JMP .APPLY_SIGN
.NEG_EXP:
    CMA
    INR A
    MOV B, A
.NEG_EL:
    PUSH B
    CALL RT_FMOV_FA
    LXI H, FP_TEN
    CALL RT_FLDF
    CALL RT_FDIV
    POP B
    DCR B
    JNZ .NEG_EL
.APPLY_SIGN:
    LDA FP_NEG
    ORA A
    JZ .DONE
    CALL RT_FNEG
.DONE:
    POP H
    RET

