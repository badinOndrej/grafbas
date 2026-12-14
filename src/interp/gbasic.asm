; ============================================================================
; GRAFBAS Interactive BASIC Interpreter (GBASIC.COM)
; Target: TESLA PMD 85-3 (MHB8080A) under MIKROS 2.2 (CP/M 2.2)
; ============================================================================

        ORG 0100H
        JMP GBASIC_START

        INCLUDE "equ.inc"
        INCLUDE "tokens.inc"
        INCLUDE "cpm_io.asm"
        INCLUDE "int16.asm"
        INCLUDE "float32_regs.asm"
        INCLUDE "float32.asm"
        INCLUDE "float32_fmt.asm"
        INCLUDE "math32.asm"
        INCLUDE "strings.asm"
        INCLUDE "fileio.asm"
        INCLUDE "sound.asm"
        INCLUDE "vram_gfx.asm"
        INCLUDE "vars.asm"

; --- Shared Execution & Expression State (resident in REG0 for bank safety) ---
TXTPTR:         DW 0            ; Current execution pointer inside tokenized line
CUR_LINE_PTR:   DW 0            ; Pointer to current line header (0 = direct mode)
CUR_LINE_NUM:   DW 0            ; Current line number (0FFFFH = direct mode)
DATA_PTR:       DW 0            ; Byte pointer inside DATA statement (0 = need next DATA)
RUNNING:        DB 0            ; 1 = running program, 0 = direct mode
VAL_TYPE:       DB 0
IVAL:           DW 0
SVAL:           DW 0

; --- Program Memory Pointers ---
PROG_START_PTR: DW PROG_MEM
PROG_END:       DW PROG_MEM     ; Points to terminating DW 0000H
LAST_LINE_NUM:  DW 0            ; Current line '.' for EDIT, LIST, AUTO, DELETE

TOK_BUF:        DS 136          ; Temporary buffer for tokenizing input line
RT_INBUF:       DS 130          ; BDOS 10 / INPUT / USING / EDIT_ORIG scratch
REPL_LINE       EQU CPM_DMA     ; Reuse CP/M 0080H..00FFH (128B) after startup!

; --- Permanent Messages ---
MSG_OK:
    DB "Ok", CH_CR, CH_LF, 0
MSG_STOP:
    DB "Break", 0
MSG_BREAK:
    DB "^C Break", 0
MSG_IN:
    DB " in ", 0

; Error trapping state (ON ERROR GOTO / RESUME / ERR / ERL)
ERR_TRAP_LINE:    DW 0          ; 0 = disabled, else target line number
IN_ERR_TRAP:      DB 0          ; 1 while inside error handler
LAST_ERR:         DW 0          ; Last error code (1..254)
LAST_ERL:         DW 0          ; Line number where error occurred (65535 = direct)
ERR_RESUME_TXTPTR: DW 0         ; Saved statement start TXTPTR for RESUME
ERR_RESUME_LINE:  DW 0          ; Saved statement line header for RESUME
STMT_TXTPTR:      DW 0          ; Current statement start TXTPTR
STMT_LINE_PTR:    DW 0          ; Current statement line header

; Error entry points (standard MBASIC-80 Appendix J error codes!)
ERR_NF: MVI A, 1
        JMP RAISE_ERR_CODE
ERR_SN: MVI A, 2
        JMP RAISE_ERR_CODE
ERR_RG: MVI A, 3
        JMP RAISE_ERR_CODE
ERR_OD: MVI A, 4
        JMP RAISE_ERR_CODE
ERR_FC: MVI A, 5
        JMP RAISE_ERR_CODE
ERR_OV: MVI A, 6
        JMP RAISE_ERR_CODE
ERR_OM: MVI A, 7
        JMP RAISE_ERR_CODE
ERR_UL: MVI A, 8
        JMP RAISE_ERR_CODE
ERR_BS: MVI A, 9
        JMP RAISE_ERR_CODE
ERR_DD: MVI A, 10
        JMP RAISE_ERR_CODE
ERR_DZ: MVI A, 11
        JMP RAISE_ERR_CODE
ERR_ID: MVI A, 12
        JMP RAISE_ERR_CODE
ERR_TM: MVI A, 13
        JMP RAISE_ERR_CODE
ERR_OS: MVI A, 14
        JMP RAISE_ERR_CODE
ERR_ST: MVI A, 15
        JMP RAISE_ERR_CODE
ERR_CN: MVI A, 17
        JMP RAISE_ERR_CODE
