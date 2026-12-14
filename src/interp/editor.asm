; ============================================================================
; GRAFBAS Interactive Program Editor & Management (MBASIC-80 Compatible)
;   - AUTO [start[,inc]]            (Section 2.1)
;   - RENUM [[new][,[old][,inc]]]   (Section 2.56)
;   - EDIT <line | .>               (Section 2.16 - all 14 subcommands!)
; ============================================================================

; ============================================================================
; 1. AUTO [start[,inc]]
; ============================================================================
AUTO_CUR:       DW 10
AUTO_INC:       DW 10
AUTO_EX:        DB 0            ; 1 if current line already existed ('*')

CMD_AUTO:
    LXI H, 10
    SHLD AUTO_CUR
    CALL SKIP_SP
    ORA A
    JZ .AUTO_DEF_INC
    CPI ':'
    JZ .AUTO_DEF_INC
    CPI ','
    JZ .AUTO_KEEP_CUR
    CALL PARSE_LINENUM          ; Supports '.' as current line too!
    SHLD AUTO_CUR
    CALL SKIP_SP
    CPI ','
    JNZ .AUTO_DEF_INC
.AUTO_KEEP_CUR:
    INX H
    SHLD TXTPTR
    CALL SKIP_SP
    ORA A
    JZ .AUTO_LOOP               ; "AUTO 100," -> keep previous AUTO_INC!
    CPI ':'
    JZ .AUTO_LOOP
    CALL PARSE_LINENUM
    MOV A, H
    ORA L
    JZ ERR_FC
    SHLD AUTO_INC
    JMP .AUTO_LOOP
.AUTO_DEF_INC:
    LXI H, 10
    SHLD AUTO_INC

.AUTO_LOOP:
    ; Check AUTO_CUR <= 65529 (0FFF9H)
    LHLD AUTO_CUR
    LXI D, 65530
    MOV A, H
    CMP D
    JC .AL_OK
    JNZ .AUTO_EXIT
    MOV A, L
    CMP E
    JNC .AUTO_EXIT
.AL_OK:
    ; Print line number
    LXI D, STR_NUMBUF
    MVI A, 0
    CALL RT_ITOA
    XCHG
    CALL RT_PUTS_Z
    ; Check if line already exists -> print '*' else ' '
    LHLD AUTO_CUR
    CALL FIND_LINE
    MVI A, 0
    JNC .AL_NEW
    INR A
.AL_NEW:
    STA AUTO_EX
    ORA A
    MVI A, ' '
    JZ .AL_PR
    MVI A, '*'
.AL_PR:
    CALL RT_PUTCH
    ; Read line via raw BDOS 6 (so Ctrl-C returns to Ok instead of CP/M warm boot!)
    LXI H, INPUT_LINE_BUF
    MVI B, 0
.AL_RD:
    CALL RT_INKEY_WAIT
    CPI 03H                     ; Ctrl-C -> abort AUTO cleanly!
    JZ .AL_CTRLC
    CPI CH_EOF                  ; 1AH -> exit AUTO cleanly!
    JZ .AUTO_EXIT
    CPI CH_CR
    JZ .AL_CR
    CPI CH_LF
    JZ .AL_CR
    CPI CH_BS
    JZ .AL_BS
    CPI 7FH                     ; DEL/Rubout
    JZ .AL_BS
    CPI 20H
    JC .AL_RD                   ; Ignore other control chars
    MOV C, A
    MOV A, B
    CPI 120
    JNC .AL_RD
    MOV A, C
    MOV M, A
    INX H
    INR B
    CALL RT_PUTCH               ; Echo typed character
    JMP .AL_RD
.AL_BS:
    MOV A, B
    ORA A
    JZ .AL_RD
    DCX H
    DCR B
    MVI A, CH_BS
    CALL RT_PUTCH
    MVI A, ' '
    CALL RT_PUTCH
    MVI A, CH_BS
    CALL RT_PUTCH
    JMP .AL_RD
.AL_CTRLC:
    CALL RT_CRLF
.AUTO_EXIT:
    XRA A
    STA RUNNING
    JMP REPL_OK_RETURN
.AL_CR:
    MVI M, 0
    PUSH B
    CALL RT_CRLF
    POP B
    MOV A, B
    ORA A
    JNZ .AL_STORE
    ; Empty line: if '*' existed, keep existing line untouched & advance; else just advance!
    JMP .AL_ADV
