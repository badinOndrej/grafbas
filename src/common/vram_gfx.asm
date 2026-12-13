; ============================================================================
; Fast Direct PMD 85-3 Video RAM Graphics Engine (Intel 8080)
; Resolution: 288 x 256 pixels, 48 visible bytes/line, 64-byte stride (C000H-FFFFH)
; - Preserves hidden Monitor/MIKROS scratchpad bytes (xx30H..xx3FH on every line)
; - Safely switches PC4 (AllRAM) via 8255 BSR (08H/09H -> port F7H) around VRAM RMW
; - Uses 288-byte DIV6 and BITMASK lookup tables (zero division in inner loops!)
; ============================================================================

        INCLUDE "font6x8.inc"

; --- Graphics State Variables ---
GFX_COLOR:      DB 0            ; Active color attribute shifted to bits 6..7 (00,40,80,C0)
GFX_MODE:       DB 0            ; 0=SET(OR), 1=XOR, 2=RESET(CLEAR)
GFX_SAVED_PC4:  DB 0            ; Saved bit 4 of port F6H (ROM enable state)
GFX_LAST_X:     DW 0            ; Last graphics cursor X (0..287)
GFX_LAST_Y:     DW 0            ; Last graphics cursor Y (0..255)

; Parameters for LINE / BOX / CIRCLE / PAINT
GFX_X1:         DW 0
GFX_Y1:         DW 0
GFX_X2:         DW 0
GFX_Y2:         DW 0
GFX_R:          DW 0

; Bresenham / Circle scratch
GFX_DX:         DW 0
GFX_DY:         DW 0
GFX_SX:         DW 0
GFX_SY:         DW 0
GFX_ERR:        DW 0
GFX_CX:         DW 0
GFX_CY:         DW 0
GFX_PX:         DW 0
GFX_PY:         DW 0

; Optional WINDOW (wx1, wy1)-(wx2, wy2) world coordinate transform
GFX_WIN_ON:     DB 0            ; 0 = native pixel coords, 1 = WINDOW active
GFX_WX1:        DS 4            ; MBF32 left X
GFX_WY1:        DS 4            ; MBF32 bottom/top Y1
GFX_WSX:        DS 4            ; 287.0 / (wx2 - wx1)
GFX_WSY:        DS 4            ; 255.0 / (wy2 - wy1)

; Dynamic flood-fill stack: borrows up to 128 entries (384 bytes) from free gap
; [STR_PTR - 384 .. STR_PTR) during RT_GPAINT (0 bytes static .COM / RAM cost!)
PAINT_MAX       EQU 128
PAINT_BASE:     DW 0
PAINT_END:      DW 0
PAINT_SP:       DW 0

; ----------------------------------------------------------------------------
; GFX_ENTER_VRAM / GFX_LEAVE_VRAM:
; Safely disconnect PMD-85-3 Monitor ROM at E000H-FFFFH (PC4=0 -> AllRAM)
; so reads from lower screen half (y=128..255) read VRAM instead of ROM!
; Preserves BC, DE, HL.
; ----------------------------------------------------------------------------
GFX_ENTER_VRAM:
    IN PPI_PC
    ANI 10H                     ; Bit 4 = PC4
    STA GFX_SAVED_PC4
    MVI A, BSR_ALLRAM_ON
    OUT PPI_CTRL
    RET

GFX_LEAVE_VRAM:
    LDA GFX_SAVED_PC4
    ORA A
    RZ
    MVI A, BSR_ROM_ON
    OUT PPI_CTRL
    RET

; ----------------------------------------------------------------------------
; RT_GCLS: Clear all 256 visible scanlines (48 bytes/line = 12,288 bytes)
; NEVER touches hidden bytes 48..63 (xx30H..xx3FH)!
; Also resets text cursor to (0,0) and graphics cursor to (0,0).
; ----------------------------------------------------------------------------
RT_GCLS:
    LXI H, VRAM_BASE
    LXI D, 16                   ; Stride gap (64 - 48 = 16 hidden bytes)
    MVI B, 0                    ; 256 lines (0 wraps after 256 DCRs)
    XRA A
.LINE:
    ; Unrolled 8 bytes per loop * 6 = 48 visible bytes (~2.5x faster!)
    MVI C, 6
.COL:
    MOV M, A
    INX H
    MOV M, A
    INX H
    MOV M, A
    INX H
    MOV M, A
    INX H
    MOV M, A
    INX H
    MOV M, A
    INX H
    MOV M, A
    INX H
    MOV M, A
    INX H
    DCR C
    JNZ .COL
    DAD D                       ; Skip 16 hidden bytes!
    DCR B
    JNZ .LINE
    ; Reset text & graphics cursors
    XRA A
    STA RT_CON_COL
    STA RT_CON_ROW
    LXI H, 0
    SHLD GFX_LAST_X
    SHLD GFX_LAST_Y
    RET

; ----------------------------------------------------------------------------
; RT_GCOLOR: Set foreground color attribute (A = 0..3) and mode (B = 0..2).
; If A == 0FFH, keep existing color. If B == 0FFH, keep existing mode.
; ----------------------------------------------------------------------------
RT_GCOLOR:
    CPI 0FFH
    JZ .CHK_MODE
    ANI 03H
    RRC
    RRC                         ; Move bits 0..1 to bits 6..7 (00, 40, 80, C0)
    STA GFX_COLOR
.CHK_MODE:
    MOV A, B
    CPI 0FFH
    RZ
    ANI 03H
    STA GFX_MODE
    RET

; ----------------------------------------------------------------------------
; GFX_X_TO_COL_BIT: Convert X in DE (0..287) -> A = col (0..47), D = bitmask.
; Replaces 576B GFX_DIV6+GFX_BIT tables with 54B shift-subtract! Preserves BC.
; ----------------------------------------------------------------------------
GFX_X_TO_COL_BIT:
    MOV A, D
    ORA A
    MOV A, E                    ; A = X_lo
    MVI E, 0                    ; E = quotient
    JZ .LT256
    ADI 64                      ; (256 + X_lo) - 192 = X_lo + 64 (64..95)
    INR E
    JMP .DIV_ST
.LT256:
    CPI 192
    JC .DIV_ST
    SUI 192
    INR E
.DIV_ST:
    LXI H, .DIVS
    MVI D, 5
.DL:
    PUSH PSW
    MOV A, E
    ADD A
    MOV E, A
    POP PSW
    CMP M
    JC .NO_SUB
    SUB M
    INR E
.NO_SUB:
    INX H
    DCR D
    JNZ .DL
    LXI H, .BMASK
    ADD L
    MOV L, A
    JNC .NC
    INR H
.NC:
    MOV D, M                    ; D = bitmask (01, 02, 04, 08, 10, 20)
    MOV A, E                    ; A = col (0..47)
    RET
.DIVS:  DB 96, 48, 24, 12, 6
.BMASK: DB 01H, 02H, 04H, 08H, 10H, 20H

; ----------------------------------------------------------------------------
; GFX_PSET_RAW: Inner pixel plot (AllRAM must ALREADY be active!).
; Input: DE = X (signed 16-bit), HL = Y (signed 16-bit)
; Bounds-checked (0 <= X < 288, 0 <= Y < 256). Preserves nothing except stack.
; ----------------------------------------------------------------------------
GFX_PSET_RAW:
    ; Check 0 <= Y < 256 -> H must be 0!
    MOV A, H
    ORA A
    RNZ
    ; Check 0 <= X < 288 -> D must be 0 or (D == 1 and E < 32)
    MOV A, D
    ORA A
    JZ .X_OK
    CPI 1
    RNZ
    MOV A, E
    CPI 32
    RNC
.X_OK:
    ; Compute VRAM row base from Y (in L):
    ;   B = (Y >> 2) | 0C0H  (high byte of VRAM addr)
    ;   C = (Y & 3) << 6     (base low byte of VRAM addr)
    MOV A, L
    RRC
    RRC
    MOV B, A
    ANI 0C0H
    MOV C, A                    ; C = (Y & 3) << 6
    MOV A, B
    ANI 3FH
    ORI 0C0H
    MOV B, A                    ; B = 0C0H | (Y >> 2)
    ; Compute col (A = 0..47) and bitmask (D = 01..20H) from X in DE
    CALL GFX_X_TO_COL_BIT
    ORA C
    MOV L, A
    MOV H, B                    ; HL = exact VRAM byte address!
    LDA GFX_MODE
    ORA A
    JZ .MODE_SET
    CPI GMODE_XOR
    JZ .MODE_XOR
    ; MODE_RESET: clear pixel bit, keep existing color
    MOV A, D
    CMA
    ANA M
    MOV M, A
    RET
