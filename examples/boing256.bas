10 REM ===============================================================
20 REM  GRAFBAS 1.1 - 256 kB RAM Showcase: 3D Boing Ball Demo
30 REM  Pre-renders 16 rotating 78x76 3D sphere frames (~15.9 kB of
40 REM  GET/PUT sprite arrays) into expanded 256 kB interpreter RAM
50 REM  for flicker-free, 6-px aligned byte-wide animation on PMD 85-3.
60 REM  Requires GBASIC.COM + GBASIC.OVL on a 256 kB PMD 85-3!
70 REM ===============================================================
80 DEFINT A-Z
90 CLS : KEYBEEP OFF
100 RM = FRE(0)
110 IF RM >= 16500 THEN GOTO 160
120 PRINT "BOING256 requires PMD 85-3 256 kB RAM + GBASIC.OVL!"
130 PRINT "Free RAM:"; RM; "bytes (needs ~16500 bytes)."
140 KEYBEEP ON : END
150 REM --- Create hot scalars FIRST (O(1) lookup before 16 arrays!) ---
160 I = 0 : J = 0 : D = 0 : W = 0 : Y1 = 0 : Y2 = 0 : XA = 0 : XB = 0
170 X1 = 0 : X2 = 0 : X3 = 0 : X4 = 0 : LB = 0 : CC = 0 : FR = 0
180 N = 0 : A = 0 : W0 = 0 : BX = 102 : BY = 30 : DX = 6 : Y4 = 120
190 VY4 = 0 : DR = 1 : PX = 0 : CX = 39 : C2 = 159 : CY = 78
200 G = 0 : GX1 = 0 : GX2 = 0 : K$ = ""
210 REM --- Allocate 16 x 992-byte (78x76) sprite frame buffers (15,904 B!) ---
220 DIM HW(8), SN(64), MX(6), MC(6)
230 DIM F0(496), F1(496), F2(496), F3(496)
240 DIM F4(496), F5(496), F6(496), F7(496)
250 DIM F8(496), F9(496), FA(496), FB(496)
260 DIM FC(496), FD(496), FE(496), FF(496)
270 REM --- Precompute 8 paired 4-px hemisphere half-widths (R=30) & sine ---
280 FOR I = 0 TO 7
290   D = I * 4 + 2
300   HW(I) = INT(SQR(900 - D * D) + .5)
310 NEXT I
320 FOR I = 0 TO 32
330   D = INT(100! * SIN((I - 32) * .0490874) + .5)
340   SN(I) = D : SN(64 - I) = -D
350 NEXT I
360 REM --- Pre-render banner & progress bar ---
370 COLOR 0 : GPRINT 6, 8, "GRAFBAS 1.1  256kB BOING BALL DEMO"
380 COLOR 1 : GPRINT 3, 24, "PRE-RENDERING 16 3D FRAMES (15.9kB RAM)"
390 COLOR 0 : LINE (44, 210)-(244, 224), 0, B
400 REM --- Render 8 pairs (FR & FR+8 simultaneously -> 16 frames!) ---
410 FOR FR = 0 TO 7
420   COLOR 0, 2
430   LINE (0, 40)-(77, 115), 0, BF : LINE (120, 40)-(197, 115), 0, BF
440   COLOR 0, 0
450   N = 0 : MX(0) = -100 : A = FR * 2 : W0 = 0 : IF A = 0 THEN W0 = 1
460   WHILE A <= 64
470     IF A > 0 AND A < 64 THEN N = N + 1 : MX(N) = SN(A) : MC(N) = W0 : W0 = 1 - W0
480     A = A + 16
490   WEND
500   N = N + 1 : MX(N) = 100 : MC(N) = W0
510   REM 8 paired 4-px scanline bands draw BOTH hemispheres of BOTH frames!
520   FOR I = 0 TO 7
530     D = I * 4 : W = HW(I) : IF W = 0 THEN GOTO 660
540     Y1 = CY - D - 4 : Y2 = CY + D
550     LB = 0 : IF D >= 16 THEN LB = 1
560     FOR J = 1 TO N
570       XA = (W * MX(J - 1)) \ 100 : XB = (W * MX(J)) \ 100
580       IF XB < XA THEN GOTO 650
590       X1 = CX + XA : X2 = CX + XB : X3 = C2 + XA : X4 = C2 + XB
600       CC = (LB + MC(J)) AND 1
610       IF CC = 0 THEN GOTO 635
620       LINE (X1, Y1)-(X2, Y1 + 1), 2, BF : LINE (X1, Y2)-(X2, Y2 + 3), 0, BF
625       LINE (X3, Y1)-(X4, Y1 + 3), 0, BF : LINE (X3, Y2)-(X4, Y2 + 1), 2, BF
630       GOTO 650
635       LINE (X1, Y1)-(X2, Y1 + 3), 0, BF : LINE (X1, Y2)-(X2, Y2 + 1), 2, BF
640       LINE (X3, Y1)-(X4, Y1 + 1), 2, BF : LINE (X3, Y2)-(X4, Y2 + 3), 0, BF
650     NEXT J
660   NEXT I
670   CIRCLE (CX, CY), 30, 0 : CIRCLE (C2, CY), 30, 0
680   REM Capture both 78x76 sprites (with self-erasing black margin) into F0..FF
690   ON FR + 1 GOSUB 900,905,910,915,920,925,930,935
700   PX = 46 + FR * 24 : LINE (PX, 212)-(PX + 22, 222), 1, BF
710   COLOR 0 : GPRINT 19, 234, "FRAMES" + STR$((FR + 1) * 2) + "/16 "
720 NEXT FR
730 REM --- Draw Boing Arena (Header + Perspective Floor Grid) ---
740 CLS
750 COLOR 0 : GPRINT 6, 2, "GRAFBAS 1.1  256kB BOING BALL DEMO"
760 COLOR 1 : GPRINT 2, 12, "16x78x76 SPRITES IN RAM (" + MID$(STR$(FRE(0)), 2) + "B FREE) Q=QUIT"
770 LINE (0, 22)-(287, 22), 3
780 LINE (0, 224)-(287, 224), 3
790 LINE (0, 232)-(287, 232), 3
800 LINE (0, 242)-(287, 242), 3
810 LINE (0, 254)-(287, 254), 3
820 FOR G = -4 TO 4
830   GX1 = 144 + G * 32 : GX2 = 144 + (G * 415) \ 10 : EY = 255
840   IF GX2 < 0 THEN EY = 224 + (31 * GX1) \ (GX1 - GX2) : GX2 = 0
850   IF GX2 > 287 THEN EY = 224 + (31 * (287 - GX1)) \ (GX2 - GX1) : GX2 = 287
860   LINE (GX1, 224)-(GX2, EY), 3
870 NEXT G
880 GOTO 1000
900 GET (0, 40)-(77, 115), F0 : GET (120, 40)-(197, 115), F8 : RETURN
905 GET (0, 40)-(77, 115), F1 : GET (120, 40)-(197, 115), F9 : RETURN
910 GET (0, 40)-(77, 115), F2 : GET (120, 40)-(197, 115), FA : RETURN
915 GET (0, 40)-(77, 115), F3 : GET (120, 40)-(197, 115), FB : RETURN
920 GET (0, 40)-(77, 115), F4 : GET (120, 40)-(197, 115), FC : RETURN
925 GET (0, 40)-(77, 115), F5 : GET (120, 40)-(197, 115), FD : RETURN
930 GET (0, 40)-(77, 115), F6 : GET (120, 40)-(197, 115), FE : RETURN
935 GET (0, 40)-(77, 115), F7 : GET (120, 40)-(197, 115), FF : RETURN
1000 REM --- Real-time 6-px aligned Boing Animation Loop ---
1010 BX = 102 : DX = 6 : Y4 = 120 : VY4 = 0 : FR = 0 : DR = 1
1020 BY = Y4 \ 4
1030 ON FR + 1 GOSUB 1200,1205,1210,1215,1220,1225,1230,1235,1240,1245,1250,1255,1260,1265,1270,1275
1040 REM Gravity bounce (|DY| <= 6 px/frame -> 100% self-erasing PSET!)
1050 VY4 = VY4 + 2 : IF VY4 > 24 THEN VY4 = 24
1060 Y4 = Y4 + VY4
1070 IF Y4 < 100 THEN Y4 = 100 : VY4 = 0
1080 IF Y4 >= 584 THEN Y4 = 584 : VY4 = -24 : SOUND 130, 2
1090 REM Horizontal bounce (always multiple of 6 -> turbo byte-aligned PUT!)
1100 BX = BX + DX
1110 IF BX <= 0   THEN BX = 0   : DX = 6  : DR = 1  : SOUND 260, 1
1120 IF BX >= 210 THEN BX = 210 : DX = -6 : DR = -1 : SOUND 260, 1
1130 REM Advance 3D spin phase (0..15)
1140 FR = (FR + DR) AND 15
1150 K$ = INKEY$
1160 IF K$ = "Q" OR K$ = "q" OR K$ = CHR$(27) THEN GOTO 1300
1170 GOTO 1020
1200 PUT (BX, BY), F0, PSET : RETURN
1205 PUT (BX, BY), F1, PSET : RETURN
1210 PUT (BX, BY), F2, PSET : RETURN
1215 PUT (BX, BY), F3, PSET : RETURN
1220 PUT (BX, BY), F4, PSET : RETURN
1225 PUT (BX, BY), F5, PSET : RETURN
1230 PUT (BX, BY), F6, PSET : RETURN
1235 PUT (BX, BY), F7, PSET : RETURN
1240 PUT (BX, BY), F8, PSET : RETURN
1245 PUT (BX, BY), F9, PSET : RETURN
1250 PUT (BX, BY), FA, PSET : RETURN
1255 PUT (BX, BY), FB, PSET : RETURN
1260 PUT (BX, BY), FC, PSET : RETURN
1265 PUT (BX, BY), FD, PSET : RETURN
1270 PUT (BX, BY), FE, PSET : RETURN
1275 PUT (BX, BY), FF, PSET : RETURN
1300 CLS : KEYBEEP ON : PRINT "BOING256 finished. Free RAM:"; FRE(0) : END
