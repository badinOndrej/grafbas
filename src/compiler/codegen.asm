; ============================================================================
; GRAFBAS Native 8080 Code Generator, Symbol Table & Backpatch Linker
; ============================================================================

; --- Codegen Limits ---
C_MAX_SYMS      EQU 128
C_SYM_SZ        EQU 16          ; [name_len(1), flags_type(1), var_off(2), name(12)]
C_MAX_LINES     EQU 256
C_MAX_LFIX      EQU 256
C_MAX_VFIX      EQU 1024
C_MAX_DATA      EQU 1024
C_MAX_FOR       EQU 12
C_MAX_WHILE     EQU 12

; --- Dynamic Table Bases & Limits (64 kB TPA defaults; expanded to PG04 on 256 kB!) ---
C_SYM_BASE:     DW C_SYM_TBL
C_SYM_MAX:      DW C_MAX_SYMS
C_LINE_BASE:    DW C_LINE_TBL
C_LINE_MAX:     DW C_MAX_LINES
C_LFIX_BASE:    DW C_LFIX_TBL
C_LFIX_MAX:     DW C_MAX_LFIX
C_VFIX_BASE:    DW C_VFIX_TBL
C_VFIX_MAX:     DW C_MAX_VFIX
C_DATA_BASE:    DW C_DATA_BUF
C_DATA_LIM:     DW C_DATA_BUF + C_MAX_DATA - 2
C_STR_BASE:     DW C_STR_TBL
C_CODE_BASE:    DW C_CODE_BUF

; --- Codegen State ---
C_CODE_PTR:     DW C_CODE_BUF   ; Next emit address inside code buffer
C_CODE_LIMIT:   DW 9C00H        ; Max address for code buffer (set from TPA)
C_DATA_PTR:     DW C_DATA_BUF   ; Next byte in packed DATA buffer
C_VAR_NEXT:     DW 0            ; Next static variable byte offset (starts at 0)
C_SYM_CNT:      DW 0
C_LINE_CNT:     DW 0
C_LFIX_CNT:     DW 0
C_VFIX_CNT:     DW 0
C_CUR_LINENUM:  DW 0
C_TMP_VAR_ID:   DB 0            ; Counter for compiler-generated temp slots (FOR limit/step)

; Compiler FOR stack entry (12 bytes):
;   [var_off(2), var_type(1), is_arr(1), limit_off(2), step_off(2), loop_off(2), pad(2)]
C_FOR_ENT_SZ    EQU 12
C_FOR_SP:       DW C_FOR_STK
C_FOR_STK:      DS C_MAX_FOR * C_FOR_ENT_SZ

; Compiler WHILE stack entry (4 bytes): [top_off(2), jz_patch_off(2)]
C_WHILE_SP:     DW C_WHILE_STK
C_WHILE_STK:    DS C_MAX_WHILE * 4

; Default letter types A..Z (0=INT, 1=FLT, 2=STR)
C_DEF_TYPES:    DS 26

; Parsed identifier buffer
C_ID_LEN:       DB 0
C_ID_TYPE:      DB 0
C_ID_BUF:       DS 14

; ----------------------------------------------------------------------------
; CG_INIT: Initialize all compiler tables and pointers
; ----------------------------------------------------------------------------
CG_INIT:
    LHLD C_CODE_BASE
    SHLD C_CODE_PTR
    LHLD C_DATA_BASE
    SHLD C_DATA_PTR
    LXI H, 0
    SHLD C_VAR_NEXT
    SHLD C_SYM_CNT
    SHLD C_LINE_CNT
    SHLD C_LFIX_CNT
    SHLD C_VFIX_CNT
    SHLD C_CUR_LINENUM
    XRA A
    STA C_TMP_VAR_ID
    LXI H, C_FOR_STK
    SHLD C_FOR_SP
    LXI H, C_WHILE_STK
    SHLD C_WHILE_SP
    ; Default A..Z to TY_FLT
    LXI H, C_DEF_TYPES
    MVI B, 26
    MVI A, TY_FLT
.DT:
    MOV M, A
    INX H
    DCR B
    JNZ .DT
    RET

