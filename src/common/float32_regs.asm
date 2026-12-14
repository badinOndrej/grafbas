; ============================================================================
; MBF32 Floating-Point Registers, Constants & Stack/Load/Store Helpers
; Kept resident in REG0 so compiled user code, vram_gfx.asm, strings.asm,
; and Bank-1 float32/math32 routines share FAC/FARG with zero bank overhead.
; ============================================================================

; --- Primary & Secondary Floating-Point Accumulators (packed 4 bytes) ---
FAC:            DS 4            ; Primary accumulator
FARG:           DS 4            ; Secondary argument

; --- Common Resident MBF32 Constants & PRNG Seed ---
FP_ZERO:        DB 00H, 00H, 00H, 00H       ; 0.0
FP_HALF:        DB 00H, 00H, 00H, 80H       ; 0.5
FP_ONE:         DB 00H, 00H, 00H, 81H       ; 1.0
RND_SEED:       DW 1234H                    ; 16-bit PRNG state

; ----------------------------------------------------------------------------
; Load / Store / Move / Sign / Push / Pop helpers (resident in REG0)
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
