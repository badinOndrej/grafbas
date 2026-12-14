; ============================================================================
; GRAFBAS Variable, Array, and DEF FN Storage Manager
;
; Memory Layout:
;   PROG_START .. PROG_END : Tokenized BASIC program lines (ends with DW 0000H)
;   VAR_BASE   .. VAR_END  : Scalar variables (each: [namelen, type, name..., val(4B)])
;   ARR_BASE   .. ARR_END  : Arrays (wait: keep scalars & arrays unified or separate!)
;
; Clever zero-copy design:
;   To allow creating new scalars AFTER arrays exist without shifting arrays:
;   Store BOTH scalars and arrays in ONE unified linked/linear heap from PROG_END
;   upward to HEAP_END!
;   Record header:
;     Byte 0: flags_and_len = (is_array << 7) | (type << 5) | name_len (1..16)
;             (00H = end of heap!)
;     Bytes 1..name_len: uppercase ASCII name
;     If scalar (bit 7 == 0):
;       4 bytes: value (int16 in bytes 0..1, MBF32 in 0..3, str desc in 0..3)
;     If array (bit 7 == 1):
;       2 bytes: total_data_bytes (for fast skipping during scan!)
;       1 byte : ndims (1 or 2)
;       2 bytes: dim1_count (max_idx1 + 1)
;       2 bytes: dim2_count (max_idx2 + 1, or 1 if 1D)
;       total_data_bytes: element data (2B/elem for INT, 4B/elem for FLT/STR)
;
;   THAT'S SO CLEAN! Creating a new scalar or array ALWAYS appends to HEAP_END
;   in O(1) with ZERO memory moving!
; ============================================================================

DEF_TYPES:      DS 26           ; Default type per starting letter A..Z (0=INT, 1=FLT, 2=STR)
HEAP_START:     DW 0            ; = PROG_END + 2
HEAP_END:       DW 0            ; Current end of vars/arrays (always ends with 00H byte)

; Parsed identifier buffer
IDENT_LEN:      DB 0
IDENT_TYPE:     DB 0            ; TY_INT, TY_FLT, TY_STR
IDENT_BUF:      DS 18           ; Up to 16 chars + NUL

; DEF FN table (up to 8 single-line user functions):
; Each entry (22 bytes): [fn_name(1B: 'A'..'Z'), param_len(1B), param_type(1B),
;                         param_name(16B), body_ptr(2B), active(1B)]
MAX_FNS         EQU 5
FN_ENTRY_SZ     EQU 22
FN_TABLE:       DS MAX_FNS * FN_ENTRY_SZ

; ----------------------------------------------------------------------------
; VARS_RESET_TYPES: Reset DEF_TYPES A..Z to TY_FLT (MBASIC-80 default)
; ----------------------------------------------------------------------------
VARS_RESET_TYPES:
    LXI H, DEF_TYPES
    MVI B, 26
    MVI A, TY_FLT
.L:
    MOV M, A
    INX H
    DCR B
    JNZ .L
    RET

; ----------------------------------------------------------------------------
; VARS_CLEAR: Clear all variables, arrays, DEF FNs, and reset string pool.
; ----------------------------------------------------------------------------
VARS_CLEAR:
    ; HEAP_START = PROG_END + 2 (past terminating 0000H of program)
    LHLD PROG_END
    INX H
    INX H
    SHLD HEAP_START
    SHLD HEAP_END
    MVI M, 0                    ; End-of-heap sentinel
    ; Update string pool limit = HEAP_END + 16
    LXI D, 16
    DAD D
    XCHG
    LHLD STR_TOP
    CALL RT_STR_INIT
    ; Clear DEF FN table
    LXI H, FN_TABLE
    MVI B, MAX_FNS * FN_ENTRY_SZ
    XRA A
.CF:
    MOV M, A
    INX H
    DCR B
    JNZ .CF
    RET

; ----------------------------------------------------------------------------
; PARSE_IDENT: Parse identifier at (TXTPTR) into IDENT_BUF, IDENT_LEN, IDENT_TYPE.
; Advances TXTPTR past identifier and optional type suffix (%, !, $).
; Returns CY=1 on success, CY=0 if current char is not a letter.
; ----------------------------------------------------------------------------
PARSE_IDENT:
    CALL SKIP_SP
    LHLD TXTPTR
    MOV A, M
    CALL IS_ALPHA
    RNC                         ; Not a letter -> CY=0
    ; Determine default type from first letter
    CALL RT_TOUPPER
    SUI 'A'
    MOV E, A
    MVI D, 0
    PUSH H
    LXI H, DEF_TYPES
    DAD D
    MOV A, M
    STA IDENT_TYPE
    POP H
    ; Copy up to 16 identifier chars
    LXI D, IDENT_BUF
    MVI B, 0
