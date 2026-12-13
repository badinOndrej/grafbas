; ============================================================================
; GRAFBAS Native 8080 Compiler - Expression & Statement Parser/Emitter
;
; Expression Compile Convention:
;   CG_EXPR compiles expression at (C_TXTPTR) -> returns type A (TY_INT/FLT/STR)
;   At runtime of compiled .COM:
;     TY_INT -> value left in HL
;     TY_FLT -> value left in FAC
;     TY_STR -> string descriptor pointer left in HL
; ============================================================================

C_TXTPTR:       DW 0

C_SKIP_SP:
    LHLD C_TXTPTR
.L:
    MOV A, M
    CPI ' '
    JNZ .D
    INX H
    JMP .L
.D:
    SHLD C_TXTPTR
    RET

C_EXPECT:
    ; Expect literal byte in B
    CALL C_SKIP_SP
    CMP B
    JNZ CERR_SYN
    INX H
    SHLD C_TXTPTR
    RET

C_EXPECT_LP:
    MVI B, '('
    JMP C_EXPECT

C_EXPECT_RP:
    MVI B, ')'
    JMP C_EXPECT

C_EXPECT_COMMA:
    MVI B, ','
    JMP C_EXPECT

; ----------------------------------------------------------------------------
; Coercion Emitters
; ----------------------------------------------------------------------------
CG_EXPR:
    JMP CG_IMP

; CG_INT: Compile expression and emit coercion to int16 in HL
CG_INT:
    CALL CG_EXPR
    CPI TY_INT
    RZ
    CPI TY_FLT
    JNZ CERR_TYPE
    LXI H, R_RT_FTOI
    JMP EMIT_CALL

; CG_FLT: Compile expression and emit coercion to MBF32 in FAC
CG_FLT:
    CALL CG_EXPR
    CPI TY_FLT
    RZ
    CPI TY_INT
    JNZ CERR_TYPE
    LXI H, R_RT_ITOF
    JMP EMIT_CALL

; CG_STR: Compile expression and require TY_STR (desc ptr in HL)
CG_STR:
    CALL CG_EXPR
    CPI TY_STR
    RNZ
    RET

CG_STR_REQ:
    CALL CG_EXPR
    CPI TY_STR
    JNZ CERR_TYPE
    RET

; Emit code to push current value (type A) onto CPU stack
CG_EMIT_PUSH:
    CPI TY_FLT
    JZ .PF
    MVI A, 0E5H                 ; PUSH H
    JMP EMIT_B
.PF:
    LXI H, R_RT_FPUSH
    JMP EMIT_CALL

; Emit code to convert current value (type A) to INT (HL)
CG_COERCE_INT:
    CPI TY_INT
    RZ
    CPI TY_FLT
    JNZ CERR_TYPE
    LXI H, R_RT_FTOI
    JMP EMIT_CALL

; Given left type pushed on stack (in C) and right value currently evaluated (in A):
; Emit code so FARG = left float, FAC = right float!
CG_PROMOTE_FLT_LR:
    MOV B, A                    ; B = right type
    MOV A, C                    ; A = left type
    CPI TY_FLT
    JZ .L_FLT
    ; Left was INT pushed on stack (2 bytes)!
    ; If right is INT (HL): convert right->FAC, push FAC, pop left->HL, ITOF, FMOV_FA, pop FAC
    ; If right is FLT (FAC): push FAC, pop? No! If we push FAC on top of left_int, stack order!
    ; Look how clean:
    ;   If right is INT: CALL RT_ITOF (FAC=right)
    ;   Now FAC = right! Pop left_int? Need to preserve FAC across ITOF!
    ;   Save FAC to FARG? No, RT_ITOF preserves FARG!
    ;   1. RT_FMOV_FA (FARG = right!)
    ;   2. POP H      (HL = left_int!)
    ;   3. CALL RT_ITOF (FAC = left_flt, FARG still = right_flt!)
    ;   WAIT: we want FARG = left, FAC = right!
    ;   So: CALL RT_FPUSH (push right? No, swap FARG <-> FAC? Or easier: push FAC AFTER POP H!)
    ;   LOOK AT THAT:
    ;     Right is in FAC -> save right into FP_TMP2? No, stack!
    ;     POP D  (DE = left_int!)
    ;     PUSH D (no, just keep DE? RT_FPUSH clobbers BC, not DE!!)
    ;   WAIT A SECOND!! CHECK RT_FPUSH:
    ;     RT_FPUSH uses POP B, LHLD, PUSH H, PUSH B -> IT PRESERVES DE!!
    ;   SO:
    ;     1. If B == TY_INT: CALL RT_ITOF   (FAC = right)
    ;     2. POP D                          (DE = left_int!)
    ;     3. CALL RT_FPUSH                  (stack = right_flt, DE STILL = left_int!)
    ;     4. XCHG                           (HL = left_int)
    ;     5. CALL RT_ITOF                   (FAC = left_flt)
    ;     6. CALL RT_FMOV_FA                (FARG = left_flt)
    ;     7. CALL RT_FPOP_F                 (FAC = right_flt!)
    ;   GENIUS!! 100% STACK-SAFE AND REENTRANT!!
    MOV A, B
    CPI TY_INT
    JNZ .L_INT_R_FLT
    LXI H, R_RT_ITOF
    CALL EMIT_CALL
.L_INT_R_FLT:
    MVI A, 0D1H                 ; POP D (left_int)
    CALL EMIT_B
    LXI H, R_RT_FPUSH
    CALL EMIT_CALL
    MVI A, 0EBH                 ; XCHG (HL = left_int)
    CALL EMIT_B
    LXI H, R_RT_ITOF
    CALL EMIT_CALL
    LXI H, R_RT_FMOV_FA
    CALL EMIT_CALL
    LXI H, R_RT_FPOP_F
    JMP EMIT_CALL
.L_FLT:
    ; Left was FLT pushed on stack (4 bytes). Right is in B.
    MOV A, B
    CPI TY_INT
    JNZ .L_FLT_POP
    LXI H, R_RT_ITOF            ; Convert right HL -> FAC
    CALL EMIT_CALL
.L_FLT_POP:
    LXI H, R_RT_FPOP_A          ; Pop left -> FARG
    JMP EMIT_CALL

; ----------------------------------------------------------------------------
; Level 0a: IMP (bitwise/logical 16-bit implication)
; ----------------------------------------------------------------------------
CG_IMP:
    CALL CG_EQV
.LOOP:
    MOV C, A
    CALL C_SKIP_SP
    CPI TOK_IMP
    JNZ .DONE
    INX H
    SHLD C_TXTPTR
    MOV A, C
    CALL CG_COERCE_INT
    MVI A, 0E5H                 ; PUSH H
    CALL EMIT_B
    CALL CG_EQV
    CALL CG_COERCE_INT
    MVI A, 0D1H                 ; POP D
    CALL EMIT_B
    LXI H, R_RT_IIMP
    CALL EMIT_CALL
    MVI A, TY_INT
    JMP .LOOP
.DONE:
    MOV A, C
    RET

; ----------------------------------------------------------------------------
; Level 0b: EQV (bitwise/logical 16-bit equivalence)
; ----------------------------------------------------------------------------
CG_EQV:
    CALL CG_OR
.LOOP:
    MOV C, A
    CALL C_SKIP_SP
    CPI TOK_EQV
    JNZ .DONE
    INX H
    SHLD C_TXTPTR
    MOV A, C
    CALL CG_COERCE_INT
    MVI A, 0E5H                 ; PUSH H
    CALL EMIT_B
    CALL CG_OR
    CALL CG_COERCE_INT
    MVI A, 0D1H                 ; POP D
    CALL EMIT_B
    LXI H, R_RT_IEQV
    CALL EMIT_CALL
    MVI A, TY_INT
    JMP .LOOP
.DONE:
    MOV A, C
    RET

; ----------------------------------------------------------------------------
; Level 1: OR, XOR
; ----------------------------------------------------------------------------
CG_OR:
    CALL CG_AND
.LOOP:
    MOV C, A                    ; Save current type
    CALL C_SKIP_SP
    CPI TOK_OR
    JZ .DO_OR
    CPI TOK_XOR
    JNZ .DONE
    INX H
    SHLD C_TXTPTR
    MOV A, C
    CALL CG_COERCE_INT
    MVI A, 0E5H                 ; PUSH H
    CALL EMIT_B
    CALL CG_AND
    CALL CG_COERCE_INT
    MVI A, 0D1H                 ; POP D
    CALL EMIT_B
    LXI H, R_RT_IXOR
    CALL EMIT_CALL
    MVI A, TY_INT
    JMP .LOOP
.DO_OR:
    INX H
    SHLD C_TXTPTR
    MOV A, C
    CALL CG_COERCE_INT
    MVI A, 0E5H                 ; PUSH H
    CALL EMIT_B
    CALL CG_AND
    CALL CG_COERCE_INT
    MVI A, 0D1H                 ; POP D
    CALL EMIT_B
    LXI H, R_RT_IOR
    CALL EMIT_CALL
    MVI A, TY_INT
    JMP .LOOP
.DONE:
    MOV A, C
    RET

; ----------------------------------------------------------------------------
; Level 2: AND
; ----------------------------------------------------------------------------
CG_AND:
    CALL CG_NOT
.LOOP:
    MOV C, A
    CALL C_SKIP_SP
    CPI TOK_AND
    JNZ .DONE
    INX H
    SHLD C_TXTPTR
    MOV A, C
    CALL CG_COERCE_INT
    MVI A, 0E5H                 ; PUSH H
    CALL EMIT_B
    CALL CG_NOT
    CALL CG_COERCE_INT
    MVI A, 0D1H                 ; POP D
    CALL EMIT_B
    LXI H, R_RT_IAND
    CALL EMIT_CALL
    MVI A, TY_INT
    JMP .LOOP
.DONE:
    MOV A, C
    RET

; ----------------------------------------------------------------------------
; Level 3: NOT
; ----------------------------------------------------------------------------
CG_NOT:
    CALL C_SKIP_SP
    CPI TOK_NOT
    JNZ CG_REL
    INX H
    SHLD C_TXTPTR
    CALL CG_NOT
    CALL CG_COERCE_INT
    LXI H, R_RT_INOT
    CALL EMIT_CALL
    MVI A, TY_INT
    RET

; ----------------------------------------------------------------------------
; Level 4: Relational (=, <>, <, >, <=, >=)
; ----------------------------------------------------------------------------
CG_REL:
    CALL CG_ADD
.LOOP:
    MOV C, A                    ; Save left type
    CALL C_SKIP_SP
    MVI B, 0
    CPI '<'
    JZ .LT
    CPI '='
    JZ .EQ
    CPI '>'
    JZ .GT
    MOV A, C
    RET
.LT:
    MVI B, 1
    INX H
    MOV A, M
    CPI '='
    JNZ .LG
    MVI B, 3
    INX H
    JMP .OP
.LG:
    CPI '>'
    JNZ .OP
    MVI B, 5
    INX H
    JMP .OP
.EQ:
    MVI B, 2
    INX H
    JMP .OP
.GT:
    MVI B, 4
    INX H
    MOV A, M
    CPI '='
    JNZ .OP
    MVI B, 6
    INX H
.OP:
    SHLD C_TXTPTR
    PUSH B                      ; Save mask (B) and left type (C)
    MOV A, C
    CALL CG_EMIT_PUSH
    CALL CG_ADD                 ; A = right type
    POP B                       ; B = mask, C = left type
    MOV D, A                    ; D = right type
    MOV A, C
    CPI TY_STR
    JZ .S_CMP
    MOV A, D
    CPI TY_STR
    JZ CERR_TYPE
    ORA C
    JNZ .F_CMP
    ; Both INT: POP D; MVI A, mask; CALL RT_ICOND
    MVI A, 0D1H                 ; POP D
    CALL EMIT_B
    MVI A, 3EH                  ; MVI A, mask
    CALL EMIT_B
    MOV A, B
    CALL EMIT_B
    LXI H, R_RT_ICOND
    CALL EMIT_CALL
    MVI A, TY_INT
    JMP .LOOP
.F_CMP:
    PUSH B
    MOV A, D
    CALL CG_PROMOTE_FLT_LR
    POP B
    MVI A, 3EH                  ; MVI A, mask
    CALL EMIT_B
    MOV A, B
    CALL EMIT_B
    LXI H, R_RT_FCOND
    CALL EMIT_CALL
    MVI A, TY_INT
    JMP .LOOP
.S_CMP:
    MOV A, D
    CPI TY_STR
    JNZ CERR_TYPE
    MVI A, 0D1H                 ; POP D
    CALL EMIT_B
    MVI A, 3EH                  ; MVI A, mask
    CALL EMIT_B
    MOV A, B
    CALL EMIT_B
    LXI H, R_RT_SCOND
    CALL EMIT_CALL
    MVI A, TY_INT
    JMP .LOOP

; ----------------------------------------------------------------------------
; Level 5: +, - (and string +)
; ----------------------------------------------------------------------------
CG_ADD:
    CALL CG_MOD
.LOOP:
    MOV C, A
    CALL C_SKIP_SP
    CPI '+'
    JZ .DO_ADD
    CPI '-'
    JNZ .DONE
    ; Subtraction
    INX H
    SHLD C_TXTPTR
    MOV A, C
    CPI TY_STR
    JZ CERR_TYPE
    PUSH B
    CALL CG_EMIT_PUSH
    CALL CG_MOD
    POP B
    CPI TY_STR
    JZ CERR_TYPE
    MOV D, A
    ORA C
    JNZ .FSUB
    ; Both INT: POP D; CALL RT_ISUB
    MVI A, 0D1H
    CALL EMIT_B
    LXI H, R_RT_ISUB
    CALL EMIT_CALL
    MVI A, TY_INT
    JMP .LOOP
.FSUB:
    MOV A, D
    CALL CG_PROMOTE_FLT_LR
    LXI H, R_RT_FSUB
    CALL EMIT_CALL
    MVI A, TY_FLT
    JMP .LOOP
.DO_ADD:
    INX H
    SHLD C_TXTPTR
    PUSH B
    MOV A, C
    CALL CG_EMIT_PUSH
    CALL CG_MOD
    POP B
    MOV D, A
    MOV A, C
    CPI TY_STR
    JZ .SCAT
    MOV A, D
    CPI TY_STR
    JZ CERR_TYPE
    ORA C
    JNZ .FADD
    ; Both INT: POP D; DAD D (2 bytes! Blazing fast!)
    MVI A, 0D1H                 ; POP D
    CALL EMIT_B
    MVI A, 19H                  ; DAD D
    CALL EMIT_B
    MVI A, TY_INT
    JMP .LOOP
.FADD:
    MOV A, D
    CALL CG_PROMOTE_FLT_LR
    LXI H, R_RT_FADD
    CALL EMIT_CALL
    MVI A, TY_FLT
    JMP .LOOP
.SCAT:
    MOV A, D
    CPI TY_STR
    JNZ CERR_TYPE
    MVI A, 0D1H                 ; POP D
    CALL EMIT_B
    LXI H, R_RT_SCAT
    CALL EMIT_CALL
    MVI A, TY_STR
    JMP .LOOP
.DONE:
    MOV A, C
    RET

; ----------------------------------------------------------------------------
; Level 6: MOD
; ----------------------------------------------------------------------------
CG_MOD:
    CALL CG_IDIV
.LOOP:
    MOV C, A
    CALL C_SKIP_SP
    CPI TOK_MOD
    JNZ .DONE
    INX H
    SHLD C_TXTPTR
    MOV A, C
    CALL CG_COERCE_INT
    MVI A, 0E5H
    CALL EMIT_B
    CALL CG_IDIV
    CALL CG_COERCE_INT
    MVI A, 0D1H
    CALL EMIT_B
    LXI H, R_RT_IMOD
    CALL EMIT_CALL
    MVI A, TY_INT
    JMP .LOOP
.DONE:
    MOV A, C
    RET

; ----------------------------------------------------------------------------
; Level 7: \ (integer division)
; ----------------------------------------------------------------------------
CG_IDIV:
    CALL CG_MUL
.LOOP:
    MOV C, A
    CALL C_SKIP_SP
    CPI 5CH                     ; '\'
    JNZ .DONE
    INX H
    SHLD C_TXTPTR
    MOV A, C
    CALL CG_COERCE_INT
    MVI A, 0E5H
    CALL EMIT_B
    CALL CG_MUL
    CALL CG_COERCE_INT
    MVI A, 0D1H
    CALL EMIT_B
    LXI H, R_RT_IDIV
    CALL EMIT_CALL
    MVI A, TY_INT
    JMP .LOOP