.MODE_SET:
    MOV A, M
    ANI 3FH                     ; Keep existing 6 pixels, replace color attr
    ORA D
    MOV B, A
    LDA GFX_COLOR
    ORA B
    MOV M, A
    RET
.MODE_XOR:
    MOV A, M
    XRA D
    ANI 3FH
    MOV B, A
    LDA GFX_COLOR
    ORA B
    MOV M, A
    RET

; ----------------------------------------------------------------------------
; RT_GPSET: Plot pixel (DE = X, HL = Y), updates GFX_LAST_X/Y.
; ----------------------------------------------------------------------------
RT_GPSET:
    SHLD GFX_LAST_Y
    XCHG
    SHLD GFX_LAST_X
    XCHG
    CALL GFX_ENTER_VRAM
    CALL GFX_PSET_RAW
    JMP GFX_LEAVE_VRAM

; ----------------------------------------------------------------------------
; RT_GPRESET: Erase pixel (DE = X, HL = Y), updates GFX_LAST_X/Y.
; ----------------------------------------------------------------------------
RT_GPRESET:
    LDA GFX_MODE
    PUSH PSW
    MVI A, GMODE_RESET
    STA GFX_MODE
    CALL RT_GPSET
    POP PSW
    STA GFX_MODE
    RET

; ----------------------------------------------------------------------------
; GFX_POINT_RAW: Test pixel (DE = X, HL = Y) with AllRAM already active.
; Returns: A = 1 if lit, 0 if dark or out of bounds. Z flag set if 0.
; ----------------------------------------------------------------------------
GFX_POINT_RAW:
    MOV A, H
    ORA A
    JNZ .OOB
    MOV A, D
    ORA A
    JZ .X_OK
    CPI 1
    JNZ .OOB
    MOV A, E
    CPI 32
    JNC .OOB
.X_OK:
    MOV A, L
    RRC
    RRC
    MOV B, A
    ANI 0C0H
    MOV C, A
    MOV A, B
    ANI 3FH
    ORI 0C0H
    MOV B, A
    CALL GFX_X_TO_COL_BIT
    ORA C
    MOV L, A
    MOV H, B
    MOV A, M
    ANA D
    RZ                          ; 0 -> dark
    MVI A, 1
    ORA A
    RET
.OOB:
    XRA A
    RET

; ----------------------------------------------------------------------------
; RT_GPOINT: Public POINT(X=DE, Y=HL) -> returns HL = 1 if lit, 0 if dark
; ----------------------------------------------------------------------------
RT_GPOINT:
    CALL GFX_ENTER_VRAM
    CALL GFX_POINT_RAW
    MOV L, A
    MVI H, 0
    PUSH H
    CALL GFX_LEAVE_VRAM
    POP H
    RET

; ----------------------------------------------------------------------------
; GFX_HLINE_RAW: Fast byte-wide horizontal line (AllRAM must be active!).
; Draws from X1 = GFX_X1 to X2 = GFX_X2 (inclusive) at scanline Y = A (0..255).
; Clips X1, X2 to [0..287]. Blasts 6 pixels per byte for full interior cells!
; ----------------------------------------------------------------------------
GFX_HLINE_RAW:
    PUSH PSW                    ; Save Y
    ; Load X1 -> DE, X2 -> HL; ensure X1 <= X2
    LHLD GFX_X1
    XCHG
    LHLD GFX_X2
    CALL RT_ICMP                ; Compare DE (X1) vs HL (X2)
    JC .ORD_OK
    JZ .ORD_OK
    XCHG                        ; Swap so DE = X1 <= HL = X2
.ORD_OK:
    ; Clip: if X2 < 0 or X1 >= 288 -> nothing to draw
    MOV A, H
    ORA A
    JM .CLIP_OUT
    ; If X1 < 0 -> X1 = 0
    MOV A, D
    ORA A
    JP .X1_POS
    LXI D, 0
.X1_POS:
    ; Check X1 >= 288
    PUSH H
    LXI H, 288
    CALL RT_ICMP                ; DE vs 288
    POP H
    JNC .CLIP_OUT               ; X1 >= 288
    ; If X2 > 287 -> X2 = 287
    PUSH D
    XCHG                        ; DE = X2
    LXI H, 287
    CALL RT_ICMP                ; X2 vs 287
    JC .X2_OK
    JZ .X2_OK
    LXI D, 287
.X2_OK:
    XCHG                        ; HL = clamped X2
    POP D                       ; DE = clamped X1
    ; Compute col1, bit1 from X1 (DE) and col2, bit2 from X2 (HL)
    PUSH H                      ; Save X2
    CALL GFX_X_TO_COL_BIT       ; A = col1, D = bit1
    MOV B, A                    ; B = col1
    MOV A, D                    ; A = bit1 (1,2,4,8,10,20)
    ; Left mask = (64 - bit1) & 3FH
    CMA
    INR A
    ANI 3FH
    STA .LMASK
    POP D                       ; DE = X2
    CALL GFX_X_TO_COL_BIT       ; A = col2, D = bit2 (preserves B!)
    MOV C, A                    ; C = col2
    MOV A, D                    ; A = bit2
    ; Right mask = (bit2 << 1) - 1
    ADD A
    DCR A
    STA .RMASK
    ; Compute VRAM row base address for Y (on stack)
    POP PSW                     ; A = Y
    RRC
    RRC
    MOV D, A
    ANI 0C0H
    MOV L, A                    ; L = (Y & 3) << 6
    MOV A, D
    ANI 3FH
    ORI 0C0H
    MOV H, A                    ; H = 0C0H | (Y >> 2)
    ; Add col1 (B) to L
    MOV A, L
    ORA B
    MOV L, A                    ; HL = VRAM ptr for col1
    ; Same byte (col1 == col2)?
    MOV A, C
    SUB B                       ; A = col2 - col1
    JNZ .MULTI_BYTE
    ; Single byte: mask = LMASK & RMASK
    LDA .LMASK
    MOV D, A
    LDA .RMASK
    ANA D
    JMP .APPLY_MASK_HL
.MULTI_BYTE:
    PUSH PSW                    ; Save (col2 - col1)
    ; 1) Apply left edge mask at HL
    LDA .LMASK
    CALL .APPLY_MASK_HL
    INX H
    POP PSW
    DCR A                       ; A = count of full middle bytes = (col2 - col1 - 1)
    JZ .RIGHT_EDGE
    ; 2) Blast A full interior bytes (6 pixels each!)
    MOV B, A
    LDA GFX_MODE
    ORA A
    JZ .MID_SET
    CPI GMODE_XOR
    JZ .MID_XOR
    ; Mid RESET: write 00H
    XRA A
.MID_RST_L:
    MOV M, A
    INX H
    DCR B
    JNZ .MID_RST_L
    JMP .RIGHT_EDGE
.MID_SET:
    LDA GFX_COLOR
    ORI 3FH
.MID_SET_L:
    MOV M, A
    INX H
    DCR B
    JNZ .MID_SET_L
    JMP .RIGHT_EDGE
.MID_XOR:
    LDA GFX_COLOR
    MOV C, A
.MID_XOR_L:
    MOV A, M
    XRI 3FH
    ANI 3FH
    ORA C
    MOV M, A
    INX H
    DCR B
    JNZ .MID_XOR_L
.RIGHT_EDGE:
    ; 3) Apply right edge mask at HL
    LDA .RMASK
    JMP .APPLY_MASK_HL
.CLIP_OUT:
    POP PSW
    RET

; Apply 6-bit pixel mask in A to VRAM byte at (HL) using active GFX_MODE/GFX_COLOR
.APPLY_MASK_HL:
    MOV D, A                    ; D = mask
    LDA GFX_MODE
    ORA A
    JZ .AM_SET
    CPI GMODE_XOR
    JZ .AM_XOR
    MOV A, D
    CMA
    ANA M
    MOV M, A
    RET
.AM_SET:
    MOV A, M
    ANI 3FH
    ORA D
    MOV E, A
    LDA GFX_COLOR
    ORA E
    MOV M, A
    RET
.AM_XOR:
    MOV A, M
    XRA D
    ANI 3FH
    MOV E, A
    LDA GFX_COLOR
    ORA E
    MOV M, A
    RET

.LMASK: DB 0
.RMASK: DB 0

