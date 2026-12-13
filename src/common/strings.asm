; ============================================================================
; Dynamic String Pool & MBASIC-80 String Functions (Intel 8080)
; String Descriptor (4 bytes): [len (1B), 0 (1B), ptr_lo (1B), ptr_hi (1B)]
; String Heap: grows downward from STR_TOP toward STR_LIMIT (VAR_END).
; ============================================================================

STR_TOP:        DW 9E00H        ; Top of string pool (set at runtime from TPA)
STR_PTR:        DW 9E00H        ; Current allocation cursor (grows downward)
STR_LIMIT:      DW 4000H        ; Lower bound (VAR_END + safety margin)

; Temporary string descriptors (ring of 4 so nested exprs like LEFT$(A$,2)+RIGHT$(B$,2) work!)
STR_RING_IDX:   DB 0
STR_RING:       DS 16           ; 4 descriptors * 4 bytes each
STR_NUMBUF:     DS 24           ; Scratch ASCII buffer for STR$/HEX$

; ----------------------------------------------------------------------------
; RT_STR_INIT: Initialize string pool top (HL = top, DE = limit)
; ----------------------------------------------------------------------------
RT_STR_INIT:
    SHLD STR_TOP
    SHLD STR_PTR
    XCHG
    SHLD STR_LIMIT
    JMP RT_STR_CLR_RING

; ----------------------------------------------------------------------------
; RT_STR_RESET: Reset string pool pointer to STR_TOP (e.g., on CLEAR/RUN)
; ----------------------------------------------------------------------------
RT_STR_RESET:
    LHLD STR_TOP
    SHLD STR_PTR
RT_STR_CLR_RING:
    XRA A
    STA STR_RING_IDX
    LXI H, STR_RING
    MVI B, 16
.CR:
    MOV M, A
    INX H
    DCR B
    JNZ .CR
    RET

; ----------------------------------------------------------------------------
; RT_STR_TEMP_DESC: Return HL = next temporary 4-byte string descriptor slot
; Preserves BC, DE, A
; ----------------------------------------------------------------------------
RT_STR_TEMP_DESC:
    PUSH PSW
    PUSH D
    LDA STR_RING_IDX
    INR A
    ANI 03H
    STA STR_RING_IDX
    ADD A
    ADD A                       ; * 4
    MOV E, A
    MVI D, 0
    LXI H, STR_RING
    DAD D
    POP D
    POP PSW
    RET

; ----------------------------------------------------------------------------
; RT_SALLOC: Allocate A bytes on string pool (auto-triggers RT_STR_GC on OOM!).
; Returns: DE = allocated buffer address, CY=1 if truly out of string space.
; Preserves: A
; ----------------------------------------------------------------------------
RT_SALLOC:
    ORA A
    JNZ .NZ
    LHLD STR_PTR
    XCHG
    ORA A                       ; CY=0
    RET
.NZ:
    PUSH PSW
    CALL .TRY_ALLOC
    JNC .OK
    ; Out of space: run Mark-Compact Garbage Collector and retry once!
    POP PSW
    PUSH PSW
    CALL RT_STR_GC
    POP PSW
    PUSH PSW
    CALL .TRY_ALLOC
    JNC .OK
    POP PSW
    STC
    RET
.OK:
    POP PSW
    ORA A                       ; CY=0
    RET
.TRY_ALLOC:
    MOV E, A
    MVI D, 0
    LHLD STR_PTR
    MOV A, L
    SUB E
    MOV L, A
    MOV A, H
    SBB D
    MOV H, A
    RC                          ; Underflowed below 0000H!
    XCHG                        ; DE = new STR_PTR
    LHLD STR_LIMIT
    MOV A, E
    SUB L
    MOV A, D
    SBB H
    RC                          ; DE < STR_LIMIT -> OOM
    XCHG
    SHLD STR_PTR
    XCHG                        ; Return address in DE
    ORA A                       ; CY=0
    RET

