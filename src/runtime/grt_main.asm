; ============================================================================
; GRAFBAS Standalone Compiled Runtime Library (GRT.BIN)
; Loaded at 0100H at the beginning of every .COM produced by GBASC.COM.
; Compiled native 8080 user code starts immediately at RT_END!
; ============================================================================

        ORG 0100H
        JMP RT_STARTUP          ; 0100H..0102H

; --- Header Metadata patched by GBASC.COM at 0103H..010CH ---
RT_HDR_VAR_START: DW RT_END_MARKER ; 0103H: start address of static variables
RT_HDR_VAR_SIZE:  DW 0             ; 0105H: byte count of static variables to zero
RT_HDR_DATA_PTR:  DW 0             ; 0107H: start of compiled DATA table (0 if none)
RT_HDR_MAIN:      DW RT_END_MARKER ; 0109H: entry point of compiled user code
RT_HDR_STR_TBL:   DW 0             ; 010BH: start of string var/array GC table (0 if none)

        INCLUDE "equ.inc"
        INCLUDE "grt_b1_addrs.inc"
        INCLUDE "cpm_io.asm"
        INCLUDE "int16.asm"
        INCLUDE "float32_regs.asm"
        INCLUDE "strings.asm"
        INCLUDE "sound.asm"
        INCLUDE "vram_gfx.asm"

RT_FIO_TOTAL_SZ EQU 528
FERR_FC         EQU 5
FERR_FM         EQU 54
FERR_BR         EQU 63

; --- Runtime Heap & DATA State ---
RT_HEAP_PTR:    DW 0            ; Upper TPA dynamic array allocation pointer
RT_LO_HEAP_PTR: DW 0            ; 256 kB reclaimed Bank-1 low heap pointer (0 on 64 kB)
RT_LO_HEAP_END: DW 0            ; 256 kB reclaimed Bank-1 low heap limit (0 on 64 kB)
RT_DATA_CUR:    DW 0            ; Current compiled DATA pointer
RT_INBUF        EQU CPM_DMA     ; Reuse CP/M 0080H..00FFH (saves 130 B in GRT.BIN!)
RT_IN_LINE      EQU RT_INBUF + 2 ; Aliases BDOS 10 text buffer

; ----------------------------------------------------------------------------
; RT_STARTUP: Initialize stack, optional 256 kB self-relocator, string pool,
; zero static vars, and run compiled user code!
; ----------------------------------------------------------------------------
RT_STARTUP:
    LHLD CPM_BDOS_ADDR
    SPHL                        ; SP = exact top of TPA (e.g. A000H..B000H under MIKROS)
    SHLD RT_ERR_SP
    XRA A
    STA RT_BANK_CUR
    LXI H, 0
    SHLD RT_LO_HEAP_PTR
    SHLD RT_LO_HEAP_END

    ; --- Optional PMD 85-3 256 kB RAM self-relocator (backwards compatible w/ 64 kB!) ---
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
    ; Copy GRT_B1_BASE..GRT_B1_END into PG04 (C000H..)
    MVI A, BSR_ALLRAM_ON
    OUT PPI_CTRL
    MVI A, 34H
    OUT PMD_RAM256_PORT
    LXI H, GRT_B1_BASE
    LXI D, 0C000H
    LXI B, GRT_B1_END - GRT_B1_BASE
.CP_B1:
    MOV A, B
    ORA C
    JZ .CP_DONE
    MOV A, M
    STAX D
    INX H
    INX D
    DCX B
    JMP .CP_B1
.CP_DONE:
    ; Apply compact PRL delta relocation table inside PG04
    LXI D, GRT_RELOC_TBL
    LXI H, 0BFFFH               ; 0C000H - 1 so delta=1 patches 0C000H
.REL_L:
    LDAX D
    INX D
    ORA A
    JZ .REL_DONE
    CPI 255
    JZ .REL_SKIP
    MOV C, A
    MVI B, 0
    DAD B
    PUSH D
    LXI B, 0C000H - GRT_B1_BASE
    MOV A, M
    ADD C
    MOV M, A
    INX H
    MOV A, M
    ADC B
    MOV M, A
    DCX H
    POP D
    JMP .REL_L
.REL_SKIP:
    LXI B, 254
    DAD B
    JMP .REL_L
.REL_DONE:
    MVI A, 33H
    OUT PMD_RAM256_PORT
    MVI A, BSR_ROM_ON
    OUT PPI_CTRL
    ; Patch all GRT_B1_STUBS: JMP -> CALL GRT_BANK_TRAMP
    LXI H, GRT_B1_STUBS
    MVI B, GRT_B1_STUB_COUNT
.PAT_L:
    MVI M, 0CDH                 ; CALL opcode
    INX H
    MVI M, LOW(GRT_BANK_TRAMP)
    INX H
    MVI M, HIGH(GRT_BANK_TRAMP)
    INX H
    INX H                       ; Skip DW B1_PG04_*
    INX H
    DCR B
    JNZ .PAT_L
    ; Reclaim GRT_B1_BASE..RT_END_MARKER (~7.8 kB!) into RT_LO_HEAP!
    LXI H, GRT_B1_BASE
    SHLD RT_LO_HEAP_PTR
    LXI H, RT_END_MARKER
    SHLD RT_LO_HEAP_END