; ----------------------------------------------------------------------------
; RT_GLINE: Draw line from (GFX_X1, GFX_Y1) to (GFX_X2, GFX_Y2)
; Updates GFX_LAST_X/Y to (GFX_X2, GFX_Y2).
; Fast-paths horizontal lines to GFX_HLINE_RAW; uses 16-bit Bresenham otherwise!
; ----------------------------------------------------------------------------
RT_GLINE:
    LHLD GFX_X2
    SHLD GFX_LAST_X
    LHLD GFX_Y2
    SHLD GFX_LAST_Y
    CALL GFX_ENTER_VRAM
    ; Fast-path horizontal line (Y1 == Y2 and 0 <= Y1 < 256)
    LHLD GFX_Y1
    XCHG
    LHLD GFX_Y2
    MOV A, D
    CMP H
    JNZ .BRESENHAM
    MOV A, E
    CMP L
    JNZ .BRESENHAM
    ; Y1 == Y2!
    MOV A, H
    ORA A
    JNZ .EXIT                   ; Offscreen Y
    MOV A, L
    CALL GFX_HLINE_RAW
    JMP .EXIT

.BRESENHAM:
    ; dx = abs(x2 - x1), sx = (x1 < x2) ? 1 : -1
    LHLD GFX_X1
    XCHG
    LHLD GFX_X2
    CALL RT_ICMP                ; DE (x1) vs HL (x2)
    JC .X_INC
    ; x1 >= x2: dx = x1 - x2, sx = -1 (DE = x1, HL = x2 -> RT_ISUB gives x1 - x2)
    CALL RT_ISUB
    SHLD GFX_DX
    LXI H, 0FFFFH
    SHLD GFX_SX
    JMP .COMP_DY
.X_INC:
    ; x1 < x2: dx = x2 - x1, sx = +1
    XCHG                        ; DE = x2, HL = x1
    CALL RT_ISUB                ; HL = x2 - x1
    SHLD GFX_DX
    LXI H, 1
    SHLD GFX_SX
.COMP_DY:
    ; dy = -abs(y2 - y1), sy = (y1 < y2) ? 1 : -1
    LHLD GFX_Y1
    XCHG
    LHLD GFX_Y2
    CALL RT_ICMP                ; DE (y1) vs HL (y2)
    JC .Y_INC
    ; y1 >= y2: |dy| = y1 - y2, dy = -(y1 - y2) = y2 - y1, sy = -1
    XCHG                        ; DE = y2, HL = y1
    CALL RT_ISUB                ; HL = y2 - y1 (<= 0)
    SHLD GFX_DY
    LXI H, 0FFFFH
    SHLD GFX_SY
    JMP .INIT_ERR
.Y_INC:
    ; y1 < y2: dy = -(y2 - y1) = y1 - y2, sy = +1
    CALL RT_ISUB                ; DE=y1, HL=y2 -> HL = y1 - y2 (< 0)
    SHLD GFX_DY
    LXI H, 1
    SHLD GFX_SY
.INIT_ERR:
    ; err = dx + dy (where dx >= 0, dy <= 0)
    LHLD GFX_DX
    XCHG
    LHLD GFX_DY
    DAD D
    SHLD GFX_ERR
    ; Current point starts at (GFX_X1, GFX_Y1)
    LHLD GFX_X1
    SHLD GFX_PX
    LHLD GFX_Y1
    SHLD GFX_PY
.BLOOP:
    LHLD GFX_PX
    XCHG
    LHLD GFX_PY
    CALL GFX_PSET_RAW
    ; Check if PX == X2 and PY == Y2
    LHLD GFX_PX
    XCHG
    LHLD GFX_X2
    MOV A, E
    CMP L
    JNZ .STEP
    MOV A, D
    CMP H
    JNZ .STEP
    LHLD GFX_PY
    XCHG
    LHLD GFX_Y2
    MOV A, E
    CMP L
    JNZ .STEP
    MOV A, D
    CMP H
    JZ .EXIT
.STEP:
    ; e2 = 2 * err (save in BC)
    LHLD GFX_ERR
    DAD H
    MOV B, H
    MOV C, L                    ; BC = e2
    ; If e2 >= dy: err += dy; px += sx
    MOV D, B
    MOV E, C
    LHLD GFX_DY
    CALL RT_ICMP                ; Compare DE (e2) vs HL (dy)
    JC .CHK_Y                   ; e2 < dy
    PUSH B
    LHLD GFX_ERR
    XCHG
    LHLD GFX_DY
    DAD D
    SHLD GFX_ERR
    LHLD GFX_PX
    XCHG
    LHLD GFX_SX
    DAD D
    SHLD GFX_PX
    POP B
.CHK_Y:
    ; If e2 <= dx (i.e. NOT (dx < e2)): err += dx; py += sy
    LHLD GFX_DX
    XCHG                        ; DE = dx
    MOV H, B
    MOV L, C                    ; HL = e2
    CALL RT_ICMP                ; Compare DE (dx) vs HL (e2)
    JC .BLOOP                   ; dx < e2 -> skip Y step
    LHLD GFX_ERR
    XCHG
    LHLD GFX_DX
    DAD D
    SHLD GFX_ERR
    LHLD GFX_PY
    XCHG
    LHLD GFX_SY
    DAD D
    SHLD GFX_PY
    JMP .BLOOP
.EXIT:
    JMP GFX_LEAVE_VRAM

; ----------------------------------------------------------------------------
; RT_GBOX: Draw hollow rectangle (GFX_X1, GFX_Y1)-(GFX_X2, GFX_Y2)
; ----------------------------------------------------------------------------
RT_GBOX:
    LHLD GFX_X2
    SHLD GFX_LAST_X
    LHLD GFX_Y2
    SHLD GFX_LAST_Y
    ; Normalize Y1 <= Y2
    LHLD GFX_Y1
    XCHG
    LHLD GFX_Y2
    CALL RT_ICMP
    JC .Y_OK
    JZ .Y_OK
    SHLD GFX_Y1
    XCHG
    SHLD GFX_Y2
.Y_OK:
    CALL GFX_ENTER_VRAM
    ; Top edge
    LHLD GFX_Y1
    MOV A, H
    ORA A
    JNZ .BOT
    MOV A, L
    CALL GFX_HLINE_RAW
.BOT:
    LHLD GFX_Y2
    MOV A, H
    ORA A
    JNZ .SIDES
    MOV A, L
    CALL GFX_HLINE_RAW
.SIDES:
    ; Left and right vertical edges for Y from Y1+1 to Y2-1
    LHLD GFX_Y1
    INX H
    SHLD GFX_PY
.VLOOP:
    LHLD GFX_PY
    XCHG
    LHLD GFX_Y2
    CALL RT_ICMP                ; PY vs Y2
    JNC .DONE                   ; PY >= Y2
    LHLD GFX_X1
    XCHG
    LHLD GFX_PY
    CALL GFX_PSET_RAW
    LHLD GFX_X2
    XCHG
    LHLD GFX_PY
    CALL GFX_PSET_RAW
    LHLD GFX_PY
    INX H
    SHLD GFX_PY
    JMP .VLOOP
.DONE:
    JMP GFX_LEAVE_VRAM

; ----------------------------------------------------------------------------
; RT_GBOXF: Fast filled rectangle (GFX_X1, GFX_Y1)-(GFX_X2, GFX_Y2)
; Blasts 6 pixels per byte via GFX_HLINE_RAW!
; ----------------------------------------------------------------------------
RT_GBOXF:
    LHLD GFX_X2
    SHLD GFX_LAST_X
    LHLD GFX_Y2
    SHLD GFX_LAST_Y
    ; Normalize Y1 <= Y2
    LHLD GFX_Y1
    XCHG
    LHLD GFX_Y2
    CALL RT_ICMP
    JC .Y_OK
    JZ .Y_OK
    SHLD GFX_Y1
    XCHG
    SHLD GFX_Y2
.Y_OK:
    ; Clip Y1, Y2 to [0..255]
    LHLD GFX_Y2
    MOV A, H
    ORA A
    RM                          ; Y2 < 0
    LHLD GFX_Y1
    MOV A, H
    ORA A
    JP .Y1_POS
    LXI H, 0
    SHLD GFX_Y1
.Y1_POS:
    MOV A, H
    ORA A
    RNZ                         ; Y1 >= 256
    LHLD GFX_Y2
    MOV A, H
    ORA A
    JZ .Y2_OK
    LXI H, 255
    SHLD GFX_Y2