; ----------------------------------------------------------------------------
; RT_SMK_LIT: Build temp string descriptor for literal at (HL), length A.
; (Points directly at literal in ROM/program memory, zero copy!)
; Returns: HL = descriptor pointer. Preserves DE, BC.
; ----------------------------------------------------------------------------
RT_SMK_LIT:
    PUSH D
    XCHG                        ; DE = literal ptr
    CALL RT_STR_TEMP_DESC       ; HL = desc
    PUSH H
    MOV M, A                    ; len
    INX H
    MVI M, 0
    INX H
    MOV M, E                    ; ptr_lo
    INX H
    MOV M, D                    ; ptr_hi
    POP H
    POP D
    RET

; ----------------------------------------------------------------------------
; RT_SCOPY: Copy string descriptor at (HL) into newly allocated pool space.
; GC-safe: keeps descriptor pointer HL across RT_SALLOC (reads ptr AFTER GC!).
; Returns: HL = new temp descriptor (CY=1 if OOM).
; ----------------------------------------------------------------------------
RT_SCOPY:
    PUSH H                      ; Save descriptor pointer (NOT raw data ptr!)
    MOV A, M                    ; len
    CALL RT_SALLOC              ; DE = dest buf (may trigger RT_STR_GC!)
    POP H                       ; HL = descriptor (updated if GC ran!)
    RC
    PUSH D                      ; Save dest buf
    PUSH PSW                    ; Save len
    ORA A
    JZ .DONE_CP
    INX H
    INX H
    MOV C, M
    INX H
    MOV H, M
    MOV L, C                    ; HL = current (post-GC!) src ptr
    MOV C, A
.CP_LOOP:
    MOV A, M
    STAX D
    INX H
    INX D
    DCR C
    JNZ .CP_LOOP
.DONE_CP:
    POP PSW                     ; A = len
    POP D                       ; DE = dest buf
    CALL RT_STR_TEMP_DESC
    PUSH H
    MOV M, A
    INX H
    MVI M, 0
    INX H
    MOV M, E
    INX H
    MOV M, D
    POP H
    ORA A
    RET

; ----------------------------------------------------------------------------
; RT_SCAT: Concatenate string descriptor (DE) + string descriptor (HL).
; Returns: HL = new temp descriptor (CY=1 if length > 255 or OOM).
; ----------------------------------------------------------------------------
RT_SCAT:
    PUSH D                      ; Save left desc
    PUSH H                      ; Save right desc
    LDAX D                      ; left len
    ADD M                       ; total len
    JC .TOO_LONG
    PUSH PSW                    ; Save total len
    CALL RT_SALLOC              ; DE = dest buf
    JC .OOM
    POP PSW                     ; A = total len
    POP H                       ; HL = right desc
    POP B                       ; BC = left desc
    PUSH D                      ; Save dest buf start
    PUSH PSW                    ; Save total len
    PUSH H                      ; Save right desc
    ; Copy left string (desc in BC) -> (DE)
    MOV H, B
    MOV L, C
    MOV C, M                    ; left len
    INX H
    INX H
    MOV A, M
    INX H
    MOV H, M
    MOV L, A                    ; HL = left data
    MOV A, C
    ORA A
    JZ .DO_RIGHT
.L_CP:
    MOV A, M
    STAX D
    INX H
    INX D
    DCR C
    JNZ .L_CP
.DO_RIGHT:
    POP H                       ; HL = right desc
    MOV C, M                    ; right len
    INX H
    INX H
    MOV A, M
    INX H
    MOV H, M
    MOV L, A                    ; HL = right data
    MOV A, C
    ORA A
    JZ .DONE
.R_CP:
    MOV A, M
    STAX D
    INX H
    INX D
    DCR C
    JNZ .R_CP
.DONE:
    POP PSW                     ; A = total len
    POP D                       ; DE = dest buf start
    CALL RT_STR_TEMP_DESC
    PUSH H
    MOV M, A
    INX H
    MVI M, 0
    INX H
    MOV M, E
    INX H
    MOV M, D
    POP H
    ORA A
    RET
