; ============================================================================
; GRAFBAS Shared MBASIC-80 PRINT USING / LPRINT USING Engine (Intel 8080)
; Implements full Microsoft BASIC-80 (Release 5.0) Section 2.50:
;   String fields : !   \n spaces\   &
;   Numeric fields: #  .  + (leading/trailing)  - (trailing)  **  $$  **$
;                   , (thousands)  ^^^^ (scientific)  _ (literal escape)  % (overflow)
; Used by BOTH GBASIC.COM (interpreter) and GRT.BIN/GBASC.COM (compiler).
; ============================================================================

; US_FLAGS bit masks
UF_LPLUS        EQU 01H         ; Leading '+'
UF_TPLUS        EQU 02H         ; Trailing '+'
UF_TMINUS       EQU 04H         ; Trailing '-'
UF_AST          EQU 08H         ; '**' asterisk fill
UF_DOL          EQU 10H         ; '$$' or '**$' floating dollar sign
UF_COMMA        EQU 20H         ; ',' thousands grouping left of decimal
UF_SCI          EQU 40H         ; '^^^^' scientific notation (E+xx)
UF_DOT          EQU 80H         ; '.' decimal point present

; --- Formatter State ---
US_PTR:         DW 0            ; Pointer to format string chars
US_LEN:         DB 0            ; Total length of format string
US_POS:         DB 0            ; Current scan offset (0..US_LEN)
US_HAD_FLD:     DB 0            ; 1 once at least one field was found
US_KIND:        DB 0            ; 1 = string field, 2 = numeric field
US_SWIDTH:      DB 0            ; String field width (0=&, 1=!, 2+n=\..\)
US_FLAGS:       DB 0            ; Numeric field flags (UF_*)
US_INT_DIG:     DB 0            ; Integer field slot width (incl. sign/$/commas)
US_FRAC_DIG:    DB 0            ; Fractional digits after '.'

; Working buffers for numeric formatting (overlay RT_INBUF, never live with INPUT!)
US_DIGS         EQU RT_INBUF        ; 32B: rounded ASCII digits (up to 26+)
US_IBUF         EQU RT_INBUF + 32   ; 36B: built integer prefix+digits+commas
US_ILEN:        DB 0
US_NEG:         DB 0            ; 1 if negative, 0 if positive/zero
US_ISZ:         DB 0            ; 1 if value is zero
US_EXP:         DB 0            ; Signed base-10 exponent
US_SIG:         DB 0            ; Significant digits kept
US_BEFORE:      DB 0            ; Digits before '.' in scientific mode

; ----------------------------------------------------------------------------
; RT_USING_INIT: Initialize PRINT USING state from format string desc in HL.
; Returns CY=1 if format string is empty (?FC Error), CY=0 otherwise.
; ----------------------------------------------------------------------------
RT_USING_INIT:
    MOV A, M                    ; len
    ORA A
    JZ .EMPTY
    STA US_LEN
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    XCHG
    SHLD US_PTR
    XRA A
    STA US_POS
    STA US_HAD_FLD
    ORA A                       ; CY=0
    RET
.EMPTY:
    STC
    RET

; Helper: Peek byte at US_PTR + (US_POS + A). Returns CY=1 if out of bounds, else CY=0 and char in A.
US_PEEK_OFF:
    MOV B, A
    LDA US_POS
    ADD B
    JC .OOB
    MOV B, A
    LDA US_LEN
    CMP B
    JC .OOB
    JZ .OOB
    LHLD US_PTR
    MOV E, B
    MVI D, 0
    DAD D
    MOV A, M
    ORA A                       ; CY=0
    RET
.OOB:
    STC
    RET

; Helper: Advance US_POS by A
US_ADV:
    MOV B, A
    LDA US_POS
    ADD B
    STA US_POS
    RET

; ----------------------------------------------------------------------------
; RT_USING_SCAN: Scan format string, printing literal characters until the
; next field specifier is parsed. Wraps to start if end reached and at least
; one field existed earlier.
; Output:
;   CY=1 -> error (no fields in format string or >24 digits -> ?FC Error)
;   CY=0, A=1 -> string field ready (US_SWIDTH)
;   CY=0, A=2 -> numeric field ready (US_FLAGS, US_INT_DIG, US_FRAC_DIG)
; ----------------------------------------------------------------------------
RT_USING_SCAN:
    XRA A
    STA US_FLAGS
    STA US_INT_DIG
    STA US_FRAC_DIG
    STA US_SWIDTH