.Y2_OK:
    CALL GFX_ENTER_VRAM
    LHLD GFX_Y1
    MOV A, L                    ; Start Y
    LHLD GFX_Y2
    MOV B, L                    ; End Y
.FLOOP:
    PUSH PSW
    PUSH B
    CALL GFX_HLINE_RAW
    POP B
    POP PSW
    CMP B
    JZ .DONE
    INR A
    JMP .FLOOP
.DONE:
    JMP GFX_LEAVE_VRAM

; ----------------------------------------------------------------------------
; RT_GCIRCLE: Fast Midpoint Integer Circle at (GFX_X1, GFX_Y1), radius GFX_R
; ----------------------------------------------------------------------------
RT_GCIRCLE:
    LHLD GFX_X1
    SHLD GFX_CX
    SHLD GFX_LAST_X
    LHLD GFX_Y1
    SHLD GFX_CY
    SHLD GFX_LAST_Y
    LHLD GFX_R
    MOV A, H
    ORA A
    RM                          ; Ignore negative radius
    CALL GFX_ENTER_VRAM
    ; px = r, py = 0, err = 1 - r
    LHLD GFX_R
    SHLD GFX_PX
    LXI H, 0
    SHLD GFX_PY
    LXI D, 1
    LHLD GFX_R
    CALL RT_ISUB                ; HL = 1 - r
    SHLD GFX_ERR
.CLOOP:
    ; Loop while px >= py
    LHLD GFX_PX
    XCHG
    LHLD GFX_PY
    CALL RT_ICMP                ; Compare PX vs PY
    JC .DONE                    ; PX < PY -> done!
    ; Plot 8 octants: (cx±px, cy±py) and (cx±py, cy±px)
    CALL .PLOT8
    ; py = py + 1
    LHLD GFX_PY
    INX H
    SHLD GFX_PY
    ; If err < 0: err += 2*py + 1
    LHLD GFX_ERR
    MOV A, H
    ORA A
    JP .ERR_POS
    LHLD GFX_PY
    DAD H
    INX H                       ; 2*py + 1
    XCHG
    LHLD GFX_ERR
    DAD D
    SHLD GFX_ERR
    JMP .CLOOP
.ERR_POS:
    ; px = px - 1; err += 2*(py - px) + 1
    LHLD GFX_PX
    DCX H
    SHLD GFX_PX
    XCHG                        ; DE = px
    LHLD GFX_PY
    XCHG                        ; DE = py, HL = px
    CALL RT_ISUB                ; HL = py - px
    DAD H
    INX H                       ; 2*(py - px) + 1
    XCHG
    LHLD GFX_ERR
    DAD D
    SHLD GFX_ERR
    JMP .CLOOP
.DONE:
    JMP GFX_LEAVE_VRAM

.PLOT8:
    ; (+px, +py)
    LHLD GFX_CX
    XCHG
    LHLD GFX_PX
    DAD D
    PUSH H
    LHLD GFX_CY
    XCHG
    LHLD GFX_PY
    DAD D
    POP D
    CALL GFX_PSET_RAW
    ; (-px, +py)
    LHLD GFX_CX
    XCHG
    LHLD GFX_PX
    CALL RT_ISUB
    PUSH H
    LHLD GFX_CY
    XCHG
    LHLD GFX_PY
    DAD D
    POP D
    CALL GFX_PSET_RAW
    ; (+px, -py)
    LHLD GFX_CX
    XCHG
    LHLD GFX_PX
    DAD D
    PUSH H
    LHLD GFX_CY
    XCHG
    LHLD GFX_PY
    CALL RT_ISUB
    POP D
    CALL GFX_PSET_RAW
    ; (-px, -py)
    LHLD GFX_CX
    XCHG
    LHLD GFX_PX
    CALL RT_ISUB
    PUSH H
    LHLD GFX_CY
    XCHG
    LHLD GFX_PY
    CALL RT_ISUB
    POP D
    CALL GFX_PSET_RAW
    ; (+py, +px)
    LHLD GFX_CX
    XCHG
    LHLD GFX_PY
    DAD D
    PUSH H
    LHLD GFX_CY
    XCHG
    LHLD GFX_PX
    DAD D
    POP D
    CALL GFX_PSET_RAW
    ; (-py, +px)
    LHLD GFX_CX
    XCHG
    LHLD GFX_PY
    CALL RT_ISUB
    PUSH H
    LHLD GFX_CY
    XCHG
    LHLD GFX_PX
    DAD D
    POP D
    CALL GFX_PSET_RAW
    ; (+py, -px)
    LHLD GFX_CX
    XCHG
    LHLD GFX_PY
    DAD D
    PUSH H
    LHLD GFX_CY
    XCHG
    LHLD GFX_PX
    CALL RT_ISUB
    POP D
    CALL GFX_PSET_RAW
    ; (-py, -px)
    LHLD GFX_CX
    XCHG
    LHLD GFX_PY
    CALL RT_ISUB
    PUSH H
    LHLD GFX_CY
    XCHG
    LHLD GFX_PX
    CALL RT_ISUB
    POP D
    JMP GFX_PSET_RAW

; ----------------------------------------------------------------------------
; RT_GPAINT: Iterative Scanline Flood-Fill starting at (GFX_X1, GFX_Y1).
; Fills connected dark (unlit) region bounded by lit pixels or screen edges.
; Uses active GFX_COLOR (always in SET mode while filling).
; ----------------------------------------------------------------------------
RT_GPAINT:
    LDA GFX_MODE
    PUSH PSW
    MVI A, GMODE_SET
    STA GFX_MODE
    CALL GFX_ENTER_VRAM
    ; Check starting point is in bounds and unlit
    LHLD GFX_X1
    XCHG
    LHLD GFX_Y1
    CALL GFX_POINT_RAW
    JNZ .DONE                   ; Already lit!
    ; Check bounds of start
    LHLD GFX_Y1
    MOV A, H
    ORA A
    JNZ .DONE
    LHLD GFX_X1
    MOV A, H
    ORA A
    JM .DONE
    XCHG
    LXI H, 288
    CALL RT_ICMP
    JNC .DONE
    ; Borrow up to PAINT_MAX*3 bytes dynamically below STR_PTR (clamped to STR_LIMIT)
    LHLD STR_PTR
    SHLD PAINT_END
    LXI D, -(PAINT_MAX * 3)
    DAD D                       ; HL = STR_PTR - 384
    ; Unsigned check: if HL < STR_LIMIT (or wraparound > STR_PTR), clamp to STR_LIMIT
    XCHG                        ; DE = candidate base
    LHLD STR_LIMIT
    MOV A, D
    CMP H
    JC .USE_LIM
    JNZ .CHK_WRAP
    MOV A, E
    CMP L
    JC .USE_LIM
.CHK_WRAP:
    LHLD PAINT_END
    MOV A, H
    CMP D
    JC .USE_LIM                 ; Wrapped past 0000H!
    XCHG                        ; HL = candidate base
    JMP .SET_PBASE
.USE_LIM:
    LHLD STR_LIMIT
.SET_PBASE:
    SHLD PAINT_BASE
    SHLD PAINT_SP
    LHLD GFX_X1
    XCHG
    LDA GFX_Y1
    CALL .PPUSH
.MAIN:
    ; Pop (x -> DE, y -> A); exit if empty
    LHLD PAINT_SP
    XCHG
    LHLD PAINT_BASE
    MOV A, E
    CMP L
    JNZ .POP_OK
    MOV A, D
    CMP H
    JZ .DONE
.POP_OK:
    XCHG                        ; HL = PAINT_SP
    DCX H
    MOV A, M                    ; y
    DCX H
    MOV D, M                    ; x_hi
    DCX H
    MOV E, M                    ; x_lo
    SHLD PAINT_SP
    STA .PY                     ; Save y
    ; Skip if already filled
    MOV L, A
    MVI H, 0
    PUSH D
    CALL GFX_POINT_RAW
    POP D
    JNZ .MAIN
    ; Scan left to find xl (DE = x)
.SCAN_L:
    MOV A, D
    ORA E
    JZ .GOT_XL
    DCX D
    LDA .PY
    MOV L, A
    MVI H, 0
    PUSH D
    CALL GFX_POINT_RAW
    POP D
    JZ .SCAN_L
    INX D
.GOT_XL:
    XCHG
    SHLD GFX_X1                 ; GFX_X1 = xl
    XCHG
    ; Scan right to find xr