.OOM:
    POP PSW
.TOO_LONG:
    POP H
    POP D
    STC
    RET

; ----------------------------------------------------------------------------
; RT_SCMP: Lexicographically compare string (DE) vs string (HL).
; Returns: Z=1 if equal, CY=1 if (DE) < (HL), CY=0 & Z=0 if (DE) > (HL)
; ----------------------------------------------------------------------------
RT_SCMP:
    LDAX D                      ; B = len1
    MOV B, A
    MOV C, M                    ; C = len2
    ; Load ptr1 -> DE, ptr2 -> HL
    INX D
    INX D
    LDAX D
    PUSH PSW
    INX D
    LDAX D
    MOV D, A
    POP PSW
    MOV E, A                    ; DE = ptr1
    INX H
    INX H
    MOV A, M
    INX H
    MOV H, M
    MOV L, A                    ; HL = ptr2
.CLOOP:
    MOV A, B
    ORA A
    JZ .END1
    MOV A, C
    ORA A
    JZ .GT                      ; len1 > 0, len2 == 0 -> s1 > s2
    LDAX D
    CMP M
    RNZ                         ; Flags already reflect s1[i] - s2[i]!
    INX D
    INX H
    DCR B
    DCR C
    JMP .CLOOP
.END1:
    MOV A, C
    ORA A
    RZ                          ; Both ended -> Z=1, CY=0
    ; s1 ended first -> s1 < s2
    MVI A, 1
    ORA A                       ; Z=0
    STC                         ; CY=1
    RET
.GT:
    MVI A, 1
    ORA A                       ; Z=0, CY=0
    RET

; ----------------------------------------------------------------------------
; RT_SPRINT: Print string descriptor at (HL) to console
; ----------------------------------------------------------------------------
RT_SPRINT:
    MOV B, M
    INX H
    INX H
    MOV A, M
    INX H
    MOV H, M
    MOV L, A
    JMP RT_PUTS_LEN

; ----------------------------------------------------------------------------
; RT_SLEFT: LEFT$(desc HL, n A) -> returns temp desc in HL
; ----------------------------------------------------------------------------
RT_SLEFT:
    MOV B, M                    ; orig len
    CMP B
    JC .USE_A
    MOV A, B                    ; clamp n = min(n, len)
.USE_A:
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M                    ; DE = orig ptr
    XCHG                        ; HL = ptr
    JMP RT_SMK_LIT

; ----------------------------------------------------------------------------
; RT_SRIGHT: RIGHT$(desc HL, n A) -> returns temp desc in HL
; ----------------------------------------------------------------------------
RT_SRIGHT:
    MOV B, M                    ; orig len
    CMP B
    JC .USE_A
    MOV A, B                    ; clamp n = min(n, len)
.USE_A:
    MOV C, A                    ; C = result len
    MOV A, B
    SUB C                       ; A = offset = orig_len - n
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M                    ; DE = orig ptr
    MOV L, A
    MVI H, 0
    DAD D                       ; HL = orig ptr + offset
    MOV A, C
    JMP RT_SMK_LIT

; ----------------------------------------------------------------------------
; RT_SMID: MID$(desc HL, start B (1-based), count C) -> returns temp desc in HL
; ----------------------------------------------------------------------------
RT_SMID:
    MOV A, B
    ORA A
    JZ .EMPTY                   ; start == 0 -> empty
    DCR B                       ; 0-based start
    MOV A, M                    ; orig len
    SUB B                       ; remaining = orig_len - start0
    JC .EMPTY
    JZ .EMPTY
    ; result len = min(remaining, C)
    CMP C
    JC .USE_REM
    MOV A, C
.USE_REM:
    MOV C, A                    ; C = result len
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    MOV L, B
    MVI H, 0
    DAD D                       ; HL = orig ptr + start0
    MOV A, C
    JMP RT_SMK_LIT
.EMPTY:
    XRA A
    LXI H, 0
    JMP RT_SMK_LIT