ERR_UF: MVI A, 18
        JMP RAISE_ERR_CODE
ERR_NR: MVI A, 19
        JMP RAISE_ERR_CODE
ERR_RE: MVI A, 20
        JMP RAISE_ERR_CODE
ERR_WH: MVI A, 26
        JMP RAISE_ERR_CODE
ERR_WE: MVI A, 27
        JMP RAISE_ERR_CODE
ERR_FN: MVI A, 53
        JMP RAISE_ERR_CODE
ERR_DF: MVI A, 61
        JMP RAISE_ERR_CODE

; Compact lookup table: [code(1B), ch1, ch2] -> prints "?<ch1><ch2> Error"
ERR_CODE_TBL:
    DB 1,  'N','F',  2,  'S','N',  3,  'R','G',  4,  'O','D'
    DB 5,  'F','C',  6,  'O','V',  7,  'O','M',  8,  'U','L'
    DB 9,  'B','S',  10, 'D','D',  11, '/','0',  12, 'I','D'
    DB 13, 'T','M',  14, 'O','S',  15, 'L','S',  17, 'C','N'
    DB 18, 'U','F',  19, 'N','R',  20, 'R','E',  26, 'W','H'
    DB 27, 'W','E',  50, 'F','O',  52, 'B','N',  53, 'F','N'
    DB 54, 'F','M',  55, 'A','O',  61, 'D','F',  62, 'I','E'
    DB 63, 'B','R',  64, 'N','M',  0
MSG_ERR_TAIL:
    DB " Error", 0

; ----------------------------------------------------------------------------
; RAISE_ERR_CODE: Handle error code in A (1..254).
; If ON ERROR GOTO is active and not already in trap, transfer to handler!
; Otherwise print "?XX Error [in linenum]" and return cleanly to REPL.
; ----------------------------------------------------------------------------
RAISE_ERR_CODE:
    ; Always restore base PG03+ROM bank and console output (errors may come from PG04!)
    CALL BANK_RESTORE_BASE
    MOV B, A
    XRA A
    STA RT_OUT_DEV
    ; Record LAST_ERR and LAST_ERL
    MOV L, B
    MVI H, 0
    SHLD LAST_ERR
    LHLD CUR_LINE_NUM
    SHLD LAST_ERL
    MOV A, H
    ANA L
    CPI 0FFH
    JZ .NOT_DIR_LN
    SHLD LAST_LINE_NUM
.NOT_DIR_LN:
    ; Check if ON ERROR GOTO trap is active and IN_ERR_TRAP == 0
    LDA IN_ERR_TRAP
    ORA A
    JNZ PRINT_ERR_HALT
    LHLD ERR_TRAP_LINE
    MOV A, H
    ORA L
    JZ PRINT_ERR_HALT
    ; Save resume pointers from current statement start
    LHLD STMT_TXTPTR
    SHLD ERR_RESUME_TXTPTR
    LHLD STMT_LINE_PTR
    SHLD ERR_RESUME_LINE
    MVI A, 1
    STA IN_ERR_TRAP
    ; Reset CPU stack and jump into RUN_LOOP at ERR_TRAP_LINE!
    LHLD TOP_STACK
    SPHL
    MVI A, 1
    STA RUNNING
    LHLD ERR_TRAP_LINE
    CALL B_JUMP_TO_LINE
    CALL B_RUN_LOOP
    JMP REPL_OK_RETURN

PRINT_ERR_HALT:
    XRA A
    STA RT_OUT_DEV
    STA IN_ERR_TRAP
    LDA RT_CON_COL
    ORA A
    JZ .P
    CALL RT_CRLF
.P:
    ; Look up 2-char error code in ERR_CODE_TBL (default "UE" = unprintable)
    LDA LAST_ERR
    MOV B, A
    LXI H, ERR_CODE_TBL
    MVI D, 'U'
    MVI E, 'E'
.EL:
    MOV A, M
    ORA A
    JZ .EF
    CMP B
    JZ .EM
    INX H
    INX H
    INX H
    JMP .EL
.EM:
    INX H
    MOV D, M
    INX H
    MOV E, M
.EF:
    MVI A, '?'
    CALL RT_PUTCH
    MOV A, D
    CALL RT_PUTCH
    MOV A, E
    CALL RT_PUTCH
    LXI H, MSG_ERR_TAIL
    CALL RT_PUTS_Z
    LDA RUNNING
    ORA A
    JZ .DONE
    LXI H, MSG_IN
    CALL RT_PUTS_Z
    LHLD LAST_ERL
    LXI D, STR_NUMBUF
    MVI A, 0
    CALL RT_ITOA
    XCHG
    CALL RT_PUTS_Z
