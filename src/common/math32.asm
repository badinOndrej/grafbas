; ============================================================================
; 32-bit MBF Transcendental Math Functions & PRNG (Intel 8080)
; Functions: SQR, SIN, COS, TAN, ATN, LOG, EXP, FPOW (^), RND
; All take argument in FAC (FPOW takes FARG ^ FAC) and return result in FAC.
; ============================================================================

; --- MBF32 Mathematical Constants ---
FP_PI:          DB 0DBH, 00FH, 049H, 082H       ; 3.14159265
FP_2PI:         DB 0DBH, 00FH, 049H, 083H       ; 6.28318531
FP_PI2:         DB 0DBH, 00FH, 049H, 081H       ; 1.57079633
FP_PI4:         DB 0DBH, 00FH, 049H, 080H       ; 0.785398163
FP_INV2PI:      DB 083H, 0F9H, 022H, 07EH       ; 1 / (2*pi)
FP_LN2:         DB 018H, 072H, 031H, 080H       ; ln(2) = 0.69314718
FP_INV_LN2:     DB 03BH, 0AAH, 038H, 081H       ; 1 / ln(2) = 1.44269504
FP_SQRTHALF:    DB 0F3H, 004H, 035H, 080H       ; sqrt(0.5) = 0.70710678
FP_TANPI8:      DB 0CDH, 013H, 054H, 07FH       ; tan(pi/8) = 0.41421356
FP_INV32768:    DB 000H, 000H, 000H, 072H       ; 1 / 32768