.LOOP:
    MOV A, M
    CALL IS_IDENT_CHAR
    JNC .CHK_SUF
    MOV A, B
    CPI 16
    JNC .SKIP_LONG
    MOV A, M
    CALL RT_TOUPPER
    STAX D
    INX D
    INR B
.SKIP_LONG:
    INX H
    JMP .LOOP
.CHK_SUF:
    MOV A, B
    STA IDENT_LEN
    XRA A
    STAX D
    MOV A, M
    CPI '%'
    JNZ .CHK_EXCL
    MVI A, TY_INT
    STA IDENT_TYPE
    INX H
    JMP .DONE
.CHK_EXCL:
    CPI '!'
    JNZ .CHK_DOL
    MVI A, TY_FLT
    STA IDENT_TYPE
    INX H
    JMP .DONE
.CHK_DOL:
    CPI '$'
    JNZ .DONE
    MVI A, TY_STR
    STA IDENT_TYPE
    INX H
.DONE:
    SHLD TXTPTR
    STC                         ; CY=1
    RET

; ----------------------------------------------------------------------------
; Make header byte in A for current IDENT (B = 0 for scalar, 80H for array)
; ----------------------------------------------------------------------------
MAKE_HDR_BYTE:
    LDA IDENT_TYPE
    RRC
    RRC
    RRC                         ; bits 5..6 = type
    ANI 60H
    ORA B                       ; bit 7 = is_array
    MOV C, A
    LDA IDENT_LEN
    ANI 1FH
    ORA C
    RET

; ----------------------------------------------------------------------------
; FIND_SCALAR: Find or create scalar variable described by IDENT_*.
; Returns: HL = pointer to 4-byte value slot, A = IDENT_TYPE.
; ----------------------------------------------------------------------------
FIND_SCALAR:
    MVI B, 0                    ; is_array = 0
    CALL MAKE_HDR_BYTE
    STA .TARGET_HDR
    LHLD HEAP_START
.SCAN:
    MOV A, M
    ORA A
    JZ .CREATE                  ; End of heap -> create new scalar
    MOV B, A                    ; B = header byte
    ANI 1FH
    MOV C, A                    ; C = entry name_len
    MOV A, B
    LDA .TARGET_HDR
    CMP B
    JNZ .SKIP_ENTRY
    ; Header matches (same is_array=0, same type, same len) -> compare name bytes!
    PUSH H
    INX H
    LXI D, IDENT_BUF
    MOV B, C
.CMP_N:
    LDAX D
    CMP M
    JNZ .NAME_DIFF
    INX H
    INX D
    DCR B
    JNZ .CMP_N
    ; FOUND! HL points directly at the 4-byte value slot!
    POP D                       ; Discard saved entry start
    LDA IDENT_TYPE
    RET
.NAME_DIFF:
    POP H
    MOV B, M                    ; Reload header byte
    MOV A, B
    ANI 1FH
    MOV C, A
.SKIP_ENTRY:
    ; Skip 1 (header) + C (name_len)
    INX H
    MOV E, C
    MVI D, 0
    DAD D
    MOV A, B
    ORA A
    JM .SKIP_ARR
    ; Scalar: skip 4 value bytes
    LXI D, 4
    DAD D
    JMP .SCAN
.SKIP_ARR:
    ; Array: [total_bytes(2), ndims(1), d1(2), d2(2), data(total_bytes)]
    MOV E, M
    INX H
    MOV D, M
    INX H                       ; DE = total_data_bytes
    LXI B, 5                    ; ndims(1) + d1(2) + d2(2)
    DAD B
    DAD D
    JMP .SCAN

