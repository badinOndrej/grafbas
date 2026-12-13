; ============================================================================
; GRAFBAS Interactive & CP/M 2.2 (MIKROS 2.2) File Commands
; Commands: NEW, RUN, LIST, DELETE, LOAD, SAVE, FILES, KILL, SYSTEM
; ============================================================================

FILE_FCB        EQU RT_REN_FCB  ; Shares 52B FCB scratch (mutually exclusive with NAME/LOF!)
FILE_DMA        EQU REPL_LINE   ; 128-byte CP/M DMA (disjoint from TOK_BUF & INPUT_LINE_BUF!)
FILE_POS:       DB 0            ; Current byte offset in FILE_DMA (0..128)
FILE_EOF:       DB 0

; ----------------------------------------------------------------------------
; CMD_NEW: Erase program and clear all variables
; ----------------------------------------------------------------------------
CMD_NEW:
    CALL RT_FIO_CLOSE_ALL
    CALL PROG_INIT
    XRA A
    STA RUNNING
    STA RT_OPT_BASE
    STA RT_TRACE_ON
    STA RT_OUT_DEV
    CALL RT_RESET_USR
    JMP REPL_OK_RETURN

; ----------------------------------------------------------------------------
; CMD_RUN: RUN [linenum | "filename"]
; ----------------------------------------------------------------------------
CMD_RUN:
    CALL SKIP_SP
    CPI '"'
    JZ .RUN_FILE
    ORA A
    JZ .RUN_START
    CPI ':'
    JZ .RUN_START
    ; RUN linenum
    CALL PARSE_LINENUM
    PUSH H
    CALL RT_FIO_CLOSE_ALL
    CALL EXEC_RESET_STACKS
    CALL VARS_CLEAR
    POP H
    JMP JUMP_TO_LINE
.RUN_FILE:
    CALL PARSE_BAS_FILENAME
    ; Accept optional ",R" BEFORE LOAD_FROM_FCB overwrites TOK_BUF!
    MVI B, 0
    CALL SKIP_SP
    CPI ','
    JNZ .RUN_F_LD
    INX H
    SHLD TXTPTR
    CALL SKIP_SP
    CALL RT_TOUPPER
    CPI 'R'
    JNZ ERR_SN
    INX H
    SHLD TXTPTR
    MVI B, 1                    ; ,R keeps open data files!
.RUN_F_LD:
    MOV A, B
    ORA A
    CZ RT_FIO_CLOSE_ALL
    CALL LOAD_FROM_FCB
    JMP .RUN_START_KEEP
.RUN_START:
    CALL RT_FIO_CLOSE_ALL
.RUN_START_KEEP:
    CALL EXEC_RESET_STACKS
    CALL VARS_CLEAR
    LHLD PROG_START_PTR
    MOV E, M
    INX H
    MOV D, M
    MOV A, D
    ORA E
    JZ .EMPTY
    DCX H                       ; HL = first line header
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
.EMPTY:
    XRA A
    STA RUNNING
    RET

; ----------------------------------------------------------------------------
; CMD_LIST: LIST [start[-end]]
; ----------------------------------------------------------------------------
CMD_LIST:
    LXI H, 0
    SHLD .L_MIN
    LXI H, 0FFFFH
    SHLD .L_MAX
    CALL SKIP_SP
    ORA A
    JZ .DO_LIST
    CPI ':'
    JZ .DO_LIST
    CPI '-'
    JZ .ONLY_MAX
    CALL PARSE_LINENUM
    SHLD .L_MIN
    SHLD .L_MAX
    CALL SKIP_SP
    CPI '-'
    JNZ .DO_LIST
.ONLY_MAX:
    INX H
    SHLD TXTPTR
    CALL SKIP_SP
    ORA A
    JZ .MAX_INF
    CPI ':'
    JZ .MAX_INF
    CALL PARSE_LINENUM
    SHLD .L_MAX
    JMP .DO_LIST
.MAX_INF:
    LXI H, 0FFFFH
    SHLD .L_MAX
.DO_LIST:
    LHLD PROG_START_PTR