.AL_STORE:
    ; Tokenize INPUT_LINE_BUF -> TOK_BUF, delete existing line (if any), and INSERT_LINE
    LXI H, INPUT_LINE_BUF
    LXI D, TOK_BUF
    CALL TOKENIZE_LINE          ; C = token length
    PUSH B
    LHLD AUTO_CUR
    SHLD LAST_LINE_NUM
    CALL DELETE_LINE
    POP B
    LHLD AUTO_CUR
    CALL INSERT_LINE
.AL_ADV:
    ; AUTO_CUR += AUTO_INC (stop on 16-bit wrap)
    LHLD AUTO_CUR
    XCHG
    LHLD AUTO_INC
    DAD D
    JC .AUTO_EXIT
    SHLD AUTO_CUR
    JMP .AUTO_LOOP

; ============================================================================
; 2. RENUM [[new][,[old][,inc]]]
; ============================================================================
REN_NEW:        DW 10
REN_OLD:        DW 0
REN_INC:        DW 10
REN_TBL:        DW 0            ; Base of [old(2), new(2)] table (below STR_TOP)
REN_CNT:        DW 0            ; Total lines in program
REN_CUR_LN:     DW 0
REN_CHANGED:    DB 0
REN_EXPECT_LN:  DB 0
REN_SAW_ON:     DB 0
REN_ON_LIST:    DB 0
REN_SAW_ERL:    DB 0
REN_OUT_LEN:    DB 0

MSG_UNDEF1:     DB "Undefined line ", 0
MSG_UNDEF2:     DB " in ", 0

CMD_RENUM:
    ; Defaults: new=10, old=0, inc=10
    LXI H, 10
    SHLD REN_NEW
    SHLD REN_INC
    LXI H, 0
    SHLD REN_OLD
    ; Parse optional [new][,[old][,inc]]
    CALL SKIP_SP
    ORA A
    JZ .REN_GO
    CPI ':'
    JZ .REN_GO
    CPI ','
    JZ .REN_P2
    CALL PARSE_LINENUM
    SHLD REN_NEW
    CALL SKIP_SP
    CPI ','
    JNZ .REN_GO
.REN_P2:
    INX H
    SHLD TXTPTR
    CALL SKIP_SP
    ORA A
    JZ .REN_GO
    CPI ':'
    JZ .REN_GO
    CPI ','
    JZ .REN_P3
    CALL PARSE_LINENUM
    SHLD REN_OLD
    CALL SKIP_SP
    CPI ','
    JNZ .REN_GO
.REN_P3:
    INX H
    SHLD TXTPTR
    CALL SKIP_SP
    ORA A
    JZ .REN_GO
    CPI ':'
    JZ .REN_GO
    CALL PARSE_LINENUM
    MOV A, H
    ORA L
    JZ ERR_FC
    SHLD REN_INC

.REN_GO:
    ; Count total lines in program
    LXI B, 0
    LHLD PROG_START_PTR
.RC_L:
    MOV E, M
    INX H
    MOV D, M
    MOV A, D
    ORA E
    JZ .RC_DONE
    INX B
    XCHG
    JMP .RC_L
.RC_DONE:
    MOV A, B
    ORA C
    JZ .REN_EXIT                ; Empty program -> nothing to do!
    MOV H, B
    MOV L, C
    SHLD REN_CNT
    ; Allocate REN_TBL = STR_TOP - (REN_CNT * 4)
    DAD H
    DAD H                       ; HL = REN_CNT * 4
    XCHG                        ; DE = table bytes
    LHLD STR_TOP
    MOV A, L
    SUB E
    MOV L, A
    MOV A, H
    SBB D
    MOV H, A
    SHLD REN_TBL
    ; Verify REN_TBL > PROG_END + 256 (enough room for line growth during rewrite!)
    XCHG                        ; DE = REN_TBL
    LHLD PROG_END
    LXI B, 256
    DAD B                       ; HL = PROG_END + 256
    MOV A, D
    CMP H
    JC ERR_OM
    JNZ .RT_MEM_OK
    MOV A, E
    CMP L
    JC ERR_OM
.RT_MEM_OK:
    ; Build mapping table & validate order + max line number <= 65529!
    ; Walk lines: for line_num < REN_OLD -> map to self (check line_num < REN_NEW!)
    ;             for line_num >= REN_OLD -> map to cur_new, cur_new += REN_INC (check <= 65529!)
    LHLD REN_NEW
    SHLD .CUR_NEW
    XRA A
    STA .STARTED                ; 0 until first line >= REN_OLD
    LHLD REN_TBL
    XCHG                        ; DE = table write ptr
    LHLD PROG_START_PTR