.LOOP:
    XRA A
    CALL US_PEEK_OFF
    JNC .HAVE_CH
    ; End of format string
    LDA US_HAD_FLD
    ORA A
    JZ .ERR                     ; No field in format string at all!
    XRA A
    STA US_POS                  ; Wrap back to beginning for next item
    JMP .LOOP
.HAVE_CH:
    ; '_' escape: print next char literally
    CPI '_'
    JNZ .CHK_BANG
    MVI A, 1
    CALL US_ADV
    XRA A
    CALL US_PEEK_OFF
    JC .LOOP                    ; Trailing '_' at end of string
    CALL RT_PUTCH
    MVI A, 1
    CALL US_ADV
    JMP .LOOP
.CHK_BANG:
    CPI '!'
    JNZ .CHK_AMP
    MVI A, 1
    CALL US_ADV
    STA US_SWIDTH
    STA US_HAD_FLD
    STA US_KIND
    ORA A                       ; CY=0, A=1
    RET
.CHK_AMP:
    CPI '&'
    JNZ .CHK_BSLASH
    MVI A, 1
    CALL US_ADV
    XRA A
    STA US_SWIDTH
    MVI A, 1
    STA US_HAD_FLD
    STA US_KIND
    ORA A                       ; CY=0, A=1
    RET
.CHK_BSLASH:
    CPI 5CH                     ; '\'
    JNZ .CHK_NUM
    ; Look ahead for spaces followed by closing '\'
    MVI C, 1                    ; Offset from US_POS
.BSL_L:
    MOV A, C
    CALL US_PEEK_OFF
    JC .BSL_LIT                 ; No closing '\' -> print literally
    CPI 5CH
    JZ .BSL_OK
    CPI ' '
    JNZ .BSL_LIT
    INR C
    JMP .BSL_L
