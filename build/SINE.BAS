10 REM ==========================================================
20 REM  GRAFBAS - Scientific Function Plotter (WINDOW + SIN/COS)
30 REM ==========================================================
40 CLS
50 GPRINT 6, 4, "Y = SIN(X) [GREEN] & COS(X) [RED]"
60 WINDOW (-6.2832, -1.5)-(6.2832, 1.5)
70 REM Draw coordinate axes in white (color 0)
80 COLOR 0, 0
90 LINE (-6.2832, 0)-(6.2832, 0), 0
100 LINE (0, -1.4)-(0, 1.4), 0
110 REM Plot SIN(X) in green (color 1)
120 PSET (-6.2832, SIN(-6.2832)), 1
130 FOR X = -6.2 TO 6.3 STEP 0.12
140   LINE -(X, SIN(X)), 1
150 NEXT X
160 REM Plot COS(X) in red (color 2)
170 PSET (-6.2832, COS(-6.2832)), 2
180 FOR X = -6.2 TO 6.3 STEP 0.12
190   LINE -(X, COS(X)), 2
200 NEXT X
210 WINDOW
220 PRINT "SINE PLOT DONE"
230 END