.SCAN_R:
    INX D
    ; Check DE == 288
    MOV A, D
    CPI 1
    JNZ .CHK_R_PT
    MOV A, E
    CPI 32
    JZ .GOT_XR
.CHK_R_PT:
    LDA .PY
    MOV L, A
    MVI H, 0
    PUSH D
    CALL GFX_POINT_RAW
    POP D
    JZ .SCAN_R
.GOT_XR:
    DCX D
    XCHG
    SHLD GFX_X2                 ; GFX_X2 = xr
    ; Fill horizontal span [xl..xr] at y = .PY using fast GFX_HLINE_RAW!
    LDA .PY
    CALL GFX_HLINE_RAW
    ; Scan row above (y - 1) if y > 0
    LDA .PY
    ORA A
    JZ .CHK_BELOW
    DCR A
    CALL .SCAN_SPAN
.CHK_BELOW:
    ; Scan row below (y + 1) if y < 255
    LDA .PY
    CPI 255
    JZ .MAIN
    INR A
    CALL .SCAN_SPAN
    JMP .MAIN
.DONE:
    CALL GFX_LEAVE_VRAM
    POP PSW
    STA GFX_MODE
    RET

; Push (DE = x, A = y) onto dynamic PAINT stack if space remains (PAINT_SP + 3 <= PAINT_END)
.PPUSH:
    PUSH H
    PUSH PSW
    LHLD PAINT_SP
    ; Check PAINT_SP + 3 <= PAINT_END (unsigned!)
    PUSH D
    INX H
    INX H
    INX H                       ; HL = SP + 3
    XCHG                        ; DE = SP + 3
    LHLD PAINT_END              ; HL = end
    ; Need DE <= HL (i.e. HL >= DE -> H > D or (H==D and L>=E))
    MOV A, H
    CMP D
    JC .PP_FULL_D
    JNZ .PP_FIT
    MOV A, L
    CMP E
    JC .PP_FULL_D
.PP_FIT:
    LHLD PAINT_SP
    POP D
    MOV M, E
    INX H
    MOV M, D
    INX H
    POP PSW
    MOV M, A
    INX H
    SHLD PAINT_SP
    POP H
    RET
.PP_FULL_D:
    POP D
.PP_FULL:
    POP PSW
    POP H
    RET

; Scan horizontal range [GFX_X1..GFX_X2] on scanline A, pushing start of each dark run
.SCAN_SPAN:
    STA .SY
    LHLD GFX_X1
    SHLD .SX
    XRA A
    STA .IN_RUN
.SS_LOOP:
    LHLD .SX
    XCHG
    LHLD GFX_X2
    CALL RT_ICMP                ; .SX vs GFX_X2
    JC .SS_DO
    JNZ .SS_RET                 ; .SX > GFX_X2
.SS_DO:
    LDA .SY
    MOV L, A
    MVI H, 0
    PUSH D
    CALL GFX_POINT_RAW
    POP D
    JNZ .SS_LIT
    ; Unlit pixel: if not already in a run, push seed and mark IN_RUN=1
    LDA .IN_RUN
    ORA A
    JNZ .SS_NEXT
    MVI A, 1
    STA .IN_RUN
    LDA .SY
    CALL .PPUSH
    JMP .SS_NEXT
.SS_LIT:
    XRA A
    STA .IN_RUN
.SS_NEXT:
    LHLD .SX
    INX H
    SHLD .SX
    JMP .SS_LOOP
.SS_RET:
    RET

.PY:     DB 0
.SY:     DB 0
.IN_RUN: DB 0
.SX:     DW 0

; ----------------------------------------------------------------------------
; RT_GBPLOT: Fast PMD-85-3 native 6-pixel cell sprite/bitmap blit.
; Input: B = col (0..47), C = y (0..255), HL = string descriptor, A = width_cols (0=all on 1 row)
; Writes raw bytes (bits 0..5 pixels, bits 6..7 color) directly into VRAM!
; ----------------------------------------------------------------------------
RT_GBPLOT:
    STA .WIDTH
    MOV A, B
    CPI 48
    RNC
    STA .START_COL
    STA .CUR_COL
    MOV A, C
    STA .CUR_Y
    ; Extract string length -> C, ptr -> DE
    MOV C, M
    MOV A, C
    ORA A
    RZ
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M                    ; DE = string data ptr
    XRA A
    STA .ROW_CNT
.LOOP:
    ; Compute VRAM addr for (.CUR_COL, .CUR_Y)
    LDA .CUR_Y
    RRC
    RRC
    MOV B, A
    ANI 0C0H
    MOV L, A
    LDA .CUR_COL
    ORA L
    MOV L, A
    MOV A, B
    ANI 3FH
    ORI 0C0H
    MOV H, A                    ; HL = VRAM byte addr
    LDAX D
    MOV M, A                    ; Direct write (no AllRAM read needed!)
    INX D
    DCR C
    RZ
    ; Advance column / wrap to next scanline if width reached
    LDA .WIDTH
    ORA A
    JZ .SAME_ROW
    MOV B, A
    LDA .ROW_CNT
    INR A
    CMP B
    JC .STAY_ROW
    ; Wrap to next scanline at START_COL
    XRA A
    STA .ROW_CNT
    LDA .START_COL
    STA .CUR_COL
    LDA .CUR_Y
    INR A
    RZ                          ; Wrapped past line 255
    STA .CUR_Y
    JMP .LOOP
.STAY_ROW:
    STA .ROW_CNT
.SAME_ROW:
    LDA .CUR_COL
    INR A
    CPI 48
    RNC
    STA .CUR_COL
    JMP .LOOP

.WIDTH:     DB 0
.START_COL: DB 0
.CUR_COL:   DB 0
.CUR_Y:     DB 0
.ROW_CNT:   DB 0

; ----------------------------------------------------------------------------
; RT_VRAM_DRAW_CH: Render 6x8 glyph for ASCII char A at byte column B (0..47),
; top scanline C (0..248), using active GFX_COLOR.
; Preserves BC, DE, HL.
; ----------------------------------------------------------------------------
RT_VRAM_DRAW_CH:
    PUSH H
    PUSH D
    PUSH B
    ; Guard column 0..47 so hidden bytes (48..63) are never touched
    MOV E, A                    ; Save ASCII char in E
    MOV A, B
    CPI 48
    JNC .DONE_CH
    MOV A, E                    ; Restore ASCII char
    ; Clamp char to 32..127
    CPI 32
    JC .SPACE
    CPI 128
    JC .CH_OK
.SPACE:
    MVI A, 32
.CH_OK:
    SUI 32
    ; Glyph addr = FONT_6X8 + A * 7 (7 stored rows + 1 implicit blank row 7!)
    MOV L, A
    MVI H, 0
    MOV E, A
    MVI D, 0
    DAD H                       ; *2
    DAD H                       ; *4
    DAD H                       ; *8
    MOV A, L
    SUB E
    MOV L, A
    MOV A, H
    SBB D
    MOV H, A                    ; HL = A * 7
    LXI D, FONT_6X8
    DAD D
    XCHG                        ; DE = glyph ptr (7 bytes)
    ; Compute initial VRAM address for (col=B, y=C)
    MOV A, C
    RRC
    RRC
    MOV H, A
    ANI 0C0H
    ORA B
    MOV L, A
    MOV A, H
    ANI 3FH
    ORI 0C0H
    MOV H, A                    ; HL = VRAM byte at (B, C)
    LDA GFX_COLOR
    MOV B, A                    ; B = color attr bits 6..7
    MVI C, 7                    ; 7 glyph rows + 1 blank row 7
.RLOOP:
    LDAX D
    ORA B
    MOV M, A
    INX D
    ; Advance HL by 64 (next scanline); stop cleanly if wrapping past FFFFH (y > 255)!
    PUSH D
    LXI D, VRAM_STRIDE
    DAD D
    POP D
    JC .DONE_CH
    DCR C
    JNZ .RLOOP
    ; Row 7 is always blank (00H | GFX_COLOR)
    MOV M, B
.DONE_CH:
    POP B
    POP D
    POP H
    RET

; ----------------------------------------------------------------------------
; RT_VRAM_PUTCH: Console character output in direct VRAM mode (SCREEN 1)
; Input: A = ASCII char. Uses RT_CON_COL (0..47) and RT_CON_ROW (0..31).
; ----------------------------------------------------------------------------
RT_VRAM_PUTCH:
    CPI 20H
    RC                          ; Control chars already updated RT_CON_COL/ROW
    MOV E, A                    ; Save ASCII char in E
    ; RT_CON_COL was already incremented by RT_PUTCH; compute actual col
    LDA RT_CON_COL
    ORA A
    JNZ .DEC_C
    MVI A, 48