; ----------------------------------------------------------------------------
; Code Emitters
; ----------------------------------------------------------------------------

; EMIT_B: Emit 1 byte in A into C_CODE_BUF. Preserves BC, DE, HL.
EMIT_B:
    PUSH H
    PUSH D
    PUSH PSW
    LHLD C_CODE_PTR
    XCHG
    LHLD C_CODE_LIMIT
    MOV A, L
    SUB E
    MOV A, H
    SBB D
    JC CERR_MEM                 ; Code buffer full!
    POP PSW
    STAX D
    INX D
    XCHG
    SHLD C_CODE_PTR
    POP D
    POP H
    RET

; EMIT_W: Emit 16-bit word in HL (little-endian). Preserves BC, DE, HL.
EMIT_W:
    MOV A, L
    CALL EMIT_B
    MOV A, H
    JMP EMIT_B

; EMIT_OP_W: Emit opcode in A followed by 16-bit word in HL
EMIT_OP_W:
    CALL EMIT_B
    JMP EMIT_W

; EMIT_CALL: Emit CALL addr (HL)
EMIT_CALL:
    MVI A, 0CDH
    JMP EMIT_OP_W

; EMIT_JMP: Emit JMP addr (HL)
EMIT_JMP:
    MVI A, 0C3H
    JMP EMIT_OP_W

; EMIT_LXI_H / D / B: Emit LXI H/D/B, HL
EMIT_LXI_H:
    MVI A, 21H
    JMP EMIT_OP_W

EMIT_LXI_D:
    MVI A, 11H
    JMP EMIT_OP_W

EMIT_LXI_B:
    MVI A, 01H
    JMP EMIT_OP_W

; C_CUR_OFF: Return current offset inside code buffer in HL
C_CUR_OFF:
    LHLD C_CODE_BASE
    XCHG
    LHLD C_CODE_PTR
    MOV A, L
    SUB E
    MOV L, A
    MOV A, H
    SBB D
    MOV H, A
    RET

; C_CUR_TARGET_PC: Return runtime PC of next emitted byte = RT_END + cur_off in HL
C_CUR_TARGET_PC:
    CALL C_CUR_OFF
    LXI D, RT_END
    DAD D
    RET

; EMIT_VAR_OP: Emit opcode in A followed by relocatable static variable offset HL!
; Records offset of the 2-byte address operand in C_VFIX_TBL for link-time relocation.
EMIT_VAR_OP:
    CALL EMIT_B
    PUSH H                      ; Save var_off
    ; Record current code offset in VFIX table
    LHLD C_VFIX_CNT
    XCHG
    LHLD C_VFIX_MAX
    CALL RT_ICMP                ; cnt vs MAX
    JNC CERR_MEM
    XCHG                        ; HL = cnt
    PUSH H
    INX H
    SHLD C_VFIX_CNT
    POP H
    DAD H                       ; * 2
    XCHG
    LHLD C_VFIX_BASE
    DAD D
    PUSH H                      ; Save slot ptr in VFIX table
    CALL C_CUR_OFF              ; HL = patch offset
    XCHG                        ; DE = patch offset
    POP H                       ; HL = slot ptr
    MOV M, E
    INX H
    MOV M, D
    POP H                       ; Restore var_off
    JMP EMIT_W

; C_ALLOC_STATIC: Allocate BC bytes in static variable area, return offset in HL
C_ALLOC_STATIC:
    LHLD C_VAR_NEXT
    PUSH H
    DAD B
    SHLD C_VAR_NEXT
    POP H
    RET

; ----------------------------------------------------------------------------
; Line Number & Forward Jump Table
; ----------------------------------------------------------------------------

; C_DEF_LINE: Record line number HL at current code offset
C_DEF_LINE:
    SHLD C_CUR_LINENUM
    PUSH H
    LHLD C_LINE_CNT
    XCHG
    LHLD C_LINE_MAX
    CALL RT_ICMP
    JNC CERR_MEM
    XCHG
    PUSH H
    INX H
    SHLD C_LINE_CNT
    POP H
    DAD H
    DAD H                       ; * 4
    XCHG
    LHLD C_LINE_BASE
    DAD D                       ; HL -> entry [linenum(2), code_off(2)]
    POP D                       ; DE = linenum
    MOV M, E
    INX H
    MOV M, D
    INX H
    PUSH H
    CALL C_CUR_OFF              ; HL = code_off
    XCHG
    POP H
    MOV M, E
    INX H
    MOV M, D
    RET