.BM_L:
    MOV C, M
    INX H
    MOV B, M                    ; BC = next_ptr
    MOV A, B
    ORA C
    JZ .BM_DONE
    INX H
    PUSH B                      ; Save next_ptr
    MOV C, M
    INX H
    MOV B, M                    ; BC = old_linenum
    ; Compare old_linenum (BC) vs REN_OLD
    LHLD REN_OLD
    MOV A, B
    CMP H
    JC .BM_KEEP
    JNZ .BM_ASSIGN
    MOV A, C
    CMP L
    JC .BM_KEEP
.BM_ASSIGN:
    ; Line >= REN_OLD -> assign .CUR_NEW (check <= 65529!)
    LHLD .CUR_NEW
    MOV A, H
    CPI 0FFH
    JC .BM_A_OK
    MOV A, L
    CPI 0FAH                    ; 65530 = 0FFFAH
    JNC .BM_FC_POP
.BM_A_OK:
    ; Write [old(BC), new(HL)] to (DE)
    MOV A, C
    STAX D
    INX D
    MOV A, B
    STAX D
    INX D
    MOV A, L
    STAX D
    INX D
    MOV A, H
    STAX D
    INX D
    ; .CUR_NEW += REN_INC
    PUSH D
    XCHG                        ; DE = cur_new
    LHLD REN_INC
    DAD D
    JNC .BM_INC_OK
    LXI H, 0FFFAH               ; Mark overflow if another line follows!
.BM_INC_OK:
    SHLD .CUR_NEW
    POP D
    MVI A, 1
    STA .STARTED
    POP H                       ; next_ptr
    JMP .BM_L
.BM_KEEP:
    ; Line < REN_OLD: must be strictly < REN_NEW (cannot reorder!)
    LHLD REN_NEW
    MOV A, B
    CMP H
    JC .BM_K_OK
    JNZ .BM_FC_POP
    MOV A, C
    CMP L
    JNC .BM_FC_POP
.BM_K_OK:
    ; Write [old(BC), old(BC)] to (DE)
    MOV A, C
    STAX D
    INX D
    MOV A, B
    STAX D
    INX D
    MOV A, C
    STAX D
    INX D
    MOV A, B
    STAX D
    INX D
    POP H                       ; next_ptr
    JMP .BM_L
.BM_FC_POP:
    POP H
    JMP ERR_FC

.BM_DONE:
    ; --- Phase 1: Rewrite line-number references in every program line ---
    LHLD PROG_START_PTR
.P1_LINE:
    MOV E, M
    INX H
    MOV D, M
    MOV A, D
    ORA E
    JZ .P2_START
    INX H
    MOV E, M
    INX H
    MOV D, M                    ; DE = cur old_linenum
    INX H                       ; HL -> tokenized body
    XCHG
    SHLD REN_CUR_LN
    XCHG
    ; Rewrite body at HL -> TOK_BUF
    LXI D, TOK_BUF
    XRA A
    STA REN_CHANGED
    STA REN_EXPECT_LN
    STA REN_SAW_ON
    STA REN_ON_LIST
    STA REN_SAW_ERL
    STA REN_OUT_LEN
.P1_CH:
    MOV A, M
    ORA A
    JZ .P1_END_L
    ; If expecting a line number right now: skip spaces, then check digit!
    LDA REN_EXPECT_LN
    ORA A
    JZ .P1_NORM
    MOV A, M
    CPI ' '
    JZ .P1_COPY1
    CALL IS_DIGIT
    JC .P1_REWRITE_NUM
    ; Not a digit (e.g. THEN PRINT / ELSE GOTO / RESUME NEXT): clear expect and handle token!
    XRA A
    STA REN_EXPECT_LN
    STA REN_SAW_ERL
.P1_NORM:
    MOV A, M
    ; String literal "..." -> copy verbatim
    CPI '"'
    JZ .P1_STR
    ; REM -> copy rest verbatim
    CPI TOK_REM
    JZ .P1_REM
    ; Extended 2-byte token -> copy both bytes
    CPI TOK_EXT_PREFIX
    JZ .P1_EXT2
    ; ':' resets statement state
    CPI ':'
    JNZ .P1_C1
    XRA A
    STA REN_SAW_ON
    STA REN_ON_LIST
    STA REN_EXPECT_LN
    STA REN_SAW_ERL
    JMP .P1_COPY1
.P1_C1:
    CPI TOK_ON
    JNZ .P1_C2
    MVI A, 1
    STA REN_SAW_ON
    JMP .P1_COPY1