.DONE:
    CALL RT_CRLF
    XRA A
    STA RUNNING
    JMP REPL_TOP

; ----------------------------------------------------------------------------
; Permanent entry stubs jumped to by one-time GBASIC_START (which lives inside
; PROG_MEM and is reclaimed as BASIC program RAM the moment PROG_INIT runs!).
; ----------------------------------------------------------------------------
REPL_AUTO_RUN:
    CALL PROG_INIT
    CALL B_LOAD_FROM_FCB
    CALL CMD_RUN_START
    CALL B_RUN_LOOP
    JMP REPL_OK_RETURN

REPL_START_INTERACTIVE:
    CALL PROG_INIT
    ; Fall through to REPL_OK_RETURN!

; ----------------------------------------------------------------------------
; REPL Loop
; ----------------------------------------------------------------------------
REPL_OK_RETURN:
    CALL BANK_RESTORE_BASE
    LHLD TOP_STACK
    SPHL
    LXI H, MSG_OK
    CALL RT_PUTS_Z
REPL_TOP:
    CALL BANK_RESTORE_BASE
    LHLD TOP_STACK
    SPHL
    XRA A
    STA RUNNING
    LXI H, 0
    SHLD CUR_LINE_PTR
    LXI H, 0FFFFH
    SHLD CUR_LINE_NUM
.PROMPT_LOOP:
    LXI H, REPL_LINE
    CALL RT_READLINE
    ; If empty line (or EOF on stdin in batch mode? Handle 1AH cleanly!), loop
    ORA A
    JZ .CHK_EOF
    LXI H, REPL_LINE
    ; Skip leading spaces
.SP:
    MOV A, M
    CPI ' '
    JNZ .CHK_NUM
    INX H
    JMP .SP
.CHK_NUM:
    ORA A
    JZ .PROMPT_LOOP
    CPI CH_EOF
    JZ RT_WBOOT
    CALL IS_DIGIT
    JC .EDIT_PROG_LINE
    ; Direct-mode statement: tokenize into TOK_BUF and execute!
    LXI D, TOK_BUF
    CALL B_TOKENIZE_LINE
    LXI H, TOK_BUF
    SHLD TXTPTR
    CALL B_RUN_LOOP
    JMP REPL_OK_RETURN
.EDIT_PROG_LINE:
    CALL STORE_ASCII_LINE
    JMP .PROMPT_LOOP
.CHK_EOF:
    ; In batch stdin simulation, empty line on EOF exits if stdin exhausted? No, just re-prompt
    ; unless char 0 == 1AH.
    JMP .PROMPT_LOOP

; Helper for autoload
CMD_RUN_START:
    CALL B_EXEC_RESET_STACKS
    CALL VARS_CLEAR
    LHLD PROG_START_PTR
    MOV E, M
    INX H
    MOV D, M
    MOV A, D
    ORA E
    RZ
    DCX H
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
    RET

; ----------------------------------------------------------------------------
; PROG_INIT: Initialize empty program (DW 0000H at PROG_START_PTR) & clear vars
; ----------------------------------------------------------------------------
PROG_INIT:
    LHLD PROG_START_PTR
    SHLD PROG_END
    MVI M, 0
    INX H
    MVI M, 0
    CALL VARS_RESET_TYPES
    JMP VARS_CLEAR

; ----------------------------------------------------------------------------
; STORE_ASCII_LINE: Parse leading line number from ASCII at (HL),
; tokenize rest into TOK_BUF, and insert/replace/delete line in program.
; ----------------------------------------------------------------------------
STORE_ASCII_LINE:
    ; Skip leading spaces
.SP:
    MOV A, M
    CPI ' '
    JNZ .NUM
    INX H
    JMP .SP
.NUM:
    CALL IS_DIGIT
    RNC                         ; Ignore lines without line numbers when loading
    ; Parse 16-bit unsigned line number into DE
    LXI D, 0
.NL:
    MOV A, M
    CALL IS_DIGIT
    JNC .GOT_NUM
    SUI '0'
    MOV C, A
    PUSH H
    MOV H, D
    MOV L, E
    DAD H
    DAD H
    DAD D
    DAD H                       ; DE * 10
    MOV E, C
    MVI D, 0
    DAD D
    XCHG
    POP H
    INX H
    JMP .NL
