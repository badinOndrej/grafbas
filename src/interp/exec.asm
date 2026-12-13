; ============================================================================
; GRAFBAS Statement Executor (MBASIC-80 + Fast Direct PMD-85-3 Graphics)
; ============================================================================

; --- Execution State ---
TXTPTR:         DW 0            ; Current execution pointer inside tokenized line
CUR_LINE_PTR:   DW 0            ; Pointer to current line header (0 = direct mode)
CUR_LINE_NUM:   DW 0            ; Current line number (0FFFFH = direct mode)
CONT_TXTPTR:    DW 0            ; Saved TXTPTR for CONT after STOP
CONT_LINE_PTR:  DW 0
RUNNING:        DB 0            ; 1 = running program, 0 = direct mode

; DATA / READ pointer
DATA_LINE_PTR:  DW 0            ; Line header containing current DATA (0 = none/reset)
DATA_PTR:       DW 0            ; Byte pointer inside DATA statement (0 = need next DATA)

; Control-Flow Stacks
MAX_GOSUB       EQU 12
GOSUB_SP:       DW GOSUB_STK
GOSUB_STK:      DS MAX_GOSUB * 4  ; [saved_txtptr(2), saved_line_ptr(2)]

; FOR stack entry (16 bytes):
;   [var_slot(2), var_type(1), step(4), limit(4), loop_txtptr(2), loop_line_ptr(2), is_2b(1)]
FOR_ENTRY_SZ    EQU 16
MAX_FOR         EQU 10
FOR_SP:         DW FOR_STK
FOR_STK:        DS MAX_FOR * FOR_ENTRY_SZ

; WHILE stack entry (4 bytes): [cond_txtptr(2), cond_line_ptr(2)]
MAX_WHILE       EQU 8
WHILE_SP:       DW WHILE_STK
WHILE_STK:      DS MAX_WHILE * 4

; ----------------------------------------------------------------------------
; EXEC_RESET_STACKS: Reset GOSUB, FOR, WHILE, DATA pointers
; ----------------------------------------------------------------------------
EXEC_RESET_STACKS:
    LXI H, GOSUB_STK
    SHLD GOSUB_SP
    LXI H, FOR_STK
    SHLD FOR_SP
    LXI H, WHILE_STK
    SHLD WHILE_SP
    LXI H, IDENT_STK
    SHLD IDENT_STK_SP
    LXI H, 0
    SHLD DATA_LINE_PTR
    SHLD DATA_PTR
    SHLD CONT_TXTPTR
    SHLD CONT_LINE_PTR
    SHLD ERR_TRAP_LINE
    XRA A
    STA IN_ERR_TRAP
    STA RT_OUT_DEV
    STA LINE_JUST_ENTERED
    RET

LINE_JUST_ENTERED: DB 0

; Print "[linenum]" when TRON is active
TRACE_PRINT_LINE:
    MVI A, '['
    CALL RT_PUTCH
    LHLD CUR_LINE_NUM
    LXI D, STR_NUMBUF
    MVI A, 0
    CALL RT_ITOA
    XCHG
    CALL RT_PUTS_Z
    MVI A, ']'
    JMP RT_PUTCH

; ----------------------------------------------------------------------------
; RUN_LOOP: Execute statements starting at TXTPTR / CUR_LINE_PTR until end/STOP.
; ----------------------------------------------------------------------------
RUN_LOOP:
    ; Check native PMD-85-3 STOP key (8255 Port B bit 6 == 0 when pressed!)
    ; Fast (3 instructions), does NOT consume CP/M typeahead/SUBMIT input!
    LDA RUNNING
    ORA A
    JZ .DO_STMT
    IN PPI_PB
    ANI 40H
    JZ DO_BREAK
    ; TRON line trace hook
    LDA LINE_JUST_ENTERED
    ORA A
    JZ .DO_STMT
    XRA A
    STA LINE_JUST_ENTERED
    LDA RT_TRACE_ON
    ORA A
    CNZ TRACE_PRINT_LINE
.DO_STMT:
    CALL SKIP_SP
    ORA A
    JZ .END_OF_LINE
    CPI ':'
    JNZ .EXEC_ONE
    INX H
    SHLD TXTPTR
    JMP RUN_LOOP
.EXEC_ONE:
    ; Record statement start for ON ERROR / RESUME
    LHLD TXTPTR
    SHLD STMT_TXTPTR
    LHLD CUR_LINE_PTR
    SHLD STMT_LINE_PTR
    CALL EXEC_STMT
    JMP RUN_LOOP
.END_OF_LINE:
    LDA RUNNING
    ORA A
    RZ                          ; Direct mode line finished!
    ; Advance to next program line
    LHLD CUR_LINE_PTR
    MOV E, M
    INX H
    MOV D, M                    ; DE = next_ptr
    MOV A, D
    ORA E
    JZ .PROG_END                ; 0000H -> end of program
    XCHG
    SHLD CUR_LINE_PTR
    MOV E, M
    INX H
    MOV D, M                    ; Read next line's next_ptr (0000H at PROG_END!)
    MOV A, D
    ORA E
    JZ .PROG_END                ; Reached end-of-program sentinel 0000H!
    INX H
    MOV E, M
    INX H
    MOV D, M
    XCHG
    SHLD CUR_LINE_NUM
    XCHG
    INX H                       ; HL -> first token of next line
    SHLD TXTPTR
    MVI A, 1
    STA LINE_JUST_ENTERED
    JMP RUN_LOOP
.PROG_END:
    XRA A
    STA RUNNING
    RET

DO_BREAK:
    LXI H, MSG_BREAK
    CALL RT_PUTS_Z
    JMP STOP_COMMON

; ----------------------------------------------------------------------------
; EXEC_STMT: Execute a single statement starting at (TXTPTR).
; ----------------------------------------------------------------------------
EXEC_STMT:
    CALL SKIP_SP
    ORA A
    RZ
    CPI ':'
    RZ
    CPI TOK_ELSE
    JZ STMT_REM                 ; Reaching ELSE linearly skips rest of line!
    ; If not a token (< 80H), must be implicit LET assignment!
    ORA A
    JP STMT_LET
    ; Special-case MID$(s$, n [, m]) = expr$ statement (uses function token TOK_MID)
    CPI TOK_MID
    JNZ .CHK_EXT_STMT
    INX H
    SHLD TXTPTR
    JMP STMT_MID_ASSIGN
.CHK_EXT_STMT:
    ; Extended 2-byte statements/commands [TOK_EXT_PREFIX (0FEH), XTOK_*]
    CPI TOK_EXT_PREFIX
    JNZ .CHK_STMT_RNG
    INX H
    MOV A, M
    INX H
    SHLD TXTPTR
    ORA A
    JZ ERR_SN
    CPI XTOK_LAST + 1
    JNC ERR_SN
    DCR A
    ADD A
    MOV E, A
    MVI D, 0
    LXI H, XSTMT_DISPATCH
    DAD D
    MOV E, M
    INX H
    MOV D, M
    XCHG
    PCHL
.CHK_STMT_RNG:
    ; Check statement token range 80H..TOK_LAST_STMT
    CPI TOK_LAST_STMT + 1
    JNC ERR_SN
    ; Consume token and dispatch via table
    INX H
    SHLD TXTPTR
    SUI 80H
    ADD A                       ; * 2
    MOV E, A
    MVI D, 0
    LXI H, STMT_DISPATCH
    DAD D
    MOV E, M
    INX H
    MOV D, M
    XCHG
    PCHL

STMT_DISPATCH:
    DW STMT_PRINT, STMT_LET, STMT_IF, ERR_SN, STMT_REM          ; PRINT, LET, IF, THEN, ELSE
    DW STMT_GOTO, STMT_GOSUB, STMT_RETURN                       ; GOTO, GOSUB, RETURN
    DW STMT_FOR, ERR_SN, ERR_SN, STMT_NEXT                      ; FOR, TO, STEP, NEXT
    DW STMT_WHILE, STMT_WEND, STMT_REM, STMT_END                ; WHILE, WEND, REM, END
    DW STMT_STOP, STMT_CONT, STMT_DIM, STMT_CLEAR               ; STOP, CONT, DIM, CLEAR
    DW STMT_INPUT, STMT_LINE, STMT_DATA, STMT_READ              ; INPUT, LINE, DATA, READ
    DW STMT_RESTORE, STMT_ON, STMT_DEF, ERR_SN                  ; RESTORE, ON, DEF, FN
    DW STMT_DEFINT, STMT_DEFSNG, STMT_DEFSTR, STMT_SWAP         ; DEFINT, DEFSNG, DEFSTR, SWAP
    DW STMT_POKE, STMT_OUT, STMT_SOUND, STMT_BEEP               ; POKE, OUT, SOUND, BEEP
    DW STMT_PAUSE, STMT_RANDOMIZE, STMT_CLS, STMT_COLOR         ; PAUSE, RANDOMIZE, CLS, COLOR
    DW STMT_PSET, STMT_PRESET, STMT_CIRCLE, STMT_PAINT          ; PSET, PRESET, CIRCLE, PAINT
    DW STMT_BPLOT, STMT_GPRINT, STMT_WINDOW, STMT_LOCATE        ; BPLOT, GPRINT, WINDOW, LOCATE
    DW STMT_SCREEN                                              ; SCREEN
    DW CMD_NEW, CMD_RUN, CMD_LIST, CMD_LOAD                     ; NEW, RUN, LIST, LOAD
    DW CMD_SAVE, CMD_FILES, CMD_KILL, CMD_DELETE                ; SAVE, FILES, KILL, DELETE
    DW CMD_SYSTEM                                               ; SYSTEM
    DW STMT_WIDTH, STMT_WRITE, STMT_LPRINT, STMT_LLIST          ; WIDTH, WRITE, LPRINT, LLIST
    DW STMT_LSET, STMT_RSET, STMT_OPTION, ERR_SN                ; LSET, RSET, OPTION, BASE
    DW STMT_TRON, STMT_TROFF, STMT_WAIT, STMT_ERASE             ; TRON, TROFF, WAIT, ERASE
    DW STMT_ERROR, STMT_RESUME, STMT_CALL, ERR_SN               ; ERROR, RESUME, CALL, USING

XSTMT_DISPATCH:
    DW CMD_AUTO, CMD_RENUM, CMD_MERGE, CMD_EDIT                 ; AUTO, RENUM, MERGE, EDIT
    DW STMT_NULL, STMT_NAME, ERR_SN, STMT_RESET                 ; NULL, NAME, AS, RESET
    DW STMT_OPEN, STMT_CLOSE, STMT_FIELD, STMT_GET              ; OPEN, CLOSE, FIELD, GET
    DW STMT_PUT, ERR_SN, ERR_SN, ERR_SN                         ; PUT, EOF, LOC, LOF
    DW STMT_KEYBEEP                                             ; KEYBEEP

; ----------------------------------------------------------------------------
; REM / DATA (skip to end of line / next ':')
; ----------------------------------------------------------------------------
STMT_REM:
    LHLD TXTPTR
.L:
    MOV A, M
    ORA A
    JZ .D
    INX H
    JMP .L
.D:
    SHLD TXTPTR
    RET

STMT_DATA:
    ; Skip to ':' or NUL (respecting quotes!)
    LHLD TXTPTR
.L:
    MOV A, M
    ORA A
    JZ .D
    CPI ':'
    JZ .D
    CPI '"'
    JNZ .N
.Q:
    INX H
    MOV A, M
    ORA A
    JZ .D
    CPI '"'
    JNZ .Q
.N:
    INX H
    JMP .L
.D:
    SHLD TXTPTR
    RET

; ----------------------------------------------------------------------------
; END / STOP / CONT
; ----------------------------------------------------------------------------
STMT_END:
    CALL RT_FIO_CLOSE_ALL
    XRA A
    STA RUNNING
    JMP REPL_OK_RETURN

STMT_STOP:
    LXI H, MSG_STOP
    CALL RT_PUTS_Z
STOP_COMMON:
    LHLD TXTPTR
    SHLD CONT_TXTPTR
    LHLD CUR_LINE_PTR
    SHLD CONT_LINE_PTR
    LDA RUNNING
    ORA A
    JZ .NO_LN
    LXI H, MSG_IN
    CALL RT_PUTS_Z
    LHLD CUR_LINE_NUM
    LXI D, STR_NUMBUF
    MVI A, 0
    CALL RT_ITOA
    XCHG
    CALL RT_PUTS_Z