.CREATE:
    ; Allocate at HL (= HEAP_END): 1 + IDENT_LEN + 4 bytes + 1 sentinel
    ; Check room against STR_PTR
    LDA IDENT_LEN
    ADI 6
    MOV E, A
    MVI D, 0
    PUSH H
    DAD D
    XCHG                        ; DE = proposed new end
    LHLD STR_PTR
    ; Need DE + 32 < STR_PTR
    MOV A, L
    SUB E
    MOV A, H
    SBB D
    POP H
    JC ERR_OM
    ; Write header
    LDA .TARGET_HDR
    MOV M, A
    INX H
    ; Copy name
    LXI D, IDENT_BUF
    LDA IDENT_LEN
    MOV B, A
.CP_N:
    LDAX D
    MOV M, A
    INX H
    INX D
    DCR B
    JNZ .CP_N
    ; HL = 4-byte value slot (zero-initialize!)
    PUSH H
    XRA A
    MOV M, A
    INX H
    MOV M, A
    INX H
    MOV M, A
    INX H
    MOV M, A
    INX H
    MOV M, A                    ; New end-of-heap sentinel 00H
    SHLD HEAP_END
    ; Update STR_LIMIT = HEAP_END + 64
    LXI D, 64
    DAD D
    SHLD STR_LIMIT
    POP H                       ; HL = pointer to 4-byte value slot
    LDA IDENT_TYPE
    RET
.TARGET_HDR: DB 0

; ----------------------------------------------------------------------------
; FIND_ARRAY: Find array described by IDENT_*.
; Returns: CY=1 if found with HL pointing to [total_bytes(2), ndims(1), d1(2), d2(2), data...]
;          CY=0 if not found (HL = HEAP_END)
; ----------------------------------------------------------------------------
FIND_ARRAY:
    MVI B, 80H                  ; is_array = 1
    CALL MAKE_HDR_BYTE
    STA .TARGET_HDR
    LHLD HEAP_START
.SCAN:
    MOV A, M
    ORA A
    JZ .NOT_FOUND
    MOV B, A
    ANI 1FH
    MOV C, A
    LDA .TARGET_HDR
    CMP B
    JNZ .SKIP_ENTRY
    PUSH H
    INX H
    LXI D, IDENT_BUF
    MOV B, C
.CMP_N:
    LDAX D
    CMP M
    JNZ .NAME_DIFF
    INX H
    INX D
    DCR B
    JNZ .CMP_N
    POP D
    STC                         ; Found! HL -> array metadata
    RET
.NAME_DIFF:
    POP H
    MOV B, M
    MOV A, B
    ANI 1FH
    MOV C, A
.SKIP_ENTRY:
    INX H
    MOV E, C
    MVI D, 0
    DAD D
    MOV A, B
    ORA A
    JM .SKIP_ARR
    LXI D, 4
    DAD D
    JMP .SCAN
.SKIP_ARR:
    MOV E, M
    INX H
    MOV D, M
    INX H
    LXI B, 5
    DAD B
    DAD D
    JMP .SCAN
.NOT_FOUND:
    ORA A                       ; CY=0
    RET
.TARGET_HDR: DB 0

; ----------------------------------------------------------------------------
; CREATE_ARRAY: Create array for IDENT_* with:
;   A = ndims (1 or 2), DE = dim1_count (max1+1), HL = dim2_count (max2+1, or 1 if 1D)
; Returns: HL = pointer to array metadata [total_bytes, ndims, d1, d2, data...]
; ----------------------------------------------------------------------------
CREATE_ARRAY:
    STA .NDIMS
    SHLD .D2
    XCHG
    SHLD .D1
    ; Compute total_elems = D1 * D2
    XCHG                        ; DE = D1
    LHLD .D2
    CALL RT_IMUL                ; HL = total_elems
    ; Element size = 2 if TY_INT, else 4
    LDA IDENT_TYPE
    CPI TY_INT
    JZ .SZ2
    DAD H                       ; * 2
.SZ2:
    DAD H                       ; * 2 -> total_bytes in HL
    SHLD .TBYTES
    ; Check total needed = 1 + IDENT_LEN + 7 + total_bytes + 32 < STR_PTR - HEAP_END
    XCHG                        ; DE = total_bytes
    LHLD HEAP_END
    DAD D
    LDA IDENT_LEN
    ADI 40
    MOV E, A
    MVI D, 0
    DAD D
    XCHG                        ; DE = end + margin
    LHLD STR_PTR
    MOV A, L
    SUB E
    MOV A, H
    SBB D
    JC ERR_OM
    ; Write array at HEAP_END
    MVI B, 80H
    CALL MAKE_HDR_BYTE
    LHLD HEAP_END
    MOV M, A
    INX H
    LXI D, IDENT_BUF
    LDA IDENT_LEN
    MOV B, A