; ----------------------------------------------------------------------------
; RT_SCHR: CHR$(A) -> returns 1-byte temp string descriptor in HL
; ----------------------------------------------------------------------------
RT_SCHR:
    PUSH PSW
    MVI A, 1
    CALL RT_SALLOC
    POP PSW
    STAX D
    XCHG
    MVI A, 1
    JMP RT_SMK_LIT

; ----------------------------------------------------------------------------
; RT_SSTRING: STRING$(count B, char C) -> returns temp string descriptor in HL
; ----------------------------------------------------------------------------
RT_SSTRING:
    MOV A, B
    CALL RT_SALLOC
    RC
    PUSH D
    PUSH B
    MOV A, B
    ORA A
    JZ .DONE
.FILL:
    MOV A, C
    STAX D
    INX D
    DCR B
    JNZ .FILL
.DONE:
    POP B
    POP H
    MOV A, B
    JMP RT_SMK_LIT

; ----------------------------------------------------------------------------
; RT_SINSTR: INSTR(start B (1-based), haystack desc DE, needle desc HL)
; Returns HL = 1-based index (0 if not found).
; ----------------------------------------------------------------------------
RT_SINSTR:
    MOV A, B
    ORA A
    JNZ .ST_OK
    MVI B, 1
.ST_OK:
    DCR B                       ; 0-based start
    LDAX D                      ; hay_len
    MOV C, A
    MOV A, M                    ; needle_len
    ORA A
    JNZ .N_NZ
    ; Empty needle -> returns start (if <= hay_len+1) else 0
    MOV A, B
    CMP C
    JC .RET_B1
    JZ .RET_B1
    LXI H, 0
    RET
.RET_B1:
    INR B
    MOV L, B
    MVI H, 0
    RET
.N_NZ:
    ; Save needle_len and needle_ptr
    STA .NLEN
    INX H
    INX H
    MOV A, M
    INX H
    MOV H, M
    MOV L, A
    SHLD .NPTR
    ; Save hay_len and hay_ptr
    MOV A, C
    STA .HLEN
    INX D
    INX D
    LDAX D
    MOV L, A
    INX D
    LDAX D
    MOV H, A
    SHLD .HPTR
    ; Loop pos = B while pos + nlen <= hlen
.OLOOP:
    LDA .NLEN
    ADD B
    JC .NOT_FOUND
    MOV C, A
    LDA .HLEN
    CMP C
    JC .NOT_FOUND               ; pos + nlen > hlen
    ; Compare nlen bytes at hptr+pos vs nptr
    PUSH B
    LHLD .HPTR
    MOV E, B
    MVI D, 0
    DAD D                       ; HL = hptr + pos
    XCHG                        ; DE = hptr + pos
    LHLD .NPTR                  ; HL = nptr
    LDA .NLEN
    MOV C, A
.ILOOP:
    LDAX D
    CMP M
    JNZ .MISMATCH
    INX D
    INX H
    DCR C
    JNZ .ILOOP
    ; Found! Return pos + 1
    POP B
    INR B
    MOV L, B
    MVI H, 0
    RET
.MISMATCH:
    POP B
    INR B
    JMP .OLOOP
.NOT_FOUND:
    LXI H, 0
    RET
.NLEN:  DB 0
.HLEN:  DB 0
.NPTR:  DW 0
.HPTR:  DW 0

; ----------------------------------------------------------------------------
; RT_MKI_S: Convert 16-bit int HL into 2-byte binary string -> desc in HL
; ----------------------------------------------------------------------------
RT_MKI_S:
    PUSH H
    MVI A, 2
    CALL RT_SALLOC              ; DE = data ptr
    POP H
    RC
    MOV A, L
    STAX D
    INX D
    MOV A, H
    STAX D
    DCX D
    XCHG                        ; HL = data ptr
    MVI A, 2
    JMP RT_SMK_LIT

