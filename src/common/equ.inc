; ============================================================================
; GRAFBAS - Shared Hardware, CP/M 2.2 (MIKROS 2.2), and Language Constants
; Target: TESLA PMD 85-3 (MHB8080A @ 2 MHz) under MIKROS 2.2
; ============================================================================

; --- CP/M 2.2 / MIKROS 2.2 System Addresses ---
CPM_WBOOT       EQU 0000H       ; Warm boot (exit to MIKROS)
CPM_BDOS        EQU 0005H       ; BDOS entry point
CPM_BDOS_ADDR   EQU 0006H       ; Top of TPA (16-bit address of BDOS)
CPM_FCB1        EQU 005CH       ; Default FCB 1
CPM_FCB2        EQU 006CH       ; Default FCB 2
CPM_DMA         EQU 0080H       ; Default 128-byte DMA / command tail

; --- CP/M 2.2 BDOS Function Numbers ---
BDOS_RESET      EQU 0
BDOS_CONIN      EQU 1
BDOS_CONOUT     EQU 2
BDOS_LISTOUT    EQU 5
BDOS_DIRIO      EQU 6
BDOS_PRTSTR     EQU 9
BDOS_READBUF    EQU 10
BDOS_CONSTAT    EQU 11
BDOS_VERSION    EQU 12
BDOS_RESETDSK   EQU 13
BDOS_OPEN       EQU 15
BDOS_CLOSE      EQU 16
BDOS_SFIRST     EQU 17
BDOS_SNEXT      EQU 18
BDOS_DELETE     EQU 19
BDOS_READSEQ    EQU 20
BDOS_WRITESEQ   EQU 21
BDOS_MAKE       EQU 22
BDOS_RENAME     EQU 23
BDOS_GETDISK    EQU 25
BDOS_SETDMA     EQU 26
BDOS_READRAN    EQU 33
BDOS_WRITERAN   EQU 34
BDOS_COMPSIZE   EQU 35

; --- PMD 85-3 Hardware Constants ---
VRAM_BASE       EQU 0C000H      ; 16 KB VRAM (C000H..FFFFH), 48 visible bytes/line, stride 64
VRAM_STRIDE     EQU 64          ; Bytes per scanline (bytes 0..47 visible, 48..63 hidden!)
VRAM_COLS       EQU 48          ; Visible byte columns (48 * 6 = 288 pixels)
VRAM_WIDTH      EQU 288         ; Horizontal pixel resolution (0..287)
VRAM_HEIGHT     EQU 256         ; Vertical pixel resolution (0..255)

; System 8255 PPI (keyboard, speaker, ROM/AllRAM paging)
PPI_PA          EQU 0F4H        ; Port A (keyboard column select)
PPI_PB          EQU 0F5H        ; Port B (keyboard rows + Shift/Stop)
PPI_PC          EQU 0F6H        ; Port C (PC0=1kHz, PC1=4kHz, PC2=speaker, PC4=ROM/AllRAM)
PPI_CTRL        EQU 0F7H        ; Control Word / BSR register

; 8255 BSR commands for Port C (do not disturb other bits!)
BSR_SPK_OFF     EQU 04H         ; PC2 = 0 (direct speaker low)
BSR_SPK_ON      EQU 05H         ; PC2 = 1 (direct speaker high)
BSR_ALLRAM_ON   EQU 08H         ; PC4 = 0 (disconnect ROM at E000H-FFFFH -> read VRAM!)
BSR_ROM_ON      EQU 09H         ; PC4 = 1 (reconnect Monitor ROM at E000H-FFFFH)

; Optional PMD 85-3 256 kB RAM expansion (16 x 16 kB pages, single-window port 6DH)
PMD_RAM256_PORT EQU 6DH         ; [-|VRAM|REG1|REG0|PAGE3..0]; 33H=base, 34H=PG04 in REG3

; --- GRAFBAS Value Type Tags ---
TY_INT          EQU 0           ; 16-bit signed integer (-32768..32767)
TY_FLT          EQU 1           ; 32-bit MBF single-precision float
TY_STR          EQU 2           ; String descriptor [len, 0, ptr_lo, ptr_hi]

; --- Drawing Modes for COLOR fg, mode ---
GMODE_SET       EQU 0           ; OR pixels + set color attribute
GMODE_XOR       EQU 1           ; XOR pixels + set color attribute
GMODE_RESET     EQU 2           ; Clear (erase) pixels
GMODE_PRESET    EQU 2           ; Alias for RESET

; --- ASCII Constants ---
CH_CR           EQU 0DH
CH_LF           EQU 0AH
CH_BS           EQU 08H
CH_TAB          EQU 09H
CH_EOF          EQU 1AH
CH_SPACE        EQU 20H