.CP_N:
    LDAX D
    MOV M, A
    INX H
    INX D
    DCR B
    JNZ .CP_N
    PUSH H                      ; Save pointer to array metadata
    ; Write total_bytes, ndims, d1, d2
    XCHG
    LHLD .TBYTES
    XCHG
    MOV M, E
    INX H
    MOV M, D
    INX H
    LDA .NDIMS
    MOV M, A
    INX H
    XCHG
    LHLD .D1
    XCHG
    MOV M, E
    INX H
    MOV M, D
    INX H
    XCHG
    LHLD .D2
    XCHG
    MOV M, E
    INX H
    MOV M, D
    INX H
    ; Zero-fill total_bytes of element data
    XCHG
    LHLD .TBYTES
    MOV B, H
    MOV C, L
    XCHG
.ZLOOP:
    MOV A, B
    ORA C
    JZ .ZDONE
    MVI M, 0
    INX H
    DCX B
    JMP .ZLOOP
.ZDONE:
    MVI M, 0                    ; New end-of-heap sentinel
    SHLD HEAP_END
    LXI D, 64
    DAD D
    SHLD STR_LIMIT
    POP H                       ; Return metadata ptr
    RET

.NDIMS:  DB 0
.D1:     DW 0
.D2:     DW 0
.TBYTES: DW 0

; ----------------------------------------------------------------------------
; GET_LVALUE: Parse variable or array element at TXTPTR.
; Returns: HL = pointer to value slot (2B if INT array, 4B otherwise),
;          A = value type (TY_INT/TY_FLT/TY_STR),
;          B = 1 if INT array element (2B), 0 if 4B slot.
; ----------------------------------------------------------------------------
GET_LVALUE:
    CALL PARSE_IDENT
    JNC ERR_SN
    ; Check if followed by '(' -> array element!
    CALL SKIP_SP
    LHLD TXTPTR
    MOV A, M
    CPI '('
    JZ .ARRAY_ELEM
    CALL FIND_SCALAR
    MVI B, 0
    RET
.ARRAY_ELEM:
    ; Save parsed IDENT_* on stack because subscript expr evaluation clobbers IDENT_*!
    INX H
    SHLD TXTPTR                 ; Skip '('
    CALL PUSH_IDENT
    CALL EVAL_INT               ; HL = idx1
    PUSH H                      ; Stack: idx1
    CALL SKIP_SP
    LHLD TXTPTR
    MOV A, M
    CPI ','
    JNZ .ONE_DIM
    ; 2D array
    INX H
    SHLD TXTPTR
    CALL EVAL_INT               ; HL = idx2
    PUSH H                      ; Stack: idx1, idx2
    MVI A, 2
    JMP .EXPECT_RP
.ONE_DIM:
    LDA RT_OPT_BASE
    MOV L, A
    MVI H, 0
    PUSH H                      ; Stack: idx1, base (0 or 1 so 1D idx2-base == 0!)
    MVI A, 1
.EXPECT_RP:
    STA .REQ_NDIMS
    CALL SKIP_SP
    LHLD TXTPTR
    MOV A, M
    CPI ')'
    JNZ ERR_SN
    INX H
    SHLD TXTPTR
    POP D                       ; DE = idx2
    POP B                       ; BC = idx1
    CALL POP_IDENT              ; Restore IDENT_*
    PUSH B                      ; Save idx1
    PUSH D                      ; Save idx2
    CALL FIND_ARRAY
    JC .ARR_OK
    ; Auto-dimension with default upper bound 10 (count = 11 - RT_OPT_BASE)!
    LDA RT_OPT_BASE
    MOV B, A
    MVI A, 11
    SUB B
    MOV E, A
    MVI D, 0
    LXI H, 1
    LDA .REQ_NDIMS
    CPI 1
    JZ .DO_AUTO
    MOV L, E
    MOV H, D
.DO_AUTO:
    CALL CREATE_ARRAY