; ----------------------------------------------------------------------------
; RT_MKS_S: Convert 4-byte MBF32 in FAC into 4-byte binary string -> desc in HL
; ----------------------------------------------------------------------------
RT_MKS_S:
    MVI A, 4
    CALL RT_SALLOC              ; DE = data ptr
    RC
    PUSH D
    LXI H, FAC
    CALL RT_FMOV4
    POP H                       ; HL = data ptr
    MVI A, 4
    JMP RT_SMK_LIT

; ----------------------------------------------------------------------------
; RT_CVI: Convert >=2-byte string desc HL into 16-bit int in HL (CY=1 if len<2)
; ----------------------------------------------------------------------------
RT_CVI:
    MOV A, M
    CPI 2
    RC                          ; CY=1 -> ?FC Error
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M                    ; DE = data ptr
    XCHG
    MOV E, M
    INX H
    MOV D, M
    XCHG
    ORA A                       ; CY=0
    RET

; ----------------------------------------------------------------------------
; RT_CVS: Convert >=4-byte string desc HL into MBF32 in FAC (CY=1 if len<4)
; ----------------------------------------------------------------------------
RT_CVS:
    MOV A, M
    CPI 4
    RC
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    XCHG                        ; HL = data ptr
    LXI D, FAC
    CALL RT_FMOV4
    ORA A
    RET

; ----------------------------------------------------------------------------
; RT_SINPUT: Read A (0..255) raw chars from console (no echo) -> string desc HL.
; Returns CY=1 if out of string space.
; ----------------------------------------------------------------------------
RT_SINPUT:
    ORA A
    JNZ .NZ
    LXI H, 0
    JMP RT_SMK_LIT
.NZ:
    MOV B, A
    PUSH B
    CALL RT_SALLOC              ; DE = buf
    POP B
    RC
    PUSH D
    PUSH B
.LOOP:
    CALL RT_INKEY_WAIT
    STAX D
    INX D
    DCR B
    JNZ .LOOP
    POP B
    POP H
    MOV A, B
    JMP RT_SMK_LIT

; ----------------------------------------------------------------------------
; RT_MID_ASSIGN: MID$(target_slot HL, start D (1-based), max_len E) = src desc BC
; Replaces bytes in a writable copy of target_slot without changing target length.
; Returns CY=1 if start == 0 or start > target_len or out of string space.
; ----------------------------------------------------------------------------
RT_MID_ASSIGN:
    MOV A, D
    ORA A
    JZ .MA_ERR                  ; start == 0 -> ?FC Error
    MOV A, M                    ; A = target_len
    CMP D
    JC .MA_ERR                  ; start > target_len -> ?FC Error
    ; Save params
    SHLD RT_MA_SLOT
    MOV A, D
    DCR A
    STA RT_MA_OFF                 ; 0-based offset
    MOV A, E
    STA RT_MA_MAX
    MOV H, B
    MOV L, C
    SHLD RT_MA_SRC
    ; Make writable copy of target string on string heap
    LHLD RT_MA_SLOT
    CALL RT_SCOPY
    RC                          ; Out of string space
    ; Copy new descriptor back into target slot
    XCHG
    LHLD RT_MA_SLOT
    XCHG                        ; HL = copied desc, DE = target_slot
    CALL RT_FMOV4
    ; Compute copy_len = min(target_len - off, max_len, src_len)
    LHLD RT_MA_SLOT
    MOV A, M                    ; target_len
    LXI H, RT_MA_OFF
    SUB M                       ; A = target_len - off
    LXI H, RT_MA_MAX
    CMP M
    JC .MA_C1
    MOV A, M
.MA_C1:
    LHLD RT_MA_SRC
    CMP M                       ; M = src_len
    JC .MA_C2
    MOV A, M
.MA_C2:
    ORA A
    RZ                          ; 0 chars to copy -> done (CY=0)
    MOV B, A                    ; B = copy_len
    ; DE = dest_data + off
    LHLD RT_MA_SLOT
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M
    LDA RT_MA_OFF
    ADD E
    MOV E, A
    JNC .MA_NC
    INR D
