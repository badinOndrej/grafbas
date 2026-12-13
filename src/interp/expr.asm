; ============================================================================
; GRAFBAS Recursive-Descent Expression Evaluator (MBASIC-80 Compatible)
;
; Result Convention:
;   VAL_TYPE = TY_INT (0) -> signed 16-bit integer in HL (also stored in IVAL)
;   VAL_TYPE = TY_FLT (1) -> 32-bit MBF float in FAC
;   VAL_TYPE = TY_STR (2) -> pointer to 4-byte string descriptor in HL (also SVAL)
; ============================================================================

VAL_TYPE:       DB 0
IVAL:           DW 0
SVAL:           DW 0

; ----------------------------------------------------------------------------
; Helper: Skip spaces at TXTPTR, returns A = current byte, HL = TXTPTR
; ----------------------------------------------------------------------------
SKIP_SP:
    LHLD TXTPTR
.L:
    MOV A, M
    CPI ' '
    JNZ .DONE
    INX H
    JMP .L
.DONE:
    SHLD TXTPTR
    RET

; ----------------------------------------------------------------------------
; EVAL_EXPR: Evaluate general expression -> VAL_TYPE, HL/FAC
; ----------------------------------------------------------------------------
EVAL_EXPR:
    JMP EXPR_IMP

; ----------------------------------------------------------------------------
; EVAL_INT: Evaluate expression and coerce to signed 16-bit integer in HL
; ----------------------------------------------------------------------------
EVAL_INT:
    CALL EVAL_EXPR
    LDA VAL_TYPE
    CPI TY_INT
    JZ .IS_INT
    CPI TY_FLT
    JNZ ERR_TM                  ; Type mismatch
    CALL RT_FTOI
    JC ERR_OV
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    RET
.IS_INT:
    LHLD IVAL
    RET

; ----------------------------------------------------------------------------
; EVAL_FLT: Evaluate expression and coerce to MBF32 in FAC
; ----------------------------------------------------------------------------
EVAL_FLT:
    CALL EVAL_EXPR
    LDA VAL_TYPE
    CPI TY_FLT
    RZ
    CPI TY_INT
    JNZ ERR_TM
    LHLD IVAL
    CALL RT_ITOF
    MVI A, TY_FLT
    STA VAL_TYPE
    RET

; ----------------------------------------------------------------------------
; EVAL_STR: Evaluate expression and require string -> descriptor in HL
; ----------------------------------------------------------------------------
EVAL_STR:
    CALL EVAL_EXPR
    LDA VAL_TYPE
    CPI TY_STR
    JNZ ERR_TM
    LHLD SVAL
    RET

; ----------------------------------------------------------------------------
; Push/Pop current expression value (5 bytes: type + 4 bytes) onto CPU stack
; ----------------------------------------------------------------------------
PUSH_VAL:
    POP B                       ; Return addr in BC
    LDA VAL_TYPE
    CPI TY_FLT
    JZ .PF
    CPI TY_STR
    JZ .PS
    ; TY_INT
    LHLD IVAL
    PUSH H
    LXI H, 0
    PUSH H
    MVI A, TY_INT
    PUSH PSW
    PUSH B
    RET
.PF:
    LHLD FAC
    PUSH H
    LHLD FAC+2
    PUSH H
    MVI A, TY_FLT
    PUSH PSW
    PUSH B
    RET
.PS:
    LHLD SVAL
    PUSH H
    LXI H, 0
    PUSH H
    MVI A, TY_STR
    PUSH PSW
    PUSH B
    RET

; Pop left value into:
;   A = left_type
;   if TY_INT: DE = left_int
;   if TY_FLT: FARG = left_flt
;   if TY_STR: DE = left_str_desc
POP_LEFT:
    POP B                       ; Return addr
    POP PSW                     ; A = left_type
    CPI TY_FLT
    JZ .LF
    POP H                       ; Discard high word
    POP D                       ; DE = int or str desc
    PUSH B
    RET
.LF:
    POP H
    SHLD FARG+2
    POP H
    SHLD FARG
    PUSH B
    RET

; ----------------------------------------------------------------------------
; Level 0a: IMP (bitwise/logical 16-bit implication: (NOT left) OR right)
; ----------------------------------------------------------------------------
EXPR_IMP:
    CALL EXPR_EQV
.LOOP:
    CALL SKIP_SP
    CPI TOK_IMP
    RNZ
    INX H
    SHLD TXTPTR
    CALL COERCE_CUR_INT
    PUSH H
    CALL EXPR_EQV
    CALL COERCE_CUR_INT
    POP D
    CALL RT_IIMP
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    JMP .LOOP

; ----------------------------------------------------------------------------
; Level 0b: EQV (bitwise/logical 16-bit equivalence: NOT (left XOR right))
; ----------------------------------------------------------------------------
EXPR_EQV:
    CALL EXPR_OR
.LOOP:
    CALL SKIP_SP
    CPI TOK_EQV
    RNZ
    INX H
    SHLD TXTPTR
    CALL COERCE_CUR_INT
    PUSH H
    CALL EXPR_OR
    CALL COERCE_CUR_INT
    POP D
    CALL RT_IEQV
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    JMP .LOOP

; ----------------------------------------------------------------------------
; Level 1: OR, XOR (bitwise/logical 16-bit integer)
; ----------------------------------------------------------------------------
EXPR_OR:
    CALL EXPR_AND
.LOOP:
    CALL SKIP_SP
    CPI TOK_OR
    JZ .DO_OR
    CPI TOK_XOR
    RNZ
    ; XOR
    INX H
    SHLD TXTPTR
    CALL COERCE_CUR_INT
    PUSH H
    CALL EXPR_AND
    CALL COERCE_CUR_INT
    POP D
    MOV A, E
    XRA L
    MOV L, A
    MOV A, D
    XRA H
    MOV H, A
    JMP .STORE_I
.DO_OR:
    INX H
    SHLD TXTPTR
    CALL COERCE_CUR_INT
    PUSH H
    CALL EXPR_AND
    CALL COERCE_CUR_INT
    POP D
    MOV A, E
    ORA L
    MOV L, A
    MOV A, D
    ORA H
    MOV H, A
.STORE_I:
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    JMP .LOOP

