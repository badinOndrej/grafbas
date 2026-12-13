10 REM ==========================================================
20 REM  GRAFBAS - Fast Integer Fixed-Point Mandelbrot (PMD 85-3)
30 REM  Compile with GBASC MANDEL.BAS for native MHB8080A speed!
40 REM  Fixed-point scale: 1.0 = 32 (overflow-free in signed int16!)
50 REM ==========================================================
60 DEFINT A-Z
70 CLS
80 GPRINT 10, 2, "MANDELBROT SET (PMD 85-3)"
90 FOR PY = 16 TO 244 STEP 4
100   CY = ((PY - 130) * 44) \ 114
110   FOR PX = 12 TO 272 STEP 4
120     CX = ((PX - 188) * 60) \ 128
130     ZX = 0: ZY = 0: IT = 0
140     WHILE IT < 12
150       ZX2 = (ZX * ZX) \ 32
160       ZY2 = (ZY * ZY) \ 32
170       IF ZX2 + ZY2 > 128 THEN GOTO 230
180       NY = ((ZX * ZY) \ 16) + CY
190       ZX = ZX2 - ZY2 + CX
200       ZY = NY
210       IT = IT + 1
220     WEND
230     IF IT = 12 THEN LINE (PX, PY)-(PX + 2, PY + 2), 1, BF: GOTO 240
232     IF IT > 5 THEN LINE (PX, PY)-(PX + 2, PY + 2), 3, BF: GOTO 240
234     IF IT > 2 THEN LINE (PX, PY)-(PX + 1, PY + 1), 2, BF
240   NEXT PX
250 NEXT PY
260 PRINT "MANDELBROT DONE"
270 END