.DONE:
    MOV A, C
    RET

; ----------------------------------------------------------------------------
; Level 8: *, /
; ----------------------------------------------------------------------------
CG_MUL:
    CALL CG_UNARY
.LOOP:
    MOV C, A
    CALL C_SKIP_SP
    CPI '*'
    JZ .DO_MUL
    CPI '/'
    JNZ .DONE
    ; Float division (always promotes to MBF32!)
    INX H
    SHLD C_TXTPTR
    MOV A, C
    CPI TY_STR
    JZ CERR_TYPE
    ; Convert left to float right now before pushing!
    CPI TY_INT
    JNZ .L_ALR_F
    LXI H, R_RT_ITOF
    CALL EMIT_CALL
.L_ALR_F:
    LXI H, R_RT_FPUSH
    CALL EMIT_CALL
    CALL CG_UNARY
    CPI TY_STR
    JZ CERR_TYPE
    CPI TY_INT
    JNZ .R_ALR_F
    LXI H, R_RT_ITOF
    CALL EMIT_CALL
.R_ALR_F:
    LXI H, R_RT_FPOP_A
    CALL EMIT_CALL
    LXI H, R_RT_FDIV
    CALL EMIT_CALL
    MVI A, TY_FLT
    JMP .LOOP
.DO_MUL:
    INX H
    SHLD C_TXTPTR
    MOV A, C
    CPI TY_STR
    JZ CERR_TYPE
    PUSH B
    CALL CG_EMIT_PUSH
    CALL CG_UNARY
    POP B
    CPI TY_STR
    JZ CERR_TYPE
    MOV D, A
    ORA C
    JNZ .FMUL
    ; Both INT: POP D; CALL RT_IMUL
    MVI A, 0D1H
    CALL EMIT_B
    LXI H, R_RT_IMUL
    CALL EMIT_CALL
    MVI A, TY_INT
    JMP .LOOP
.FMUL:
    MOV A, D
    CALL CG_PROMOTE_FLT_LR
    LXI H, R_RT_FMUL
    CALL EMIT_CALL
    MVI A, TY_FLT
    JMP .LOOP
.DONE:
    MOV A, C
    RET

; ----------------------------------------------------------------------------
; Level 9: Unary +, -
; ----------------------------------------------------------------------------
CG_UNARY:
    CALL C_SKIP_SP
    CPI '+'
    JNZ .CHK_NEG
    INX H
    SHLD C_TXTPTR
    JMP CG_UNARY
.CHK_NEG:
    CPI '-'
    JNZ CG_POW
    INX H
    SHLD C_TXTPTR
    CALL CG_UNARY
    CPI TY_INT
    JZ .NI
    CPI TY_FLT
    JNZ CERR_TYPE
    LXI H, R_RT_FNEG
    CALL EMIT_CALL
    MVI A, TY_FLT
    RET
.NI:
    LXI H, R_RT_INEG
    CALL EMIT_CALL
    MVI A, TY_INT
    RET

; ----------------------------------------------------------------------------
; Level 10: ^ (exponentiation)
; ----------------------------------------------------------------------------
CG_POW:
    CALL CG_ATOM
    MOV C, A
    CALL C_SKIP_SP
    CPI '^'
    JZ .DO_POW
    MOV A, C
    RET
.DO_POW:
    INX H
    SHLD C_TXTPTR
    MOV A, C
    CPI TY_STR
    JZ CERR_TYPE
    CPI TY_INT
    JNZ .BF
    LXI H, R_RT_ITOF
    CALL EMIT_CALL
.BF:
    LXI H, R_RT_FPUSH
    CALL EMIT_CALL
    CALL CG_UNARY
    CPI TY_STR
    JZ CERR_TYPE
    CPI TY_INT
    JNZ .EF
    LXI H, R_RT_ITOF
    CALL EMIT_CALL
.EF:
    LXI H, R_RT_FPOP_A
    CALL EMIT_CALL
    LXI H, R_RT_FPOW
    CALL EMIT_CALL
    MVI A, TY_FLT
    RET

; ----------------------------------------------------------------------------
; Level 11: Atoms (literals, parens, variables, arrays, built-in functions)
; ----------------------------------------------------------------------------
CG_ATOM:
    CALL C_SKIP_SP
    CPI '('
    JNZ .CHK_STR
    INX H
    SHLD C_TXTPTR
    CALL CG_EXPR
    PUSH PSW
    CALL C_EXPECT_RP
    POP PSW
    RET
.CHK_STR:
    CPI '"'
    JNZ .CHK_HEX
    ; Inline string literal: CALL R_RT_SLIT_IMM / DB len, chars...
    INX H
    PUSH H                      ; Start of chars
    MVI B, 0
.SL:
    MOV A, M
    ORA A
    JZ .SE
    CPI '"'
    JZ .SQ
    INX H
    INR B
    JMP .SL
.SQ:
    INX H
.SE:
    SHLD C_TXTPTR
    PUSH B                      ; Save len in B
    LXI H, R_RT_SLIT_IMM
    CALL EMIT_CALL
    POP B                       ; B = len
    MOV A, B
    CALL EMIT_B
    POP H                       ; Start of chars
.EM:
    MOV A, B
    ORA A
    JZ .SDONE
    MOV A, M
    CALL EMIT_B
    INX H
    DCR B
    JMP .EM
.SDONE:
    MVI A, TY_STR
    RET
.CHK_HEX:
    CPI '&'
    JNZ .CHK_NUM
    INX H
    MOV A, M
    CALL RT_TOUPPER
    CPI 'H'
    JZ .PARSE_HEX
    CPI 'O'
    JNZ .PARSE_OCT
    INX H
.PARSE_OCT:
    CALL RT_ATOI_OCT
    JMP .HD
.PARSE_HEX:
    INX H
    LXI D, 0
.HL:
    MOV A, M
    CALL RT_TOUPPER
    CPI '0'
    JC .HD
    CPI '9' + 1
    JC .HDIG
    CPI 'A'
    JC .HD
    CPI 'F' + 1
    JNC .HD
    SUI 'A' - 10
    JMP .HADD
.HDIG:
    SUI '0'
.HADD:
    XCHG
    DAD H
    DAD H
    DAD H
    DAD H
    ADD L
    MOV L, A
    XCHG
    INX H
    JMP .HL
.HD:
    SHLD C_TXTPTR
    XCHG
    CALL EMIT_LXI_H
    MVI A, TY_INT
    RET
.CHK_NUM:
    CPI '.'
    JZ .PARSE_F
    CALL IS_DIGIT
    JNC .CHK_FN
    ; Check if int16 (<= 32767 and no '.' / 'E' / '!') or float!
    PUSH H
    LXI D, 0
    MVI B, 0
.SI:
    MOV A, M
    CPI '.'
    JZ .IS_F
    CALL RT_TOUPPER
    CPI 'E'
    JZ .IS_F
    CPI '!'
    JZ .IS_F
    CALL IS_DIGIT
    JNC .END_I
    SUI '0'
    MOV C, A
    MOV A, D
    CPI 0CH
    JC .M10
    JNZ .IOVF
    MOV A, E
    CPI 0CCH
    JC .M10
    JNZ .IOVF
    MOV A, C
    CPI 8
    JNC .IOVF
.M10:
    PUSH H
    MOV H, D
    MOV L, E
    DAD H
    DAD H
    DAD D
    DAD H
    MOV E, C
    MVI D, 0
    DAD D
    XCHG
    POP H
    INX H
    JMP .SI
.IOVF:
    MVI B, 1
    INX H
    JMP .SI
.END_I:
    CPI '%'
    JNZ .CKO
    INX H
    JMP .EMIT_I
.CKO:
    MOV A, B
    ORA A
    JNZ .IS_F
.EMIT_I:
    POP B                       ; Discard saved start
    SHLD C_TXTPTR
    XCHG                        ; HL = int16 literal
    CALL EMIT_LXI_H
    MVI A, TY_INT
    RET
.IS_F:
    POP H
.PARSE_F:
    ; Use compiler's own RT_ATOF to parse MBF32 into FAC, then emit inline!
    CALL RT_ATOF
    MOV A, M
    CPI '!'
    JNZ .PF2
    INX H
.PF2:
    SHLD C_TXTPTR
    LXI H, R_RT_FLDF_IMM
    CALL EMIT_CALL
    LDA FAC
    CALL EMIT_B
    LDA FAC+1
    CALL EMIT_B
    LDA FAC+2
    CALL EMIT_B
    LDA FAC+3
    CALL EMIT_B
    MVI A, TY_FLT
    RET

.CHK_FN:
    CPI TOK_EXT_PREFIX
    JZ CG_EXT_FN
    CPI TOK_FIRST_FN
    JC .CHK_VAR
    CPI TOK_LAST_FN + 1
    JC CG_BUILTIN_FN

.CHK_VAR:
    ; Variable or 1D/2D array read!
    CALL C_PARSE_IDENT
    JNC CERR_SYN
    CALL C_SKIP_SP
    CPI '('
    JZ .READ_ARR
    ; Scalar read
    XRA A                       ; is_array = 0
    CALL C_FIND_OR_ADD_SYM      ; HL = var_off, A = type
    CPI TY_INT
    JZ .LD_SI
    CPI TY_FLT
    JZ .LD_SF
    ; Scalar STR: LXI H, var_addr (desc pointer!)
    MVI A, 21H
    CALL EMIT_VAR_OP
    MVI A, TY_STR
    RET
.LD_SI:
    MVI A, 2AH                  ; LHLD var_addr
    CALL EMIT_VAR_OP
    MVI A, TY_INT
    RET
.LD_SF:
    MVI A, 21H                  ; LXI H, var_addr
    CALL EMIT_VAR_OP
    LXI H, R_RT_FLDF
    CALL EMIT_CALL
    MVI A, TY_FLT
    RET
.READ_ARR:
    CALL CG_ARRAY_ADDR          ; Emits code leaving elem addr in HL, returns A = type
    CPI TY_INT
    JZ .LD_AI
    CPI TY_FLT
    JZ .LD_AF
    ; TY_STR: HL already points to 4-byte descriptor!
    MVI A, TY_STR
    RET
.LD_AI:
    ; MOV E,M / INX H / MOV D,M / XCHG -> HL = int16
    MVI A, 5EH
    CALL EMIT_B
    MVI A, 23H
    CALL EMIT_B
    MVI A, 56H
    CALL EMIT_B
    MVI A, 0EBH
    CALL EMIT_B
    MVI A, TY_INT
    RET
.LD_AF:
    LXI H, R_RT_FLDF
    CALL EMIT_CALL
    MVI A, TY_FLT
    RET

; ----------------------------------------------------------------------------
; CG_ARRAY_ADDR: Given C_ID_* already parsed and C_TXTPTR at '(',
; compile (idx1 [, idx2]) and emit call to RT_ARR_ELEM1 or RT_ARR_ELEM2.
; Leaves element address in HL at runtime; returns A = array element type!
; ----------------------------------------------------------------------------
CG_ARRAY_ADDR:
    ; Look up / create array symbol NOW before subscript exprs clobber C_ID_*!
    MVI A, 80H                  ; is_array = 1
    CALL C_FIND_OR_ADD_SYM      ; HL = hdr_off, A = elem_type
    PUSH H                      ; Save hdr_off
    PUSH PSW                    ; Save elem_type
    ; Emit MVI A, elem_size / STA hdr+4 (2 bytes for INT, 4 for FLT/STR) for auto-dim safety!
    MVI B, 4
    CPI TY_INT
    JNZ .ES_OK
    MVI B, 2
.ES_OK:
    MVI A, 3EH                  ; MVI A, elem_size
    CALL EMIT_B
    MOV A, B
    CALL EMIT_B
    LXI D, 4
    DAD D                       ; HL = hdr_off + 4
    MVI A, 32H                  ; STA hdr+4
    CALL EMIT_VAR_OP
    ; Parse '(' idx1 [, idx2] ')'
    CALL C_EXPECT_LP
    CALL CG_INT                 ; idx1 in HL
    CALL C_SKIP_SP
    CPI ','
    JZ .DIM2
    CALL C_EXPECT_RP
    POP PSW                     ; A = elem_type
    POP D                       ; DE = hdr_off
    PUSH PSW
    XCHG                        ; HL = hdr_off
    MVI A, 11H                  ; LXI D, hdr_addr
    CALL EMIT_VAR_OP
    LXI H, R_RT_ARR_ELEM1
    CALL EMIT_CALL
    POP PSW
    RET
.DIM2:
    INX H
    SHLD C_TXTPTR
    MVI A, 0E5H                 ; PUSH H (idx1)
    CALL EMIT_B
    CALL CG_INT                 ; idx2 in HL
    CALL C_EXPECT_RP
    MVI A, 0D1H                 ; POP D (idx1)
    CALL EMIT_B
    POP PSW                     ; A = elem_type
    POP B                       ; BC = hdr_off
    PUSH PSW
    MOV H, B
    MOV L, C
    MVI A, 01H                  ; LXI B, hdr_addr
    CALL EMIT_VAR_OP
    LXI H, R_RT_ARR_ELEM2
    CALL EMIT_CALL
    POP PSW
    RET

; ----------------------------------------------------------------------------
; CG_BUILTIN_FN: Compile built-in function call (token in A)
; ----------------------------------------------------------------------------
CG_BUILTIN_FN:
    INX H
    SHLD C_TXTPTR
    SUI TOK_FIRST_FN
    ADD A
    MOV E, A
    MVI D, 0
    LXI H, CFN_DISPATCH
    DAD D
    MOV E, M
    INX H
    MOV D, M
    XCHG
    PCHL

CFN_DISPATCH:
    DW CFN_ABS, CFN_SGN, CFN_INT, CFN_FIX, CFN_CINT, CFN_CSNG
    DW CFN_SQR, CFN_SIN, CFN_COS, CFN_TAN, CFN_ATN, CFN_LOG, CFN_EXP, CFN_RND
    DW CFN_LEN, CFN_ASC, CFN_CHR, CFN_LEFT, CFN_RIGHT, CFN_MID
    DW CFN_STR, CFN_VAL, CFN_HEX, CFN_SPACE, CFN_STRING, CFN_INSTR
    DW CFN_PEEK, CFN_INP, CFN_FRE, CFN_POS, CFN_POINT, CFN_INKEY, CFN_USR
    DW CFN_OCT, CFN_LPOS, CFN_INPUT_S, CFN_MKI, CFN_MKS, CFN_CVI, CFN_CVS
    DW CFN_VARPTR, CFN_ERR, CFN_ERL

CFN_ARG1_FLT:
    CALL C_EXPECT_LP
    CALL CG_FLT
    JMP C_EXPECT_RP

CFN_ARG1_INT:
    CALL C_EXPECT_LP
    CALL CG_INT
    JMP C_EXPECT_RP

CFN_ARG1_STR:
    CALL C_EXPECT_LP
    CALL CG_STR_REQ
    JMP C_EXPECT_RP

CFN_ABS:
    CALL C_EXPECT_LP
    CALL CG_EXPR
    PUSH PSW
    CALL C_EXPECT_RP
    POP PSW
    CPI TY_INT
    JZ .I
    CPI TY_FLT
    JNZ CERR_TYPE
    LXI H, R_RT_FABS
    CALL EMIT_CALL
    MVI A, TY_FLT
    RET
.I:
    LXI H, R_RT_IABS
    CALL EMIT_CALL
    MVI A, TY_INT
    RET

CFN_SGN:
    CALL C_EXPECT_LP
    CALL CG_EXPR
    PUSH PSW
    CALL C_EXPECT_RP
    POP PSW
    CPI TY_INT
    JZ .I
    CPI TY_FLT
    JNZ CERR_TYPE
    LXI H, R_RT_FSGN
    CALL EMIT_CALL
    MVI A, TY_INT
    RET
.I:
    LXI H, R_RT_ISGN
    CALL EMIT_CALL
    MVI A, TY_INT
    RET

CFN_INT:
    CALL CFN_ARG1_FLT
    LXI H, R_RT_FFLOOR
    CALL EMIT_CALL
    MVI A, TY_FLT
    RET

CFN_FIX:
    CALL CFN_ARG1_FLT
    LXI H, R_RT_FFIX
    CALL EMIT_CALL
    MVI A, TY_FLT
    RET

CFN_CINT:
    CALL CFN_ARG1_INT
    MVI A, TY_INT
    RET

CFN_CSNG:
    CALL CFN_ARG1_FLT
    MVI A, TY_FLT
    RET