.P1_C2:
    CPI TOK_GOTO
    JZ .P1_GO
    CPI TOK_GOSUB
    JZ .P1_GO
    CPI TOK_THEN
    JZ .P1_EXP
    CPI TOK_ELSE
    JZ .P1_EXP
    CPI TOK_RESTORE
    JZ .P1_EXP
    CPI TOK_RESUME
    JZ .P1_EXP
    CPI TOK_ERL
    JNZ .P1_C3
    MVI A, 1
    STA REN_SAW_ERL
    JMP .P1_COPY1
.P1_C3:
    CPI '='
    JNZ .P1_C4
    LDA REN_SAW_ERL
    ORA A
    JZ .P1_COPY1
    XRA A
    STA REN_SAW_ERL
    INR A
    STA REN_EXPECT_LN
    JMP .P1_COPY1
.P1_C4:
    CPI ','
    JNZ .P1_C5
    LDA REN_ON_LIST
    ORA A
    JZ .P1_COPY1
    MVI A, 1
    STA REN_EXPECT_LN
    JMP .P1_COPY1
.P1_C5:
    CPI ' '
    JZ .P1_COPY1
    ; Any other char clears REN_SAW_ERL
    XRA A
    STA REN_SAW_ERL
    JMP .P1_COPY1
.P1_GO:
    LDA REN_SAW_ON
    ORA A
    JZ .P1_EXP
    MVI A, 1
    STA REN_ON_LIST
.P1_EXP:
    MVI A, 1
    STA REN_EXPECT_LN
.P1_COPY1:
    MOV A, M
    CALL REN_PUT_B
    INX H
    JMP .P1_CH
.P1_EXT2:
    MOV A, M
    CALL REN_PUT_B
    INX H
    MOV A, M
    ORA A
    JZ .P1_END_L
    CALL REN_PUT_B
    INX H
    JMP .P1_CH
.P1_STR:
    MOV A, M
    CALL REN_PUT_B
    INX H
.P1_SL:
    MOV A, M
    ORA A
    JZ .P1_END_L
    CALL REN_PUT_B
    INX H
    CPI '"'
    JNZ .P1_SL
    JMP .P1_CH
.P1_REM:
    MOV A, M
    ORA A
    JZ .P1_END_L
    CALL REN_PUT_B
    INX H
    JMP .P1_REM

.P1_REWRITE_NUM:
    XRA A
    STA REN_EXPECT_LN
    STA REN_SAW_ERL
    ; Parse unsigned decimal number at HL -> BC
    PUSH D                      ; Save TOK_BUF write ptr
    LXI D, 0
.RN_DIG:
    MOV A, M
    CALL IS_DIGIT
    JNC .RN_GOT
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
    JMP .RN_DIG
.RN_GOT:
    ; DE = referenced old line number, HL = ptr after digits
    PUSH H                      ; Save input ptr after digits
    ; Look up DE in REN_TBL -> CY=1, HL = new_num; CY=0 if undefined
    CALL REN_LOOKUP
    JC .RN_FOUND
    ; Undefined line reference! Print "Undefined line X in Y" (manual p. 2-74)
    PUSH D                      ; Save original line num X
    LXI H, MSG_UNDEF1
    CALL RT_PUTS_Z
    POP H                       ; HL = X
    PUSH H
    LXI D, STR_NUMBUF
    MVI A, 0
    CALL RT_ITOA
    XCHG
    CALL RT_PUTS_Z
    LXI H, MSG_UNDEF2
    CALL RT_PUTS_Z
    LHLD REN_CUR_LN
    LXI D, STR_NUMBUF
    MVI A, 0
    CALL RT_ITOA
    XCHG
    CALL RT_PUTS_Z
    CALL RT_CRLF
    POP H                       ; Keep original X unchanged
    JMP .RN_EMIT
.RN_FOUND:
    ; HL = mapped new_num, DE = old_num
    MOV A, H
    CMP D
    JNZ .RN_DIFF
    MOV A, L
    CMP E
    JZ .RN_EMIT
.RN_DIFF:
    MVI A, 1
    STA REN_CHANGED
.RN_EMIT:
    ; Convert HL to decimal ASCII in STR_NUMBUF and append to TOK_BUF
    LXI D, STR_NUMBUF
    MVI A, 0
    CALL RT_ITOA
    POP H                       ; Restore input ptr after digits
    POP D                       ; Restore TOK_BUF write ptr
    PUSH H
    LXI H, STR_NUMBUF
.RN_OUT:
    MOV A, M
    ORA A
    JZ .RN_DONE
    CALL REN_PUT_B
    INX H
    JMP .RN_OUT
.RN_DONE:
    POP H
    JMP .P1_CH