; ----------------------------------------------------------------------------
; Level 2: AND (bitwise/logical 16-bit integer)
; ----------------------------------------------------------------------------
EXPR_AND:
    CALL EXPR_NOT
.LOOP:
    CALL SKIP_SP
    CPI TOK_AND
    RNZ
    INX H
    SHLD TXTPTR
    CALL COERCE_CUR_INT
    PUSH H
    CALL EXPR_NOT
    CALL COERCE_CUR_INT
    POP D
    MOV A, E
    ANA L
    MOV L, A
    MOV A, D
    ANA H
    MOV H, A
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    JMP .LOOP

; ----------------------------------------------------------------------------
; Level 3: NOT (bitwise 16-bit complement)
; ----------------------------------------------------------------------------
EXPR_NOT:
    CALL SKIP_SP
    CPI TOK_NOT
    JNZ EXPR_REL
    INX H
    SHLD TXTPTR
    CALL EXPR_NOT
    CALL COERCE_CUR_INT
    MOV A, L
    CMA
    MOV L, A
    MOV A, H
    CMA
    MOV H, A
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    RET

; Coerce current evaluated value to int16 in HL
COERCE_CUR_INT:
    LDA VAL_TYPE
    CPI TY_INT
    JZ .I
    CPI TY_FLT
    JNZ ERR_TM
    CALL RT_FTOI
    JC ERR_OV
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    RET
.I:
    LHLD IVAL
    RET

; ----------------------------------------------------------------------------
; Level 4: Relational (=, <>, <, >, <=, >=) -> returns -1 (TRUE) or 0 (FALSE)
; Bitmask of accepted outcomes: bit 0 = '<', bit 1 = '=', bit 2 = '>'
; ----------------------------------------------------------------------------
EXPR_REL:
    CALL EXPR_ADD
.LOOP:
    CALL SKIP_SP
    MVI B, 0
    CPI '<'
    JZ .OP_LT
    CPI '='
    JZ .OP_EQ
    CPI '>'
    JZ .OP_GT
    RET
.OP_LT:
    MVI B, 1                    ; '<'
    INX H
    MOV A, M
    CPI '='
    JNZ .LT_GT
    MVI B, 3                    ; '<='
    INX H
    JMP .GOT_OP
.LT_GT:
    CPI '>'
    JNZ .GOT_OP
    MVI B, 5                    ; '<>'
    INX H
    JMP .GOT_OP
.OP_EQ:
    MVI B, 2                    ; '='
    INX H
    JMP .GOT_OP
.OP_GT:
    MVI B, 4                    ; '>'
    INX H
    MOV A, M
    CPI '='
    JNZ .GOT_OP
    MVI B, 6                    ; '>='
    INX H
.GOT_OP:
    SHLD TXTPTR
    PUSH B                      ; Save relop mask in B
    CALL PUSH_VAL
    CALL EXPR_ADD
    CALL POP_LEFT               ; A = left_type, DE/FARG = left
    POP B                       ; B = relop mask
    ; Check string vs numeric
    CPI TY_STR
    JZ .CMP_STR
    MOV C, A                    ; C = left_type (0=INT, 1=FLT)
    LDA VAL_TYPE
    CPI TY_STR
    JZ ERR_TM
    ; If both INT -> fast RT_ICMP!
    ORA C
    JNZ .CMP_FLT
    ; Both INT: DE = left, HL = right
    LHLD IVAL
    CALL RT_ICMP
    JMP .EVAL_MASK
.CMP_FLT:
    ; Promote whichever side is INT to FLT
    MOV A, C
    CPI TY_INT
    JNZ .L_IS_FLT
    ; Left was INT in DE; right is FLT in FAC -> push FAC, convert DE -> FARG, pop FAC
    PUSH B
    CALL RT_FPUSH
    XCHG
    CALL RT_ITOF
    CALL RT_FMOV_FA
    CALL RT_FPOP_F
    POP B
    JMP .DO_FCMP
.L_IS_FLT:
    LDA VAL_TYPE
    CPI TY_INT
    JNZ .DO_FCMP
    ; Right is INT -> convert to FAC (preserving FARG!)
    PUSH B
    LHLD IVAL
    CALL RT_ITOF
    POP B
.DO_FCMP:
    PUSH B
    CALL RT_FCMP
    POP B
    JMP .EVAL_MASK
.CMP_STR:
    LDA VAL_TYPE
    CPI TY_STR
    JNZ ERR_TM
    LHLD SVAL
    PUSH B
    CALL RT_SCMP
    POP B
.EVAL_MASK:
    ; Flags: Z=1 -> eq (bit 1), CY=1 -> lt (bit 0), else gt (bit 2)
    JZ .IS_EQ
    JC .IS_LT
    MVI A, 4
    JMP .TEST_M
.IS_EQ:
    MVI A, 2
    JMP .TEST_M
.IS_LT:
    MVI A, 1
.TEST_M:
    ANA B
    LXI H, 0
    JZ .SET_RES
    LXI H, 0FFFFH               ; -1 = TRUE
.SET_RES:
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    JMP .LOOP

; ----------------------------------------------------------------------------
; Level 5: Addition (+, -) and String Concatenation (+)
; ----------------------------------------------------------------------------
EXPR_ADD:
    CALL EXPR_MOD
.LOOP:
    CALL SKIP_SP
    CPI '+'
    JZ .DO_ADD
    CPI '-'
    RNZ
    ; Subtraction
    INX H
    SHLD TXTPTR
    CALL PUSH_VAL
    CALL EXPR_MOD
    CALL POP_LEFT
    CPI TY_STR
    JZ ERR_TM
    MOV C, A
    LDA VAL_TYPE
    CPI TY_STR
    JZ ERR_TM
    ORA C
    JNZ .FSUB
    ; Both INT: HL = DE - IVAL (promote to float if overflow? Keep fast int16!)
    LHLD IVAL
    CALL RT_ISUB
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    JMP .LOOP
.FSUB:
    CALL PROMOTE_BOTH_FLT
    CALL RT_FSUB
    JC ERR_OV
    MVI A, TY_FLT
    STA VAL_TYPE
    JMP .LOOP