CFN_SQR:
    CALL CFN_ARG1_FLT
    LXI H, R_RT_FSQR
    CALL EMIT_CALL
    MVI A, TY_FLT
    RET

CFN_SIN:
    CALL CFN_ARG1_FLT
    LXI H, R_RT_FSIN
    CALL EMIT_CALL
    MVI A, TY_FLT
    RET

CFN_COS:
    CALL CFN_ARG1_FLT
    LXI H, R_RT_FCOS
    CALL EMIT_CALL
    MVI A, TY_FLT
    RET

CFN_TAN:
    CALL CFN_ARG1_FLT
    LXI H, R_RT_FTAN
    CALL EMIT_CALL
    MVI A, TY_FLT
    RET

CFN_ATN:
    CALL CFN_ARG1_FLT
    LXI H, R_RT_FATN
    CALL EMIT_CALL
    MVI A, TY_FLT
    RET

CFN_LOG:
    CALL CFN_ARG1_FLT
    LXI H, R_RT_FLOG
    CALL EMIT_CALL
    MVI A, TY_FLT
    RET

CFN_EXP:
    CALL CFN_ARG1_FLT
    LXI H, R_RT_FEXP
    CALL EMIT_CALL
    MVI A, TY_FLT
    RET

CFN_RND:
    CALL C_SKIP_SP
    CPI '('
    JNZ .DEF
    CALL CFN_ARG1_FLT
    JMP .DO
.DEF:
    LXI H, R_FP_ONE
    CALL EMIT_LXI_H
    LXI H, R_RT_FLDF
    CALL EMIT_CALL
.DO:
    LXI H, R_RT_FRND
    CALL EMIT_CALL
    MVI A, TY_FLT
    RET

CFN_LEN:
    CALL CFN_ARG1_STR
    LXI H, R_RT_STR_LEN
    CALL EMIT_CALL
    MVI A, TY_INT
    RET

CFN_ASC:
    CALL CFN_ARG1_STR
    LXI H, R_RT_STR_ASC
    CALL EMIT_CALL
    MVI A, TY_INT
    RET

CFN_CHR:
    CALL CFN_ARG1_INT
    MVI A, 7DH                  ; MOV A, L
    CALL EMIT_B
    LXI H, R_RT_SCHR
    CALL EMIT_CALL
    MVI A, TY_STR
    RET

CFN_LEFT:
    CALL C_EXPECT_LP
    CALL CG_STR_REQ
    MVI A, 0E5H                 ; PUSH H (desc)
    CALL EMIT_B
    CALL C_EXPECT_COMMA
    CALL CG_INT
    CALL C_EXPECT_RP
    MVI A, 7DH                  ; MOV A, L (count)
    CALL EMIT_B
    MVI A, 0E1H                 ; POP H (desc)
    CALL EMIT_B
    LXI H, R_RT_SLEFT
    CALL EMIT_CALL
    MVI A, TY_STR
    RET

CFN_RIGHT:
    CALL C_EXPECT_LP
    CALL CG_STR_REQ
    MVI A, 0E5H
    CALL EMIT_B
    CALL C_EXPECT_COMMA
    CALL CG_INT
    CALL C_EXPECT_RP
    MVI A, 7DH
    CALL EMIT_B
    MVI A, 0E1H
    CALL EMIT_B
    LXI H, R_RT_SRIGHT
    CALL EMIT_CALL
    MVI A, TY_STR
    RET

CFN_MID:
    CALL C_EXPECT_LP
    CALL CG_STR_REQ
    MVI A, 0E5H                 ; PUSH desc
    CALL EMIT_B
    CALL C_EXPECT_COMMA
    CALL CG_INT
    MVI A, 0E5H                 ; PUSH start
    CALL EMIT_B
    CALL C_SKIP_SP
    CPI ','
    JNZ .DEF_C
    INX H
    SHLD C_TXTPTR
    CALL CG_INT
    MVI A, 4DH                  ; MOV C, L
    CALL EMIT_B
    JMP .END_M
.DEF_C:
    MVI A, 0EH                  ; MVI C, 255
    CALL EMIT_B
    MVI A, 255
    CALL EMIT_B
.END_M:
    CALL C_EXPECT_RP
    MVI A, 0D1H                 ; POP D (start in E)
    CALL EMIT_B
    MVI A, 43H                  ; MOV B, E
    CALL EMIT_B
    MVI A, 0E1H                 ; POP H (desc)
    CALL EMIT_B
    LXI H, R_RT_SMID
    CALL EMIT_CALL
    MVI A, TY_STR
    RET

CFN_STR:
    CALL C_EXPECT_LP
    CALL CG_EXPR
    PUSH PSW
    CALL C_EXPECT_RP
    POP PSW
    CPI TY_INT
    JZ .I
    CPI TY_FLT
    JNZ CERR_TYPE
    LXI H, R_RT_STR_FLT
    CALL EMIT_CALL
    MVI A, TY_STR
    RET
.I:
    LXI H, R_RT_STR_INT
    CALL EMIT_CALL
    MVI A, TY_STR
    RET

CFN_VAL:
    CALL CFN_ARG1_STR
    LXI H, R_RT_STR_VAL
    CALL EMIT_CALL
    MVI A, TY_FLT
    RET

CFN_HEX:
    CALL CFN_ARG1_INT
    LXI H, R_RT_STR_HEX
    CALL EMIT_CALL
    MVI A, TY_STR
    RET

CFN_SPACE:
    CALL CFN_ARG1_INT
    MVI A, 45H                  ; MOV B, L
    CALL EMIT_B
    MVI A, 0EH                  ; MVI C, ' '
    CALL EMIT_B
    MVI A, ' '
    CALL EMIT_B
    LXI H, R_RT_SSTRING
    CALL EMIT_CALL
    MVI A, TY_STR
    RET

CFN_STRING:
    CALL C_EXPECT_LP
    CALL CG_INT
    MVI A, 0E5H                 ; PUSH count
    CALL EMIT_B
    CALL C_EXPECT_COMMA
    CALL CG_EXPR
    CPI TY_STR
    JNZ .NUM_C
    LXI H, R_RT_STR_ASC
    CALL EMIT_CALL
    JMP .GOT_C
.NUM_C:
    CALL CG_COERCE_INT
.GOT_C:
    CALL C_EXPECT_RP
    MVI A, 4DH                  ; MOV C, L (char)
    CALL EMIT_B
    MVI A, 0D1H                 ; POP D (count in E)
    CALL EMIT_B
    MVI A, 43H                  ; MOV B, E
    CALL EMIT_B
    LXI H, R_RT_SSTRING
    CALL EMIT_CALL
    MVI A, TY_STR
    RET

CFN_INSTR:
    CALL C_EXPECT_LP
    CALL CG_EXPR
    CPI TY_STR
    JZ .NO_ST
    CALL CG_COERCE_INT
    MVI A, 0E5H                 ; PUSH start
    CALL EMIT_B
    CALL C_EXPECT_COMMA
    CALL CG_STR_REQ
    MVI A, 0E5H                 ; PUSH haystack
    CALL EMIT_B
    JMP .A2
.NO_ST:
    ; Push default start=1 below haystack? Easier: XCHG, LXI H,1, PUSH H, PUSH D!
    MVI A, 0EBH                 ; XCHG (DE = haystack)
    CALL EMIT_B
    LXI H, 1
    CALL EMIT_LXI_H
    MVI A, 0E5H                 ; PUSH 1
    CALL EMIT_B
    MVI A, 0D5H                 ; PUSH haystack
    CALL EMIT_B
.A2:
    CALL C_EXPECT_COMMA
    CALL CG_STR_REQ             ; HL = needle
    CALL C_EXPECT_RP
    MVI A, 0D1H                 ; POP D (haystack)
    CALL EMIT_B
    MVI A, 0C1H                 ; POP B (start in C -> MOV B, C)
    CALL EMIT_B
    MVI A, 41H                  ; MOV B, C
    CALL EMIT_B
    LXI H, R_RT_SINSTR
    CALL EMIT_CALL
    MVI A, TY_INT
    RET

CFN_PEEK:
    CALL CFN_ARG1_INT
    LXI H, R_RT_PEEK_BYTE
    CALL EMIT_CALL
    MVI A, TY_INT
    RET

CFN_INP:
    CALL CFN_ARG1_INT
    LXI H, R_RT_INP_PORT
    CALL EMIT_CALL
    MVI A, TY_INT
    RET

CFN_FRE:
    CALL C_EXPECT_LP
    CALL CG_EXPR                ; A = arg type
    PUSH PSW
    CALL C_EXPECT_RP
    POP PSW
    CPI TY_STR
    JZ .FRE_S
    LXI H, R_RT_FRE_MEM
    CALL EMIT_CALL
    MVI A, TY_INT
    RET
.FRE_S:
    LXI H, R_RT_FRE_STR
    CALL EMIT_CALL
    MVI A, TY_INT
    RET

CFN_POS:
    CALL C_EXPECT_LP
    CALL CG_EXPR
    CALL C_EXPECT_RP
    LXI H, R_RT_POS_COL
    CALL EMIT_CALL
    MVI A, TY_INT
    RET

CFN_POINT:
    CALL C_EXPECT_LP
    CALL CG_FLT
    LXI H, R_RT_GMAP_X
    CALL EMIT_CALL
    MVI A, 0E5H                 ; PUSH X
    CALL EMIT_B
    CALL C_EXPECT_COMMA
    CALL CG_FLT
    LXI H, R_RT_GMAP_Y
    CALL EMIT_CALL              ; HL = Y
    CALL C_EXPECT_RP
    MVI A, 0D1H                 ; POP D (X)
    CALL EMIT_B
    LXI H, R_RT_GPOINT
    CALL EMIT_CALL
    MVI A, TY_INT
    RET

CFN_INKEY:
    LXI H, R_RT_INKEY_STR
    CALL EMIT_CALL
    MVI A, TY_STR
    RET

CFN_USR:
    ; Optional digit 0..9 (default 0)
    LHLD C_TXTPTR
    MOV A, M
    MVI B, 0
    CALL IS_DIGIT
    JNC .CU_ND
    SUI '0'
    MOV B, A
    INX H
    SHLD C_TXTPTR
.CU_ND:
    PUSH B                      ; Save digit in B
    CALL C_EXPECT_LP
    CALL CG_EXPR                ; A = arg type
    PUSH PSW
    CALL C_EXPECT_RP
    POP PSW                     ; A = type
    POP B                       ; B = digit
    PUSH PSW
    MVI A, 3EH                  ; MVI A, digit
    CALL EMIT_B
    MOV A, B
    CALL EMIT_B
    POP PSW
    CPI TY_INT
    JZ .CU_I
    CPI TY_STR
    JZ .CU_S
    LXI H, R_RT_USR_CALL_FLT
    CALL EMIT_CALL
    MVI A, TY_FLT
    RET
.CU_I:
    LXI H, R_RT_USR_CALL_INT
    CALL EMIT_CALL
    MVI A, TY_INT
    RET
.CU_S:
    LXI H, R_RT_USR_CALL_STR
    CALL EMIT_CALL
    MVI A, TY_STR
    RET

; Helper: Emit code to compute lvalue address (scalar or array element) in HL; returns A = type
CG_LVALUE_ADDR:
    CALL C_PARSE_IDENT
    JNC CERR_SYN
    CALL C_SKIP_SP
    CPI '('
    JZ CG_ARRAY_ADDR
    XRA A
    CALL C_FIND_OR_ADD_SYM      ; HL = var_off, A = type
    PUSH PSW
    MVI A, 21H                  ; LXI H, var_addr
    CALL EMIT_VAR_OP
    POP PSW
    RET

CFN_OCT:
    CALL CFN_ARG1_INT
    LXI H, R_RT_STR_OCT
    CALL EMIT_CALL
    MVI A, TY_STR
    RET

CFN_LPOS:
    CALL C_EXPECT_LP
    CALL CG_EXPR
    CALL C_EXPECT_RP
    LXI H, R_RT_LPOS_FN
    CALL EMIT_CALL
    MVI A, TY_INT
    RET