; C_EMIT_LINE_OP: Emit opcode A (0C3H=JMP or 0CDH=CALL) targeting BASIC line number HL!
C_EMIT_LINE_OP:
    CALL EMIT_B
    ; Fall through to C_EMIT_LINE_WORD

; C_EMIT_LINE_WORD: Emit 2-byte placeholder & record fixup to BASIC line number HL!
C_EMIT_LINE_WORD:
    PUSH H                      ; Save target linenum
    LHLD C_LFIX_CNT
    XCHG
    LHLD C_LFIX_MAX
    CALL RT_ICMP
    JNC CERR_MEM
    XCHG
    PUSH H
    INX H
    SHLD C_LFIX_CNT
    POP H
    DAD H
    DAD H                       ; * 4
    XCHG
    LHLD C_LFIX_BASE
    DAD D                       ; HL -> [patch_off(2), target_linenum(2)]
    PUSH H
    CALL C_CUR_OFF              ; HL = patch_off
    XCHG
    POP H
    MOV M, E
    INX H
    MOV M, D
    INX H
    POP D                       ; DE = target_linenum
    MOV M, E
    INX H
    MOV M, D
    LXI H, 0
    JMP EMIT_W                  ; Emit placeholder 0000H

; C_PATCH_HERE: Patch 16-bit target PC at code_buf offset HL to current target PC!
C_PATCH_HERE:
    XCHG
    LHLD C_CODE_BASE
    DAD D                       ; HL -> word inside code buffer
    PUSH H
    CALL C_CUR_TARGET_PC        ; HL = current runtime target PC
    XCHG                        ; DE = target PC
    POP H
    MOV M, E
    INX H
    MOV M, D
    RET

; ----------------------------------------------------------------------------
; Symbol Table (Scalars and Arrays)
; Entry (16 bytes): [name_len(1), (is_arr<<7)|type(1), var_off(2), name(12)]
; ----------------------------------------------------------------------------

; C_PARSE_IDENT: Parse identifier at (C_TXTPTR) into C_ID_BUF, C_ID_LEN, C_ID_TYPE.
; Returns CY=1 on success, CY=0 if not alpha.
C_PARSE_IDENT:
    CALL C_SKIP_SP
    LHLD C_TXTPTR
    MOV A, M
    CALL IS_ALPHA
    RNC
    CALL RT_TOUPPER
    SUI 'A'
    MOV E, A
    MVI D, 0
    PUSH H
    LXI H, C_DEF_TYPES
    DAD D
    MOV A, M
    STA C_ID_TYPE
    POP H
    LXI D, C_ID_BUF
    MVI B, 0
.LOOP:
    MOV A, M
    CALL IS_IDENT_CHAR
    JNC .SUF
    MOV A, B
    CPI 12
    JNC .SKIP
    MOV A, M
    CALL RT_TOUPPER
    STAX D
    INX D
    INR B
.SKIP:
    INX H
    JMP .LOOP
.SUF:
    MOV A, B
    STA C_ID_LEN
    XRA A
    STAX D
    MOV A, M
    CPI '%'
    JNZ .CE
    MVI A, TY_INT
    STA C_ID_TYPE
    INX H
    JMP .DN
.CE:
    CPI '!'
    JNZ .CD
    MVI A, TY_FLT
    STA C_ID_TYPE
    INX H
    JMP .DN
.CD:
    CPI '$'
    JNZ .DN
    MVI A, TY_STR
    STA C_ID_TYPE
    INX H
.DN:
    SHLD C_TXTPTR
    STC
    RET

; C_FIND_OR_ADD_SYM: Look up or create symbol C_ID_* with A = is_array (00H or 80H).
; Returns: HL = var_off (in static var area), A = C_ID_TYPE.
; For arrays, allocates 6-byte header and initializes elem_size byte at startup?
; Even cleaner: we emit elem_size init when accessed or allocate static 6 bytes!
C_FIND_OR_ADD_SYM:
    MOV B, A
    LDA C_ID_TYPE
    ORA B
    STA .WANT_FT                ; (is_arr<<7) | type
    LHLD C_SYM_CNT
    MOV B, H
    MOV C, L                    ; BC = 16-bit count (up to 256!)
    LHLD C_SYM_BASE