.P1_END_L:
    XRA A
    STAX D                      ; NUL terminate TOK_BUF
    LDA REN_CHANGED
    ORA A
    JZ .P1_ADV
    ; Replace line body in-place: DELETE_LINE then INSERT_LINE (HL = old_linenum, C = len, body in TOK_BUF!)
    LHLD REN_CUR_LN
    CALL DELETE_LINE
    LHLD REN_CUR_LN
    LDA REN_OUT_LEN
    MOV C, A
    CALL INSERT_LINE
.P1_ADV:
    ; Re-locate REN_CUR_LN (safe even after INSERT_LINE shifted program memory!)
    LHLD REN_CUR_LN
    CALL FIND_LINE
    MOV E, M
    INX H
    MOV D, M
    XCHG                        ; HL = next line header
    JMP .P1_LINE

; --- Phase 2: Stamp new line numbers from REN_TBL into every line header ---
.P2_START:
    LHLD REN_TBL
    XCHG                        ; DE = REN_TBL ptr
    LHLD PROG_START_PTR
.P2_L:
    MOV C, M
    INX H
    MOV B, M                    ; BC = next_ptr
    MOV A, B
    ORA C
    JZ .REN_EXIT
    INX H
    ; Skip old_num in REN_TBL (+2), read new_num (+2)
    INX D
    INX D
    LDAX D
    MOV M, A                    ; header.linenum_lo = new_lo
    INX H
    INX D
    LDAX D
    MOV M, A                    ; header.linenum_hi = new_hi
    INX D
    MOV H, B
    MOV L, C
    JMP .P2_L

.REN_EXIT:
    CALL VARS_CLEAR
    XRA A
    STA RUNNING
    JMP REPL_OK_RETURN

.CUR_NEW: DW 0
.STARTED: DB 0

; Helper: Append byte A to TOK_BUF at DE (clamped at 132 bytes)
REN_PUT_B:
    PUSH PSW
    LDA REN_OUT_LEN
    CPI 132
    JNC .RPB_OV
    INR A
    STA REN_OUT_LEN
    POP PSW
    STAX D
    INX D
    RET
.RPB_OV:
    POP PSW
    RET

; Helper: Look up DE (old_linenum) in REN_TBL (REN_CNT entries of [old(2), new(2)]).
; Returns CY=1 and HL=new_linenum if found, else CY=0 (DE preserved!).
REN_LOOKUP:
    LHLD REN_CNT
    MOV B, H
    MOV C, L
    LHLD REN_TBL
.RL_L:
    MOV A, B
    ORA C
    JZ .RL_NO
    MOV A, M
    INX H
    CMP E
    JNZ .RL_SK3
    MOV A, M
    CMP D
    JZ .RL_HIT
.RL_SK3:
    INX H
    INX H
    INX H
    DCX B
    JMP .RL_L
.RL_HIT:
    INX H
    MOV A, M
    INX H
    MOV H, M
    MOV L, A
    STC
    RET
.RL_NO:
    ORA A
    RET

; ============================================================================
; 3. EDIT <line | .>  (MBASIC-80 Section 2.16 Full Single-Line Editor)
; Subcommands: [i]Space, [i]BS/DEL, I<text><ESC|CR>, X, [i]D, H,
;              [i]S<ch>, [i]K<ch>, [i]C<chars>, <CR>, E, Q, L, A
; ============================================================================
EDIT_LN:        DW 0
EDIT_POS:       DB 0            ; Cursor index in EDIT_BUF (0..EDIT_LEN)
EDIT_LEN:       DB 0            ; Current length of EDIT_BUF (0..126)
EDIT_ORIG_LEN:  DB 0
EDIT_CNT:       DB 0            ; Repeat count [i] (default 1)
EDIT_CH:        DB 0            ; Search/kill target char
; Shared direct-mode scratch: EDIT never runs concurrently with REPL or INPUT!
EDIT_BUF        EQU REPL_LINE   ; Working ASCII line body (128 B in CPM_DMA)
EDIT_ORIG       EQU RT_INBUF    ; Original ASCII copy for 'A' command (130 B)

CMD_EDIT:
    CALL PARSE_LINENUM          ; Supports '.' for LAST_LINE_NUM!
    SHLD EDIT_LN
    SHLD LAST_LINE_NUM
    CALL FIND_LINE
    JNC ERR_UL                  ; Undefined line number
    ; Detokenize line body (HL+4) into EDIT_BUF and backup into EDIT_ORIG
    LXI D, 4
    DAD D                       ; HL -> tokenized body
    LXI D, EDIT_BUF
    CALL DETOKENIZE_TO_BUF      ; B = len
    MOV A, B
    STA EDIT_LEN
    STA EDIT_ORIG_LEN
    ; Backup EDIT_BUF -> EDIT_ORIG (128 bytes)
    LXI H, EDIT_BUF
    LXI D, EDIT_ORIG
    MVI B, 128