.GOT_NUM:
    ; Update current line '.' (LAST_LINE_NUM)
    XCHG
    SHLD LAST_LINE_NUM
    XCHG
    ; Skip single space after line number (MBASIC convention)
    MOV A, M
    CPI ' '
    JNZ .TOK
    INX H
.TOK:
    PUSH D                      ; Save line_num
    ; If rest of line is empty -> delete line!
    MOV A, M
    ORA A
    JNZ .DO_INS
    POP H                       ; HL = line_num
    CALL DELETE_LINE
    JMP VARS_CLEAR
.DO_INS:
    LXI D, TOK_BUF
    CALL B_TOKENIZE_LINE        ; C = tok_len (excluding NUL)
    POP H                       ; HL = line_num
    PUSH H
    PUSH B
    ; First delete any existing line with the same number
    CALL DELETE_LINE
    POP B                       ; C = tok_len
    POP H                       ; HL = line_num
    CALL INSERT_LINE
    JMP VARS_CLEAR

; ----------------------------------------------------------------------------
; FIND_LINE: Find line with number == HL (or insertion point if not found).
; Returns: CY=1 if exact match, CY=0 if not found; HL = pointer to line header
;          (first line with num >= target, or PROG_END).
; ----------------------------------------------------------------------------
FIND_LINE:
    XCHG                        ; DE = target line_num
    LHLD PROG_START_PTR
.LOOP:
    MOV C, M
    INX H
    MOV B, M                    ; BC = next_ptr
    DCX H
    MOV A, B
    ORA C
    JZ .NOT_FOUND               ; Reached end sentinel 0000H
    ; Compare line_num at HL+2..3 with DE
    PUSH H
    INX H
    INX H
    MOV A, M                    ; cur_lo
    INX H
    MOV H, M                    ; cur_hi
    MOV L, A                    ; HL = cur_num
    ; Unsigned compare HL (cur) vs DE (target)
    MOV A, H
    CMP D
    JC .NEXT                    ; cur < target
    JNZ .GT                     ; cur > target
    MOV A, L
    CMP E
    JC .NEXT                    ; cur < target
    JZ .EXACT                   ; cur == target!
.GT:
    POP H                       ; HL = insertion point
    ORA A                       ; CY=0
    RET
.EXACT:
    POP H                       ; HL = exact line header
    STC                         ; CY=1
    RET
.NEXT:
    POP H
    MOV H, B
    MOV L, C                    ; HL = next_ptr
    JMP .LOOP
.NOT_FOUND:
    ORA A                       ; CY=0, HL = PROG_END
    RET

; ----------------------------------------------------------------------------
; DELETE_LINE: Delete line with number HL if present, compacting memory & relinking.
; ----------------------------------------------------------------------------
DELETE_LINE:
    CALL FIND_LINE
    RNC                         ; Not present
    ; HL = start of line to delete; next_ptr = (HL)
    MOV E, M
    INX H
    MOV D, M
    DCX H                       ; DE = next_ptr (start of tail), HL = dest
    ; Bytes to move = (PROG_END + 2) - DE
    PUSH H                      ; Save dest
    LHLD PROG_END
    INX H
    INX H                       ; HL = PROG_END + 2
    MOV A, L
    SUB E
    MOV C, A
    MOV A, H
    SBB D
    MOV B, A                    ; BC = byte count to copy down
    ; Delta = DE - dest -> new PROG_END = PROG_END - (DE - dest)
    POP H                       ; HL = dest
.CP:
    MOV A, B
    ORA C
    JZ .DONE_CP
    LDAX D
    MOV M, A
    INX D
    INX H
    DCX B
    JMP .CP
.DONE_CP:
    ; HL now points 2 bytes past new PROG_END
    DCX H
    DCX H
    SHLD PROG_END
    JMP RELINK_LINES

