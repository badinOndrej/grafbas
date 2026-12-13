10 REM ==========================================================
20 REM  DONKEY.BAS - PMD 85-3 / MIKROS 2.2 Edition (B&W Blitter)
30 REM  Tribute to Bill Gates & Neil Konzen's 1981 IBM PC classic
40 REM  Works in BOTH GBASIC.COM (interp) and GBASC.COM (compiler)
50 REM ==========================================================
60 DEFINT A-Z
70 DIM CAR%(135), DNK%(110), BOM%(135)
80 CLS
90 COLOR 0, 0
100 REM --- Build and capture sprites using GET (6-px aligned!) ---
110 GOSUB 700
120 REM --- Title screen showcasing GET/PUT sprites ---
130 CLS
140 LINE (0, 0)-(287, 255), 0, B
150 LINE (4, 4)-(283, 251), 0, B
160 GPRINT 14, 18, "D O N K E Y . B A S"
170 LINE (80, 30)-(207, 30), 0
180 GPRINT 9, 40, "TESLA PMD 85-3 / MIKROS 2.2"
190 GPRINT 11, 52, "GRAFBAS GET/PUT BLITTER"
200 PUT (84, 86), CAR%, PSET
210 PUT (162, 94), DNK%, PSET
220 GPRINT 14, 134, "DRIVER"
230 GPRINT 27, 134, "DONKEY"
240 GPRINT 8, 166, "AVOID THE DONKEY ON THE ROAD!"
250 GPRINT 10, 184, "SPACE : SWITCH LANES"
260 GPRINT 10, 196, "ESC/Q : QUIT GAME"
270 GPRINT 9, 224, "PRESS SPACE TO START..."
280 S = 313
290 K$ = INKEY$: S = (S + 1) AND 32767
300 IF K$ = "" THEN 290
310 IF K$ = CHR$(27) OR K$ = "Q" OR K$ = "q" THEN 698
320 IF K$ <> " " THEN 290
330 RANDOMIZE S
340 REM --- Initialize game state ---
350 DS = 0: PS = 0
360 CL = 1: CY = 204: CX = 108 + CL * 72
370 GOSUB 860
380 GOSUB 960
390 REM --- Spawn a new donkey in a random lane at top of road ---
400 DL = INT(RND(1) * 2)
410 DX = 102 + DL * 72
420 DY = 4
430 PUT (DX, DY), DNK%, XOR
440 REM --- Main arcade loop (fast, zero PAUSE, zero engine beep!) ---
450 K$ = INKEY$
460 IF K$ = CHR$(27) OR K$ = "Q" OR K$ = "q" THEN 690
470 IF K$ <> " " THEN 510
480 PUT (CX, CY), CAR%, XOR
490 CL = 1 - CL: CX = 108 + CL * 72
500 PUT (CX, CY), CAR%, XOR: SOUND 720, 1: Z = INT(RND(1) * 2)
510 REM --- Fast 1-pass BPLOT center road scroll ---
520 PH = 1 - PH: IF PH = 1 THEN 526
522 FOR Y = 0 TO 224 STEP 32: BPLOT 26, Y, D1$, 1: NEXT Y: GOTO 530
526 FOR Y = 0 TO 224 STEP 32: BPLOT 26, Y, D2$, 1: NEXT Y
530 REM --- Advance donkey downward via flicker-free XOR blit ---
540 PUT (DX, DY), DNK%, XOR
550 DY = DY + 8
560 IF DY > 224 THEN 610
570 PUT (DX, DY), DNK%, XOR
580 REM --- Check collision (same lane & vertical overlap) ---
590 IF CL = DL AND DY + 26 >= CY AND DY <= CY + 40 THEN 660
600 GOTO 450
610 REM --- Passed a donkey! Move car UP the road toward the top ---
612 PUT (CX, CY), CAR%, XOR
614 CY = CY - 24
616 IF CY <= 36 THEN 630
618 PUT (CX, CY), CAR%, XOR
620 SOUND 880, 2: GPRINT 41, 120, "UP!   "
622 GOTO 400
630 REM --- WINNING STATE! Car reached the top of the road! ---
632 CY = 10: PUT (CX, CY), CAR%, XOR
634 PS = PS + 1: GOSUB 960
636 GPRINT 41, 120, "YOU   ": GPRINT 41, 130, "WIN!! "
638 SOUND 523, 3: SOUND 659, 3: SOUND 784, 4: SOUND 1046, 6
640 PAUSE 60
642 PUT (CX, CY), CAR%, XOR
644 GPRINT 41, 120, "      ": GPRINT 41, 130, "      "
646 CY = 204: PUT (CX, CY), CAR%, XOR
648 GOTO 400
660 REM --- CRASH! Donkey scores + XOR explosion ---
662 DS = DS + 1: GOSUB 960: GPRINT 41, 120, "BOOM!!"
664 FOR F = 1 TO 4
666   PUT (DX, CY - 4), BOM%, XOR
668   SOUND 240 - F * 35, 3
670   PUT (DX, CY - 4), BOM%, XOR
672 NEXT F
674 PUT (DX, DY), DNK%, XOR
676 PUT (CX, CY), CAR%, XOR
678 CY = 204: CL = 1 - DL: CX = 108 + CL * 72
680 PUT (CX, CY), CAR%, XOR
682 GPRINT 41, 120, "      "
685 GOTO 400
690 REM --- Clean exit (leave final VRAM frame visible!) ---
695 GPRINT 41, 120, "BYE!  "
698 END
700 REM ==========================================================
710 REM  Sprite Generator: Draw B&W sprites & capture via GET!
720 REM ==========================================================
730 REM --- 1. Race Car (36 x 42 px at 6,6 -> 41,47) ---
740 LINE (12, 8)-(35, 45), 0, B
750 LINE (14, 10)-(33, 43), 0, BF
760 COLOR 0, 2: LINE (17, 17)-(30, 25), 0, BF: LINE (17, 32)-(30, 38), 0, BF
770 LINE (23, 10)-(24, 15), 0, BF: LINE (23, 40)-(24, 43), 0, BF: COLOR 0, 0
780 LINE (14, 7)-(18, 9), 0, BF: LINE (29, 7)-(33, 9), 0, BF
790 LINE (7, 13)-(11, 22), 0, BF: LINE (36, 13)-(40, 22), 0, BF
800 LINE (7, 31)-(11, 41), 0, BF: LINE (36, 31)-(40, 41), 0, BF
805 LINE (10, 45)-(37, 47), 0, BF
808 GET (6, 6)-(41, 47), CAR%
810 REM --- 2. Classic Donkey (42 x 28 px at 60,6 -> 101,33) ---
812 LINE (66, 14)-(90, 24), 0, BF
814 LINE (87, 9)-(93, 16), 0, BF
816 LINE (89, 10)-(100, 15), 0, BF
818 LINE (88, 6)-(89, 10), 0, BF: LINE (92, 6)-(93, 10), 0, BF
820 PRESET (94, 11): PRESET (95, 11): PRESET (94, 12): PRESET (95, 12)
822 LINE (68, 24)-(71, 33), 0, BF: LINE (73, 24)-(75, 33), 0, BF
824 LINE (83, 24)-(85, 33), 0, BF: LINE (87, 24)-(90, 33), 0, BF
826 LINE (65, 15)-(61, 21), 0: LINE (65, 16)-(62, 22), 0
828 GET (60, 6)-(101, 33), DNK%
830 REM --- 3. Explosion Starburst (42 x 36 px at 120,6 -> 161,41) ---
832 CX0 = 141: CY0 = 24
834 CIRCLE (CX0, CY0), 14, 0: CIRCLE (CX0, CY0), 8, 0
836 LINE (121, 7)-(160, 40), 0: LINE (160, 7)-(121, 40), 0
838 LINE (141, 6)-(141, 41), 0: LINE (120, 24)-(161, 24), 0
840 LINE (126, 12)-(156, 36), 0: LINE (156, 12)-(126, 36), 0
845 GET (120, 6)-(161, 41), BOM%
846 REM --- 4. Prebuilt 16-row BPLOT center-dash patterns (1-pass scroll!) ---
847 D1$ = STRING$(8, 12) + STRING$(8, 0)
848 D2$ = STRING$(8, 0) + STRING$(8, 12)
850 RETURN
860 REM ==========================================================
870 REM  Draw Static Playfield (HUD + Two-Lane Highway)
880 REM ==========================================================
890 CLS
900 REM --- Highway borders (x=84..227) ---
910 LINE (84, 0)-(84, 255), 0: LINE (86, 0)-(86, 255), 0
920 LINE (225, 0)-(225, 255), 0: LINE (227, 0)-(227, 255), 0
930 REM --- Left HUD panel (cols 0..12) ---
932 LINE (2, 4)-(78, 251), 0, B
934 GPRINT 2, 14, "DONKEY.BAS"
936 LINE (8, 24)-(72, 24), 0
938 GPRINT 2, 40, "DONKEY:"
940 GPRINT 2, 76, "DRIVER:"
942 GPRINT 1, 140, "SPACE=LANE"
944 GPRINT 1, 156, "ESC  =QUIT"
946 GPRINT 2, 224, "PMD 85-3"
948 GPRINT 2, 236, "GRAFBAS"
950 REM --- Draw initial player car ---
952 PUT (CX, CY), CAR%, XOR
954 PH = 0
956 RETURN
960 REM --- Update Scoreboard ---
965 GPRINT 3, 54, STR$(DS) + "   "
970 GPRINT 3, 90, STR$(PS) + "   "
980 RETURN