.EBK:
    MOV A, M
    STAX D
    INX H
    INX D
    DCR B
    JNZ .EBK

.ED_START_LINE:
    XRA A
    STA EDIT_POS
    ; Print "<linenum> "
    LHLD EDIT_LN
    LXI D, STR_NUMBUF
    MVI A, 0
    CALL RT_ITOA
    XCHG
    CALL RT_PUTS_Z
    MVI A, ' '
    CALL RT_PUTCH

.ED_CMD:
    ; Parse optional repeat count digits '0'..'9' (default 1)
    MVI B, 0                    ; B = accumulated count (0 = none given yet)
.ED_DIG:
    CALL RT_INKEY_WAIT
    CPI '0'
    JC .ED_GOT_CMD
    CPI '9' + 1
    JNC .ED_GOT_CMD
    SUI '0'
    MOV C, A
    ; B = B * 10 + C (clamped to 126)
    MOV A, B
    ADD A                       ; *2
    MOV D, A
    ADD A                       ; *4
    ADD A                       ; *8
    ADD D                       ; *10
    ADD C
    CPI 127
    JC .ED_DOK
    MVI A, 126
.ED_DOK:
    MOV B, A
    JMP .ED_DIG

.ED_GOT_CMD:
    MOV C, A                    ; C = command char
    MOV A, B
    ORA A
    JNZ .ED_CSET
    MVI A, 1
.ED_CSET:
    STA EDIT_CNT
    MOV A, C
    CPI CH_CR
    JZ .ED_CR
    CPI CH_LF
    JZ .ED_CR
    CPI ' '
    JZ .ED_SPACE
    CPI CH_BS
    JZ .ED_BS
    CPI 7FH                     ; Rubout / DEL
    JZ .ED_BS
    CALL RT_TOUPPER
    CPI 'I'
    JZ .ED_INS
    CPI 'X'
    JZ .ED_EXT
    CPI 'D'
    JZ .ED_DEL
    CPI 'H'
    JZ .ED_HACK
    CPI 'S'
    JZ .ED_SEARCH
    CPI 'K'
    JZ .ED_KILL
    CPI 'C'
    JZ .ED_CHANGE
    CPI 'E'
    JZ .ED_END_QUIET
    CPI 'Q'
    JZ .ED_QUIT
    CPI 'L'
    JZ .ED_LIST
    CPI 'A'
    JZ .ED_ABORT
    ; Unrecognized subcommand -> ring BEL (07H)
    MVI A, 07H
    CALL RT_PUTCH
    JMP .ED_CMD

; --- [i] Space: advance right i chars, printing passed chars ---
.ED_SPACE:
    LDA EDIT_CNT
    MOV B, A
.ESP_L:
    LDA EDIT_POS
    LXI H, EDIT_LEN
    CMP M
    JNC .ED_CMD                 ; At end of line
    CALL ED_GET_CUR
    CALL RT_PUTCH
    LDA EDIT_POS
    INR A
    STA EDIT_POS
    DCR B
    JNZ .ESP_L
    JMP .ED_CMD

; --- [i] BS/Rubout: move left i chars, echoing backed-over chars ---
.ED_BS:
    LDA EDIT_CNT
    MOV B, A
.EBS_L:
    LDA EDIT_POS
    ORA A
    JZ .ED_CMD
    DCR A
    STA EDIT_POS
    CALL ED_GET_CUR
    CALL RT_PUTCH
    DCR B
    JNZ .EBS_L
    JMP .ED_CMD

; --- X: extend line (print remainder, move to end, enter Insert Mode) ---
.ED_EXT:
    CALL ED_PRINT_REST
    LDA EDIT_LEN
    STA EDIT_POS
    JMP .ED_INS

; --- H: hack (delete from cursor to end of line, enter Insert Mode) ---
.ED_HACK:
    LDA EDIT_POS
    STA EDIT_LEN
    ; Fall through into Insert Mode!

