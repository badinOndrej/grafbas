10 REM ==========================================================
20 REM  GRAFBAS - Interpreter vs Native Compiler Benchmark
30 REM ==========================================================
40 DEFINT I-N
50 CLS
60 S% = 0
70 FOR I = 1 TO 100
80   S% = S% + I
90   LINE (I, 10)-(287 - I, 240), I MOD 4
100 NEXT I
110 PRINT "BENCHMARK SUM="; S%
120 END