.NO_LN:
    CALL RT_CRLF
    XRA A
    STA RUNNING
    JMP REPL_OK_RETURN

STMT_CONT:
    LHLD CONT_LINE_PTR
    MOV A, H
    ORA L
    JZ ERR_CN                   ; Can't continue
    SHLD CUR_LINE_PTR
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    XCHG
    SHLD CUR_LINE_NUM
    LHLD CONT_TXTPTR
    SHLD TXTPTR
    MVI A, 1
    STA RUNNING
    STA LINE_JUST_ENTERED
    RET

; ----------------------------------------------------------------------------
; LET (and implicit assignment): var = expr
; ----------------------------------------------------------------------------
STMT_LET:
    CALL GET_LVALUE             ; HL = slot, A = type, B = is_2b
    PUSH H
    PUSH B
    PUSH PSW
    CALL SKIP_SP
    CPI '='
    JNZ ERR_SN
    INX H
    SHLD TXTPTR
    CALL EVAL_EXPR
    POP PSW                     ; A = target type
    POP B                       ; B = is_2b
    POP H                       ; HL = target slot
    JMP STORE_VAL_TO_SLOT

; Store current evaluated expression (VAL_TYPE / IVAL / FAC / SVAL) into slot (HL),
; target type in A, is_2b in B.
STORE_VAL_TO_SLOT:
    CPI TY_INT
    JZ .ST_INT
    CPI TY_FLT
    JZ .ST_FLT
    ; Target is TY_STR
    LDA VAL_TYPE
    CPI TY_STR
    JNZ ERR_TM
    ; Copy string into pool if needed? Copy 4-byte descriptor from (SVAL) -> (HL)
    PUSH H
    LHLD SVAL
    CALL RT_SCOPY               ; Safe copy on string heap so mutating buffers can't alias!
    JC ERR_OS
    POP D                       ; DE = target slot, HL = copied desc
    JMP RT_FMOV4
.ST_INT:
    PUSH H
    CALL COERCE_CUR_INT         ; HL = int16
    XCHG                        ; DE = int16
    POP H                       ; HL = target slot
    MOV M, E
    INX H
    MOV M, D
    RET
.ST_FLT:
    LDA VAL_TYPE
    CPI TY_STR
    JZ ERR_TM
    CPI TY_FLT
    JZ .F_READY
    PUSH H
    LHLD IVAL
    CALL RT_ITOF
    POP H
.F_READY:
    JMP RT_FSTF

