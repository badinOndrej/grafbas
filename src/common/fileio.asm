; ============================================================================
; GRAFBAS Shared CP/M 2.2 (MIKROS 2.2) Disk Data File I/O Runtime
; Supports Microsoft BASIC-80 (MBASIC 5.0) Sequential ("I", "O") & Random ("R")
; files: OPEN, CLOSE, PRINT#, WRITE#, INPUT#, LINE INPUT#, INPUT$(n,#f),
;        FIELD, GET, PUT, EOF, LOC, LOF, KILL.
;
; Zero static buffer bloat in .COM images: RT_FIO_SLOTS (4 x 176 = 704 bytes)
; is dynamically reserved below stack at startup via RT_FIO_INIT.
; ============================================================================

RT_FIO_MAX      EQU 3           ; Simultaneous open files (#1..#3, MBASIC-80 /F:3 default)
RT_FIO_SLOT_SZ  EQU 176         ; Bytes per file slot
RT_FIO_TOTAL_SZ EQU 528         ; 3 * 176 = 0210H bytes

; Per-slot offsets (base = slot pointer)
FIO_OFF_FCB     EQU 0           ; 36 bytes: CP/M 2.2 FCB (bytes 0..35, r0..r2 at 33..35)
FIO_OFF_BUF     EQU 36          ; 128 bytes: CP/M sector / random record buffer
FIO_OFF_MODE    EQU 164         ; 0=closed, 1='I', 2='O', 3='R'
FIO_OFF_POS     EQU 165         ; Byte offset inside FIO_BUF (0..128)
FIO_OFF_EOF     EQU 166         ; 1 if EOF reached on 'I'
FIO_OFF_COL     EQU 167         ; Current print column (0..255) for PRINT#
FIO_OFF_LOC     EQU 168         ; 2B: sectors read/written ('I'/'O') or last 1-based rec ('R')
FIO_OFF_LOF     EQU 170         ; 2B: file length in 128-byte sectors
FIO_OFF_RECLEN  EQU 172         ; 1B: record length (1..128, default 128)

FIO_CLOSED      EQU 0
FIO_MODE_I      EQU 1
FIO_MODE_O      EQU 2
FIO_MODE_R      EQU 3

; Standard MBASIC-80 Appendix J file error codes
FERR_FC         EQU 5           ; Illegal function call
FERR_OS         EQU 14          ; Out of string space
FERR_FO         EQU 50          ; FIELD overflow
FERR_BN         EQU 52          ; Bad file number
FERR_FN         EQU 53          ; File not found
FERR_FM         EQU 54          ; Bad file mode
FERR_AO         EQU 55          ; File already open
FERR_DF         EQU 61          ; Disk full
FERR_IE         EQU 62          ; Input past end
FERR_BR         EQU 63          ; Bad record number
FERR_NM         EQU 64          ; Bad file name

; Runtime state
RT_FIO_SLOTS:    DW 0           ; Base address of dynamic slot table
RT_FIO_LIMIT:    DB RT_FIO_MAX  ; Active file slot count (0..3, MBASIC /F:n)
RT_FIO_CUR_SLOT: DW 0           ; Active slot for PRINT#/WRITE#/INPUT#/FIELD
RT_FIO_FLDOFF:   DB 0           ; Running byte offset for FIELD statement
RT_FIO_ERR:      DB 0           ; Deferred I/O error code during RT_PUTCH (61=DF)
RT_FIO_TMP_MODE: DB 0
RT_FIO_TMP_RLEN: DB 0

; ----------------------------------------------------------------------------
; RT_FIO_INIT: Initialize file slot table at HL (704 bytes), mark all closed.
; Only zeroes the 4 FIO_OFF_MODE bytes (~25 inst; RT_FIO_OPEN zeroes full slot).
; Preserves HL.
; ----------------------------------------------------------------------------
RT_FIO_INIT:
    SHLD RT_FIO_SLOTS
    PUSH H
    LXI H, RT_FIO_OUT_CH
    SHLD RT_FIO_OUT_PTR
    LXI H, RT_FIO_GET_COL
    SHLD RT_FIO_COL_PTR
    POP H
    PUSH H
    LXI D, FIO_OFF_MODE
    DAD D
    LXI D, RT_FIO_SLOT_SZ
    LDA RT_FIO_LIMIT
    ORA A
    JZ .Z_DONE
    MOV B, A
.Z:
    MVI M, FIO_CLOSED
    DAD D
    DCR B
    JNZ .Z
.Z_DONE:
    XRA A
    STA RT_FIO_ERR
    POP H
    RET

; ----------------------------------------------------------------------------
; RT_FIO_GET_SLOT: Validate filenum in HL (1..RT_FIO_LIMIT) -> HL = slot ptr.
; Returns CY=0 on success, CY=1 with A=FERR_BN (52) on invalid file number.
; ----------------------------------------------------------------------------
RT_FIO_GET_SLOT:
    MOV A, H
    ORA A
    JNZ .BAD
    MOV A, L
    ORA A
    JZ .BAD
    LDA RT_FIO_LIMIT
    CMP L
    JC .BAD                     ; L > RT_FIO_LIMIT -> Bad file number
    MOV A, L
    DCR A                       ; 0..2
    LHLD RT_FIO_SLOTS
    ORA A
    JZ .OK
    LXI D, RT_FIO_SLOT_SZ
.ADD:
    DAD D
    DCR A
    JNZ .ADD
.OK:
    ORA A                       ; CY=0
    RET
.BAD:
    MVI A, FERR_BN
    STC
    RET

; Helper: Return pointer to slot+A in HL (input: HL = slot base, A = offset).
; Preserves BC, DE.
RT_FIO_FLD_PTR:
    PUSH D
    MOV E, A
    MVI D, 0
    DAD D
    POP D
    RET

; Helper: Load byte at slot+A into A (preserves HL, DE).
RT_FIO_GET_B:
    PUSH H
    CALL RT_FIO_FLD_PTR
    MOV A, M
    POP H
    RET

; Helper: Validate filenum HL is open with mode A (0 = any open mode), set RT_FIO_CUR_SLOT.
; Output: CY=0 -> HL = slot, A = actual mode; CY=1 -> A = FERR_BN or FERR_FM.
RT_FIO_REQ_MODE:
    PUSH PSW                    ; Save required mode
    CALL RT_FIO_GET_SLOT
    JNC .RM_SLOT
    POP B                       ; Discard req mode
    RET
.RM_SLOT:
    MVI A, FIO_OFF_MODE
    CALL RT_FIO_GET_B           ; A = actual mode
    ORA A
    JZ .RM_BN
    POP B                       ; B = required mode
    MOV C, A                    ; C = actual mode
    MOV A, B
    ORA A
    JZ .RM_OK                   ; 0 = accept any open mode
    CMP C
    JNZ .RM_FM
.RM_OK:
    SHLD RT_FIO_CUR_SLOT
    MOV A, C                    ; Return actual mode in A
    ORA A                       ; CY=0
    RET
.RM_BN:
    POP B
    MVI A, FERR_BN
    STC
    RET
.RM_FM:
    MVI A, FERR_FM
    STC
    RET

; Helper: Set DMA to slot+FIO_OFF_BUF, then call BDOS function C on FCB at HL.
; Preserves HL, returns A = BDOS result.
RT_FIO_BDOS_BUF:
    PUSH B                      ; Save bdos_fn in C
    PUSH H
    MVI A, FIO_OFF_BUF
    CALL RT_FIO_FLD_PTR
    XCHG
    MVI C, BDOS_SETDMA
    CALL CPM_BDOS
    POP H
    POP B                       ; Restore C = bdos_fn
    PUSH H
    XCHG                        ; DE = FCB
    CALL CPM_BDOS
    POP H
    RET

; Helper: Load 16-bit word at slot+A into DE (preserves HL = slot base).
RT_FIO_GET_W:
    PUSH H
    CALL RT_FIO_FLD_PTR
    MOV E, M
    INX H
    MOV D, M
    POP H
    RET

; Helper: Store 16-bit word DE at slot+A (preserves HL = slot base).
RT_FIO_SET_W:
    PUSH H
    CALL RT_FIO_FLD_PTR
    MOV M, E
    INX H
    MOV M, D
    POP H
    RET

; Helper: Compute CP/M file size (128B sectors) for slot in HL using scratch
; RT_REN_FCB (so open FCB extent/CR is NEVER disturbed on real CP/M 2.2!).
; Returns DE = sector count, preserves HL = slot base.
RT_FIO_COMP_LOF:
    PUSH H
    LXI D, RT_REN_FCB
    MVI B, 12
.CP:
    MOV A, M
    STAX D
    INX H
    INX D
    DCR B
    JNZ .CP
    MVI B, 24
    XRA A
.ZR:
    STAX D
    INX D
    DCR B
    JNZ .ZR
    LXI D, RT_REN_FCB
    MVI C, BDOS_COMPSIZE
    CALL CPM_BDOS
    LDA RT_REN_FCB + 33
    MOV E, A
    LDA RT_REN_FCB + 34
    MOV D, A
    POP H
    RET

; ----------------------------------------------------------------------------
; RT_FIO_OPEN: Open file slot.
; Input : A = mode char ('I','O','R', case-insensitive)
;         HL = filenum (1..4)
;         DE = filename string descriptor ptr
;         C = reclen (1..128; 0 means default 128)
; Output: CY=0 on success, CY=1 with A=error code on failure.
; ----------------------------------------------------------------------------
RT_FIO_OPEN:
    PUSH D                      ; Save filename desc
    PUSH B                      ; Save reclen (C)
    CALL RT_TOUPPER
    CPI 'I'
    JZ .M_I
    CPI 'O'
    JZ .M_O
    CPI 'R'
    JZ .M_R
    POP B
    POP D
    MVI A, FERR_FM
    STC
    RET
.M_I:
    MVI A, FIO_MODE_I
    JMP .M_OK
.M_O:
    MVI A, FIO_MODE_O
    JMP .M_OK
.M_R:
    MVI A, FIO_MODE_R
.M_OK:
    STA RT_FIO_TMP_MODE
    POP B
    MOV A, C
    ORA A
    JNZ .CHK_RL
    MVI A, 128
.CHK_RL:
    CPI 129
    JC .RL_OK
    POP D
    MVI A, FERR_FC
    STC
    RET
.RL_OK:
    STA RT_FIO_TMP_RLEN
    ; Lookup slot
    CALL RT_FIO_GET_SLOT
    JNC .SLOT_OK
    POP D
    RET                         ; CY=1, A=FERR_BN
.SLOT_OK:
    ; Check slot is not already open
    PUSH H
    MVI A, FIO_OFF_MODE
    CALL RT_FIO_FLD_PTR
    MOV A, M
    POP H
    ORA A
    JZ .NOT_OPEN
    POP D
    MVI A, FERR_AO
    STC
    RET
.NOT_OPEN:
    ; Zero entire 176-byte slot
    PUSH H
    MVI B, RT_FIO_SLOT_SZ
    XRA A
.ZSLOT:
    MOV M, A
    INX H
    DCR B
    JNZ .ZSLOT
    POP H                       ; HL = slot base
    POP D                       ; DE = filename desc
    ; Validate non-empty filename and parse into slot FCB (at slot+0)
    PUSH H                      ; Save slot base
    XCHG                        ; HL = filename desc, DE = slot base
    MOV B, M                    ; B = filename len
    MOV A, B
    ORA A
    JZ .BAD_NAME
    INX H
    INX H
    MOV A, M
    INX H
    MOV H, M
    MOV L, A                    ; HL = filename chars, B = len, DE = slot FCB
    CALL RT_PARSE_FCB
    POP H                       ; HL = slot base
    ; Ensure FCB name byte 1 is not space
    INX H
    MOV A, M
    DCX H
    CPI ' '
    JNZ .NAME_OK
    MVI A, FERR_NM
    STC
    RET
.BAD_NAME:
    POP H
    MVI A, FERR_NM
    STC
    RET
.NAME_OK:
    ; Store reclen
    PUSH H
    MVI A, FIO_OFF_RECLEN
    CALL RT_FIO_FLD_PTR
    LDA RT_FIO_TMP_RLEN
    MOV M, A
    POP H
    ; Dispatch by mode
    LDA RT_FIO_TMP_MODE
    CPI FIO_MODE_I
    JZ .OPEN_I
    CPI FIO_MODE_O
    JZ .OPEN_O
    ; --- Mode 'R' (Random): open existing or create new ---
    PUSH H
    XCHG                        ; DE = FCB
    MVI C, BDOS_OPEN
    CALL CPM_BDOS
    POP H
    CPI 0FFH
    JNZ .R_OPENED
    ; Not found -> create new file via BDOS_MAKE
    PUSH H
    XCHG
    MVI C, BDOS_MAKE
    CALL CPM_BDOS
    POP H
    CPI 0FFH
    JZ .ERR_DF
    LXI D, 0
    JMP .R_SET_LOF
.R_OPENED:
    CALL RT_FIO_COMP_LOF        ; DE = existing sector count
.R_SET_LOF:
    MVI A, FIO_OFF_LOF
    CALL RT_FIO_SET_W
    MVI A, FIO_MODE_R
    JMP .FINISH_OPEN

.OPEN_I:
    ; Compute LOF first via scratch FCB, then BDOS_OPEN
    PUSH H
    XCHG
    MVI C, BDOS_OPEN
    CALL CPM_BDOS
    POP H
    CPI 0FFH
    JZ .ERR_FN
    CALL RT_FIO_COMP_LOF        ; DE = sector count
    MVI A, FIO_OFF_LOF
    CALL RT_FIO_SET_W
    ; Set POS = 128 so first read/peek fetches sector 0
    PUSH H
    MVI A, FIO_OFF_POS
    CALL RT_FIO_FLD_PTR
    MVI M, 128
    POP H
    MVI A, FIO_MODE_I
    JMP .FINISH_OPEN

.OPEN_O:
    ; Delete existing file (ignore error), then BDOS_MAKE
    PUSH H
    XCHG
    MVI C, BDOS_DELETE
    CALL CPM_BDOS
    POP H
    PUSH H
    XCHG
    MVI C, BDOS_MAKE
    CALL CPM_BDOS
    POP H
    CPI 0FFH
    JZ .ERR_DF
    MVI A, FIO_MODE_O

.FINISH_OPEN:
    PUSH PSW
    MVI A, FIO_OFF_MODE
    CALL RT_FIO_FLD_PTR
    POP PSW
    MOV M, A
    ORA A                       ; CY=0
    RET

.ERR_FN:
    MVI A, FERR_FN
    STC
    RET
.ERR_DF:
    MVI A, FERR_DF
    STC
    RET

; ----------------------------------------------------------------------------
; RT_FIO_CLOSE: Close file number in HL (1..4).
; Output: CY=0 on success, CY=1 with A=error code on failure.
; ----------------------------------------------------------------------------
RT_FIO_CLOSE:
    CALL RT_FIO_GET_SLOT
    RC                          ; CY=1, A=FERR_BN
RT_FIO_CLOSE_SLOT:
    ; HL = slot base
    PUSH H
    MVI A, FIO_OFF_MODE
    CALL RT_FIO_FLD_PTR
    MOV A, M
    POP H
    ORA A
    RZ                          ; Already closed -> no-op (CY=0)
    CPI FIO_MODE_O
    JNZ .DO_CLOSE
    ; Mode 'O': if POS > 0, pad remainder of 128B buffer with 1AH and write!
    PUSH H
    MVI A, FIO_OFF_POS
    CALL RT_FIO_FLD_PTR
    MOV A, M                    ; A = pos
    POP H
    ORA A
    JZ .DO_CLOSE
    ; Pad buf[pos..127] with CH_EOF (1AH)
    PUSH H
    MOV B, A
    MVI A, FIO_OFF_BUF
    CALL RT_FIO_FLD_PTR         ; HL = buf
    MOV E, B
    MVI D, 0
    DAD D                       ; HL = buf + pos
    MVI A, 128
    SUB B
    MOV B, A
.PAD:
    MVI M, CH_EOF
    INX H
    DCR B
    JNZ .PAD
    POP H
    CALL RT_FIO_FLUSH_SEQ
.DO_CLOSE:
    PUSH H
    XCHG                        ; DE = FCB
    MVI C, BDOS_CLOSE
    CALL CPM_BDOS
    POP H
    MVI A, FIO_OFF_MODE
    CALL RT_FIO_FLD_PTR
    MVI M, FIO_CLOSED
    ORA A                       ; CY=0
    RET

; ----------------------------------------------------------------------------
; RT_FIO_CLOSE_ALL: Close all open files (1..RT_FIO_MAX).
; ----------------------------------------------------------------------------
RT_FIO_CLOSE_ALL:
    XRA A
    STA RT_OUT_DEV
    LHLD RT_FIO_SLOTS
    MOV A, H
    ORA L
    RZ                          ; Not initialized yet
    LDA RT_FIO_LIMIT
    ORA A
    RZ                          ; /F:0 -> no file slots
    MOV B, A
.LOOP:
    PUSH B
    PUSH H
    CALL RT_FIO_CLOSE_SLOT
    POP H
    LXI D, RT_FIO_SLOT_SZ
    DAD D
    POP B
    DCR B
    JNZ .LOOP
    RET

; Helper: Flush 128-byte FIO_BUF of sequential output slot in HL via BDOS_WRITESEQ.
; Updates POS=0, LOC++, LOF=LOC. Returns CY=1 on disk full. Preserves HL.
RT_FIO_FLUSH_SEQ:
    MVI C, BDOS_WRITESEQ
    CALL RT_FIO_BDOS_BUF
    ORA A
    JNZ .DISK_FULL
    ; Reset POS = 0
    PUSH H
    MVI A, FIO_OFF_POS
    CALL RT_FIO_FLD_PTR
    MVI M, 0
    POP H
    ; Increment LOC and set LOF = LOC
    MVI A, FIO_OFF_LOC
    CALL RT_FIO_GET_W
    INX D
    MVI A, FIO_OFF_LOC
    CALL RT_FIO_SET_W
    MVI A, FIO_OFF_LOF
    CALL RT_FIO_SET_W
    ORA A                       ; CY=0
    RET
.DISK_FULL:
    MVI A, FERR_DF
    STA RT_FIO_ERR
    STC
    RET

; ----------------------------------------------------------------------------
; RT_FIO_SET_OUT: Select filenum HL for PRINT#/WRITE# (sets RT_OUT_DEV = 2).
; Output: CY=0 ok, CY=1 err code in A (FERR_BN or FERR_FM).
; ----------------------------------------------------------------------------
RT_FIO_SET_OUT:
    MVI A, FIO_MODE_O
    CALL RT_FIO_REQ_MODE
    RC
    XRA A
    STA RT_FIO_ERR
    MVI A, 2
    STA RT_OUT_DEV
    ORA A
    RET

; ----------------------------------------------------------------------------
; RT_FIO_END_OUT: Restore RT_OUT_DEV = 0; returns CY=1, A=err if write failed.
; ----------------------------------------------------------------------------
RT_FIO_END_OUT:
    XRA A
    STA RT_OUT_DEV
    LDA RT_FIO_ERR
    ORA A
    RZ
    MOV B, A
    XRA A
    STA RT_FIO_ERR
    MOV A, B
    STC
    RET

; ----------------------------------------------------------------------------
; RT_FIO_OUT_CH: Output byte A to RT_FIO_CUR_SLOT (called by RT_PUTCH).
; Updates FIO_COL, buffers into FIO_BUF, flushes on 128 bytes.
; ----------------------------------------------------------------------------
RT_FIO_OUT_CH:
    PUSH PSW
    LHLD RT_FIO_CUR_SLOT
    ; Update column: CR resets col to 0, printable (>=20H) increments col
    CPI CH_CR
    JNZ .CHK_PR
    PUSH H
    MVI A, FIO_OFF_COL
    CALL RT_FIO_FLD_PTR
    MVI M, 0
    POP H
    JMP .STORE
.CHK_PR:
    CPI 20H
    JC .STORE
    PUSH H
    MVI A, FIO_OFF_COL
    CALL RT_FIO_FLD_PTR
    INR M
    POP H
.STORE:
    ; Load POS
    PUSH H
    MVI A, FIO_OFF_POS
    CALL RT_FIO_FLD_PTR
    MOV C, M                    ; C = pos (0..127)
    INR M
    MOV B, M                    ; B = new pos (1..128)
    POP H
    ; Write byte at slot + FIO_OFF_BUF + C
    PUSH H
    MVI A, FIO_OFF_BUF
    CALL RT_FIO_FLD_PTR
    MOV E, C
    MVI D, 0
    DAD D
    POP D                       ; DE = slot base (temp)
    POP PSW                     ; A = byte to write
    MOV M, A
    XCHG                        ; HL = slot base
    MOV A, B
    CPI 128
    RC                          ; Not full yet
    JMP RT_FIO_FLUSH_SEQ

; ----------------------------------------------------------------------------
; RT_FIO_GET_COL: Return FIO_COL of RT_FIO_CUR_SLOT in A.
; ----------------------------------------------------------------------------
RT_FIO_GET_COL:
    PUSH H
    PUSH D
    LHLD RT_FIO_CUR_SLOT
    MVI A, FIO_OFF_COL
    CALL RT_FIO_FLD_PTR
    MOV A, M
    POP D
    POP H
    RET

; ----------------------------------------------------------------------------
; RT_FIO_PREP_IN: Validate filenum HL is open for mode 'I' and select it.
; Output: CY=0 ok (HL = slot), CY=1 err code in A.
; ----------------------------------------------------------------------------
RT_FIO_PREP_IN:
    MVI A, FIO_MODE_I
    JMP RT_FIO_REQ_MODE

; ----------------------------------------------------------------------------
; RT_FIO_PEEK: Peek next byte of RT_FIO_CUR_SLOT without consuming it.
; Automatically loads next CP/M sector if POS >= 128; treats 1AH as EOF!
; Output: CY=0 -> A = byte; CY=1 -> EOF reached. Preserves BC, DE, HL.
; ----------------------------------------------------------------------------
RT_FIO_PEEK:
    PUSH H
    PUSH D
    PUSH B
    LHLD RT_FIO_CUR_SLOT
    MVI A, FIO_OFF_EOF
    CALL RT_FIO_GET_B
    ORA A
    JNZ .AT_EOF
    MVI A, FIO_OFF_POS
    CALL RT_FIO_GET_B
    CPI 128
    JC .HAVE_BYTE
    ; Read next 128-byte sector via BDOS_READSEQ
    MVI C, BDOS_READSEQ
    CALL RT_FIO_BDOS_BUF
    ORA A
    JNZ .MARK_EOF
    ; Reset POS = 0 and increment LOC
    PUSH H
    MVI A, FIO_OFF_POS
    CALL RT_FIO_FLD_PTR
    MVI M, 0
    POP H
    MVI A, FIO_OFF_LOC
    CALL RT_FIO_GET_W
    INX D
    MVI A, FIO_OFF_LOC
    CALL RT_FIO_SET_W
    XRA A                       ; pos = 0
.HAVE_BYTE:
    ; Read buf[A]
    MOV C, A
    PUSH H
    MVI A, FIO_OFF_BUF
    CALL RT_FIO_FLD_PTR
    MOV E, C
    MVI D, 0
    DAD D
    MOV A, M
    POP H
    CPI CH_EOF                  ; CP/M 1AH EOF marker?
    JZ .MARK_EOF
    POP B
    POP D
    POP H
    ORA A                       ; CY=0
    RET
.MARK_EOF:
    MVI A, FIO_OFF_EOF
    CALL RT_FIO_FLD_PTR
    MVI M, 1
.AT_EOF:
    POP B
    POP D
    POP H
    STC
    RET

; ----------------------------------------------------------------------------
; RT_FIO_GETCH: Read and consume next byte of RT_FIO_CUR_SLOT (1AH = EOF).
; Output: CY=0 -> A = byte; CY=1 -> EOF. Preserves BC, DE, HL.
; ----------------------------------------------------------------------------
RT_FIO_GETCH:
    CALL RT_FIO_PEEK
    RC
    PUSH PSW
    PUSH H
    PUSH D
    LHLD RT_FIO_CUR_SLOT
    MVI A, FIO_OFF_POS
    CALL RT_FIO_FLD_PTR
    INR M
    POP D
    POP H
    POP PSW
    ORA A                       ; CY=0
    RET

; Helper: Consume optional LF after CR on RT_FIO_CUR_SLOT.
RT_FIO_EAT_LF:
    CALL RT_FIO_PEEK
    RC
    CPI CH_LF
    RNZ
    JMP RT_FIO_GETCH

; ----------------------------------------------------------------------------
; RT_FIO_INPUT_NUM: Read next numeric value from RT_FIO_CUR_SLOT into FAC.
; Skips leading spaces/tabs/CR/LF. Stops at ',', CR, LF, space, or EOF.
; Output: CY=0 ok (FAC loaded), CY=1 with A=FERR_IE (62) on EOF.
; ----------------------------------------------------------------------------
RT_FIO_INPUT_NUM:
    ; Skip leading whitespace (space, tab, CR, LF)
.SKIP:
    CALL RT_FIO_GETCH
    JC .IE
    CPI ' '
    JZ .SKIP
    CPI CH_TAB
    JZ .SKIP
    CPI CH_CR
    JZ .SKIP
    CPI CH_LF
    JZ .SKIP
    ; Collect numeric token into STR_NUMBUF (max 22 chars)
    LXI H, STR_NUMBUF
    MVI B, 0
.COL:
    CPI ','
    JZ .END_TOK
    CPI CH_CR
    JZ .END_CR
    CPI CH_LF
    JZ .END_TOK
    CPI ' '
    JZ .END_SP
    CPI CH_TAB
    JZ .END_SP
    MOV C, A
    MOV A, B
    CPI 22
    JNC .NEXT_C
    MOV M, C
    INX H
    INR B
.NEXT_C:
    CALL RT_FIO_GETCH
    JNC .COL
    JMP .END_TOK
.END_CR:
    CALL RT_FIO_EAT_LF
    JMP .END_TOK
.END_SP:
    ; Skip trailing spaces and consume optional ',' or CRLF
    CALL RT_FIO_PEEK
    JC .END_TOK
    CPI ' '
    JZ .EAT_SP
    CPI CH_TAB
    JZ .EAT_SP
    CPI ','
    JZ .EAT_ONE
    CPI CH_CR
    JZ .EAT_CRLF
    CPI CH_LF
    JZ .EAT_ONE
    JMP .END_TOK
.EAT_SP:
    CALL RT_FIO_GETCH
    JMP .END_SP
.EAT_CRLF:
    CALL RT_FIO_GETCH
    CALL RT_FIO_EAT_LF
    JMP .END_TOK
.EAT_ONE:
    CALL RT_FIO_GETCH
.END_TOK:
    MVI M, 0
    LXI H, STR_NUMBUF
    CALL RT_ATOF
    ORA A                       ; CY=0
    RET
.IE:
    MVI A, FERR_IE
    STC
    RET

; ----------------------------------------------------------------------------
; RT_FIO_INPUT_STR: Read next string item from RT_FIO_CUR_SLOT -> temp desc HL.
; Supports quoted strings ("...") and unquoted comma/CRLF-delimited strings.
; Output: CY=0 ok (HL = copied string desc), CY=1 with A=err (FERR_IE / FERR_OS).
; ----------------------------------------------------------------------------
RT_FIO_INPUT_STR:
    ; Skip leading spaces/tabs/CR/LF
.SKIP:
    CALL RT_FIO_GETCH
    JC .IE
    CPI ' '
    JZ .SKIP
    CPI CH_TAB
    JZ .SKIP
    CPI CH_CR
    JZ .SKIP
    CPI CH_LF
    JZ .SKIP
    LXI H, RT_INBUF
    MVI B, 0
    CPI '"'
    JNZ .UNQUOTED
    ; --- Quoted string: read until closing '"' or EOF ---
.QLOOP:
    CALL RT_FIO_GETCH
    JC .MAKE
    CPI '"'
    JZ .QEND
    MOV C, A
    MOV A, B
    CPI 128
    JNC .QLOOP
    MOV M, C
    INX H
    INR B
    JMP .QLOOP
.QEND:
    ; Skip spaces after closing quote and consume optional ',' or CRLF
    CALL RT_FIO_PEEK
    JC .MAKE
    CPI ' '
    JZ .QSP
    CPI ','
    JZ .QONE
    CPI CH_CR
    JZ .QCR
    CPI CH_LF
    JZ .QONE
    JMP .MAKE
.QSP:
    CALL RT_FIO_GETCH
    JMP .QEND
.QCR:
    CALL RT_FIO_GETCH
    CALL RT_FIO_EAT_LF
    JMP .MAKE
.QONE:
    CALL RT_FIO_GETCH
    JMP .MAKE

.UNQUOTED:
    ; --- Unquoted string: read until ',', CR, LF, or EOF ---
.ULOOP:
    CPI ','
    JZ .MAKE
    CPI CH_CR
    JZ .UCR
    CPI CH_LF
    JZ .MAKE
    MOV C, A
    MOV A, B
    CPI 128
    JNC .UNEXT
    MOV M, C
    INX H
    INR B
.UNEXT:
    CALL RT_FIO_GETCH
    JNC .ULOOP
    JMP .MAKE
.UCR:
    CALL RT_FIO_EAT_LF
.MAKE:
    ; Strip trailing spaces only? No, MBASIC preserves chars read; create heap copy
    LXI H, RT_INBUF
    MOV A, B
    CALL RT_SMK_LIT
    CALL RT_SCOPY
    JC .OS
    ORA A                       ; CY=0
    RET
.IE:
    MVI A, FERR_IE
    STC
    RET
.OS:
    MVI A, FERR_OS
    STC
    RET

; ----------------------------------------------------------------------------
; RT_FIO_LINE_INPUT: Read whole line up to CR/LF/EOF -> copied string desc HL.
; Output: CY=0 ok, CY=1 with A=FERR_IE or FERR_OS.
; ----------------------------------------------------------------------------
RT_FIO_LINE_INPUT:
    CALL RT_FIO_PEEK
    JC .IE
    LXI H, RT_INBUF
    MVI B, 0
.LOOP:
    CALL RT_FIO_GETCH
    JC .DONE
    CPI CH_CR
    JZ .GOT_CR
    CPI CH_LF
    JZ .DONE
    MOV C, A
    MOV A, B
    CPI 128
    JNC .LOOP
    MOV M, C
    INX H
    INR B
    JMP .LOOP
.GOT_CR:
    CALL RT_FIO_EAT_LF
.DONE:
    LXI H, RT_INBUF
    MOV A, B
    CALL RT_SMK_LIT
    CALL RT_SCOPY
    JC .OS
    ORA A
    RET
.IE:
    MVI A, FERR_IE
    STC
    RET
.OS:
    MVI A, FERR_OS
    STC
    RET

; ----------------------------------------------------------------------------
; RT_FIO_INPUT_S: Read B raw bytes from filenum HL -> string desc HL.
; Used by INPUT$(count, [#]filenum).
; Output: CY=0 ok, CY=1 with A=err code.
; ----------------------------------------------------------------------------
RT_FIO_INPUT_S:
    PUSH B
    CALL RT_FIO_PREP_IN
    POP B
    RC
    MOV A, B
    ORA A
    JNZ .NZ
    LXI H, 0
    CALL RT_SMK_LIT
    ORA A
    RET
.NZ:
    PUSH B
    CALL RT_SALLOC              ; DE = dest buf
    POP B
    JC .OS
    PUSH D
    PUSH B
.LOOP:
    CALL RT_FIO_GETCH
    JC .EOF_POP
    STAX D
    INX D
    DCR B
    JNZ .LOOP
    POP B
    POP H
    MOV A, B
    CALL RT_SMK_LIT
    ORA A
    RET
.EOF_POP:
    POP B
    POP D
    MVI A, FERR_IE
    STC
    RET
.OS:
    MVI A, FERR_OS
    STC
    RET

; ----------------------------------------------------------------------------
; RT_FIO_EOF: Return HL = FFFFH (-1) if filenum HL is at EOF, else 0000H.
; ----------------------------------------------------------------------------
RT_FIO_EOF:
    XRA A                       ; Any open mode
    CALL RT_FIO_REQ_MODE
    RC
    CPI FIO_MODE_I
    JNZ .RET_FALSE              ; Random / output -> 0
    CALL RT_FIO_PEEK
    JC .RET_TRUE
.RET_FALSE:
    LXI H, 0
    ORA A
    RET
.RET_TRUE:
    LXI H, 0FFFFH
    ORA A
    RET

; ----------------------------------------------------------------------------
; RT_FIO_LOC / RT_FIO_LOF: Return HL = LOC(n) or LOF(n).
; ----------------------------------------------------------------------------
RT_FIO_LOC:
    MVI A, FIO_OFF_LOC
    JMP RT_FIO_GET_STAT
RT_FIO_LOF:
    MVI A, FIO_OFF_LOF
RT_FIO_GET_STAT:
    PUSH PSW
    XRA A                       ; Any open mode
    CALL RT_FIO_REQ_MODE
    JNC .GS_OK
    POP B
    RET
.GS_OK:
    POP PSW
    CALL RT_FIO_GET_W
    XCHG
    ORA A
    RET

; ----------------------------------------------------------------------------
; RT_FIO_FIELD_START: Validate filenum HL is open 'R', reset FIELD offset = 0.
; ----------------------------------------------------------------------------
RT_FIO_FIELD_START:
    MVI A, FIO_MODE_R
    CALL RT_FIO_REQ_MODE
    RC
    XRA A
    STA RT_FIO_FLDOFF
    RET

; ----------------------------------------------------------------------------
; RT_FIO_FIELD_BIND: Bind width A to string variable 4-byte slot at DE.
; Sets descriptor = [width, 01H (in-place flag!), buf_lo, buf_hi].
; Output: CY=0 ok, CY=1 with A=FERR_FO (50) if offset + width > reclen.
; ----------------------------------------------------------------------------
RT_FIO_FIELD_BIND:
    MOV B, A                    ; B = width
    LHLD RT_FIO_CUR_SLOT
    PUSH H
    MVI A, FIO_OFF_RECLEN
    CALL RT_FIO_FLD_PTR
    MOV C, M                    ; C = reclen (1..128)
    POP H
    LDA RT_FIO_FLDOFF           ; A = cur_off
    MOV L, A
    ADD B
    JC .FO                      ; > 255
    CMP C
    JZ .OK
    JNC .FO                     ; cur_off + width > reclen
.OK:
    STA RT_FIO_FLDOFF           ; Save new offset
    ; Compute buf_ptr = slot + FIO_OFF_BUF + cur_off (L)
    PUSH D                      ; Save var slot ptr
    PUSH B                      ; Save width (B)
    MOV C, L                    ; C = old cur_off
    LHLD RT_FIO_CUR_SLOT
    MVI A, FIO_OFF_BUF
    CALL RT_FIO_FLD_PTR
    MOV E, C
    MVI D, 0
    DAD D                       ; HL = buf + cur_off
    POP B                       ; B = width
    POP D                       ; DE = string var 4-byte slot
    ; Write [width, 01H, L, H] into (DE)
    MOV A, B
    STAX D
    INX D
    MVI A, 01H                  ; FIELD in-place marker for LSET/RSET!
    STAX D
    INX D
    MOV A, L
    STAX D
    INX D
    MOV A, H
    STAX D
    ORA A                       ; CY=0
    RET
.FO:
    MVI A, FERR_FO
    STC
    RET

; ----------------------------------------------------------------------------
; RT_FIO_GET / RT_FIO_PUT: Random-access 128-byte record I/O (CP/M BDOS 33/34).
; Input : HL = filenum (1..4), DE = 1-based record number (or 0 = next rec!)
; Output: CY=0 ok, CY=1 with A=error code.
; ----------------------------------------------------------------------------
RT_FIO_GET:
    XRA A                       ; 0 = GET
    JMP RT_FIO_GP_COMMON
RT_FIO_PUT:
    MVI A, 1                    ; 1 = PUT
RT_FIO_GP_COMMON:
    STA .IS_PUT
    PUSH D                      ; Save recnum
    MVI A, FIO_MODE_R
    CALL RT_FIO_REQ_MODE
    JNC .GOT_S
    POP D
    RET
.GOT_S:
    POP D                       ; DE = recnum (0 = next)
    ; Check negative record number (bit 15 set)
    MOV A, D
    ORA A
    JM .BR
    ORA E
    JNZ .HAVE_REC
    ; recnum == 0 -> next sequential record = LOC + 1
    MVI A, FIO_OFF_LOC
    CALL RT_FIO_GET_W
    INX D
.HAVE_REC:
    ; Save 1-based record number into FIO_LOC
    MVI A, FIO_OFF_LOC
    CALL RT_FIO_SET_W
    ; Compute 0-based CP/M random record r = DE - 1 -> FCB+33..35
    PUSH D                      ; Save 1-based recnum
    DCX D
    PUSH H
    MVI A, 33
    CALL RT_FIO_FLD_PTR
    MOV M, E                    ; r0
    INX H
    MOV M, D                    ; r1
    INX H
    MVI M, 0                    ; r2
    POP H
    ; Call BDOS_READRAN (33) or BDOS_WRITERAN (34) with DMA = slot+FIO_OFF_BUF
    LDA .IS_PUT
    ORA A
    JNZ .DO_PUT
    MVI C, BDOS_READRAN
    CALL RT_FIO_BDOS_BUF
    POP D                       ; Discard saved recnum
    ORA A
    RZ                          ; 0 = success (CY=0)
    CPI 1
    JZ .ZERO_BUF                ; Reading unwritten data -> zero buffer!
    CPI 4
    JZ .ZERO_BUF                ; Reading unwritten extent -> zero buffer!
    MVI A, FERR_BR
    STC
    RET
.ZERO_BUF:
    MVI A, FIO_OFF_BUF
    CALL RT_FIO_FLD_PTR
    MVI B, 128
    XRA A
.ZB:
    MOV M, A
    INX H
    DCR B
    JNZ .ZB
    ORA A                       ; CY=0
    RET

.DO_PUT:
    MVI C, BDOS_WRITERAN
    CALL RT_FIO_BDOS_BUF
    POP D                       ; DE = 1-based recnum
    ORA A
    JNZ .DF
    ; Update LOF = max(LOF, recnum)
    PUSH D                      ; Save recnum
    MVI A, FIO_OFF_LOF
    CALL RT_FIO_GET_W           ; DE = current LOF
    POP B                       ; BC = recnum
    MOV A, B
    CMP D
    JC .PUT_OK
    JNZ .UPD_LOF
    MOV A, C
    CMP E
    JC .PUT_OK
    JZ .PUT_OK
.UPD_LOF:
    MOV D, B
    MOV E, C
    MVI A, FIO_OFF_LOF
    CALL RT_FIO_SET_W
.PUT_OK:
    ORA A                       ; CY=0
    RET
.BR:
    MVI A, FERR_BR
    STC
    RET
.DF:
    MVI A, FERR_DF
    STC
    RET
.IS_PUT: DB 0

; ----------------------------------------------------------------------------
; RT_FIO_KILL: Delete CP/M file specified by string descriptor in HL.
; Output: CY=0 ok, CY=1 with A=FERR_FN (53) if not found.
; ----------------------------------------------------------------------------
RT_FIO_KILL:
    MOV B, M
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    XCHG                        ; HL = text, B = len
    LXI D, RT_REN_FCB
    CALL RT_PARSE_FCB
    LXI D, RT_REN_FCB
    MVI C, BDOS_DELETE
    CALL CPM_BDOS
    CPI 0FFH
    JZ .NF
    ORA A
    RET
.NF:
    MVI A, FERR_FN
    STC
    RET