.DEC_C:
    DCR A
    MOV B, A                    ; B = col (0..47)
    LDA RT_CON_ROW
    ADD A
    ADD A
    ADD A                       ; row * 8
    MOV C, A                    ; C = top scanline (0..248)
    MOV A, E
    JMP RT_VRAM_DRAW_CH

; ----------------------------------------------------------------------------
; RT_GPRINT: Render string descriptor HL at byte column B (0..47), scanline C (0..248)
; ----------------------------------------------------------------------------
RT_GPRINT:
    MOV A, M                    ; length
    ORA A
    RZ
    STA .LEN
    INX H
    INX H
    MOV E, M
    INX H
    MOV D, M                    ; DE = text ptr
.PLOOP:
    MOV A, B
    CPI 48
    RNC
    LDAX D
    CALL RT_VRAM_DRAW_CH
    INX D
    INR B
    LDA .LEN
    DCR A
    STA .LEN
    JNZ .PLOOP
    RET
.LEN: DB 0

; ----------------------------------------------------------------------------
; RT_GPRINT16: 16-bit bounds-checked GPRINT (BC = col16, DE = y16, HL = desc).
; Safely ignores off-screen coordinates (col < 0, col >= 48, y < 0, y >= 256).
; Glyphs at y = 249..255 clip cleanly at scanline 255 without wrapping to 0000H!
; ----------------------------------------------------------------------------
RT_GPRINT16:
    MOV A, B
    ORA A
    RNZ                         ; col < 0 or col >= 256
    MOV A, C
    CPI 48
    RNC                         ; col >= 48
    MOV A, D
    ORA A
    RNZ                         ; y < 0 or y >= 256
    MOV B, C
    MOV C, E
    JMP RT_GPRINT

; ----------------------------------------------------------------------------
; RT_GBPLOT16: 16-bit bounds-checked BPLOT (BC = col16, DE = y16, HL = desc, A = width).
; ----------------------------------------------------------------------------
RT_GBPLOT16:
    PUSH PSW
    MOV A, B
    ORA A
    JNZ .BP16_OUT
    MOV A, C
    CPI 48
    JNC .BP16_OUT
    MOV A, D
    ORA A
    JNZ .BP16_OUT
    POP PSW
    MOV B, C
    MOV C, E
    JMP RT_GBPLOT
.BP16_OUT:
    POP PSW
    RET

; ----------------------------------------------------------------------------
; RT_GWINDOW_OFF: Disable world coordinate mapping (back to native 0..287, 0..255)
; ----------------------------------------------------------------------------
RT_GWINDOW_OFF:
    XRA A
    STA GFX_WIN_ON
    RET

; ----------------------------------------------------------------------------
; RT_GWINDOW_SET: Configure WINDOW (wx1, wy1)-(wx2, wy2).
; Expects GFX_WX1, GFX_WY1 already loaded; FARG = wx2, FAC = wy2.
; Precomputes GFX_WSX = 287 / (wx2 - wx1), GFX_WSY = 255 / (wy2 - wy1).
; Note: Standard math orientation: wy1 = bottom (pixel 255), wy2 = top (pixel 0)!
; ----------------------------------------------------------------------------
RT_GWINDOW_SET:
    ; Save wy2 on stack, compute GFX_WSX = 287.0 / (wx2 - wx1)
    CALL RT_FPUSH               ; Push wy2
    LXI H, GFX_WX1
    CALL RT_FLDF                ; FAC = wx1 (FARG is still wx2)
    CALL RT_FSUB                ; FAC = wx2 - wx1
    CALL RT_FPUSH               ; Push (wx2 - wx1)
    LXI H, 287
    CALL RT_ITOF                ; FAC = 287.0
    CALL RT_FMOV_FA             ; FARG = 287.0
    CALL RT_FPOP_F              ; FAC = wx2 - wx1
    CALL RT_FDIV                ; FAC = 287.0 / (wx2 - wx1)
    LXI H, GFX_WSX
    CALL RT_FSTF
    ; Compute GFX_WSY = 255.0 / (wy2 - wy1)
    CALL RT_FPOP_A              ; FARG = wy2
    LXI H, GFX_WY1
    CALL RT_FLDF                ; FAC = wy1
    CALL RT_FSUB                ; FAC = wy2 - wy1
    CALL RT_FPUSH
    LXI H, 255
    CALL RT_ITOF
    CALL RT_FMOV_FA
    CALL RT_FPOP_F
    CALL RT_FDIV                ; FAC = 255.0 / (wy2 - wy1)
    LXI H, GFX_WSY
    CALL RT_FSTF
    MVI A, 1
    STA GFX_WIN_ON
    RET

; ----------------------------------------------------------------------------
; RT_GMAP_X: Map world X in FAC -> pixel X in HL (if WINDOW active, else FTOI)
; ----------------------------------------------------------------------------
RT_GMAP_X:
    LDA GFX_WIN_ON
    ORA A
    JZ RT_FTOI
    ; px = (x - wx1) * wsx
    CALL RT_FMOV_FA             ; FARG = x
    LXI H, GFX_WX1
    CALL RT_FLDF                ; FAC = wx1
    CALL RT_FSUB                ; FAC = x - wx1
    LXI H, GFX_WSX
    CALL RT_FLDA
    CALL RT_FMUL                ; FAC = (x - wx1) * wsx
    LXI H, FP_HALF
    CALL RT_FLDA
    CALL RT_FADD                ; Round to nearest pixel
    JMP RT_FTOI

; ----------------------------------------------------------------------------
; RT_GMAP_Y: Map world Y in FAC -> pixel Y in HL (bottom=255, top=0 if WINDOW active)
; ----------------------------------------------------------------------------
RT_GMAP_Y:
    LDA GFX_WIN_ON
    ORA A
    JZ RT_FTOI
    ; py = 255 - (y - wy1) * wsy
    CALL RT_FMOV_FA             ; FARG = y
    LXI H, GFX_WY1
    CALL RT_FLDF                ; FAC = wy1
    CALL RT_FSUB                ; FAC = y - wy1
    LXI H, GFX_WSY
    CALL RT_FLDA
    CALL RT_FMUL                ; FAC = (y - wy1) * wsy
    LXI H, FP_HALF
    CALL RT_FLDA
    CALL RT_FADD
    CALL RT_FTOI                ; HL = offset from bottom
    XCHG                        ; DE = offset
    LXI H, 255
    XCHG                        ; DE = 255, HL = offset
    JMP RT_ISUB                 ; HL = 255 - offset

; ============================================================================
; GW-BASIC Graphics Blitter: RT_GGET & RT_GPUT
;   Buffer format: [width_px(2B), height_px(2B), rows of ceil(width/6) bytes]
;   Each byte: bits 0..5 = 6 pixels (PMD native bit order), bits 6..7 = color.
;   Fast direct-byte path when x MOD 6 == 0 (preserves all 4 PMD 85-3 colors);
;   pixel-accurate bit-shifted path for any x (0..287) with all 5 GW-BASIC ops:
;     0 = XOR (default), 1 = PSET, 2 = PRESET, 3 = AND, 4 = OR
; ============================================================================

GB_BUF:         DW 0
GB_RBYTES:      DB 0
GB_TMASK:       DB 0
GB_COL:         DB 0
GB_CURCOL:      DB 0
GB_SH:          DB 0
GB_RSH:         DB 0
GB_Y:           DB 0
GB_ROWS:        DB 0
GB_ACT:         DB 0
GB_SCOL:        DB 0
GB_SPX:         DB 0
GB_VMASK:       DB 0

; Convert 1-hot bitmask in A (01..20H) -> shift count 0..5 in A
GFX_BIT_TO_SH:
    MVI B, 0FFH
.L:
    INR B
    RAR
    JNC .L
    MOV A, B
    RET

; Compute VRAM addr HL from col in B (0..47) and y in A (0..255). Preserves BC, DE.
GFX_VRAM_ADDR:
    RRC
    RRC
    MOV H, A
    ANI 0C0H
    ORA B
    MOV L, A
    MOV A, H
    ANI 3FH
    ORI 0C0H
    MOV H, A
    RET

; Shift A left by B (0..5) and mask to 6 bits (3FH). Preserves DE, HL.
GFX_SHL6:
    MOV C, A
    MOV A, B
    ORA A
    MOV A, C
    JZ .M