.BSL_OK:
    ; Width = C + 1 (since C=1 for "\\", C=2 for "\ \", etc.)
    MOV A, C
    INR A
    STA US_SWIDTH
    CALL US_ADV
    MVI A, 1
    STA US_HAD_FLD
    STA US_KIND
    ORA A                       ; CY=0, A=1
    RET
.BSL_LIT:
    MVI A, 5CH
    JMP .EMIT_LIT

.CHK_NUM:
    ; Check numeric field starters: '#', '.#', '**', '$$', '+' followed by numeric starter
    CPI '#'
    JZ .PARSE_NUM
    CPI '.'
    JNZ .CHK_AST
    ; '.' only starts numeric field if followed by '#'
    MVI A, 1
    CALL US_PEEK_OFF
    JC .LIT_DOT
    CPI '#'
    JZ .PARSE_NUM
.LIT_DOT:
    MVI A, '.'
    JMP .EMIT_LIT
.CHK_AST:
    CPI '*'
    JNZ .CHK_DOL
    MVI A, 1
    CALL US_PEEK_OFF
    JC .LIT_AST
    CPI '*'
    JZ .PARSE_NUM
.LIT_AST:
    MVI A, '*'
    JMP .EMIT_LIT
.CHK_DOL:
    CPI '$'
    JNZ .CHK_PLUS
    MVI A, 1
    CALL US_PEEK_OFF
    JC .LIT_DOL
    CPI '$'
    JZ .PARSE_NUM
.LIT_DOL:
    MVI A, '$'
    JMP .EMIT_LIT
.CHK_PLUS:
    CPI '+'
    JNZ .EMIT_LIT
    ; '+' starts numeric field if followed by '#', '.#', '**', or '$$'
    MVI A, 1
    CALL US_PEEK_OFF
    JC .LIT_PLUS
    CPI '#'
    JZ .PARSE_NUM
    CPI '.'
    JNZ .PL_2
    MVI A, 2
    CALL US_PEEK_OFF
    JC .LIT_PLUS
    CPI '#'
    JZ .PARSE_NUM
    JMP .LIT_PLUS
.PL_2:
    CPI '*'
    JNZ .PL_3
    MVI A, 2
    CALL US_PEEK_OFF
    JC .LIT_PLUS
    CPI '*'
    JZ .PARSE_NUM
    JMP .LIT_PLUS
.PL_3:
    CPI '$'
    JNZ .LIT_PLUS
    MVI A, 2
    CALL US_PEEK_OFF
    JC .LIT_PLUS
    CPI '$'
    JZ .PARSE_NUM
.LIT_PLUS:
    MVI A, '+'
.EMIT_LIT:
    CALL RT_PUTCH
    MVI A, 1
    CALL US_ADV
    JMP .LOOP

; --- Parse numeric field specification ---
.PARSE_NUM:
    XRA A
    STA US_FLAGS
    STA US_INT_DIG
    STA US_FRAC_DIG
    ; 1. Optional leading '+'
    XRA A
    CALL US_PEEK_OFF
    CPI '+'
    JNZ .PN_AST
    MVI A, UF_LPLUS
    STA US_FLAGS
    MVI A, 1
    STA US_INT_DIG              ; '+' reserves 1 leading sign slot
    CALL US_ADV
.PN_AST:
    ; 2. Optional '**' (and optional following '$' -> '**$')
    XRA A
    CALL US_PEEK_OFF
    JC .PN_INT
    CPI '*'
    JNZ .PN_DOL
    MVI A, 1
    CALL US_PEEK_OFF
    JC .PN_INT
    CPI '*'
    JNZ .PN_INT
    LDA US_FLAGS
    ORI UF_AST
    STA US_FLAGS
    LDA US_INT_DIG
    ADI 2
    STA US_INT_DIG
    MVI A, 2
    CALL US_ADV
    ; Check for '$' after '**' ('**$')
    XRA A
    CALL US_PEEK_OFF
    JC .PN_INT
    CPI '$'
    JNZ .PN_INT
    LDA US_FLAGS
    ORI UF_DOL
    STA US_FLAGS
    LDA US_INT_DIG
    INR A                       ; +1 slot for '$'
    STA US_INT_DIG
    MVI A, 1
    CALL US_ADV
    JMP .PN_INT
.PN_DOL:
    ; 3. Optional '$$'
    CPI '$'
    JNZ .PN_INT
    MVI A, 1
    CALL US_PEEK_OFF
    JC .PN_INT
    CPI '$'
    JNZ .PN_INT
    LDA US_FLAGS
    ORI UF_DOL
    STA US_FLAGS
    LDA US_INT_DIG
    ADI 2                       ; 2 slots (1 for '$', 1 for digit)
    STA US_INT_DIG
    MVI A, 2
    CALL US_ADV
.PN_INT:
    ; 4. Integer digits '#' and grouping commas ',' (only if ',' is followed by '#', ',', or '.')
    XRA A
    CALL US_PEEK_OFF
    JC .PN_DONE_FRAC
    CPI '#'
    JZ .PN_HASH
    CPI ','
    JNZ .PN_DOT
    ; Look ahead: consume ',' only if next char is '#', ',', or '.'
    MVI A, 1
    CALL US_PEEK_OFF
    JC .PN_DONE_FRAC
    CPI '#'
    JZ .PN_COM
    CPI ','
    JZ .PN_COM
    CPI '.'
    JNZ .PN_DONE_FRAC
.PN_COM:
    LDA US_FLAGS
    ORI UF_COMMA
    STA US_FLAGS
.PN_HASH:
    LDA US_INT_DIG
    INR A
    STA US_INT_DIG
    MVI A, 1
    CALL US_ADV
    JMP .PN_INT
.PN_DOT:
    ; 5. Optional '.' and fractional '#' digits
    CPI '.'
    JNZ .PN_SCI
    LDA US_FLAGS
    ORI UF_DOT
    STA US_FLAGS
    MVI A, 1
    CALL US_ADV
.PN_FRAC:
    XRA A
    CALL US_PEEK_OFF
    JC .PN_DONE_FRAC
    CPI '#'
    JNZ .PN_SCI
    LDA US_FRAC_DIG
    INR A
    STA US_FRAC_DIG
    MVI A, 1
    CALL US_ADV
    JMP .PN_FRAC
.PN_SCI:
    ; 6. Optional '^^^^' scientific notation
    XRA A
    CALL US_PEEK_OFF
    JC .PN_DONE_FRAC
    CPI '^'
    JNZ .PN_TSIGN
    MVI A, 1
    CALL US_PEEK_OFF
    JC .PN_TSIGN
    CPI '^'
    JNZ .PN_TSIGN
    MVI A, 2
    CALL US_PEEK_OFF
    JC .PN_TSIGN
    CPI '^'
    JNZ .PN_TSIGN
    MVI A, 3
    CALL US_PEEK_OFF
    JC .PN_TSIGN
    CPI '^'
    JNZ .PN_TSIGN
    LDA US_FLAGS
    ORI UF_SCI
    STA US_FLAGS
    MVI A, 4
    CALL US_ADV
.PN_TSIGN:
    ; 7. Optional trailing '+' or '-' (only if no leading '+')
    LDA US_FLAGS
    ANI UF_LPLUS
    JNZ .PN_DONE_FRAC
    XRA A
    CALL US_PEEK_OFF
    JC .PN_DONE_FRAC
    CPI '+'
    JNZ .PN_TM
    LDA US_FLAGS
    ORI UF_TPLUS
    STA US_FLAGS
    MVI A, 1
    CALL US_ADV
    JMP .PN_DONE_FRAC
.PN_TM:
    CPI '-'
    JNZ .PN_DONE_FRAC
    LDA US_FLAGS
    ORI UF_TMINUS
    STA US_FLAGS
    MVI A, 1
    CALL US_ADV
.PN_DONE_FRAC:
    ; Validate total digits <= 24
    LDA US_INT_DIG
    MOV B, A
    LDA US_FRAC_DIG
    ADD B
    CPI 25
    JNC .ERR
    MVI A, 1
    STA US_HAD_FLD
    MVI A, 2
    STA US_KIND
    ORA A                       ; CY=0, A=2
    RET
.ERR:
    STC
    RET

; ----------------------------------------------------------------------------
; RT_USING_FLUSH: Print trailing literals after the last expression item up
; to the next field specifier (or end of format string).
; ----------------------------------------------------------------------------
RT_USING_FLUSH:
.FL:
    XRA A
    CALL US_PEEK_OFF
    RC                          ; Reached end of format string
    CPI '_'
    JNZ .F_CHK
    MVI A, 1
    CALL US_ADV
    XRA A
    CALL US_PEEK_OFF
    RC
    CALL RT_PUTCH
    MVI A, 1
    CALL US_ADV
    JMP .FL
.F_CHK:
    ; Stop if another field starts here
    CPI '!'
    RZ
    CPI '&'
    RZ
    CPI '#'
    RZ
    CPI 5CH                     ; '\'
    JNZ .F_DOT
    ; Check if valid \  \
    MVI C, 1
.FB:
    MOV A, C
    CALL US_PEEK_OFF
    JC .F_PUT_BS
    CPI 5CH
    RZ                          ; Another string field -> stop flushing
    CPI ' '
    JNZ .F_PUT_BS
    INR C
    JMP .FB
.F_PUT_BS:
    MVI A, 5CH
    JMP .F_EMIT
.F_DOT:
    CPI '.'
    JNZ .F_AST
    MVI A, 1
    CALL US_PEEK_OFF
    JC .F_PUT_DOT
    CPI '#'
    RZ
.F_PUT_DOT:
    MVI A, '.'
    JMP .F_EMIT
.F_AST:
    CPI '*'
    JNZ .F_DOL
    MVI A, 1
    CALL US_PEEK_OFF
    JC .F_PUT_AST
    CPI '*'
    RZ
.F_PUT_AST:
    MVI A, '*'
    JMP .F_EMIT
.F_DOL:
    CPI '$'
    JNZ .F_PLUS
    MVI A, 1
    CALL US_PEEK_OFF
    JC .F_PUT_DOL
    CPI '$'
    RZ
.F_PUT_DOL:
    MVI A, '$'
    JMP .F_EMIT
.F_PLUS:
    CPI '+'
    JNZ .F_EMIT
    MVI A, 1
    CALL US_PEEK_OFF
    JC .F_PUT_PL
    CPI '#'
    RZ
    CPI '.'
    JNZ .F_PL2
    MVI A, 2
    CALL US_PEEK_OFF
    JC .F_PUT_PL
    CPI '#'
    RZ
    JMP .F_PUT_PL
.F_PL2:
    CPI '*'
    JNZ .F_PL3
    MVI A, 2
    CALL US_PEEK_OFF
    JC .F_PUT_PL
    CPI '*'
    RZ
    JMP .F_PUT_PL
.F_PL3:
    CPI '$'
    JNZ .F_PUT_PL
    MVI A, 2
    CALL US_PEEK_OFF
    JC .F_PUT_PL
    CPI '$'
    RZ
.F_PUT_PL:
    MVI A, '+'
.F_EMIT:
    CALL RT_PUTCH
    MVI A, 1
    CALL US_ADV
    JMP .FL

; ----------------------------------------------------------------------------
; RT_USING_STR: Output string descriptor in HL according to US_SWIDTH.
; ----------------------------------------------------------------------------
RT_USING_STR:
    MOV C, M                    ; C = str_len
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M                    ; DE = str data ptr
    XCHG                        ; HL = str data ptr
    LDA US_SWIDTH
    ORA A
    JNZ .FIXED
    ; '&': print entire string
    MOV B, C
    JMP RT_PUTS_LEN
.FIXED:
    MOV B, A                    ; B = field width
.SLOOP:
    MOV A, C
    ORA A
    JZ .SPAD
    MOV A, M
    CALL RT_PUTCH
    INX H
    DCR C
    DCR B
    JNZ .SLOOP
    RET
.SPAD:
    MVI A, ' '
    CALL RT_PUTCH
    DCR B
    JNZ .SPAD
    RET

; ----------------------------------------------------------------------------
; RT_USING_NUM: Output MBF32 float in FAC according to US_FLAGS, US_INT_DIG,
; US_FRAC_DIG. (Caller converts INT -> FAC via RT_ITOF first.)
; ----------------------------------------------------------------------------
RT_USING_NUM:
    CALL RT_FTO_DIGS7
    LDA FP_SIGN7
    ORA A
    MVI A, 0
    JZ .SN
    INR A
.SN:
    STA US_NEG
    LDA FP_ISZ7
    STA US_ISZ
    LDA FP_EXP10
    STA US_EXP
    ; Copy FP_DIGS[0..6] -> US_DIGS[0..6], pad US_DIGS[7..31] with '0'
    LXI H, FP_DIGS
    LXI D, US_DIGS
    MVI B, 7
.CP7:
    MOV A, M
    STAX D
    INX H
    INX D
    DCR B
    JNZ .CP7
    MVI B, 25
    MVI A, '0'
.ZP:
    STAX D
    INX D
    DCR B
    JNZ .ZP

    ; Dispatch scientific vs fixed-point
    LDA US_FLAGS
    ANI UF_SCI
    JNZ US_FMT_SCI

; --- Fixed-point numeric formatting ---
US_FMT_FIX:
    ; How many significant digits from US_DIGS[0..] do we keep?
    ; keep = (US_ISZ ? 0 : US_EXP + 1 + US_FRAC_DIG)
    LDA US_ISZ
    ORA A
    JNZ .ZERO_VAL
    ; Signed 16-bit calculation: HL = sign_extend(US_EXP) + 1 + US_FRAC_DIG
    LDA US_EXP
    MOV L, A
    MVI H, 0
    ORA A
    JP .EX_P
    MVI H, 0FFH
.EX_P:
    INX H                       ; HL = exp + 1
    LDA US_FRAC_DIG
    MOV E, A
    MVI D, 0
    DAD D                       ; HL = keep
    ; If keep < 0 -> value rounds completely to 0!
    MOV A, H
    ORA A
    JM .ROUND_TO_ZERO
    ; If keep == 0 -> check if US_DIGS[0] >= '5' (rounds to 1 at -frac_dig, i.e. 10^-frac_dig!)
    MOV A, L
    ORA A
    JNZ .DO_ROUND
    LDA US_DIGS
    CPI '5'
    JC .ROUND_TO_ZERO
    ; Rounds up to 1 in the last fractional digit!
    MVI A, '1'
    STA US_DIGS
    LXI H, US_DIGS+1
    MVI B, 31
    MVI A, '0'
.Z1:
    MOV M, A
    INX H
    DCR B
    JNZ .Z1
    ; New exponent = -US_FRAC_DIG
    LDA US_FRAC_DIG
    CMA
    INR A
    STA US_EXP
    JMP .BUILD_INT
.ROUND_TO_ZERO:
    ; Value rounds to 0.000... (note: keep negative sign? In MBASIC, -0.0001 with ##.## prints 0.00 unless negative? Keep sign=0 when magnitude rounds to 0!)
    XRA A
    STA US_NEG
    INR A
    STA US_ISZ
.ZERO_VAL:
    LXI H, US_DIGS
    MVI B, 32
    MVI A, '0'
.ZZ:
    MOV M, A
    INX H
    DCR B
    JNZ .ZZ
    JMP .BUILD_INT

.DO_ROUND:
    ; Round US_DIGS at index L (if L < 7; if L >= 7 already 0s past index 6!)
    MOV A, H
    ORA A
    JNZ .BUILD_INT              ; keep >= 256 -> no rounding needed
    MOV A, L
    CPI 7
    JNC .BUILD_INT              ; keep >= 7 -> no rounding needed
    ; Check US_DIGS[L] >= '5'
    MOV E, L
    MVI D, 0
    LXI H, US_DIGS
    DAD D
    MOV A, M
    CPI '5'
    JC .CLEAR_TAIL
    ; Propagate carry backward from L-1 down to 0
    MOV B, E                    ; B = L
.CARRY_L:
    DCX H
    MOV A, M
    INR A
    MOV M, A
    CPI '9' + 1
    JC .CLEAR_TAIL
    MVI M, '0'
    DCR B
    JNZ .CARRY_L
    ; Carry overflowed digit 0 -> '1' followed by all '0's, US_EXP++
    MVI A, '1'
    STA US_DIGS
    LXI H, US_DIGS+1
    MVI B, 31
    MVI A, '0'
.C_Z:
    MOV M, A
    INX H
    DCR B
    JNZ .C_Z
    LDA US_EXP
    INR A
    STA US_EXP
    JMP .BUILD_INT
.CLEAR_TAIL:
    ; Zero out US_DIGS[E..31]
    LXI H, US_DIGS
    DAD D
    MVI A, 32
    SUB E
    MOV B, A
    MVI A, '0'
.CT_L:
    MOV M, A
    INX H
    DCR B
    JNZ .CT_L

; --- Build integer part into US_IBUF (prefix sign + '$' + integer digits with optional commas) ---
.BUILD_INT:
    LXI D, US_IBUF
    ; 1. Prefix sign:
    ;    - If UF_LPLUS: '+' or '-'
    ;    - Else if NOT (UF_TPLUS | UF_TMINUS) and US_NEG: '-'
    LDA US_FLAGS
    ANI UF_LPLUS
    JZ .CHK_DEF_NEG
    LDA US_NEG
    ORA A
    MVI A, '+'
    JZ .PUT_PSIGN
    MVI A, '-'
    JMP .PUT_PSIGN
.CHK_DEF_NEG:
    LDA US_FLAGS
    ANI (UF_TPLUS + UF_TMINUS)
    JNZ .CHK_DOL_PRE
    LDA US_NEG
    ORA A
    JZ .CHK_DOL_PRE
    MVI A, '-'
.PUT_PSIGN:
    STAX D
    INX D
.CHK_DOL_PRE:
    LDA US_FLAGS
    ANI UF_DOL
    JZ .DO_IDIGS
    MVI A, '$'
    STAX D
    INX D
.DO_IDIGS:
    ; How many integer digits?
    ; If US_ISZ == 1 or US_EXP < 0: integer value is 0!
    ;   Print "0" ONLY if US_INT_DIG > 0 (or if no decimal point UF_DOT == 0)!
    LDA US_ISZ
    ORA A
    JNZ .INT_IS_ZERO
    LDA US_EXP
    ORA A
    JM .INT_IS_ZERO
    ; Integer has (US_EXP + 1) digits from US_DIGS[0..US_EXP] (clamped to <= 31)
    INR A                       ; A = ndig = US_EXP + 1
    CPI 31
    JC .ND_OK
    MVI A, 30
.ND_OK:
    MOV B, A                    ; B = remaining integer digits
    LXI H, US_DIGS
.ID_LOOP:
    MOV A, M
    STAX D
    INX H
    INX D
    DCR B
    JZ .ID_DONE
    ; If UF_COMMA and (B % 3 == 0), emit ','!
    LDA US_FLAGS
    ANI UF_COMMA
    JZ .ID_LOOP
    MOV A, B
.MOD3:
    CPI 3
    JC .ID_LOOP
    JZ .PUT_COM
    SUI 3
    JMP .MOD3
.PUT_COM:
    MVI A, ','
    STAX D
    INX D
    JMP .ID_LOOP

.INT_IS_ZERO:
    ; Print '0' if US_INT_DIG > 0 OR UF_DOT == 0
    LDA US_INT_DIG
    ORA A
    JNZ .PUT_Z0
    LDA US_FLAGS
    ANI UF_DOT
    JNZ .ID_DONE                ; ".##" with 0.78 -> no leading 0!
.PUT_Z0:
    MVI A, '0'
    STAX D
    INX D
.ID_DONE:
    ; Compute US_ILEN = DE - US_IBUF
    LXI H, US_IBUF
    MOV A, E
    SUB L
    STA US_ILEN
    ; Compare US_ILEN vs US_INT_DIG
    MOV B, A                    ; B = US_ILEN
    LDA US_INT_DIG
    CMP B
    JC .OVERFLOW                ; US_INT_DIG < US_ILEN -> overflow '%'!
    ; Pad (US_INT_DIG - US_ILEN) fill chars ('*' if UF_AST else ' ')
    SUB B
    JZ .EMIT_INT
    MOV C, A
    LDA US_FLAGS
    ANI UF_AST
    MVI A, ' '
    JZ .PAD_L
    MVI A, '*'
.PAD_L:
    CALL RT_PUTCH
    DCR C
    JNZ .PAD_L
    JMP .EMIT_INT
.OVERFLOW:
    MVI A, '%'
    CALL RT_PUTCH
.EMIT_INT:
    LXI H, US_IBUF
    LDA US_ILEN
    MOV B, A
    CALL RT_PUTS_LEN

    ; Emit '.' and US_FRAC_DIG fractional digits if UF_DOT
    LDA US_FLAGS
    ANI UF_DOT
    JZ US_EMIT_TSIGN
    MVI A, '.'
    CALL RT_PUTCH
    LDA US_FRAC_DIG
    ORA A
    JZ US_EMIT_TSIGN
    MOV B, A                    ; B = frac digits to print
    MVI C, 1                    ; C = 1-based fractional position (10^-C)
.FRAC_L:
    ; If US_ISZ == 1: always '0'
    LDA US_ISZ
    ORA A
    JNZ .F_ZERO
    ; Digit index into US_DIGS is: idx = US_EXP + C
    LDA US_EXP
    ADD C
    ; Careful with signed overflow: sign_extend(US_EXP) + C
    MOV L, A
    LDA US_EXP
    ORA A
    JP .F_EP
    ; US_EXP < 0: US_EXP + C < 0 iff CY=0 (unsigned addition didn't wrap past 255!)
    MOV A, L
    ; Re-test: e.g. exp=-2 (FEH), C=1 -> FE+1=FF (CY=0 -> neg -> '0'); C=2 -> FE+2=00 (CY=1 -> idx=0!)
    LDA US_EXP
    ADD C
    JNC .F_ZERO
    JMP .F_IDX
.F_EP:
    ; US_EXP >= 0: idx = US_EXP + C (unsigned, if carry -> >= 256 -> '0')
    LDA US_EXP
    ADD C
    JC .F_ZERO
.F_IDX:
    CPI 32
    JNC .F_ZERO
    MOV E, A
    MVI D, 0
    LXI H, US_DIGS
    DAD D
    MOV A, M
    JMP .F_OUT
.F_ZERO:
    MVI A, '0'
.F_OUT:
    CALL RT_PUTCH
    INR C
    DCR B
    JNZ .FRAC_L

US_EMIT_TSIGN:
    LDA US_FLAGS
    ANI UF_TPLUS
    JZ .CHK_TMIN
    LDA US_NEG
    ORA A
    MVI A, '+'
    JZ .PUT_TS
    MVI A, '-'
    JMP .PUT_TS
.CHK_TMIN:
    LDA US_FLAGS
    ANI UF_TMINUS
    RZ
    LDA US_NEG
    ORA A
    MVI A, ' '
    JZ .PUT_TS
    MVI A, '-'
.PUT_TS:
    JMP RT_PUTCH

; --- Scientific notation formatting ('^^^^') ---
US_FMT_SCI:
    ; Determine digits before decimal point (US_BEFORE):
    ;   - If UF_LPLUS: US_INT_DIG - 1
    ;   - Else if UF_TPLUS | UF_TMINUS: US_INT_DIG
    ;   - Else if US_INT_DIG > 0: US_INT_DIG - 1 (1 slot reserved for sign/space)
    ;   - Else: 0
    LDA US_INT_DIG
    MOV B, A
    LDA US_FLAGS
    ANI (UF_TPLUS + UF_TMINUS)
    JNZ .SCI_B_SET
    MOV A, B
    ORA A
    JZ .SCI_B_SET
    DCR A
    MOV B, A
.SCI_B_SET:
    MOV A, B
    STA US_BEFORE
    LDA US_FRAC_DIG
    ADD B
    ORA A
    JNZ .SCI_S_OK
    MVI A, 1
.SCI_S_OK:
    STA US_SIG
    ; Round US_DIGS at position US_SIG (if US_ISZ == 0 and US_SIG < 7)
    LDA US_ISZ
    ORA A
    JNZ .SCI_EMIT
    LDA US_SIG
    CPI 7
    JNC .SCI_EMIT
    MOV E, A
    MVI D, 0
    LXI H, US_DIGS
    DAD D
    MOV A, M
    CPI '5'
    JC .SCI_EMIT
    MOV B, E
.SCI_CAR:
    DCX H
    MOV A, M
    INR A
    MOV M, A
    CPI '9' + 1
    JC .SCI_EMIT
    MVI M, '0'
    DCR B
    JNZ .SCI_CAR
    MVI A, '1'
    STA US_DIGS
    LXI H, US_DIGS+1
    MVI B, 31
    MVI A, '0'
.SC_Z:
    MOV M, A
    INX H
    DCR B
    JNZ .SC_Z
    LDA US_EXP
    INR A
    STA US_EXP

.SCI_EMIT:
    ; 1. Leading sign
    LDA US_FLAGS
    ANI UF_LPLUS
    JZ .SCI_S2
    LDA US_NEG
    ORA A
    MVI A, '+'
    JZ .SCI_PS
    MVI A, '-'
    JMP .SCI_PS
.SCI_S2:
    LDA US_FLAGS
    ANI (UF_TPLUS + UF_TMINUS)
    JNZ .SCI_DIGS
    LDA US_INT_DIG
    ORA A
    JNZ .SCI_S3
    ; No integer slots at all (e.g. ".##^^^^"): only print '-' if negative
    LDA US_NEG
    ORA A
    JZ .SCI_DIGS
    MVI A, '-'
    JMP .SCI_PS
.SCI_S3:
    LDA US_NEG
    ORA A
    MVI A, ' '
    JZ .SCI_PS
    MVI A, '-'
.SCI_PS:
    CALL RT_PUTCH

.SCI_DIGS:
    ; 2. Print US_BEFORE digits from US_DIGS
    LXI H, US_DIGS
    LDA US_BEFORE
    ORA A
    JZ .SCI_DOT
    MOV B, A
.SB_L:
    MOV A, M
    CALL RT_PUTCH
    INX H
    DCR B
    JNZ .SB_L
.SCI_DOT:
    ; 3. Print '.' and US_FRAC_DIG digits
    LDA US_FLAGS
    ANI UF_DOT
    JZ .SCI_EXP
    MVI A, '.'
    CALL RT_PUTCH
    LDA US_FRAC_DIG
    ORA A
    JZ .SCI_EXP
    MOV B, A
.SF_L:
    MOV A, M
    CALL RT_PUTCH
    INX H
    DCR B
    JNZ .SF_L
.SCI_EXP:
    ; 4. Print 'E', sign, 2-digit exponent: out_exp = (US_ISZ ? 0 : US_EXP + 1 - US_BEFORE)
    MVI A, 'E'
    CALL RT_PUTCH
    LDA US_ISZ
    ORA A
    MVI A, 0
    JNZ .SE_POS
    LDA US_EXP
    INR A
    LXI H, US_BEFORE
    SUB M
    ORA A
    JP .SE_POS
    CMA
    INR A
    PUSH PSW
    MVI A, '-'
    CALL RT_PUTCH
    POP PSW
    JMP .SE_DIG
.SE_POS:
    PUSH PSW
    MVI A, '+'
    CALL RT_PUTCH
    POP PSW
.SE_DIG:
    MVI B, '0'
.SE_T:
    CPI 10
    JC .SE_O
    SUI 10
    INR B
    JMP .SE_T
.SE_O:
    PUSH PSW
    MOV A, B
    CALL RT_PUTCH
    POP PSW
    ADI '0'
    CALL RT_PUTCH
    JMP US_EMIT_TSIGN