.SCAN:
    MOV A, B
    ORA C
    JZ .CREATE
    PUSH B
    PUSH H
    LDA C_ID_LEN
    CMP M
    JNZ .NEXT
    INX H
    LDA .WANT_FT
    CMP M
    JNZ .NEXT
    ; Compare name bytes at HL+3 (since +2..3 is var_off)
    INX H
    MOV E, M
    INX H
    MOV D, M                    ; DE = var_off
    INX H                       ; HL -> name
    PUSH D                      ; Save var_off
    LXI D, C_ID_BUF
    LDA C_ID_LEN
    MOV C, A
.CMP:
    LDAX D
    CMP M
    JNZ .DIFF
    INX H
    INX D
    DCR C
    JNZ .CMP
    ; FOUND!
    POP H                       ; HL = var_off
    POP D                       ; Discard entry ptr
    POP B                       ; Discard loop count
    LDA C_ID_TYPE
    RET
.DIFF:
    POP D                       ; Discard var_off
.NEXT:
    POP H
    LXI D, C_SYM_SZ
    DAD D
    POP B
    DCX B
    JMP .SCAN

.CREATE:
    ; Check sym table capacity (16-bit compare against C_SYM_MAX)
    LHLD C_SYM_CNT
    XCHG
    LHLD C_SYM_MAX
    CALL RT_ICMP
    JNC CERR_MEM
    XCHG                        ; HL = cnt
    ; Compute new entry ptr = C_SYM_BASE + cnt * 16
    PUSH H
    INX H
    SHLD C_SYM_CNT
    POP H
    DAD H
    DAD H
    DAD H
    DAD H                       ; * 16
    XCHG
    LHLD C_SYM_BASE
    DAD D                       ; HL = new sym entry ptr
    PUSH H
    ; Allocate static bytes: 6 if array, 2 if scalar INT, 4 if scalar FLT/STR
    LDA .WANT_FT
    ORA A
    JM .SZ_ARR
    ANI 03H
    CPI TY_INT
    JZ .SZ_INT
    LXI B, 4
    JMP .DO_ALLOC
.SZ_INT:
    LXI B, 2
    JMP .DO_ALLOC
.SZ_ARR:
    LXI B, 8                    ; 8-byte array header: [data(2), dim2(2), esz(1), pad(1), end(2)]
.DO_ALLOC:
    CALL C_ALLOC_STATIC         ; HL = var_off
    XCHG                        ; DE = var_off
    POP H                       ; HL = sym entry ptr
    PUSH D                      ; Save var_off
    LDA C_ID_LEN
    MOV M, A
    INX H
    LDA .WANT_FT
    MOV M, A
    INX H
    MOV M, E
    INX H
    MOV M, D
    INX H
    LXI D, C_ID_BUF
    LDA C_ID_LEN
    MOV C, A
.CPN:
    LDAX D
    MOV M, A
    INX H
    INX D
    DCR C
    JNZ .CPN
    POP H                       ; Return HL = var_off
    LDA C_ID_TYPE
    RET
.WANT_FT: DB 0

; ----------------------------------------------------------------------------
; C_LINK_ALL: Backpatch all line jumps, relocate all variable references,
; and patch RT_BLOB header metadata!
; ----------------------------------------------------------------------------
C_LINK_ALL:
    ; 1. Compute CODE_LEN, DATA_LEN, DATA_BASE, VAR_BASE
    CALL C_CUR_OFF
    SHLD C_OUT_CODE_LEN         ; HL = code_len
    LXI D, RT_END
    DAD D
    SHLD C_OUT_DATA_BASE        ; DATA_BASE = RT_END + code_len
    ; DATA_LEN = C_DATA_PTR - C_DATA_BASE (+1 for terminating 00H if non-empty)
    LHLD C_DATA_BASE
    XCHG
    LHLD C_DATA_PTR
    MOV A, L
    SUB E
    MOV L, A
    MOV A, H
    SBB D
    MOV H, A
    MOV A, H
    ORA L
    JZ .NO_DATA
    ; Append terminating 00H to C_DATA_BUF
    PUSH H
    LHLD C_DATA_PTR
    MVI M, 0
    INX H
    SHLD C_DATA_PTR
    POP H
    INX H