.L:
    ADD A
    DCR B
    JNZ .L
.M:
    ANI 3FH
    RET

; Shift A right by B (0..5) (logical). Preserves DE, HL.
GFX_SHR6:
    MOV C, A
    MOV A, B
    ORA A
    MOV A, C
    RZ
.L:
    ORA A
    RAR
    DCR B
    JNZ .L
    RET

; Setup row_bytes (GB_RBYTES) and tail_mask (GB_TMASK) from width in DE (1..288)
GFX_BLIT_ROW_SETUP:
    DCX D                       ; width - 1 (0..287)
    CALL GFX_X_TO_COL_BIT       ; A = col (0..47), D = bit (01..20H)
    INR A
    STA GB_RBYTES               ; ceil(width / 6)
    MOV A, D
    ADD A
    DCR A                       ; (bit << 1) - 1 -> 01,03,07,0F,1F,3F
    STA GB_TMASK
    RET

; ----------------------------------------------------------------------------
; RT_GGET: Capture rectangle (GFX_X1,GFX_Y1)-(GFX_X2,GFX_Y2) into buffer HL.
; ----------------------------------------------------------------------------
RT_GGET:
    SHLD GB_BUF
    ; Order X1 <= X2
    LHLD GFX_X1
    XCHG
    LHLD GFX_X2
    CALL RT_ICMP
    JC .X_ORD
    JZ .X_ORD
    SHLD GFX_X1
    XCHG
    SHLD GFX_X2
.X_ORD:
    ; Order Y1 <= Y2
    LHLD GFX_Y1
    XCHG
    LHLD GFX_Y2
    CALL RT_ICMP
    JC .Y_ORD
    JZ .Y_ORD
    SHLD GFX_Y1
    XCHG
    SHLD GFX_Y2
.Y_ORD:
    ; Check visible overlap with [0..287] x [0..255]
    LHLD GFX_X2
    MOV A, H
    ORA A
    JM .EMPTY
    LHLD GFX_Y2
    MOV A, H
    ORA A
    JM .EMPTY
    LHLD GFX_X1
    MOV A, H
    ORA A
    JP .X1_GE0
    LXI H, 0
    SHLD GFX_X1
.X1_GE0:
    XCHG
    LXI H, 288
    CALL RT_ICMP
    JNC .EMPTY
    LHLD GFX_X2
    XCHG
    LXI H, 287
    CALL RT_ICMP
    JC .X2_OK
    JZ .X2_OK
    LXI H, 287
    SHLD GFX_X2
.X2_OK:
    LHLD GFX_Y1
    MOV A, H
    ORA A
    JP .Y1_GE0
    LXI H, 0
    SHLD GFX_Y1
.Y1_GE0:
    MOV A, H
    ORA A
    JNZ .EMPTY
    LHLD GFX_Y2
    MOV A, H
    ORA A
    JZ .Y2_OK
    LXI H, 255
    SHLD GFX_Y2
.Y2_OK:
    ; width = X2 - X1 + 1, height = Y2 - Y1 + 1
    LHLD GFX_X1
    XCHG
    LHLD GFX_X2
    XCHG                        ; DE = X2, HL = X1
    CALL RT_ISUB                ; HL = X2 - X1
    INX H                       ; HL = width (1..288)
    PUSH H                      ; Save width
    LHLD GFX_Y1
    XCHG
    LHLD GFX_Y2
    XCHG
    CALL RT_ISUB
    INX H                       ; HL = height (1..256)
    MOV A, L
    STA GB_ROWS                 ; 1..255 or 0 (meaning 256!)
    POP D                       ; DE = width, HL = height
    ; Store 4-byte header [width(2), height(2)] at GB_BUF
    XCHG                        ; HL = width, DE = height
    PUSH H                      ; Save width
    PUSH D                      ; Save height
    LHLD GB_BUF
    POP B                       ; BC = height
    POP D                       ; DE = width
    MOV M, E
    INX H
    MOV M, D
    INX H
    MOV M, C
    INX H
    MOV M, B
    INX H
    SHLD GB_BUF
    ; Setup row_bytes & tail_mask from width (DE)
    CALL GFX_BLIT_ROW_SETUP
    ; Setup start col & shift from X1
    LHLD GFX_X1
    XCHG
    CALL GFX_X_TO_COL_BIT       ; A = col, D = bit
    STA GB_COL
    MOV A, D
    CALL GFX_BIT_TO_SH
    STA GB_SH
    MOV B, A
    MVI A, 6
    SUB B
    STA GB_RSH
    LDA GFX_Y1
    STA GB_Y
    CALL GFX_ENTER_VRAM
.ROW_L:
    LHLD GB_BUF
    XCHG                        ; DE = dest buffer ptr
    LDA GB_COL
    MOV B, A
    STA GB_CURCOL
    LDA GB_Y
    CALL GFX_VRAM_ADDR          ; HL = VRAM row ptr
    LDA GB_RBYTES
    MOV C, A                    ; C = bytes remaining in row
.BYTE_L:
    PUSH B                      ; Save C (remaining bytes)
    MOV A, M                    ; b0 = VRAM[cur_col]
    MOV B, A
    ANI 0C0H
    STA GB_SCOL                 ; Save 2-bit color attr
    LDA GB_SH
    ORA A
    JNZ .UNAL
    ; Fast aligned (sh == 0)
    MOV A, B
    ANI 3FH
    JMP .GOT_PX
.UNAL:
    ; Unaligned: low = (b0 & 3FH) >> sh, high = ((b1 & 3FH) << (6 - sh)) & 3FH
    MOV B, A                    ; B = GB_SH
    MOV A, M
    ANI 3FH
    CALL GFX_SHR6               ; A = low pixels
    STA GB_SPX
    ; Check cur_col + 1 < 48
    LDA GB_CURCOL
    INR A
    CPI 48
    JNC .NO_B1
    LDA GB_RSH
    MOV B, A
    INX H
    MOV A, M
    DCX H
    ANI 3FH
    CALL GFX_SHL6
    MOV B, A
    LDA GB_SPX
    ORA B
    JMP .GOT_PX
.NO_B1:
    LDA GB_SPX
.GOT_PX:
    POP B                       ; C = remaining bytes (1 = last byte of row!)
    PUSH PSW
    MOV A, C
    CPI 1
    JNZ .NO_TM
    POP PSW
    MOV B, A
    LDA GB_TMASK
    ANA B
    JMP .ST_B
.NO_TM:
    POP PSW
.ST_B:
    MOV B, A
    LDA GB_SCOL
    ORA B
    STAX D
    INX D
    INX H
    LDA GB_CURCOL
    INR A
    STA GB_CURCOL
    DCR C
    JNZ .BYTE_L
    ; Save updated dest buffer ptr
    XCHG
    SHLD GB_BUF
    LDA GB_Y
    INR A
    STA GB_Y
    LDA GB_ROWS
    DCR A
    STA GB_ROWS
    JNZ .ROW_L
    JMP GFX_LEAVE_VRAM
.EMPTY:
    LHLD GB_BUF
    XRA A
    MOV M, A
    INX H
    MOV M, A
    INX H
    MOV M, A
    INX H
    MOV M, A
    RET

; ----------------------------------------------------------------------------
; GPUT_APPLY_CELL: Apply raster op GB_ACT to VRAM byte at (HL).
; Input : HL = VRAM byte ptr, B = pixel_mask (bits 0..5), C = src_px (bits 0..5),
;         GB_SCOL = src color (bits 6..7). Preserves HL.
; ----------------------------------------------------------------------------
GPUT_APPLY_CELL:
    MOV A, M                    ; Existing VRAM byte
    MOV E, A
    ANI 3FH
    MOV D, A                    ; D = old_px (bits 0..5)
    MOV A, E
    ANI 0C0H
    MOV E, A                    ; E = old_col (bits 6..7)
    ; Mask src_px with B -> C = src_px & mask
    MOV A, C
    ANA B
    MOV C, A
    LDA GB_ACT
    ORA A
    JZ .OP_XOR
    CPI 1
    JZ .OP_PSET
    CPI 2
    JZ .OP_PRESET
    CPI 3
    JZ .OP_AND
    ; 4 = OR: new_px = old_px | (src_px & mask)
    MOV A, D
    ORA C
    MOV D, A
    MOV A, C
    ORA A
    JZ .KEEP_COL
    MOV A, M
    ANI 3FH
    JNZ .KEEP_COL
    JMP .USE_SCOL