.LOOP:
    MOV E, M
    INX H
    MOV D, M                    ; DE = next_ptr
    MOV A, D
    ORA E
    RZ                          ; End of program
    PUSH D                      ; Save next_ptr
    INX H
    MOV E, M
    INX H
    MOV D, M                    ; DE = line_num
    INX H                       ; HL = tokenized line start
    ; Check .L_MIN <= line_num <= .L_MAX (unsigned compare!)
    PUSH H
    LHLD .L_MIN
    MOV A, D
    CMP H
    JC .SKIP_L
    JNZ .CHK_MAX
    MOV A, E
    CMP L
    JC .SKIP_L
.CHK_MAX:
    LHLD .L_MAX
    MOV A, H
    CMP D
    JC .SKIP_L
    JNZ .PRINT_L
    MOV A, L
    CMP E
    JC .SKIP_L
.PRINT_L:
    ; Track LAST_LINE_NUM and print line number + space + detokenized line + CRLF
    XCHG                        ; HL = line_num
    SHLD LAST_LINE_NUM
    LXI D, STR_NUMBUF
    MVI A, 0
    CALL RT_ITOA
    XCHG
    CALL RT_PUTS_Z
    MVI A, ' '
    CALL RT_PUTCH
    POP H                       ; HL = tokenized text
    CALL DETOKENIZE_PRINT
    CALL RT_CRLF
    POP H                       ; HL = next_ptr
    JMP .LOOP
.SKIP_L:
    POP H
    POP H
    JMP .LOOP
.L_MIN: DW 0
.L_MAX: DW 0

; ----------------------------------------------------------------------------
; CMD_DELETE: DELETE [start][-end]  (supports DELETE 40, DELETE 40-100, DELETE -40, .)
; ----------------------------------------------------------------------------
CMD_DELETE:
    LXI H, 0
    SHLD .D_MIN
    CALL SKIP_SP
    CPI '-'
    JZ .DEL_TO
    CALL PARSE_LINENUM
    SHLD .D_MIN
    SHLD .D_MAX
    CALL SKIP_SP
    CPI '-'
    JNZ .DO_DEL
.DEL_TO:
    INX H
    SHLD TXTPTR
    CALL PARSE_LINENUM
    SHLD .D_MAX
.DO_DEL:
    ; Repeatedly find first line in [D_MIN..D_MAX] and delete it
.DLOOP:
    LHLD PROG_START_PTR
.SCAN:
    MOV E, M
    INX H
    MOV D, M
    MOV A, D
    ORA E
    JZ .DDONE
    INX H
    MOV C, M
    INX H
    MOV B, M                    ; BC = line_num
    ; Check D_MIN <= BC <= D_MAX
    PUSH D
    LHLD .D_MIN
    MOV A, B
    CMP H
    JC .NEXT
    JNZ .CK2
    MOV A, C
    CMP L
    JC .NEXT
.CK2:
    LHLD .D_MAX
    MOV A, H
    CMP B
    JC .DDONE_POP
    JNZ .KILL_IT
    MOV A, L
    CMP C
    JC .DDONE_POP
.KILL_IT:
    POP D
    MOV H, B
    MOV L, C
    CALL DELETE_LINE
    JMP .DLOOP
.NEXT:
    POP H                       ; HL = next_ptr
    JMP .SCAN
.DDONE_POP:
    POP D
.DDONE:
    CALL VARS_CLEAR
    RET
.D_MIN: DW 0
.D_MAX: DW 0

; ----------------------------------------------------------------------------
; Helper: Parse filename string expression into FILE_FCB (default ext "BAS")
; ----------------------------------------------------------------------------
PARSE_BAS_FILENAME:
    CALL EVAL_STR               ; HL = string descriptor
    MOV B, M                    ; length
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    XCHG                        ; HL = text, B = length
    LXI D, FILE_FCB
    CALL RT_PARSE_FCB
    ; If ext is all spaces, default to "BAS"
    LDA FILE_FCB+9
    CPI ' '
    RNZ
    MVI A, 'B'
    STA FILE_FCB+9
    MVI A, 'A'
    STA FILE_FCB+10
    MVI A, 'S'
    STA FILE_FCB+11
    RET