.NO_DATA:
    SHLD C_OUT_DATA_LEN
    XCHG                        ; DE = data_len
    LHLD C_OUT_DATA_BASE
    DAD D
    SHLD C_OUT_STR_BASE         ; STR_TBL_BASE = RT_END + code_len + data_len

    ; 1b. Count string scalars & string arrays in C_SYM_TBL to size C_STR_TBL
    ;     Format: [scalar_addr(2)... 0000H, arr_hdr_addr(2)... 0000H] (0 bytes if none!)
    LXI D, 0                    ; DE = total string symbols
    LHLD C_SYM_CNT
    MOV B, H
    MOV C, L
    LHLD C_SYM_BASE
.SC_LOOP:
    MOV A, B
    ORA C
    JZ .SC_DONE
    INX H
    MOV A, M                    ; flags_type = (is_arr<<7)|type
    ANI 03H
    CPI TY_STR
    JNZ .SC_NX
    INX D
.SC_NX:
    PUSH D
    LXI D, C_SYM_SZ - 1
    DAD D
    POP D
    DCX B
    JMP .SC_LOOP
.SC_DONE:
    MOV A, D
    ORA E
    JZ .NO_STR_TBL
    ; Length = (count + 2) * 2 bytes (two 0000H terminators)
    INX D
    INX D
    XCHG
    DAD H                       ; HL = C_OUT_STR_LEN
    JMP .ST_STR_LEN
.NO_STR_TBL:
    LXI H, 0
.ST_STR_LEN:
    SHLD C_OUT_STR_LEN
    XCHG                        ; DE = str_tbl_len
    LHLD C_OUT_STR_BASE
    DAD D
    SHLD C_OUT_VAR_BASE         ; VAR_BASE = RT_END + code_len + data_len + str_tbl_len

    ; 1c. Populate C_STR_TBL with relocated string scalar & array header addresses
    LHLD C_OUT_STR_LEN
    MOV A, H
    ORA L
    JZ .ST_TBL_DONE
    LHLD C_STR_BASE
    XCHG
    ; Pass A: string scalars (flags_type == TY_STR)
    MVI A, TY_STR
    CALL C_EMIT_STR_LIST
    ; Pass B: string arrays (flags_type == 80H + TY_STR)
    MVI A, 80H + TY_STR
    CALL C_EMIT_STR_LIST
.ST_TBL_DONE:

    ; 2. Relocate all variable references in VFIX table (add VAR_BASE to each word!)
    LHLD C_VFIX_CNT
    MOV B, H
    MOV C, L
    LHLD C_VFIX_BASE
.VLOOP:
    MOV A, B
    ORA C
    JZ .VDONE
    PUSH B
    MOV E, M
    INX H
    MOV D, M
    INX H                       ; DE = patch offset in code buffer
    PUSH H                      ; Save table ptr
    LHLD C_CODE_BASE
    DAD D                       ; HL -> 16-bit var_off in code buffer
    MOV E, M
    INX H
    MOV D, M
    DCX H                       ; DE = var_off
    PUSH H
    LHLD C_OUT_VAR_BASE
    DAD D                       ; HL = VAR_BASE + var_off
    XCHG                        ; DE = relocated address
    POP H
    MOV M, E
    INX H
    MOV M, D
    POP H
    POP B
    DCX B
    JMP .VLOOP
.VDONE:

    ; 3. Backpatch all line-number jumps in LFIX table!
    LHLD C_LFIX_CNT
    MOV B, H
    MOV C, L
    LHLD C_LFIX_BASE