.MA_NC:
    ; HL = src_data
    LHLD RT_MA_SRC
    INX H
    INX H
    MOV A, M
    INX H
    MOV H, M
    MOV L, A
.MA_CP:
    MOV A, M
    STAX D
    INX H
    INX D
    DCR B
    JNZ .MA_CP
    ORA A                       ; CY=0
    RET
.MA_ERR:
    STC
    RET
RT_MA_SLOT: DW 0
RT_MA_SRC:  DW 0
RT_MA_OFF:  DB 0
RT_MA_MAX:  DB 0

; ----------------------------------------------------------------------------
; RT_LSET / RT_RSET: Left- or Right-justify src desc DE into target_slot HL
; keeping target_slot's existing length (space-padded or truncated on right).
; If target_slot[1] == 01H (FIELD buffer variable), writes IN-PLACE directly
; into the random-access file buffer without allocating from the string heap!
; ----------------------------------------------------------------------------
RT_LSET:
    XRA A
    JMP RT_LRSET_COMMON
RT_RSET:
    MVI A, 1
RT_LRSET_COMMON:
    STA .LR_MODE
    SHLD RT_MA_SLOT
    XCHG
    SHLD RT_MA_SRC
    LHLD RT_MA_SLOT
    MOV A, M                    ; A = field length
    ORA A
    RZ                          ; Empty field -> no-op (CY=0)
    STA RT_MA_MAX
    INX H
    MOV A, M                    ; A = flags (01H = FIELD buffer in-place!)
    STA .LR_INPLACE
    ORA A
    JZ .LR_ALLOC
    ; FIELD variable: use existing buffer pointer directly!
    INX H
    MOV E, M
    INX H
    MOV D, M                    ; DE = existing FIELD buffer ptr
    JMP .LR_HAVE_BUF
.LR_ALLOC:
    LDA RT_MA_MAX
    CALL RT_SALLOC              ; DE = new field buffer of length RT_MA_MAX
    RC
.LR_HAVE_BUF:
    PUSH D                      ; Save buffer start
    ; Fill buffer with spaces
    LDA RT_MA_MAX
    MOV B, A
    MVI A, ' '
.LR_SP:
    STAX D
    INX D
    DCR B
    JNZ .LR_SP
    ; copy_len = min(field_len, src_len)
    LHLD RT_MA_SRC
    MOV A, M                    ; src_len
    LXI H, RT_MA_MAX
    CMP M
    JC .LR_CL
    MOV A, M
.LR_CL:
    POP D                       ; DE = buf start
    PUSH D                      ; Keep buf start on stack
    ORA A
    JZ .LR_DONE
    MOV B, A                    ; B = copy_len
    ; If RSET (mode == 1): DE += (field_len - copy_len)
    LDA .LR_MODE
    ORA A
    JZ .LR_COPY
    LDA RT_MA_MAX
    SUB B
    ADD E
    MOV E, A
    JNC .LR_COPY
    INR D
.LR_COPY:
    LHLD RT_MA_SRC
    INX H
    INX H
    MOV A, M
    INX H
    MOV H, M
    MOV L, A
.LR_CP:
    MOV A, M
    STAX D
    INX H
    INX D
    DCR B
    JNZ .LR_CP
.LR_DONE:
    POP H                       ; HL = buf start
    LDA .LR_INPLACE
    ORA A
    JNZ .LR_RET_OK              ; In-place FIELD buffer: descriptor stays unchanged!
    LDA RT_MA_MAX
    CALL RT_SMK_LIT             ; HL = temp desc
    XCHG
    LHLD RT_MA_SLOT
    XCHG
    CALL RT_FMOV4
.LR_RET_OK:
    ORA A                       ; CY=0
    RET
.LR_MODE:    DB 0
.LR_INPLACE: DB 0

