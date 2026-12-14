; ============================================================================
; GRAFBAS Native BASIC Compiler (GBASC.COM)
; Runs natively on TESLA PMD 85-3 (MHB8080A) under MIKROS 2.2 (CP/M 2.2)!
; Usage:
;   A>GBASC PROGRAM[.BAS] [OUT.COM]
; Produces a standalone native Intel 8080 CP/M .COM executable!
; ============================================================================

        ORG 0100H
        JMP GBASC_START

        INCLUDE "equ.inc"
        INCLUDE "tokens.inc"
        INCLUDE "grt_equ.inc"
        INCLUDE "cpm_io.asm"
RT_INBUF:       DS 130          ; BDOS 10 / scratch buffer (compiler uses 0080H for args)
        INCLUDE "int16.asm"
        INCLUDE "float32_regs.asm"
        INCLUDE "float32.asm"
        INCLUDE "tokenizer.asm"
        INCLUDE "codegen.asm"
        INCLUDE "parser.asm"

; Stub for RT_VRAM_PUTCH (compiler always uses CP/M BDOS console)
RT_VRAM_PUTCH:
        RET

; --- CP/M File Buffers ---
SRC_FCB:        DS 36
OUT_FCB:        DS 36
SRC_DMA:        DS 128
OUT_DMA:        DS 128
SRC_POS:        DB 128
OUT_POS:        DB 0
SRC_LINE:       DS 132
C_TOK_LINE:     DS 136
C_TOTAL_LINES:  DW 0

; --- Messages ---
M_BANNER:   DB "GBASC 1.1 (PMD 85-3 / MIKROS 2.2)", 0
M_256K:     DB " [256kB]", 0
M_USAGE:    DB "Usage: GBASC file[.BAS] [out.COM]", CH_CR, CH_LF, 0
M_OPEN_ERR: DB "Error: Cannot open input file", CH_CR, CH_LF, 0
M_GRT_ERR:  DB "Error: GRT.BIN not found", CH_CR, CH_LF, 0
M_WR_ERR:   DB "Error: Cannot write output .COM", CH_CR, CH_LF, 0
M_GRT_NAME: DB "GRT.BIN"
M_SYN:      DB "Syntax error", 0
M_TYPE:     DB "Type mismatch", 0
M_MEM:      DB "Out of compiler memory", 0
M_LINE:     DB "Undefined target line", 0
M_AT_LINE:  DB " at line ", 0
M_OK1:      DB "Compiled ", 0
M_OK2:      DB " lines -> ", 0
M_OK3:      DB " bytes (.COM), code=", 0
M_OK4:      DB "B vars=", 0
M_OK5:      DB "B", CH_CR, CH_LF, 0

; Error handlers
CERR_SYN:
    LXI H, M_SYN
    JMP COMP_ERR
CERR_TYPE:
    LXI H, M_TYPE
    JMP COMP_ERR
CERR_MEM:
    LXI H, M_MEM
    JMP COMP_ERR
CERR_LINE:
    LXI H, M_LINE
COMP_ERR:
    CALL RT_PUTS_Z
    LXI H, M_AT_LINE
    CALL RT_PUTS_Z
    LHLD C_CUR_LINENUM
    LXI D, STR_NUMBUF
    MVI A, 0
    CALL RT_ITOA
    XCHG
    CALL RT_PUTS_Z
    CALL RT_CRLF
    JMP RT_WBOOT

STR_NUMBUF: DS 24