; ----------------------------------------------------------------------------
; INSERT_LINE: Insert line_num HL with tokenized text in TOK_BUF (length C).
; ----------------------------------------------------------------------------
INSERT_LINE:
    SHLD .INS_NUM
    MOV A, C
    STA .INS_LEN
    ; Total new line size = 2 (next_ptr) + 2 (line_num) + tok_len + 1 (NUL) = tok_len + 5
    ADI 5
    MOV C, A
    MVI B, 0
    ; Check memory room: PROG_END + 2 + BC < STR_TOP - 256
    LHLD PROG_END
    DAD B
    LXI D, 260
    DAD D
    XCHG                        ; DE = needed end
    LHLD STR_TOP
    MOV A, L
    SUB E
    MOV A, H
    SBB D
    JC ERR_OM
    ; Find insertion point
    LHLD .INS_NUM
    CALL FIND_LINE              ; HL = insertion point (clobbers BC!)
    SHLD .INS_POS
    LDA .INS_LEN
    ADI 5
    MOV C, A
    MVI B, 0                    ; Restore BC = new line size
    ; Shift tail [INS_POS .. PROG_END+1] upward by BC bytes (copy backwards!)
    ; Count = (PROG_END + 2) - INS_POS
    XCHG                        ; DE = INS_POS
    LHLD PROG_END
    INX H
    INX H                       ; HL = old_end = PROG_END + 2
    MOV A, L
    SUB E
    MOV E, A
    MOV A, H
    SBB D
    MOV D, A                    ; DE = count of bytes to shift
    ; Source ptr = old_end - 1, Dest ptr = old_end + BC - 1
    PUSH H
    DAD B
    SHLD .NEW_END2              ; Save new PROG_END + 2
    DCX H                       ; HL = dest_last
    XCHG                        ; DE = dest_last, HL = count
    XTHL                        ; Stack = count, HL = old_end
    DCX H                       ; HL = src_last
    POP B                       ; BC = count
.SHIFT_UP:
    MOV A, B
    ORA C
    JZ .WRITE_LINE
    MOV A, M
    STAX D
    DCX H
    DCX D
    DCX B
    JMP .SHIFT_UP
.WRITE_LINE:
    LHLD .NEW_END2
    DCX H
    DCX H
    SHLD PROG_END
    ; Write [placeholder next_ptr(2), line_num(2), TOK_BUF(INS_LEN), 00H] at INS_POS
    LHLD .INS_POS
    MVI M, 0FFH
    INX H
    MVI M, 0FFH
    INX H
    XCHG
    LHLD .INS_NUM
    XCHG
    MOV M, E
    INX H
    MOV M, D
    INX H
    LXI D, TOK_BUF
    LDA .INS_LEN
    MOV B, A
.CP_TOK:
    MOV A, B
    ORA A
    JZ .TERM
    LDAX D
    MOV M, A
    INX D
    INX H
    DCR B
    JMP .CP_TOK
.TERM:
    MVI M, 0
    JMP RELINK_LINES

.INS_NUM:  DW 0
.INS_LEN:  DB 0
.INS_POS:  DW 0
.NEW_END2: DW 0

; ----------------------------------------------------------------------------
; RELINK_LINES: Recompute all next_ptr links from PROG_START_PTR to PROG_END
; ----------------------------------------------------------------------------
RELINK_LINES:
    LHLD PROG_START_PTR
.LOOP:
    ; Check if HL == PROG_END
    XCHG
    LHLD PROG_END
    MOV A, L
    CMP E
    JNZ .MORE
    MOV A, H
    CMP D
    JZ .END
.MORE:
    XCHG                        ; HL = current line header
    PUSH H                      ; Save header addr
    LXI D, 4                    ; Skip next_ptr(2) + line_num(2)
    DAD D
.FIND_NUL:
    MOV A, M
    INX H
    ORA A
    JNZ .FIND_NUL
    ; HL now points to start of next line!
    XCHG                        ; DE = next line addr
    POP H                       ; HL = current header addr
    MOV M, E
    INX H
    MOV M, D
    XCHG                        ; HL = next line addr
    JMP .LOOP
.END:
    MVI M, 0
    INX H
    MVI M, 0
    RET

TOP_STACK:      DW 0A000H

; ----------------------------------------------------------------------------
; SKIP_SP: Skip spaces at TXTPTR, returns A = current byte, HL = TXTPTR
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
; Bank-safe PEEK / POKE / machine-code CALL wrappers (resident in REG0)
; ----------------------------------------------------------------------------
RT_PEEK_BYTE:
    MOV A, H
    CPI 0C0H
    JNC .PK_HI
    MOV A, M
    RET
.PK_HI:
    PUSH H
    CALL GFX_ENTER_VRAM
    POP H
    MOV A, M
    PUSH PSW
    CALL GFX_LEAVE_VRAM
    POP PSW
    RET

RT_POKE_BYTE:
    PUSH PSW
    MOV A, D
    CPI 0C0H
    JNC .PO_HI
    POP PSW
    STAX D
    RET