; ----------------------------------------------------------------------------
; CMD_LOAD: LOAD "filename[.BAS]" [, R]
; Reads plain ASCII BASIC source from CP/M file, tokenizes and stores lines!
; With ,R option, immediately runs the loaded program (MBASIC p. 2-47).
; ----------------------------------------------------------------------------
CMD_LOAD:
    CALL PARSE_BAS_FILENAME
    ; Parse optional ",R" BEFORE LOAD_FROM_FCB overwrites TOK_BUF!
    MVI B, 0
    CALL SKIP_SP
    CPI ','
    JNZ .LOAD_DO
    INX H
    SHLD TXTPTR
    CALL SKIP_SP
    CALL RT_TOUPPER
    CPI 'R'
    JNZ ERR_SN
    INX H
    SHLD TXTPTR
    MVI B, 1
.LOAD_DO:
    PUSH B
    CALL LOAD_FROM_FCB
    POP B
    MOV A, B
    ORA A
    JZ .LOAD_DONE
    CALL CMD_RUN_START
    CALL RUN_LOOP
    JMP REPL_OK_RETURN
.LOAD_DONE:
    XRA A
    STA RUNNING
    JMP REPL_OK_RETURN

; ----------------------------------------------------------------------------
; CMD_MERGE: MERGE "filename[.BAS]"
; Merges ASCII BASIC lines from disk into current program without clearing it!
; ----------------------------------------------------------------------------
CMD_MERGE:
    CALL PARSE_BAS_FILENAME
    MVI A, 1
    STA FILE_MERGE_MODE
    CALL LOAD_FROM_FCB_MODE
    XRA A
    STA FILE_MERGE_MODE
    STA RUNNING
    JMP REPL_OK_RETURN

FILE_MERGE_MODE: DB 0

CMD_LOAD_INNER:
    CALL PARSE_BAS_FILENAME
LOAD_FROM_FCB:
    XRA A
    STA FILE_MERGE_MODE
LOAD_FROM_FCB_MODE:
    LXI D, FILE_FCB
    MVI C, BDOS_OPEN
    CALL CPM_BDOS
    CPI 0FFH
    JZ ERR_FN                   ; File not found
    LDA FILE_MERGE_MODE
    ORA A
    CZ PROG_INIT                ; Clear program ONLY if LOAD (not MERGE!)
    MVI A, 128
    STA FILE_POS
    XRA A
    STA FILE_EOF
.LINE_LOOP:
    ; Read one ASCII line into INPUT_LINE_BUF
    LXI H, INPUT_LINE_BUF
    MVI B, 0
.CH_LOOP:
    CALL FILE_GETCH
    JC .END_FILE
    CPI CH_EOF
    JZ .END_FILE
    CPI CH_CR
    JZ .GOT_LINE
    CPI CH_LF
    JZ .GOT_LINE                ; Handles both CRLF (empty on LF) and LF-only files!
    MOV C, A
    MOV A, B
    CPI 126
    JNC .CH_LOOP
    MOV M, C
    INX H
    INR B
    JMP .CH_LOOP
.GOT_LINE:
    ; Peek/consume optional LF? Skipping LF in .CH_LOOP handles both CRLF and LF!
    ; Wait: what about LF-only Unix files?! Handle LF as line terminator when B > 0!
    MVI M, 0
    MOV A, B
    ORA A
    JZ .LINE_LOOP
    PUSH B
    LXI H, INPUT_LINE_BUF
    CALL STORE_ASCII_LINE
    POP B
    JMP .LINE_LOOP
.END_FILE:
    MVI M, 0
    MOV A, B
    ORA A
    JZ .CLOSE
    LXI H, INPUT_LINE_BUF
    CALL STORE_ASCII_LINE
.CLOSE:
    LXI D, FILE_FCB
    MVI C, BDOS_CLOSE
    CALL CPM_BDOS
    JMP VARS_CLEAR