; ----------------------------------------------------------------------------
; GBASC_START: Compiler Main Entry (0100H)
; ----------------------------------------------------------------------------
GBASC_START:
    LHLD CPM_BDOS_ADDR
    MVI L, 0
    SPHL
    ; Reserve 512 bytes for stack -> C_CODE_LIMIT = SP - 0200H
    LXI D, -0200H
    DAD D
    SHLD C_CODE_LIMIT

    ; Probe PMD 85-3 256 kB RAM expansion (port 6DH)
    XRA A
    STA RT_BANK_CUR
    MVI A, 33H
    OUT PMD_RAM256_PORT
    IN PMD_RAM256_PORT
    CPI 33H
    JNZ .NO_256K
    XRA A
    OUT PMD_RAM256_PORT
    IN PMD_RAM256_PORT
    ORA A
    JNZ .NO_256K
    ; 256 kB RAM present! Move expanded compiler tables (16 kB) into PG04 (C000H..FFFFH)
    ; and reclaim all 7.25 kB of TPA BSS for C_CODE_BUF!
    MVI A, 1
    STA RT_BANK_CUR
    MVI A, BSR_ALLRAM_ON
    OUT PPI_CTRL
    MVI A, 34H                  ; Map PG04 into REG3 (C000H..FFFFH)
    OUT PMD_RAM256_PORT
    LXI H, 0C000H
    SHLD C_SYM_BASE             ; 4096 B: 256 symbols (C000H..CFFFH)
    LXI H, 256
    SHLD C_SYM_MAX
    LXI H, 0D000H
    SHLD C_LINE_BASE            ; 2048 B: 512 lines (D000H..D7FFH)
    LXI H, 512
    SHLD C_LINE_MAX
    LXI H, 0D800H
    SHLD C_LFIX_BASE            ; 2048 B: 512 forward jumps (D800H..DFFFH)
    LXI H, 512
    SHLD C_LFIX_MAX
    LXI H, 0E000H
    SHLD C_VFIX_BASE            ; 4096 B: 2048 var refs (E000H..EFFFH)
    LXI H, 2048
    SHLD C_VFIX_MAX
    LXI H, 0F000H
    SHLD C_DATA_BASE            ; 3584 B: DATA literal pool (F000H..FDFFH)
    LXI H, 0FDFDH
    SHLD C_DATA_LIM
    LXI H, 0FE00H
    SHLD C_STR_BASE             ; 512 B: string GC root table (FE00H..FFFFH)
    LXI H, GBASC_BSS
    SHLD C_CODE_BASE            ; +7.25 kB reclaimed into TPA code buffer!
.NO_256K:
    LXI H, M_BANNER
    CALL RT_PUTS_Z
    LDA RT_BANK_CUR
    ORA A
    JZ .BN_NL
    LXI H, M_256K
    CALL RT_PUTS_Z
.BN_NL:
    CALL RT_CRLF

    ; Parse command tail directly from 0080H (CPM_DMA) so underscores '_'
    ; in filenames (e.g. C:DEMO_GFX) are preserved (CP/M 2.2 CCP splits 005CH at '_'!)
    LDA CPM_DMA                 ; Tail length (0..127)
    MOV B, A
    LXI H, CPM_DMA + 1
    CALL RT_NEXT_CMD_ARG
    JC .HAVE_SRC
    LXI H, M_USAGE
    CALL RT_PUTS_Z
    JMP RT_WBOOT

.HAVE_SRC:
    ; Save remaining tail (HL, B) while parsing arg1 (DE, C) -> SRC_FCB
    PUSH H
    PUSH B
    XCHG                        ; HL = arg1 ptr
    MOV B, C                    ; B = arg1 len
    LXI D, SRC_FCB
    CALL RT_PARSE_FCB
    LDA SRC_FCB+9
    CPI ' '
    JNZ .MK_OUT
    MVI A, 'B'
    STA SRC_FCB+9
    MVI A, 'A'
    STA SRC_FCB+10
    MVI A, 'S'
    STA SRC_FCB+11

.MK_OUT:
    ; Check optional second argument in command tail -> OUT_FCB
    POP B
    POP H
    CALL RT_NEXT_CMD_ARG
    JNC .OUT_FROM_SRC
    ; Parse arg2 (DE, C) -> OUT_FCB
    XCHG                        ; HL = arg2 ptr
    MOV B, C                    ; B = arg2 len
    LXI D, OUT_FCB
    CALL RT_PARSE_FCB
    LDA OUT_FCB+9
    CPI ' '
    JNZ .OPEN_SRC
    JMP .FORCE_COM
.OUT_FROM_SRC:
    ; Copy SRC_FCB (12 bytes) -> OUT_FCB, zero EX..R2, force ".COM"
    LXI H, SRC_FCB
    LXI D, OUT_FCB
    MVI B, 12
.CO:
    MOV A, M
    STAX D
    INX H
    INX D
    DCR B
    JNZ .CO
    MVI B, 24
    XRA A
.ZO:
    STAX D
    INX D
    DCR B
    JNZ .ZO
