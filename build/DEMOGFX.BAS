10 REM ==========================================================
20 REM  GRAFBAS - PMD 85-3 Direct VRAM Graphics Showcase
30 REM  Works in BOTH GBASIC.COM (interp) and GBASC.COM (compiler)
40 REM ==========================================================
50 DEFINT I-N
60 CLS
70 COLOR 0, 0
80 LINE (0, 0)-(287, 255), 0, B
90 GPRINT 8, 6, "GRAFBAS 1.0 - PMD 85-3 / MIKROS"
100 LINE (6, 18)-(281, 18), 3
110 REM --- Filled color bars (4 PMD-85-3 attributes) ---
120 FOR I = 0 TO 3
130   X1% = 12 + I * 68
140   LINE (X1%, 26)-(X1% + 56, 52), I, BF
150 NEXT I
160 GPRINT 3, 56, "COL 0      COL 1      COL 2      COL 3"
170 REM --- Concentric circles crossing y=128 (AllRAM PC4 safe!) ---
180 FOR R = 10 TO 55 STEP 9
190   C% = (R \ 9) MOD 4
200   CIRCLE (80, 145), R, C%
210 NEXT R
220 REM --- Flood-filled shapes in lower VRAM half ---
230 CIRCLE (185, 130), 22, 1
240 PAINT (185, 130), 1
250 CIRCLE (245, 130), 22, 2
260 PAINT (245, 130), 2
270 REM --- Geometric star lines ---
280 FOR I = 0 TO 12
290   A = I * 0.523599
300   X2% = 215 + CINT(36 * COS(A))
310   Y2% = 205 + CINT(36 * SIN(A))
320   LINE (215, 205)-(X2%, Y2%), 3
330 NEXT I
340 REM --- Native 6-pixel BPLOT sprite ---
350 S$ = CHR$(12) + CHR$(30) + CHR$(63) + CHR$(45) + CHR$(63) + CHR$(30) + CHR$(12)
360 FOR I = 0 TO 7
370   BPLOT 4 + I * 3, 224, S$, 1
380 NEXT I
390 GPRINT 4, 240, "DIRECT VRAM: NO SLOW MONITOR CALLS!"
400 PRINT "DEMOGFX DONE"
410 END