.OP_XOR:
    ; 0 = XOR: new_px = old_px ^ (src_px & mask)
    MOV A, D
    XRA C
    MOV D, A
    MOV A, M
    ANI 3FH
    JNZ .KEEP_COL               ; Background had lit pixels -> keep its color
    MOV A, C
    ORA A
    JZ .KEEP_COL
    JMP .USE_SCOL               ; Drawing onto black -> apply sprite's color!
.OP_PSET:
    ; 1 = PSET: new_px = (old_px & ~mask) | (src_px & mask)
    MOV A, B
    CMA
    ANA D
    ORA C
    MOV D, A
    JMP .USE_SCOL
.OP_PRESET:
    ; 2 = PRESET: new_px = (old_px & ~mask) | ((~src_px) & mask)
    MOV A, C
    CMA
    ANA B
    MOV C, A
    MOV A, B
    CMA
    ANA D
    ORA C
    MOV D, A
    JMP .USE_SCOL
.OP_AND:
    ; 3 = AND: new_px = (old_px & ~mask) | ((old_px & src_px) & mask)
    MOV A, B
    CMA
    ORA C                       ; ~mask | (src & mask)
    ANA D
    MOV D, A
.KEEP_COL:
    MOV A, E
    ORA D
    MOV M, A
    RET
.USE_SCOL:
    LDA GB_SCOL
    ORA D
    MOV M, A
    RET

; ----------------------------------------------------------------------------
; RT_GPUT: Blit sprite buffer HL to (GFX_X1, GFX_Y1) with action A (0..4).
; Actions: 0=XOR (default), 1=PSET, 2=PRESET, 3=AND, 4=OR.
; ----------------------------------------------------------------------------
RT_GPUT:
    STA GB_ACT
    ; Read 4-byte header [width(2), height(2)]
    MOV E, M
    INX H
    MOV D, M                    ; DE = width
    INX H
    MOV C, M
    INX H
    MOV B, M                    ; BC = height
    INX H
    SHLD GB_BUF
    ; Validate 1 <= width <= 288 and 1 <= height <= 256
    MOV A, D
    ORA E
    RZ
    MOV A, B
    ORA C
    RZ
    MOV A, B
    ORA A
    JZ .H_OK
    CPI 1
    RNZ
    MOV A, C
    ORA A
    RNZ                         ; height > 256
.H_OK:
    MOV A, C
    STA GB_ROWS                 ; 1..255 or 0 (256)
    ; Check width <= 288
    PUSH D
    LXI H, 288
    CALL RT_ICMP                ; DE (width) vs 288
    POP D
    JC .W_OK
    JNZ .W_BAD
.W_OK:
    ; Check origin X1 in [0..287] and Y1 in [0..255]
    LHLD GFX_Y1
    MOV A, H
    ORA A
    RNZ
    MOV A, L
    STA GB_Y
    LHLD GFX_X1
    MOV A, H
    ORA A
    RM
    PUSH D                      ; Save width
    XCHG
    LXI H, 288
    CALL RT_ICMP
    POP D
    RNC                         ; X1 >= 288
    ; Setup row_bytes & tail_mask from width (DE)
    CALL GFX_BLIT_ROW_SETUP
    ; Setup dst col & shift from X1
    LHLD GFX_X1
    XCHG
    CALL GFX_X_TO_COL_BIT       ; A = col, D = bit
    STA GB_COL
    MOV A, D
    CALL GFX_BIT_TO_SH
    STA GB_SH
    MOV B, A
    MVI A, 6
    SUB B
    STA GB_RSH
    CALL GFX_ENTER_VRAM
    ; Fast turbo path: 6-px aligned (GB_SH==0), full cells (GB_TMASK==3FH),
    ; fits horizontally (GB_COL + GB_RBYTES <= 48), and XOR(0) or PSET(1)!
    LDA GB_SH
    ORA A
    JNZ .PROW_L
    LDA GB_TMASK
    CPI 3FH
    JNZ .PROW_L
    LDA GB_RBYTES
    MOV B, A
    LDA GB_COL
    ADD B
    CPI 49
    JNC .PROW_L
    LDA GB_ACT
    CPI 2
    JNC .PROW_L
    ; --- TURBO ALIGNED BLIT (~9x faster: 6-7 inst/byte!) ---
    LHLD GB_BUF
    XCHG                        ; DE = source sprite bytes
    LDA GB_COL
    MOV B, A
    LDA GB_Y
    CALL GFX_VRAM_ADDR          ; HL = initial VRAM row start
.TROW:
    PUSH H                      ; Save row start VRAM ptr
    LDA GB_RBYTES
    MOV C, A
    LDA GB_ACT
    ORA A
    JNZ .TPSET
.TXOR:
    LDAX D
    XRA M
    MOV M, A
    INX D
    INX H
    DCR C
    JNZ .TXOR
    JMP .TNX
.TPSET:
    LDAX D
    MOV M, A
    INX D
    INX H
    DCR C
    JNZ .TPSET
.TNX:
    POP H                       ; Restore row start VRAM ptr
    LDA GB_ROWS
    DCR A
    STA GB_ROWS
    JZ .PDONE
    ; Advance HL by 64 (next scanline); stop cleanly on wrap past FFFFH (y > 255)!
    LXI B, VRAM_STRIDE
    DAD B
    JC .PDONE
    JMP .TROW
.PROW_L:
    LDA GB_COL
    MOV B, A
    STA GB_CURCOL
    LDA GB_Y
    CALL GFX_VRAM_ADDR          ; HL = VRAM row ptr
    LDA GB_RBYTES
    MOV C, A                    ; C = bytes left in row
.PBYTE_L:
    PUSH B                      ; Save C (bytes remaining)
    ; Fetch next byte from GB_BUF
    PUSH H                      ; Save VRAM ptr
    LHLD GB_BUF
    MOV A, M
    INX H
    SHLD GB_BUF
    POP H                       ; Restore VRAM ptr
    MOV B, A
    ANI 0C0H
    STA GB_SCOL
    MOV A, B
    ANI 3FH
    STA GB_SPX
    ; valid_mask = (C == 1) ? GB_TMASK : 3FH
    POP B
    PUSH B
    MOV A, C
    CPI 1
    MVI A, 3FH
    JNZ .VM_OK
    LDA GB_TMASK
.VM_OK:
    STA GB_VMASK
    ; Aligned fast path (GB_SH == 0)?
    LDA GB_SH
    ORA A
    JNZ .PUNAL
    LDA GB_CURCOL
    CPI 48
    JNC .PNEXT
    LDA GB_VMASK
    MOV B, A
    LDA GB_SPX
    MOV C, A
    CALL GPUT_APPLY_CELL
    JMP .PNEXT
.PUNAL:
    ; Left cell at (HL) if cur_col < 48
    LDA GB_CURCOL
    CPI 48
    JNC .PNEXT
    LDA GB_SH
    MOV B, A
    LDA GB_VMASK
    CALL GFX_SHL6
    ORA A
    JZ .PRIGHT
    PUSH PSW                    ; Save m1
    LDA GB_SH
    MOV B, A
    LDA GB_SPX
    CALL GFX_SHL6
    MOV C, A                    ; C = s1
    POP PSW
    MOV B, A                    ; B = m1
    CALL GPUT_APPLY_CELL
.PRIGHT:
    ; Right cell at (HL+1) if cur_col + 1 < 48
    LDA GB_CURCOL
    INR A
    CPI 48
    JNC .PNEXT
    LDA GB_RSH
    MOV B, A
    LDA GB_VMASK
    CALL GFX_SHR6
    ORA A
    JZ .PNEXT
    PUSH PSW                    ; Save m2
    LDA GB_RSH
    MOV B, A
    LDA GB_SPX
    CALL GFX_SHR6
    MOV C, A                    ; C = s2
    POP PSW
    MOV B, A                    ; B = m2
    INX H
    CALL GPUT_APPLY_CELL
    DCX H
.PNEXT:
    INX H
    LDA GB_CURCOL
    INR A
    STA GB_CURCOL
    POP B
    DCR C
    JNZ .PBYTE_L
    ; Advance row; stop if done or Y wrapped past 255!
    LDA GB_ROWS
    DCR A
    STA GB_ROWS
    JZ .PDONE
    LDA GB_Y
    INR A
    STA GB_Y
    JNZ .PROW_L
.PDONE:
    JMP GFX_LEAVE_VRAM
.W_BAD:
    RET