.DO_ADD:
    INX H
    SHLD TXTPTR
    CALL PUSH_VAL
    CALL EXPR_MOD
    CALL POP_LEFT
    CPI TY_STR
    JZ .STR_CAT
    MOV C, A
    LDA VAL_TYPE
    CPI TY_STR
    JZ ERR_TM
    ORA C
    JNZ .FADD
    ; Both INT: DE + IVAL
    LHLD IVAL
    DAD D
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    JMP .LOOP
.FADD:
    CALL PROMOTE_BOTH_FLT
    CALL RT_FADD
    JC ERR_OV
    MVI A, TY_FLT
    STA VAL_TYPE
    JMP .LOOP
.STR_CAT:
    LDA VAL_TYPE
    CPI TY_STR
    JNZ ERR_TM
    LHLD SVAL
    CALL RT_SCAT                ; DE + HL -> HL
    JC ERR_ST
    SHLD SVAL
    MVI A, TY_STR
    STA VAL_TYPE
    JMP .LOOP

; Helper: Given left_type in C (0=INT in DE, 1=FLT in FARG) and right in VAL_TYPE (IVAL/FAC),
; ensure FARG = left float, FAC = right float.
PROMOTE_BOTH_FLT:
    MOV A, C
    CPI TY_INT
    JNZ .CHK_R
    ; Left is INT in DE, right is FLT in FAC
    CALL RT_FPUSH
    XCHG
    CALL RT_ITOF
    CALL RT_FMOV_FA
    CALL RT_FPOP_F
    RET
.CHK_R:
    LDA VAL_TYPE
    CPI TY_INT
    RNZ
    LHLD IVAL
    JMP RT_ITOF

; ----------------------------------------------------------------------------
; Level 6: MOD (integer modulo)
; ----------------------------------------------------------------------------
EXPR_MOD:
    CALL EXPR_IDIV
.LOOP:
    CALL SKIP_SP
    CPI TOK_MOD
    RNZ
    INX H
    SHLD TXTPTR
    CALL COERCE_CUR_INT
    PUSH H
    CALL EXPR_IDIV
    CALL COERCE_CUR_INT
    POP D                       ; DE = left, HL = right
    CALL RT_IDIV
    JC ERR_DZ
    XCHG                        ; HL = remainder!
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    JMP .LOOP

; ----------------------------------------------------------------------------
; Level 7: Integer Division (\)
; ----------------------------------------------------------------------------
EXPR_IDIV:
    CALL EXPR_MUL
.LOOP:
    CALL SKIP_SP
    CPI 5CH                     ; '\' integer division
    RNZ
    INX H
    SHLD TXTPTR
    CALL COERCE_CUR_INT
    PUSH H
    CALL EXPR_MUL
    CALL COERCE_CUR_INT
    POP D
    CALL RT_IDIV
    JC ERR_DZ
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    JMP .LOOP

; ----------------------------------------------------------------------------
; Level 8: Multiply (*) and Float Division (/)
; ----------------------------------------------------------------------------
EXPR_MUL:
    CALL EXPR_UNARY
.LOOP:
    CALL SKIP_SP
    CPI '*'
    JZ .DO_MUL
    CPI '/'
    RNZ
    ; Float division (always promotes to MBF32, just like MBASIC-80!)
    INX H
    SHLD TXTPTR
    CALL PUSH_VAL
    CALL EXPR_UNARY
    CALL POP_LEFT
    CPI TY_STR
    JZ ERR_TM
    MOV C, A
    LDA VAL_TYPE
    CPI TY_STR
    JZ ERR_TM
    ; If both INT, convert both to FLT!
    MOV A, C
    CPI TY_INT
    JNZ .DIV_R
    ; Left is INT in DE
    LDA VAL_TYPE
    CPI TY_INT
    JNZ .DIV_L_ONLY
    ; Both INT: DE = left, IVAL = right -> FARG = float(left), FAC = float(right)
    XCHG
    CALL RT_ITOF                ; FAC = float(left)
    CALL RT_FMOV_FA             ; FARG = float(left)
    LHLD IVAL
    CALL RT_ITOF                ; FAC = float(right) (preserves FARG!)
    JMP .DO_FDIV
.DIV_L_ONLY:
    CALL PROMOTE_BOTH_FLT
    JMP .DO_FDIV
.DIV_R:
    CALL PROMOTE_BOTH_FLT
.DO_FDIV:
    CALL RT_FDIV
    JC ERR_DZ
    MVI A, TY_FLT
    STA VAL_TYPE
    JMP .LOOP

.DO_MUL:
    INX H
    SHLD TXTPTR
    CALL PUSH_VAL
    CALL EXPR_UNARY
    CALL POP_LEFT
    CPI TY_STR
    JZ ERR_TM
    MOV C, A
    LDA VAL_TYPE
    CPI TY_STR
    JZ ERR_TM
    ORA C
    JNZ .FMUL
    ; Both INT -> fast 16-bit multiply
    LHLD IVAL
    CALL RT_IMUL
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    JMP .LOOP
.FMUL:
    CALL PROMOTE_BOTH_FLT
    CALL RT_FMUL
    JC ERR_OV
    MVI A, TY_FLT
    STA VAL_TYPE
    JMP .LOOP

; ----------------------------------------------------------------------------
; Level 9: Unary +, -
; ----------------------------------------------------------------------------
EXPR_UNARY:
    CALL SKIP_SP
    CPI '+'
    JNZ .CHK_NEG
    INX H
    SHLD TXTPTR
    JMP EXPR_UNARY
.CHK_NEG:
    CPI '-'
    JNZ EXPR_POW
    INX H
    SHLD TXTPTR
    CALL EXPR_UNARY
    LDA VAL_TYPE
    CPI TY_INT
    JZ .NEG_I
    CPI TY_FLT
    JNZ ERR_TM
    JMP RT_FNEG
.NEG_I:
    LHLD IVAL
    CALL RT_INEG
    SHLD IVAL
    RET

; ----------------------------------------------------------------------------
; Level 10: Exponentiation (^) - right-associative, float
; ----------------------------------------------------------------------------
EXPR_POW:
    CALL EXPR_ATOM
    CALL SKIP_SP
    CPI '^'
    RNZ
    INX H
    SHLD TXTPTR
    ; Coerce base to float and push
    LDA VAL_TYPE
    CPI TY_STR
    JZ ERR_TM
    CPI TY_INT
    JNZ .BASE_F
    LHLD IVAL
    CALL RT_ITOF