.ARR_OK:
    ; HL -> [total_bytes(2), ndims(1), d1(2), d2(2), data...]
    INX H
    INX H
    MOV A, M                    ; ndims
    INX H
    MOV E, M
    INX H
    MOV D, M                    ; DE = d1
    INX H
    SHLD .TMP_PTR               ; points at d2
    PUSH D                      ; Save d1
    MOV E, M
    INX H
    MOV D, M                    ; DE = d2
    INX H                       ; HL -> data start!
    SHLD .DATA_PTR
    POP H                       ; HL = d1, DE = d2
    SHLD .CUR_D1
    XCHG
    SHLD .CUR_D2
    POP D                       ; DE = idx2
    POP H                       ; HL = idx1
    ; Subtract RT_OPT_BASE (0 or 1) from idx1 and idx2!
    LDA RT_OPT_BASE
    ORA A
    JZ .NO_BASE_SUB
    DCX H
    DCX D
.NO_BASE_SUB:
    ; Bounds check: 0 <= idx1 < d1
    MOV A, H
    ORA A
    JM ERR_BS                   ; Bad subscript
    PUSH D
    XCHG                        ; DE = idx1
    LHLD .CUR_D1
    CALL RT_ICMP                ; idx1 vs d1
    JNC ERR_BS                  ; idx1 >= d1
    XCHG                        ; HL = idx1
    POP D                       ; DE = idx2
    ; Bounds check: 0 <= idx2 < d2
    MOV A, D
    ORA A
    JM ERR_BS
    PUSH H                      ; Save idx1
    LHLD .CUR_D2
    CALL RT_ICMP                ; idx2 vs d2
    JNC ERR_BS
    ; Compute linear index = idx1 * d2 + idx2
    POP H                       ; HL = idx1
    PUSH D                      ; Save idx2
    XCHG
    LHLD .CUR_D2
    CALL RT_IMUL                ; HL = idx1 * d2
    POP D                       ; DE = idx2
    DAD D                       ; HL = linear index
    ; Offset = index * (2 if TY_INT else 4)
    LDA IDENT_TYPE
    CPI TY_INT
    JZ .OFF2
    DAD H
    DAD H
    XCHG
    LHLD .DATA_PTR
    DAD D
    LDA IDENT_TYPE
    MVI B, 0
    RET
.OFF2:
    DAD H
    XCHG
    LHLD .DATA_PTR
    DAD D
    MVI A, TY_INT
    MVI B, 1
    RET

.REQ_NDIMS: DB 0
.TMP_PTR:   DW 0
.DATA_PTR:  DW 0
.CUR_D1:    DW 0
.CUR_D2:    DW 0

; Clean push/pop of IDENT_LEN + IDENT_TYPE + IDENT_BUF (18 bytes) on dedicated IDENT_STK
PUSH_IDENT:
    PUSH H
    PUSH D
    PUSH B
    LHLD IDENT_STK_SP
    XCHG                        ; DE = dest on IDENT_STK
    LXI H, IDENT_LEN
    MVI B, 18
.PL:
    MOV A, M
    STAX D
    INX H
    INX D
    DCR B
    JNZ .PL
    XCHG
    SHLD IDENT_STK_SP
    POP B
    POP D
    POP H
    RET

POP_IDENT:
    PUSH H
    PUSH D
    PUSH B
    LHLD IDENT_STK_SP
    LXI D, -18
    DAD D
    SHLD IDENT_STK_SP
    LXI D, IDENT_LEN
    MVI B, 18
.QL:
    MOV A, M
    STAX D
    INX H
    INX D
    DCR B
    JNZ .QL
    POP B
    POP D
    POP H
    RET

IDENT_STK_SP:   DW IDENT_STK
IDENT_STK:      DS 54           ; 3 nested array subscript levels * 18 bytes