.PO_HI:
    CALL GFX_ENTER_VRAM
    POP PSW
    STAX D
    JMP GFX_LEAVE_VRAM

RT_CALL_MC:
    PUSH PSW
    LDA RT_BANK_CUR
    ORA A
    JZ .MC_RAW
    MVI A, 33H
    OUT PMD_RAM256_PORT
    MVI A, BSR_ROM_ON
    OUT PPI_CTRL
    POP PSW
    CALL .MC_JMP
    PUSH PSW
    MVI A, BSR_ALLRAM_ON
    OUT PPI_CTRL
    MVI A, 34H
    OUT PMD_RAM256_PORT
    POP PSW
    RET
.MC_RAW:
    POP PSW
.MC_JMP:
    DB 0C3H                     ; JMP (RT_MC_ADDR)
RT_MC_ADDR:
    DW 0

; ----------------------------------------------------------------------------
; 256 kB RAM Expansion Bank Trampoline & 6 Entry Stubs (resident in REG0)
; On stock 64 kB: stubs execute JMP directly into built-in BANK1_BASE code.
; On 256 kB with GBASIC.OVL loaded into PG04: GBASIC_START patches each stub's
; first 3 bytes from JMP -> CALL BANK_TRAMP, activating the DW 0C00xH vectors!
; ----------------------------------------------------------------------------
BANK_RESTORE_BASE:
    PUSH PSW
    LDA RT_BANK_CUR
    ORA A
    JZ .BRB_OK
    XRA A
    STA RT_BANK_CUR
    MVI A, 33H
    OUT PMD_RAM256_PORT
    MVI A, BSR_ROM_ON
    OUT PPI_CTRL
.BRB_OK:
    POP PSW
    RET

BANK_TRAMP:
    XTHL                        ; HL = ptr to DW 0C00xH; [SP] = caller HL
    PUSH PSW
    MOV A, M
    STA .DO_TGT + 1
    INX H
    MOV A, M
    STA .DO_TGT + 2
    LDA RT_BANK_CUR
    ORA A
    JNZ .IN_BANK                ; Nested call: already in PG04, tail-jump!
    MVI A, 1
    STA RT_BANK_CUR
    MVI A, BSR_ALLRAM_ON
    OUT PPI_CTRL                ; PC4 = 0 (AllRAM ON)
    MVI A, 34H                  ; Map PG04 into REG3 (C000H..FFFFH)
    OUT PMD_RAM256_PORT
    POP PSW
    POP H
    CALL .DO_TGT                ; Push .BANK_RET and call PG04 vector
.BANK_RET:
    PUSH PSW                    ; Preserve return A and all flags!
    XRA A
    STA RT_BANK_CUR
    MVI A, 33H                  ; Restore PG03 into REG3
    OUT PMD_RAM256_PORT
    MVI A, BSR_ROM_ON
    OUT PPI_CTRL                ; PC4 = 1 (Monitor ROM ON)
    POP PSW
    RET
.IN_BANK:
    POP PSW
    POP H
.DO_TGT:
    JMP 0000H

BANK_STUB_COUNT EQU 6
BANK_STUBS_START:
B_TOKENIZE_LINE:
    JMP TOKENIZE_LINE
    DW 0C000H
B_EXEC_RESET_STACKS:
    JMP EXEC_RESET_STACKS
    DW 0C003H
B_RUN_LOOP:
    JMP RUN_LOOP
    DW 0C006H
B_JUMP_TO_LINE:
    JMP JUMP_TO_LINE
    DW 0C009H
B_LOAD_FROM_FCB:
    JMP LOAD_FROM_FCB
    DW 0C00CH
B_EVAL_INT:
    JMP EVAL_INT
    DW 0C00FH

; ============================================================================
; Bank-1 Interpreter Modules (built-in 64 kB copy).
; When 256 kB RAM + matching GBASIC.OVL are present, GBASIC_START loads the
; C000H-assembled overlay into PG04 and reclaims BANK1_BASE..PROG_MEM (~15 kB!)
; directly into BASIC program memory (PROG_START_PTR = BANK1_BASE).
; ============================================================================
BANK1_BASE:
        INCLUDE "using.asm"
        INCLUDE "tokenizer.asm"
        INCLUDE "expr.asm"
        INCLUDE "exec.asm"
        INCLUDE "files.asm"
        INCLUDE "editor.asm"