; Read 1 byte from open FILE_FCB using FILE_DMA. Returns A = byte, CY=1 on EOF.
FILE_GETCH:
    PUSH H
    PUSH D
    PUSH B
    LDA FILE_POS
    CPI 128
    JC .HAVE
    ; Read next 128-byte CP/M sector
    LXI D, FILE_DMA
    MVI C, BDOS_SETDMA
    CALL CPM_BDOS
    LXI D, FILE_FCB
    MVI C, BDOS_READSEQ
    CALL CPM_BDOS
    ORA A
    JNZ .EOF
    XRA A
    STA FILE_POS
.HAVE:
    MOV E, A
    MVI D, 0
    INR A
    STA FILE_POS
    LXI H, FILE_DMA
    DAD D
    MOV A, M
    POP B
    POP D
    POP H
    ORA A                       ; CY=0
    RET
.EOF:
    POP B
    POP D
    POP H
    STC
    RET

; ----------------------------------------------------------------------------
; CMD_SAVE: SAVE "filename[.BAS]"
; Writes program as plain ASCII text with CR/LF and 1AH EOF padding!
; ----------------------------------------------------------------------------
CMD_SAVE:
    CALL PARSE_BAS_FILENAME
    ; Accept optional ",A" (ASCII format, which is always our native format!)
    CALL SKIP_SP
    CPI ','
    JNZ .SAVE_GO
    INX H
    SHLD TXTPTR
    CALL SKIP_SP
    CALL RT_TOUPPER
    CPI 'A'
    JNZ ERR_SN
    INX H
    SHLD TXTPTR
.SAVE_GO:
    ; Delete existing file if any, then MAKE
    LXI D, FILE_FCB
    MVI C, BDOS_DELETE
    CALL CPM_BDOS
    LXI D, FILE_FCB
    MVI C, BDOS_MAKE
    CALL CPM_BDOS
    CPI 0FFH
    JZ ERR_DF                   ; Disk full / create failed
    XRA A
    STA FILE_POS
    ; Walk all program lines
    LHLD PROG_START_PTR
.SLOOP:
    MOV E, M
    INX H
    MOV D, M
    MOV A, D
    ORA E
    JZ .FINISH
    PUSH D                      ; Save next_ptr
    INX H
    MOV E, M
    INX H
    MOV D, M                    ; DE = line_num
    INX H                       ; HL = tokenized line
    PUSH H
    ; Write decimal line number
    XCHG
    LXI D, STR_NUMBUF
    MVI A, 0
    CALL RT_ITOA
    XCHG
.WN:
    MOV A, M
    ORA A
    JZ .WSP
    CALL FILE_PUTCH
    INX H
    JMP .WN
.WSP:
    MVI A, ' '
    CALL FILE_PUTCH
    ; Detokenize line directly to FILE_PUTCH
    POP H
.WT:
    MOV A, M
    ORA A
    JZ .WCRLF
    INX H
    ORA A
    JP .WCH
    CPI TOK_EXT_PREFIX
    JZ .WEXT
    ; Expand token from KW_TABLE
    LXI D, KW_TABLE
    CALL FILE_PUT_TOKEN_TBL
    JMP .WT
.WEXT:
    MOV A, M
    INX H
    LXI D, XKW_TABLE
    CALL FILE_PUT_TOKEN_TBL
    JMP .WT
.WCH:
    CALL FILE_PUTCH
    JMP .WT
.WCRLF:
    MVI A, CH_CR
    CALL FILE_PUTCH
    MVI A, CH_LF
    CALL FILE_PUTCH
    POP H                       ; next_ptr
    JMP .SLOOP
.FINISH:
    ; Pad remaining sector with 1AH (CP/M EOF) and flush
    LDA FILE_POS
    ORA A
    JZ .CLOSE
.PAD:
    MVI A, CH_EOF
    CALL FILE_PUTCH
    LDA FILE_POS
    ORA A
    JNZ .PAD
.CLOSE:
    LXI D, FILE_FCB
    MVI C, BDOS_CLOSE
    CALL CPM_BDOS
    RET