.FORCE_COM:
    MVI A, 'C'
    STA OUT_FCB+9
    MVI A, 'O'
    STA OUT_FCB+10
    MVI A, 'M'
    STA OUT_FCB+11

.OPEN_SRC:
    LXI D, SRC_FCB
    MVI C, BDOS_OPEN
    CALL RT_BDOS
    CPI 0FFH
    JNZ .INIT_COMP
    LXI H, M_OPEN_ERR
    CALL RT_PUTS_Z
    JMP RT_WBOOT

.INIT_COMP:
    CALL CG_INIT
    XRA A
    STA C_HOOKS_ON
    MVI A, 128
    STA SRC_POS
    XRA A
    STA OUT_POS
    LXI H, 0
    SHLD C_TOTAL_LINES

    ; --- Main Compilation Loop: stream lines from SRC_FCB ---
.LINE_LOOP:
    LXI H, SRC_LINE
    MVI B, 0
.CH_LOOP:
    CALL SRC_GETCH
    JC .EOF
    CPI CH_EOF
    JZ .EOF
    CPI CH_CR
    JZ .GOT_LINE
    CPI CH_LF
    JZ .GOT_LINE
    MOV C, A
    MOV A, B
    CPI 126
    JNC .CH_LOOP
    MOV M, C
    INX H
    INR B
    JMP .CH_LOOP
.GOT_LINE:
    MVI M, 0
    MOV A, B
    ORA A
    JZ .LINE_LOOP
    CALL COMPILE_ONE_LINE
    JMP .LINE_LOOP
.EOF:
    MVI M, 0
    MOV A, B
    ORA A
    JZ .FINISH_COMP
    CALL COMPILE_ONE_LINE

.FINISH_COMP:
    ; Close input file
    LXI D, SRC_FCB
    MVI C, BDOS_CLOSE
    CALL RT_BDOS
    ; Emit final JMP R_RT_END_PROG at end of compiled code
    LXI H, R_RT_END_PROG
    CALL EMIT_JMP
    ; Resolve all forward line jumps, variable relocations, and runtime header!
    CALL C_LINK_ALL

    ; --- Write standalone .COM file: GRT.BIN (streamed) + C_CODE_BUF + C_DATA_BUF ---
    ; Open GRT.BIN on default drive (fallback to A:GRT.BIN), reusing closed SRC_FCB!
    LXI H, M_GRT_NAME
    MVI B, 7
    LXI D, SRC_FCB
    CALL RT_PARSE_FCB
    LXI D, SRC_FCB
    MVI C, BDOS_OPEN
    CALL RT_BDOS
    CPI 0FFH
    JNZ .GRT_OK
    MVI A, 1                    ; Fallback to drive A:
    STA SRC_FCB
    LXI D, SRC_FCB
    MVI C, BDOS_OPEN
    CALL RT_BDOS
    CPI 0FFH
    JNZ .GRT_OK
    LXI H, M_GRT_ERR
    CALL RT_PUTS_Z
    JMP RT_WBOOT
.GRT_OK:
    LXI D, OUT_FCB
    MVI C, BDOS_DELETE
    CALL RT_BDOS
    LXI D, OUT_FCB
    MVI C, BDOS_MAKE
    CALL RT_BDOS
    CPI 0FFH
    JZ .WR_FAIL

    ; 1. Stream RT_SIZE bytes from GRT.BIN -> OUT_FCB, patching 10B header in sector 0!
    LXI H, RT_SIZE
    SHLD C_GRT_REM
    MVI A, 1
    STA C_GRT_FIRST
.GRT_LOOP:
    LHLD C_GRT_REM
    MOV A, H
    ORA L
    JZ .GRT_DONE
    LXI D, SRC_DMA
    MVI C, BDOS_SETDMA
    CALL RT_BDOS
    LXI D, SRC_FCB
    MVI C, BDOS_READSEQ
    CALL RT_BDOS
    ORA A
    JNZ .WR_FAIL
    ; On sector 0, patch C_HDR_PATCH (10 bytes) into SRC_DMA+3..SRC_DMA+12
    LDA C_GRT_FIRST
    ORA A
    JZ .GRT_WR
    XRA A
    STA C_GRT_FIRST
    LXI H, C_HDR_PATCH
    LXI D, SRC_DMA + 3
    MVI B, 10