; Polynomial tables (count byte, highest degree coeff first -> Horner's rule!)
POLY_SIN:
    DB 5
    DB 01DH, 0EFH, 038H, 06EH   ; +1/9!
    DB 001H, 00DH, 0D0H, 074H   ; -1/7!
    DB 089H, 088H, 008H, 07AH   ; +1/5!
    DB 0ABH, 0AAH, 0AAH, 07EH   ; -1/3!
    DB 000H, 000H, 000H, 081H   ; +1

POLY_EXP:
    DB 8
    DB 001H, 00DH, 050H, 074H   ; 1/7!
    DB 061H, 00BH, 036H, 077H   ; 1/6!
    DB 089H, 088H, 008H, 07AH   ; 1/5!
    DB 0ABH, 0AAH, 02AH, 07CH   ; 1/4!
    DB 0ABH, 0AAH, 02AH, 07EH   ; 1/3!
    DB 000H, 000H, 000H, 080H   ; 1/2!
    DB 000H, 000H, 000H, 081H   ; 1
    DB 000H, 000H, 000H, 081H   ; 1

POLY_LOG:
    DB 5
    DB 039H, 08EH, 063H, 07EH   ; 2/9
    DB 025H, 049H, 012H, 07FH   ; 2/7
    DB 0CDH, 0CCH, 04CH, 07FH   ; 2/5
    DB 0ABH, 0AAH, 02AH, 080H   ; 2/3
    DB 000H, 000H, 000H, 082H   ; 2

POLY_ATN:
    DB 7
    DB 0D9H, 089H, 01DH, 07DH   ; +1/13
    DB 08CH, 02EH, 0BAH, 07DH   ; -1/11
    DB 039H, 08EH, 063H, 07DH   ; +1/9
    DB 025H, 049H, 092H, 07EH   ; -1/7
    DB 0CDH, 0CCH, 04CH, 07EH   ; +1/5
    DB 0ABH, 0AAH, 0AAH, 07FH   ; -1/3
    DB 000H, 000H, 000H, 081H   ; +1

; Math scratch variables
M_X:            DS 4
M_Y:            DS 4
M_Z:            DS 4
M_CNT:          DS 1
M_SIGN:         DS 1
RND_SEED:       DW 1234H        ; 16-bit PRNG state
RND_LAST:       DB 00H, 00H, 00H, 00H

; ----------------------------------------------------------------------------
; FP_POLY_EVAL: Evaluate polynomial at (HL) in variable FAC using Horner's rule.
; Table format: DB count, followed by `count` MBF32 coeffs from highest to c0.
; Result in FAC.
; ----------------------------------------------------------------------------
FP_POLY_EVAL:
    PUSH H
    LXI H, M_X
    CALL RT_FSTF                ; M_X = x
    POP H
    MOV A, M                    ; count
    STA M_CNT
    INX H
    ; Load first (highest) coeff into FAC
    PUSH H
    CALL RT_FLDF
    POP H
    LXI D, 4
    DAD D
.LOOP:
    LDA M_CNT
    DCR A
    RZ
    STA M_CNT
    PUSH H
    ; FAC = FAC * M_X + coeff
    LXI H, M_X
    CALL RT_FLDA
    CALL RT_FMUL
    POP H
    PUSH H
    CALL RT_FLDA
    CALL RT_FADD
    POP H
    LXI D, 4
    DAD D
    JMP .LOOP

; ----------------------------------------------------------------------------
; FP_POLY_ODD: Evaluate x * P(x^2) where table P is at (HL) and x is in FAC.
; ----------------------------------------------------------------------------
FP_POLY_ODD:
    PUSH H                      ; Save table ptr
    LXI H, M_Y
    CALL RT_FSTF                ; M_Y = x
    CALL RT_FMOV_FA
    CALL RT_FMUL                ; FAC = x^2
    POP H
    CALL FP_POLY_EVAL           ; FAC = P(x^2)
    LXI H, M_Y
    CALL RT_FLDA
    JMP RT_FMUL                 ; FAC = x * P(x^2)

; ----------------------------------------------------------------------------
; RT_FSQR: FAC = SQR(FAC). Sets CY=1 if FAC < 0.
; Uses fast exponent halving initial guess + 4 Newton-Raphson iterations.
; ----------------------------------------------------------------------------
RT_FSQR:
    LDA FAC+3
    ORA A
    RZ                          ; SQR(0) = 0 (CY=0)
    LDA FAC+2
    ORA A
    JP .POS
    STC                         ; Negative -> error!
    RET
.POS:
    LXI H, M_Y
    CALL RT_FSTF                ; M_Y = S
    ; Initial guess: y0 has exponent = ((exp - 128) >> 1) + 128 + 1
    LDA FAC+3
    SUI 80H                     ; Signed e = exp - 128
    ; Arithmetic shift right 1
    MOV B, A
    RLC                         ; Sign -> CY
    MOV A, B
    RAR                         ; Signed e / 2
    ADI 81H                     ; Biased guess exp
    STA FAC+3
    ; 4 Newton-Raphson iterations: x = 0.5 * (x + S/x)
    MVI A, 4
    STA M_CNT
.NLOOP:
    LXI H, M_X
    CALL RT_FSTF                ; M_X = x
    LXI H, M_Y
    CALL RT_FLDA                ; FARG = S
    CALL RT_FDIV                ; FAC = S / x
    LXI H, M_X
    CALL RT_FLDA                ; FARG = x
    CALL RT_FADD                ; FAC = x + S/x
    ; Multiply by 0.5 (simply decrement exponent!)
    LDA FAC+3
    ORA A
    JZ .DONE
    DCR A
    STA FAC+3
    LDA M_CNT
    DCR A
    STA M_CNT
    JNZ .NLOOP
.DONE:
    ORA A                       ; CY=0
    RET

; ----------------------------------------------------------------------------
; RT_FCOS: FAC = COS(FAC) = SIN(FAC + PI/2)
; ----------------------------------------------------------------------------
RT_FCOS:
    LXI H, FP_PI2
    CALL RT_FLDA
    CALL RT_FADD
    ; Fall through to RT_FSIN

; ----------------------------------------------------------------------------
; RT_FSIN: FAC = SIN(FAC) (radians)
; Range reduction: k = floor(x / (2*pi)), r = x - k*(2*pi) in [0, 2*pi).
; Fold into [-pi/2, pi/2] and evaluate odd Taylor polynomial.
; ----------------------------------------------------------------------------
RT_FSIN:
    LDA FAC+3
    ORA A
    RZ
    ; Save x in M_Z
    LXI H, M_Z
    CALL RT_FSTF
    ; u = x * (1 / 2*pi)
    LXI H, FP_INV2PI
    CALL RT_FLDA
    CALL RT_FMUL
    CALL RT_FFLOOR              ; k = floor(u)
    LXI H, FP_2PI
    CALL RT_FLDA
    CALL RT_FMUL                ; k * 2*pi
    LXI H, M_Z
    CALL RT_FLDA                ; FARG = x
    CALL RT_FSUB                ; FAC = r = x - k*2*pi in [0, 2*pi)
    ; If r > pi: r = r - 2*pi -> r in (-pi, pi]
    CALL RT_FMOV_FA
    LXI H, FP_PI
    CALL RT_FLDF
    CALL RT_FCMP                ; FARG (r) vs FAC (pi)
    JC .IN_NEG_PI               ; r < pi
    JZ .IN_NEG_PI               ; r == pi
    LXI H, FP_2PI
    CALL RT_FLDF
    CALL RT_FSUB                ; r = r - 2*pi
    JMP .FOLD_HALF
.IN_NEG_PI:
    CALL RT_FMOV_AF             ; FAC = r
.FOLD_HALF:
    ; Now r in (-pi, pi]. Remember sign and fold |r| > pi/2 -> pi - |r|
    LDA FAC+2
    ANI 80H
    STA M_SIGN
    CALL RT_FABS
    CALL RT_FMOV_FA
    LXI H, FP_PI2
    CALL RT_FLDF
    CALL RT_FCMP                ; FARG (|r|) vs FAC (pi/2)
    JC .EVAL_SIN
    JZ .EVAL_SIN
    ; |r| > pi/2: r = pi - |r|
    ; Currently FARG = |r|, set FAC = |r| and FARG = pi
    CALL RT_FMOV_AF
    LXI H, FP_PI
    CALL RT_FLDA
    CALL RT_FSUB
    JMP .DO_POLY
.EVAL_SIN:
    CALL RT_FMOV_AF
.DO_POLY:
    LXI H, POLY_SIN
    CALL FP_POLY_ODD
    LDA M_SIGN
    ORA A
    RP
    JMP RT_FNEG

; ----------------------------------------------------------------------------
; RT_FTAN: FAC = TAN(FAC) = SIN(x) / COS(x)
; ----------------------------------------------------------------------------
RT_FTAN:
    LXI H, FP_TMP2
    CALL RT_FSTF                ; FP_TMP2 = x
    CALL RT_FSIN                ; FAC = sin(x)
    CALL RT_FPUSH               ; Push sin(x)
    LXI H, FP_TMP2
    CALL RT_FLDF                ; FAC = x
    CALL RT_FCOS                ; FAC = cos(x)
    CALL RT_FPOP_A              ; FARG = sin(x)
    JMP RT_FDIV                 ; FAC = sin(x) / cos(x)

; ----------------------------------------------------------------------------
; RT_FEXP: FAC = EXP(FAC) = 2^k * exp(r), where k = floor(x/ln2 + 0.5), r = x - k*ln2
; Sets CY=1 on overflow.
; ----------------------------------------------------------------------------
RT_FEXP:
    LDA FAC+3
    ORA A
    JNZ .NZ
    LXI H, FP_ONE
    CALL RT_FLDF
    ORA A
    RET
.NZ:
    LXI H, M_Z
    CALL RT_FSTF                ; M_Z = x
    ; k = floor(x / ln2 + 0.5)
    LXI H, FP_INV_LN2
    CALL RT_FLDA
    CALL RT_FMUL
    LXI H, FP_HALF
    CALL RT_FLDA
    CALL RT_FADD
    CALL RT_FFLOOR              ; FAC = k (float)
    ; Convert k to int16 to check range (-126..126)
    CALL RT_FPUSH               ; Save float k
    CALL RT_FTOI                ; HL = k (signed int16)
    JC .OVF_CHK
    ; Check if k > 126 -> overflow, k < -126 -> underflow to 0
    MOV A, H
    ORA A
    JM .CHK_UNDER
    JNZ .OVF_POP
    MOV A, L
    CPI 127
    JNC .OVF_POP
    JMP .K_OK
.CHK_UNDER:
    CPI 0FFH
    JNZ .UNDER_POP
    MOV A, L
    CPI 82H                     ; -126
    JC .UNDER_POP
.K_OK:
    MOV A, L
    STA M_SIGN                  ; Save signed 8-bit k in M_SIGN
    CALL RT_FPOP_F              ; FAC = k (float)
    LXI H, FP_LN2
    CALL RT_FLDA
    CALL RT_FMUL                ; k * ln2
    LXI H, M_Z
    CALL RT_FLDA                ; FARG = x
    CALL RT_FSUB                ; FAC = r = x - k*ln2, |r| <= ln2/2
    LXI H, POLY_EXP
    CALL FP_POLY_EVAL           ; FAC = exp(r)
    ; Multiply by 2^k by adding signed k to exponent FAC+3!
    LDA M_SIGN
    MOV B, A
    LDA FAC+3
    ADD B
    STA FAC+3
    ORA A
    RET
.OVF_CHK:
    CALL RT_FPOP_F
    LDA M_Z+2
    ORA A
    JM .RET_ZERO
    STC
    RET
.OVF_POP:
    CALL RT_FPOP_F
    STC
    RET
.UNDER_POP:
    CALL RT_FPOP_F
.RET_ZERO:
    CALL RT_FZERO
    ORA A
    RET

; ----------------------------------------------------------------------------
; RT_FLOG: FAC = LOG(FAC) (natural log). Sets CY=1 if FAC <= 0.
; Let x = m * 2^e with m in [sqrt(0.5), sqrt(2)].
; z = (m - 1) / (m + 1), ln(m) = 2*(z + z^3/3 + z^5/5 + z^7/7 + z^9/9).
; ln(x) = ln(m) + e * ln(2).
; ----------------------------------------------------------------------------
RT_FLOG:
    LDA FAC+3
    ORA A
    JZ .ERR                     ; LOG(0) -> error
    LDA FAC+2
    ORA A
    JM .ERR                     ; LOG(neg) -> error
    ; Extract e = FAC+3 - 128 (signed), set FAC+3 = 80H (so m in [0.5, 1.0))
    LDA FAC+3
    SUI 80H
    STA M_SIGN                  ; Signed 8-bit exponent e
    MVI A, 80H
    STA FAC+3
    ; If m < sqrt(0.5), double m (exp=81H) and decrement e
    CALL RT_FMOV_FA
    LXI H, FP_SQRTHALF
    CALL RT_FLDF
    CALL RT_FCMP                ; FARG (m) vs FAC (sqrt(0.5))
    CALL RT_FMOV_AF             ; Restore FAC = m
    JNC .M_OK
    MVI A, 81H
    STA FAC+3
    LDA M_SIGN
    DCR A
    STA M_SIGN
.M_OK:
    ; Compute z = (m - 1) / (m + 1)
    LXI H, M_Z
    CALL RT_FSTF                ; M_Z = m
    LXI H, FP_ONE
    CALL RT_FLDF                ; FAC = 1
    LXI H, M_Z
    CALL RT_FLDA                ; FARG = m
    CALL RT_FSUB                ; FAC = m - 1
    CALL RT_FPUSH               ; Push (m - 1)
    LXI H, M_Z
    CALL RT_FLDA
    LXI H, FP_ONE
    CALL RT_FLDF
    CALL RT_FADD                ; FAC = m + 1
    CALL RT_FPOP_A              ; FARG = m - 1
    CALL RT_FDIV                ; FAC = z = (m - 1) / (m + 1)
    LXI H, POLY_LOG
    CALL FP_POLY_ODD            ; FAC = ln(m)
    CALL RT_FPUSH               ; Push ln(m)
    ; Convert signed 8-bit M_SIGN to float, multiply by ln(2)
    LDA M_SIGN
    MOV L, A
    MVI H, 0
    ORA A
    JP .E_POS
    MVI H, 0FFH
.E_POS:
    CALL RT_ITOF                ; FAC = e
    LXI H, FP_LN2
    CALL RT_FLDA
    CALL RT_FMUL                ; FAC = e * ln(2)
    CALL RT_FPOP_A              ; FARG = ln(m)
    CALL RT_FADD                ; FAC = ln(m) + e*ln(2)
    ORA A
    RET
.ERR:
    STC
    RET

; ----------------------------------------------------------------------------
; RT_FATN: FAC = ATN(FAC) (radians, result in (-pi/2, pi/2))
; Range reduction:
;   1. Save sign, x = |x|
;   2. If x > 1: invert x = 1/x, flag_inv = 1
;   3. If x > tan(pi/8): u = (x - 1)/(x + 1), flag_mid = 1 -> result = pi/4 + poly(u)
;      Else poly(x)
;   4. If flag_inv: result = pi/2 - result
;   5. Apply original sign
; ----------------------------------------------------------------------------
RT_FATN:
    LDA FAC+3
    ORA A
    RZ
    LDA FAC+2
    ANI 80H
    STA M_SIGN                  ; Bit 7 = original sign
    CALL RT_FABS
    ; Check x > 1.0
    CALL RT_FMOV_FA
    LXI H, FP_ONE
    CALL RT_FLDF
    CALL RT_FCMP                ; FARG (x) vs FAC (1.0)
    JC .NO_INV
    JZ .NO_INV
    ; x > 1: set bit 0 of M_SIGN and compute 1/x
    LDA M_SIGN
    ORI 01H
    STA M_SIGN
    ; FARG = x, FAC = 1.0 -> need 1.0 / x
    CALL RT_FMOV_AF             ; FAC = x
    LXI H, FP_ONE
    CALL RT_FLDA                ; FARG = 1.0
    CALL RT_FDIV                ; FAC = 1/x
    JMP .CHK_MID
.NO_INV:
    CALL RT_FMOV_AF             ; FAC = x
.CHK_MID:
    ; Check x > tan(pi/8) = 0.41421356
    CALL RT_FMOV_FA
    LXI H, FP_TANPI8
    CALL RT_FLDF
    CALL RT_FCMP                ; FARG (x) vs FAC (tan(pi/8))
    CALL RT_FMOV_AF
    JC .EVAL_ATN
    JZ .EVAL_ATN
    ; Set bit 1 of M_SIGN, u = (x - 1) / (x + 1)
    LDA M_SIGN
    ORI 02H
    STA M_SIGN
    LXI H, M_Z
    CALL RT_FSTF
    LXI H, FP_ONE
    CALL RT_FLDF
    LXI H, M_Z
    CALL RT_FLDA
    CALL RT_FSUB                ; x - 1
    CALL RT_FPUSH
    LXI H, M_Z
    CALL RT_FLDA
    LXI H, FP_ONE
    CALL RT_FLDF
    CALL RT_FADD                ; x + 1
    CALL RT_FPOP_A
    CALL RT_FDIV                ; u = (x-1)/(x+1)
.EVAL_ATN:
    LXI H, POLY_ATN
    CALL FP_POLY_ODD
    ; If bit 1 set: result += pi/4
    LDA M_SIGN
    ANI 02H
    JZ .CHK_INV
    LXI H, FP_PI4
    CALL RT_FLDA
    CALL RT_FADD
.CHK_INV:
    ; If bit 0 set: result = pi/2 - result
    LDA M_SIGN
    ANI 01H
    JZ .CHK_SIGN
    LXI H, FP_PI2
    CALL RT_FLDA
    CALL RT_FSUB
.CHK_SIGN:
    LDA M_SIGN
    ORA A
    RP
    JMP RT_FNEG

; ----------------------------------------------------------------------------
; RT_FPOW: FAC = FARG ^ FAC
; Handles base == 0, exp == 0, negative base with integer exponent, general EXP(y*LOG(x)).
; ----------------------------------------------------------------------------
RT_FPOW:
    ; If exp == 0 -> return 1.0
    LDA FAC+3
    ORA A
    JNZ .EXP_NZ
    LXI H, FP_ONE
    CALL RT_FLDF
    ORA A
    RET
.EXP_NZ:
    ; If base == 0 -> return 0.0
    LDA FARG+3
    ORA A
    JNZ .BASE_NZ
    CALL RT_FZERO
    ORA A
    RET
.BASE_NZ:
    ; Save base (FARG) into FP_TMP2, push exp (FAC) onto stack
    LXI H, FARG
    LXI D, FP_TMP2
    CALL RT_FMOV4
    XRA A
    STA FP_NEG                  ; 0 = positive result
    LDA FP_TMP2+2
    ORA A
    JP .POS_BASE
    ; Negative base: check if exp is odd integer
    CALL RT_FPUSH               ; Save exp
    CALL RT_FTOI                ; HL = int(exp)
    MOV A, L
    ANI 01H
    STA FP_NEG                  ; 1 if odd integer exponent
    CALL RT_FPOP_F              ; Restore exp
.POS_BASE:
    CALL RT_FPUSH               ; Push exp
    LXI H, FP_TMP2
    CALL RT_FLDF                ; FAC = base
    CALL RT_FABS                ; FAC = |base|
    CALL RT_FLOG                ; FAC = ln(|base|)
    CALL RT_FPOP_A              ; FARG = exp
    CALL RT_FMUL                ; FAC = exp * ln(|base|)
    CALL RT_FEXP                ; FAC = exp(exp * ln(|base|))
    RC
    LDA FP_NEG
    ORA A
    RZ
    CALL RT_FNEG
    ORA A
    RET

; ----------------------------------------------------------------------------
; RT_FRND: RND(FAC) - MBASIC-80 compatible PRNG returning [0, 1) in FAC.
;   FAC > 0: generate next pseudorandom float in [0, 1)
;   FAC == 0: repeat last RND
;   FAC < 0: reseed from FAC bytes and generate
; ----------------------------------------------------------------------------
RT_FRND:
    LDA FAC+3
    ORA A
    JNZ .NOT_ZERO
    LXI H, RND_LAST
    JMP RT_FLDF
.NOT_ZERO:
    LDA FAC+2
    ORA A
    JP .NEXT
    ; Reseed from FAC low bytes
    LHLD FAC
    MOV A, H
    ORA L
    JNZ .SET_SEED
    LXI H, 1234H
.SET_SEED:
    SHLD RND_SEED
.NEXT:
    ; 16-bit xorshift / LCG: seed = seed * 25173 + 13849 (classic 8-bit LCG!)
    LHLD RND_SEED
    LXI D, 25173
    CALL RT_IMUL
    LXI D, 13849
    DAD D
    SHLD RND_SEED
    ; Take 15-bit positive integer (HL & 7FFFH) / 32768.0
    MOV A, H
    ANI 7FH
    MOV H, A
    CALL RT_ITOF
    LXI H, FP_INV32768
    CALL RT_FLDA
    CALL RT_FMUL
    LXI H, RND_LAST
    CALL RT_FSTF
    RET