.BASE_F:
    CALL RT_FPUSH
    CALL EXPR_UNARY             ; Right-associative (allows 2^-3!)
    LDA VAL_TYPE
    CPI TY_STR
    JZ ERR_TM
    CPI TY_INT
    JNZ .EXP_F
    LHLD IVAL
    CALL RT_ITOF
.EXP_F:
    CALL RT_FPOP_A              ; FARG = base, FAC = exp
    CALL RT_FPOW
    JC ERR_OV
    MVI A, TY_FLT
    STA VAL_TYPE
    RET

; ----------------------------------------------------------------------------
; Level 11: Atoms (literals, parentheses, variables, arrays, FN, functions)
; ----------------------------------------------------------------------------
EXPR_ATOM:
    CALL SKIP_SP
    ; Parenthesized subexpression
    CPI '('
    JNZ .CHK_STR
    INX H
    SHLD TXTPTR
    CALL EVAL_EXPR
    CALL SKIP_SP
    CPI ')'
    JNZ ERR_SN
    INX H
    SHLD TXTPTR
    RET
.CHK_STR:
    CPI '"'
    JNZ .CHK_HEX
    ; String literal "..."
    INX H
    PUSH H                      ; Start of string chars
    MVI B, 0
.STRL:
    MOV A, M
    ORA A
    JZ .STR_END
    CPI '"'
    JZ .STR_Q
    INX H
    INR B
    JMP .STRL
.STR_Q:
    INX H
.STR_END:
    SHLD TXTPTR
    POP H                       ; Start ptr
    MOV A, B                    ; Length
    CALL RT_SMK_LIT
    SHLD SVAL
    MVI A, TY_STR
    STA VAL_TYPE
    RET
.CHK_HEX:
    ; Hex (&Hxxxx) or Octal (&Oxxxx / &xxxx) literal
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
    JMP .HEX_DONE
.PARSE_HEX:
    INX H
    LXI D, 0
.HEXL:
    MOV A, M
    CALL RT_TOUPPER
    CPI '0'
    JC .HEX_DONE
    CPI '9' + 1
    JC .HDIG
    CPI 'A'
    JC .HEX_DONE
    CPI 'F' + 1
    JNC .HEX_DONE
    SUI 'A' - 10
    JMP .HADD
.HDIG:
    SUI '0'
.HADD:
    ; DE = DE * 16 + A
    XCHG
    DAD H
    DAD H
    DAD H
    DAD H
    ADD L
    MOV L, A
    XCHG
    INX H
    JMP .HEXL
.HEX_DONE:
    SHLD TXTPTR
    XCHG
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    RET
.CHK_NUM:
    ; Number literal: starts with digit '0'..'9' or '.'
    CPI '.'
    JZ .PARSE_FLT
    CALL IS_DIGIT
    JNC .CHK_FN
    ; Scan ahead to see if decimal point, 'E', '!', or > 32767 -> float, else fast int16!
    PUSH H
    LXI D, 0
    MVI B, 0                    ; B = overflow flag
.SCAN_INT:
    MOV A, M
    CPI '.'
    JZ .IS_FLT_NUM
    CALL RT_TOUPPER
    CPI 'E'
    JZ .IS_FLT_NUM
    CPI '!'
    JZ .IS_FLT_NUM
    CALL IS_DIGIT
    JNC .END_INT
    ; Accumulate DE = DE * 10 + digit (check overflow > 32767)
    SUI '0'
    MOV C, A
    ; Check if DE > 3276
    MOV A, D
    CPI 0CH
    JC .MUL10
    JNZ .INT_OVF
    MOV A, E
    CPI 0CCH                    ; 3276 = 0CCCH
    JC .MUL10
    JNZ .INT_OVF
    MOV A, C
    CPI 8
    JNC .INT_OVF
.MUL10:
    PUSH H
    MOV H, D
    MOV L, E
    DAD H                       ; *2
    DAD H                       ; *4
    DAD D                       ; *5
    DAD H                       ; *10
    MOV E, C
    MVI D, 0
    DAD D
    XCHG
    POP H
    INX H
    JMP .SCAN_INT
.INT_OVF:
    MVI B, 1
    INX H
    JMP .SCAN_INT
.END_INT:
    ; If explicit '%' suffix, skip it
    CPI '%'
    JNZ .CHK_BOVF
    INX H
    JMP .RET_INT
.CHK_BOVF:
    MOV A, B
    ORA A
    JNZ .IS_FLT_NUM
.RET_INT:
    POP B                       ; Discard saved start HL
    SHLD TXTPTR
    XCHG
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    RET
.IS_FLT_NUM:
    POP H                       ; Restore start of number
.PARSE_FLT:
    CALL RT_ATOF
    ; Skip optional '!' suffix
    MOV A, M
    CPI '!'
    JNZ .PF_ST
    INX H
.PF_ST:
    SHLD TXTPTR
    MVI A, TY_FLT
    STA VAL_TYPE
    RET

.CHK_FN:
    ; User-defined function FNx(arg)
    CPI TOK_FN
    JZ EVAL_USER_FN
    ; Extended 2-byte built-in functions [TOK_EXT_PREFIX (0FEH), XTOK_EOF/LOC/LOF]
    CPI TOK_EXT_PREFIX
    JZ EVAL_EXT_FN
    ; Built-in functions (TOK_FIRST_FN..TOK_LAST_FN)
    CPI TOK_FIRST_FN
    JC .CHK_VAR
    CPI TOK_LAST_FN + 1
    JC EVAL_BUILTIN_FN
.CHK_VAR:
    ; Variable or array element
    CALL GET_LVALUE             ; HL = slot ptr, A = type, B = 1 if 2B int array
    STA VAL_TYPE
    CPI TY_INT
    JZ .LD_I
    CPI TY_FLT
    JZ .LD_F
    ; TY_STR: HL points to 4-byte descriptor
    SHLD SVAL
    RET
.LD_I:
    MOV E, M
    INX H
    MOV D, M
    XCHG
    SHLD IVAL
    RET