; --- I<text><ESC|CR>: insert characters at EDIT_POS ---
.ED_INS:
    CALL RT_INKEY_WAIT
    CPI 1BH                     ; ESC -> exit insert mode back to Edit Mode!
    JZ .ED_CMD
    CPI CH_CR
    JZ .ED_CR
    CPI CH_LF
    JZ .ED_CR
    CPI CH_BS
    JZ .EINS_BS
    CPI 7FH
    JZ .EINS_BS
    CPI 20H
    JC .ED_INS
    ; Check room (EDIT_LEN < 126)
    MOV C, A
    LDA EDIT_LEN
    CPI 126
    JC .EINS_OK
    MVI A, 07H                  ; Line full -> BEL
    CALL RT_PUTCH
    JMP .ED_INS
.EINS_OK:
    ; Shift EDIT_BUF[EDIT_POS..EDIT_LEN-1] right by 1
    ; Start from end = EDIT_LEN down to EDIT_POS+1
    PUSH B                      ; Save char in C
    LDA EDIT_LEN
    MOV B, A                    ; B = EDIT_LEN
    LDA EDIT_POS
    MOV E, A
    MOV A, B
    SUB E                       ; A = count to shift (EDIT_LEN - EDIT_POS)
    JZ .EINS_PUT
    MOV C, A                    ; C = shift count
    LXI H, EDIT_BUF
    MOV E, B
    MVI D, 0
    DAD D                       ; HL = &EDIT_BUF[EDIT_LEN]
.EINS_SH:
    DCX H
    MOV A, M
    INX H
    MOV M, A
    DCX H
    DCR C
    JNZ .EINS_SH
.EINS_PUT:
    POP B                       ; C = char
    LXI H, EDIT_BUF
    LDA EDIT_POS
    MOV E, A
    MVI D, 0
    DAD D
    MOV M, C
    MOV A, C
    CALL RT_PUTCH
    LDA EDIT_POS
    INR A
    STA EDIT_POS
    LDA EDIT_LEN
    INR A
    STA EDIT_LEN
    JMP .ED_INS
.EINS_BS:
    ; Delete char to left of cursor in Insert Mode
    LDA EDIT_POS
    ORA A
    JZ .ED_INS
    DCR A
    STA EDIT_POS
    CALL ED_DEL_ONE
    MVI A, CH_BS
    CALL RT_PUTCH
    JMP .ED_INS

; --- [i] D: delete i chars at cursor, echoing deleted chars in \...\ ---
.ED_DEL:
    LDA EDIT_POS
    LXI H, EDIT_LEN
    CMP M
    JNC .ED_CMD
    MVI A, 5CH                  ; '\'
    CALL RT_PUTCH
    LDA EDIT_CNT
    MOV B, A
.EDL_L:
    LDA EDIT_POS
    LXI H, EDIT_LEN
    CMP M
    JNC .EDL_E
    CALL ED_GET_CUR
    CALL RT_PUTCH
    CALL ED_DEL_ONE
    DCR B
    JNZ .EDL_L
.EDL_E:
    MVI A, 5CH                  ; '\'
    CALL RT_PUTCH
    JMP .ED_CMD

; --- [i] S<ch>: search for ith occurrence of <ch> ---
.ED_SEARCH:
    CALL RT_INKEY_WAIT
    STA EDIT_CH
    LDA EDIT_CNT
    MOV B, A                    ; B = occurrences remaining
.ES_L:
    LDA EDIT_POS
    LXI H, EDIT_LEN
    CMP M
    JNC .ED_CMD                 ; Reached end without finding
    CALL ED_GET_CUR
    CALL RT_PUTCH
    LDA EDIT_POS
    INR A
    STA EDIT_POS
    ; Check char at new EDIT_POS
    LXI H, EDIT_LEN
    CMP M
    JNC .ED_CMD
    CALL ED_GET_CUR
    LXI H, EDIT_CH
    CMP M
    JNZ .ES_L
    DCR B
    JNZ .ES_L
    JMP .ED_CMD

; --- [i] K<ch>: kill up to ith occurrence of <ch>, echoing deleted in \...\ ---
.ED_KILL:
    CALL RT_INKEY_WAIT
    STA EDIT_CH
    LDA EDIT_POS
    LXI H, EDIT_LEN
    CMP M
    JNC .ED_CMD
    MVI A, 5CH                  ; '\'
    CALL RT_PUTCH
    LDA EDIT_CNT
    MOV B, A
.EK_L:
    LDA EDIT_POS
    LXI H, EDIT_LEN
    CMP M
    JNC .EK_E
    CALL ED_GET_CUR
    LXI H, EDIT_CH
    CMP M
    JNZ .EK_DEL
    DCR B
    JZ .EK_E                    ; Reached ith occurrence -> stop BEFORE it!
.EK_DEL:
    CALL ED_GET_CUR
    CALL RT_PUTCH
    CALL ED_DEL_ONE
    JMP .EK_L