FILE_PUTCH:
    PUSH H
    PUSH D
    PUSH B
    MOV C, A
    LDA FILE_POS
    MOV E, A
    MVI D, 0
    LXI H, FILE_DMA
    DAD D
    MOV M, C
    INR A
    STA FILE_POS
    CPI 128
    JC .DONE
    ; Flush 128-byte sector
    LXI D, FILE_DMA
    MVI C, BDOS_SETDMA
    CALL CPM_BDOS
    LXI D, FILE_FCB
    MVI C, BDOS_WRITESEQ
    CALL CPM_BDOS
    ORA A
    JNZ ERR_DF
    XRA A
    STA FILE_POS
.DONE:
    POP B
    POP D
    POP H
    RET

FILE_PUT_TOKEN_TBL:
    PUSH H
    XCHG                        ; HL = table (KW_TABLE or XKW_TABLE)
    CALL FIND_KW_STR
    JNC .D
.OUT:
    MOV A, M
    INX H
    PUSH PSW
    ANI 7FH
    CALL FILE_PUTCH
    POP PSW
    ORA A
    JP .OUT
.D:
    POP H
    RET

; ----------------------------------------------------------------------------
; CMD_FILES: FILES ["pattern"] - CP/M directory listing
; ----------------------------------------------------------------------------
CMD_FILES:
    CALL SKIP_SP
    ORA A
    JZ .ALL
    CPI ':'
    JZ .ALL
    CALL EVAL_STR
    MOV B, M
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    XCHG
    LXI D, FILE_FCB
    CALL RT_PARSE_FCB
    JMP .DO_SEARCH
.ALL:
    LXI H, .WILDCARD
    MVI B, 3
    LXI D, FILE_FCB
    CALL RT_PARSE_FCB
.DO_SEARCH:
    LXI D, FILE_DMA
    MVI C, BDOS_SETDMA
    CALL CPM_BDOS
    LXI D, FILE_FCB
    MVI C, BDOS_SFIRST
    CALL CPM_BDOS
.LOOP:
    CPI 0FFH
    JZ .DONE
    ; Dir entry is at FILE_DMA + (A * 32)
    ADD A
    ADD A
    ADD A
    ADD A
    ADD A
    MOV E, A
    MVI D, 0
    LXI H, FILE_DMA
    DAD D
    INX H                       ; Skip drive byte -> 8-char name + 3-char ext
    MVI B, 8
.N:
    MOV A, M
    ANI 7FH
    CALL RT_PUTCH
    INX H
    DCR B
    JNZ .N
    MVI A, '.'
    CALL RT_PUTCH
    MVI B, 3
.E:
    MOV A, M
    ANI 7FH
    CALL RT_PUTCH
    INX H
    DCR B
    JNZ .E
    MVI A, ' '
    CALL RT_PUTCH
    MVI A, ' '
    CALL RT_PUTCH
    LDA RT_CON_COL
    CPI 36
    JC .NEXT
    CALL RT_CRLF
.NEXT:
    LXI D, FILE_FCB
    MVI C, BDOS_SNEXT
    CALL CPM_BDOS
    JMP .LOOP
.DONE:
    LDA RT_CON_COL
    ORA A
    RZ
    JMP RT_CRLF
.WILDCARD: DB "*.*"

; ----------------------------------------------------------------------------
; CMD_KILL: KILL "filename"
; ----------------------------------------------------------------------------
CMD_KILL:
    CALL PARSE_BAS_FILENAME
    LXI D, FILE_FCB
    MVI C, BDOS_DELETE
    CALL CPM_BDOS
    CPI 0FFH
    JZ ERR_FN
    RET

; ----------------------------------------------------------------------------
; CMD_SYSTEM: Exit cleanly back to MIKROS 2.2 (CP/M 2.2)
; ----------------------------------------------------------------------------
CMD_SYSTEM:
    CALL RT_FIO_CLOSE_ALL
    CALL RT_RESTORE_CUR
    JMP CPM_WBOOT