.LLOOP:
    MOV A, B
    ORA C
    JZ .LDONE
    PUSH B
    MOV E, M
    INX H
    MOV D, M
    INX H                       ; DE = patch offset in code buffer
    PUSH D
    MOV E, M
    INX H
    MOV D, M
    INX H                       ; DE = target BASIC line number
    PUSH H                      ; Save fixup table ptr
    XCHG                        ; HL = target line number
    CALL C_LOOKUP_LINE          ; Returns HL = target runtime PC (or CERR_LINE!)
    XCHG                        ; DE = target runtime PC
    POP H                       ; Restore fixup table ptr
    POP B                       ; BC = patch offset in code buffer
    PUSH H
    LHLD C_CODE_BASE
    DAD B                       ; HL -> placeholder word in code buffer
    MOV M, E
    INX H
    MOV M, D
    POP H
    POP B
    DCX B
    JMP .LLOOP
.LDONE:

    ; 4. Fill 10-byte runtime header patch buffer (written to GRT.BIN offset 0003H..000CH)
    LHLD C_OUT_VAR_BASE
    SHLD C_HDR_PATCH + 0        ; RT_HDR_VAR_START (0103H)
    LHLD C_VAR_NEXT
    SHLD C_HDR_PATCH + 2        ; RT_HDR_VAR_SIZE  (0105H)
    LHLD C_OUT_DATA_LEN
    MOV A, H
    ORA L
    JZ .ZDATA
    LHLD C_OUT_DATA_BASE
.ZDATA:
    SHLD C_HDR_PATCH + 4        ; RT_HDR_DATA_PTR  (0107H)
    LXI H, RT_END
    SHLD C_HDR_PATCH + 6        ; RT_HDR_MAIN      (0109H)
    LHLD C_OUT_STR_LEN
    MOV A, H
    ORA L
    JZ .ZSTR
    LHLD C_OUT_STR_BASE
.ZSTR:
    SHLD C_HDR_PATCH + 8        ; RT_HDR_STR_TBL   (010BH)
    RET

; Helper: Emit all C_SYM_TBL entries matching flags_type == A into (DE), + 0000H
C_EMIT_STR_LIST:
    STA .EL_WANT
    LHLD C_SYM_CNT
    MOV B, H
    MOV C, L
    LHLD C_SYM_BASE
.EL_L:
    MOV A, B
    ORA C
    JZ .EL_TERM
    INX H
    MOV A, M                    ; flags_type
    PUSH B
    MOV B, A
    LDA .EL_WANT
    CMP B
    POP B
    JNZ .EL_NX
    ; Match: read var_off at HL+1..2, add C_OUT_VAR_BASE, write to (DE)
    PUSH H
    PUSH B
    INX H
    MOV C, M
    INX H
    MOV B, M                    ; BC = var_off
    LHLD C_OUT_VAR_BASE
    DAD B                       ; HL = relocated addr
    MOV A, L
    STAX D
    INX D
    MOV A, H
    STAX D
    INX D
    POP B
    POP H
.EL_NX:
    PUSH D
    LXI D, C_SYM_SZ - 1
    DAD D
    POP D
    DCX B
    JMP .EL_L
.EL_TERM:
    XRA A
    STAX D
    INX D
    STAX D
    INX D
    RET
.EL_WANT: DB 0

; C_LOOKUP_LINE: Find line number HL in LINE table -> returns RT_END + off in HL
C_LOOKUP_LINE:
    XCHG                        ; DE = target line num
    LHLD C_LINE_CNT
    MOV B, H
    MOV C, L
    LHLD C_LINE_BASE
.L:
    MOV A, B
    ORA C
    JZ CERR_LINE
    MOV A, M
    CMP E
    JNZ .N
    INX H
    MOV A, M
    DCX H
    CMP D
    JZ .FOUND
.N:
    INX H
    INX H
    INX H
    INX H
    DCX B
    JMP .L
.FOUND:
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M                    ; DE = code_off
    LXI H, RT_END
    DAD D
    RET

C_OUT_CODE_LEN:  DW 0
C_OUT_DATA_BASE: DW 0
C_OUT_DATA_LEN:  DW 0
C_OUT_STR_BASE:  DW 0
C_OUT_STR_LEN:   DW 0
C_OUT_VAR_BASE:  DW 0
C_HDR_PATCH:     DS 10          ; Patched runtime header bytes for 0103H..010CH