.GRT_PL:
    MOV A, M
    STAX D
    INX H
    INX D
    DCR B
    JNZ .GRT_PL
.GRT_WR:
    ; chunk = min(128, C_GRT_REM)
    LHLD C_GRT_REM
    MOV A, H
    ORA A
    JNZ .GRT_128
    MOV A, L
    CPI 128
    JC .GRT_PART
.GRT_128:
    LXI B, 128
    JMP .GRT_EMIT
.GRT_PART:
    MOV B, H
    MOV C, L
.GRT_EMIT:
    ; C_GRT_REM -= BC
    MOV A, L
    SUB C
    MOV L, A
    MOV A, H
    SBB B
    MOV H, A
    SHLD C_GRT_REM
    LXI H, SRC_DMA
    CALL OUT_WRITE_BLOCK
    JMP .GRT_LOOP
.GRT_DONE:
    LXI D, SRC_FCB
    MVI C, BDOS_CLOSE
    CALL RT_BDOS
    ; 2. Write compiled native 8080 machine code (C_CODE_BASE, C_OUT_CODE_LEN bytes)
    LHLD C_OUT_CODE_LEN
    MOV B, H
    MOV C, L
    LHLD C_CODE_BASE
    CALL OUT_WRITE_BLOCK
    ; 3. Write packed DATA table if non-empty (C_DATA_BASE, C_OUT_DATA_LEN bytes)
    LHLD C_OUT_DATA_LEN
    MOV B, H
    MOV C, L
    LHLD C_DATA_BASE
    CALL OUT_WRITE_BLOCK
    ; 3b. Write string GC root table if non-empty (C_STR_BASE, C_OUT_STR_LEN bytes)
    LHLD C_OUT_STR_LEN
    MOV B, H
    MOV C, L
    LHLD C_STR_BASE
    CALL OUT_WRITE_BLOCK
    ; 4. Flush final partial 128-byte sector
    CALL OUT_FLUSH
    LXI D, OUT_FCB
    MVI C, BDOS_CLOSE
    CALL RT_BDOS

    ; Print summary!
    LXI H, M_OK1
    CALL RT_PUTS_Z
    LHLD C_TOTAL_LINES
    LXI D, STR_NUMBUF
    MVI A, 0
    CALL RT_ITOA
    XCHG
    CALL RT_PUTS_Z
    LXI H, M_OK2
    CALL RT_PUTS_Z
    ; Total .COM bytes = RT_SIZE + C_OUT_CODE_LEN + C_OUT_DATA_LEN + C_OUT_STR_LEN
    LXI H, RT_SIZE
    XCHG
    LHLD C_OUT_CODE_LEN
    DAD D
    XCHG
    LHLD C_OUT_DATA_LEN
    DAD D
    XCHG
    LHLD C_OUT_STR_LEN
    DAD D
    LXI D, STR_NUMBUF
    MVI A, 0
    CALL RT_ITOA
    XCHG
    CALL RT_PUTS_Z
    LXI H, M_OK3
    CALL RT_PUTS_Z
    LHLD C_OUT_CODE_LEN
    LXI D, STR_NUMBUF
    MVI A, 0
    CALL RT_ITOA
    XCHG
    CALL RT_PUTS_Z
    LXI H, M_OK4
    CALL RT_PUTS_Z
    LHLD C_VAR_NEXT
    LXI D, STR_NUMBUF
    MVI A, 0
    CALL RT_ITOA
    XCHG
    CALL RT_PUTS_Z
    LXI H, M_OK5
    CALL RT_PUTS_Z
    JMP RT_WBOOT

.WR_FAIL:
    LXI H, M_WR_ERR
    CALL RT_PUTS_Z
    JMP RT_WBOOT

; ----------------------------------------------------------------------------
; COMPILE_ONE_LINE: Parse optional leading line number from SRC_LINE,
; tokenize into TOK_LINE, and compile all statements on the line!
; ----------------------------------------------------------------------------
COMPILE_ONE_LINE:
    LHLD C_TOTAL_LINES
    INX H
    SHLD C_TOTAL_LINES
    LXI H, SRC_LINE
.SP:
    MOV A, M
    CPI ' '
    JNZ .CHK_NUM
    INX H
    JMP .SP