.EK_E:
    MVI A, 5CH                  ; '\'
    CALL RT_PUTCH
    JMP .ED_CMD

; --- [i] C<ch1..chi>: overwrite next i chars at cursor ---
.ED_CHANGE:
    LDA EDIT_CNT
    MOV B, A
.EC_L:
    LDA EDIT_POS
    LXI H, EDIT_LEN
    CMP M
    JNC .ED_CMD
    PUSH B
    CALL RT_INKEY_WAIT
    POP B
    CPI 1BH                     ; ESC cancels remaining changes
    JZ .ED_CMD
    LXI H, EDIT_BUF
    PUSH PSW
    LDA EDIT_POS
    MOV E, A
    MVI D, 0
    DAD D
    POP PSW
    MOV M, A
    CALL RT_PUTCH
    LDA EDIT_POS
    INR A
    STA EDIT_POS
    DCR B
    JNZ .EC_L
    JMP .ED_CMD

; --- L: list remainder, newline, restart at beginning keeping edits ---
.ED_LIST:
    CALL ED_PRINT_REST
    CALL RT_CRLF
    JMP .ED_START_LINE

; --- A: abort changes, restore EDIT_ORIG, restart at beginning ---
.ED_ABORT:
    CALL RT_CRLF
    LDA EDIT_ORIG_LEN
    STA EDIT_LEN
    LXI H, EDIT_ORIG
    LXI D, EDIT_BUF
    MVI B, 128
.EAB:
    MOV A, M
    STAX D
    INX H
    INX D
    DCR B
    JNZ .EAB
    JMP .ED_START_LINE

; --- Q: quit without saving ---
.ED_QUIT:
    CALL RT_CRLF
    XRA A
    STA RUNNING
    JMP REPL_OK_RETURN

; --- <CR>: print remainder, save edited line, exit ---
.ED_CR:
    CALL ED_PRINT_REST
.ED_END_QUIET:
    CALL RT_CRLF
    ; NUL-terminate EDIT_BUF at EDIT_LEN
    LXI H, EDIT_BUF
    LDA EDIT_LEN
    MOV E, A
    MVI D, 0
    DAD D
    MVI M, 0
    ; If empty -> delete line, else tokenize & insert!
    LDA EDIT_LEN
    ORA A
    JNZ .ED_SAVE
    LHLD EDIT_LN
    CALL DELETE_LINE
    JMP .ED_EXIT
.ED_SAVE:
    LXI H, EDIT_BUF
    LXI D, TOK_BUF
    CALL TOKENIZE_LINE          ; C = token len
    PUSH B
    LHLD EDIT_LN
    CALL DELETE_LINE
    POP B
    LHLD EDIT_LN
    CALL INSERT_LINE
.ED_EXIT:
    CALL VARS_CLEAR
    XRA A
    STA RUNNING
    JMP REPL_OK_RETURN

; --- EDIT helper: return char at EDIT_BUF[EDIT_POS] in A (preserves B) ---
ED_GET_CUR:
    LXI H, EDIT_BUF
    LDA EDIT_POS
    MOV E, A
    MVI D, 0
    DAD D
    MOV A, M
    RET

; --- EDIT helper: print EDIT_BUF[EDIT_POS .. EDIT_LEN-1] ---
ED_PRINT_REST:
    LDA EDIT_POS
    MOV C, A
    LDA EDIT_LEN
    SUB C
    RZ
    RC
    MOV B, A
    LXI H, EDIT_BUF
    MOV E, C
    MVI D, 0
    DAD D
    JMP RT_PUTS_LEN

; --- EDIT helper: delete 1 char at EDIT_BUF[EDIT_POS], decrement EDIT_LEN (preserves B) ---
ED_DEL_ONE:
    PUSH B
    LDA EDIT_LEN
    MOV B, A
    LDA EDIT_POS
    INR A
    MOV C, A                    ; C = EDIT_POS + 1
    MOV A, B
    SUB C                       ; A = bytes to shift left
    JZ .EDO_DEC
    JC .EDO_DEC
    MOV B, A
    LXI H, EDIT_BUF
    LDA EDIT_POS
    MOV E, A
    MVI D, 0
    DAD D                       ; HL = &EDIT_BUF[EDIT_POS]
.EDO_SH:
    INX H
    MOV A, M
    DCX H
    MOV M, A
    INX H
    DCR B
    JNZ .EDO_SH
.EDO_DEC:
    LDA EDIT_LEN
    DCR A
    STA EDIT_LEN
    POP B
    RET