; ============================================================================
; RT_STR_GC: High-Water Mark-Compact String Garbage Collector (zero scratch RAM)
; Compacts all live strings in [STR_PTR..STR_TOP) upward to STR_TOP, updating
; all string variable/array/STR_RING descriptors (including substring slices!)
; while skipping literals (< STR_PTR) and FIELD buffer vars (flags != 0).
; Preserves AF, BC, DE, HL.
; ============================================================================

; Host descriptor enumerator hook (patched by GBASIC_START / RT_STARTUP)
; Called with HL = visitor callback; host invokes visitor(HL=desc_ptr) for each var/array desc.
STR_ENUM_VEC:   DB 0C3H
STR_ENUM_PTR:   DW STR_ENUM_NOP
STR_ENUM_NOP:   RET

GC_NEW_TOP:     DW 0
GC_BEST_PTR:    DW 0
GC_BEST_END:    DW 0
GC_BEST_LEN:    DB 0
GC_DELTA:       DW 0
GC_CUR_LEN:     DB 0
GC_CUR_PTR:     DW 0
GC_VISITOR:     DW 0

RT_STR_GC:
    PUSH PSW
    PUSH B
    PUSH D
    PUSH H
    ; If no host enumerator registered, do nothing
    LHLD STR_ENUM_PTR
    LXI D, STR_ENUM_NOP
    MOV A, L
    CMP E
    JNZ .GC_START
    MOV A, H
    CMP D
    JZ .GC_EXIT
.GC_START:
    LHLD STR_TOP
    SHLD GC_NEW_TOP
.GC_PASS:
    LXI H, 0
    SHLD GC_BEST_PTR
    SHLD GC_BEST_END
    XRA A
    STA GC_BEST_LEN
    ; Pass 1: find live string with highest end_addr <= GC_NEW_TOP (tie -> largest len)
    LXI H, GC_VISIT_FIND
    CALL GC_ENUM_ALL
    LHLD GC_BEST_END
    MOV A, H
    ORA L
    JZ .GC_DONE
    ; Compute dest = GC_NEW_TOP - GC_BEST_LEN
    LDA GC_BEST_LEN
    MOV E, A
    MVI D, 0
    LHLD GC_NEW_TOP
    MOV A, L
    SUB E
    MOV L, A
    MOV A, H
    SBB D
    MOV H, A                    ; HL = dest
    PUSH H                      ; Save dest (becomes next GC_NEW_TOP)
    ; Compute delta = dest - GC_BEST_PTR
    XCHG                        ; DE = dest
    LHLD GC_BEST_PTR
    MOV A, E
    SUB L
    MOV L, A
    MOV A, D
    SBB H
    MOV H, A
    SHLD GC_DELTA
    MOV A, H
    ORA L
    JZ .GC_NEXT_TOP             ; Already in place!
    ; Copy GC_BEST_LEN bytes backwards from GC_BEST_END-1 -> GC_NEW_TOP-1
    LHLD GC_NEW_TOP
    DCX H
    XCHG                        ; DE = GC_NEW_TOP - 1
    LHLD GC_BEST_END
    DCX H                       ; HL = GC_BEST_END - 1
    LDA GC_BEST_LEN
    MOV B, A
.GC_CP:
    MOV A, M
    STAX D
    DCX H
    DCX D
    DCR B
    JNZ .GC_CP
    ; Pass 2: shift all descriptors pointing inside [GC_BEST_PTR..GC_BEST_END) by +GC_DELTA
    LXI H, GC_VISIT_FIX
    CALL GC_ENUM_ALL
.GC_NEXT_TOP:
    POP H
    SHLD GC_NEW_TOP
    JMP .GC_PASS
.GC_DONE:
    LHLD GC_NEW_TOP
    SHLD STR_PTR
.GC_EXIT:
    POP H
    POP D
    POP B
    POP PSW
    RET

; Call visitor in HL for all 4 STR_RING slots, then host variables/arrays
GC_ENUM_ALL:
    SHLD GC_VISITOR
    LXI H, STR_RING
    MVI B, 4
.RL:
    PUSH B
    PUSH H
    CALL GC_CALL_VIS
    POP H
    LXI D, 4
    DAD D
    POP B
    DCR B
    JNZ .RL
    LHLD GC_VISITOR
    JMP STR_ENUM_VEC