; ----------------------------------------------------------------------------
; ERASE_ARRAY: Erase array described by IDENT_* from unified heap, compacting
; remaining heap records down to reclaim RAM. Returns CY=1 if not found (?FC).
; ----------------------------------------------------------------------------
ERASE_ARRAY:
    CALL FIND_ARRAY
    JNC .EA_NF
    ; HL -> [total_bytes(2), ndims(1), d1(2), d2(2), data...]
    PUSH H                      ; Save meta ptr
    ; dst = meta - (1 + IDENT_LEN)
    LDA IDENT_LEN
    INR A
    MOV C, A
    MVI B, 0
    MOV A, L
    SUB C
    MOV E, A
    MOV A, H
    SBB B
    MOV D, A                    ; DE = dst (record_start)
    POP H                       ; HL = meta ptr
    MOV C, M
    INX H
    MOV B, M                    ; BC = total_data_bytes
    INX H                       ; meta + 2
    INX H                       ; meta + 3
    INX H                       ; meta + 4
    INX H                       ; meta + 5
    INX H                       ; meta + 6
    INX H                       ; meta + 7 = data start
    DAD B                       ; HL = src = record_end!
    ; Copy [src .. HEAP_END] (inclusive of trailing 00H sentinel) to DE (dst)
    ; Count = (HEAP_END - src) + 1
    PUSH H                      ; Save src
    XCHG
    SHLD .EA_DST                ; Save dst
    XCHG
    ; Compute count BC = HEAP_END - src + 1
    LHLD HEAP_END
    POP D                       ; DE = src
    MOV A, L
    SUB E
    MOV C, A
    MOV A, H
    SBB D
    MOV B, A
    INX B                       ; BC = byte count (at least 1 for sentinel 00H!)
    LHLD .EA_DST
    XCHG                        ; HL = src, DE = dst
.EA_CP:
    MOV A, M
    STAX D
    INX H
    INX D
    DCX B
    MOV A, B
    ORA C
    JNZ .EA_CP
    ; New HEAP_END = dst - 1 (points to the copied 00H sentinel)
    DCX D
    XCHG
    SHLD HEAP_END
    LXI D, 64
    DAD D
    SHLD STR_LIMIT
    ORA A                       ; CY=0
    RET
.EA_NF:
    STC
    RET
.EA_DST: DW 0

; ----------------------------------------------------------------------------
; VARS_ENUM_STRS: String GC root enumerator for GBASIC.COM!
; Walks unified variable/array heap [HEAP_START..HEAP_END), invoking visitor
; callback (passed in HL) with HL = pointer to each 4-byte string descriptor.
; ----------------------------------------------------------------------------
VARS_ENUM_STRS:
    SHLD .VE_CB
    LHLD HEAP_START
.VE_LOOP:
    MOV A, M                    ; Byte 0: (is_arr<<7)|(type<<5)|name_len, or 0=end
    ORA A
    RZ
    MOV B, A                    ; Save header byte
    ANI 1FH                     ; name_len (1..16)
    INR A                       ; +1 for header byte
    MOV E, A
    MVI D, 0
    DAD D                       ; HL -> payload (scalar val OR array meta)
    MOV A, B
    ORA A
    JM .VE_ARR
    ; Scalar: type in bits 6..5
    ANI 60H
    CPI TY_STR << 5
    JNZ .VE_SC_SKIP
    PUSH H
    CALL .VE_CALL
    POP H
.VE_SC_SKIP:
    LXI D, 4
    DAD D
    JMP .VE_LOOP
.VE_ARR:
    ; Array: [total_bytes(2), ndims(1), d1(2), d2(2), elements...]
    PUSH B                      ; Save header byte in B
    MOV E, M
    INX H
    MOV D, M                    ; DE = total_bytes
    LXI B, 6
    DAD B                       ; HL = elements start (+7 from payload start)
    PUSH H                      ; Save elements start
    DAD D                       ; HL = next_rec (elements + total_bytes)
    POP D                       ; DE = elements start, HL = next_rec
    POP B                       ; Restore header byte in B
    MOV A, B
    ANI 60H
    CPI TY_STR << 5
    JNZ .VE_LOOP                ; Not a string array -> skip straight to next_rec!
    ; Walk string array descriptors from DE up to next_rec (HL) in steps of 4
    MOV B, H
    MOV C, L                    ; BC = next_rec (end_ptr)
    XCHG                        ; HL = cur element desc ptr
.VE_EL:
    MOV A, L
    CMP C
    JNZ .VE_DO_EL
    MOV A, H
    CMP B
    JZ .VE_LOOP                 ; Reached next_rec (HL == BC)!
.VE_DO_EL:
    PUSH B
    PUSH H
    CALL .VE_CALL
    POP H
    LXI D, 4
    DAD D
    POP B
    JMP .VE_EL
.VE_CALL:
    XCHG                        ; DE = desc_ptr
    LHLD .VE_CB
    XCHG                        ; HL = desc_ptr, DE = callback
    PUSH D
    RET
.VE_CB: DW 0