; ----------------------------------------------------------------------------
; PRINT: PRINT [#n,] [USING fmt$;] [item [;|,] ...]
; Supports TAB(n), SPC(n), numeric (leading space if >=0, trailing space), strings
; ----------------------------------------------------------------------------
STMT_PRINT:
    CALL SKIP_SP
    CPI '#'
    JNZ STMT_PRINT_BODY
    ; PRINT #filenum, ...
    INX H
    SHLD TXTPTR
    CALL EVAL_INT               ; HL = filenum
    PUSH H
    CALL EXPECT_COMMA
    POP H
    CALL RT_FIO_SET_OUT
    JC RAISE_ERR_CODE
    CALL STMT_PRINT_BODY
    CALL RT_FIO_END_OUT
    JC RAISE_ERR_CODE
    RET

STMT_PRINT_BODY:
    CALL SKIP_SP
    CPI TOK_USING
    JZ STMT_PRINT_USING
    MVI B, 0                    ; B = last_was_sep (0=need CRLF, 1=suppressed)
.LOOP:
    CALL SKIP_SP
    ORA A
    JZ .DONE
    CPI ':'
    JZ .DONE
    CPI TOK_ELSE
    JZ .DONE
    CPI ';'
    JZ .SEP_SEMI
    CPI ','
    JZ .SEP_COMMA
    CPI TOK_TAB
    JZ .DO_TAB
    CPI TOK_SPC
    JZ .DO_SPC
    ; Evaluate and print expression
    CALL EVAL_EXPR
    LDA VAL_TYPE
    CPI TY_STR
    JZ .PR_STR
    CPI TY_INT
    JZ .PR_INT
    ; Float
    LXI D, STR_NUMBUF
    CALL RT_FTOA
    XCHG
    CALL RT_PUTS_Z
    MVI A, ' '
    CALL RT_PUTCH
    MVI B, 0
    JMP .LOOP
.PR_INT:
    LHLD IVAL
    LXI D, STR_NUMBUF
    MVI A, 1                    ; Leading space for non-negative
    CALL RT_ITOA
    XCHG
    CALL RT_PUTS_Z
    MVI A, ' '
    CALL RT_PUTCH
    MVI B, 0
    JMP .LOOP
.PR_STR:
    LHLD SVAL
    CALL RT_SPRINT
    MVI B, 0
    JMP .LOOP
.SEP_SEMI:
    INX H
    SHLD TXTPTR
    MVI B, 1
    JMP .LOOP
.SEP_COMMA:
    INX H
    SHLD TXTPTR
    CALL RT_CON_ZONE
    MVI B, 1
    JMP .LOOP
.DO_TAB:
    INX H
    SHLD TXTPTR
    CALL ARG1_INT               ; HL = target col
    MOV A, L
    MOV C, A
    CALL RT_GET_COL
    CMP C
    JC .T_PAD
    JZ .T_DONE
    CALL RT_CRLF
    XRA A
.T_PAD:
    MOV B, A
    MOV A, C
    SUB B
    JZ .T_DONE
    MOV C, A
.T_SP:
    MVI A, ' '
    CALL RT_PUTCH
    DCR C
    JNZ .T_SP
.T_DONE:
    MVI B, 1
    JMP .LOOP
.DO_SPC:
    INX H
    SHLD TXTPTR
    CALL ARG1_INT
    MOV A, L
    ORA A
    JZ .SPC_D
    MOV C, A
.SPC_L:
    MVI A, ' '
    CALL RT_PUTCH
    DCR C
    JNZ .SPC_L
.SPC_D:
    MVI B, 1
    JMP .LOOP
.DONE:
    MOV A, B
    ORA A
    RNZ                         ; Trailing ; or , suppressed newline
    JMP RT_CRLF

; ----------------------------------------------------------------------------
; GOTO / GOSUB / RETURN / ON ... GOTO|GOSUB
; ----------------------------------------------------------------------------
; Parse unsigned decimal line number at TXTPTR -> HL (stops at '-' or non-digit!)
; Also accepts '.' for current line (LAST_LINE_NUM) per MBASIC-80 p. 1-2.
PARSE_LINENUM:
    CALL SKIP_SP
    CPI '.'
    JNZ .PLN_DIG
    INX H
    SHLD TXTPTR
    LHLD LAST_LINE_NUM
    RET
.PLN_DIG:
    CALL IS_DIGIT
    JNC ERR_SN
    LXI D, 0
.PLN_L:
    MOV A, M
    CALL IS_DIGIT
    JNC .PLN_D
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
    JMP .PLN_L
.PLN_D:
    SHLD TXTPTR
    XCHG
    RET

; Jump execution to line number in HL
JUMP_TO_LINE:
    CALL FIND_LINE              ; Returns CY=1 if exact match, HL = line header
    JNC ERR_UL                  ; Undefined line number
    SHLD CUR_LINE_PTR
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    XCHG
    SHLD CUR_LINE_NUM
    XCHG
    INX H
    SHLD TXTPTR
    MVI A, 1
    STA RUNNING
    STA LINE_JUST_ENTERED
    RET

STMT_GOTO:
    CALL PARSE_LINENUM
    JMP JUMP_TO_LINE

STMT_GOSUB:
    CALL PARSE_LINENUM
    PUSH H                      ; Save target line number
    ; Push (TXTPTR, CUR_LINE_PTR) onto GOSUB_STK
    LHLD GOSUB_SP
    XCHG
    LXI H, GOSUB_STK + (MAX_GOSUB * 4)
    CALL RT_ICMP
    JNC ERR_OM                  ; Stack overflow
    XCHG
    XCHG
    ; Wait: DE = GOSUB_SP
    LHLD TXTPTR
    XCHG                        ; HL = GOSUB_SP, DE = TXTPTR
    MOV M, E
    INX H
    MOV M, D
    INX H
    XCHG
    LHLD CUR_LINE_PTR
    XCHG
    MOV M, E
    INX H
    MOV M, D
    INX H
    SHLD GOSUB_SP
    POP H                       ; Restore target line number
    JMP JUMP_TO_LINE

STMT_RETURN:
    LHLD GOSUB_SP
    LXI D, GOSUB_STK
    MOV A, L
    CMP E
    JNZ .OK
    MOV A, H
    CMP D
    JZ ERR_RG                   ; RETURN without GOSUB
.OK:
    DCX H
    MOV D, M
    DCX H
    MOV E, M                    ; DE = saved CUR_LINE_PTR
    DCX H
    MOV B, M
    DCX H
    MOV C, M                    ; BC = saved TXTPTR
    SHLD GOSUB_SP
    XCHG
    SHLD CUR_LINE_PTR
    MOV A, H
    ORA L
    JZ .DIRECT
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    XCHG
    SHLD CUR_LINE_NUM
    JMP .SET_TX
.DIRECT:
    XRA A
    STA RUNNING
.SET_TX:
    MOV H, B
    MOV L, C
    SHLD TXTPTR
    RET

STMT_ON:
    CALL SKIP_SP
    CPI TOK_ERROR
    JZ STMT_ON_ERROR
    CALL EVAL_INT               ; HL = 1-based selector
    PUSH H
    CALL SKIP_SP
    CPI TOK_GOTO
    JZ .IS_G
    CPI TOK_GOSUB
    JNZ ERR_SN
.IS_G:
    MOV B, A                    ; B = TOK_GOTO or TOK_GOSUB
    INX H
    SHLD TXTPTR
    POP D                       ; DE = selector (1..N)
    MOV A, D
    ORA A
    JM .SKIP_REST               ; <= 0 -> ignore
    ORA E
    JZ .SKIP_REST
    MOV C, E                    ; C = countdown
.SCAN:
    PUSH B
    CALL PARSE_LINENUM          ; HL = candidate line num
    POP B
    DCR C
    JZ .MATCHED
    CALL SKIP_SP
    CPI ','
    RNZ                         ; Fewer targets than index -> fall through!
    INX H
    SHLD TXTPTR
    JMP .SCAN
.MATCHED:
    ; Advance TXTPTR past remaining comma-separated targets so GOSUB returns after ON!
    PUSH H                      ; Save target line num
    PUSH B                      ; Save GOTO/GOSUB flag in B
    CALL .SKIP_REST
    POP B
    POP H
    MOV A, B
    CPI TOK_GOSUB
    JZ .DO_GOSUB
    JMP JUMP_TO_LINE
.DO_GOSUB:
    PUSH H
    LHLD GOSUB_SP
    XCHG
    LXI H, GOSUB_STK + (MAX_GOSUB * 4)
    CALL RT_ICMP
    JNC ERR_OM
    LHLD TXTPTR
    XCHG
    MOV M, E
    INX H
    MOV M, D
    INX H
    XCHG
    LHLD CUR_LINE_PTR
    XCHG
    MOV M, E
    INX H
    MOV M, D
    INX H
    SHLD GOSUB_SP
    POP H
    JMP JUMP_TO_LINE
.SKIP_REST:
    LHLD TXTPTR
.SRL:
    MOV A, M
    ORA A
    JZ .SRD
    CPI ':'
    JZ .SRD
    INX H
    JMP .SRL
.SRD:
    SHLD TXTPTR
    RET

; ----------------------------------------------------------------------------
; IF cond THEN stmt/linenum [ELSE stmt/linenum]
; ----------------------------------------------------------------------------
STMT_IF:
    CALL EVAL_EXPR
    ; Determine truthiness (non-zero = TRUE)
    LDA VAL_TYPE
    CPI TY_STR
    JZ ERR_TM
    CPI TY_INT
    JZ .CHK_I
    LDA FAC+3
    JMP .GOT_COND
.CHK_I:
    LHLD IVAL
    MOV A, H
    ORA L
.GOT_COND:
    PUSH PSW                    ; Save Z flag (Z=1 -> FALSE, Z=0 -> TRUE)
    CALL SKIP_SP
    CPI TOK_THEN
    JZ .EAT_TH
    CPI TOK_GOTO
    JNZ ERR_SN
    ; "IF cond GOTO line" -> leave TOK_GOTO if true? Better: handle both!
    INX H
    SHLD TXTPTR
    POP PSW
    JZ .FIND_ELSE
    JMP STMT_GOTO
.EAT_TH:
    INX H
    SHLD TXTPTR
    POP PSW
    JZ .FIND_ELSE
    ; TRUE branch: if starts with digit -> implicit GOTO, else execute statement(s)
    CALL SKIP_SP
    CALL IS_DIGIT
    JC STMT_GOTO
    RET                         ; RUN_LOOP continues executing the THEN statements!
.FIND_ELSE:
    ; Scan forward on current line for matching TOK_ELSE (tracking nested TOK_IF!)
    MVI B, 0                    ; Nesting depth
    LHLD TXTPTR
.ELOOP:
    MOV A, M
    ORA A
    JZ .NO_ELSE
    CPI '"'
    JNZ .CHK_IF
.QSKIP:
    INX H
    MOV A, M
    ORA A
    JZ .NO_ELSE
    CPI '"'
    JNZ .QSKIP
    INX H
    JMP .ELOOP
.CHK_IF:
    CPI TOK_IF
    JNZ .CHK_EL
    INR B
    INX H
    JMP .ELOOP
.CHK_EL:
    CPI TOK_ELSE
    JNZ .ENEXT
    MOV A, B
    ORA A
    JZ .FOUND_ELSE
    DCR B
.ENEXT:
    INX H
    JMP .ELOOP
.FOUND_ELSE:
    INX H
    SHLD TXTPTR
    CALL SKIP_SP
    CALL IS_DIGIT
    JC STMT_GOTO
    RET                         ; RUN_LOOP executes ELSE statement(s)!
.NO_ELSE:
    SHLD TXTPTR                 ; Points at NUL -> end of line
    RET

; ----------------------------------------------------------------------------
; FOR var = start TO limit [STEP step]  /  NEXT [var]
; Supports BOTH fast TY_INT and TY_FLT loop variables!
; Entry layout on FOR_STK (16 bytes):
;   +0..1 : var_slot (2B)
;   +2    : var_type (1B: TY_INT or TY_FLT)
;   +3    : reserved
;   +4..7 : step (int16 in +4..5 or MBF32 in +4..7)
;   +8..11: limit (int16 in +8..9 or MBF32 in +8..11)
;   +12..13: loop_txtptr
;   +14..15: loop_line_ptr
; ----------------------------------------------------------------------------
STMT_FOR:
    CALL PARSE_IDENT
    JNC ERR_SN
    LDA IDENT_TYPE
    CPI TY_STR
    JZ ERR_TM
    CALL FIND_SCALAR            ; HL = var_slot, A = var_type
    SHLD .F_SLOT
    STA .F_TYPE
    CALL SKIP_SP
    CPI '='
    JNZ ERR_SN
    INX H
    SHLD TXTPTR
    ; Evaluate start value and store into var_slot
    LDA .F_TYPE
    CPI TY_INT
    JZ .START_I
    CALL EVAL_FLT
    LHLD .F_SLOT
    CALL RT_FSTF
    JMP .PARSE_TO
.START_I:
    CALL EVAL_INT
    XCHG
    LHLD .F_SLOT
    MOV M, E
    INX H
    MOV M, D
.PARSE_TO:
    CALL SKIP_SP
    CPI TOK_TO
    JNZ ERR_SN
    INX H
    SHLD TXTPTR
    ; Evaluate limit
    LDA .F_TYPE
    CPI TY_INT
    JZ .LIM_I
    CALL EVAL_FLT
    LXI H, .F_LIM
    CALL RT_FSTF
    JMP .PARSE_STEP
.LIM_I:
    CALL EVAL_INT
    SHLD .F_LIM
.PARSE_STEP:
    CALL SKIP_SP
    CPI TOK_STEP
    JNZ .DEF_STEP
    INX H
    SHLD TXTPTR
    LDA .F_TYPE
    CPI TY_INT
    JZ .STEP_I
    CALL EVAL_FLT
    LXI H, .F_STEP
    CALL RT_FSTF
    JMP .PUSH_FOR
.STEP_I:
    CALL EVAL_INT
    SHLD .F_STEP
    JMP .PUSH_FOR
.DEF_STEP:
    LDA .F_TYPE
    CPI TY_INT
    JZ .DEF_SI
    LXI H, FP_ONE
    LXI D, .F_STEP
    CALL RT_FMOV4
    JMP .PUSH_FOR
.DEF_SI:
    LXI H, 1
    SHLD .F_STEP
.PUSH_FOR:
    ; If a FOR entry with the SAME var_slot is already on stack, pop down to it!
    LHLD FOR_SP
.DEDUP:
    LXI D, FOR_STK
    MOV A, L
    CMP E
    JNZ .DD_CHK
    MOV A, H
    CMP D
    JZ .DO_PUSH
.DD_CHK:
    LXI D, -FOR_ENTRY_SZ
    DAD D                       ; HL -> entry
    MOV E, M
    INX H
    MOV D, M
    DCX H
    PUSH H
    LHLD .F_SLOT
    MOV A, L
    CMP E
    JNZ .DD_NO
    MOV A, H
    CMP D
    JNZ .DD_NO
    POP H                       ; Match -> reuse stack from HL!
    SHLD FOR_SP
    JMP .DO_PUSH
.DD_NO:
    POP H
    JMP .DEDUP
.DO_PUSH:
    LHLD FOR_SP
    XCHG
    LXI H, FOR_STK + (MAX_FOR * FOR_ENTRY_SZ)
    CALL RT_ICMP
    JNC ERR_OM
    ; Write 16-byte entry at DE (= FOR_SP)
    LHLD .F_SLOT
    MOV A, L
    STAX D
    INX D
    MOV A, H
    STAX D
    INX D
    LDA .F_TYPE
    STAX D
    INX D
    XRA A
    STAX D
    INX D
    LXI H, .F_STEP
    CALL RT_FMOV4
    INX D
    LXI H, .F_LIM
    CALL RT_FMOV4
    INX D
    LHLD TXTPTR
    MOV A, L
    STAX D
    INX D
    MOV A, H
    STAX D
    INX D
    LHLD CUR_LINE_PTR
    MOV A, L
    STAX D
    INX D
    MOV A, H
    STAX D
    INX D
    XCHG
    SHLD FOR_SP
    RET

.F_SLOT: DW 0
.F_TYPE: DB 0
.F_STEP: DS 4
.F_LIM:  DS 4

STMT_NEXT:
    ; Optional variable name (and optional comma-separated list: NEXT J, I)
.NEXT_ONE:
    CALL SKIP_SP
    LXI H, 0
    SHLD .N_WANT_SLOT
    CALL IS_ALPHA
    JNC .POP_TOP
    CALL PARSE_IDENT
    CALL FIND_SCALAR
    SHLD .N_WANT_SLOT
.POP_TOP:
    LHLD FOR_SP
.FIND_ENTRY:
    LXI D, FOR_STK
    MOV A, L
    CMP E
    JNZ .FE_OK
    MOV A, H
    CMP D
    JZ ERR_NF                   ; NEXT without FOR
.FE_OK:
    LXI D, -FOR_ENTRY_SZ
    DAD D                       ; HL -> top FOR entry
    SHLD .N_ENT
    ; Check if matches .N_WANT_SLOT (if specified)
    PUSH H
    LHLD .N_WANT_SLOT
    MOV A, H
    ORA L
    POP H
    JZ .USE_ENT
    MOV E, M
    INX H
    MOV D, M
    DCX H
    PUSH H
    LHLD .N_WANT_SLOT
    MOV A, L
    CMP E
    JNZ .DROP_INNER
    MOV A, H
    CMP D
    JZ .MATCH_ENT
.DROP_INNER:
    POP H
    SHLD FOR_SP                 ; Discard inner unclosed FOR loop
    JMP .FIND_ENTRY
.MATCH_ENT:
    POP H
.USE_ENT:
    ; HL = .N_ENT -> [slot(2), type(1), 0, step(4), lim(4), txtptr(2), line_ptr(2)]
    MOV E, M
    INX H
    MOV D, M                    ; DE = var_slot
    INX H
    MOV A, M                    ; A = var_type
    CPI TY_INT
    JZ .NEXT_INT
    ; --- Float NEXT ---
    PUSH D                      ; Save var_slot
    XCHG
    CALL RT_FLDF                ; FAC = var
    LHLD .N_ENT
    LXI D, 4
    DAD D
    CALL RT_FLDA                ; FARG = step
    CALL RT_FADD                ; FAC = var + step
    POP H                       ; HL = var_slot
    CALL RT_FSTF                ; Store updated var
    ; Compare updated var (in FAC) with limit (at entry+8)
    LHLD .N_ENT
    LXI D, 8
    DAD D
    CALL RT_FLDA                ; FARG = limit
    CALL RT_FCMP                ; FARG (limit) vs FAC (var)
    ; Check sign of step (entry+4+2 bit 7):
    ;   If step >= 0: continue while var <= limit (i.e. limit >= var -> NC!)
    ;   If step < 0 : continue while var >= limit (i.e. limit <= var -> C or Z!)
    PUSH PSW
    LHLD .N_ENT
    LXI D, 6
    DAD D
    MOV A, M                    ; step sign byte
    ORA A
    JM .F_NEG_STEP
    POP PSW
    JNC .DO_LOOP                ; limit >= var -> keep looping!
    JMP .EXIT_LOOP
.F_NEG_STEP:
    POP PSW
    JC .DO_LOOP                 ; limit < var -> keep looping!
    JZ .DO_LOOP                 ; limit == var -> keep looping!
    JMP .EXIT_LOOP

    ; --- Fast 16-bit Integer NEXT ---
.NEXT_INT:
    ; DE = var_slot
    LDAX D
    MOV L, A
    INX D
    LDAX D
    MOV H, A
    DCX D                       ; HL = current var, DE = var_slot
    PUSH D                      ; Save var_slot
    PUSH H                      ; Save current var
    LHLD .N_ENT
    LXI D, 4
    DAD D
    MOV E, M
    INX H
    MOV D, M                    ; DE = step (int16)
    POP H                       ; HL = current var
    DAD D                       ; HL = var + step
    XCHG                        ; DE = new var (keep step sign from entry!)
    POP H                       ; HL = var_slot
    MOV M, E
    INX H
    MOV M, D                    ; Store new var!
    ; Compare DE (new var) vs limit (at entry+8..9)
    LHLD .N_ENT
    LXI D, 8
    DAD D
    MOV C, M
    INX H
    MOV B, M                    ; BC = limit
    ; Reload DE = new var from slot
    LHLD .N_ENT
    MOV E, M
    INX H
    MOV D, M
    XCHG                        ; HL = var_slot
    MOV E, M
    INX H
    MOV D, M                    ; DE = new var
    MOV H, B
    MOV L, C                    ; HL = limit
    CALL RT_ICMP                ; Compare DE (new var) vs HL (limit)
    PUSH PSW
    LHLD .N_ENT
    LXI D, 5
    DAD D
    MOV A, M                    ; High byte of step (bit 7 = sign)
    ORA A
    JM .I_NEG_STEP
    POP PSW
    JC .DO_LOOP                 ; new_var < limit
    JZ .DO_LOOP                 ; new_var == limit
    JMP .EXIT_LOOP
.I_NEG_STEP:
    POP PSW
    JNC .DO_LOOP                ; new_var >= limit
.EXIT_LOOP:
    ; Pop FOR entry and check for comma (NEXT J, I)
    LHLD .N_ENT
    SHLD FOR_SP
    CALL SKIP_SP
    CPI ','
    RNZ
    INX H
    SHLD TXTPTR
    JMP .NEXT_ONE
.DO_LOOP:
    ; Jump back to loop_txtptr / loop_line_ptr (entry+12..15)
    LHLD .N_ENT
    LXI D, 12
    DAD D
    MOV E, M
    INX H
    MOV D, M
    XCHG
    SHLD TXTPTR
    XCHG
    INX H
    MOV E, M
    INX H
    MOV D, M
    XCHG
    SHLD CUR_LINE_PTR
    MOV A, H
    ORA L
    RZ
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    XCHG
    SHLD CUR_LINE_NUM
    RET

.N_WANT_SLOT: DW 0
.N_ENT:       DW 0

; ----------------------------------------------------------------------------
; WHILE cond ... WEND
; ----------------------------------------------------------------------------
STMT_WHILE:
    ; Save pointer to condition (right after TOK_WHILE)
    LHLD TXTPTR
    PUSH H
    CALL EVAL_EXPR
    LDA VAL_TYPE
    CPI TY_STR
    JZ ERR_TM
    CPI TY_INT
    JZ .WI
    LDA FAC+3
    JMP .WCHK
.WI:
    LHLD IVAL
    MOV A, H
    ORA L
.WCHK:
    POP B                       ; BC = cond_txtptr
    ; Deduplicate: if this WHILE is already on WHILE_STK (e.g. after GOTO out), pop down to it
    PUSH PSW
    LHLD WHILE_SP
.WDEDUP:
    LXI D, WHILE_STK
    MOV A, L
    CMP E
    JNZ .WDD_CHK
    MOV A, H
    CMP D
    JZ .WDD_DONE
.WDD_CHK:
    DCX H
    DCX H
    DCX H
    DCX H                       ; HL -> entry [cond_txtptr(2), line_ptr(2)]
    MOV A, M
    CMP C
    JNZ .WDEDUP
    INX H
    MOV A, M
    DCX H
    CMP B
    JNZ .WDEDUP
    SHLD WHILE_SP
.WDD_DONE:
    POP PSW
    ORA A
    JZ .SKIP_TO_WEND
    ; Push (cond_txtptr, CUR_LINE_PTR) onto WHILE_STK
    LHLD WHILE_SP
    XCHG
    LXI H, WHILE_STK + (MAX_WHILE * 4)
    CALL RT_ICMP
    JNC ERR_OM
    XCHG                        ; HL = WHILE_SP
    MOV M, C
    INX H
    MOV M, B
    INX H
    XCHG
    LHLD CUR_LINE_PTR
    XCHG
    MOV M, E
    INX H
    MOV M, D
    INX H
    SHLD WHILE_SP
    RET
.SKIP_TO_WEND:
    ; Scan forward across lines for matching TOK_WEND (tracking nested TOK_WHILE)
    MVI B, 0
.SW_SCAN:
    LHLD TXTPTR
.SW_LINE:
    MOV A, M
    ORA A
    JZ .SW_NEXTLINE
    CPI '"'
    JNZ .SW_TOK
.SW_Q:
    INX H
    MOV A, M
    ORA A
    JZ .SW_NEXTLINE
    CPI '"'
    JNZ .SW_Q
    INX H
    JMP .SW_LINE
.SW_TOK:
    CPI TOK_REM
    JZ .SW_NEXTLINE
    CPI TOK_WHILE
    JNZ .SW_WEND
    INR B
    INX H
    JMP .SW_LINE
.SW_WEND:
    CPI TOK_WEND
    JNZ .SW_ADV
    MOV A, B
    ORA A
    JZ .SW_FOUND
    DCR B
.SW_ADV:
    INX H
    JMP .SW_LINE
.SW_FOUND:
    INX H
    SHLD TXTPTR
    RET
.SW_NEXTLINE:
    LDA RUNNING
    ORA A
    JZ ERR_WH                   ; WHILE without WEND
    LHLD CUR_LINE_PTR
    MOV E, M
    INX H
    MOV D, M
    MOV A, D
    ORA E
    JZ ERR_WH
    XCHG
    SHLD CUR_LINE_PTR
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    XCHG
    SHLD CUR_LINE_NUM
    XCHG
    INX H
    SHLD TXTPTR
    JMP .SW_SCAN

STMT_WEND:
    LHLD WHILE_SP
    LXI D, WHILE_STK
    MOV A, L
    CMP E
    JNZ .OK
    MOV A, H
    CMP D
    JZ ERR_WE                   ; WEND without WHILE
.OK:
    ; Peek top of WHILE_STK, re-evaluate condition!
    DCX H
    MOV D, M
    DCX H
    MOV E, M                    ; DE = cond_line_ptr
    DCX H
    MOV B, M
    DCX H
    MOV C, M                    ; BC = cond_txtptr
    ; Save current position in case condition is false
    PUSH H                      ; HL = popped WHILE_SP
    LHLD TXTPTR
    PUSH H
    LHLD CUR_LINE_PTR
    PUSH H
    ; Jump temporarily to condition and evaluate
    MOV H, B
    MOV L, C
    SHLD TXTPTR
    XCHG
    SHLD CUR_LINE_PTR
    CALL EVAL_EXPR
    LDA VAL_TYPE
    CPI TY_INT
    JZ .CI
    LDA FAC+3
    JMP .CC
.CI:
    LHLD IVAL
    MOV A, H
    ORA L
.CC:
    ORA A
    JZ .WEND_DONE
    ; Still TRUE! Discard saved WEND position, keep WHILE_STK intact, continue after cond!
    POP H
    POP H
    POP H
    ; Update CUR_LINE_NUM from CUR_LINE_PTR
    LHLD CUR_LINE_PTR
    MOV A, H
    ORA L
    RZ
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    XCHG
    SHLD CUR_LINE_NUM
    RET
.WEND_DONE:
    POP H
    SHLD CUR_LINE_PTR
    POP H
    SHLD TXTPTR
    POP H
    SHLD WHILE_SP
    RET

; ----------------------------------------------------------------------------
; DIM var(d1 [, d2]), ...
; ----------------------------------------------------------------------------
STMT_DIM:
.LOOP:
    CALL PARSE_IDENT
    JNC ERR_SN
    CALL EXPECT_LP
    CALL PUSH_IDENT
    CALL EVAL_INT
    ; count1 = max1 + 1 - RT_OPT_BASE (require max1 >= RT_OPT_BASE!)
    MOV A, H
    ORA A
    JM ERR_BS
    INX H
    LDA RT_OPT_BASE
    ORA A
    JZ .D1_OK
    DCX H
    MOV A, H
    ORA L
    JZ ERR_BS
.D1_OK:
    PUSH H
    CALL SKIP_SP
    CPI ','
    JNZ .ONE_D
    INX H
    SHLD TXTPTR
    CALL EVAL_INT
    MOV A, H
    ORA A
    JM ERR_BS
    INX H
    LDA RT_OPT_BASE
    ORA A
    JZ .D2_OK
    DCX H
    MOV A, H
    ORA L
    JZ ERR_BS
.D2_OK:
    PUSH H
    MVI A, 2
    JMP .CLOSE
.ONE_D:
    LXI H, 1
    PUSH H
    MVI A, 1
.CLOSE:
    STA .ND
    CALL EXPECT_RP
    POP H                       ; HL = d2
    POP D                       ; DE = d1
    CALL POP_IDENT
    PUSH D
    PUSH H
    CALL FIND_ARRAY
    POP H
    POP D
    JC ERR_DD                   ; Duplicate DIM
    LDA .ND
    CALL CREATE_ARRAY
    CALL SKIP_SP
    CPI ','
    RNZ
    INX H
    SHLD TXTPTR
    JMP .LOOP
.ND: DB 0

; ----------------------------------------------------------------------------
; CLEAR / DEFINT / DEFSNG / DEFSTR / SWAP / DEF FN
; ----------------------------------------------------------------------------
STMT_CLEAR:
    CALL EXEC_RESET_STACKS
    JMP VARS_CLEAR

STMT_DEFINT:
    MVI A, TY_INT
    JMP DO_DEFTYPE
STMT_DEFSNG:
    MVI A, TY_FLT
    JMP DO_DEFTYPE
STMT_DEFSTR:
    MVI A, TY_STR
DO_DEFTYPE:
    STA .DT
.LOOP:
    CALL SKIP_SP
    CALL IS_ALPHA
    JNC ERR_SN
    CALL RT_TOUPPER
    SUI 'A'
    MOV B, A                    ; start letter 0..25
    MOV C, A                    ; end letter default = start
    INX H
    SHLD TXTPTR
    CALL SKIP_SP
    CPI '-'
    JNZ .FILL
    INX H
    SHLD TXTPTR
    CALL SKIP_SP
    CALL IS_ALPHA
    JNC ERR_SN
    CALL RT_TOUPPER
    SUI 'A'
    MOV C, A                    ; end letter
    INX H
    SHLD TXTPTR
.FILL:
    ; Set DEF_TYPES[B..C] = .DT
    LXI H, DEF_TYPES
    MOV E, B
    MVI D, 0
    DAD D
    LDA .DT
    MOV D, A
.FL:
    MOV M, D
    MOV A, B
    CMP C
    JZ .NEXT
    INR B
    INX H
    JMP .FL
.NEXT:
    CALL SKIP_SP
    CPI ','
    RNZ
    INX H
    SHLD TXTPTR
    JMP .LOOP
.DT: DB 0

STMT_SWAP:
    CALL GET_LVALUE             ; HL = slot1, A = type1, B = is_2b1
    PUSH H
    PUSH PSW
    CALL EXPECT_COMMA
    CALL GET_LVALUE             ; HL = slot2, A = type2, B = is_2b2
    POP D                       ; D = type1
    CMP D
    JNZ ERR_TM
    POP D                       ; DE = slot1, HL = slot2
    ; Swap 2 bytes if TY_INT, 4 bytes otherwise
    MVI C, 4
    CPI TY_INT
    JNZ .SWL
    MVI C, 2
.SWL:
    MOV B, M
    LDAX D
    MOV M, A
    MOV A, B
    STAX D
    INX H
    INX D
    DCR C
    JNZ .SWL
    RET

; DEF FN<letter>(param) = expr
STMT_DEF:
    CALL SKIP_SP
    CPI TOK_USR
    JZ STMT_DEF_USR
    CPI TOK_FN
    JNZ ERR_SN
    INX H
    SHLD TXTPTR
    CALL SKIP_SP
    CALL IS_ALPHA
    JNC ERR_SN
    CALL RT_TOUPPER
    STA .FN_CH
    INX H
    SHLD TXTPTR
    CALL EXPECT_LP
    CALL PARSE_IDENT
    JNC ERR_SN
    CALL EXPECT_RP
    CALL SKIP_SP
    CPI '='
    JNZ ERR_SN
    INX H
    SHLD TXTPTR
    ; Find existing or free slot in FN_TABLE
    LXI H, FN_TABLE
    MVI C, MAX_FNS
    LXI D, 0                    ; First free slot
.SEARCH:
    MOV A, M
    MOV B, A
    LDA .FN_CH
    CMP B
    JZ .USE_SLOT
    PUSH H
    PUSH D
    LXI D, 21
    DAD D
    MOV A, M
    POP D
    POP H
    ORA A
    JNZ .SNEXT
    ; Free slot: record if DE == 0
    MOV A, D
    ORA E
    JNZ .SNEXT
    MOV D, H
    MOV E, L
.SNEXT:
    PUSH D
    LXI D, FN_ENTRY_SZ
    DAD D
    POP D
    DCR C
    JNZ .SEARCH
    MOV A, D
    ORA E
    JZ ERR_OM
    MOV H, D
    MOV L, E
.USE_SLOT:
    ; Write [fn_ch, param_len, param_type, param_name(16), body_ptr(2), active=1]
    LDA .FN_CH
    MOV M, A
    INX H
    LDA IDENT_LEN
    MOV M, A
    INX H
    LDA IDENT_TYPE
    MOV M, A
    INX H
    LXI D, IDENT_BUF
    MVI B, 16
.CP:
    LDAX D
    MOV M, A
    INX H
    INX D
    DCR B
    JNZ .CP
    XCHG
    LHLD TXTPTR                 ; Body expr starts here!
    XCHG
    MOV M, E
    INX H
    MOV M, D
    INX H
    MVI M, 1                    ; active = 1
    ; Skip rest of DEF FN statement (to ':' or NUL)
    JMP STMT_DATA
.FN_CH: DB 0

; ----------------------------------------------------------------------------
; READ / RESTORE
; ----------------------------------------------------------------------------
STMT_RESTORE:
    CALL SKIP_SP
    ORA A
    JZ .TO_START
    CPI ':'
    JZ .TO_START
    CALL PARSE_LINENUM
    CALL FIND_LINE
    JNC ERR_UL
    SHLD DATA_LINE_PTR
    LXI H, 0
    SHLD DATA_PTR
    RET
.TO_START:
    LXI H, 0
    SHLD DATA_LINE_PTR
    SHLD DATA_PTR
    RET

STMT_READ:
.LOOP:
    CALL GET_LVALUE             ; HL = slot, A = type, B = is_2b
    PUSH H
    PUSH B
    PUSH PSW
    ; Advance DATA_PTR to next DATA item
    CALL FIND_NEXT_DATA
    ; Parse item at (DATA_PTR) into target type (on stack)
    POP PSW                     ; target type
    PUSH PSW
    LHLD DATA_PTR
    ; Skip leading spaces
.DSP:
    MOV A, M
    CPI ' '
    JNZ .DAT_START
    INX H
    JMP .DSP
.DAT_START:
    POP PSW
    PUSH PSW
    CPI TY_STR
    JZ .READ_STR
    ; Numeric DATA item -> parse with RT_ATOF!
    CALL RT_ATOF                ; FAC = value, HL = after number
    SHLD DATA_PTR
    MVI A, TY_FLT
    STA VAL_TYPE
    JMP .STORE_IT
.READ_STR:
    MOV A, M
    CPI '"'
    JZ .QUOTED
    ; Unquoted string up to ',' or ':' or NUL
    PUSH H
    MVI B, 0
.UQL:
    MOV A, M
    ORA A
    JZ .UQ_DONE
    CPI ','
    JZ .UQ_DONE
    CPI ':'
    JZ .UQ_DONE
    INX H
    INR B
    JMP .UQL
.UQ_DONE:
    SHLD DATA_PTR
    POP H
    MOV A, B
    CALL RT_SMK_LIT
    SHLD SVAL
    MVI A, TY_STR
    STA VAL_TYPE
    JMP .STORE_IT
.QUOTED:
    INX H
    PUSH H
    MVI B, 0
.QL:
    MOV A, M
    ORA A
    JZ .Q_DONE
    CPI '"'
    JZ .Q_END
    INX H
    INR B
    JMP .QL
.Q_END:
    INX H
.Q_DONE:
    SHLD DATA_PTR
    POP H
    MOV A, B
    CALL RT_SMK_LIT
    SHLD SVAL
    MVI A, TY_STR
    STA VAL_TYPE
.STORE_IT:
    ; Skip trailing spaces and optional ',' in DATA
    LHLD DATA_PTR
.TSP:
    MOV A, M
    CPI ' '
    JNZ .CHK_DC
    INX H
    JMP .TSP
.CHK_DC:
    CPI ','
    JNZ .END_DITEM
    INX H
    SHLD DATA_PTR
    JMP .DO_ST
.END_DITEM:
    ; End of this DATA statement -> clear DATA_PTR so next READ searches onward
    LXI H, 0
    SHLD DATA_PTR
.DO_ST:
    POP PSW                     ; target type
    POP B                       ; is_2b
    POP H                       ; slot
    CALL STORE_VAL_TO_SLOT
    CALL SKIP_SP
    CPI ','
    RNZ
    INX H
    SHLD TXTPTR
    JMP .LOOP

; Ensure DATA_PTR points to an active DATA item, scanning program lines if needed.
FIND_NEXT_DATA:
    LHLD DATA_PTR
    MOV A, H
    ORA L
    RNZ                         ; Already inside a DATA statement
    ; Determine line to start searching from
    LHLD DATA_LINE_PTR
    MOV A, H
    ORA L
    JNZ .HAVE_LINE
    ; Start from first program line
    LHLD PROG_START_PTR
    JMP .SCAN_LINE
.HAVE_LINE:
    ; If DATA_PTR was 0 after finishing a line, move to next line unless RESTORE just set it!
    ; Check if we already scanned this line by checking DATA_LINE_SEARCH flag:
    ; Simpler: when RESTORE sets DATA_LINE_PTR, it sets DATA_RESUMED=1 so we search that line first!
    ; Even simpler: scan from DATA_LINE_PTR starting at line+4; after finishing a DATA line,
    ; set DATA_LINE_PTR to next_ptr immediately!
.SCAN_LINE:
    MOV A, H
    ORA L
    JZ ERR_OD                   ; Out of DATA
    MOV E, M
    INX H
    MOV D, M                    ; DE = next_ptr
    MOV A, D
    ORA E
    JZ ERR_OD                   ; End of program sentinel (0000H)
    SHLD .SAVE_NEXT_HDR         ; Wait: DE is next_ptr! Save DE!
    XCHG
    SHLD DATA_LINE_PTR          ; Next time we'll continue from next_ptr!
    XCHG
    INX H
    INX H
    INX H                       ; HL -> first token of this line (skip line_num)
    ; Scan line for TOK_DATA (respecting quotes/REM)
.SL:
    MOV A, M
    ORA A
    JZ .NEXT_L
    CPI TOK_REM
    JZ .NEXT_L
    CPI '"'
    JNZ .CHK_DT
.SQ:
    INX H
    MOV A, M
    ORA A
    JZ .NEXT_L
    CPI '"'
    JNZ .SQ
    INX H
    JMP .SL
.CHK_DT:
    CPI TOK_DATA
    JZ .FOUND_DT
    INX H
    JMP .SL
.FOUND_DT:
    INX H
    SHLD DATA_PTR
    RET
.NEXT_L:
    LHLD DATA_LINE_PTR
    JMP .SCAN_LINE
.SAVE_NEXT_HDR: DW 0

; ----------------------------------------------------------------------------
; INPUT [#n, var...] | ["prompt";] var1, var2...
; ----------------------------------------------------------------------------
STMT_INPUT:
    CALL SKIP_SP
    CPI '#'
    JZ STMT_INPUT_FILE
    MVI B, 1                    ; 1 = print "? "
    CPI '"'
    JNZ .PROMPT
    ; Print prompt string literal
    INX H
.PL:
    MOV A, M
    ORA A
    JZ .P_END
    CPI '"'
    JZ .P_Q
    CALL RT_PUTCH
    INX H
    JMP .PL
.P_Q:
    INX H
.P_END:
    SHLD TXTPTR
    CALL SKIP_SP
    CPI ';'
    JZ .EAT_SEMI
    CPI ','
    JNZ ERR_SN
    MVI B, 0                    ; Comma suppresses "? "
.EAT_SEMI:
    INX H
    SHLD TXTPTR
.PROMPT:
    MOV A, B
    ORA A
    JZ .READ_LINE
    MVI A, '?'
    CALL RT_PUTCH
    MVI A, ' '
    CALL RT_PUTCH
.READ_LINE:
    LXI H, INPUT_LINE_BUF
    CALL RT_READLINE
    LXI H, INPUT_LINE_BUF
    SHLD .IPTR
.VLOOP:
    CALL GET_LVALUE             ; HL = slot, A = type, B = is_2b
    PUSH H
    PUSH B
    PUSH PSW
    LHLD .IPTR
.ISP:
    MOV A, M
    CPI ' '
    JNZ .ISTART
    INX H
    JMP .ISP
.ISTART:
    POP PSW
    PUSH PSW
    CPI TY_STR
    JZ .IN_STR
    CALL RT_ATOF
    SHLD .IPTR
    MVI A, TY_FLT
    STA VAL_TYPE
    JMP .IN_STORE
.IN_STR:
    PUSH H
    MVI B, 0
.ISL:
    MOV A, M
    ORA A
    JZ .IS_DONE
    CPI ','
    JZ .IS_DONE
    INX H
    INR B
    JMP .ISL
.IS_DONE:
    SHLD .IPTR
    POP H
    MOV A, B
    CALL RT_SMK_LIT
    SHLD SVAL
    MVI A, TY_STR
    STA VAL_TYPE
.IN_STORE:
    ; Skip comma in input buffer if present
    LHLD .IPTR
    MOV A, M
    CPI ','
    JNZ .IN_ST2
    INX H
    SHLD .IPTR
.IN_ST2:
    POP PSW
    POP B
    POP H
    CALL STORE_VAL_TO_SLOT
    CALL SKIP_SP
    CPI ','
    RNZ
    INX H
    SHLD TXTPTR
    JMP .VLOOP
.IPTR: DW 0

; ----------------------------------------------------------------------------
; POKE / OUT / SOUND / BEEP / PAUSE / RANDOMIZE
; ----------------------------------------------------------------------------
STMT_POKE:
    CALL EVAL_INT
    PUSH H                      ; addr
    CALL EXPECT_COMMA
    CALL EVAL_INT               ; val in L
    POP D                       ; DE = addr
    MOV A, L
    STAX D
    RET

STMT_OUT:
    CALL EVAL_INT
    PUSH H                      ; port in L
    CALL EXPECT_COMMA
    CALL EVAL_INT               ; val in L
    POP D
    MOV A, E
    STA .OUT_PORT
    MOV A, L
    JMP .DO_OUT
.DO_OUT:
    DB 0D3H                     ; OUT opcode
.OUT_PORT:
    DB 0
    RET

STMT_SOUND:
    CALL EVAL_INT
    PUSH H                      ; freq
    CALL EXPECT_COMMA
    CALL EVAL_INT               ; dur in HL
    POP D                       ; DE = freq
    JMP RT_SOUND

STMT_BEEP:
    JMP RT_BEEP

; KEYBEEP [ON | OFF | expr]  (no arg = toggle PMD 85-3 keyboard click via PC2)
STMT_KEYBEEP:
    CALL SKIP_SP
    ORA A
    JZ RT_KEYBEEP_TOG
    CPI ':'
    JZ RT_KEYBEEP_TOG
    CPI TOK_ELSE
    JZ RT_KEYBEEP_TOG
    CPI TOK_ON
    JNZ .KB_CHK_OFF
    INX H
    SHLD TXTPTR
    MVI A, 1
    JMP RT_KEYBEEP_SET
.KB_CHK_OFF:
    ; Check literal keyword "OFF" followed by non-identifier char
    CPI 'O'
    JNZ .KB_EXPR
    PUSH H
    INX H
    MOV A, M
    CPI 'F'
    JNZ .KB_NO_OFF
    INX H
    MOV A, M
    CPI 'F'
    JNZ .KB_NO_OFF
    INX H
    MOV A, M
    CALL IS_IDENT_CHAR
    JC .KB_NO_OFF
    POP D                       ; Discard saved HL
    SHLD TXTPTR
    XRA A
    JMP RT_KEYBEEP_SET
.KB_NO_OFF:
    POP H
.KB_EXPR:
    CALL EVAL_INT
    MOV A, H
    ORA L
    JMP RT_KEYBEEP_SET

STMT_PAUSE:
    CALL EVAL_INT
    JMP RT_PAUSE

STMT_RANDOMIZE:
    CALL SKIP_SP
    ORA A
    JZ .DEF
    CPI ':'
    JZ .DEF
    CALL EVAL_INT
    SHLD RND_SEED
    RET
.DEF:
    LHLD RND_SEED
    LXI D, 1337
    DAD D
    SHLD RND_SEED
    RET

; ----------------------------------------------------------------------------
; Graphics & Screen Statements (Direct PMD-85-3 VRAM!)
; ----------------------------------------------------------------------------
STMT_CLS:
    JMP RT_GCLS

STMT_SCREEN:
    CALL EVAL_INT
    MOV A, L
    ANI 01H
    STA RT_CON_MODE
    RET

STMT_LOCATE:
    CALL EVAL_INT               ; row (1-based GW-BASIC or 0-based -> clamp 0..31; support 1-based if >=1!)
    MOV A, L
    ORA A
    JZ .R0
    DCR A
.R0:
    CPI 32
    JC .ROK
    MVI A, 31
.ROK:
    STA RT_CON_ROW
    CALL SKIP_SP
    CPI ','
    RNZ
    INX H
    SHLD TXTPTR
    CALL EVAL_INT
    MOV A, L
    ORA A
    JZ .C0
    DCR A
.C0:
    CPI 48
    JC .COK
    MVI A, 47
.COK:
    STA RT_CON_COL
    RET

; COLOR fg [, mode]
STMT_COLOR:
    CALL EVAL_INT
    MOV A, L
    PUSH PSW
    MVI B, 0FFH                 ; Keep mode unless second arg given
    CALL SKIP_SP
    CPI ','
    JNZ .SET_C
    INX H
    SHLD TXTPTR
    CALL EVAL_INT
    MOV B, L
.SET_C:
    POP PSW
    JMP RT_GCOLOR

; Helper: Parse "(x, y)" applying WINDOW transform -> X in DE, Y in HL
PARSE_XY:
    CALL EXPECT_LP
    CALL EVAL_FLT
    CALL RT_GMAP_X
    PUSH H
    CALL EXPECT_COMMA
    CALL EVAL_FLT
    CALL RT_GMAP_Y
    PUSH H
    CALL EXPECT_RP
    POP H                       ; Y
    POP D                       ; X
    RET

; Helper: Parse optional ", color" -> temporarily applies color if present, returning CY=1 + saved color in A
PARSE_OPT_COLOR:
    CALL SKIP_SP
    CPI ','
    JNZ .NO_COL
    INX H
    SHLD TXTPTR
    CALL SKIP_SP
    CPI ','                     ; Empty color arg like LINE (0,0)-(10,10),,BF!
    JZ .NO_COL
    CALL EVAL_INT
    LDA GFX_COLOR
    PUSH PSW                    ; Save old color
    MOV A, L
    MVI B, 0FFH
    CALL RT_GCOLOR
    POP PSW
    STC
    RET
.NO_COL:
    ORA A                       ; CY=0
    RET

; PSET (x, y) [, c]
STMT_PSET:
    CALL PARSE_XY
    PUSH D
    PUSH H
    CALL PARSE_OPT_COLOR
    PUSH PSW                    ; CY = restored needed, A = old color
    ; Retrieve X (DE) and Y (HL) below saved PSW
    POP B                       ; BC = saved PSW (C = flags, B = old color)
    POP H
    POP D
    PUSH B
    CALL RT_GPSET
    POP B
    MOV A, C
    ANI 01H                     ; Check saved CY
    RZ
    MOV A, B
    STA GFX_COLOR
    RET

; PRESET (x, y)
STMT_PRESET:
    CALL PARSE_XY
    JMP RT_GPRESET

; LINE: handles BOTH "LINE INPUT ..." AND "LINE [(x1,y1)]-(x2,y2) [, c] [, B|BF]"!
STMT_LINE:
    CALL SKIP_SP
    CPI TOK_INPUT
    JZ STMT_LINE_INPUT
    ; Graphics LINE!
    CPI '-'
    JZ .USE_LAST
    CALL PARSE_XY
    SHLD GFX_Y1
    XCHG
    SHLD GFX_X1
    CALL SKIP_SP
    CPI '-'
    JNZ ERR_SN
    JMP .GOT_DASH
.USE_LAST:
    LHLD GFX_LAST_X
    SHLD GFX_X1
    LHLD GFX_LAST_Y
    SHLD GFX_Y1
.GOT_DASH:
    LHLD TXTPTR
    INX H
    SHLD TXTPTR
    CALL PARSE_XY
    SHLD GFX_Y2
    XCHG
    SHLD GFX_X2
    ; Optional ", color"
    XRA A
    STA .L_SAVED_FLAG
    CALL PARSE_OPT_COLOR
    JNC .CHK_BF
    STA .L_OLD_COL
    MVI A, 1
    STA .L_SAVED_FLAG
.CHK_BF:
    MVI C, 0                    ; 0=LINE, 1=BOX, 2=BOXF
    CALL SKIP_SP
    CPI ','
    JNZ .DRAW_L
    INX H
    SHLD TXTPTR
    CALL SKIP_SP
    CALL RT_TOUPPER
    CPI 'B'
    JNZ ERR_SN
    MVI C, 1
    INX H
    MOV A, M
    CALL RT_TOUPPER
    CPI 'F'
    JNZ .STORE_LTX
    MVI C, 2
    INX H
.STORE_LTX:
    SHLD TXTPTR
.DRAW_L:
    MOV A, C
    ORA A
    JZ .DO_LINE
    CPI 1
    JZ .DO_BOX
    CALL RT_GBOXF
    JMP .RESTORE_COL
.DO_BOX:
    CALL RT_GBOX
    JMP .RESTORE_COL
.DO_LINE:
    CALL RT_GLINE
.RESTORE_COL:
    LDA .L_SAVED_FLAG
    ORA A
    RZ
    LDA .L_OLD_COL
    STA GFX_COLOR
    RET
.L_SAVED_FLAG: DB 0
.L_OLD_COL:    DB 0

; LINE INPUT [#n,] ["prompt";] s$
STMT_LINE_INPUT:
    INX H
    SHLD TXTPTR
    CALL SKIP_SP
    CPI '#'
    JZ STMT_LINE_INPUT_FILE
    CPI '"'
    JNZ .LI_VAR
    INX H
.LIP:
    MOV A, M
    ORA A
    JZ .LIP_E
    CPI '"'
    JZ .LIP_Q
    CALL RT_PUTCH
    INX H
    JMP .LIP
.LIP_Q:
    INX H
.LIP_E:
    SHLD TXTPTR
    CALL SKIP_SP
    CPI ';'
    JZ .LI_SEP
    CPI ','
    JNZ ERR_SN
.LI_SEP:
    INX H
    SHLD TXTPTR
.LI_VAR:
    CALL GET_LVALUE
    CPI TY_STR
    JNZ ERR_TM
    PUSH H                      ; Save string var slot
    LXI H, INPUT_LINE_BUF
    CALL RT_READLINE            ; A = length
    LXI H, INPUT_LINE_BUF
    CALL RT_SMK_LIT
    SHLD SVAL
    MVI A, TY_STR
    STA VAL_TYPE
    POP H
    MVI A, TY_STR
    MVI B, 0
    JMP STORE_VAL_TO_SLOT

; CIRCLE (cx, cy), r [, c]
STMT_CIRCLE:
    CALL PARSE_XY
    SHLD GFX_Y1
    XCHG
    SHLD GFX_X1
    CALL EXPECT_COMMA
    CALL EVAL_INT
    SHLD GFX_R
    XRA A
    STA .C_SAVED
    CALL PARSE_OPT_COLOR
    JNC .DO_C
    STA .C_OLD
    MVI A, 1
    STA .C_SAVED
.DO_C:
    CALL RT_GCIRCLE
    LDA .C_SAVED
    ORA A
    RZ
    LDA .C_OLD
    STA GFX_COLOR
    RET
.C_SAVED: DB 0
.C_OLD:   DB 0

; PAINT (x, y) [, c]
STMT_PAINT:
    CALL PARSE_XY
    SHLD GFX_Y1
    XCHG
    SHLD GFX_X1
    XRA A
    STA .P_SAVED
    CALL PARSE_OPT_COLOR
    JNC .DO_P
    STA .P_OLD
    MVI A, 1
    STA .P_SAVED
.DO_P:
    CALL RT_GPAINT
    LDA .P_SAVED
    ORA A
    RZ
    LDA .P_OLD
    STA GFX_COLOR
    RET
.P_SAVED: DB 0
.P_OLD:   DB 0

; BPLOT col, y, s$ [, width_cols]
STMT_BPLOT:
    CALL EVAL_INT
    PUSH H                      ; col (16-bit)
    CALL EXPECT_COMMA
    CALL EVAL_INT
    PUSH H                      ; y (16-bit)
    CALL EXPECT_COMMA
    CALL EVAL_STR
    PUSH H                      ; string desc
    MVI A, 0                    ; default width = 0 (all in 1 row)
    PUSH PSW
    CALL SKIP_SP
    CPI ','
    JNZ .DO_BP
    INX H
    SHLD TXTPTR
    POP PSW
    CALL EVAL_INT
    MOV A, L
    PUSH PSW
.DO_BP:
    POP PSW                     ; A = width
    POP H                       ; HL = desc
    POP D                       ; DE = y16
    POP B                       ; BC = col16
    JMP RT_GBPLOT16

; GPRINT col, y, expr$
STMT_GPRINT:
    CALL EVAL_INT
    PUSH H                      ; col (16-bit)
    CALL EXPECT_COMMA
    CALL EVAL_INT
    PUSH H                      ; y (16-bit)
    CALL EXPECT_COMMA
    CALL EVAL_STR               ; HL = desc
    POP D                       ; DE = y16
    POP B                       ; BC = col16
    JMP RT_GPRINT16

; WINDOW [(wx1, wy1)-(wx2, wy2)]
STMT_WINDOW:
    CALL SKIP_SP
    CPI '('
    JNZ RT_GWINDOW_OFF
    INX H
    SHLD TXTPTR
    CALL EVAL_FLT
    LXI H, GFX_WX1
    CALL RT_FSTF
    CALL EXPECT_COMMA
    CALL EVAL_FLT
    LXI H, GFX_WY1
    CALL RT_FSTF
    CALL EXPECT_RP
    CALL SKIP_SP
    CPI '-'
    JNZ ERR_SN
    INX H
    SHLD TXTPTR
    CALL EXPECT_LP
    CALL EVAL_FLT
    CALL RT_FPUSH               ; Push wx2
    CALL EXPECT_COMMA
    CALL EVAL_FLT               ; FAC = wy2
    CALL EXPECT_RP
    CALL RT_FPOP_A              ; FARG = wx2, FAC = wy2
    JMP RT_GWINDOW_SET

; ============================================================================
; Extended MBASIC-80 Statements (PRINT USING, LPRINT, LLIST, WIDTH, WRITE,
; MID$=, LSET/RSET, OPTION BASE, TRON/TROFF, WAIT, ERASE, ON ERROR/ERROR/RESUME,
; DEF USR, CALL)
; ============================================================================

; PRINT USING <fmt$>; <expr list> [;|,]
STMT_PRINT_USING:
    INX H
    SHLD TXTPTR                 ; Consume TOK_USING
    CALL EVAL_STR               ; HL = format string desc
    CALL RT_USING_INIT
    JC ERR_FC
    CALL SKIP_SP
    CPI ';'
    JZ .PU_SEP
    CPI ','
    JNZ ERR_SN
.PU_SEP:
    INX H
    SHLD TXTPTR
    MVI B, 0                    ; B = trailing separator flag
.PU_LOOP:
    CALL SKIP_SP
    ORA A
    JZ .PU_DONE
    CPI ':'
    JZ .PU_DONE
    CPI TOK_ELSE
    JZ .PU_DONE
    ; Scan next field specifier in format string
    CALL RT_USING_SCAN
    JC ERR_FC
    PUSH PSW                    ; Save field kind (1=str, 2=num)
    CALL EVAL_EXPR
    POP PSW
    CPI 1
    JZ .PU_STR
    ; Numeric field
    LDA VAL_TYPE
    CPI TY_STR
    JZ ERR_TM
    CPI TY_INT
    JNZ .PU_NUM_F
    LHLD IVAL
    CALL RT_ITOF
.PU_NUM_F:
    CALL RT_USING_NUM
    JMP .PU_NEXT
.PU_STR:
    LDA VAL_TYPE
    CPI TY_STR
    JNZ ERR_TM
    LHLD SVAL
    CALL RT_USING_STR
.PU_NEXT:
    MVI B, 0
    CALL SKIP_SP
    CPI ';'
    JZ .PU_CONSUME
    CPI ','
    JNZ .PU_DONE
.PU_CONSUME:
    INX H
    SHLD TXTPTR
    MVI B, 1
    JMP .PU_LOOP
.PU_DONE:
    PUSH B
    CALL RT_USING_FLUSH
    POP B
    MOV A, B
    ORA A
    RNZ
    JMP RT_CRLF

; LPRINT [USING ...] / LLIST
STMT_LPRINT:
    MVI A, 1
    STA RT_OUT_DEV
    CALL STMT_PRINT_BODY
    XRA A
    STA RT_OUT_DEV
    RET

STMT_LLIST:
    MVI A, 1
    STA RT_OUT_DEV
    CALL CMD_LIST
    XRA A
    STA RT_OUT_DEV
    RET

; WIDTH [LPRINT] <n>  (15..255, 255=infinite)
STMT_WIDTH:
    MVI B, 0
    CALL SKIP_SP
    CPI TOK_LPRINT
    JNZ .W_VAL
    MVI B, 1
    INX H
    SHLD TXTPTR
.W_VAL:
    PUSH B
    CALL EVAL_INT
    POP B
    MOV A, B
    CALL RT_SET_WIDTH
    JC ERR_FC
    RET

; WRITE [#n,] [expr, expr, ...]
STMT_WRITE:
    CALL SKIP_SP
    CPI '#'
    JNZ STMT_WRITE_BODY
    INX H
    SHLD TXTPTR
    CALL EVAL_INT
    PUSH H
    CALL EXPECT_COMMA
    POP H
    CALL RT_FIO_SET_OUT
    JC RAISE_ERR_CODE
    CALL STMT_WRITE_BODY
    CALL RT_FIO_END_OUT
    JC RAISE_ERR_CODE
    RET

STMT_WRITE_BODY:
    CALL SKIP_SP
    ORA A
    JZ RT_CRLF
    CPI ':'
    JZ RT_CRLF
    CPI TOK_ELSE
    JZ RT_CRLF
.WR_LOOP:
    CALL EVAL_EXPR
    LDA VAL_TYPE
    CPI TY_STR
    JZ .WR_STR
    CPI TY_INT
    JZ .WR_INT
    ; Float (trim leading space if positive)
    LXI D, STR_NUMBUF
    CALL RT_FTOA
    XCHG
    MOV A, M
    CPI ' '
    JNZ .WR_P
    INX H
.WR_P:
    CALL RT_PUTS_Z
    JMP .WR_SEP
.WR_INT:
    LHLD IVAL
    LXI D, STR_NUMBUF
    MVI A, 0                    ; No leading space in WRITE
    CALL RT_ITOA
    XCHG
    CALL RT_PUTS_Z
    JMP .WR_SEP
.WR_STR:
    MVI A, '"'
    CALL RT_PUTCH
    LHLD SVAL
    CALL RT_SPRINT
    MVI A, '"'
    CALL RT_PUTCH
.WR_SEP:
    CALL SKIP_SP
    CPI ','
    JZ .WR_NEXT
    CPI ';'
    JNZ RT_CRLF
.WR_NEXT:
    INX H
    SHLD TXTPTR
    MVI A, ','
    CALL RT_PUTCH
    JMP .WR_LOOP

; MID$(s$, start [, len]) = expr$
STMT_MID_ASSIGN:
    CALL EXPECT_LP
    CALL GET_LVALUE             ; HL = target slot, A = type
    CPI TY_STR
    JNZ ERR_TM
    PUSH H                      ; Save target slot
    CALL EXPECT_COMMA
    CALL EVAL_INT               ; start (1..255)
    MOV A, H
    ORA A
    JNZ ERR_FC
    MOV A, L
    ORA A
    JZ ERR_FC
    PUSH PSW                    ; Save start in high byte
    MVI E, 0FFH                 ; Default max_len = 255
    CALL SKIP_SP
    CPI ','
    JNZ .MA_RP
    INX H
    SHLD TXTPTR
    CALL EVAL_INT
    MOV A, H
    ORA A
    JNZ ERR_FC
    MOV E, L
.MA_RP:
    PUSH D                      ; Save max_len in E
    CALL EXPECT_RP
    CALL SKIP_SP
    CPI '='
    JNZ ERR_SN
    INX H
    SHLD TXTPTR
    CALL EVAL_STR               ; HL = replacement desc
    MOV B, H
    MOV C, L                    ; BC = replacement desc
    POP D                       ; E = max_len
    POP PSW                     ; A = start
    MOV D, A                    ; D = start, E = max_len
    POP H                       ; HL = target slot
    CALL RT_MID_ASSIGN
    JC ERR_FC
    RET

; LSET var$ = expr$  /  RSET var$ = expr$
STMT_LSET:
    MVI A, 0
    JMP STMT_LRSET_COMMON
STMT_RSET:
    MVI A, 1
STMT_LRSET_COMMON:
    PUSH PSW
    CALL GET_LVALUE
    CPI TY_STR
    JNZ ERR_TM
    PUSH H
    CALL SKIP_SP
    CPI '='
    JNZ ERR_SN
    INX H
    SHLD TXTPTR
    CALL EVAL_STR               ; HL = src desc
    XCHG                        ; DE = src desc
    POP H                       ; HL = target slot
    POP PSW
    ORA A
    JNZ .DO_RS
    CALL RT_LSET
    JC ERR_OS
    RET
.DO_RS:
    CALL RT_RSET
    JC ERR_OS
    RET

; OPTION BASE 0|1
STMT_OPTION:
    CALL SKIP_SP
    CPI TOK_BASE
    JNZ ERR_SN
    INX H
    SHLD TXTPTR
    CALL EVAL_INT
    MOV A, H
    ORA A
    JNZ ERR_FC
    MOV A, L
    CPI 2
    JNC ERR_FC
    STA RT_OPT_BASE
    RET

; TRON / TROFF
STMT_TRON:
    MVI A, 1
    STA RT_TRACE_ON
    RET

STMT_TROFF:
    XRA A
    STA RT_TRACE_ON
    RET

; WAIT port, mask [, xor]
STMT_WAIT:
    CALL EVAL_INT
    MOV A, L
    STA .W_PORT
    CALL EXPECT_COMMA
    CALL EVAL_INT
    MOV A, L
    PUSH PSW                    ; mask
    MVI E, 0                    ; default xor = 0
    CALL SKIP_SP
    CPI ','
    JNZ .W_GO
    INX H
    SHLD TXTPTR
    CALL EVAL_INT
    MOV E, L
.W_GO:
    POP PSW
    MOV D, A                    ; D = mask, E = xor
.W_LOOP:
    IN PPI_PB
    ANI 40H
    JZ DO_BREAK                 ; Allow PMD-85-3 STOP key to break WAIT!
    DB 0DBH                     ; IN port
.W_PORT: DB 0
    XRA E
    ANA D
    JZ .W_LOOP
    RET

; ERASE arr1 [, arr2 ...]
STMT_ERASE:
.ER_L:
    CALL PARSE_IDENT
    JNC ERR_SN
    CALL ERASE_ARRAY
    JC ERR_FC
    CALL SKIP_SP
    CPI ','
    RNZ
    INX H
    SHLD TXTPTR
    JMP .ER_L

; ON ERROR GOTO line
STMT_ON_ERROR:
    INX H
    SHLD TXTPTR                 ; Consume TOK_ERROR
    CALL SKIP_SP
    CPI TOK_GOTO
    JNZ ERR_SN
    INX H
    SHLD TXTPTR
    CALL PARSE_LINENUM          ; HL = line number (0 = disable)
    MOV A, H
    ORA L
    JNZ .OE_SET
    SHLD ERR_TRAP_LINE
    LDA IN_ERR_TRAP
    ORA A
    RZ
    JMP PRINT_ERR_HALT          ; ON ERROR GOTO 0 inside handler -> re-raise & halt!
.OE_SET:
    PUSH H
    CALL FIND_LINE
    POP H
    JNC ERR_UL
    SHLD ERR_TRAP_LINE
    RET

; ERROR n (1..254)
STMT_ERROR:
    CALL EVAL_INT
    MOV A, H
    ORA A
    JNZ ERR_FC
    MOV A, L
    ORA A
    JZ ERR_FC
    CPI 255
    JZ ERR_FC
    JMP RAISE_ERR_CODE

; RESUME [0 | NEXT | line]
STMT_RESUME:
    LDA IN_ERR_TRAP
    ORA A
    JZ ERR_RE                   ; RESUME without error
    CALL SKIP_SP
    ORA A
    JZ .RES_SAME
    CPI ':'
    JZ .RES_SAME
    CPI TOK_ELSE
    JZ .RES_SAME
    CPI TOK_NEXT
    JZ .RES_NEXT
    CALL PARSE_LINENUM          ; HL = target line (0 = same statement)
    MOV A, H
    ORA L
    JZ .RES_SAME
    XRA A
    STA IN_ERR_TRAP
    JMP JUMP_TO_LINE
.RES_SAME:
    XRA A
    STA IN_ERR_TRAP
    LHLD ERR_RESUME_LINE
    SHLD CUR_LINE_PTR
    CALL .RES_UPD_LN
    LHLD ERR_RESUME_TXTPTR
    SHLD TXTPTR
    RET
.RES_NEXT:
    INX H
    SHLD TXTPTR
    XRA A
    STA IN_ERR_TRAP
    LHLD ERR_RESUME_LINE
    SHLD CUR_LINE_PTR
    CALL .RES_UPD_LN
    LHLD ERR_RESUME_TXTPTR
    ; Skip failing statement up to ':' or NUL (respecting quotes)
.RN_SK:
    MOV A, M
    ORA A
    JZ .RN_DONE
    CPI ':'
    JZ .RN_DONE
    CPI '"'
    JNZ .RN_NX
.RN_Q:
    INX H
    MOV A, M
    ORA A
    JZ .RN_DONE
    CPI '"'
    JNZ .RN_Q
.RN_NX:
    INX H
    JMP .RN_SK
.RN_DONE:
    SHLD TXTPTR
    RET
.RES_UPD_LN:
    ; Update CUR_LINE_NUM from CUR_LINE_PTR (if non-zero)
    LHLD CUR_LINE_PTR
    MOV A, H
    ORA L
    RZ
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    XCHG
    SHLD CUR_LINE_NUM
    RET

; DEF USR[0..9] = addr
STMT_DEF_USR:
    INX H
    SHLD TXTPTR                 ; Consume TOK_USR
    MOV A, M
    MVI B, 0
    CALL IS_DIGIT
    JNC .DU_EQ
    SUI '0'
    MOV B, A
    INX H
    SHLD TXTPTR
.DU_EQ:
    PUSH B
    CALL SKIP_SP
    CPI '='
    JNZ ERR_SN
    INX H
    SHLD TXTPTR
    CALL EVAL_INT               ; HL = subroutine address
    XCHG                        ; DE = address
    POP B
    MOV A, B
    ADD A
    MOV C, A
    MVI B, 0
    LXI H, RT_USR_TBL
    DAD B
    MOV M, E
    INX H
    MOV M, D
    RET

; CALL var [(arg1, arg2, ...)]  (Microsoft BASIC-80 Appendix C.4 calling convention!)
STMT_CALL:
    CALL PARSE_IDENT
    JNC ERR_SN
    CALL FIND_SCALAR            ; HL = slot, A = type
    CPI TY_INT
    JZ .CL_I
    CPI TY_FLT
    JNZ ERR_TM
    CALL RT_FLDF
    CALL RT_FTOI
    JC ERR_OV
    JMP .CL_ADDR
.CL_I:
    MOV E, M
    INX H
    MOV D, M
    XCHG
.CL_ADDR:
    SHLD .CL_TARGET
    MVI B, 0                    ; B = arg count (0..12)
    CALL SKIP_SP
    CPI '('
    JNZ .CL_GO
    INX H
    SHLD TXTPTR
    LXI D, RT_CALL_ARGS
.CL_ARG_L:
    PUSH B
    PUSH D
    CALL GET_LVALUE             ; HL = arg data pointer
    POP D
    POP B
    MOV A, L
    STAX D
    INX D
    MOV A, H
    STAX D
    INX D
    INR B
    CALL SKIP_SP
    CPI ','
    JNZ .CL_END_ARG
    INX H
    SHLD TXTPTR
    MOV A, B
    CPI 12
    JC .CL_ARG_L
    JMP ERR_OM
.CL_END_ARG:
    PUSH B
    CALL EXPECT_RP
    POP B
.CL_GO:
    ; Load registers per Appendix C.4:
    ;   arg1 -> HL, arg2 -> DE, arg3 -> BC (if count==3) or BC = RT_CALL_ARGS+4 (if count>3)
    MOV A, B
    ORA A
    JZ .CL_DO
    CPI 4
    JC .CL_LE3
    LXI B, RT_CALL_ARGS + 4
    JMP .CL_LD12
.CL_LE3:
    CPI 3
    JC .CL_LD12
    LHLD RT_CALL_ARGS + 4
    MOV B, H
    MOV C, L
.CL_LD12:
    LHLD RT_CALL_ARGS + 2
    XCHG
    LHLD RT_CALL_ARGS
.CL_DO:
    DB 0C3H                     ; Tail JMP to target (RET returns to RUN_LOOP!)
.CL_TARGET: DW 0

; NULL n (0..255 NUL bytes after CRLF)
STMT_NULL:
    CALL EVAL_INT
    MOV A, H
    ORA A
    JNZ ERR_FC
    MOV A, L
    STA RT_NULL_CNT
    RET

; NAME "old" AS "new" (CP/M BDOS 23)
STMT_NAME:
    CALL EVAL_STR
    CALL RT_SCOPY               ; Preserve old filename across second EVAL_STR!
    JC ERR_OS
    PUSH H
    CALL SKIP_SP
    CPI TOK_EXT_PREFIX
    JNZ ERR_SN
    INX H
    MOV A, M
    CPI XTOK_AS
    JNZ ERR_SN
    INX H
    SHLD TXTPTR
    CALL EVAL_STR               ; HL = new filename desc
    POP D                       ; DE = old filename desc
    CALL RT_CPM_RENAME
    JC ERR_FN
    RET

; RESET (close all BASIC files + CP/M BDOS 13 Reset Disk System)
STMT_RESET:
    CALL RT_FIO_CLOSE_ALL
    JMP RT_CPM_RESET

; ============================================================================
; Disk Data File I/O Statements:
;   OPEN, CLOSE, INPUT#, LINE INPUT#, FIELD, GET, PUT
; ============================================================================

; Helper: Parse optional '#' then EVAL_INT -> HL = filenum
PARSE_FILENUM:
    CALL SKIP_SP
    CPI '#'
    JNZ EVAL_INT
    INX H
    SHLD TXTPTR
    JMP EVAL_INT

; OPEN mode$, [#]filenum, filename$ [, reclen]
STMT_OPEN:
    CALL EVAL_STR               ; HL = mode$ desc
    MOV A, M
    ORA A
    JZ .OPEN_FM
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    LDAX D                      ; A = mode char ('I','O','R')
    STA .OP_MODE
    CALL EXPECT_COMMA
    CALL PARSE_FILENUM          ; HL = filenum
    SHLD .OP_FNUM
    CALL EXPECT_COMMA
    CALL EVAL_STR               ; HL = filename$ desc
    CALL RT_SCOPY               ; Safe copy across optional reclen expr
    JC ERR_OS
    SHLD .OP_FNAME
    MVI A, 128                  ; Default reclen = 128
    STA .OP_RLEN
    CALL SKIP_SP
    CPI ','
    JNZ .OPEN_GO
    INX H
    SHLD TXTPTR
    CALL EVAL_INT               ; HL = reclen
    MOV A, H
    ORA A
    JNZ ERR_FC
    MOV A, L
    ORA A
    JZ ERR_FC
    CPI 129
    JNC ERR_FC
    STA .OP_RLEN
.OPEN_GO:
    LDA .OP_RLEN
    MOV C, A
    LHLD .OP_FNAME
    XCHG                        ; DE = filename desc
    LHLD .OP_FNUM               ; HL = filenum
    LDA .OP_MODE                ; A = mode char
    CALL RT_FIO_OPEN
    JC RAISE_ERR_CODE
    RET
.OPEN_FM:
    MVI A, FERR_FM
    JMP RAISE_ERR_CODE
.OP_MODE:  DB 0
.OP_RLEN:  DB 128
.OP_FNUM:  DW 0
.OP_FNAME: DW 0

; CLOSE [[#]n [, [#]m ...]]
STMT_CLOSE:
    CALL SKIP_SP
    ORA A
    JZ RT_FIO_CLOSE_ALL
    CPI ':'
    JZ RT_FIO_CLOSE_ALL
    CPI TOK_ELSE
    JZ RT_FIO_CLOSE_ALL
.CL_LOOP:
    CALL PARSE_FILENUM
    CALL RT_FIO_CLOSE
    JC RAISE_ERR_CODE
    CALL SKIP_SP
    CPI ','
    RNZ
    INX H
    SHLD TXTPTR
    JMP .CL_LOOP

; INPUT #filenum, var1 [, var2 ...]
STMT_INPUT_FILE:
    INX H
    SHLD TXTPTR
    CALL EVAL_INT               ; HL = filenum
    PUSH H
    CALL EXPECT_COMMA
    POP H
    CALL RT_FIO_PREP_IN
    JC RAISE_ERR_CODE
.IF_LOOP:
    CALL GET_LVALUE             ; HL = slot, A = type, B = is_2b
    PUSH H
    PUSH B
    PUSH PSW
    CPI TY_STR
    JZ .IF_STR
    CALL RT_FIO_INPUT_NUM       ; FAC = number
    JC .IF_ERR
    MVI A, TY_FLT
    STA VAL_TYPE
    JMP .IF_ST
.IF_STR:
    CALL RT_FIO_INPUT_STR       ; HL = already-copied string desc
    JC .IF_ERR
    POP PSW
    POP B
    POP D                       ; DE = target string slot
    CALL RT_FMOV4
    JMP .IF_NEXT
.IF_ST:
    POP PSW
    POP B
    POP H
    CALL STORE_VAL_TO_SLOT
.IF_NEXT:
    CALL SKIP_SP
    CPI ','
    RNZ
    INX H
    SHLD TXTPTR
    JMP .IF_LOOP
.IF_ERR:
    POP B                       ; Clean 3 pushes before raising error
    POP B
    POP B
    JMP RAISE_ERR_CODE

; LINE INPUT #filenum, strvar$
STMT_LINE_INPUT_FILE:
    INX H
    SHLD TXTPTR
    CALL EVAL_INT               ; HL = filenum
    PUSH H
    CALL EXPECT_COMMA
    POP H
    CALL RT_FIO_PREP_IN
    JC RAISE_ERR_CODE
    CALL GET_LVALUE             ; HL = target slot, A = type
    CPI TY_STR
    JNZ ERR_TM
    PUSH H
    CALL RT_FIO_LINE_INPUT      ; HL = already-copied string desc
    JC .LIF_ERR
    POP D                       ; DE = target string slot
    JMP RT_FMOV4
.LIF_ERR:
    POP H
    JMP RAISE_ERR_CODE

; FIELD [#]filenum, width1 AS strvar1$ [, width2 AS strvar2$ ...]
STMT_FIELD:
    CALL PARSE_FILENUM
    PUSH H
    CALL EXPECT_COMMA
    POP H
    CALL RT_FIO_FIELD_START
    JC RAISE_ERR_CODE
.FD_LOOP:
    CALL EVAL_INT               ; HL = width
    MOV A, H
    ORA A
    JNZ ERR_FC
    MOV A, L
    PUSH PSW                    ; Save width
    CALL SKIP_SP
    CPI TOK_EXT_PREFIX
    JNZ .FD_SN
    INX H
    MOV A, M
    CPI XTOK_AS
    JNZ .FD_SN
    INX H
    SHLD TXTPTR
    CALL GET_LVALUE             ; HL = str var slot, A = type
    CPI TY_STR
    JNZ .FD_TM
    XCHG                        ; DE = str var slot
    POP PSW                     ; A = width
    CALL RT_FIO_FIELD_BIND
    JC RAISE_ERR_CODE
    CALL SKIP_SP
    CPI ','
    RNZ
    INX H
    SHLD TXTPTR
    JMP .FD_LOOP
.FD_SN:
    POP PSW
    JMP ERR_SN
.FD_TM:
    POP PSW
    JMP ERR_TM

; GET (x1,y1)-(x2,y2), arr  |  GET [#]filenum [, recnum]
STMT_GET:
    CALL SKIP_SP
    CPI '('
    JZ STMT_GFX_GET
    XRA A
    JMP STMT_GP_COMMON
; PUT (x,y), arr [, PSET|PRESET|AND|OR|XOR]  |  PUT [#]filenum [, recnum]
STMT_PUT:
    CALL SKIP_SP
    CPI '('
    JZ STMT_GFX_PUT
    MVI A, 1
STMT_GP_COMMON:
    STA .GP_IS_PUT
    CALL PARSE_FILENUM          ; HL = filenum
    PUSH H
    LXI D, 0                    ; 0 = next sequential record
    CALL SKIP_SP
    CPI ','
    JNZ .GP_GO
    INX H
    SHLD TXTPTR
    CALL EVAL_INT               ; HL = 1-based record number
    ; Check <= 0 -> ?BR Error (63)
    MOV A, H
    ORA A
    JM .GP_BR
    ORA L
    JZ .GP_BR
    XCHG                        ; DE = recnum
.GP_GO:
    POP H                       ; HL = filenum
    LDA .GP_IS_PUT
    ORA A
    JNZ .GP_PUT
    CALL RT_FIO_GET
    JC RAISE_ERR_CODE
    RET
.GP_PUT:
    CALL RT_FIO_PUT
    JC RAISE_ERR_CODE
    RET
.GP_BR:
    POP H
    MVI A, FERR_BR
    JMP RAISE_ERR_CODE
.GP_IS_PUT: DB 0

; Helper: Parse numeric array target (bare S% OR indexed S%(i)) -> HL = buffer ptr
PARSE_GFX_ARRAY:
    CALL SKIP_SP
    PUSH H                      ; Save TXTPTR before ident
    CALL PARSE_IDENT
    JNC .GA_SN
    LDA IDENT_TYPE
    CPI TY_STR
    JZ .GA_TM
    CALL SKIP_SP
    CPI '('
    JZ .GA_IDX
    POP D                       ; Discard saved TXTPTR (bare array!)
    CALL FIND_ARRAY
    JC .GA_DATA
    LXI D, 11
    LXI H, 1
    MVI A, 1
    CALL CREATE_ARRAY
.GA_DATA:
    LXI D, 7                    ; Skip [total_bytes(2), ndims(1), d1(2), d2(2)]
    DAD D
    RET
.GA_IDX:
    POP H                       ; Restore TXTPTR to ident start -> GET_LVALUE!
    SHLD TXTPTR
    JMP GET_LVALUE
.GA_SN:
    POP H
    JMP ERR_SN
.GA_TM:
    POP H
    JMP ERR_TM

; Graphics GET (x1, y1)-(x2, y2), array
STMT_GFX_GET:
    CALL PARSE_XY
    SHLD GFX_Y1
    XCHG
    SHLD GFX_X1
    CALL SKIP_SP
    CPI '-'
    JNZ ERR_SN
    INX H
    SHLD TXTPTR
    CALL PARSE_XY
    SHLD GFX_Y2
    XCHG
    SHLD GFX_X2
    CALL EXPECT_COMMA
    CALL PARSE_GFX_ARRAY        ; HL = array buffer ptr
    JMP RT_GGET

; Graphics PUT (x, y), array [, PSET|PRESET|AND|OR|XOR]
STMT_GFX_PUT:
    CALL PARSE_XY
    SHLD GFX_Y1
    XCHG
    SHLD GFX_X1
    CALL EXPECT_COMMA
    CALL PARSE_GFX_ARRAY        ; HL = array buffer ptr
    PUSH H
    MVI B, 0                    ; Default action = 0 (XOR)
    CALL SKIP_SP
    CPI ','
    JNZ .GP_DO
    INX H
    SHLD TXTPTR
    CALL SKIP_SP
    MVI B, 0
    CPI TOK_XOR
    JZ .GP_ADV
    INR B                       ; 1 = PSET
    CPI TOK_PSET
    JZ .GP_ADV
    INR B                       ; 2 = PRESET
    CPI TOK_PRESET
    JZ .GP_ADV
    INR B                       ; 3 = AND
    CPI TOK_AND
    JZ .GP_ADV
    INR B                       ; 4 = OR
    CPI TOK_OR
    JNZ .GP_ERR
.GP_ADV:
    INX H
    SHLD TXTPTR
.GP_DO:
    MOV A, B
    POP H                       ; HL = array buffer ptr
    JMP RT_GPUT
.GP_ERR:
    POP H
    JMP ERR_SN

; Shared scratch: INPUT_LINE_BUF aliases RT_INBUF+2 (never live with FILE I/O)
INPUT_LINE_BUF  EQU RT_INBUF + 2