GC_CALL_VIS:
    XCHG                        ; DE = desc_ptr
    LHLD GC_VISITOR
    XCHG                        ; HL = desc_ptr, DE = visitor
    PUSH D
    RET                         ; Tail-call visitor(HL = desc_ptr)!

; Visitor 1: check if descriptor at (HL) is highest live string in [STR_PTR..GC_NEW_TOP]
GC_VISIT_FIND:
    MOV A, M                    ; len
    ORA A
    RZ
    STA GC_CUR_LEN
    INX H
    MOV A, M                    ; flags (must be 0; 01H = FIELD buffer!)
    ORA A
    RNZ
    INX H
    MOV E, M
    INX H
    MOV D, M                    ; DE = ptr
    ; Check ptr >= STR_PTR (unsigned)
    LHLD STR_PTR
    MOV A, D
    CMP H
    RC
    JNZ .F1
    MOV A, E
    CMP L
    RC
.F1:
    ; Check ptr < GC_NEW_TOP (unsigned)
    LHLD GC_NEW_TOP
    MOV A, D
    CMP H
    JC .F2
    RNZ
    MOV A, E
    CMP L
    RNC
.F2:
    XCHG
    SHLD GC_CUR_PTR             ; Save ptr
    ; Compute end = ptr + len (16-bit unsigned)
    LDA GC_CUR_LEN
    MOV E, A
    MVI D, 0
    DAD D                       ; HL = end
    RC                          ; Wrapped past FFFFH
    ; Check end <= GC_NEW_TOP (i.e. GC_NEW_TOP >= end)
    XCHG                        ; DE = end
    LHLD GC_NEW_TOP
    MOV A, H
    CMP D
    RC
    JNZ .F3
    MOV A, L
    CMP E
    RC
.F3:
    ; Compare DE (end) vs GC_BEST_END
    LHLD GC_BEST_END
    MOV A, D
    CMP H
    RC                          ; end < best_end
    JNZ .F_WIN
    MOV A, E
    CMP L
    RC
    JNZ .F_WIN
    ; Tie on end: prefer LARGEST len (smallest start ptr -> whole parent block!)
    LDA GC_BEST_LEN
    MOV B, A
    LDA GC_CUR_LEN
    CMP B
    RC
    RZ
.F_WIN:
    XCHG
    SHLD GC_BEST_END
    LHLD GC_CUR_PTR
    SHLD GC_BEST_PTR
    LDA GC_CUR_LEN
    STA GC_BEST_LEN
    RET

; Visitor 2: if descriptor at (HL) has flags==0, len>0, and ptr in [GC_BEST_PTR..GC_BEST_END),
; add GC_DELTA to descriptor's ptr!
GC_VISIT_FIX:
    MOV A, M                    ; len
    ORA A
    RZ
    INX H
    MOV A, M                    ; flags
    ORA A
    RNZ
    INX H                       ; HL -> ptr_lo
    MOV E, M
    INX H
    MOV D, M                    ; DE = ptr
    DCX H
    PUSH H                      ; Save &desc.ptr_lo
    ; Check ptr >= GC_BEST_PTR
    LHLD GC_BEST_PTR
    MOV A, D
    CMP H
    JC .X_NO
    JNZ .X1
    MOV A, E
    CMP L
    JC .X_NO
.X1:
    ; Check ptr < GC_BEST_END
    LHLD GC_BEST_END
    MOV A, D
    CMP H
    JC .X_YES
    JNZ .X_NO
    MOV A, E
    CMP L
    JNC .X_NO
.X_YES:
    ; new_ptr = ptr (DE) + GC_DELTA
    LHLD GC_DELTA
    DAD D
    XCHG                        ; DE = new_ptr
    POP H                       ; HL -> &desc.ptr_lo
    MOV M, E
    INX H
    MOV M, D
    RET
.X_NO:
    POP H
    RET
