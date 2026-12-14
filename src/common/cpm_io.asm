; ============================================================================
; CP/M 2.2 / MIKROS 2.2 Console & FCB Utility Routines
; ============================================================================

; Console & Printer state
; Console mode: 0 = CP/M BDOS (default), 1 = Direct PMD-85-3 VRAM 48x32 text
RT_CON_MODE:    DB 0
RT_OUT_DEV:     DB 0            ; 0 = Console, 1 = LPT (BDOS 5), 2 = Disk File (#n)
RT_CON_COL:     DB 0            ; Current console column (0..255)
RT_CON_ROW:     DB 0            ; Current console row (0..31)
RT_CON_WIDTH:   DB 48           ; Console line width (15..255; default 48 for PMD 85-3; 255=inf)
RT_LPT_COL:     DB 0            ; Current printer column (0..255)
RT_LPT_WIDTH:   DB 132          ; Printer line width (15..255; default 132; 255=inf)
RT_NULL_CNT:    DB 0            ; NULL padding count after CRLF (MBASIC NULL n)
RT_CUR_ADDR:    DW 0            ; Hidden MIKROS underline cursor VRAM address
RT_CUR_VAL:     DB 0            ; Hidden MIKROS cursor byte (0 = not hidden)
RT_BANK_CUR:    DB 0            ; 0 = base PG03+ROM, 1 = 256 kB overlay PG04+AllRAM in REG3

; Shared MBASIC-80 runtime flags & vectors
RT_OPT_BASE:    DB 0            ; OPTION BASE 0 or 1
RT_TRACE_ON:    DB 0            ; TRON / TROFF flag
RT_USR_TBL:     DS 20           ; DEF USR0..USR9 addresses (10 x 2 bytes)
RT_CALL_ARGS    EQU RT_INBUF + 72 ; 24B CALL parameter pointer block (overlays RT_INBUF)

; ----------------------------------------------------------------------------
; RT_RESTORE_CUR: If RT_GCLS hid MIKROS's underline cursor, XOR it back into
; VRAM right before the next BDOS console call / exit so MIKROS's cursor-erase
; cleanly cancels it without leaving a ghost underline. Preserves all regs.
; ----------------------------------------------------------------------------
RT_RESTORE_CUR:
    PUSH PSW
    LDA RT_CUR_VAL
    ORA A
    JZ .RC_DONE
    PUSH H
    LDA RT_BANK_CUR
    ORA A
    JZ .RC_GO
    MVI A, 33H
    OUT PMD_RAM256_PORT
.RC_GO:
    LDA RT_CUR_VAL
    LHLD RT_CUR_ADDR
    XRA M
    MOV M, A
    XRA A
    STA RT_CUR_VAL
    LDA RT_BANK_CUR
    ORA A
    JZ .RC_POP
    MVI A, 34H
    OUT PMD_RAM256_PORT
.RC_POP:
    POP H
.RC_DONE:
    POP PSW
    RET

; ----------------------------------------------------------------------------
; RT_PUTCH: Output character in A to active device (Console or LPT via BDOS 5)
; Enforces WIDTH auto-wrap (unless width == 255 = infinite).
; Preserves BC, DE, HL.
; ----------------------------------------------------------------------------
RT_PUTCH:
    PUSH H
    PUSH D
    PUSH B
    PUSH PSW
    LDA RT_OUT_DEV
    ORA A
    JZ .CON_PATH
    CPI 2
    JZ .FILE_PATH
    JMP .LPT_PATH
.CON_PATH:
    ; --- Console path ---
    POP PSW
    PUSH PSW
    CPI CH_CR
    JNZ .CON_NOT_CR
    XRA A
    STA RT_CON_COL
    JMP .CON_RAW
.CON_NOT_CR:
    CPI CH_LF
    JNZ .CON_NOT_LF
    LDA RT_CON_ROW
    INR A
    CPI 32
    JC .CON_ROW_OK
    MVI A, 31
.CON_ROW_OK:
    STA RT_CON_ROW
    JMP .CON_RAW
.CON_NOT_LF:
    CPI 20H
    JC .CON_RAW
    ; Printable char: check auto-wrap against RT_CON_WIDTH
    LDA RT_CON_WIDTH
    CPI 255
    JZ .CON_INC
    MOV B, A
    LDA RT_CON_COL
    CMP B
    JC .CON_INC
    ; Column >= width: auto-emit CR + LF before printing char!
    MVI A, CH_CR
    CALL .CON_EMIT_A
    MVI A, CH_LF
    CALL .CON_EMIT_A
    XRA A
    STA RT_CON_COL
.CON_INC:
    LDA RT_CON_COL
    INR A
    STA RT_CON_COL
.CON_RAW:
    POP PSW
    PUSH PSW
    CALL .CON_EMIT_A
    POP PSW
    POP B
    POP D
    POP H
    RET

.CON_EMIT_A:
    MOV E, A
    LDA RT_CON_MODE
    ORA A
    JNZ .CON_VRAM
    CALL RT_RESTORE_CUR
    MVI C, BDOS_CONOUT
    JMP RT_BDOS
.CON_VRAM:
    MOV A, E
    JMP RT_VRAM_PUTCH

.LPT_PATH:
    ; --- Line printer path (CP/M BDOS 5) ---
    POP PSW
    PUSH PSW
    CPI CH_CR
    JNZ .LPT_NOT_CR
    XRA A
    STA RT_LPT_COL
    JMP .LPT_RAW
.LPT_NOT_CR:
    CPI 20H
    JC .LPT_RAW
    LDA RT_LPT_WIDTH
    CPI 255
    JZ .LPT_INC
    MOV B, A
    LDA RT_LPT_COL
    CMP B
    JC .LPT_INC
    MVI E, CH_CR
    MVI C, BDOS_LISTOUT
    CALL RT_BDOS
    MVI E, CH_LF
    MVI C, BDOS_LISTOUT
    CALL RT_BDOS
    XRA A
    STA RT_LPT_COL
.LPT_INC:
    LDA RT_LPT_COL
    INR A
    STA RT_LPT_COL
.LPT_RAW:
    POP PSW
    PUSH PSW
    MOV E, A
    MVI C, BDOS_LISTOUT
    CALL RT_BDOS
    POP PSW
    POP B
    POP D
    POP H
    RET

.FILE_PATH:
    ; --- Disk file output path (RT_OUT_DEV == 2) ---
    POP PSW
    PUSH PSW
    CALL RT_FIO_OUT_VEC
    POP PSW
    POP B
    POP D
    POP H
    RET

; Indirect hooks patched by RT_FIO_INIT (zero dependency on fileio.asm!)
RT_FIO_OUT_VEC: DB 0C3H
RT_FIO_OUT_PTR: DW RT_FIO_STUB_RET
RT_FIO_COL_VEC: DB 0C3H
RT_FIO_COL_PTR: DW RT_FIO_STUB_ZERO
RT_FIO_STUB_ZERO:
    XRA A
RT_FIO_STUB_RET:
    RET

; ----------------------------------------------------------------------------
; RT_SET_WIDTH: Set terminal (A=0) or LPRINT (A=1) width to HL (15..255).
; Returns CY=0 on success, CY=1 if out of range (?FC Error).
; ----------------------------------------------------------------------------
RT_SET_WIDTH:
    MOV B, A                    ; B = 0 (CON) or 1 (LPT)
    MOV A, H
    ORA A
    JNZ .W_ERR
    MOV A, L
    CPI 15
    JC .W_ERR
    MOV A, B
    ORA A
    JNZ .W_LPT
    MOV A, L
    STA RT_CON_WIDTH
    ORA A                       ; CY=0
    RET
.W_LPT:
    MOV A, L
    STA RT_LPT_WIDTH
    ORA A
    RET
.W_ERR:
    STC
    RET

; ----------------------------------------------------------------------------
; RT_CON_ZONE: Advance active output device to next 14-column print zone.
; Wraps to new line if next zone leaves < 14 columns before WIDTH (unless 255).
; ----------------------------------------------------------------------------
RT_CON_ZONE:
    LDA RT_OUT_DEV
    ORA A
    JZ .ZCON
    CPI 2
    JZ .ZFILE
    LDA RT_LPT_COL
    MOV B, A
    LDA RT_LPT_WIDTH
    JMP .ZDO
.ZCON:
    LDA RT_CON_COL
    MOV B, A
    LDA RT_CON_WIDTH
    JMP .ZDO
.ZFILE:
    CALL RT_FIO_COL_VEC
    MOV B, A
    MVI A, 255                  ; Infinite line width for sequential disk files
.ZDO:
    MOV C, A                    ; C = width, B = col
    ; Compute next multiple of 14 > B
    MVI A, 0
.ZNEXT:
    ADI 14
    JC .ZCRLF                   ; Overflowed 255
    CMP B
    JC .ZNEXT
    JZ .ZNEXT
    ; A = next zone col (14, 28, ...). If width != 255 and A + 14 > width -> CRLF
    MOV D, A                    ; D = target col
    MOV A, C
    CPI 255
    JZ .ZPAD
    MOV A, D
    ADI 14
    JC .ZCRLF
    CMP C
    JZ .ZPAD
    JNC .ZCRLF
.ZPAD:
    MOV A, D
    SUB B
    MOV B, A
    RZ
.ZLOOP:
    MVI A, ' '
    CALL RT_PUTCH
    DCR B
    JNZ .ZLOOP
    RET
.ZCRLF:
    JMP RT_CRLF

; ----------------------------------------------------------------------------
; RT_GET_COL: Return active output device column (0..255) in A
; ----------------------------------------------------------------------------
RT_GET_COL:
    LDA RT_OUT_DEV
    ORA A
    JZ .GC
    CPI 2
    JZ RT_FIO_COL_VEC
    LDA RT_LPT_COL
    RET
.GC:
    LDA RT_CON_COL
    RET

; ----------------------------------------------------------------------------
; RT_INKEY_WAIT: Blocking raw key read (no echo) via BDOS 6 (E=0FFH).
; Returns A = character code.
; ----------------------------------------------------------------------------
RT_INKEY_WAIT:
    CALL RT_INKEY
    ORA A
    JZ RT_INKEY_WAIT
    RET

; ----------------------------------------------------------------------------
; RT_RESET_USR: Clear all 10 DEF USR vectors to 0000H
; ----------------------------------------------------------------------------
RT_RESET_USR:
    LXI H, RT_USR_TBL
    MVI B, 20
    XRA A
.RU:
    MOV M, A
    INX H
    DCR B
    JNZ .RU
    RET

; ----------------------------------------------------------------------------
; RT_CRLF: Print CR + LF + RT_NULL_CNT NUL padding bytes (MBASIC NULL n)
; Preserves BC, DE, HL
; ----------------------------------------------------------------------------
RT_CRLF:
    MVI A, CH_CR
    CALL RT_PUTCH
    MVI A, CH_LF
    CALL RT_PUTCH
    LDA RT_OUT_DEV
    CPI 2
    RZ                          ; Never emit NULL padding bytes into disk files
    LDA RT_NULL_CNT
    ORA A
    RZ
    PUSH B
    MOV B, A
.NL:
    XRA A
    CALL RT_PUTCH
    DCR B
    JNZ .NL
    POP B
    RET

; ----------------------------------------------------------------------------
; RT_PUTS_Z: Print NUL-terminated string pointed to by HL
; ----------------------------------------------------------------------------
RT_PUTS_Z:
    MOV A, M
    ORA A
    RZ
    CALL RT_PUTCH
    INX H
    JMP RT_PUTS_Z

; ----------------------------------------------------------------------------
; RT_PUTS_LEN: Print B bytes starting at HL
; ----------------------------------------------------------------------------
RT_PUTS_LEN:
    MOV A, B
    ORA A
    RZ
.LOOP:
    MOV A, M
    CALL RT_PUTCH
    INX H
    DCR B
    JNZ .LOOP
    RET

; ----------------------------------------------------------------------------
; RT_READLINE: Read line into buffer at HL (max 126 chars), NUL-terminate it.
; Returns: HL = pointer to text, A = length
; Uses BDOS function 10 (READBUF) with temporary buffer RT_INBUF.
; ----------------------------------------------------------------------------
RT_READLINE:
    PUSH H
    CALL RT_RESTORE_CUR
    MVI A, 125                  ; 2B header + 125 chars + NUL = 128B (fits CPM_DMA!)
    STA RT_INBUF
    LXI D, RT_INBUF
    MVI C, BDOS_READBUF
    CALL RT_BDOS
    CALL RT_CRLF
    POP D                       ; DE = caller dest buffer
    LDA RT_INBUF+1              ; A = length read
    MOV B, A
    PUSH PSW
    LXI H, RT_INBUF+2
    ORA A
    JZ .DONE
.COPY:
    MOV A, M
    STAX D
    INX H
    INX D
    DCR B
    JNZ .COPY
.DONE:
    XRA A
    STAX D                      ; NUL terminate
    POP PSW
    RET

; ----------------------------------------------------------------------------
; RT_INKEY: Non-blocking console key read (BDOS 6, E=0FFH).
; Returns: A = character code, or 0 if no key available.
; ----------------------------------------------------------------------------
RT_INKEY:
    PUSH B
    PUSH D
    PUSH H
    MVI E, 0FFH
    MVI C, BDOS_DIRIO
    CALL RT_BDOS
    POP H
    POP D
    POP B
    RET

; ----------------------------------------------------------------------------
; RT_CONSTAT: Check if Ctrl-C (03H) or key is waiting. Returns A=0 if none.
; ----------------------------------------------------------------------------
RT_CONSTAT:
    PUSH B
    PUSH D
    PUSH H
    MVI C, BDOS_CONSTAT
    CALL RT_BDOS
    POP H
    POP D
    POP B
    RET

; ----------------------------------------------------------------------------
; RT_PARSE_FCB: Parse ASCII filename at HL (len in B) into 36-byte FCB at DE.
; Supports optional "A:" drive prefix, "NAME.EXT", wildcards '*' -> '?'.
; Default extension if none given is spaces (caller may patch if desired).
; ----------------------------------------------------------------------------
RT_PARSE_FCB:
    PUSH D                      ; Save FCB start
    ; Zero 36 bytes of FCB
    PUSH H
    PUSH B
    MOV H, D
    MOV L, E
    MVI C, 36
    XRA A
.ZLOOP:
    MOV M, A
    INX H
    DCR C
    JNZ .ZLOOP
    ; Fill name+ext (bytes 1..11) with spaces
    MOV H, D
    MOV L, E
    INX H
    MVI C, 11
    MVI A, ' '
.SLOOP:
    MOV M, A
    INX H
    DCR C
    JNZ .SLOOP
    POP B
    POP H
    ; Skip leading spaces
.SKIP_SP:
    MOV A, B
    ORA A
    JZ .DONE
    MOV A, M
    CPI ' '
    JNZ .CHK_DRV
    INX H
    DCR B
    JMP .SKIP_SP
.CHK_DRV:
    ; Check for drive letter "X:"
    MOV A, B
    CPI 2
    JC .PARSE_NAME
    INX H
    MOV A, M
    DCX H
    CPI ':'
    JNZ .PARSE_NAME
    MOV A, M
    CALL RT_TOUPPER
    SUI 'A' - 1
    STAX D                      ; FCB[0] = drive
    INX H
    INX H
    DCR B
    DCR B
.PARSE_NAME:
    INX D                       ; DE -> FCB+1 (name)
    MVI C, 8
.NLOOP:
    MOV A, B
    ORA A
    JZ .DONE
    MOV A, M
    CPI '.'
    JZ .START_EXT
    CPI ' '
    JZ .DONE
    CPI '*'
    JZ .WILD_NAME
    CALL RT_TOUPPER
    MOV A, C
    ORA A
    JZ .NSKIP
    MOV A, M
    CALL RT_TOUPPER
    STAX D
    INX D
    DCR C
.NSKIP:
    INX H
    DCR B
    JMP .NLOOP
.WILD_NAME:
    INX H
    DCR B
.WN_FILL:
    MOV A, C
    ORA A
    JZ .NLOOP
    MVI A, '?'
    STAX D
    INX D
    DCR C
    JMP .WN_FILL
.START_EXT:
    INX H
    DCR B
    POP D                       ; DE = FCB start
    PUSH D
    PUSH H                      ; Save src ptr
    LXI H, 9
    DAD D
    XCHG                        ; DE = FCB+9 (ext)
    POP H                       ; Restore src ptr
    MVI C, 3
.ELOOP:
    MOV A, B
    ORA A
    JZ .DONE
    MOV A, M
    CPI ' '
    JZ .DONE
    CPI '*'
    JZ .WILD_EXT
    MOV A, C
    ORA A
    JZ .ESKIP
    MOV A, M
    CALL RT_TOUPPER
    STAX D
    INX D
    DCR C
.ESKIP:
    INX H
    DCR B
    JMP .ELOOP
.WILD_EXT:
    INX H
    DCR B
.WE_FILL:
    MOV A, C
    ORA A
    JZ .DONE
    MVI A, '?'
    STAX D
    INX D
    DCR C
    JMP .WE_FILL
.DONE:
    POP D                       ; Restore FCB start
    RET

; ----------------------------------------------------------------------------
; RT_TOUPPER: Convert ASCII char in A to uppercase if 'a'..'z'
; ----------------------------------------------------------------------------
RT_TOUPPER:
    CPI 'a'
    RC
    CPI 'z' + 1
    RNC
    SUI 20H
    RET

; ----------------------------------------------------------------------------
; IS_IDENT_CHAR: Sets CY=1 if A is A-Z, a-z, 0-9, or '_'; else CY=0.
; Preserves A, BC, DE, HL.
; ----------------------------------------------------------------------------
IS_IDENT_CHAR:
    PUSH PSW
    CALL RT_TOUPPER
    CPI '0'
    JC .NO
    CPI '9' + 1
    JC .YES
    CPI 'A'
    JC .NO
    CPI 'Z' + 1
    JC .YES
    CPI '_'
    JZ .YES
.NO:
    POP PSW
    ORA A                       ; CY = 0
    RET
.YES:
    POP PSW
    STC                         ; CY = 1
    RET

; ----------------------------------------------------------------------------
; IS_ALPHA: Sets CY=1 if A is A-Z or a-z. Preserves A, BC, DE, HL.
; ----------------------------------------------------------------------------
IS_ALPHA:
    PUSH PSW
    CALL RT_TOUPPER
    CPI 'A'
    JC .NO
    CPI 'Z' + 1
    JC .YES
.NO:
    POP PSW
    ORA A
    RET
.YES:
    POP PSW
    STC
    RET

; ----------------------------------------------------------------------------
; IS_DIGIT: Sets CY=1 if A is '0'..'9'. Preserves A, BC, DE, HL.
; ----------------------------------------------------------------------------
IS_DIGIT:
    CPI '0'
    JC .NO
    CPI '9' + 1
    RC
.NO:
    ORA A
    RET

; ----------------------------------------------------------------------------
; RT_BDOS: Bank-safe CP/M 2.2 BDOS call (C=func, DE=param -> A/HL).
; When RT_BANK_CUR == 0 (64 kB / GRT / GBASC): zero-overhead JMP CPM_BDOS.
; When RT_BANK_CUR != 0 (256 kB PG04 overlay active): restores PG03 + Monitor
; ROM around CPM_BDOS so MIKROS 2.2 runs in its native 64 kB memory map.
; ----------------------------------------------------------------------------
RT_BDOS:
    LDA RT_BANK_CUR
    ORA A
    JZ CPM_BDOS
    MVI A, 33H
    OUT PMD_RAM256_PORT
    MVI A, BSR_ROM_ON
    OUT PPI_CTRL
    CALL CPM_BDOS
    PUSH PSW
    MVI A, BSR_ALLRAM_ON
    OUT PPI_CTRL
    MVI A, 34H
    OUT PMD_RAM256_PORT
    POP PSW
    RET

; ----------------------------------------------------------------------------
; RT_WBOOT: Restore base 64 kB memory map + Monitor ROM and warm-boot MIKROS.
; ----------------------------------------------------------------------------
RT_WBOOT:
    LDA RT_BANK_CUR
    ORA A
    JZ CPM_WBOOT
    XRA A
    STA RT_BANK_CUR
    MVI A, 33H
    OUT PMD_RAM256_PORT
    MVI A, BSR_ROM_ON
    OUT PPI_CTRL
    JMP CPM_WBOOT

; ----------------------------------------------------------------------------
; RT_BDOS_WRAP: Call BDOS (C=func, DE=param) saving/restoring BC, DE, HL
; ----------------------------------------------------------------------------
RT_BDOS_CALL:
    PUSH B
    PUSH D
    PUSH H
    CALL RT_BDOS
    POP H
    POP D
    POP B
    RET

; Note: RT_INBUF (128..130 B) is defined by each top-level target (gbasic/gbasc/grt).
; RT_REN_FCB (52 B) safely aliases RT_INBUF (NAME never overlaps with INPUT/USING).
RT_REN_FCB      EQU RT_INBUF

; ----------------------------------------------------------------------------
; RT_CPM_RESET: CP/M BDOS 13 (Reset Disk System)
; ----------------------------------------------------------------------------
RT_CPM_RESET:
    MVI C, BDOS_RESETDSK
    JMP RT_BDOS_CALL

; ----------------------------------------------------------------------------
; RT_CPM_RENAME: Rename CP/M file from old desc (DE) to new desc (HL).
; Uses BDOS 23 with 32-byte rename FCB [old(16), new(16)]. Returns CY=1 on fail.
; ----------------------------------------------------------------------------
RT_CPM_RENAME:
    PUSH H                      ; Save new desc
    ; Parse old desc (DE) into RT_REN_FCB (0..15)
    XCHG
    MOV B, M
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    XCHG
    LXI D, RT_REN_FCB
    CALL RT_PARSE_FCB
    ; Parse new desc (top of stack) into RT_REN_FCB+16 (16..31)
    POP H
    MOV B, M
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    XCHG
    LXI D, RT_REN_FCB + 16
    CALL RT_PARSE_FCB
    ; Check new file does not already exist (MBASIC p. 2-52)
    LXI D, RT_REN_FCB + 16
    MVI C, BDOS_OPEN
    CALL RT_BDOS
    CPI 0FFH
    JNZ .REN_FAIL
    ; Execute BDOS 23 (Rename)
    LXI D, RT_REN_FCB
    MVI C, BDOS_RENAME
    CALL RT_BDOS
    CPI 0FFH
    JZ .REN_FAIL
    ORA A                       ; CY=0
    RET
.REN_FAIL:
    STC
    RET

; ----------------------------------------------------------------------------
; RT_NEXT_CMD_ARG: Extract next whitespace-delimited token from CP/M command
; tail (0080H). Avoids CP/M 2.2 CCP's 005CH '_' delimiter bug!
; Input : HL = current scan ptr, B = remaining bytes in command tail
; Output: CY=1 -> DE = token start, C = token len, HL/B advanced past token
;         CY=0 -> no more arguments
; ----------------------------------------------------------------------------
RT_NEXT_CMD_ARG:
.SKIP:
    MOV A, B
    ORA A
    JZ .NONE
    MOV A, M
    CPI 21H                     ; Skip space, tab, control chars (<= 20H)
    JNC .START
    INX H
    DCR B
    JMP .SKIP
.START:
    MOV D, H
    MOV E, L                    ; DE = token start
    MVI C, 0
.SCAN:
    MOV A, B
    ORA A
    JZ .GOT
    MOV A, M
    CPI 21H
    JC .GOT
    INX H
    DCR B
    INR C
    JMP .SCAN
.GOT:
    STC
    RET
.NONE:
    ORA A                       ; CY=0
    RET
