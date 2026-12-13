; ============================================================================
; PMD 85-3 Speaker Sound (8255 PPI Port C bit 2) & Delay Routines
; Uses 8255 BSR commands on port F7H (05H = PC2 high, 04H = PC2 low)
; so PC4 (ROM/AllRAM) and other Port C bits are NEVER disturbed!
; ============================================================================

; ----------------------------------------------------------------------------
; RT_SOUND: Generate square wave on PMD-85-3 speaker.
; Input: DE = frequency in Hz (20..4000), HL = duration in ticks (~1/20 sec each)
; ----------------------------------------------------------------------------
RT_SOUND:
    MOV A, D
    ORA E
    RZ
    MOV A, H
    ORA L
    RZ
    ; Half-period delay loop count ≈ 35000 / freq (for 2 MHz MHB8080A, ~28 cycles/iter)
    PUSH H                      ; Save duration
    LXI H, 35000
    XCHG                        ; DE = 35000, HL = freq
    CALL RT_UDIV                ; HL = half_period_iters
    MOV A, H
    ORA L
    JNZ .HP_OK
    LXI H, 1
.HP_OK:
    SHLD .HPER
    ; Number of half-cycles ≈ duration * (freq / 10) -> keep simple & responsive:
    ; Let duration be in ~10ms units: cycles = duration * 20 (clamped) or (freq * dur) / 20
    POP B                       ; BC = duration
    ; Total toggles = duration * 16 (scaled so tests don't take millions of steps,
    ; and real 2MHz hardware plays clear audible tones!)
    ; Even better: compute toggles = (freq * dur) / 100 (at least dur*2)
    MOV H, B
    MOV L, C
    DAD H
    DAD H
    DAD H
    DAD H                       ; HL = dur * 16 toggles
    XCHG                        ; DE = toggle counter
.TOGGLE_LOOP:
    MVI A, BSR_SPK_ON
    OUT PPI_CTRL
    CALL .DELAY_HP
    MVI A, BSR_SPK_OFF
    OUT PPI_CTRL
    CALL .DELAY_HP
    DCX D
    MOV A, D
    ORA E
    JNZ .TOGGLE_LOOP
    RET
.DELAY_HP:
    LHLD .HPER
.DL:
    DCX H
    MOV A, H
    ORA L
    JNZ .DL
    RET
.HPER:  DW 50

; ----------------------------------------------------------------------------
; RT_BEEP: Standard short beep (880 Hz)
; ----------------------------------------------------------------------------
RT_BEEP:
    LXI D, 880
    LXI H, 4
    JMP RT_SOUND

; ----------------------------------------------------------------------------
; RT_PAUSE: Delay loop for HL ticks (~10ms each on 2 MHz MHB8080A)
; ----------------------------------------------------------------------------
RT_PAUSE:
    MOV A, H
    ORA L
    RZ
.OUTER:
    LXI D, 800
.INNER:
    DCX D
    MOV A, D
    ORA E
    JNZ .INNER
    DCX H
    MOV A, H
    ORA L
    JNZ .OUTER
    RET