CFN_INPUT_S:
    ; INPUT$(count [, [#]filenum])
    CALL C_EXPECT_LP
    CALL CG_INT                 ; HL = count
    CALL C_SKIP_SP
    CPI ','
    JZ .CIS_FILE
    CALL C_EXPECT_RP
    LXI H, R_RT_INPUT_S_FN
    CALL EMIT_CALL
    MVI A, TY_STR
    RET
.CIS_FILE:
    INX H
    SHLD C_TXTPTR
    MVI A, 0E5H                 ; PUSH H (count)
    CALL EMIT_B
    CALL CG_PARSE_FILENUM       ; HL = filenum
    CALL C_EXPECT_RP
    MVI A, 0D1H                 ; POP D (count)
    CALL EMIT_B
    LXI H, R_RT_FIO_INPS_CHK
    CALL EMIT_CALL
    MVI A, TY_STR
    RET

; Extended 2-byte built-in functions: EOF(n), LOC(n), LOF(n)
CG_EXT_FN:
    INX H
    MOV A, M
    INX H
    SHLD C_TXTPTR
    CPI XTOK_EOF
    JZ CFN_EOF
    CPI XTOK_LOC
    JZ CFN_LOC
    CPI XTOK_LOF
    JZ CFN_LOF
    JMP CERR_SYN

CFN_EOF:
    CALL CFN_ARG1_INT
    LXI H, R_RT_FIO_EOF_CHK
    CALL EMIT_CALL
    MVI A, TY_INT
    RET

CFN_LOC:
    CALL CFN_ARG1_INT
    LXI H, R_RT_FIO_LOC_CHK
    CALL EMIT_CALL
    MVI A, TY_INT
    RET

CFN_LOF:
    CALL CFN_ARG1_INT
    LXI H, R_RT_FIO_LOF_CHK
    CALL EMIT_CALL
    MVI A, TY_INT
    RET

CFN_MKI:
    CALL CFN_ARG1_INT
    LXI H, R_RT_MKI_S
    CALL EMIT_CALL
    MVI A, TY_STR
    RET

CFN_MKS:
    CALL CFN_ARG1_FLT
    LXI H, R_RT_MKS_S
    CALL EMIT_CALL
    MVI A, TY_STR
    RET

CFN_CVI:
    CALL CFN_ARG1_STR
    LXI H, R_RT_CVI_CHK
    CALL EMIT_CALL
    MVI A, TY_INT
    RET

CFN_CVS:
    CALL CFN_ARG1_STR
    LXI H, R_RT_CVS_CHK
    CALL EMIT_CALL
    MVI A, TY_FLT
    RET

CFN_VARPTR:
    CALL C_EXPECT_LP
    CALL CG_LVALUE_ADDR
    CALL C_EXPECT_RP
    MVI A, TY_INT
    RET

CFN_ERR:
    MVI A, 2AH                  ; LHLD R_RT_LAST_ERR
    CALL EMIT_B
    LXI H, R_RT_LAST_ERR
    CALL EMIT_W
    MVI A, TY_INT
    RET

CFN_ERL:
    MVI A, 2AH                  ; LHLD R_RT_LAST_ERL
    CALL EMIT_B
    LXI H, R_RT_LAST_ERL
    CALL EMIT_W
    MVI A, TY_INT
    RET

; ============================================================================
; STATEMENT COMPILER
; ============================================================================

; CG_STMT_LIST: Compile colon-separated statements until NUL (or TOK_ELSE if B=1)
CG_STMT_LIST:
.LOOP:
    CALL C_SKIP_SP
    ORA A
    RZ
    CPI TOK_ELSE
    RZ
    CPI ':'
    JNZ .ONE
    INX H
    SHLD C_TXTPTR
    JMP .LOOP
.ONE:
    CALL CG_STMT
    JMP .LOOP

CG_STMT:
    CALL C_SKIP_SP
    ORA A
    RZ
    CPI ':'
    RZ
    CPI TOK_ELSE
    RZ
    ORA A
    JP CG_LET                   ; Non-token -> implicit assignment
    CPI TOK_MID
    JNZ .CHK_CEXT
    INX H
    SHLD C_TXTPTR
    JMP CG_MID_ASSIGN
.CHK_CEXT:
    CPI TOK_EXT_PREFIX
    JNZ .CHK_CSTMT
    INX H
    MOV A, M
    INX H
    SHLD C_TXTPTR
    CPI XTOK_NULL
    JZ CG_NULL
    CPI XTOK_NAME
    JZ CG_NAME
    CPI XTOK_RESET
    JZ CG_RESET
    CPI XTOK_OPEN
    JZ CG_OPEN
    CPI XTOK_CLOSE
    JZ CG_CLOSE
    CPI XTOK_FIELD
    JZ CG_FIELD
    CPI XTOK_GET
    JZ CG_GET
    CPI XTOK_PUT
    JZ CG_PUT
    CPI XTOK_KEYBEEP
    JZ CG_KEYBEEP
    JMP CERR_SYN
.CHK_CSTMT:
    CPI TOK_LAST_STMT + 1
    JNC CERR_SYN
    INX H
    SHLD C_TXTPTR
    SUI 80H
    ADD A
    MOV E, A
    MVI D, 0
    LXI H, CSTMT_DISPATCH
    DAD D
    MOV E, M
    INX H
    MOV D, M
    XCHG
    PCHL

CSTMT_DISPATCH:
    DW CG_PRINT, CG_LET, CG_IF, CERR_SYN, CG_REM
    DW CG_GOTO, CG_GOSUB, CG_RETURN
    DW CG_FOR, CERR_SYN, CERR_SYN, CG_NEXT
    DW CG_WHILE, CG_WEND, CG_REM, CG_END
    DW CG_END, CERR_SYN, CG_DIM, CG_REM
    DW CG_INPUT, CG_LINE, CG_DATA, CG_READ
    DW CG_RESTORE, CG_ON, CG_DEF, CERR_SYN
    DW CG_DEFINT, CG_DEFSNG, CG_DEFSTR, CG_SWAP
    DW CG_POKE, CG_OUT, CG_SOUND, CG_BEEP
    DW CG_PAUSE, CG_RANDOMIZE, CG_CLS, CG_COLOR
    DW CG_PSET, CG_PRESET, CG_CIRCLE, CG_PAINT
    DW CG_BPLOT, CG_GPRINT, CG_WINDOW, CG_LOCATE
    DW CG_SCREEN
    ; Interactive commands (B1H..B9H: NEW..SYSTEM; KILL & SYSTEM work compiled!)
    DW CERR_SYN, CERR_SYN, CERR_SYN, CERR_SYN
    DW CERR_SYN, CERR_SYN, CG_KILL, CERR_SYN
    DW CG_END
    ; Extended MBASIC-80 statements (BAH..C9H)
    DW CG_WIDTH, CG_WRITE, CG_LPRINT, CERR_SYN
    DW CG_LSET, CG_RSET, CG_OPTION, CERR_SYN
    DW CG_TRON, CG_TROFF, CG_WAIT, CERR_SYN
    DW CG_ERROR, CG_RESUME, CG_CALL, CERR_SYN

; --- REM ---
CG_REM:
    LHLD C_TXTPTR
.L:
    MOV A, M
    ORA A
    JZ .D
    INX H
    JMP .L
.D:
    SHLD C_TXTPTR
    RET

; --- END / STOP ---
CG_END:
    LXI H, R_RT_END_PROG
    JMP EMIT_JMP

; --- LET / Assignment (scalar & 1D/2D array) ---
CG_LET:
    CALL C_PARSE_IDENT
    JNC CERR_SYN
    CALL C_SKIP_SP
    CPI '('
    JZ .ARR_ASSIGN
    ; Scalar assignment
    XRA A
    CALL C_FIND_OR_ADD_SYM      ; HL = var_off, A = var_type
    PUSH H
    PUSH PSW
    MVI B, '='
    CALL C_EXPECT
    POP PSW
    PUSH PSW
    CPI TY_INT
    JZ .AS_I
    CPI TY_FLT
    JZ .AS_F
    ; String assignment: eval str (HL), LXI D, var_addr, CALL RT_STR_STORE
    CALL CG_STR_REQ
    POP PSW
    POP H                       ; var_off
    MVI A, 11H                  ; LXI D, var_addr
    CALL EMIT_VAR_OP
    LXI H, R_RT_STR_STORE
    JMP EMIT_CALL
.AS_I:
    CALL CG_INT
    POP PSW
    POP H                       ; var_off
    MVI A, 22H                  ; SHLD var_addr
    JMP EMIT_VAR_OP
.AS_F:
    CALL CG_FLT
    POP PSW
    POP H                       ; var_off
    MVI A, 21H                  ; LXI H, var_addr
    CALL EMIT_VAR_OP
    LXI H, R_RT_FSTF
    JMP EMIT_CALL

.ARR_ASSIGN:
    ; Array element assignment: compute addr in HL, PUSH H, eval RHS, POP D, store!
    CALL CG_ARRAY_ADDR          ; A = elem_type
    PUSH PSW
    MVI A, 0E5H                 ; PUSH H (elem addr)
    CALL EMIT_B
    MVI B, '='
    CALL C_EXPECT
    POP PSW
    CPI TY_INT
    JZ .AA_I
    CPI TY_FLT
    JZ .AA_F
    ; String array element: HL = str desc, POP D = elem addr, CALL RT_STR_STORE
    CALL CG_STR_REQ
    MVI A, 0D1H                 ; POP D
    CALL EMIT_B
    LXI H, R_RT_STR_STORE
    JMP EMIT_CALL
.AA_I:
    CALL CG_INT                 ; HL = int16 val
    MVI A, 0D1H                 ; POP D (elem addr)
    CALL EMIT_B
    ; XCHG / MOV M, E / INX H / MOV M, D
    MVI A, 0EBH
    CALL EMIT_B
    MVI A, 73H                  ; MOV M, E
    CALL EMIT_B
    MVI A, 23H                  ; INX H
    CALL EMIT_B
    MVI A, 72H                  ; MOV M, D
    JMP EMIT_B
.AA_F:
    CALL CG_FLT                 ; FAC = float val
    MVI A, 0E1H                 ; POP H (elem addr)
    CALL EMIT_B
    LXI H, R_RT_FSTF
    JMP EMIT_CALL

; --- PRINT [#n,] ... ---
CG_PRINT:
    CALL C_SKIP_SP
    CPI '#'
    JNZ CG_PRINT_BODY
    INX H
    SHLD C_TXTPTR
    CALL CG_INT
    CALL C_EXPECT_COMMA
    LXI H, R_RT_FIO_SETOUT_CHK
    CALL EMIT_CALL
    CALL CG_PRINT_BODY
    LXI H, R_RT_FIO_ENDOUT_CHK
    JMP EMIT_CALL

CG_PRINT_BODY:
    CALL C_SKIP_SP
    CPI TOK_USING
    JZ CG_PRINT_USING
    MVI B, 0                    ; 0 = need CRLF at end, 1 = suppressed
.LOOP:
    PUSH B
    CALL C_SKIP_SP
    POP B
    ORA A
    JZ .DONE
    CPI ':'
    JZ .DONE
    CPI TOK_ELSE
    JZ .DONE
    CPI ';'
    JZ .SEMI
    CPI ','
    JZ .COMMA
    CPI TOK_TAB
    JZ .TAB
    CPI TOK_SPC
    JZ .SPC
    CALL CG_EXPR
    CPI TY_INT
    JZ .PI
    CPI TY_FLT
    JZ .PF
    LXI H, R_RT_PR_STR
    CALL EMIT_CALL
    MVI B, 0
    JMP .LOOP
.PI:
    LXI H, R_RT_PR_INT
    CALL EMIT_CALL
    MVI B, 0
    JMP .LOOP
.PF:
    LXI H, R_RT_PR_FLT
    CALL EMIT_CALL
    MVI B, 0
    JMP .LOOP
.SEMI:
    INX H
    SHLD C_TXTPTR
    MVI B, 1
    JMP .LOOP
.COMMA:
    INX H
    SHLD C_TXTPTR
    LXI H, R_RT_PR_ZONE
    CALL EMIT_CALL
    MVI B, 1
    JMP .LOOP
.TAB:
    INX H
    SHLD C_TXTPTR
    CALL CFN_ARG1_INT
    LXI H, R_RT_PR_TAB
    CALL EMIT_CALL
    MVI B, 1
    JMP .LOOP
.SPC:
    INX H
    SHLD C_TXTPTR
    CALL CFN_ARG1_INT
    LXI H, R_RT_PR_SPC
    CALL EMIT_CALL
    MVI B, 1
    JMP .LOOP
.DONE:
    MOV A, B
    ORA A
    RNZ
    LXI H, R_RT_CRLF
    JMP EMIT_CALL

; --- Parse literal decimal line number for GOTO/GOSUB/ON ---
C_PARSE_LINENUM:
    CALL C_SKIP_SP
    CALL IS_DIGIT
    JNC CERR_SYN
    LXI D, 0
.L:
    MOV A, M
    CALL IS_DIGIT
    JNC .D
    SUI '0'
    MOV C, A
    PUSH H
    MOV H, D
    MOV L, E
    DAD H
    DAD H
    DAD D
    DAD H
    MOV E, C
    MVI D, 0
    DAD D
    XCHG
    POP H
    INX H
    JMP .L
.D:
    SHLD C_TXTPTR
    XCHG
    RET

; --- GOTO / GOSUB / RETURN ---
CG_GOTO:
    CALL C_PARSE_LINENUM
    MVI A, 0C3H                 ; JMP target
    JMP C_EMIT_LINE_OP

CG_GOSUB:
    CALL C_PARSE_LINENUM
    MVI A, 0CDH                 ; CALL target
    JMP C_EMIT_LINE_OP

CG_RETURN:
    MVI A, 0C9H                 ; RET
    JMP EMIT_B

; --- ON expr GOTO/GOSUB l1, l2, ... ---
CG_ON:
    CALL C_SKIP_SP
    CPI TOK_ERROR
    JZ CG_ON_ERROR
    CALL CG_INT
    CALL C_SKIP_SP
    CPI TOK_GOTO
    JZ .OG
    CPI TOK_GOSUB
    JNZ CERR_SYN
    INX H
    SHLD C_TXTPTR
    LXI H, R_RT_ON_GOSUB
    JMP .EMIT_TBL
.OG:
    INX H
    SHLD C_TXTPTR
    LXI H, R_RT_ON_GOTO
.EMIT_TBL:
    CALL EMIT_CALL
    ; Emit count placeholder and record its offset
    CALL C_CUR_OFF
    PUSH H                      ; Stack: count_off
    MVI A, 0
    CALL EMIT_B
    MVI B, 0                    ; B = count
.TL:
    PUSH B
    CALL C_PARSE_LINENUM
    CALL C_EMIT_LINE_WORD
    POP B
    INR B
    CALL C_SKIP_SP
    CPI ','
    JNZ .TD
    INX H
    SHLD C_TXTPTR
    JMP .TL
.TD:
    POP H                       ; count_off
    LXI D, C_CODE_BUF
    DAD D
    MOV M, B
    RET

; --- IF cond THEN stmt/line [ELSE stmt/line] ---
CG_IF:
    CALL CG_EXPR
    CPI TY_STR
    JZ CERR_TYPE
    CPI TY_INT
    JZ .CI
    ; Float condition: LDA R_FAC+3 / ORA A
    MVI A, 3AH
    CALL EMIT_B
    LXI H, R_FAC + 3
    CALL EMIT_W
    MVI A, 0B7H                 ; ORA A
    CALL EMIT_B
    JMP .JZ
.CI:
    ; Int condition: MOV A, H / ORA L
    MVI A, 7CH
    CALL EMIT_B
    MVI A, 0B5H
    CALL EMIT_B
.JZ:
    ; Emit JZ else_label (placeholder)
    MVI A, 0CAH
    CALL EMIT_B
    CALL C_CUR_OFF
    PUSH H                      ; Stack: jz_patch_off
    LXI H, 0
    CALL EMIT_W
    ; Expect THEN or GOTO
    CALL C_SKIP_SP
    CPI TOK_THEN
    JZ .TH
    CPI TOK_GOTO
    JNZ CERR_SYN
    INX H
    SHLD C_TXTPTR
    CALL CG_GOTO
    JMP .CHK_ELSE
.TH:
    INX H
    SHLD C_TXTPTR
    CALL C_SKIP_SP
    CALL IS_DIGIT
    JNC .TH_STMTS
    CALL CG_GOTO
    JMP .CHK_ELSE
.TH_STMTS:
    CALL CG_STMT_LIST
.CHK_ELSE:
    CALL C_SKIP_SP
    CPI TOK_ELSE
    JNZ .NO_ELSE
    INX H
    SHLD C_TXTPTR
    ; Emit JMP end_label before patching JZ to ELSE start!
    MVI A, 0C3H
    CALL EMIT_B
    CALL C_CUR_OFF
    PUSH H
    LXI H, 0
    CALL EMIT_W
    POP H
    XTHL                        ; Stack: jmp_end_patch_off, HL = jz_patch_off
    CALL C_PATCH_HERE           ; Patch JZ -> here (start of ELSE)
    CALL C_SKIP_SP
    CALL IS_DIGIT
    JNC .EL_STMTS
    CALL CG_GOTO
    JMP .END_ELSE
.EL_STMTS:
    CALL CG_STMT_LIST
.END_ELSE:
    POP H                       ; jmp_end_patch_off
    JMP C_PATCH_HERE
.NO_ELSE:
    POP H                       ; jz_patch_off
    JMP C_PATCH_HERE

; --- FOR var = start TO limit [STEP step] / NEXT [var] ---
CG_FOR:
    CALL C_PARSE_IDENT
    JNC CERR_SYN
    LDA C_ID_TYPE
    CPI TY_STR
    JZ CERR_TYPE
    XRA A
    CALL C_FIND_OR_ADD_SYM      ; HL = var_off, A = var_type
    SHLD CF_V_OFF
    STA CF_V_TYPE
    ; Allocate static hidden limit_off and step_off (2B for INT, 4B for FLT)
    LXI B, 4
    CPI TY_INT
    JNZ .AL
    LXI B, 2
.AL:
    PUSH B
    CALL C_ALLOC_STATIC
    SHLD CF_LIM_OFF
    POP B
    CALL C_ALLOC_STATIC
    SHLD CF_STP_OFF
    MVI B, '='
    CALL C_EXPECT
    ; Init loop variable
    LDA CF_V_TYPE
    CPI TY_INT
    JZ .SI
    CALL CG_FLT
    LHLD CF_V_OFF
    MVI A, 21H
    CALL EMIT_VAR_OP
    LXI H, R_RT_FSTF
    CALL EMIT_CALL
    JMP .PTO
.SI:
    CALL CG_INT
    LHLD CF_V_OFF
    MVI A, 22H                  ; SHLD var
    CALL EMIT_VAR_OP
.PTO:
    MVI B, TOK_TO
    CALL C_EXPECT
    ; Init limit
    LDA CF_V_TYPE
    CPI TY_INT
    JZ .LI
    CALL CG_FLT
    LHLD CF_LIM_OFF
    MVI A, 21H
    CALL EMIT_VAR_OP
    LXI H, R_RT_FSTF
    CALL EMIT_CALL
    JMP .PSTP
.LI:
    CALL CG_INT
    LHLD CF_LIM_OFF
    MVI A, 22H
    CALL EMIT_VAR_OP
.PSTP:
    CALL C_SKIP_SP
    CPI TOK_STEP
    JNZ .DEF_STP
    INX H
    SHLD C_TXTPTR
    LDA CF_V_TYPE
    CPI TY_INT
    JZ .STI
    CALL CG_FLT
    LHLD CF_STP_OFF
    MVI A, 21H
    CALL EMIT_VAR_OP
    LXI H, R_RT_FSTF
    CALL EMIT_CALL
    JMP .PUSH_F
.STI:
    CALL CG_INT
    LHLD CF_STP_OFF
    MVI A, 22H
    CALL EMIT_VAR_OP
    JMP .PUSH_F
.DEF_STP:
    LDA CF_V_TYPE
    CPI TY_INT
    JZ .DSI
    LXI H, R_FP_ONE
    CALL EMIT_LXI_H
    LXI H, R_RT_FLDF
    CALL EMIT_CALL
    LHLD CF_STP_OFF
    MVI A, 21H
    CALL EMIT_VAR_OP
    LXI H, R_RT_FSTF
    CALL EMIT_CALL
    JMP .PUSH_F
.DSI:
    LXI H, 1
    CALL EMIT_LXI_H
    LHLD CF_STP_OFF
    MVI A, 22H
    CALL EMIT_VAR_OP
.PUSH_F:
    ; Push [var_off(2), var_type(1), 0, lim_off(2), stp_off(2), loop_off(2), 0, 0] on C_FOR_STK
    LHLD C_FOR_SP
    XCHG
    LXI H, C_FOR_STK + (C_MAX_FOR * C_FOR_ENT_SZ)
    CALL RT_ICMP
    JNC CERR_MEM
    ; DE = C_FOR_SP
    LHLD CF_V_OFF
    MOV A, L
    STAX D
    INX D
    MOV A, H
    STAX D
    INX D
    LDA CF_V_TYPE
    STAX D
    INX D
    XRA A
    STAX D
    INX D
    LHLD CF_LIM_OFF
    MOV A, L
    STAX D
    INX D
    MOV A, H
    STAX D
    INX D
    LHLD CF_STP_OFF
    MOV A, L
    STAX D
    INX D
    MOV A, H
    STAX D
    INX D
    PUSH D
    CALL C_CUR_TARGET_PC        ; HL = loop top runtime PC (clobbers DE!)
    POP D
    MOV A, L
    STAX D
    INX D
    MOV A, H
    STAX D
    INX D
    INX D
    INX D
    XCHG
    SHLD C_FOR_SP
    RET

CF_V_OFF:   DW 0
CF_V_TYPE:  DB 0
CF_LIM_OFF: DW 0
CF_STP_OFF: DW 0

CG_NEXT:
.NLOOP:
    ; Skip optional variable identifier
    CALL C_SKIP_SP
    CALL IS_ALPHA
    JNC .POP_F
    CALL C_PARSE_IDENT
.POP_F:
    LHLD C_FOR_SP
    LXI D, C_FOR_STK
    MOV A, L
    CMP E
    JNZ .OK
    MOV A, H
    CMP D
    JZ CERR_SYN
.OK:
    LXI D, -C_FOR_ENT_SZ
    DAD D
    SHLD C_FOR_SP
    ; Unpack entry into CF_V_OFF, CF_V_TYPE, CF_LIM_OFF, CF_STP_OFF, .LOOP_PC
    MOV E, M
    INX H
    MOV D, M
    INX H
    XCHG
    SHLD CF_V_OFF
    XCHG
    MOV A, M
    STA CF_V_TYPE
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    INX H
    XCHG
    SHLD CF_LIM_OFF
    XCHG
    MOV E, M
    INX H
    MOV D, M
    INX H
    XCHG
    SHLD CF_STP_OFF
    XCHG
    MOV E, M
    INX H
    MOV D, M
    XCHG
    SHLD .LOOP_PC

    LDA CF_V_TYPE
    CPI TY_INT
    JZ .NEXT_INT
    ; Float NEXT: LXI D, var / LXI H, step / LXI B, lim / CALL RT_FOR_FLT_NEXT / JNZ loop_pc
    LHLD CF_V_OFF
    MVI A, 11H
    CALL EMIT_VAR_OP
    LHLD CF_STP_OFF
    MVI A, 21H
    CALL EMIT_VAR_OP
    LHLD CF_LIM_OFF
    MVI A, 01H
    CALL EMIT_VAR_OP
    LXI H, R_RT_FOR_FLT_NEXT
    CALL EMIT_CALL
    MVI A, 0C2H                 ; JNZ loop_pc
    CALL EMIT_B
    LHLD .LOOP_PC
    CALL EMIT_W
    JMP .CHK_MORE

.NEXT_INT:
    LHLD CF_STP_OFF
    MVI A, 2AH                  ; LHLD stp
    CALL EMIT_VAR_OP
    MVI A, 0EBH                 ; XCHG
    CALL EMIT_B
    LHLD CF_V_OFF
    MVI A, 2AH                  ; LHLD var
    CALL EMIT_VAR_OP
    MVI A, 19H                  ; DAD D
    CALL EMIT_B
    LHLD CF_V_OFF
    MVI A, 22H                  ; SHLD var
    CALL EMIT_VAR_OP
    MVI A, 0EBH                 ; XCHG (DE = new_var)
    CALL EMIT_B
    LHLD CF_LIM_OFF
    MVI A, 2AH                  ; LHLD lim
    CALL EMIT_VAR_OP
    LXI H, R_RT_ICMP
    CALL EMIT_CALL
    MVI A, 0CAH                 ; JZ loop_pc
    CALL EMIT_B
    LHLD .LOOP_PC
    CALL EMIT_W
    MVI A, 0D2H                 ; JNC .GT
    CALL EMIT_B
    CALL C_CUR_OFF
    PUSH H                      ; patch_gt
    LXI H, 0
    CALL EMIT_W
    ; var < lim: loop if step >= 0 (JP)
    LHLD CF_STP_OFF
    INX H
    MVI A, 3AH                  ; LDA stp+1
    CALL EMIT_VAR_OP
    MVI A, 0B7H                 ; ORA A
    CALL EMIT_B
    MVI A, 0F2H                 ; JP loop_pc
    CALL EMIT_B
    LHLD .LOOP_PC
    CALL EMIT_W
    MVI A, 0C3H                 ; JMP .DONE
    CALL EMIT_B
    CALL C_CUR_OFF
    PUSH H
    LXI H, 0
    CALL EMIT_W
    POP H
    XTHL                        ; Stack: patch_done, HL = patch_gt
    CALL C_PATCH_HERE           ; .GT is here!
    ; var > lim: loop if step < 0 (JM)
    LHLD CF_STP_OFF
    INX H
    MVI A, 3AH                  ; LDA stp+1
    CALL EMIT_VAR_OP
    MVI A, 0B7H                 ; ORA A
    CALL EMIT_B
    MVI A, 0FAH                 ; JM loop_pc
    CALL EMIT_B
    LHLD .LOOP_PC
    CALL EMIT_W
    POP H                       ; patch_done
    CALL C_PATCH_HERE

.CHK_MORE:
    CALL C_SKIP_SP
    CPI ','
    RNZ
    INX H
    SHLD C_TXTPTR
    JMP .NLOOP

.LOOP_PC: DW 0

; --- WHILE cond / WEND ---
CG_WHILE:
    CALL C_CUR_TARGET_PC        ; HL = top_pc
    PUSH H
    CALL CG_EXPR
    CPI TY_STR
    JZ CERR_TYPE
    CPI TY_INT
    JZ .WI
    MVI A, 3AH
    CALL EMIT_B
    LXI H, R_FAC + 3
    CALL EMIT_W
    MVI A, 0B7H
    CALL EMIT_B
    JMP .WJZ
.WI:
    MVI A, 7CH                  ; MOV A, H
    CALL EMIT_B
    MVI A, 0B5H                 ; ORA L
    CALL EMIT_B
.WJZ:
    MVI A, 0CAH                 ; JZ exit_patch
    CALL EMIT_B
    CALL C_CUR_OFF              ; HL = jz_patch_off
    PUSH H
    LXI H, 0
    CALL EMIT_W
    ; Push (top_pc, jz_patch_off) onto C_WHILE_STK
    LHLD C_WHILE_SP
    XCHG
    LXI H, C_WHILE_STK + (C_MAX_WHILE * 4)
    CALL RT_ICMP
    JNC CERR_MEM
    POP B                       ; BC = jz_patch_off
    POP H                       ; HL = top_pc
    MOV A, L
    STAX D
    INX D
    MOV A, H
    STAX D
    INX D
    MOV A, C
    STAX D
    INX D
    MOV A, B
    STAX D
    INX D
    XCHG
    SHLD C_WHILE_SP
    RET

CG_WEND:
    LHLD C_WHILE_SP
    LXI D, C_WHILE_STK
    MOV A, L
    CMP E
    JNZ .OK
    MOV A, H
    CMP D
    JZ CERR_SYN
.OK:
    DCX H
    MOV B, M
    DCX H
    MOV C, M                    ; BC = jz_patch_off
    DCX H
    MOV D, M
    DCX H
    MOV E, M                    ; DE = top_pc
    SHLD C_WHILE_SP
    PUSH B
    XCHG
    CALL EMIT_JMP               ; JMP top_pc
    POP H                       ; HL = jz_patch_off
    JMP C_PATCH_HERE

; --- DIM var(d1 [, d2]), ... ---
CG_DIM:
.LOOP:
    CALL C_PARSE_IDENT
    JNC CERR_SYN
    MVI A, 80H                  ; is_array = 1
    CALL C_FIND_OR_ADD_SYM      ; HL = hdr_off, A = elem_type
    PUSH H                      ; Save hdr_off
    PUSH PSW                    ; Save elem_type
    CALL C_EXPECT_LP
    CALL CG_INT                 ; max1 in HL -> INX H = count1
    MVI A, 23H                  ; INX H
    CALL EMIT_B
    MVI A, 0E5H                 ; PUSH H (count1)
    CALL EMIT_B
    CALL C_SKIP_SP
    CPI ','
    JNZ .ONE
    INX H
    SHLD C_TXTPTR
    CALL CG_INT                 ; max2 in HL
    MVI A, 23H                  ; INX H (count2)
    CALL EMIT_B
    JMP .CALL_DIM
.ONE:
    LXI H, 1
    CALL EMIT_LXI_H
.CALL_DIM:
    CALL C_EXPECT_RP
    ; Move count2 (HL) -> BC, pop count1 -> DE, load hdr -> HL, elem_size -> A
    MVI A, 44H                  ; MOV B, H
    CALL EMIT_B
    MVI A, 4DH                  ; MOV C, L
    CALL EMIT_B
    MVI A, 0D1H                 ; POP D (count1)
    CALL EMIT_B
    POP PSW                     ; A = elem_type
    MVI E, 4
    CPI TY_INT
    JNZ .ES
    MVI E, 2
.ES:
    MVI A, 3EH                  ; MVI A, elem_size
    CALL EMIT_B
    MOV A, E
    CALL EMIT_B
    POP H                       ; hdr_off
    MVI A, 21H                  ; LXI H, hdr_addr
    CALL EMIT_VAR_OP
    LXI H, R_RT_ARR_DIM
    CALL EMIT_CALL
    CALL C_SKIP_SP
    CPI ','
    RNZ
    INX H
    SHLD C_TXTPTR
    JMP .LOOP

; --- DEFINT / DEFSNG / DEFSTR ---
CG_DEFINT:
    MVI A, TY_INT
    JMP CG_DEFTYPE
CG_DEFSNG:
    MVI A, TY_FLT
    JMP CG_DEFTYPE
CG_DEFSTR:
    MVI A, TY_STR
CG_DEFTYPE:
    STA .T
.L:
    CALL C_SKIP_SP
    CALL IS_ALPHA
    JNC CERR_SYN
    CALL RT_TOUPPER
    SUI 'A'
    MOV B, A
    MOV C, A
    INX H
    SHLD C_TXTPTR
    CALL C_SKIP_SP
    CPI '-'
    JNZ .F
    INX H
    SHLD C_TXTPTR
    CALL C_SKIP_SP
    CALL IS_ALPHA
    JNC CERR_SYN
    CALL RT_TOUPPER
    SUI 'A'
    MOV C, A
    INX H
    SHLD C_TXTPTR
.F:
    LXI H, C_DEF_TYPES
    MOV E, B
    MVI D, 0
    DAD D
    LDA .T
    MOV D, A
.FL:
    MOV M, D
    MOV A, B
    CMP C
    JZ .N
    INR B
    INX H
    JMP .FL
.N:
    CALL C_SKIP_SP
    CPI ','
    RNZ
    INX H
    SHLD C_TXTPTR
    JMP .L
.T: DB 0

; --- DATA / READ / RESTORE ---
CG_DATA:
    ; Pack DATA constants directly into C_DATA_BUF at compile time!
.LOOP:
    CALL C_SKIP_SP
    ORA A
    RZ
    CPI ':'
    RZ
    CPI '"'
    JZ .QSTR
    ; Check if starts with digit, '.', '+', '-' -> numeric MBF32 (tag 01H + 4 bytes)
    CPI '.'
    JZ .NUM
    CPI '+'
    JZ .NUM
    CPI '-'
    JZ .NUM
    CALL IS_DIGIT
    JC .NUM
    ; Unquoted string up to ',' or ':' or NUL
    PUSH H
    MVI B, 0
.UL:
    MOV A, M
    ORA A
    JZ .UD
    CPI ','
    JZ .UD
    CPI ':'
    JZ .UD
    INX H
    INR B
    JMP .UL
.UD:
    SHLD C_TXTPTR
    MVI A, 2                    ; String tag
    CALL C_DATA_EMIT
    MOV A, B
    CALL C_DATA_EMIT
    POP H
.UEM:
    MOV A, B
    ORA A
    JZ .NEXT
    MOV A, M
    CALL C_DATA_EMIT
    INX H
    DCR B
    JMP .UEM
.QSTR:
    INX H
    PUSH H
    MVI B, 0
.QL:
    MOV A, M
    ORA A
    JZ .QD
    CPI '"'
    JZ .QQ
    INX H
    INR B
    JMP .QL
.QQ:
    INX H
.QD:
    SHLD C_TXTPTR
    MVI A, 2
    CALL C_DATA_EMIT
    MOV A, B
    CALL C_DATA_EMIT
    POP H
.QEM:
    MOV A, B
    ORA A
    JZ .NEXT
    MOV A, M
    CALL C_DATA_EMIT
    INX H
    DCR B
    JMP .QEM
.NUM:
    CALL RT_ATOF                ; FAC = MBF32
    SHLD C_TXTPTR
    MVI A, 1                    ; Float tag
    CALL C_DATA_EMIT
    LDA FAC
    CALL C_DATA_EMIT
    LDA FAC+1
    CALL C_DATA_EMIT
    LDA FAC+2
    CALL C_DATA_EMIT
    LDA FAC+3
    CALL C_DATA_EMIT
.NEXT:
    CALL C_SKIP_SP
    CPI ','
    RNZ
    INX H
    SHLD C_TXTPTR
    JMP .LOOP

C_DATA_EMIT:
    PUSH H
    PUSH D
    PUSH PSW
    LHLD C_DATA_PTR
    LXI D, C_DATA_BUF + C_MAX_DATA - 2
    MOV A, E
    SUB L
    MOV A, D
    SBB H
    JC CERR_MEM
    POP PSW
    MOV M, A
    INX H
    SHLD C_DATA_PTR
    POP D
    POP H
    RET

CG_READ:
.LOOP:
    CALL CG_LVALUE_ADDR         ; HL = scalar or array element addr, A = type
    PUSH PSW
    MVI A, 0E5H                 ; PUSH H (target addr)
    CALL EMIT_B
    POP PSW
    CPI TY_INT
    JZ .RI
    CPI TY_FLT
    JZ .RF
    LXI H, R_RT_READ_STR
    CALL EMIT_CALL
    MVI A, 0D1H                 ; POP D (target addr)
    CALL EMIT_B
    LXI H, R_RT_STR_STORE
    CALL EMIT_CALL
    JMP .NEXT
.RI:
    LXI H, R_RT_READ_INT
    CALL EMIT_CALL
    MVI A, 0D1H                 ; POP D (target addr)
    CALL EMIT_B
    MVI A, 0EBH                 ; XCHG (DE = val, HL = addr)
    CALL EMIT_B
    MVI A, 73H                  ; MOV M, E
    CALL EMIT_B
    MVI A, 23H                  ; INX H
    CALL EMIT_B
    MVI A, 72H                  ; MOV M, D
    CALL EMIT_B
    JMP .NEXT
.RF:
    LXI H, R_RT_READ_FLT
    CALL EMIT_CALL
    MVI A, 0E1H                 ; POP H (target addr)
    CALL EMIT_B
    LXI H, R_RT_FSTF
    CALL EMIT_CALL
.NEXT:
    CALL C_SKIP_SP
    CPI ','
    RNZ
    INX H
    SHLD C_TXTPTR
    JMP .LOOP

CG_RESTORE:
    LXI H, R_RT_RESTORE_ALL
    JMP EMIT_CALL

; --- INPUT ["prompt";] v1, v2... ---
CG_INPUT:
    CALL C_SKIP_SP
    CPI '#'
    JZ CG_INPUT_FILE
    ; Optional leading ';' (MBASIC p. 2-37)
    CPI ';'
    JNZ .NO_LS
    INX H
    SHLD C_TXTPTR
    CALL C_SKIP_SP
.NO_LS:
    MVI B, 1                    ; Print "? "
    CPI '"'
    JNZ .P
    ; Emit prompt print via CG_ATOM string + RT_PR_STR
    CALL CG_ATOM
    LXI H, R_RT_PR_STR
    CALL EMIT_CALL
    CALL C_SKIP_SP
    CPI ';'
    JZ .ES
    CPI ','
    JNZ CERR_SYN
    MVI B, 0
.ES:
    INX H
    SHLD C_TXTPTR
.P:
    MOV A, B
    ORA A
    JZ .NL
    LXI H, R_RT_IN_PROMPT
    CALL EMIT_CALL
    JMP .VL
.NL:
    LXI H, R_RT_IN_READLINE
    CALL EMIT_CALL
.VL:
    CALL CG_LVALUE_ADDR         ; HL = scalar or array element addr, A = type
    PUSH PSW
    MVI A, 0E5H                 ; PUSH H (target addr)
    CALL EMIT_B
    POP PSW
    CPI TY_INT
    JZ .II
    CPI TY_FLT
    JZ .IF
    LXI H, R_RT_IN_GET_STR
    CALL EMIT_CALL
    MVI A, 0D1H                 ; POP D (target addr)
    CALL EMIT_B
    LXI H, R_RT_STR_STORE
    CALL EMIT_CALL
    JMP .VN
.II:
    LXI H, R_RT_IN_GET_INT
    CALL EMIT_CALL
    MVI A, 0D1H                 ; POP D (target addr)
    CALL EMIT_B
    MVI A, 0EBH                 ; XCHG (DE = val, HL = addr)
    CALL EMIT_B
    MVI A, 73H                  ; MOV M, E
    CALL EMIT_B
    MVI A, 23H                  ; INX H
    CALL EMIT_B
    MVI A, 72H                  ; MOV M, D
    CALL EMIT_B
    JMP .VN
.IF:
    LXI H, R_RT_IN_GET_FLT
    CALL EMIT_CALL
    MVI A, 0E1H                 ; POP H (target addr)
    CALL EMIT_B
    LXI H, R_RT_FSTF
    CALL EMIT_CALL
.VN:
    CALL C_SKIP_SP
    CPI ','
    RNZ
    INX H
    SHLD C_TXTPTR
    JMP .VL

; --- SWAP v1, v2 (scalar OR array element, same type) ---
CG_SWAP:
    CALL CG_LVALUE_ADDR         ; HL = addr1, A = type1
    PUSH PSW
    MVI A, 0E5H                 ; PUSH H (addr1)
    CALL EMIT_B
    CALL C_EXPECT_COMMA
    CALL CG_LVALUE_ADDR         ; HL = addr2, A = type2
    POP D                       ; D = type1
    CMP D
    JNZ CERR_TYPE
    MVI A, 0D1H                 ; POP D (DE = addr1, HL = addr2)
    CALL EMIT_B
    MOV A, D
    CPI TY_INT
    JZ .SI
    LXI H, R_RT_SWAP4
    JMP EMIT_CALL
.SI:
    LXI H, R_RT_SWAP2
    JMP EMIT_CALL

; --- POKE / OUT / SOUND / BEEP / PAUSE / RANDOMIZE ---
CG_POKE:
    CALL CG_INT
    MVI A, 0E5H                 ; PUSH addr
    CALL EMIT_B
    CALL C_EXPECT_COMMA
    CALL CG_INT
    MVI A, 7DH                  ; MOV A, L
    CALL EMIT_B
    MVI A, 0D1H                 ; POP D
    CALL EMIT_B
    MVI A, 12H                  ; STAX D
    JMP EMIT_B

CG_OUT:
    CALL CG_INT
    MVI A, 0E5H                 ; PUSH port
    CALL EMIT_B
    CALL C_EXPECT_COMMA
    CALL CG_INT
    MVI A, 0D1H                 ; POP D (port in E)
    CALL EMIT_B
    LXI H, R_RT_OUT_PORT
    JMP EMIT_CALL

CG_SOUND:
    CALL CG_INT
    MVI A, 0E5H                 ; PUSH freq
    CALL EMIT_B
    CALL C_EXPECT_COMMA
    CALL CG_INT                 ; dur in HL
    MVI A, 0D1H                 ; POP D (freq)
    CALL EMIT_B
    LXI H, R_RT_SOUND
    JMP EMIT_CALL

CG_BEEP:
    LXI H, R_RT_BEEP
    JMP EMIT_CALL

; KEYBEEP [ON | OFF | expr]  (no arg = toggle PMD 85-3 keyboard click via PC2)
CG_KEYBEEP:
    CALL C_SKIP_SP
    ORA A
    JZ .TOG
    CPI ':'
    JZ .TOG
    CPI TOK_ELSE
    JZ .TOG
    CPI TOK_ON
    JNZ .CHK_OFF
    INX H
    SHLD C_TXTPTR
    MVI A, 3EH                  ; MVI A, 1
    CALL EMIT_B
    MVI A, 1
    CALL EMIT_B
    LXI H, R_RT_KEYBEEP_SET
    JMP EMIT_CALL
.CHK_OFF:
    CPI 'O'
    JNZ .EXPR
    PUSH H
    INX H
    MOV A, M
    CPI 'F'
    JNZ .NO_OFF
    INX H
    MOV A, M
    CPI 'F'
    JNZ .NO_OFF
    INX H
    MOV A, M
    CALL IS_IDENT_CHAR
    JC .NO_OFF
    POP D
    SHLD C_TXTPTR
    MVI A, 0AFH                 ; XRA A
    CALL EMIT_B
    LXI H, R_RT_KEYBEEP_SET
    JMP EMIT_CALL
.NO_OFF:
    POP H
.EXPR:
    CALL CG_INT                 ; HL = int value
    MVI A, 7CH                  ; MOV A, H
    CALL EMIT_B
    MVI A, 0B5H                 ; ORA L
    CALL EMIT_B
    LXI H, R_RT_KEYBEEP_SET
    JMP EMIT_CALL
.TOG:
    LXI H, R_RT_KEYBEEP_TOG
    JMP EMIT_CALL

CG_PAUSE:
    CALL CG_INT
    LXI H, R_RT_PAUSE
    JMP EMIT_CALL

CG_RANDOMIZE:
    CALL C_SKIP_SP
    ORA A
    JZ .DEF
    CPI ':'
    JZ .DEF
    CALL CG_INT
    MVI A, 22H                  ; SHLD R_RND_SEED
    CALL EMIT_B
    LXI H, R_RND_SEED
    JMP EMIT_W
.DEF:
    RET

; ============================================================================
; COMPILED DIRECT PMD-85-3 GRAPHICS STATEMENTS
; ============================================================================

CG_CLS:
    LXI H, R_RT_GCLS
    JMP EMIT_CALL

CG_SCREEN:
    CALL CG_INT
    LXI H, R_RT_SCREEN_SET
    JMP EMIT_CALL

CG_LOCATE:
    CALL CG_INT
    MVI A, 0E5H                 ; PUSH row
    CALL EMIT_B
    CALL C_SKIP_SP
    CPI ','
    JNZ .ONE
    INX H
    SHLD C_TXTPTR
    CALL CG_INT
    JMP .GO
.ONE:
    LXI H, 1
    CALL EMIT_LXI_H
.GO:
    MVI A, 0D1H                 ; POP D (row)
    CALL EMIT_B
    LXI H, R_RT_LOCATE_XY
    JMP EMIT_CALL

CG_COLOR:
    CALL CG_INT
    MVI A, 0E5H                 ; PUSH fg
    CALL EMIT_B
    CALL C_SKIP_SP
    CPI ','
    JNZ .NO_M
    INX H
    SHLD C_TXTPTR
    CALL CG_INT
    MVI A, 45H                  ; MOV B, L (mode)
    CALL EMIT_B
    JMP .GO
.NO_M:
    MVI A, 06H                  ; MVI B, 0FFH
    CALL EMIT_B
    MVI A, 0FFH
    CALL EMIT_B
.GO:
    MVI A, 0D1H                 ; POP D (fg in E)
    CALL EMIT_B
    MVI A, 7BH                  ; MOV A, E
    CALL EMIT_B
    LXI H, R_RT_GCOLOR
    JMP EMIT_CALL

; Helper: compile "(x, y)" applying WINDOW mapping -> X in DE, Y in HL!
; FAST PATH: if expression is TY_INT AND WINDOW is off, skip float?
; Keep WINDOW compatible: emit CG_FLT + RT_GMAP_X/Y (or fast int if known? Wait:
; if user uses WINDOW, coordinates might be int literals like PSET (0,0)! So RT_GMAP_X/Y
; handles BOTH native pixels and WINDOW seamlessly!)
; Wait: for pure integer loops without WINDOW (like Mandelbrot/games!), let's optimize:
; If expr is TY_INT, emit: LDA R_GFX_WIN_ON / ORA A / JZ $+9 / CALL RT_ITOF / CALL RT_GMAP_X!
; WHOA!! THAT MAKES INTEGER PSET/LINE/CIRCLE 10X FASTER WHEN WINDOW IS OFF,
; AND STILL 100% WINDOW-COMPATIBLE WHEN WINDOW IS ON!!
CG_COORD_X:
    CALL CG_EXPR
    CPI TY_INT
    JZ .FAST_I
    CPI TY_FLT
    JNZ CERR_TYPE
    LXI H, R_RT_GMAP_X
    JMP EMIT_CALL
.FAST_I:
    MVI A, 3AH                  ; LDA R_GFX_WIN_ON
    CALL EMIT_B
    LXI H, R_GFX_WIN_ON
    CALL EMIT_W
    MVI A, 0B7H                 ; ORA A
    CALL EMIT_B
    MVI A, 0CAH                 ; JZ $+9 (skip 2 CALLs = 6 bytes -> target = pc+9!)
    CALL EMIT_B
    CALL C_CUR_TARGET_PC
    LXI D, 8                    ; 2 bytes of this addr + 6 bytes of 2 CALLs = 8!
    DAD D
    CALL EMIT_W
    LXI H, R_RT_ITOF
    CALL EMIT_CALL
    LXI H, R_RT_GMAP_X
    JMP EMIT_CALL

CG_COORD_Y:
    CALL CG_EXPR
    CPI TY_INT
    JZ .FAST_I
    CPI TY_FLT
    JNZ CERR_TYPE
    LXI H, R_RT_GMAP_Y
    JMP EMIT_CALL
.FAST_I:
    MVI A, 3AH
    CALL EMIT_B
    LXI H, R_GFX_WIN_ON
    CALL EMIT_W
    MVI A, 0B7H
    CALL EMIT_B
    MVI A, 0CAH
    CALL EMIT_B
    CALL C_CUR_TARGET_PC
    LXI D, 8
    DAD D
    CALL EMIT_W
    LXI H, R_RT_ITOF
    CALL EMIT_CALL
    LXI H, R_RT_GMAP_Y
    JMP EMIT_CALL

; Compile "(x, y)" leaving X in DE, Y in HL
CG_XY:
    CALL C_EXPECT_LP
    CALL CG_COORD_X
    MVI A, 0E5H                 ; PUSH X
    CALL EMIT_B
    CALL C_EXPECT_COMMA
    CALL CG_COORD_Y             ; HL = Y
    CALL C_EXPECT_RP
    MVI A, 0D1H                 ; POP D (X)
    JMP EMIT_B

; Emit optional ", color" (if present, emits code that saves old GFX_COLOR on stack and sets new;
; returns CY=1 so caller emits POP PSW / STA R_GFX_COLOR after drawing!)
CG_OPT_COLOR:
    CALL C_SKIP_SP
    CPI ','
    JNZ .NONE
    INX H
    SHLD C_TXTPTR
    CALL C_SKIP_SP
    CPI ','
    JZ .NONE
    ; Save old GFX_COLOR on CPU stack: LDA R_GFX_COLOR / PUSH PSW
    MVI A, 3AH
    CALL EMIT_B
    LXI H, R_GFX_COLOR
    CALL EMIT_W
    MVI A, 0F5H                 ; PUSH PSW
    CALL EMIT_B
    CALL CG_INT
    MVI A, 7DH                  ; MOV A, L
    CALL EMIT_B
    MVI A, 06H                  ; MVI B, 0FFH
    CALL EMIT_B
    MVI A, 0FFH
    CALL EMIT_B
    LXI H, R_RT_GCOLOR
    CALL EMIT_CALL
    STC
    RET
.NONE:
    ORA A
    RET

CG_RESTORE_COLOR:
    ; Emit POP PSW / STA R_GFX_COLOR
    MVI A, 0F1H
    CALL EMIT_B
    MVI A, 32H
    CALL EMIT_B
    LXI H, R_GFX_COLOR
    JMP EMIT_W

CG_PSET:
    CALL CG_XY                  ; DE = X, HL = Y
    MVI A, 0D5H                 ; PUSH X
    CALL EMIT_B
    MVI A, 0E5H                 ; PUSH Y
    CALL EMIT_B
    CALL CG_OPT_COLOR
    JNC .NO_C
    ; Stack has: [X, Y, old_col] -> pop old_col into C, pop Y->HL, pop X->DE?
    ; Easier: emit CALL RT_GPSET after popping X,Y, wait old_col is on TOP of X,Y!
    ; Look: save old_col in a temp byte? Even simpler:
    ;   POP B (B=old_col), POP H (Y), POP D (X), PUSH B, CALL RT_GPSET, POP PSW, STA R_GFX_COLOR!
    MVI A, 0C1H                 ; POP B
    CALL EMIT_B
    MVI A, 0E1H                 ; POP H
    CALL EMIT_B
    MVI A, 0D1H                 ; POP D
    CALL EMIT_B
    MVI A, 0C5H                 ; PUSH B
    CALL EMIT_B
    LXI H, R_RT_GPSET
    CALL EMIT_CALL
    MVI A, 0C1H                 ; POP B
    CALL EMIT_B
    MVI A, 78H                  ; MOV A, B
    CALL EMIT_B
    MVI A, 32H                  ; STA R_GFX_COLOR
    CALL EMIT_B
    LXI H, R_GFX_COLOR
    JMP EMIT_W
.NO_C:
    MVI A, 0E1H                 ; POP H (Y)
    CALL EMIT_B
    MVI A, 0D1H                 ; POP D (X)
    CALL EMIT_B
    LXI H, R_RT_GPSET
    JMP EMIT_CALL

CG_PRESET:
    CALL CG_XY
    LXI H, R_RT_GPRESET
    JMP EMIT_CALL

CG_LINE:
    CALL C_SKIP_SP
    CPI TOK_INPUT
    JZ CG_LINE_INPUT
    CPI '-'
    JZ .USE_LAST
    CALL CG_XY                  ; DE = X1, HL = Y1
    MVI A, 22H                  ; SHLD R_GFX_Y1
    CALL EMIT_B
    LXI H, R_GFX_Y1
    CALL EMIT_W
    MVI A, 0EBH                 ; XCHG
    CALL EMIT_B
    MVI A, 22H                  ; SHLD R_GFX_X1
    CALL EMIT_B
    LXI H, R_GFX_X1
    CALL EMIT_W
    MVI B, '-'
    CALL C_EXPECT
    JMP .P2
.USE_LAST:
    INX H
    SHLD C_TXTPTR
    MVI A, 2AH                  ; LHLD R_GFX_LAST_X
    CALL EMIT_B
    LXI H, R_GFX_LAST_X
    CALL EMIT_W
    MVI A, 22H                  ; SHLD R_GFX_X1
    CALL EMIT_B
    LXI H, R_GFX_X1
    CALL EMIT_W
    MVI A, 2AH                  ; LHLD R_GFX_LAST_Y
    CALL EMIT_B
    LXI H, R_GFX_LAST_Y
    CALL EMIT_W
    MVI A, 22H                  ; SHLD R_GFX_Y1
    CALL EMIT_B
    LXI H, R_GFX_Y1
    CALL EMIT_W
.P2:
    CALL CG_XY                  ; DE = X2, HL = Y2
    MVI A, 22H
    CALL EMIT_B
    LXI H, R_GFX_Y2
    CALL EMIT_W
    MVI A, 0EBH
    CALL EMIT_B
    MVI A, 22H
    CALL EMIT_B
    LXI H, R_GFX_X2
    CALL EMIT_W
    CALL CG_OPT_COLOR
    MVI A, 0
    JNC .NC
    MVI A, 1
.NC:
    PUSH PSW                    ; Save has_color flag
    ; Check ,B or ,BF
    MVI C, 0
    CALL C_SKIP_SP
    CPI ','
    JNZ .DRAW
    INX H
    SHLD C_TXTPTR
    CALL C_SKIP_SP
    CALL RT_TOUPPER
    CPI 'B'
    JNZ CERR_SYN
    MVI C, 1
    INX H
    MOV A, M
    CALL RT_TOUPPER
    CPI 'F'
    JNZ .S1
    MVI C, 2
    INX H
.S1:
    SHLD C_TXTPTR
.DRAW:
    MOV A, C
    ORA A
    JZ .DL
    CPI 1
    JZ .DB
    LXI H, R_RT_GBOXF
    JMP .DC
.DB:
    LXI H, R_RT_GBOX
    JMP .DC
.DL:
    LXI H, R_RT_GLINE
.DC:
    CALL EMIT_CALL
    POP PSW
    ORA A
    RZ
    JMP CG_RESTORE_COLOR

CG_LINE_INPUT:
    INX H
    SHLD C_TXTPTR
    CALL C_SKIP_SP
    CPI '#'
    JZ CG_LINE_INPUT_FILE
    CPI '"'
    JNZ .V
    CALL CG_ATOM
    LXI H, R_RT_PR_STR
    CALL EMIT_CALL
    CALL C_SKIP_SP
    CPI ';'
    JZ .S
    CPI ','
    JNZ CERR_SYN
.S:
    INX H
    SHLD C_TXTPTR
.V:
    CALL CG_LVALUE_ADDR         ; HL = scalar or array element addr, A = type
    CPI TY_STR
    JNZ CERR_TYPE
    MVI A, 0E5H                 ; PUSH H (target addr)
    CALL EMIT_B
    LXI H, R_RT_IN_READLINE
    CALL EMIT_CALL
    LXI H, R_RT_IN_GET_LINE
    CALL EMIT_CALL
    MVI A, 0D1H                 ; POP D (target addr)
    CALL EMIT_B
    LXI H, R_RT_STR_STORE
    JMP EMIT_CALL

CG_CIRCLE:
    CALL CG_XY
    MVI A, 22H
    CALL EMIT_B
    LXI H, R_GFX_Y1
    CALL EMIT_W
    MVI A, 0EBH
    CALL EMIT_B
    MVI A, 22H
    CALL EMIT_B
    LXI H, R_GFX_X1
    CALL EMIT_W
    CALL C_EXPECT_COMMA
    CALL CG_INT
    MVI A, 22H
    CALL EMIT_B
    LXI H, R_GFX_R
    CALL EMIT_W
    CALL CG_OPT_COLOR
    PUSH PSW
    LXI H, R_RT_GCIRCLE
    CALL EMIT_CALL
    POP PSW
    RNC
    JMP CG_RESTORE_COLOR

CG_PAINT:
    CALL CG_XY
    MVI A, 22H
    CALL EMIT_B
    LXI H, R_GFX_Y1
    CALL EMIT_W
    MVI A, 0EBH
    CALL EMIT_B
    MVI A, 22H
    CALL EMIT_B
    LXI H, R_GFX_X1
    CALL EMIT_W
    CALL CG_OPT_COLOR
    PUSH PSW
    LXI H, R_RT_GPAINT
    CALL EMIT_CALL
    POP PSW
    RNC
    JMP CG_RESTORE_COLOR

CG_BPLOT:
    CALL CG_INT
    MVI A, 0E5H                 ; PUSH col
    CALL EMIT_B
    CALL C_EXPECT_COMMA
    CALL CG_INT
    MVI A, 0E5H                 ; PUSH y
    CALL EMIT_B
    CALL C_EXPECT_COMMA
    CALL CG_STR_REQ
    MVI A, 0E5H                 ; PUSH desc
    CALL EMIT_B
    CALL C_SKIP_SP
    CPI ','
    JNZ .DEF_W
    INX H
    SHLD C_TXTPTR
    CALL CG_INT
    MVI A, 7DH                  ; MOV A, L (width)
    CALL EMIT_B
    JMP .GO
.DEF_W:
    MVI A, 0AFH                 ; XRA A (width=0)
    CALL EMIT_B
.GO:
    MVI A, 0E1H                 ; POP H (desc)
    CALL EMIT_B
    MVI A, 0D1H                 ; POP D (y16)
    CALL EMIT_B
    MVI A, 0C1H                 ; POP B (col16)
    CALL EMIT_B
    LXI H, R_RT_GBPLOT16
    JMP EMIT_CALL

CG_GPRINT:
    CALL CG_INT
    MVI A, 0E5H                 ; PUSH col16
    CALL EMIT_B
    CALL C_EXPECT_COMMA
    CALL CG_INT
    MVI A, 0E5H                 ; PUSH y16
    CALL EMIT_B
    CALL C_EXPECT_COMMA
    CALL CG_STR_REQ             ; HL = desc
    MVI A, 0D1H                 ; POP D (y16)
    CALL EMIT_B
    MVI A, 0C1H                 ; POP B (col16)
    CALL EMIT_B
    LXI H, R_RT_GPRINT16
    JMP EMIT_CALL

CG_WINDOW:
    CALL C_SKIP_SP
    CPI '('
    JZ .SET_W
    LXI H, R_RT_GWINDOW_OFF
    JMP EMIT_CALL
.SET_W:
    INX H
    SHLD C_TXTPTR
    CALL CG_FLT
    LXI H, R_GFX_WX1
    CALL EMIT_LXI_H
    LXI H, R_RT_FSTF
    CALL EMIT_CALL
    CALL C_EXPECT_COMMA
    CALL CG_FLT
    LXI H, R_GFX_WY1
    CALL EMIT_LXI_H
    LXI H, R_RT_FSTF
    CALL EMIT_CALL
    CALL C_EXPECT_RP
    MVI B, '-'
    CALL C_EXPECT
    CALL C_EXPECT_LP
    CALL CG_FLT
    LXI H, R_RT_FPUSH
    CALL EMIT_CALL
    CALL C_EXPECT_COMMA
    CALL CG_FLT
    CALL C_EXPECT_RP
    LXI H, R_RT_FPOP_A
    CALL EMIT_CALL
    LXI H, R_RT_GWINDOW_SET
    JMP EMIT_CALL

; ============================================================================
; Extended MBASIC-80 Statement Code Generators
; ============================================================================

; PRINT USING <fmt$>; <expr list> [;|,]
CG_PRINT_USING:
    INX H
    SHLD C_TXTPTR               ; Consume TOK_USING
    CALL CG_STR_REQ             ; HL = format string desc
    LXI H, R_RT_USING_START
    CALL EMIT_CALL
    CALL C_SKIP_SP
    CPI ';'
    JZ .CPU_SEP
    CPI ','
    JNZ CERR_SYN
.CPU_SEP:
    INX H
    SHLD C_TXTPTR
    MVI B, 0
.CPU_L:
    PUSH B
    CALL C_SKIP_SP
    POP B
    ORA A
    JZ .CPU_D
    CPI ':'
    JZ .CPU_D
    CPI TOK_ELSE
    JZ .CPU_D
    CALL CG_EXPR                ; A = item type
    CPI TY_STR
    JZ .CPU_S
    CPI TY_INT
    JZ .CPU_I
    LXI H, R_RT_USING_ITEM_FLT
    CALL EMIT_CALL
    JMP .CPU_N
.CPU_I:
    LXI H, R_RT_USING_ITEM_INT
    CALL EMIT_CALL
    JMP .CPU_N
.CPU_S:
    LXI H, R_RT_USING_ITEM_STR
    CALL EMIT_CALL
.CPU_N:
    MVI B, 0
    CALL C_SKIP_SP
    CPI ';'
    JZ .CPU_C
    CPI ','
    JNZ .CPU_D
.CPU_C:
    INX H
    SHLD C_TXTPTR
    MVI B, 1
    JMP .CPU_L
.CPU_D:
    PUSH B
    LXI H, R_RT_USING_FLUSH
    CALL EMIT_CALL
    POP B
    MOV A, B
    ORA A
    RNZ
    LXI H, R_RT_CRLF
    JMP EMIT_CALL

; LPRINT [USING ...]
CG_LPRINT:
    MVI A, 3EH                  ; MVI A, 1
    CALL EMIT_B
    MVI A, 1
    CALL EMIT_B
    MVI A, 32H                  ; STA R_RT_OUT_DEV
    CALL EMIT_B
    LXI H, R_RT_OUT_DEV
    CALL EMIT_W
    CALL CG_PRINT_BODY
    MVI A, 0AFH                 ; XRA A
    CALL EMIT_B
    MVI A, 32H                  ; STA R_RT_OUT_DEV
    CALL EMIT_B
    LXI H, R_RT_OUT_DEV
    JMP EMIT_W

; WIDTH [LPRINT] <n>
CG_WIDTH:
    MVI B, 0
    CALL C_SKIP_SP
    CPI TOK_LPRINT
    JNZ .CW_E
    MVI B, 1
    INX H
    SHLD C_TXTPTR
.CW_E:
    PUSH B
    CALL CG_INT                 ; HL = width
    POP B
    MVI A, 3EH                  ; MVI A, dev (0 or 1)
    CALL EMIT_B
    MOV A, B
    CALL EMIT_B
    LXI H, R_RT_SET_WIDTH_CHK
    JMP EMIT_CALL

; WRITE [#n,] [expr, ...]
CG_WRITE:
    CALL C_SKIP_SP
    CPI '#'
    JNZ CG_WRITE_BODY
    INX H
    SHLD C_TXTPTR
    CALL CG_INT
    CALL C_EXPECT_COMMA
    LXI H, R_RT_FIO_SETOUT_CHK
    CALL EMIT_CALL
    CALL CG_WRITE_BODY
    LXI H, R_RT_FIO_ENDOUT_CHK
    JMP EMIT_CALL

CG_WRITE_BODY:
    CALL C_SKIP_SP
    ORA A
    JZ .CWR_CR
    CPI ':'
    JZ .CWR_CR
    CPI TOK_ELSE
    JZ .CWR_CR
.CWR_L:
    CALL CG_EXPR
    CPI TY_STR
    JZ .CWR_S
    CPI TY_INT
    JZ .CWR_I
    LXI H, R_RT_WR_FLT
    CALL EMIT_CALL
    JMP .CWR_SEP
.CWR_I:
    LXI H, R_RT_WR_INT
    CALL EMIT_CALL
    JMP .CWR_SEP
.CWR_S:
    LXI H, R_RT_WR_STR
    CALL EMIT_CALL
.CWR_SEP:
    CALL C_SKIP_SP
    CPI ','
    JZ .CWR_NX
    CPI ';'
    JNZ .CWR_CR
.CWR_NX:
    INX H
    SHLD C_TXTPTR
    LXI H, R_RT_WR_COMMA
    CALL EMIT_CALL
    JMP .CWR_L
.CWR_CR:
    LXI H, R_RT_CRLF
    JMP EMIT_CALL

; MID$(s$, start [, len]) = expr$
CG_MID_ASSIGN:
    CALL C_EXPECT_LP
    CALL CG_LVALUE_ADDR         ; HL = target slot addr, A = type
    CPI TY_STR
    JNZ CERR_TYPE
    MVI A, 0E5H                 ; PUSH H (target slot)
    CALL EMIT_B
    CALL C_EXPECT_COMMA
    CALL CG_INT                 ; HL = start
    MVI A, 0E5H                 ; PUSH H (start in L)
    CALL EMIT_B
    CALL C_SKIP_SP
    CPI ','
    JNZ .CMA_DEF
    INX H
    SHLD C_TXTPTR
    CALL CG_INT                 ; HL = max_len
    JMP .CMA_RP
.CMA_DEF:
    LXI H, 255
    CALL EMIT_LXI_H
.CMA_RP:
    MVI A, 0E5H                 ; PUSH H (max_len in L)
    CALL EMIT_B
    CALL C_EXPECT_RP
    MVI B, '='
    CALL C_EXPECT
    CALL CG_STR_REQ             ; HL = src desc
    ; Move HL -> BC, pop max_len -> E, pop start -> D, pop target_slot -> HL
    MVI A, 44H                  ; MOV B, H
    CALL EMIT_B
    MVI A, 4DH                  ; MOV C, L
    CALL EMIT_B
    MVI A, 0D1H                 ; POP D (E = max_len)
    CALL EMIT_B
    MVI A, 0E1H                 ; POP H (L = start)
    CALL EMIT_B
    MVI A, 55H                  ; MOV D, L (D = start, E = max_len!)
    CALL EMIT_B
    MVI A, 0E1H                 ; POP H (target slot)
    CALL EMIT_B
    LXI H, R_RT_MID_ASSIGN_CHK
    JMP EMIT_CALL

; LSET / RSET s$ = expr$
CG_LSET:
    LXI H, R_RT_LSET_CHK
    JMP CG_LRSET_COMMON
CG_RSET:
    LXI H, R_RT_RSET_CHK
CG_LRSET_COMMON:
    PUSH H                      ; Save runtime helper addr
    CALL CG_LVALUE_ADDR
    CPI TY_STR
    JNZ CERR_TYPE
    MVI A, 0E5H                 ; PUSH H (target slot)
    CALL EMIT_B
    MVI B, '='
    CALL C_EXPECT
    CALL CG_STR_REQ             ; HL = src desc
    MVI A, 0EBH                 ; XCHG (DE = src desc)
    CALL EMIT_B
    MVI A, 0E1H                 ; POP H (target slot)
    CALL EMIT_B
    POP H                       ; Runtime helper addr
    JMP EMIT_CALL

; OPTION BASE 0|1
CG_OPTION:
    CALL C_SKIP_SP
    CPI TOK_BASE
    JNZ CERR_SYN
    INX H
    SHLD C_TXTPTR
    CALL CG_INT
    LXI H, R_RT_SET_OPT_BASE
    JMP EMIT_CALL

; TRON / TROFF
CG_TRON:
    MVI A, 1
    STA C_HOOKS_ON              ; Enable 5-byte line hooks on subsequent lines!
    MVI A, 3EH                  ; MVI A, 1
    CALL EMIT_B
    MVI A, 1
    CALL EMIT_B
    MVI A, 32H                  ; STA R_RT_TRACE_ON
    CALL EMIT_B
    LXI H, R_RT_TRACE_ON
    JMP EMIT_W

CG_TROFF:
    MVI A, 0AFH                 ; XRA A
    CALL EMIT_B
    MVI A, 32H                  ; STA R_RT_TRACE_ON
    CALL EMIT_B
    LXI H, R_RT_TRACE_ON
    JMP EMIT_W

; WAIT port, mask [, xor]
CG_WAIT:
    CALL CG_INT                 ; port
    MVI A, 0E5H                 ; PUSH H
    CALL EMIT_B
    CALL C_EXPECT_COMMA
    CALL CG_INT                 ; mask
    MVI A, 0E5H                 ; PUSH H
    CALL EMIT_B
    CALL C_SKIP_SP
    CPI ','
    JNZ .CW_Z
    INX H
    SHLD C_TXTPTR
    CALL CG_INT                 ; xor
    JMP .CW_GO
.CW_Z:
    LXI H, 0
    CALL EMIT_LXI_H
.CW_GO:
    ; L = xor -> E; POP H -> D = L (mask); POP B -> C = port
    MVI A, 5DH                  ; MOV E, L
    CALL EMIT_B
    MVI A, 0E1H                 ; POP H
    CALL EMIT_B
    MVI A, 55H                  ; MOV D, L
    CALL EMIT_B
    MVI A, 0C1H                 ; POP B
    CALL EMIT_B
    LXI H, R_RT_WAIT_PORT
    JMP EMIT_CALL

; ON ERROR GOTO line
CG_ON_ERROR:
    INX H
    SHLD C_TXTPTR               ; Consume TOK_ERROR
    MVI A, 1
    STA C_HOOKS_ON              ; Enable line hooks for ERL / RESUME!
    CALL C_SKIP_SP
    CPI TOK_GOTO
    JNZ CERR_SYN
    INX H
    SHLD C_TXTPTR
    CALL C_PARSE_LINENUM        ; HL = line number (0 = disable)
    MOV A, H
    ORA L
    JZ .COE_Z
    MVI A, 21H                  ; LXI H, target_line_addr (relocatable!)
    CALL C_EMIT_LINE_OP
    JMP .COE_SET
.COE_Z:
    CALL EMIT_LXI_H
.COE_SET:
    LXI H, R_RT_ON_ERR_SET
    JMP EMIT_CALL

; ERROR n
CG_ERROR:
    CALL CG_INT
    LXI H, R_RT_ERROR_STMT
    JMP EMIT_CALL

; RESUME [0 | NEXT | line]
CG_RESUME:
    CALL C_SKIP_SP
    ORA A
    JZ .CR_SAME
    CPI ':'
    JZ .CR_SAME
    CPI TOK_ELSE
    JZ .CR_SAME
    CPI TOK_NEXT
    JZ .CR_NEXT
    CALL C_PARSE_LINENUM
    MOV A, H
    ORA L
    JZ .CR_SAME
    MVI A, 21H                  ; LXI H, target_line_addr
    CALL C_EMIT_LINE_OP
    MVI A, 3EH                  ; MVI A, 2
    CALL EMIT_B
    MVI A, 2
    CALL EMIT_B
    LXI H, R_RT_RESUME_DO
    JMP EMIT_JMP
.CR_SAME:
    MVI A, 0AFH                 ; XRA A (A = 0)
    CALL EMIT_B
    LXI H, R_RT_RESUME_DO
    JMP EMIT_JMP
.CR_NEXT:
    INX H
    SHLD C_TXTPTR
    MVI A, 3EH                  ; MVI A, 1
    CALL EMIT_B
    MVI A, 1
    CALL EMIT_B
    LXI H, R_RT_RESUME_DO
    JMP EMIT_JMP

; DEF USR[0..9] = addr
CG_DEF:
    CALL C_SKIP_SP
    CPI TOK_USR
    JNZ CERR_SYN
    INX H
    SHLD C_TXTPTR
    MOV A, M
    MVI B, 0
    CALL IS_DIGIT
    JNC .CDU_EQ
    SUI '0'
    MOV B, A
    INX H
    SHLD C_TXTPTR
.CDU_EQ:
    PUSH B
    MVI B, '='
    CALL C_EXPECT
    CALL CG_INT                 ; HL = address
    POP B
    MVI A, 3EH                  ; MVI A, digit
    CALL EMIT_B
    MOV A, B
    CALL EMIT_B
    LXI H, R_RT_DEF_USR_SET
    JMP EMIT_CALL

; CALL var [(arg1, arg2, ...)]
CG_CALL:
    CALL C_PARSE_IDENT
    JNC CERR_SYN
    XRA A
    CALL C_FIND_OR_ADD_SYM      ; HL = var_off, A = type
    PUSH H
    PUSH PSW
    ; Emit load of target address into HL -> PUSH H
    POP PSW
    POP H
    CPI TY_INT
    JZ .CCL_I
    CPI TY_FLT
    JNZ CERR_TYPE
    MVI A, 21H                  ; LXI H, var_addr
    CALL EMIT_VAR_OP
    LXI H, R_RT_FLDF
    CALL EMIT_CALL
    LXI H, R_RT_FTOI
    CALL EMIT_CALL
    JMP .CCL_PSH
.CCL_I:
    MVI A, 2AH                  ; LHLD var_addr
    CALL EMIT_VAR_OP
.CCL_PSH:
    MVI A, 0E5H                 ; PUSH H (target addr)
    CALL EMIT_B
    MVI B, 0                    ; B = arg count
    CALL C_SKIP_SP
    CPI '('
    JNZ .CCL_GO
    INX H
    SHLD C_TXTPTR
.CCL_AL:
    PUSH B
    CALL CG_LVALUE_ADDR         ; HL = arg pointer at runtime!
    POP B
    ; Emit: SHLD (R_RT_CALL_ARGS + 2*B)
    PUSH B
    MVI A, 22H                  ; SHLD addr
    CALL EMIT_B
    MOV A, B
    ADD A
    MOV E, A
    MVI D, 0
    LXI H, R_RT_CALL_ARGS
    DAD D
    CALL EMIT_W
    POP B
    INR B
    CALL C_SKIP_SP
    CPI ','
    JNZ .CCL_RP
    INX H
    SHLD C_TXTPTR
    MOV A, B
    CPI 12
    JC .CCL_AL
    JMP CERR_MEM
.CCL_RP:
    PUSH B
    CALL C_EXPECT_RP
    POP B
.CCL_GO:
    ; POP H (target addr), MVI A, count, CALL R_RT_CALL_SUB
    MVI A, 0E1H                 ; POP H
    CALL EMIT_B
    MVI A, 3EH                  ; MVI A, count
    CALL EMIT_B
    MOV A, B
    CALL EMIT_B
    LXI H, R_RT_CALL_SUB
    JMP EMIT_CALL

; NULL n
CG_NULL:
    CALL CG_INT
    LXI H, R_RT_SET_NULL
    JMP EMIT_CALL

; NAME old$ AS new$
CG_NAME:
    CALL CG_STR_REQ             ; HL = old desc
    LXI H, R_RT_SCOPY
    CALL EMIT_CALL
    MVI A, 0E5H                 ; PUSH H (old desc copy)
    CALL EMIT_B
    CALL C_SKIP_SP
    CPI TOK_EXT_PREFIX
    JNZ CERR_SYN
    INX H
    MOV A, M
    CPI XTOK_AS
    JNZ CERR_SYN
    INX H
    SHLD C_TXTPTR
    CALL CG_STR_REQ             ; HL = new desc
    MVI A, 0D1H                 ; POP D (old desc)
    CALL EMIT_B
    LXI H, R_RT_NAME_CHK
    JMP EMIT_CALL

; RESET
CG_RESET:
    LXI H, R_RT_RESET_ALL
    JMP EMIT_CALL

; KILL filename$
CG_KILL:
    CALL CG_STR_REQ
    LXI H, R_RT_FIO_KILL_CHK
    JMP EMIT_CALL

; ============================================================================
; Compiled Disk Data File I/O Statements:
;   OPEN, CLOSE, INPUT#, LINE INPUT#, FIELD, GET, PUT
; ============================================================================

; Helper: Parse optional '#' then compile int16 filenum in HL
CG_PARSE_FILENUM:
    CALL C_SKIP_SP
    CPI '#'
    JNZ CG_INT
    INX H
    SHLD C_TXTPTR
    JMP CG_INT

; OPEN mode$, [#]filenum, filename$ [, reclen]
CG_OPEN:
    CALL CG_STR_REQ
    LXI H, R_RT_FIO_MODE_CHAR
    CALL EMIT_CALL
    MVI A, 0E5H                 ; PUSH H (mode char)
    CALL EMIT_B
    CALL C_EXPECT_COMMA
    CALL CG_PARSE_FILENUM
    MVI A, 0E5H                 ; PUSH H (filenum)
    CALL EMIT_B
    CALL C_EXPECT_COMMA
    CALL CG_STR_REQ
    MVI A, 0E5H                 ; PUSH H (filename desc)
    CALL EMIT_B
    CALL C_SKIP_SP
    CPI ','
    JNZ .DEF_RL
    INX H
    SHLD C_TXTPTR
    CALL CG_INT                 ; HL = reclen
    JMP .DO_OP
.DEF_RL:
    MVI A, 21H                  ; LXI H, 128
    CALL EMIT_B
    LXI H, 128
    CALL EMIT_W
.DO_OP:
    LXI H, R_RT_FIO_OPEN_CHK
    JMP EMIT_CALL

; CLOSE [[#]n [, [#]m ...]]
CG_CLOSE:
    CALL C_SKIP_SP
    ORA A
    JZ .CL_ALL
    CPI ':'
    JZ .CL_ALL
    CPI TOK_ELSE
    JZ .CL_ALL
.CL_LOOP:
    CALL CG_PARSE_FILENUM
    LXI H, R_RT_FIO_CLOSE_CHK
    CALL EMIT_CALL
    CALL C_SKIP_SP
    CPI ','
    RNZ
    INX H
    SHLD C_TXTPTR
    JMP .CL_LOOP
.CL_ALL:
    LXI H, R_RT_FIO_CLOSE_ALL
    JMP EMIT_CALL

; INPUT #filenum, var1 [, var2 ...]
CG_INPUT_FILE:
    INX H
    SHLD C_TXTPTR
    CALL CG_INT                 ; HL = filenum
    CALL C_EXPECT_COMMA
    LXI H, R_RT_FIO_PREPIN_CHK
    CALL EMIT_CALL
.IF_LOOP:
    CALL CG_LVALUE_ADDR         ; HL = target slot addr, A = type
    PUSH PSW
    MVI A, 0E5H                 ; PUSH H (target addr)
    CALL EMIT_B
    POP PSW
    CPI TY_INT
    JZ .IF_I
    CPI TY_FLT
    JZ .IF_F
    ; TY_STR: RT_FIO_IN_STR already returns heap-copied desc -> RT_FMOV4 directly!
    LXI H, R_RT_FIO_IN_STR
    CALL EMIT_CALL
    MVI A, 0D1H                 ; POP D (target addr)
    CALL EMIT_B
    LXI H, R_RT_FMOV4
    CALL EMIT_CALL
    JMP .IF_NEXT
.IF_I:
    LXI H, R_RT_FIO_IN_INT
    CALL EMIT_CALL
    MVI A, 0D1H                 ; POP D (target addr)
    CALL EMIT_B
    MVI A, 0EBH                 ; XCHG (DE = val, HL = addr)
    CALL EMIT_B
    MVI A, 73H                  ; MOV M, E
    CALL EMIT_B
    MVI A, 23H                  ; INX H
    CALL EMIT_B
    MVI A, 72H                  ; MOV M, D
    CALL EMIT_B
    JMP .IF_NEXT
.IF_F:
    LXI H, R_RT_FIO_IN_FLT
    CALL EMIT_CALL
    MVI A, 0E1H                 ; POP H (target addr)
    CALL EMIT_B
    LXI H, R_RT_FSTF
    CALL EMIT_CALL
.IF_NEXT:
    CALL C_SKIP_SP
    CPI ','
    RNZ
    INX H
    SHLD C_TXTPTR
    JMP .IF_LOOP

; LINE INPUT #filenum, strvar$
CG_LINE_INPUT_FILE:
    INX H
    SHLD C_TXTPTR
    CALL CG_INT                 ; HL = filenum
    CALL C_EXPECT_COMMA
    LXI H, R_RT_FIO_PREPIN_CHK
    CALL EMIT_CALL
    CALL CG_LVALUE_ADDR         ; HL = target str slot addr, A = type
    CPI TY_STR
    JNZ CERR_TYPE
    MVI A, 0E5H                 ; PUSH H (target addr)
    CALL EMIT_B
    LXI H, R_RT_FIO_LINE_IN
    CALL EMIT_CALL
    MVI A, 0D1H                 ; POP D (target addr)
    CALL EMIT_B
    LXI H, R_RT_FMOV4
    JMP EMIT_CALL

; FIELD [#]filenum, w1 AS s1$ [, w2 AS s2$ ...]
CG_FIELD:
    CALL CG_PARSE_FILENUM
    CALL C_EXPECT_COMMA
    LXI H, R_RT_FIO_FSTART_CHK
    CALL EMIT_CALL
.FD_LOOP:
    CALL CG_INT                 ; HL = width
    MVI A, 0E5H                 ; PUSH H (width)
    CALL EMIT_B
    CALL C_SKIP_SP
    CPI TOK_EXT_PREFIX
    JNZ CERR_SYN
    INX H
    MOV A, M
    CPI XTOK_AS
    JNZ CERR_SYN
    INX H
    SHLD C_TXTPTR
    CALL CG_LVALUE_ADDR         ; HL = str var slot addr, A = type
    CPI TY_STR
    JNZ CERR_TYPE
    MVI A, 0D1H                 ; POP D (width)
    CALL EMIT_B
    LXI H, R_RT_FIO_FBIND_CHK
    CALL EMIT_CALL
    CALL C_SKIP_SP
    CPI ','
    RNZ
    INX H
    SHLD C_TXTPTR
    JMP .FD_LOOP

; GET (x1,y1)-(x2,y2), arr  |  GET [#]filenum [, recnum]
CG_GET:
    CALL C_SKIP_SP
    CPI '('
    JZ CG_GFX_GET
    XRA A
    JMP CG_GP_COMMON
; PUT (x,y), arr [, PSET|PRESET|AND|OR|XOR]  |  PUT [#]filenum [, recnum]
CG_PUT:
    CALL C_SKIP_SP
    CPI '('
    JZ CG_GFX_PUT
    MVI A, 1
CG_GP_COMMON:
    STA .GP_IS_PUT
    CALL CG_PARSE_FILENUM
    MVI A, 0E5H                 ; PUSH H (filenum)
    CALL EMIT_B
    CALL C_SKIP_SP
    CPI ','
    JNZ .GP_NEXT
    INX H
    SHLD C_TXTPTR
    CALL CG_INT                 ; HL = recnum
    MVI A, 0EBH                 ; XCHG (DE = recnum)
    CALL EMIT_B
    LXI H, R_RT_FIO_CHK_REC
    CALL EMIT_CALL
    JMP .GP_GO
.GP_NEXT:
    MVI A, 11H                  ; LXI D, 0 (next sequential record)
    CALL EMIT_B
    LXI H, 0
    CALL EMIT_W
.GP_GO:
    MVI A, 0E1H                 ; POP H (filenum), DE = recnum
    CALL EMIT_B
    LDA .GP_IS_PUT
    ORA A
    JNZ .GP_PUT
    LXI H, R_RT_FIO_GET_CHK
    JMP EMIT_CALL
.GP_PUT:
    LXI H, R_RT_FIO_PUT_CHK
    JMP EMIT_CALL
.GP_IS_PUT: DB 0

; Helper: Compile numeric array target (bare S% or indexed S%(i)) -> buffer addr in HL
CG_GFX_ARRAY:
    CALL C_PARSE_IDENT
    JNC CERR_SYN
    LDA C_ID_TYPE
    CPI TY_STR
    JZ CERR_TYPE
    CALL C_SKIP_SP
    CPI '('
    JZ CG_ARRAY_ADDR            ; Indexed S%(i) -> emits element addr in HL!
    ; Bare array name S% -> LXI H, hdr_addr / MVI A, esz / CALL R_RT_ARR_BASE
    MVI A, 80H
    CALL C_FIND_OR_ADD_SYM      ; HL = hdr_off, A = elem_type
    MVI B, 4
    CPI TY_INT
    JNZ .CGA_E
    MVI B, 2
.CGA_E:
    PUSH B
    MVI A, 21H                  ; LXI H, hdr_addr
    CALL EMIT_VAR_OP
    POP B
    MVI A, 3EH                  ; MVI A, elem_size
    CALL EMIT_B
    MOV A, B
    CALL EMIT_B
    LXI H, R_RT_ARR_BASE
    JMP EMIT_CALL

; Graphics GET (x1, y1)-(x2, y2), array
CG_GFX_GET:
    CALL CG_XY                  ; DE = X1, HL = Y1
    MVI A, 22H                  ; SHLD R_GFX_Y1
    CALL EMIT_B
    LXI H, R_GFX_Y1
    CALL EMIT_W
    MVI A, 0EBH                 ; XCHG (HL = X1)
    CALL EMIT_B
    MVI A, 22H                  ; SHLD R_GFX_X1
    CALL EMIT_B
    LXI H, R_GFX_X1
    CALL EMIT_W
    MVI B, '-'
    CALL C_EXPECT
    CALL CG_XY                  ; DE = X2, HL = Y2
    MVI A, 22H                  ; SHLD R_GFX_Y2
    CALL EMIT_B
    LXI H, R_GFX_Y2
    CALL EMIT_W
    MVI A, 0EBH                 ; XCHG (HL = X2)
    CALL EMIT_B
    MVI A, 22H                  ; SHLD R_GFX_X2
    CALL EMIT_B
    LXI H, R_GFX_X2
    CALL EMIT_W
    CALL C_EXPECT_COMMA
    CALL CG_GFX_ARRAY           ; HL = buffer addr
    LXI H, R_RT_GGET
    JMP EMIT_CALL

; Graphics PUT (x, y), array [, PSET|PRESET|AND|OR|XOR]
CG_GFX_PUT:
    CALL CG_XY                  ; DE = X1, HL = Y1
    MVI A, 22H                  ; SHLD R_GFX_Y1
    CALL EMIT_B
    LXI H, R_GFX_Y1
    CALL EMIT_W
    MVI A, 0EBH                 ; XCHG (HL = X1)
    CALL EMIT_B
    MVI A, 22H                  ; SHLD R_GFX_X1
    CALL EMIT_B
    LXI H, R_GFX_X1
    CALL EMIT_W
    CALL C_EXPECT_COMMA
    CALL CG_GFX_ARRAY           ; HL = buffer addr
    MVI B, 0                    ; Default action = 0 (XOR)
    CALL C_SKIP_SP
    CPI ','
    JNZ .CGP_EMIT
    INX H
    SHLD C_TXTPTR
    CALL C_SKIP_SP
    MVI B, 0
    CPI TOK_XOR
    JZ .CGP_ADV
    INR B                       ; 1 = PSET
    CPI TOK_PSET
    JZ .CGP_ADV
    INR B                       ; 2 = PRESET
    CPI TOK_PRESET
    JZ .CGP_ADV
    INR B                       ; 3 = AND
    CPI TOK_AND
    JZ .CGP_ADV
    INR B                       ; 4 = OR
    CPI TOK_OR
    JNZ CERR_SYN
.CGP_ADV:
    INX H
    SHLD C_TXTPTR
.CGP_EMIT:
    MVI A, 3EH                  ; MVI A, action
    CALL EMIT_B
    MOV A, B
    CALL EMIT_B
    LXI H, R_RT_GPUT
    JMP EMIT_CALL