.LD_F:
    JMP RT_FLDF

; ----------------------------------------------------------------------------
; EVAL_USER_FN: Evaluate FN<letter>(arg)
; ----------------------------------------------------------------------------
EVAL_USER_FN:
    INX H
    SHLD TXTPTR
    CALL SKIP_SP
    CALL IS_ALPHA
    JNC ERR_SN
    CALL RT_TOUPPER
    MOV B, A                    ; B = function letter
    INX H
    SHLD TXTPTR
    ; Find entry in FN_TABLE
    LXI H, FN_TABLE
    MVI C, MAX_FNS
.FL:
    MOV A, M
    CMP B
    JNZ .FNEXT
    PUSH H
    LXI D, 21
    DAD D
    MOV A, M                    ; active flag
    POP H
    ORA A
    JNZ .FOUND_FN
.FNEXT:
    LXI D, FN_ENTRY_SZ
    DAD D
    DCR C
    JNZ .FL
    JMP ERR_UF                  ; Undefined user function
.FOUND_FN:
    PUSH H                      ; Save FN entry ptr
    CALL SKIP_SP
    CPI '('
    JNZ ERR_SN
    INX H
    SHLD TXTPTR
    CALL EVAL_EXPR              ; Evaluate argument
    CALL SKIP_SP
    CPI ')'
    JNZ ERR_SN
    INX H
    SHLD TXTPTR
    ; Save caller TXTPTR, push argument value, bind parameter variable, save old param value
    POP H                       ; HL = FN entry ptr
    PUSH H
    ; Copy param ident from entry+1 into IDENT_LEN, IDENT_TYPE, IDENT_BUF
    INX H
    MOV A, M
    STA IDENT_LEN
    INX H
    MOV A, M
    STA IDENT_TYPE
    INX H
    LXI D, IDENT_BUF
    MVI B, 16
.CP_P:
    MOV A, M
    STAX D
    INX H
    INX D
    DCR B
    JNZ .CP_P
    ; HL now points at body_ptr (2B)
    MOV E, M
    INX H
    MOV D, M                    ; DE = body_ptr
    POP B                       ; Discard FN entry ptr
    PUSH D                      ; Save body_ptr
    ; Evaluate arg coercion & save arg on stack
    CALL PUSH_VAL
    CALL FIND_SCALAR            ; HL = param variable 4-byte slot, A = param type
    ; Save old 4 bytes of param variable on stack!
    MOV E, M
    INX H
    MOV D, M
    INX H
    MOV C, M
    INX H
    MOV B, M
    DCX H
    DCX H
    DCX H                       ; HL = param slot
    ; Wait: stack currently has [body_ptr, arg_val(6B)]!
    ; Pop arg_val first? Let's save old value in a small temp slot?
    ; Even simpler: save old value into FN_SAVE_OLD (non-recursive 1-level, or on stack cleanly):
    SHLD .PAR_SLOT
    MOV A, E
    STA .OLD_VAL
    MOV A, D
    STA .OLD_VAL+1
    MOV A, C
    STA .OLD_VAL+2
    MOV A, B
    STA .OLD_VAL+3
    ; Pop arg into param slot (with clean int<->flt coercion!)
    CALL POP_LEFT               ; A = arg_type, DE/FARG = arg
    MOV B, A                    ; B = arg_type
    LHLD .PAR_SLOT
    LDA IDENT_TYPE
    CPI TY_FLT
    JZ .ST_PF
    CPI TY_INT
    JZ .ST_PI
    ; String param
    MOV A, B
    CPI TY_STR
    JNZ ERR_TM
    XCHG
    CALL RT_FMOV4
    JMP .RUN_BODY
.ST_PI:
    MOV A, B
    CPI TY_STR
    JZ ERR_TM
    CPI TY_INT
    JZ .ST_PI_DIRECT
    ; arg was FLT in FARG -> convert to int in HL
    PUSH H
    CALL RT_FMOV_AF
    CALL RT_FTOI
    XCHG                        ; DE = int
    POP H
.ST_PI_DIRECT:
    MOV M, E
    INX H
    MOV M, D
    JMP .RUN_BODY
.ST_PF:
    MOV A, B
    CPI TY_STR
    JZ ERR_TM
    CPI TY_FLT
    JZ .ST_PF_DIRECT
    ; arg was INT in DE -> convert to FLT in FAC -> store to (HL)
    PUSH H
    XCHG
    CALL RT_ITOF
    POP H
    CALL RT_FSTF
    JMP .RUN_BODY
.ST_PF_DIRECT:
    XCHG
    LXI H, FARG
    CALL RT_FMOV4
.RUN_BODY:
    POP D                       ; DE = body_ptr
    LHLD TXTPTR
    PUSH H                      ; Save caller TXTPTR
    XCHG
    SHLD TXTPTR
    CALL EVAL_EXPR              ; Evaluate function body!
    POP H
    SHLD TXTPTR                 ; Restore caller TXTPTR
    ; Restore old param value
    LHLD .PAR_SLOT
    XCHG
    LXI H, .OLD_VAL
    CALL RT_FMOV4
    RET
.PAR_SLOT: DW 0
.OLD_VAL:  DS 4

; ----------------------------------------------------------------------------
; EVAL_BUILTIN_FN: Dispatch built-in function token in A (TOK_FIRST_FN..TOK_LAST_FN)
; ----------------------------------------------------------------------------
EVAL_BUILTIN_FN:
    INX H
    SHLD TXTPTR                 ; Consume function token
    SUI TOK_FIRST_FN
    ADD A                       ; * 2
    MOV E, A
    MVI D, 0
    LXI H, FN_DISPATCH
    DAD D
    MOV E, M
    INX H
    MOV D, M
    XCHG
    PCHL