.CHK_NUM:
    ORA A
    RZ
    CALL IS_DIGIT
    JNC .NO_NUM
    ; Parse line number -> DE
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
    DAD H
    MOV E, C
    MVI D, 0
    DAD D
    XCHG
    POP H
    INX H
    JMP .NL
.GOT_NUM:
    PUSH H
    XCHG
    CALL C_DEF_LINE             ; Register line number at current code offset!
    ; If TRON or ON ERROR GOTO was seen, emit 5-byte line hook (CALL RT_LINE_HOOK / DW linenum)
    LDA C_HOOKS_ON
    ORA A
    JZ .NO_HOOK
    LXI H, R_RT_LINE_HOOK
    CALL EMIT_CALL
    LHLD C_CUR_LINENUM
    CALL EMIT_W
.NO_HOOK:
    POP H
.NO_NUM:
    LXI D, C_TOK_LINE
    CALL TOKENIZE_LINE
    LXI H, C_TOK_LINE
    SHLD C_TXTPTR
    JMP CG_STMT_LIST

C_HOOKS_ON: DB 0

; ----------------------------------------------------------------------------
; Streaming CP/M Sector Read / Write Helpers
; ----------------------------------------------------------------------------
SRC_GETCH:
    PUSH H
    PUSH D
    PUSH B
    LDA SRC_POS
    CPI 128
    JC .HAVE
    LXI D, SRC_DMA
    MVI C, BDOS_SETDMA
    CALL RT_BDOS
    LXI D, SRC_FCB
    MVI C, BDOS_READSEQ
    CALL RT_BDOS
    ORA A
    JNZ .EOF
    XRA A
    STA SRC_POS
.HAVE:
    MOV E, A
    MVI D, 0
    INR A
    STA SRC_POS
    LXI H, SRC_DMA
    DAD D
    MOV A, M
    POP B
    POP D
    POP H
    ORA A
    RET
.EOF:
    POP B
    POP D
    POP H
    STC
    RET

OUT_WRITE_BLOCK:
    ; Write BC bytes from (HL) to OUT_FCB
    MOV A, B
    ORA C
    RZ
.L:
    MOV A, M
    CALL OUT_PUTCH
    INX H
    DCX B
    MOV A, B
    ORA C
    JNZ .L
    RET

OUT_PUTCH:
    PUSH H
    PUSH D
    PUSH B
    MOV C, A
    LDA OUT_POS
    MOV E, A
    MVI D, 0
    LXI H, OUT_DMA
    DAD D
    MOV M, C
    INR A
    STA OUT_POS
    CPI 128
    JC .DONE
    LXI D, OUT_DMA
    MVI C, BDOS_SETDMA
    CALL RT_BDOS
    LXI D, OUT_FCB
    MVI C, BDOS_WRITESEQ
    CALL RT_BDOS
    ORA A
    JNZ .ERR
    XRA A
    STA OUT_POS
.DONE:
    POP B
    POP D
    POP H
    RET
.ERR:
    LXI H, M_WR_ERR
    CALL RT_PUTS_Z
    JMP RT_WBOOT

OUT_FLUSH:
    LDA OUT_POS
    ORA A
    RZ
.PAD:
    XRA A
    CALL OUT_PUTCH
    LDA OUT_POS
    ORA A
    JNZ .PAD
    RET

C_GRT_REM:   DW 0
C_GRT_FIRST: DB 0

; --- Compiler BSS Tables & Dynamic Code Buffer (allocated in RAM above GBASC.COM!) ---
; GRT.BIN is streamed from disk at link time, keeping GBASC.COM ~16 KB with ~17+ KB code RAM!
GBASC_BSS:
C_SYM_TBL       EQU GBASC_BSS
C_LINE_TBL      EQU C_SYM_TBL + (C_MAX_SYMS * C_SYM_SZ)
C_LFIX_TBL      EQU C_LINE_TBL + (C_MAX_LINES * 4)
C_VFIX_TBL      EQU C_LFIX_TBL + (C_MAX_LFIX * 4)
C_DATA_BUF      EQU C_VFIX_TBL + (C_MAX_VFIX * 2)
C_STR_TBL       EQU C_DATA_BUF + C_MAX_DATA
C_CODE_BUF      EQU C_STR_TBL + 260
        END