; ============================================================================
; Start of dynamic BASIC program storage on 64 kB machines (PROG_MEM).
; One-time startup code, 256 kB autoloader & banner live RIGHT HERE and are
; immediately reclaimed into free BASIC RAM once GBASIC_START finishes!
; ============================================================================
PROG_MEM:
GBASIC_START:
    ; Set SP from exact CP/M BDOS top of TPA (0006H)
    LHLD CPM_BDOS_ADDR
    SHLD TOP_STACK
    SPHL
    ; Parse raw CP/M command tail (0080H) for optional /F:0..3 and startup .BAS
    XRA A
    STA .HAS_FILE
    STA .HAS_256K
    MVI A, RT_FIO_MAX
    STA RT_FIO_LIMIT
    LDA CPM_DMA
    MOV B, A
    LXI H, CPM_DMA + 1
.ARG_LOOP:
    CALL RT_NEXT_CMD_ARG
    JNC .ARGS_DONE
    ; Check for /F:n (C == 4, starts with '/', 'F'/'f', ':', '0'..'3')
    PUSH H
    PUSH B
    MOV A, C
    CPI 4
    JNZ .NOT_FOPT
    PUSH D
    XCHG                        ; HL = token start
    MOV A, M
    CPI '/'
    JNZ .NOT_FOPT_D
    INX H
    MOV A, M
    ANI 0DFH                    ; Uppercase
    CPI 'F'
    JNZ .NOT_FOPT_D
    INX H
    MOV A, M
    CPI ':'
    JNZ .NOT_FOPT_D
    INX H
    MOV A, M
    SUI '0'
    CPI RT_FIO_MAX + 1
    JNC .NOT_FOPT_D
    STA RT_FIO_LIMIT
    POP D
    POP B
    POP H
    JMP .ARG_LOOP
.NOT_FOPT_D:
    POP D
.NOT_FOPT:
    LDA .HAS_FILE
    ORA A
    JNZ .SKIP_ARG
    XCHG                        ; HL = arg ptr
    MOV B, C                    ; B = arg len
    LXI D, FILE_FCB
    CALL RT_PARSE_FCB
    LDA FILE_FCB+9
    CPI ' '
    JNZ .EXT_OK
    MVI A, 'B'
    STA FILE_FCB+9
    MVI A, 'A'
    STA FILE_FCB+10
    MVI A, 'S'
    STA FILE_FCB+11
.EXT_OK:
    MVI A, 1
    STA .HAS_FILE
.SKIP_ARG:
    POP B
    POP H
    JMP .ARG_LOOP

.ARGS_DONE:
    ; Reserve 256 B CPU stack + (RT_FIO_LIMIT * 176 B) file slots below TOP_STACK
    LHLD TOP_STACK
    LXI D, -0100H
    DAD D
    LDA RT_FIO_LIMIT
    ORA A
    JZ .NO_FSLOTS
    MOV B, A
    LXI D, -RT_FIO_SLOT_SZ
.SUB_FS:
    DAD D
    DCR B
    JNZ .SUB_FS
.NO_FSLOTS:
    SHLD STR_TOP
    CALL RT_FIO_INIT
    LXI H, VARS_ENUM_STRS
    SHLD STR_ENUM_PTR
    CALL VARS_RESET_TYPES
    CALL RT_RESET_USR

    ; --- Optional PMD 85-3 256 kB RAM auto-detect & GBASIC.OVL autoloader ---
    MVI A, 33H                  ; Probe port 6DH (33H & 00H both map base PG00..03)
    OUT PMD_RAM256_PORT
    IN PMD_RAM256_PORT
    CPI 33H
    JNZ .OVL_DONE
    XRA A
    OUT PMD_RAM256_PORT
    IN PMD_RAM256_PORT
    ORA A
    JNZ .OVL_DONE

    ; 256 kB RAM detected! Try opening GBASIC.OVL on current drive, then A:
    MVI C, BDOS_OPEN
    LXI D, .OVL_FCB
    CALL CPM_BDOS
    CPI 0FFH
    JNZ .OVL_OPENED
    MVI A, 1                    ; Retry on drive A:
    STA .OVL_FCB
    MVI C, BDOS_OPEN
    LXI D, .OVL_FCB
    CALL CPM_BDOS
    CPI 0FFH
    JZ .OVL_DONE

.OVL_OPENED:
    MVI C, BDOS_SETDMA
    LXI D, CPM_DMA
    CALL CPM_BDOS
    LXI H, 0C000H               ; Destination inside PG04
    MVI A, 128                  ; Max 128 sectors (16,384 bytes)
    STA .OVL_SEC