FN_DISPATCH:
    DW FN_ABS, FN_SGN, FN_INT, FN_FIX, FN_CINT, FN_CSNG
    DW FN_SQR, FN_SIN, FN_COS, FN_TAN, FN_ATN, FN_LOG, FN_EXP, FN_RND
    DW FN_LEN, FN_ASC, FN_CHR, FN_LEFT, FN_RIGHT, FN_MID
    DW FN_STR, FN_VAL, FN_HEX, FN_SPACE, FN_STRING, FN_INSTR
    DW FN_PEEK, FN_INP, FN_FRE, FN_POS, FN_POINT, FN_INKEY, FN_USR
    DW FN_OCT, FN_LPOS, FN_INPUT_S, FN_MKI, FN_MKS, FN_CVI, FN_CVS
    DW FN_VARPTR, FN_ERR, FN_ERL

; Helpers for parsing "(expr)"
EXPECT_LP:
    CALL SKIP_SP
    CPI '('
    JNZ ERR_SN
    INX H
    SHLD TXTPTR
    RET

EXPECT_RP:
    CALL SKIP_SP
    CPI ')'
    JNZ ERR_SN
    INX H
    SHLD TXTPTR
    RET

EXPECT_COMMA:
    CALL SKIP_SP
    CPI ','
    JNZ ERR_SN
    INX H
    SHLD TXTPTR
    RET

ARG1_FLT:
    CALL EXPECT_LP
    CALL EVAL_FLT
    JMP EXPECT_RP

ARG1_INT:
    CALL EXPECT_LP
    CALL EVAL_INT
    PUSH H
    CALL EXPECT_RP
    POP H
    RET

ARG1_STR:
    CALL EXPECT_LP
    CALL EVAL_STR
    PUSH H
    CALL EXPECT_RP
    POP H
    RET

; --- Math Functions ---
FN_ABS:
    CALL EXPECT_LP
    CALL EVAL_EXPR
    CALL EXPECT_RP
    LDA VAL_TYPE
    CPI TY_INT
    JZ .I
    CPI TY_FLT
    JNZ ERR_TM
    JMP RT_FABS
.I:
    LHLD IVAL
    CALL RT_IABS
    SHLD IVAL
    RET

FN_SGN:
    CALL EXPECT_LP
    CALL EVAL_EXPR
    CALL EXPECT_RP
    LDA VAL_TYPE
    CPI TY_INT
    JZ .I
    CPI TY_FLT
    JNZ ERR_TM
    CALL RT_FSGN
    JMP .SET
.I:
    LHLD IVAL
    MOV A, H
    ORA L
    JZ .SET
    MOV A, H
    ORA A
    JM .NEG
    LXI H, 1
    JMP .SET
.NEG:
    LXI H, 0FFFFH
.SET:
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    RET

FN_INT:
    CALL ARG1_FLT
    CALL RT_FFLOOR
    MVI A, TY_FLT
    STA VAL_TYPE
    RET

FN_FIX:
    CALL ARG1_FLT
    CALL RT_FFIX
    MVI A, TY_FLT
    STA VAL_TYPE
    RET

FN_CINT:
    CALL ARG1_INT
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    RET

FN_CSNG:
    CALL ARG1_FLT
    MVI A, TY_FLT
    STA VAL_TYPE
    RET

FN_SQR:
    CALL ARG1_FLT
    CALL RT_FSQR
    JC ERR_FC
    MVI A, TY_FLT
    STA VAL_TYPE
    RET

FN_SIN:
    CALL ARG1_FLT
    CALL RT_FSIN
    MVI A, TY_FLT
    STA VAL_TYPE
    RET

FN_COS:
    CALL ARG1_FLT
    CALL RT_FCOS
    MVI A, TY_FLT
    STA VAL_TYPE
    RET

FN_TAN:
    CALL ARG1_FLT
    CALL RT_FTAN
    JC ERR_OV
    MVI A, TY_FLT
    STA VAL_TYPE
    RET

FN_ATN:
    CALL ARG1_FLT
    CALL RT_FATN
    MVI A, TY_FLT
    STA VAL_TYPE
    RET

FN_LOG:
    CALL ARG1_FLT
    CALL RT_FLOG
    JC ERR_FC
    MVI A, TY_FLT
    STA VAL_TYPE
    RET

FN_EXP:
    CALL ARG1_FLT
    CALL RT_FEXP
    JC ERR_OV
    MVI A, TY_FLT
    STA VAL_TYPE
    RET

FN_RND:
    ; RND or RND(x)
    CALL SKIP_SP
    CPI '('
    JNZ .DEFAULT
    CALL ARG1_FLT
    JMP .DO_RND
.DEFAULT:
    LXI H, FP_ONE
    CALL RT_FLDF
.DO_RND:
    CALL RT_FRND
    MVI A, TY_FLT
    STA VAL_TYPE
    RET

; --- String Functions ---
FN_LEN:
    CALL ARG1_STR
    MOV L, M
    MVI H, 0
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    RET

FN_ASC:
    CALL ARG1_STR
    MOV A, M
    ORA A
    JZ ERR_FC
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    LDAX D
    MOV L, A
    MVI H, 0
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    RET

FN_CHR:
    CALL ARG1_INT
    MOV A, L
    CALL RT_SCHR
    SHLD SVAL
    MVI A, TY_STR
    STA VAL_TYPE
    RET

FN_LEFT:
    CALL EXPECT_LP
    CALL EVAL_STR
    PUSH H
    CALL EXPECT_COMMA
    CALL EVAL_INT
    MOV A, L
    PUSH PSW
    CALL EXPECT_RP
    POP PSW
    POP H
    CALL RT_SLEFT
    SHLD SVAL
    MVI A, TY_STR
    STA VAL_TYPE
    RET

FN_RIGHT:
    CALL EXPECT_LP
    CALL EVAL_STR
    PUSH H
    CALL EXPECT_COMMA
    CALL EVAL_INT
    MOV A, L
    PUSH PSW
    CALL EXPECT_RP
    POP PSW
    POP H
    CALL RT_SRIGHT
    SHLD SVAL
    MVI A, TY_STR
    STA VAL_TYPE
    RET

FN_MID:
    CALL EXPECT_LP
    CALL EVAL_STR
    PUSH H                      ; desc
    CALL EXPECT_COMMA
    CALL EVAL_INT
    MOV B, L                    ; start
    PUSH B
    CALL SKIP_SP
    MVI C, 255                  ; default rest of string
    CPI ','
    JNZ .NO_CNT
    INX H
    SHLD TXTPTR
    CALL EVAL_INT
    MOV C, L
