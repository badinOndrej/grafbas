; ============================================================================
; PMD 85-3 Speaker Sound (8255 PPI Port C bit 2) & Delay Routines
; Uses 8255 BSR commands on port F7H (05H = PC2 high, 04H = PC2 low)
; so PC4 (ROM/AllRAM) and other Port C bits are NEVER disturbed!
; ============================================================================

; ----------------------------------------------------------------------------
; RT_SOUND: Generate square wave on PMD-85-3 speaker with true constant
; frequency-independent duration!
; Input: DE = frequency in Hz (20..8000), HL = duration in ticks (~50ms = 1/20s)
;
; Timing @ 2.048 MHz MHB8080A:
;   Inner .DELAY_HP loop = 24 T-states/iter; full cycle = 169 + 48 * HPER T.
;   HPER = max(1, 42667 / freq - 4), STEP = HPER + 4.
;   Each 50 ms tick adds 2133 (= 102,400 / 48) to a signed cycle budget DE,
;   carrying fractional remainders seamlessly across ticks (zero 16-bit
;   overflow for any duration 1..32767 and accurate pitch & duration).
; ----------------------------------------------------------------------------
RT_SOUND:
    MOV A, D
    ORA E
    RZ
    MOV A, H
    ORA L
    RZ
    ; Save current PC2 (key-beep mute state) so playing tones never re-enables
    ; key-beep if muted via KEYBEEP OFF or SHIFT+END!
    IN PPI_PC
    ANI 04H
    STA .SAVED_PC2
    PUSH H                      ; Save duration (ticks)
    LXI H, 42667
    XCHG                        ; DE = 42667, HL = freq
    CALL RT_UDIV                ; HL = 42667 / freq
    ; HPER = max(1, HL - 4)
    MOV A, H
    ORA A
    JNZ .SUB4
    MOV A, L
    CPI 5
    JNC .SUB4
    LXI H, 1
    JMP .HP_OK
.SUB4:
    LXI D, -4
    DAD D
.HP_OK:
    SHLD .HPER
    ; .NEG_STEP = -(HPER + 4) for cycle time-budget subtraction
    LXI D, 4
    DAD D
    MOV A, L
    CMA
    MOV L, A
    MOV A, H
    CMA
    MOV H, A
    INX H
    SHLD .NEG_STEP
    POP B                       ; BC = duration in 50 ms ticks
    LXI D, 0                    ; DE = signed time budget (carries fractional remainder)
.TICK_LOOP:
    LXI H, 2133                 ; +50 ms (2133 * 48 T = 102,384 T @ 2.048 MHz)
    DAD D
    XCHG
    MOV A, D
    ORA A
    JM .NEXT_TICK               ; Very low freq (<20 Hz): wait for budget >= 0
.CYC_LOOP:
    MVI A, BSR_SPK_ON
    OUT PPI_CTRL
    CALL .DELAY_HP
    MVI A, BSR_SPK_OFF
    OUT PPI_CTRL
    CALL .DELAY_HP
    LHLD .NEG_STEP
    DAD D                       ; HL = budget - (HPER + 4)
    XCHG
    MOV A, D
    ORA A
    JP .CYC_LOOP
.NEXT_TICK:
    DCX B
    MOV A, B
    ORA C
    JNZ .TICK_LOOP
    LDA .SAVED_PC2
    ORA A
    RZ
    MVI A, BSR_SPK_ON           ; Restore key-beep mute (PC2 = 1)
    OUT PPI_CTRL
    RET
.DELAY_HP:
    LHLD .HPER
.DL:
    DCX H
    MOV A, H
    ORA L
    JNZ .DL
    RET
.HPER:      DW 50
.NEG_STEP:  DW -54
.SAVED_PC2: DB 0

; ----------------------------------------------------------------------------
; RT_KEYBEEP_TOG / RT_KEYBEEP_SET: Control PMD 85-3 keyboard click (8255 PC2)
; - RT_KEYBEEP_TOG: Toggle current PC2 state (same hardware effect as SHIFT+END)
; - RT_KEYBEEP_SET: A = 0  -> OFF (PC2=1, yellow LED on, key click muted)
;                   A != 0 -> ON  (PC2=0, yellow LED off, key click active)
; Uses 8255 BSR commands on port F7H so PC4 (AllRAM) is NEVER disturbed!
; ----------------------------------------------------------------------------
RT_KEYBEEP_TOG:
    IN PPI_PC
    ANI 04H                     ; 0 (beep on) -> pass 0 (turn off); 4 -> pass 4 (turn on)
RT_KEYBEEP_SET:
    ORA A
    MVI A, BSR_SPK_ON           ; 0 -> OFF (PC2 = 1, yellow LED on)
    JZ .DO_OUT
    MVI A, BSR_SPK_OFF          ; nonzero -> ON (PC2 = 0, yellow LED off)
.DO_OUT:
    OUT PPI_CTRL
    RET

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