.OVL_RD:
    PUSH H
    MVI C, BDOS_READSEQ
    LXI D, .OVL_FCB
    CALL CPM_BDOS
    POP H
    ORA A
    JNZ .OVL_EOF
    ; Copy 128 bytes from CPM_DMA -> PG04:(HL)
    MVI A, BSR_ALLRAM_ON
    OUT PPI_CTRL
    MVI A, 34H                  ; Map PG04 into REG3
    OUT PMD_RAM256_PORT
    LXI D, CPM_DMA
    MVI C, 128
.OVL_CP:
    LDAX D
    MOV M, A
    INX D
    INX H
    DCR C
    JNZ .OVL_CP
    MVI A, 33H                  ; Restore PG03 + ROM before next BDOS call
    OUT PMD_RAM256_PORT
    MVI A, BSR_ROM_ON
    OUT PPI_CTRL
    LDA .OVL_SEC
    DCR A
    STA .OVL_SEC
    JNZ .OVL_RD
.OVL_EOF:
    MVI C, BDOS_CLOSE
    LXI D, .OVL_FCB
    CALL CPM_BDOS

    ; Verify 8-byte build signature at PG04:0C012H ("GB25" + BANK1_BASE + PROG_MEM)
    MVI A, BSR_ALLRAM_ON
    OUT PPI_CTRL
    MVI A, 34H
    OUT PMD_RAM256_PORT
    LXI H, 0C012H
    LXI D, .OVL_SIG
    MVI B, 8
.OVL_CHK:
    LDAX D
    CMP M
    JNZ .OVL_BAD
    INX H
    INX D
    DCR B
    JNZ .OVL_CHK
    MVI A, 33H
    OUT PMD_RAM256_PORT
    MVI A, BSR_ROM_ON
    OUT PPI_CTRL

    ; Valid GBASIC.OVL loaded! Patch the 6 B_* stubs: JMP -> CALL BANK_TRAMP
    LXI H, BANK_STUBS_START
    MVI B, BANK_STUB_COUNT
.OVL_PATCH:
    MVI M, 0CDH                 ; CALL opcode
    INX H
    MVI M, LOW(BANK_TRAMP)
    INX H
    MVI M, HIGH(BANK_TRAMP)
    INX H
    INX H                       ; Skip DW 0C00xH
    INX H
    DCR B
    JNZ .OVL_PATCH

    ; Reclaim BANK1_BASE..PROG_MEM (~15 kB) into BASIC program memory!
    LXI H, BANK1_BASE
    SHLD PROG_START_PTR
    SHLD PROG_END
    MVI A, 1
    STA .HAS_256K
    JMP .OVL_DONE

.OVL_BAD:
    MVI A, 33H
    OUT PMD_RAM256_PORT
    MVI A, BSR_ROM_ON
    OUT PPI_CTRL

.OVL_DONE:
    CALL B_EXEC_RESET_STACKS

    LDA .HAS_FILE
    ORA A
    JNZ REPL_AUTO_RUN

    ; Interactive startup: print banner & free bytes (STR_TOP - (PROG_START_PTR + 2))
    LXI H, MSG_BANNER
    CALL RT_PUTS_Z
    LDA .HAS_256K
    ORA A
    JZ .NO_TAG
    LXI H, MSG_256K
    CALL RT_PUTS_Z
.NO_TAG:
    CALL RT_CRLF
    LHLD STR_TOP
    XCHG                        ; DE = STR_TOP
    LHLD PROG_START_PTR
    INX H
    INX H                       ; HL = initial HEAP_END after PROG_INIT
    CALL RT_ISUB                ; HL = DE - HL
    LXI D, STR_NUMBUF
    MVI A, 0
    CALL RT_ITOA
    XCHG
    CALL RT_PUTS_Z
    LXI H, MSG_BYTES
    CALL RT_PUTS_Z
    JMP REPL_START_INTERACTIVE

.HAS_FILE:  DB 0
.HAS_256K:  DB 0
.OVL_SEC:   DB 0
.OVL_SIG:
    DB "GB25"
    DW BANK1_BASE
    DW PROG_MEM
.OVL_FCB:
    DB 0, "GBASIC  OVL"
    DS 24
MSG_BANNER:
    DB "GRAFBAS 1.1 (PMD 85-3 / MIKROS 2.2)", 0
MSG_256K:
    DB " [256kB]", 0
MSG_BYTES:
    DB " Bytes free", CH_CR, CH_LF, 0
        END