.NO_CNT:
    PUSH B
    CALL EXPECT_RP
    POP D                       ; E = count
    POP B                       ; B = start
    POP H                       ; HL = desc
    MOV C, E
    CALL RT_SMID
    SHLD SVAL
    MVI A, TY_STR
    STA VAL_TYPE
    RET

FN_STR:
    CALL EXPECT_LP
    CALL EVAL_EXPR
    CALL EXPECT_RP
    LDA VAL_TYPE
    CPI TY_INT
    JZ .I
    CPI TY_FLT
    JNZ ERR_TM
    LXI D, STR_NUMBUF
    CALL RT_FTOA                ; DE = buf, C = len
    JMP .MK
.I:
    LHLD IVAL
    LXI D, STR_NUMBUF
    MVI A, 1                    ; Leading space for positive
    CALL RT_ITOA                ; DE = buf, C = len
.MK:
    XCHG                        ; HL = buf
    MOV A, C
    CALL RT_SMK_LIT
    CALL RT_SCOPY               ; Copy out of shared STR_NUMBUF into string pool!
    JC ERR_OS
    SHLD SVAL
    MVI A, TY_STR
    STA VAL_TYPE
    RET

FN_VAL:
    CALL ARG1_STR               ; HL = desc
    ; Copy string into STR_NUMBUF and NUL-terminate for RT_ATOF
    MOV B, M
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    LXI H, STR_NUMBUF
    MOV A, B
    CPI 23
    JC .LEN_OK
    MVI B, 23
.LEN_OK:
    MOV A, B
    ORA A
    JZ .ZERO
.CPL:
    LDAX D
    MOV M, A
    INX D
    INX H
    DCR B
    JNZ .CPL
.ZERO:
    MVI M, 0
    LXI H, STR_NUMBUF
    CALL RT_ATOF
    MVI A, TY_FLT
    STA VAL_TYPE
    RET

FN_HEX:
    CALL ARG1_INT
    LXI D, STR_NUMBUF
    CALL RT_IHEX
    LXI H, STR_NUMBUF
    MVI A, 4
    CALL RT_SMK_LIT
    CALL RT_SCOPY
    JC ERR_OS
    SHLD SVAL
    MVI A, TY_STR
    STA VAL_TYPE
    RET

FN_SPACE:
    CALL ARG1_INT
    MOV B, L
    MVI C, ' '
    CALL RT_SSTRING
    JC ERR_OS
    SHLD SVAL
    MVI A, TY_STR
    STA VAL_TYPE
    RET

FN_STRING:
    CALL EXPECT_LP
    CALL EVAL_INT
    PUSH H                      ; count
    CALL EXPECT_COMMA
    CALL EVAL_EXPR
    LDA VAL_TYPE
    CPI TY_STR
    JNZ .NUM_CH
    LHLD SVAL
    MOV A, M
    ORA A
    JZ ERR_FC
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    LDAX D
    JMP .GOT_CH
.NUM_CH:
    CALL COERCE_CUR_INT
    MOV A, L
.GOT_CH:
    PUSH PSW
    CALL EXPECT_RP
    POP PSW
    MOV C, A                    ; C = char
    POP H
    MOV B, L                    ; B = count
    CALL RT_SSTRING
    JC ERR_OS
    SHLD SVAL
    MVI A, TY_STR
    STA VAL_TYPE
    RET

FN_INSTR:
    CALL EXPECT_LP
    CALL EVAL_EXPR
    LDA VAL_TYPE
    CPI TY_STR
    JZ .NO_START
    ; First arg is 1-based start position
    CALL COERCE_CUR_INT
    MOV A, L
    PUSH PSW
    CALL EXPECT_COMMA
    CALL EVAL_STR
    PUSH H
    JMP .ARG2
.NO_START:
    MVI A, 1
    PUSH PSW
    LHLD SVAL
    PUSH H
.ARG2:
    CALL EXPECT_COMMA
    CALL EVAL_STR
    PUSH H
    CALL EXPECT_RP
    POP H                       ; HL = needle
    POP D                       ; DE = haystack
    POP PSW
    MOV B, A                    ; B = start
    CALL RT_SINSTR
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    RET

; --- Hardware & Graphics Functions ---
FN_PEEK:
    CALL ARG1_INT
    ; Safe AllRAM if peeking E000H-FFFFH
    MOV A, H
    CPI 0E0H
    JC .LOW_PEEK
    PUSH H
    CALL GFX_ENTER_VRAM
    POP H
    MOV L, M
    MVI H, 0
    PUSH H
    CALL GFX_LEAVE_VRAM
    POP H
    JMP .PEEK_RET
.LOW_PEEK:
    MOV L, M
    MVI H, 0
.PEEK_RET:
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    RET

FN_INP:
    CALL ARG1_INT
    ; Self-modifying IN port helper in RAM!
    MOV A, L
    STA .IN_PORT
    CALL .DO_IN
    MOV L, A
    MVI H, 0
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    RET
.DO_IN:
    DB 0DBH                     ; IN opcode
.IN_PORT:
    DB 0
    RET

FN_FRE:
    CALL EXPECT_LP
    CALL EVAL_EXPR
    LDA VAL_TYPE
    CPI TY_STR
    CZ RT_STR_GC                ; FRE("") forces string garbage collection!
    CALL EXPECT_RP
    ; Free bytes = STR_PTR - HEAP_END
    LHLD HEAP_END
    XCHG
    LHLD STR_PTR
    XCHG                        ; DE = STR_PTR, HL = HEAP_END
    CALL RT_ISUB                ; HL = STR_PTR - HEAP_END
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    RET

FN_POS:
    CALL EXPECT_LP
    CALL EVAL_EXPR
    CALL EXPECT_RP
    LDA RT_CON_COL
    MOV L, A
    MVI H, 0
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    RET

FN_POINT:
    CALL EXPECT_LP
    CALL EVAL_FLT
    CALL RT_GMAP_X
    PUSH H                      ; X
    CALL EXPECT_COMMA
    CALL EVAL_FLT
    CALL RT_GMAP_Y
    PUSH H                      ; Y
    CALL EXPECT_RP
    POP H                       ; Y
    POP D                       ; X
    CALL RT_GPOINT
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    RET