.NO_256K:
    ; Reserve 256 bytes for stack + 528 bytes for CP/M file slots (#1..#3)
    LHLD RT_ERR_SP
    LXI D, -(0100H + RT_FIO_TOTAL_SZ)
    DAD D
    CALL RT_FIO_INIT            ; Preserves HL (= STR_TOP!)
    PUSH H                      ; Save STR_TOP
    ; Route RT_PUTCH file output through GRT_RES stubs (bank-safe on 256 kB!)
    LXI H, RT_FIO_OUT_CH
    SHLD RT_FIO_OUT_PTR
    LXI H, RT_FIO_GET_COL
    SHLD RT_FIO_COL_PTR
    XRA A
    STA RT_OPT_BASE
    STA RT_TRACE_ON
    STA RT_OUT_DEV
    STA RT_IN_ERR_TRAP
    STA RT_NULL_CNT
    LXI H, 0
    SHLD RT_ERR_TRAP_ADDR
    SHLD RT_LAST_ERR
    SHLD RT_LAST_ERL
    SHLD RT_CUR_LINE
    CALL RT_RESET_USR
    ; Zero static variable region [RT_HDR_VAR_START .. +RT_HDR_VAR_SIZE)
    LHLD RT_HDR_VAR_START
    XCHG
    LHLD RT_HDR_VAR_SIZE
    MOV B, H
    MOV C, L
    XCHG                        ; HL = var_start, BC = var_size
.ZLOOP:
    MOV A, B
    ORA C
    JZ .ZDONE
    MVI M, 0
    INX H
    DCX B
    JMP .ZLOOP
.ZDONE:
    SHLD RT_HEAP_PTR            ; Dynamic arrays grow upward from here
    LXI D, 64
    DAD D
    XCHG                        ; DE = STR_LIMIT
    POP H                       ; HL = STR_TOP
    CALL RT_STR_INIT
    LXI H, RT_ENUM_STRS
    SHLD STR_ENUM_PTR
    ; Initialize DATA cursor
    LHLD RT_HDR_DATA_PTR
    SHLD RT_DATA_CUR
    ; Call compiled user main code (if it returns, close files & exit to CP/M!)
    LHLD RT_HDR_MAIN
    LXI D, RT_END_PROG
    PUSH D
    PCHL

; ----------------------------------------------------------------------------
; RT_END_PROG: Compiled END / STOP -> close open files & warm boot to MIKROS 2.2
; ----------------------------------------------------------------------------
RT_END_PROG:
    CALL RT_FIO_CLOSE_ALL
    CALL RT_RESTORE_CUR
    JMP RT_WBOOT

; ----------------------------------------------------------------------------
; RT_ERR_STOP: Print "?RT Error" and exit to CP/M
; ----------------------------------------------------------------------------
RT_ERR_STOP:
    CALL GRT_BANK_RESTORE_BASE
    LXI H, .MSG
    CALL RT_PUTS_Z
    JMP RT_WBOOT
.MSG: DB "?RT Error", CH_CR, CH_LF, 0

; ----------------------------------------------------------------------------
; Inline literal loaders (zero constant-pool relocation needed!)
; ----------------------------------------------------------------------------

; RT_FLDF_IMM: Load 4-byte MBF32 immediately following CALL into FAC, return +4
RT_FLDF_IMM:
    POP H                       ; HL -> 4 inline bytes
    LXI D, FAC
    CALL RT_FMOV4               ; Copies 4 bytes, advances HL by 3 -> INX H once!
    INX H
    PCHL

; RT_SLIT_IMM: Create temp string descriptor for inline [len(1B), bytes...] after CALL
; Returns: HL = string descriptor pointer!
RT_SLIT_IMM:
    POP H                       ; HL -> len byte
    MOV A, M                    ; A = len
    INX H                       ; HL -> string chars
    PUSH H                      ; Save start of chars
    MOV E, A
    MVI D, 0
    DAD D                       ; HL = return address (after chars!)
    XTHL                        ; Stack = return addr, HL = chars start
    JMP RT_SMK_LIT              ; Sets HL = desc and RETs to return addr!

; ----------------------------------------------------------------------------
; Compiled PRINT helpers
; ----------------------------------------------------------------------------
RT_PR_INT:
    ; Print signed int16 in HL (with leading space if >=0 and trailing space)
    LXI D, STR_NUMBUF
    MVI A, 1
    CALL RT_ITOA
    XCHG
    CALL RT_PUTS_Z
    MVI A, ' '
    JMP RT_PUTCH

RT_PR_FLT:
    ; Print MBF32 in FAC (with trailing space)
    LXI D, STR_NUMBUF
    CALL RT_FTOA
    XCHG
    CALL RT_PUTS_Z
    MVI A, ' '
    JMP RT_PUTCH

RT_PR_STR:
    ; Print string descriptor in HL
    JMP RT_SPRINT

RT_PR_ZONE:
    JMP RT_CON_ZONE

RT_PR_TAB:
    ; HL = target col
    MOV C, L
    CALL RT_GET_COL
    CMP C
    JC .PAD
    RZ
    CALL RT_CRLF
    XRA A
.PAD:
    MOV B, A
    MOV A, C
    SUB B
    RZ
    MOV C, A
.SL:
    MVI A, ' '
    CALL RT_PUTCH
    DCR C
    JNZ .SL
    RET

RT_PR_SPC:
    ; HL = count of spaces
    MOV A, L
    ORA A
    RZ
    MOV C, A
.SL:
    MVI A, ' '
    CALL RT_PUTCH
    DCR C
    JNZ .SL
    RET

; ----------------------------------------------------------------------------
; Compiled INPUT helpers
; ----------------------------------------------------------------------------
RT_IN_PROMPT:
    ; Print "? " and read line into RT_IN_LINE
    MVI A, '?'
    CALL RT_PUTCH
    MVI A, ' '
    CALL RT_PUTCH
RT_IN_READLINE:
    LXI H, RT_IN_LINE
    CALL RT_READLINE
    LXI H, RT_IN_LINE
    SHLD .IPOS
    RET
.IPOS: DW RT_IN_LINE

RT_IN_GET_INT:
    CALL RT_IN_GET_FLT
    JMP RT_FTOI

RT_IN_GET_FLT:
    LHLD RT_IN_READLINE.IPOS
.SP:
    MOV A, M
    CPI ' '
    JNZ .GO
    INX H
    JMP .SP
.GO:
    CALL RT_ATOF
    MOV A, M
    CPI ','
    JNZ .ST
    INX H
.ST:
    SHLD RT_IN_READLINE.IPOS
    RET

RT_IN_GET_STR:
    LHLD RT_IN_READLINE.IPOS
    PUSH H
    MVI B, 0
.SL:
    MOV A, M
    ORA A
    JZ .DN
    CPI ','
    JZ .DN
    INX H
    INR B
    JMP .SL
.DN:
    MOV A, M
    CPI ','
    JNZ .ST
    INX H
.ST:
    SHLD RT_IN_READLINE.IPOS
    POP H
    MOV A, B
    CALL RT_SMK_LIT
    JMP RT_SCOPY

; ----------------------------------------------------------------------------
; Compiled String Assignment & Helper Wrappers
; ----------------------------------------------------------------------------
; RT_STR_STORE: Copy temp string desc in HL into variable 4-byte slot at (DE)
RT_STR_STORE:
    PUSH D
    CALL RT_SCOPY
    JC RT_ERR_STOP
    POP D
    JMP RT_FMOV4

; RT_STR_LEN: HL = desc -> HL = len
RT_STR_LEN:
    MOV L, M
    MVI H, 0
    RET

; RT_STR_ASC: HL = desc -> HL = first byte
RT_STR_ASC:
    MOV A, M
    ORA A
    JZ .Z
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    LDAX D
    MOV L, A
    MVI H, 0
    RET
.Z:
    LXI H, 0
    RET

; RT_STR_INT: STR$(int16 HL) -> desc in HL
RT_STR_INT:
    LXI D, STR_NUMBUF
    MVI A, 1
    CALL RT_ITOA
    XCHG
    MOV A, C
    CALL RT_SMK_LIT
    JMP RT_SCOPY

; RT_STR_FLT: STR$(FAC) -> desc in HL
RT_STR_FLT:
    LXI D, STR_NUMBUF
    CALL RT_FTOA
    XCHG
    MOV A, C
    CALL RT_SMK_LIT
    JMP RT_SCOPY

; RT_STR_HEX: HEX$(HL) -> desc in HL
RT_STR_HEX:
    LXI D, STR_NUMBUF
    CALL RT_IHEX
    LXI H, STR_NUMBUF
    MVI A, 4
    CALL RT_SMK_LIT
    JMP RT_SCOPY

; RT_STR_VAL: VAL(desc HL) -> FAC
RT_STR_VAL:
    MOV B, M
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    LXI H, STR_NUMBUF
    MOV A, B
    CPI 23
    JC .OK
    MVI B, 23
.OK:
    MOV A, B
    ORA A
    JZ .Z
.L:
    LDAX D
    MOV M, A
    INX D
    INX H
    DCR B
    JNZ .L
.Z:
    MVI M, 0
    LXI H, STR_NUMBUF
    JMP RT_ATOF

; ----------------------------------------------------------------------------
; Compiled Comparison Helpers (return HL = FFFFH if true, 0000H if false)
; Bitmask in A: bit 0='<', bit 1='=', bit 2='>'
; ----------------------------------------------------------------------------
RT_ICOND:
    ; Compare DE vs HL (signed), mask in A -> HL = FFFFH or 0
    MOV B, A
    CALL RT_ICMP
    JMP RT_COND_FINISH

RT_FCOND:
    ; Compare FARG vs FAC, mask in A -> HL = FFFFH or 0
    PUSH PSW
    CALL RT_FCMP
    POP B                       ; B = mask
    JMP RT_COND_FINISH

RT_SCOND:
    ; Compare string (DE) vs (HL), mask in A -> HL = FFFFH or 0
    PUSH PSW
    CALL RT_SCMP
    POP B                       ; B = mask

RT_COND_FINISH:
    JZ .EQ
    JC .LT
    MVI A, 4
    JMP .TST
.EQ:
    MVI A, 2
    JMP .TST
.LT:
    MVI A, 1
.TST:
    ANA B
    LXI H, 0
    RZ
    LXI H, 0FFFFH
    RET

; ----------------------------------------------------------------------------
; Compiled Integer Bitwise & Math Helpers
; ----------------------------------------------------------------------------
RT_IAND:
    MOV A, E
    ANA L
    MOV L, A
    MOV A, D
    ANA H
    MOV H, A
    RET

RT_IOR:
    MOV A, E
    ORA L
    MOV L, A
    MOV A, D
    ORA H
    MOV H, A
    RET

RT_IXOR:
    MOV A, E
    XRA L
    MOV L, A
    MOV A, D
    XRA H
    MOV H, A
    RET

RT_INOT:
    MOV A, L
    CMA
    MOV L, A
    MOV A, H
    CMA
    MOV H, A
    RET

RT_IMOD:
    CALL RT_IDIV
    JC RT_ERR_STOP
    XCHG                        ; Return remainder in HL
    RET

RT_ISGN:
    MOV A, H
    ORA L
    RZ
    MOV A, H
    ORA A
    JM .N
    LXI H, 1
    RET
.N:
    LXI H, 0FFFFH
    RET

; ----------------------------------------------------------------------------
; Compiled Dynamic Array Support (1D and 2D arrays)
; Each array header (8 bytes in static var area):
;   +0..1: data_ptr (0 if not yet allocated!)
;   +2..3: dim2_count (1 for 1D, max2+1 for 2D)
;   +4   : elem_size (2 for INT, 4 for FLT/STR)
;   +5   : reserved
;   +6..7: end_ptr (data_ptr + total_bytes, for string array GC!)
; ----------------------------------------------------------------------------

; RT_ARR_DIM: Allocate array data at RT_HEAP_PTR.
; Input: HL = 8-byte array header ptr, DE = dim1_count, BC = dim2_count, A = elem_size (2 or 4)
RT_ARR_DIM:
    PUSH H                      ; Save hdr ptr
    PUSH PSW                    ; Save elem_size
    PUSH B                      ; Save dim2_count
    ; total_elems = DE * BC
    MOV H, B
    MOV L, C
    CALL RT_IMUL                ; HL = total_elems
    POP B                       ; BC = dim2_count
    POP PSW                     ; A = elem_size
    PUSH PSW
    PUSH B
    CPI 2
    JZ .SZ2
    DAD H                       ; *2
.SZ2:
    DAD H                       ; *2 -> HL = total_bytes
    ; Allocate from reclaimed 256 kB low heap (RT_LO_HEAP) first if it fits!
    XCHG                        ; DE = total_bytes
    LHLD RT_LO_HEAP_END
    MOV A, H
    ORA L
    JZ .ALLOC_HI
    LHLD RT_LO_HEAP_PTR
    PUSH H                      ; Save candidate lo_ptr
    DAD D                       ; HL = lo_ptr + total_bytes
    JC .LO_NO
    PUSH D                      ; Save total_bytes
    XCHG                        ; DE = new_lo_ptr
    LHLD RT_LO_HEAP_END
    MOV A, L
    SUB E
    MOV A, H
    SBB D
    POP D                       ; Restore total_bytes
    JC .LO_NO
    ; Fits in RT_LO_HEAP! Zero-fill [lo_ptr .. lo_ptr + total_bytes)
    POP H                       ; HL = lo_ptr
    PUSH H                      ; Save data_ptr
    MOV B, D
    MOV C, E
.ZLO:
    MOV A, B
    ORA C
    JZ .ZLO_D
    MVI M, 0
    INX H
    DCX B
    JMP .ZLO
.ZLO_D:
    SHLD RT_LO_HEAP_PTR
    SHLD .ARR_END_TMP
    JMP .ARR_HDR
.LO_NO:
    POP H                       ; Discard lo_ptr
.ALLOC_HI:
    ; Allocate from upper TPA RT_HEAP_PTR and zero-fill
    LHLD RT_HEAP_PTR
    PUSH H                      ; Save data_ptr
    MOV B, D
    MOV C, E                    ; BC = total_bytes
.ZL:
    MOV A, B
    ORA C
    JZ .ZD
    MVI M, 0
    INX H
    DCX B
    JMP .ZL
.ZD:
    SHLD RT_HEAP_PTR
    SHLD .ARR_END_TMP           ; Save end_ptr for hdr+6..7!
    LXI D, 64
    DAD D
    SHLD STR_LIMIT
.ARR_HDR:
    POP D                       ; DE = data_ptr
    POP B                       ; BC = dim2_count
    POP PSW                     ; A = elem_size
    POP H                       ; HL = hdr ptr
    MOV M, E
    INX H
    MOV M, D
    INX H
    MOV M, C
    INX H
    MOV M, B
    INX H
    MOV M, A
    INX H
    INX H
    XCHG
    LHLD .ARR_END_TMP
    XCHG                        ; DE = end_ptr, HL = hdr+6
    MOV M, E
    INX H
    MOV M, D
    RET
.ARR_END_TMP: DW 0

; RT_ARR_ELEM1: Compute 1D element address.
; Input: DE = 6-byte array hdr ptr, HL = idx1. Auto-dims (11) if data_ptr == 0!
; Returns: HL = element address.
RT_ARR_ELEM1:
    PUSH H                      ; Save idx1
    XCHG                        ; HL = hdr ptr
    MOV E, M
    INX H
    MOV D, M
    DCX H
    MOV A, D
    ORA E
    JNZ .HAVE
    ; Auto-dim 1D with 11 elements (elem_size already in hdr+4!)
    PUSH H
    LXI D, 4
    DAD D
    MOV A, M                    ; elem_size
    POP H
    LXI D, 11
    LXI B, 1
    PUSH H
    CALL RT_ARR_DIM
    POP H
    MOV E, M
    INX H
    MOV D, M
    DCX H
.HAVE:
    ; DE = data_ptr, HL = hdr ptr
    PUSH D
    LXI D, 4
    DAD D
    MOV B, M                    ; B = elem_size (2 or 4)
    POP D                       ; DE = data_ptr
    POP H                       ; HL = idx1
    LDA RT_OPT_BASE
    ORA A
    JZ .E1_NB
    DCX H
.E1_NB:
    MOV A, B
    CPI 2
    JZ .E2
    DAD H
.E2:
    DAD H
    DAD D                       ; HL = data_ptr + idx1 * elem_size
    RET

; RT_ARR_ELEM2: Compute 2D element address.
; Input: BC = 6-byte array hdr ptr, DE = idx1, HL = idx2. Auto-dims (11,11) if unallocated!
; Returns: HL = element address.
RT_ARR_ELEM2:
    PUSH H                      ; Save idx2
    PUSH D                      ; Save idx1
    MOV H, B
    MOV L, C                    ; HL = hdr ptr
    MOV E, M
    INX H
    MOV D, M
    DCX H
    MOV A, D
    ORA E
    JNZ .HAVE
    PUSH H
    LXI D, 4
    DAD D
    MOV A, M                    ; elem_size
    POP H
    LXI D, 11
    LXI B, 11
    PUSH H
    CALL RT_ARR_DIM
    POP H
    MOV E, M
    INX H
    MOV D, M
    DCX H
.HAVE:
    ; DE = data_ptr, HL = hdr ptr -> load dim2 at hdr+2, elem_size at hdr+4
    PUSH D                      ; Stack: idx2, idx1, data_ptr
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M                    ; DE = dim2
    INX H
    MOV A, M                    ; A = elem_size
    POP B                       ; BC = data_ptr
    POP H                       ; HL = idx1
    PUSH PSW                    ; Save elem_size
    PUSH B                      ; Save data_ptr
    LDA RT_OPT_BASE
    ORA A
    JZ .E2_NB1
    DCX H
.E2_NB1:
    CALL RT_IMUL                ; HL = (idx1-base) * dim2
    POP B                       ; BC = data_ptr
    POP PSW                     ; A = elem_size
    POP D                       ; DE = idx2
    PUSH PSW
    LDA RT_OPT_BASE
    ORA A
    JZ .E2_NB2
    DCX D
.E2_NB2:
    POP PSW
    DAD D                       ; HL = linear index
    CPI 2
    JZ .E2
    DAD H
.E2:
    DAD H
    DAD B                       ; HL = data_ptr + linear * elem_size
    RET

; ----------------------------------------------------------------------------
; Compiled Hardware / System / Graphics Helpers
; ----------------------------------------------------------------------------
RT_PEEK_BYTE:
    ; HL = addr -> HL = byte (AllRAM safe for E000H-FFFFH)
    MOV A, H
    CPI 0E0H
    JC .LO
    PUSH H
    CALL GFX_ENTER_VRAM
    POP H
    MOV L, M
    MVI H, 0
    PUSH H
    CALL GFX_LEAVE_VRAM
    POP H
    RET
.LO:
    MOV L, M
    MVI H, 0
    RET

RT_INP_PORT:
    ; L = port -> HL = value
    MOV A, L
    STA .P
    CALL .DO
    MOV L, A
    MVI H, 0
    RET
.DO: DB 0DBH
.P:  DB 0
     RET

RT_OUT_PORT:
    ; E = port, L = val
    MOV A, E
    STA .P
    MOV A, L
    JMP .DO
.DO: DB 0D3H
.P:  DB 0
     RET

RT_FRE_STR:
    CALL RT_STR_GC
RT_FRE_MEM:
    LHLD RT_HEAP_PTR
    XCHG
    LHLD STR_PTR
    XCHG                        ; DE = STR_PTR, HL = RT_HEAP_PTR
    CALL RT_ISUB                ; HL = upper free bytes
    PUSH H
    LHLD RT_LO_HEAP_PTR
    XCHG
    LHLD RT_LO_HEAP_END
    XCHG                        ; DE = RT_LO_HEAP_END, HL = RT_LO_HEAP_PTR
    CALL RT_ISUB                ; HL = reclaimed 256 kB low heap free bytes (0 on 64 kB)
    POP D
    DAD D
    RET

; ----------------------------------------------------------------------------
; RT_ENUM_STRS: String GC root enumerator for compiled .COM programs!
; Walks RT_HDR_STR_TBL: [scalar_addr(2)... 0000H, arr_hdr_addr(2)... 0000H]
; ----------------------------------------------------------------------------
RT_ENUM_STRS:
    SHLD .RE_CB
    LHLD RT_HDR_STR_TBL
    MOV A, H
    ORA L
    RZ
    ; 1. String scalars
.RE_SC:
    MOV E, M
    INX H
    MOV D, M
    INX H
    MOV A, D
    ORA E
    JZ .RE_AR
    PUSH H                      ; Save table ptr
    XCHG                        ; HL = scalar desc addr
    CALL .RE_CALL
    POP H
    JMP .RE_SC
    ; 2. String arrays (each entry is 8-byte array header addr)
.RE_AR:
    MOV E, M
    INX H
    MOV D, M
    INX H
    MOV A, D
    ORA E
    RZ
    PUSH H                      ; Save table ptr
    XCHG                        ; HL = array header
    MOV E, M
    INX H
    MOV D, M                    ; DE = data_ptr
    MOV A, D
    ORA E
    JZ .RE_AR_NX                ; Array not allocated yet
    LXI B, 5
    DAD B                       ; HL -> hdr+6 (end_ptr)
    MOV C, M
    INX H
    MOV B, M                    ; BC = end_ptr
    XCHG                        ; HL = cur element desc ptr
.RE_EL:
    MOV A, L
    CMP C
    JNZ .RE_DO_EL
    MOV A, H
    CMP B
    JZ .RE_AR_NX
.RE_DO_EL:
    PUSH B
    PUSH H
    CALL .RE_CALL
    POP H
    LXI D, 4
    DAD D
    POP B
    JMP .RE_EL
.RE_AR_NX:
    POP H
    JMP .RE_AR
.RE_CALL:
    XCHG                        ; DE = desc_ptr
    LHLD .RE_CB
    XCHG                        ; HL = desc_ptr, DE = callback
    PUSH D
    RET
.RE_CB: DW 0

RT_POS_COL:
    LDA RT_CON_COL
    MOV L, A
    MVI H, 0
    RET

RT_INKEY_STR:
    CALL RT_INKEY
    ORA A
    JZ .E
    JMP RT_SCHR
.E:
    XRA A
    LXI H, 0
    JMP RT_SMK_LIT

RT_LOCATE_XY:
    ; DE = row (1-based), HL = col (1-based)
    MOV A, E
    ORA A
    JZ .R0
    DCR A
.R0:
    CPI 32
    JC .ROK
    MVI A, 31
.ROK:
    STA RT_CON_ROW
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

RT_SCREEN_SET:
    MOV A, L
    ANI 01H
    STA RT_CON_MODE
    RET

; Compiled ON expr GOTO: HL = 1-based selector, inline [count(1B), addr1(2B), ...] after CALL!
RT_ON_GOTO:
    POP D                       ; DE -> [count, addr1, addr2, ...]
    LDAX D
    MOV B, A                    ; B = count
    INX D
    ; If HL < 1 or HL > count -> skip table and continue!
    MOV A, H
    ORA A
    JNZ .SKIP
    MOV A, L
    ORA A
    JZ .SKIP
    DCR A
    CMP B
    JNC .SKIP
    ; Target is at DE + A*2
    ADD A
    MOV L, A
    MVI H, 0
    DAD D
    MOV E, M
    INX H
    MOV D, M
    XCHG
    PCHL
.SKIP:
    ; Return past count*2 bytes
    MOV A, B
    ADD A
    MOV L, A
    MVI H, 0
    DAD D
    PCHL

; Compiled ON expr GOSUB: HL = 1-based selector, inline [count(1B), addr1(2B), ...]
RT_ON_GOSUB:
    POP D                       ; DE -> [count, addr1, ...]
    LDAX D
    MOV B, A
    INX D
    ; Compute return address = DE + count*2 and push it!
    MOV A, B
    ADD A
    PUSH H                      ; Save selector
    MOV L, A
    MVI H, 0
    DAD D
    XTHL                        ; Stack = return addr, HL = selector
    MOV A, H
    ORA A
    RNZ                         ; Out of range -> return to return addr!
    MOV A, L
    ORA A
    RZ
    DCR A
    CMP B
    RNC
    ADD A
    MOV L, A
    MVI H, 0
    DAD D
    MOV E, M
    INX H
    MOV D, M
    XCHG
    PCHL

; Compiled READ from packed DATA table:
; DATA format: [01H, 4B MBF32] for number, [02H, len(1B), chars...] for string, [00H] end!
RT_READ_FLT:
    LHLD RT_DATA_CUR
    MOV A, H
    ORA L
    JZ RT_ERR_STOP
    MOV A, M
    CPI 1
    JNZ RT_ERR_STOP
    INX H
    PUSH H
    CALL RT_FLDF
    POP H
    LXI D, 4
    DAD D
    SHLD RT_DATA_CUR
    RET

RT_READ_INT:
    CALL RT_READ_FLT
    JMP RT_FTOI

RT_READ_STR:
    LHLD RT_DATA_CUR
    MOV A, H
    ORA L
    JZ RT_ERR_STOP
    MOV A, M
    CPI 2
    JNZ RT_ERR_STOP
    INX H
    MOV A, M                    ; len
    INX H                       ; chars
    PUSH H
    PUSH PSW
    MOV E, A
    MVI D, 0
    DAD D
    SHLD RT_DATA_CUR
    POP PSW
    POP H
    CALL RT_SMK_LIT
    JMP RT_SCOPY

RT_RESTORE_ALL:
    LHLD RT_HDR_DATA_PTR
    SHLD RT_DATA_CUR
    RET

; Compiled FOR float check:
; Input: DE = var_slot (4B), HL = step_slot (4B), BC = limit_slot (4B).
; Increments var += step, compares with limit -> returns A=1 (NZ) to keep looping, A=0 (Z) to exit!
RT_FOR_FLT_NEXT:
    PUSH B                      ; Save limit_slot
    PUSH H                      ; Save step_slot
    PUSH D                      ; Save var_slot
    XCHG
    CALL RT_FLDF                ; FAC = var
    POP D
    POP H
    PUSH H                      ; Keep step_slot
    PUSH D                      ; Keep var_slot
    CALL RT_FLDA                ; FARG = step
    CALL RT_FADD                ; FAC = var + step
    POP H                       ; HL = var_slot
    CALL RT_FSTF                ; Store updated var
    POP H                       ; HL = step_slot
    INX H
    INX H
    MOV A, M                    ; step sign byte (bit 7)
    POP H                       ; HL = limit_slot
    PUSH PSW                    ; Save step sign
    CALL RT_FLDA                ; FARG = limit
    CALL RT_FCMP                ; Returns A = 0 (eq), 1 (lim>var), FFH (lim<var)
    MOV D, A                    ; Save cmp result in D
    POP B                       ; B = step sign byte (bit 7)
    MOV A, B
    ORA A
    JM .NEG
    ; step >= 0: continue while limit >= var (i.e. D != FFH)
    MOV A, D
    INR A                       ; 0 (Z=1) iff D == FFH (limit < var -> exit!)
    RET
.NEG:
    ; step < 0: continue while limit <= var (i.e. D != 1)
    MOV A, D
    DCR A                       ; 0 (Z=1) iff D == 1 (limit > var -> exit!)
    RET

; ============================================================================
; Extended MBASIC-80 Compiled Runtime Helpers
; ============================================================================

; Compiled WRITE helpers
RT_WR_INT:
    LXI D, STR_NUMBUF
    MVI A, 0
    CALL RT_ITOA
    XCHG
    JMP RT_PUTS_Z

RT_WR_FLT:
    LXI D, STR_NUMBUF
    CALL RT_FTOA
    XCHG
    MOV A, M
    CPI ' '
    JNZ RT_PUTS_Z
    INX H
    JMP RT_PUTS_Z

RT_WR_STR:
    PUSH H
    MVI A, '"'
    CALL RT_PUTCH
    POP H
    CALL RT_SPRINT
    MVI A, '"'
    JMP RT_PUTCH

RT_WR_COMMA:
    MVI A, ','
    JMP RT_PUTCH

; Compiled PRINT USING / LPRINT USING item wrappers
RT_USING_START:
    CALL RT_USING_INIT
    RC                          ; Caller/wrapper traps error
    RET

RT_USING_ITEM_INT:
    PUSH H
    CALL RT_USING_SCAN
    JC .UI_ERR
    CPI 2
    JNZ .UI_ERR
    POP H
    CALL RT_ITOF
    JMP RT_USING_NUM
.UI_ERR:
    POP H
    MVI A, 5
    JMP RT_RAISE_ERR

RT_USING_ITEM_FLT:
    CALL RT_USING_SCAN
    JC .UF_ERR
    CPI 2
    JNZ .UF_ERR
    JMP RT_USING_NUM
.UF_ERR:
    MVI A, 5
    JMP RT_RAISE_ERR

RT_USING_ITEM_STR:
    PUSH H
    CALL RT_USING_SCAN
    JC .US_ERR
    CPI 1
    JNZ .US_ERR
    POP H
    JMP RT_USING_STR
.US_ERR:
    POP H
    MVI A, 13
    JMP RT_RAISE_ERR

; Compiled OCT$(int HL) -> string desc HL
RT_STR_OCT:
    LXI D, STR_NUMBUF
    CALL RT_IOCT
    XCHG
    MOV A, C
    CALL RT_SMK_LIT
    JMP RT_SCOPY

; Compiled LPOS(dummy) -> HL
RT_LPOS_FN:
    LDA RT_LPT_COL
    MOV L, A
    MVI H, 0
    RET

; Compiled INPUT$(n in HL) -> desc HL
RT_INPUT_S_FN:
    MOV A, H
    ORA A
    JNZ .IS_ERR
    MOV A, L
    CALL RT_SINPUT
    JNC .IS_OK
    MVI A, 14
    JMP RT_RAISE_ERR
.IS_OK:
    RET
.IS_ERR:
    MVI A, 5
    JMP RT_RAISE_ERR

; Compiled CVI / CVS wrappers (raise FC error if too short)
RT_CVI_CHK:
    CALL RT_CVI
    RNC
    MVI A, 5
    JMP RT_RAISE_ERR

RT_CVS_CHK:
    CALL RT_CVS
    RNC
    MVI A, 5
    JMP RT_RAISE_ERR

; Compiled MID$=, LSET, RSET wrappers
RT_MID_ASSIGN_CHK:
    CALL RT_MID_ASSIGN
    RNC
    MVI A, 5
    JMP RT_RAISE_ERR

RT_LSET_CHK:
    CALL RT_LSET
    RNC
    MVI A, 14
    JMP RT_RAISE_ERR

RT_RSET_CHK:
    CALL RT_RSET
    RNC
    MVI A, 14
    JMP RT_RAISE_ERR

; Compiled WIDTH wrapper: A = 0(CON)/1(LPT), HL = width
RT_SET_WIDTH_CHK:
    CALL RT_SET_WIDTH
    RNC
    MVI A, 5
    JMP RT_RAISE_ERR

; Compiled OPTION BASE wrapper: HL = 0 or 1
RT_SET_OPT_BASE:
    MOV A, H
    ORA A
    JNZ .OB_ERR
    MOV A, L
    CPI 2
    JNC .OB_ERR
    STA RT_OPT_BASE
    RET
.OB_ERR:
    MVI A, 5
    JMP RT_RAISE_ERR

; Compiled WAIT: C = port, D = mask, E = xor
RT_WAIT_PORT:
    MOV A, C
    STA .WP_P
.WP_L:
    DB 0DBH
.WP_P: DB 0
    XRA E
    ANA D
    JZ .WP_L
    RET

; Compiled DEF USR[A] = HL
RT_DEF_USR_SET:
    ADD A
    MOV E, A
    MVI D, 0
    XCHG                        ; DE = addr, HL = 2*d
    LXI B, RT_USR_TBL
    DAD B
    MOV M, E
    INX H
    MOV M, D
    RET

; Compiled USR[A](x): A = 0..9; for INT: HL=val; for FLT: FAC=val; for STR: HL=desc
RT_USR_INT_SLOT: DW 0

RT_USR_CALL_INT:
    SHLD RT_USR_INT_SLOT
    CALL RT_USR_LOOKUP
    MVI A, 2
    LHLD RT_USR_INT_SLOT
    XCHG
    LXI H, RT_USR_INT_SLOT
    CALL RT_USR_GO
    LHLD RT_USR_INT_SLOT
    RET

RT_USR_CALL_FLT:
    CALL RT_USR_LOOKUP
    MVI A, 4
    LXI H, FAC
    JMP RT_USR_GO

RT_USR_CALL_STR:
    PUSH H
    CALL RT_USR_LOOKUP
    POP D
    MVI A, 3
    CALL RT_USR_GO
    XCHG
    RET

RT_USR_LOOKUP:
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
    JZ .USR_ERR
    XCHG
    SHLD RT_USR_TGT
    RET
.USR_ERR:
    MVI A, 5
    JMP RT_RAISE_ERR
RT_USR_GO:
    DB 0C3H
RT_USR_TGT: DW 0

; Compiled CALL var(args...): HL = target addr, A = arg_count, RT_CALL_ARGS filled
RT_CALL_SUB:
    SHLD .CS_TGT
    ORA A
    JZ .CS_GO
    CPI 4
    JC .CS_LE3
    LXI B, RT_CALL_ARGS + 4
    JMP .CS_LD12
.CS_LE3:
    CPI 3
    JC .CS_LD12
    LHLD RT_CALL_ARGS + 4
    MOV B, H
    MOV C, L
.CS_LD12:
    LHLD RT_CALL_ARGS + 2
    XCHG
    LHLD RT_CALL_ARGS
.CS_GO:
    DB 0C3H
.CS_TGT: DW 0

; --- Compiled Line Hook (TRON + ERL + RESUME PC) & Error Trapping ---
RT_ERR_SP:        DW 0
RT_ERR_TRAP_ADDR: DW 0
RT_IN_ERR_TRAP:   DB 0
RT_CUR_LINE:      DW 0
RT_LAST_ERR:      DW 0
RT_LAST_ERL:      DW 0
RT_RESUME_PC:     DW 0
RT_RESUME_NEXT:   DW 0

; Called at line start when C_NEED_HOOKS != 0:
;   CALL R_RT_LINE_HOOK
;   DW linenum
RT_LINE_HOOK:
    POP H                       ; HL -> inline linenum word
    MOV E, M
    INX H
    MOV D, M
    INX H                       ; HL = start of line code!
    SHLD RT_RESUME_PC
    XCHG
    SHLD RT_CUR_LINE
    LDA RT_TRACE_ON
    ORA A
    JZ .LH_RET
    PUSH D
    MVI A, '['
    CALL RT_PUTCH
    LHLD RT_CUR_LINE
    LXI D, STR_NUMBUF
    MVI A, 0
    CALL RT_ITOA
    XCHG
    CALL RT_PUTS_Z
    MVI A, ']'
    CALL RT_PUTCH
    POP D
.LH_RET:
    XCHG
    PCHL

; Compiled ON ERROR GOTO addr (HL = 0 disables; if inside trap, re-raises!)
RT_ON_ERR_SET:
    SHLD RT_ERR_TRAP_ADDR
    MOV A, H
    ORA L
    RNZ
    LDA RT_IN_ERR_TRAP
    ORA A
    RZ
    JMP RT_ERR_ABORT

; Compiled ERROR n (HL = 1..254)
RT_ERROR_STMT:
    MOV A, H
    ORA A
    JNZ .ES_FC
    MOV A, L
    ORA A
    JZ .ES_FC
    CPI 255
    JZ .ES_FC
    JMP RT_RAISE_ERR            ; Return address on stack becomes RT_RESUME_NEXT!
.ES_FC:
    MVI A, 5
    JMP RT_RAISE_ERR

; Raise runtime error code A (1..254); top-of-stack return addr -> RT_RESUME_NEXT
RT_RAISE_ERR:
    CALL GRT_BANK_RESTORE_BASE
    MOV B, A
    POP H
    SHLD RT_RESUME_NEXT
    XRA A
    STA RT_OUT_DEV
    MOV L, B
    MVI H, 0
    SHLD RT_LAST_ERR
    LHLD RT_CUR_LINE
    SHLD RT_LAST_ERL
    LDA RT_IN_ERR_TRAP
    ORA A
    JNZ RT_ERR_ABORT
    LHLD RT_ERR_TRAP_ADDR
    MOV A, H
    ORA L
    JZ RT_ERR_ABORT
    MVI A, 1
    STA RT_IN_ERR_TRAP
    LHLD RT_ERR_SP
    SPHL
    LHLD RT_ERR_TRAP_ADDR
    PCHL

RT_ERR_ABORT:
    XRA A
    STA RT_OUT_DEV
    STA RT_IN_ERR_TRAP
    CALL RT_FIO_CLOSE_ALL
    JMP RT_ERR_STOP

; Compiled NULL n (HL = 0..255)
RT_SET_NULL:
    MOV A, H
    ORA A
    JNZ .SN_ERR
    MOV A, L
    STA RT_NULL_CNT
    RET
.SN_ERR:
    MVI A, 5
    JMP RT_RAISE_ERR

; Compiled NAME old$ AS new$ (DE = old desc, HL = new desc)
RT_NAME_CHK:
    CALL RT_CPM_RENAME
    RNC
    MVI A, 53
    JMP RT_RAISE_ERR

; Read entire RT_IN_LINE as string (without stopping on commas) for LINE INPUT -> desc in HL
RT_IN_GET_LINE:
    LXI H, RT_IN_LINE
    MVI B, 0
.IGL:
    MOV A, M
    ORA A
    JZ .IGD
    INX H
    INR B
    JMP .IGL
.IGD:
    LXI H, RT_IN_LINE
    MOV A, B
    CALL RT_SMK_LIT
    JMP RT_SCOPY

; Swap 2 bytes (RT_SWAP2) or 4 bytes (RT_SWAP4) between (DE) and (HL)
RT_SWAP2:
    MVI B, 2
    JMP RT_SWAP_N
RT_SWAP4:
    MVI B, 4
RT_SWAP_N:
    LDAX D
    MOV C, M
    MOV M, A
    MOV A, C
    STAX D
    INX D
    INX H
    DCR B
    JNZ RT_SWAP_N
    RET

; Compiled RESUME: A=0 -> RT_RESUME_PC, A=1 -> RT_RESUME_NEXT, A=2 -> HL target
RT_RESUME_DO:
    MOV B, A
    LDA RT_IN_ERR_TRAP
    ORA A
    JZ .RD_RE
    XRA A
    STA RT_IN_ERR_TRAP
    MOV A, B
    ORA A
    JZ .RD_SAME
    CPI 1
    JZ .RD_NEXT
    ; A == 2: HL = target address
    PCHL
.RD_SAME:
    LHLD RT_RESUME_PC
    PCHL
.RD_NEXT:
    LHLD RT_RESUME_NEXT
    PCHL
.RD_RE:
    MVI A, 20
    JMP RT_RAISE_ERR

; ----------------------------------------------------------------------------
; Compiled Disk Data File I/O Wrappers (checked -> RT_RAISE_ERR on CY=1)
; ----------------------------------------------------------------------------

; RT_FIO_MODE_CHAR: Extract first byte of mode$ desc in HL -> L (raises FM if empty)
RT_FIO_MODE_CHAR:
    MOV A, M
    ORA A
    JZ .MC_FM
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    LDAX D
    MOV L, A
    MVI H, 0
    RET
.MC_FM:
    MVI A, FERR_FM
    JMP RT_RAISE_ERR

; RT_FIO_OPEN_CHK:
;   Stack before CALL: [mode_ch (first)], [filenum], [filename$ desc (top)]
;   HL = reclen (1..128)
RT_FIO_OPEN_CHK:
    MOV A, H
    ORA A
    JNZ .O_FC
    MOV A, L
    ORA A
    JZ .O_FC
    CPI 129
    JNC .O_FC
    STA .O_RLEN
    POP H
    SHLD .O_RET                 ; Return address
    POP D                       ; DE = filename desc
    POP H
    SHLD .O_FNUM                ; filenum
    POP B                       ; C = mode char
    MOV A, C                    ; A = mode char
    LHLD .O_FNUM                ; HL = filenum
    PUSH PSW
    LDA .O_RLEN
    MOV C, A                    ; C = reclen
    POP PSW                     ; A = mode char, DE = filename desc
    CALL RT_FIO_OPEN
    JC .O_ERR
    LHLD .O_RET
    PCHL
.O_ERR:
    LHLD .O_RET
    PUSH H                      ; Push caller return addr for RT_RESUME_NEXT!
    JMP RT_RAISE_ERR
.O_FC:
    MVI A, FERR_FC
    JMP RT_RAISE_ERR
.O_RET:  DW 0
.O_FNUM: DW 0
.O_RLEN: DB 128

RT_FIO_CLOSE_CHK:
    CALL RT_FIO_CLOSE
    RNC
    JMP RT_RAISE_ERR

RT_FIO_SETOUT_CHK:
    CALL RT_FIO_SET_OUT
    RNC
    JMP RT_RAISE_ERR

RT_FIO_ENDOUT_CHK:
    CALL RT_FIO_END_OUT
    RNC
    JMP RT_RAISE_ERR

RT_FIO_PREPIN_CHK:
    CALL RT_FIO_PREP_IN
    RNC
    JMP RT_RAISE_ERR

RT_FIO_IN_INT:
    CALL RT_FIO_INPUT_NUM
    JC RT_RAISE_ERR
    JMP RT_FTOI

RT_FIO_IN_FLT:
    CALL RT_FIO_INPUT_NUM
    RNC
    JMP RT_RAISE_ERR

RT_FIO_IN_STR:
    CALL RT_FIO_INPUT_STR
    RNC
    JMP RT_RAISE_ERR

RT_FIO_LINE_IN:
    CALL RT_FIO_LINE_INPUT
    RNC
    JMP RT_RAISE_ERR

; RT_FIO_INPS_CHK: DE = count (0..255), HL = filenum -> HL = string desc
RT_FIO_INPS_CHK:
    MOV A, D
    ORA A
    JNZ .IC_FC
    MOV B, E
    CALL RT_FIO_INPUT_S
    RNC
    JMP RT_RAISE_ERR
.IC_FC:
    MVI A, FERR_FC
    JMP RT_RAISE_ERR

RT_FIO_EOF_CHK:
    CALL RT_FIO_EOF
    RNC
    JMP RT_RAISE_ERR

RT_FIO_LOC_CHK:
    CALL RT_FIO_LOC
    RNC
    JMP RT_RAISE_ERR

RT_FIO_LOF_CHK:
    CALL RT_FIO_LOF
    RNC
    JMP RT_RAISE_ERR

RT_FIO_FSTART_CHK:
    CALL RT_FIO_FIELD_START
    RNC
    JMP RT_RAISE_ERR

; RT_FIO_FBIND_CHK: DE = width (0..255), HL = string var slot ptr
RT_FIO_FBIND_CHK:
    MOV A, D
    ORA A
    JNZ .FB_FC
    MOV A, E
    XCHG                        ; DE = string var slot ptr
    CALL RT_FIO_FIELD_BIND
    RNC
    JMP RT_RAISE_ERR
.FB_FC:
    MVI A, FERR_FC
    JMP RT_RAISE_ERR

; RT_FIO_CHK_REC: Validate explicit 1-based record number in DE (> 0)
RT_FIO_CHK_REC:
    MOV A, D
    ORA A
    JM .CR_BR
    ORA E
    RNZ
.CR_BR:
    MVI A, FERR_BR
    JMP RT_RAISE_ERR

RT_FIO_GET_CHK:
    CALL RT_FIO_GET
    RNC
    JMP RT_RAISE_ERR

RT_FIO_PUT_CHK:
    CALL RT_FIO_PUT
    RNC
    JMP RT_RAISE_ERR

RT_FIO_KILL_CHK:
    CALL RT_FIO_KILL
    RNC
    JMP RT_RAISE_ERR

RT_RESET_ALL:
    CALL RT_FIO_CLOSE_ALL
    JMP RT_CPM_RESET

; RT_ARR_BASE: Return base data_ptr of array header HL (auto-dims 11 elems of size A if 0)
RT_ARR_BASE:
    MOV E, M
    INX H
    MOV D, M
    DCX H
    MOV C, A                    ; Save elem_size
    MOV A, D
    ORA E
    JNZ .AB_OK
    MOV A, C
    LXI D, 11
    LXI B, 1
    PUSH H
    CALL RT_ARR_DIM
    POP H
    MOV E, M
    INX H
    MOV D, M
.AB_OK:
    XCHG                        ; HL = data_ptr
    RET

; ----------------------------------------------------------------------------
; 256 kB RAM Expansion Bank Trampoline & 46 Bank-1 Entry Stubs (resident REG0)
; On stock 64 kB: stubs execute JMP directly into embedded GRT_B1_BASE code.
; On 256 kB: RT_STARTUP relocates GRT_B1 to PG04 (C000H) and patches each stub
; from JMP -> CALL GRT_BANK_TRAMP, freeing GRT_B1_BASE..RT_END_MARKER (~7.8 kB)!
; ----------------------------------------------------------------------------
GRT_BANK_RESTORE_BASE:
    PUSH PSW
    LDA RT_BANK_CUR
    ORA A
    JZ .BR_OK
    XRA A
    STA RT_BANK_CUR
    MVI A, 33H
    OUT PMD_RAM256_PORT
    MVI A, BSR_ROM_ON
    OUT PPI_CTRL
.BR_OK:
    POP PSW
    RET

GRT_BANK_TRAMP:
    XTHL                        ; HL = ptr to DW B1_PG04_*; [SP] = caller HL
    PUSH PSW
    MOV A, M
    STA .DO_TGT + 1
    INX H
    MOV A, M
    STA .DO_TGT + 2
    LDA RT_BANK_CUR
    ORA A
    JNZ .IN_BANK
    MVI A, 1
    STA RT_BANK_CUR
    MVI A, BSR_ALLRAM_ON
    OUT PPI_CTRL
    MVI A, 34H
    OUT PMD_RAM256_PORT
    POP PSW
    POP H
    CALL .DO_TGT
.BANK_RET:
    PUSH PSW
    XRA A
    STA RT_BANK_CUR
    MVI A, 33H
    OUT PMD_RAM256_PORT
    MVI A, BSR_ROM_ON
    OUT PPI_CTRL
    POP PSW
    RET
.IN_BANK:
    POP PSW
    POP H
.DO_TGT:
    JMP 0000H

GRT_B1_STUB_COUNT EQU 46
GRT_B1_STUBS:
RT_ITOF:            JMP B1_64K_RT_ITOF
                    DW  B1_PG04_RT_ITOF
RT_FTOI:            JMP B1_64K_RT_FTOI
                    DW  B1_PG04_RT_FTOI
RT_FADD:            JMP B1_64K_RT_FADD
                    DW  B1_PG04_RT_FADD
RT_FSUB:            JMP B1_64K_RT_FSUB
                    DW  B1_PG04_RT_FSUB
RT_FMUL:            JMP B1_64K_RT_FMUL
                    DW  B1_PG04_RT_FMUL
RT_FDIV:            JMP B1_64K_RT_FDIV
                    DW  B1_PG04_RT_FDIV
RT_FCMP:            JMP B1_64K_RT_FCMP
                    DW  B1_PG04_RT_FCMP
RT_FFLOOR:          JMP B1_64K_RT_FFLOOR
                    DW  B1_PG04_RT_FFLOOR
RT_FFIX:            JMP B1_64K_RT_FFIX
                    DW  B1_PG04_RT_FFIX
RT_ATOF:            JMP B1_64K_RT_ATOF
                    DW  B1_PG04_RT_ATOF
RT_FTOA:            JMP B1_64K_RT_FTOA
                    DW  B1_PG04_RT_FTOA
RT_FSQR:            JMP B1_64K_RT_FSQR
                    DW  B1_PG04_RT_FSQR
RT_FSIN:            JMP B1_64K_RT_FSIN
                    DW  B1_PG04_RT_FSIN
RT_FCOS:            JMP B1_64K_RT_FCOS
                    DW  B1_PG04_RT_FCOS
RT_FTAN:            JMP B1_64K_RT_FTAN
                    DW  B1_PG04_RT_FTAN
RT_FATN:            JMP B1_64K_RT_FATN
                    DW  B1_PG04_RT_FATN
RT_FLOG:            JMP B1_64K_RT_FLOG
                    DW  B1_PG04_RT_FLOG
RT_FEXP:            JMP B1_64K_RT_FEXP
                    DW  B1_PG04_RT_FEXP
RT_FPOW:            JMP B1_64K_RT_FPOW
                    DW  B1_PG04_RT_FPOW
RT_FRND:            JMP B1_64K_RT_FRND
                    DW  B1_PG04_RT_FRND
RT_FIO_INIT:        JMP B1_64K_RT_FIO_INIT
                    DW  B1_PG04_RT_FIO_INIT
RT_FIO_OPEN:        JMP B1_64K_RT_FIO_OPEN
                    DW  B1_PG04_RT_FIO_OPEN
RT_FIO_CLOSE:       JMP B1_64K_RT_FIO_CLOSE
                    DW  B1_PG04_RT_FIO_CLOSE
RT_FIO_CLOSE_ALL:   JMP B1_64K_RT_FIO_CLOSE_ALL
                    DW  B1_PG04_RT_FIO_CLOSE_ALL
RT_FIO_SET_OUT:     JMP B1_64K_RT_FIO_SET_OUT
                    DW  B1_PG04_RT_FIO_SET_OUT
RT_FIO_END_OUT:     JMP B1_64K_RT_FIO_END_OUT
                    DW  B1_PG04_RT_FIO_END_OUT
RT_FIO_PREP_IN:     JMP B1_64K_RT_FIO_PREP_IN
                    DW  B1_PG04_RT_FIO_PREP_IN
RT_FIO_INPUT_NUM:   JMP B1_64K_RT_FIO_INPUT_NUM
                    DW  B1_PG04_RT_FIO_INPUT_NUM
RT_FIO_INPUT_STR:   JMP B1_64K_RT_FIO_INPUT_STR
                    DW  B1_PG04_RT_FIO_INPUT_STR
RT_FIO_LINE_INPUT:  JMP B1_64K_RT_FIO_LINE_INPUT
                    DW  B1_PG04_RT_FIO_LINE_INPUT
RT_FIO_INPUT_S:     JMP B1_64K_RT_FIO_INPUT_S
                    DW  B1_PG04_RT_FIO_INPUT_S
RT_FIO_EOF:         JMP B1_64K_RT_FIO_EOF
                    DW  B1_PG04_RT_FIO_EOF
RT_FIO_LOC:         JMP B1_64K_RT_FIO_LOC
                    DW  B1_PG04_RT_FIO_LOC
RT_FIO_LOF:         JMP B1_64K_RT_FIO_LOF
                    DW  B1_PG04_RT_FIO_LOF
RT_FIO_FIELD_START: JMP B1_64K_RT_FIO_FIELD_START
                    DW  B1_PG04_RT_FIO_FIELD_START
RT_FIO_FIELD_BIND:  JMP B1_64K_RT_FIO_FIELD_BIND
                    DW  B1_PG04_RT_FIO_FIELD_BIND
RT_FIO_GET:         JMP B1_64K_RT_FIO_GET
                    DW  B1_PG04_RT_FIO_GET
RT_FIO_PUT:         JMP B1_64K_RT_FIO_PUT
                    DW  B1_PG04_RT_FIO_PUT
RT_FIO_KILL:        JMP B1_64K_RT_FIO_KILL
                    DW  B1_PG04_RT_FIO_KILL
RT_FIO_OUT_CH:      JMP B1_64K_RT_FIO_OUT_CH
                    DW  B1_PG04_RT_FIO_OUT_CH
RT_FIO_GET_COL:     JMP B1_64K_RT_FIO_GET_COL
                    DW  B1_PG04_RT_FIO_GET_COL
RT_USING_INIT:      JMP B1_64K_RT_USING_INIT
                    DW  B1_PG04_RT_USING_INIT
RT_USING_SCAN:      JMP B1_64K_RT_USING_SCAN
                    DW  B1_PG04_RT_USING_SCAN
RT_USING_NUM:       JMP B1_64K_RT_USING_NUM
                    DW  B1_PG04_RT_USING_NUM
RT_USING_STR:       JMP B1_64K_RT_USING_STR
                    DW  B1_PG04_RT_USING_STR
RT_USING_FLUSH:     JMP B1_64K_RT_USING_FLUSH
                    DW  B1_PG04_RT_USING_FLUSH

; Embedded 64 kB Bank-1 runtime + PRL delta relocation table (reclaimed on 256 kB!)
        INCLUDE "grt_b1_blob.inc"

RT_END_MARKER:
        END