FN_INKEY:
    CALL RT_INKEY
    ORA A
    JZ .EMPTY
    CALL RT_SCHR
    JMP .RET_S
.EMPTY:
    XRA A
    LXI H, 0
    CALL RT_SMK_LIT
.RET_S:
    SHLD SVAL
    MVI A, TY_STR
    STA VAL_TYPE
    RET

FN_USR:
    ; Optional digit 0..9 (default 0) -> lookup RT_USR_TBL[2*d]
    LHLD TXTPTR
    MOV A, M
    MVI B, 0
    CALL IS_DIGIT
    JNC .U_NO_D
    SUI '0'
    MOV B, A
    INX H
    SHLD TXTPTR
.U_NO_D:
    MOV A, B
    ADD A
    MOV E, A
    MVI D, 0
    LXI H, RT_USR_TBL
    DAD D
    MOV E, M
    INX H
    MOV D, M
    MOV A, D
    ORA E
    JZ ERR_FC                   ; DEF USR not set -> ?FC Error
    PUSH D                      ; Save target address
    CALL EXPECT_LP
    CALL EVAL_EXPR
    CALL EXPECT_RP
    POP H                       ; HL = target address
    SHLD .USR_ADDR
    LDA VAL_TYPE
    CPI TY_INT
    JZ .U_INT
    CPI TY_STR
    JZ .U_STR
    ; TY_FLT: A=4, HL=FAC
    MVI A, 4
    LXI H, FAC
    CALL .USR_JMP
    MVI A, TY_FLT
    STA VAL_TYPE
    RET
.U_INT:
    ; TY_INT: A=2, HL=IVAL (ptr to 2-byte int), DE=value
    MVI A, 2
    LHLD IVAL
    XCHG
    LXI H, IVAL
    CALL .USR_JMP
    MVI A, TY_INT
    STA VAL_TYPE
    RET
.U_STR:
    ; TY_STR: A=3, DE=SVAL (ptr to string descriptor)
    MVI A, 3
    LHLD SVAL
    XCHG
    CALL .USR_JMP
    MVI A, TY_STR
    STA VAL_TYPE
    RET
.USR_JMP:
    DB 0C3H                     ; JMP .USR_ADDR
.USR_ADDR: DW 0

; --- Extended MBASIC-80 Functions ---
FN_OCT:
    CALL ARG1_INT
    LXI D, STR_NUMBUF
    CALL RT_IOCT                ; DE = buf, C = len
    MOV A, C
    XCHG
    CALL RT_SMK_LIT
    SHLD SVAL
    MVI A, TY_STR
    STA VAL_TYPE
    RET

FN_LPOS:
    CALL EXPECT_LP
    CALL EVAL_EXPR
    CALL EXPECT_RP
    LDA RT_LPT_COL
    MOV L, A
    MVI H, 0
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    RET

FN_INPUT_S:
    ; INPUT$(count [, [#]filenum])
    CALL EXPECT_LP
    CALL EVAL_INT               ; HL = count (0..255)
    MOV A, H
    ORA A
    JNZ ERR_FC
    PUSH H                      ; Save count in L
    CALL SKIP_SP
    CPI ','
    JZ .INPS_FILE
    CALL EXPECT_RP
    POP H
    MOV A, L
    CALL RT_SINPUT
    JC ERR_OS
    SHLD SVAL
    MVI A, TY_STR
    STA VAL_TYPE
    RET
.INPS_FILE:
    INX H
    SHLD TXTPTR
    CALL SKIP_SP
    CPI '#'
    JNZ .INPS_FN
    INX H
    SHLD TXTPTR
.INPS_FN:
    CALL EVAL_INT               ; HL = filenum
    PUSH H
    CALL EXPECT_RP
    POP H                       ; HL = filenum
    POP B                       ; C = count
    MOV B, C                    ; B = count
    CALL RT_FIO_INPUT_S
    JC RAISE_ERR_CODE
    SHLD SVAL
    MVI A, TY_STR
    STA VAL_TYPE
    RET

; ----------------------------------------------------------------------------
; Extended 2-byte built-in functions: EOF(n), LOC(n), LOF(n)
; ----------------------------------------------------------------------------
EVAL_EXT_FN:
    INX H
    MOV A, M
    INX H
    SHLD TXTPTR
    CPI XTOK_EOF
    JZ FN_EOF
    CPI XTOK_LOC
    JZ FN_LOC
    CPI XTOK_LOF
    JZ FN_LOF
    JMP ERR_SN

FN_EOF:
    CALL ARG1_INT
    CALL RT_FIO_EOF
    JC RAISE_ERR_CODE
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    RET

FN_LOC:
    CALL ARG1_INT
    CALL RT_FIO_LOC
    JC RAISE_ERR_CODE
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    RET

FN_LOF:
    CALL ARG1_INT
    CALL RT_FIO_LOF
    JC RAISE_ERR_CODE
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    RET

FN_MKI:
    CALL ARG1_INT
    CALL RT_MKI_S
    JC ERR_OS
    SHLD SVAL
    MVI A, TY_STR
    STA VAL_TYPE
    RET

FN_MKS:
    CALL ARG1_FLT
    CALL RT_MKS_S
    JC ERR_OS
    SHLD SVAL
    MVI A, TY_STR
    STA VAL_TYPE
    RET

FN_CVI:
    CALL EXPECT_LP
    CALL EVAL_STR
    PUSH H
    CALL EXPECT_RP
    POP H
    CALL RT_CVI
    JC ERR_FC
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    RET

FN_CVS:
    CALL EXPECT_LP
    CALL EVAL_STR
    PUSH H
    CALL EXPECT_RP
    POP H
    CALL RT_CVS
    JC ERR_FC
    MVI A, TY_FLT
    STA VAL_TYPE
    RET

FN_VARPTR:
    CALL EXPECT_LP
    CALL GET_LVALUE             ; HL = address of variable / array element data slot
    PUSH H
    CALL EXPECT_RP
    POP H
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    RET

FN_ERR:
    LHLD LAST_ERR
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    RET

FN_ERL:
    LHLD LAST_ERL
    SHLD IVAL
    MVI A, TY_INT
    STA VAL_TYPE
    RET
