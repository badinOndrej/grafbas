#!/usr/bin/env python3
"""
End-to-end tests for the NATIVE PMD-85-3 / MIKROS 2.2 BASIC Compiler (GBASC.COM):
1. Runs GBASC.COM inside the PMD-85-3 / MIKROS 2.2 simulator to compile .BAS -> .COM
2. Runs the resulting standalone .COM executable inside the PMD-85-3 / MIKROS 2.2 simulator
3. Verifies arithmetic, float/math, strings, arrays, control flow, DATA/READ, graphics,
   AND compares compiled vs interpreted execution speed!
"""

import os
import shutil
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GBASC_COM = os.path.join(ROOT, "build", "GBASC.COM")
GRT_BIN = os.path.join(ROOT, "build", "GRT.BIN")
GBASIC_COM = os.path.join(ROOT, "build", "GBASIC.COM")
sys.path.insert(0, os.path.join(ROOT, "tools"))
from pmd_sim import PMD85Simulator


def compile_and_run(bas_source: str, stdin_text: str = "", max_steps: int = 10_000_000):
    with tempfile.TemporaryDirectory() as tmpd:
        shutil.copy2(GRT_BIN, os.path.join(tmpd, "GRT.BIN"))
        bas_path = os.path.join(tmpd, "PROG.BAS")
        com_path = os.path.join(tmpd, "PROG.COM")
        with open(bas_path, "w", encoding="latin1") as f:
            f.write(bas_source)

        # Step 1: Run native GBASC.COM on PMD-85-3 / MIKROS 2.2 to compile PROG.BAS -> PROG.COM
        sim_c = PMD85Simulator(disk_dir=tmpd, rom_enabled_on_boot=True)
        with open(GBASC_COM, "rb") as f:
            sim_c.load_com(f.read(), args="PROG.BAS")
        sim_c.run(max_steps=10_000_000)
        comp_out = sim_c.get_stdout()
        if not os.path.isfile(com_path):
            raise AssertionError(f"GBASC.COM failed to produce PROG.COM! Output:\n{comp_out}")

        # Step 2: Run the compiled standalone PROG.COM on PMD-85-3 / MIKROS 2.2!
        sim_r = PMD85Simulator(disk_dir=tmpd, stdin_text=stdin_text, rom_enabled_on_boot=True)
        with open(com_path, "rb") as f:
            com_bytes = f.read()
        sim_r.load_com(com_bytes)
        sim_r.run(max_steps=max_steps)
        return comp_out, sim_r, len(com_bytes)


class TestNativeCompiler(unittest.TestCase):
    def test_compile_math_flow_arrays_strings_data(self):
        src = """
10 DEFINT I-N
20 S% = 0
30 FOR I = 1 TO 100
40   S% = S% + I
50 NEXT I
60 PRINT "SUM100="; S%
70 DIM M%(3, 3)
80 FOR I = 0 TO 3: FOR J = 0 TO 3: M%(I, J) = I * 10 + J: NEXT J, I
90 PRINT "MAT="; M%(3, 2)
100 X = 10.0: Y = 0.0
110 WHILE X > 0
120   Y = Y + X
130   X = X - 2.5
140 WEND
150 PRINT "WH="; Y
160 A$ = "PMD": B$ = "85-3"
170 C$ = A$ + "-" + B$
180 PRINT C$; " LEN="; LEN(C$); " MID="; MID$(C$, 5, 2)
190 READ T$, V%
200 PRINT T$; "="; V%
210 IF V% = 42 THEN PRINT "OK" ELSE PRINT "BAD"
220 ON 2 GOSUB 300, 310
230 PRINT "SQR9="; SQR(9)
240 END
300 PRINT "SUB1": RETURN
310 PRINT "SUB2": RETURN
400 DATA "ANS", 42
"""
        comp_out, sim, com_size = compile_and_run(src.lstrip())
        out = sim.get_stdout()
        self.assertIn("Compiled", comp_out)
        self.assertIn("SUM100= 5050", out)
        self.assertIn("MAT= 32", out)
        self.assertIn("WH= 25", out)
        self.assertIn("PMD-85-3 LEN= 8  MID=85", out)
        self.assertIn("ANS= 42", out)
        self.assertIn("OK", out)
        self.assertNotIn("BAD", out)
        self.assertIn("SUB2", out)
        self.assertNotIn("SUB1", out)
        self.assertIn("SQR9= 3", out)

    def test_compile_graphics_and_window(self):
        src = """
10 CLS
20 COLOR 1, 0
30 LINE (10, 10)-(80, 50), 1, BF
40 COLOR 2
50 CIRCLE (144, 160), 35
60 PAINT (144, 160), 2
70 PRINT "PT="; POINT(144, 160); POINT(2, 2)
80 WINDOW (-1, -1)-(1, 1)
90 PSET (0, 0), 3
100 WINDOW
110 PRINT "WIN="; POINT(144, 127)
120 GPRINT 4, 4, "COMPILED GFX"
130 BEEP
140 END
"""
        comp_out, sim, _ = compile_and_run(src.lstrip())
        out = sim.get_stdout()
        self.assertIn("PT= 1  0", out)
        self.assertIn("WIN= 1", out)
        self.assertTrue(sim.get_pixel(30, 30)[0])
        self.assertEqual(sim.get_pixel(30, 30)[1], 1)
        self.assertTrue(sim.get_pixel(144, 160)[0])
        self.assertEqual(sim.get_pixel(144, 160)[1], 2)
        self.assertTrue(sim.get_pixel(144, 127)[0])
        self.assertGreater(sim.speaker_toggles, 10)

    def test_compiled_speedup_vs_interpreter(self):
        """Measure actual instruction speedup of GBASC-compiled native 8080 vs GBASIC interpreter!"""
        bench = """
10 DEFINT I-N
20 S% = 0
30 FOR I = 1 TO 200
40   S% = S% + I
50 NEXT I
60 PRINT S%
70 END
"""
        # Compiled run
        _, sim_comp, _ = compile_and_run(bench.lstrip())
        self.assertIn("20100", sim_comp.get_stdout())

        # Interpreted run (autoload PROG.BAS)
        with tempfile.TemporaryDirectory() as tmpd:
            with open(os.path.join(tmpd, "BENCH.BAS"), "w", encoding="latin1") as f:
                f.write(bench.lstrip())
            sim_int = PMD85Simulator(disk_dir=tmpd, stdin_text="SYSTEM\n", rom_enabled_on_boot=True)
            with open(GBASIC_COM, "rb") as f:
                sim_int.load_com(f.read(), args="BENCH.BAS")
            sim_int.run(max_steps=10_000_000)
            self.assertIn("20100", sim_int.get_stdout())

        speedup = sim_int.steps / max(1, sim_comp.steps)
        print(
            f"\n[BENCHMARK] Interpreted: {sim_int.steps:,} inst | "
            f"Compiled: {sim_comp.steps:,} inst | Speedup: {speedup:.1f}x"
        )
        self.assertGreater(speedup, 10.0)

    def test_compile_mbasic80_using_width_lprint_write_and_extended(self):
        src = (
            '10 PRINT USING "##.##"; .78\n'
            '20 PRINT USING "+##.##  "; -68.95, 2.4, 55.6, -.9\n'
            '30 PRINT USING "**$##.##"; 2.34\n'
            '40 PRINT USING "####,.##"; 1234.5\n'
            '50 PRINT USING "##.##^^^^"; 234.56\n'
            '60 PRINT USING "_!##.##_!"; 12.34\n'
            '70 PRINT USING ".##"; .999\n'
            '80 A$="LOOK": B$="OUT"\n'
            '90 PRINT USING "\\   \\"; A$; B$\n'
            '100 WIDTH 18\n'
            '110 PRINT "ABCDEFGHIJKLMNOPQRSTUVWXYZ"\n'
            '120 WIDTH 48\n'
            '130 WRITE 80, 90, "OK"\n'
            '140 LPRINT "L:"; 7;\n'
            '150 PRINT "LPOS="; LPOS(0)\n'
            '160 LPRINT\n'
            '170 LPRINT USING "$$###.##"; 9.5\n'
            '180 PRINT "OCT="; OCT$(24); " O="; &O347; &1234\n'
            '190 PRINT "OP="; (0 IMP 0); (1 IMP 0); (5 EQV 5); (5 EQV 6)\n'
            '200 S$="KANSAS CITY, MO": MID$(S$, 14)="KS": PRINT S$\n'
            '210 F$=SPACE$(8): RSET F$="HI": PRINT "["; F$; "]"\n'
            '220 LSET F$="HI": PRINT "["; F$; "]"\n'
            '230 PRINT "CV="; CVI(MKI$(-1234)); CVS(MKS$(3.25))\n'
            '240 OPTION BASE 1: DIM A%(4): A%(1)=11: A%(4)=44: PRINT "OB="; A%(1); A%(4)\n'
            '250 ON ERROR GOTO 340\n'
            '260 ERROR 210\n'
            '270 PRINT "AFTER_RN"\n'
            '280 TRON\n'
            '290 Z% = 5\n'
            '300 TROFF\n'
            '310 POKE &H7000, &H34: POKE &H7001, &HC9\n'
            '320 DEF USR0 = &H7000: P% = &H7000: V% = 100\n'
            '325 CALL P%(V%): PRINT "U="; USR0(41); "C="; V%; "VP="; PEEK(VARPTR(V%))\n'
            '330 K$ = INPUT$(3): PRINT "IN="; K$\n'
            '335 END\n'
            '340 PRINT "T="; ERR; ERL\n'
            '350 RESUME NEXT\n'
        )
        comp_out, sim, _ = compile_and_run(src, stdin_text="ABC")
        out = sim.get_stdout()
        lpt = sim.get_lpt()
        self.assertIn("Compiled", comp_out)
        self.assertNotIn("?RT Error", out)
        self.assertIn(" 0.78\r\n", out)
        self.assertIn("-68.95   +2.40  +55.60   -0.90", out)
        self.assertIn("***$2.34", out)
        self.assertIn("1,234.50", out)
        self.assertIn(" 2.35E+02", out)
        self.assertIn("!12.34!", out)
        self.assertIn("%1.00", out)
        self.assertIn("LOOK OUT  ", out)
        self.assertIn("ABCDEFGHIJKLMNOPQR\r\nSTUVWXYZ", out)
        self.assertIn('80,90,"OK"', out)
        self.assertIn("LPOS= 5", out)
        self.assertIn("L: 7 ", lpt)
        self.assertIn("   $9.50", lpt)
        self.assertIn("OCT=30 O= 231  668", out)
        self.assertIn("OP=-1 -2 -1 -4", out)
        self.assertIn("KANSAS CITY, KS", out)
        self.assertIn("[      HI]", out)
        self.assertIn("[HI      ]", out)
        self.assertIn("CV=-1234  3.25", out)
        self.assertIn("OB= 11  44", out)
        self.assertIn("T= 210  260", out)
        self.assertIn("AFTER_RN", out)
        self.assertIn("[290][300]", out)
        self.assertIn("U= 42 C= 101 VP= 101", out)
        self.assertIn("IN=ABC", out)

    def test_compile_null_name_reset(self):
        with tempfile.TemporaryDirectory() as tmpd:
            shutil.copy2(GRT_BIN, os.path.join(tmpd, "GRT.BIN"))
            oldp = os.path.join(tmpd, "OLD.DAT")
            newp = os.path.join(tmpd, "NEW.DAT")
            with open(oldp, "w") as f:
                f.write("DATA")
            bas_path = os.path.join(tmpd, "PROG.BAS")
            com_path = os.path.join(tmpd, "PROG.COM")
            src = (
                '10 NAME "OLD.DAT" AS "NEW.DAT"\n'
                '20 RESET\n'
                '30 NULL 2\n'
                '40 PRINT "NN"\n'
                '50 NULL 0\n'
                '60 END\n'
            )
            with open(bas_path, "w", encoding="latin1") as f:
                f.write(src)
            sim_c = PMD85Simulator(disk_dir=tmpd, rom_enabled_on_boot=True)
            with open(GBASC_COM, "rb") as f:
                sim_c.load_com(f.read(), args="PROG.BAS")
            sim_c.run(max_steps=10_000_000)
            self.assertTrue(os.path.isfile(com_path))
            sim_r = PMD85Simulator(disk_dir=tmpd, rom_enabled_on_boot=True)
            with open(com_path, "rb") as f:
                sim_r.load_com(f.read())
            sim_r.run(max_steps=5_000_000)
            self.assertFalse(os.path.exists(oldp))
            self.assertTrue(os.path.isfile(newp))
            self.assertIn("NN\r\n\x00\x00", sim_r.get_stdout())

    def test_compile_array_lvalues_in_input_read_line_input_swap(self):
        src = (
            '10 DIM A(3), M%(2, 2), S$(2)\n'
            '20 FOR I = 1 TO 3\n'
            '30   PRINT "GRADE";I; : INPUT A(I)\n'
            '40 NEXT I\n'
            '50 SWAP A(1), A(3)\n'
            '60 PRINT "G="; A(1); A(2); A(3)\n'
            '70 FOR I = 1 TO 2: READ M%(I, 1): NEXT I\n'
            '80 SWAP M%(1, 1), M%(2, 1)\n'
            '90 PRINT "M="; M%(1, 1); M%(2, 1)\n'
            '100 LINE INPUT S$(1)\n'
            '110 S$(2) = "FIRST"\n'
            '120 SWAP S$(1), S$(2)\n'
            '130 PRINT "S="; S$(1); "|"; S$(2)\n'
            '140 END\n'
            '200 DATA 10, 20\n'
        )
        comp_out, sim, _ = compile_and_run(src, stdin_text="95.5\n80\n72.5\nHELLO, WORLD\n")
        out = sim.get_stdout()
        self.assertIn("Compiled", comp_out)
        self.assertNotIn("?RT Error", out)
        self.assertIn("G= 72.5  80  95.5", out)
        self.assertIn("M= 20  10", out)
        self.assertIn("S=FIRST|HELLO, WORLD", out)

    def test_compile_underscore_and_drive_prefix_cmdline(self):
        with tempfile.TemporaryDirectory() as tmpd:
            shutil.copy2(GRT_BIN, os.path.join(tmpd, "GRT.BIN"))
            bas_path = os.path.join(tmpd, "DEMO_GFX.BAS")
            com_path = os.path.join(tmpd, "OUT_BIN.COM")
            with open(bas_path, "w", encoding="latin1") as f:
                f.write('10 PRINT "UNDERSCORE OK"\n20 END\n')
            sim_c = PMD85Simulator(disk_dir=tmpd, rom_enabled_on_boot=True)
            with open(GBASC_COM, "rb") as f:
                sim_c.load_com(f.read(), args="C:DEMO_GFX C:OUT_BIN")
            sim_c.run(max_steps=10_000_000)
            self.assertIn("Compiled", sim_c.get_stdout())
            self.assertTrue(os.path.isfile(com_path))
            sim_r = PMD85Simulator(disk_dir=tmpd, rom_enabled_on_boot=True)
            with open(com_path, "rb") as f:
                sim_r.load_com(f.read())
            sim_r.run(max_steps=5_000_000)
            self.assertIn("UNDERSCORE OK", sim_r.get_stdout())

    def test_compile_disk_file_io_seq_random_and_errors(self):
        with tempfile.TemporaryDirectory() as tmpd:
            shutil.copy2(GRT_BIN, os.path.join(tmpd, "GRT.BIN"))
            bas_path = os.path.join(tmpd, "FILEIO.BAS")
            com_path = os.path.join(tmpd, "FILEIO.COM")
            src = (
                '10 ON ERROR GOTO 500\n'
                '20 OPEN "O", #1, "SEQ.DAT"\n'
                '30 PRINT #1, "LINE ONE"\n'
                '40 PRINT #1, USING "N=##.#"; 7.5\n'
                '50 WRITE #1, 99, "A, B", 2.25\n'
                '60 CLOSE #1\n'
                '70 OPEN "I", 1, "SEQ.DAT"\n'
                '80 LINE INPUT #1, L1$\n'
                '90 LINE INPUT #1, L2$\n'
                '100 DIM K%(2)\n'
                '110 INPUT #1, K%(1), S$, V\n'
                '120 PRINT "S="; L1$; "|"; L2$; "|"; K%(1); "|"; S$; "|"; V; "|EOF="; EOF(1)\n'
                '130 CLOSE\n'
                '140 OPEN "I", #2, "SEQ.DAT"\n'
                '150 PRINT "INPS="; INPUT$(4, #2); "LOF="; LOF(2)\n'
                '160 CLOSE #2\n'
                '170 OPEN "R", #1, "RAN.DAT", 20\n'
                '180 FIELD #1, 8 AS F1$, 2 AS F2$, 4 AS F3$\n'
                '190 LSET F1$ = "PMD85": LSET F2$ = MKI$(512): LSET F3$ = MKS$(1.5)\n'
                '200 PUT #1, 2\n'
                '210 RSET F1$ = "OK": LSET F2$ = MKI$(7): LSET F3$ = MKS$(3.25)\n'
                '220 PUT #1, 1\n'
                '230 CLOSE #1\n'
                '240 OPEN "R", #3, "RAN.DAT", 20\n'
                '250 FIELD #3, 8 AS F1$, 2 AS F2$, 4 AS F3$\n'
                '260 GET #3, 2: PRINT "R2=["; F1$; "]"; CVI(F2$); CVS(F3$); "LOF="; LOF(3)\n'
                '270 GET #3, 1: PRINT "R1=["; F1$; "]"; CVI(F2$); CVS(F3$); "LOC="; LOC(3)\n'
                '280 FIELD #3, 25 AS BIG$\n'
                '290 CLOSE #3\n'
                '300 KILL "SEQ.DAT"\n'
                '310 OPEN "I", #1, "SEQ.DAT"\n'
                '320 PRINT "ERRS="; E$\n'
                '330 END\n'
                '500 E$ = E$ + STR$(ERR)\n'
                '510 RESUME NEXT\n'
            )
            with open(bas_path, "w", encoding="latin1") as f:
                f.write(src)
            sim_c = PMD85Simulator(disk_dir=tmpd, rom_enabled_on_boot=True)
            with open(GBASC_COM, "rb") as f:
                sim_c.load_com(f.read(), args="FILEIO.BAS")
            sim_c.run(max_steps=15_000_000)
            comp_out = sim_c.get_stdout()
            self.assertIn("Compiled", comp_out)
            self.assertTrue(os.path.isfile(com_path))

            sim_r = PMD85Simulator(disk_dir=tmpd, rom_enabled_on_boot=True)
            with open(com_path, "rb") as f:
                sim_r.load_com(f.read())
            sim_r.run(max_steps=15_000_000)
            out = sim_r.get_stdout()
            self.assertNotIn("?RT Error", out)
            self.assertIn("S=LINE ONE|N= 7.5| 99 |A, B| 2.25 |EOF=-1", out)
            self.assertIn("INPS=LINELOF= 1", out)
            self.assertIn("R2=[PMD85   ] 512  1.5 LOF= 2", out)
            self.assertIn("R1=[      OK] 7  3.25 LOC= 1", out)
            # 50 = FIELD overflow (25 > 20), 53 = File not found after KILL
            self.assertIn("ERRS= 50 53", out)
            self.assertFalse(os.path.exists(os.path.join(tmpd, "SEQ.DAT")))
            self.assertTrue(os.path.isfile(os.path.join(tmpd, "RAN.DAT")))

    def test_compile_string_gc_stress(self):
        # Churn >30 KB of temporary strings inside a ~22 KB heap -> must trigger auto-GC
        # while preserving live scalars, string arrays, substring slices, and FRE("")!
        src = (
            '10 DIM A$(3)\n'
            '20 KEEP$ = "PMD85-GRAFBAS-KEEP"\n'
            '30 SLICE$ = MID$(KEEP$, 7, 7)\n'
            '40 A$(1) = "ARR1-" + "VALUE"\n'
            '50 A$(2) = "ARR2-" + "OK"\n'
            '60 F0 = FRE("")\n'
            '70 FOR I = 1 TO 600\n'
            '80   T$ = STRING$(50, 65) + STR$(I)\n'
            '90 NEXT I\n'
            '100 F1 = FRE("")\n'
            '110 PRINT "KEEP="; KEEP$; "|SL="; SLICE$\n'
            '120 PRINT "ARR="; A$(1); "|"; A$(2); "|T="; RIGHT$(T$, 4)\n'
            '130 PRINT "GC_OK="; (F0 - F1 < 300)\n'
            '140 END\n'
        )
        comp_out, sim, _ = compile_and_run(src, max_steps=20_000_000)
        out = sim.get_stdout()
        self.assertIn("Compiled", comp_out)
        self.assertNotIn("?RT Error", out)
        self.assertIn("KEEP=PMD85-GRAFBAS-KEEP|SL=GRAFBAS", out)
        self.assertIn("ARR=ARR1-VALUE|ARR2-OK|T= 600", out)
        self.assertIn("GC_OK=-1", out)

    def test_compile_gwbasic_graphics_get_put_blitter(self):
        src = (
            '10 CLS: DIM S%(60), T%(60)\n'
            '20 LINE (6, 10)-(11, 15), 1, BF\n'
            '30 LINE (12, 10)-(17, 15), 2, BF\n'
            '40 GET (6, 10)-(17, 15), S%\n'
            '50 PUT (60, 140), S%, PSET\n'
            '60 PUT (90, 140), S%\n'
            '70 P1 = POINT(92, 142)\n'
            '80 PUT (90, 140), S%, XOR\n'
            '90 P2 = POINT(92, 142)\n'
            '100 LINE (2, 30)-(11, 33), 3, BF\n'
            '110 GET (2, 30)-(11, 33), T%(10)\n'
            '120 PUT (23, 180), T%(10), PSET\n'
            '130 LINE (120, 40)-(129, 43), 0, BF\n'
            '140 PUT (120, 40), T%(10), PRESET\n'
            '150 LINE (150, 40)-(159, 43), 0, BF\n'
            '160 PUT (150, 40), T%(10), AND\n'
            '170 PUT (180, 40), T%(10), OR\n'
            '180 PUT (284, 253), S%, PSET\n'
            '190 PRINT "XOR="; P1; P2; "PRE="; POINT(122, 41); "AND="; POINT(152, 41); "OR="; POINT(182, 41)\n'
            '200 END\n'
        )
        comp_out, sim, _ = compile_and_run(src, max_steps=15_000_000)
        out = sim.get_stdout()
        self.assertIn("Compiled", comp_out)
        self.assertNotIn("?RT Error", out)
        self.assertIn("XOR= 1  0 PRE= 0 AND= 1 OR= 1", out)
        self.assertEqual(sim.get_pixel(62, 142), (True, 1))
        self.assertEqual(sim.get_pixel(68, 142), (True, 2))
        self.assertEqual(sim.get_pixel(22, 180)[0], False)
        self.assertEqual(sim.get_pixel(23, 180)[0], True)
        self.assertEqual(sim.get_pixel(32, 183)[0], True)
        self.assertEqual(sim.get_pixel(33, 180)[0], False)
        self.assertEqual(sim.get_pixel(287, 255)[0], True)

    def test_compile_keybeep(self):
        src = (
            '10 PRINT "I="; INP(&HF6) AND 4\n'
            '20 KEYBEEP OFF : PRINT "O="; INP(&HF6) AND 4\n'
            '30 SOUND 880, 2 : PRINT "S="; INP(&HF6) AND 4\n'
            '40 KEYBEEP : PRINT "T1="; INP(&HF6) AND 4\n'
            '50 KEYBEEP : PRINT "T2="; INP(&HF6) AND 4\n'
            '60 KEYBEEP ON : PRINT "N="; INP(&HF6) AND 4\n'
            '70 F%=0 : KEYBEEP F% : PRINT "E0="; INP(&HF6) AND 4\n'
            '80 F%=-1 : KEYBEEP F% : PRINT "E1="; INP(&HF6) AND 4\n'
            '90 PRINT "R="; INP(&HF6) AND 16\n'
            '100 END\n'
        )
        comp_out, sim, _ = compile_and_run(src)
        out = sim.get_stdout()
        self.assertIn("Compiled", comp_out)
        self.assertNotIn("?RT Error", out)
        for exp in ["I= 0", "O= 4", "S= 4", "T1= 0", "T2= 4", "N= 0", "E0= 4", "E1= 0", "R= 16"]:
            self.assertIn(exp, out)

    def test_gbasc_256k_expanded_tables(self):
        # 304-line, 150-variable program exceeds 64 kB GBASC limits (128 syms / 256 lines)
        # but compiles cleanly in 256 kB mode (PG04 tables) and runs on stock 64 kB!
        lines = ["10 DEFINT A-Z"]
        ln = 20
        for i in range(150):
            lines.append(f"{ln} V{i} = {i}")
            ln += 10
        lines.append(f"{ln} GOTO {ln + 1500}")
        ln += 10
        for i in range(150):
            lines.append(f"{ln} S = S + V{i}")
            ln += 10
        lines.append(f'{ln} READ A, B : PRINT "SUM="; V149; "D="; A+B : END')
        ln += 10
        lines.append(f"{ln} DATA 100, 234")
        src = "\n".join(lines) + "\n"

        with tempfile.TemporaryDirectory() as td:
            with open(GRT_BIN, "rb") as sf, open(os.path.join(td, "GRT.BIN"), "wb") as df:
                df.write(sf.read())
            with open(os.path.join(td, "BIG.BAS"), "w", encoding="ascii") as f:
                f.write(src)
            with open(GBASC_COM, "rb") as f:
                gbasc_bytes = f.read()

            # 64 kB GBASC hits symbol table limit cleanly
            sim64 = PMD85Simulator(disk_dir=td, rom_enabled_on_boot=True, ram256=False)
            sim64.load_com(gbasc_bytes, args="BIG.BAS")
            sim64.run(max_steps=15_000_000)
            self.assertIn("Out of compiler memory", sim64.get_stdout())

            # 256 kB GBASC moves tables to PG04 and compiles cleanly!
            sim256 = PMD85Simulator(disk_dir=td, rom_enabled_on_boot=True, ram256=True)
            sim256.load_com(gbasc_bytes, args="BIG.BAS")
            sim256.run(max_steps=25_000_000)
            out256 = sim256.get_stdout()
            self.assertIn("[256kB]", out256)
            self.assertIn("Compiled 304 lines", out256)

            # Produced BIG.COM runs on stock 64 kB PMD 85-3!
            with open(os.path.join(td, "BIG.COM"), "rb") as f:
                big_bytes = f.read()
            sim_run = PMD85Simulator(disk_dir=td, rom_enabled_on_boot=True, ram256=False)
            sim_run.load_com(big_bytes)
            sim_run.run(max_steps=5_000_000)
            self.assertIn("SUM= 149 D= 334", sim_run.get_stdout())

    def test_compiled_com_256k_self_relocator_and_backwards_compat(self):
        # Single compiled .COM must work identically on BOTH 64 kB and 256 kB,
        # exercising float32, math32, PRINT USING, file I/O, ON ERROR, string GC,
        # and reclaiming ~8.5 kB into RT_LO_HEAP on 256 kB!
        src = (
            '10 PRINT "F0="; FRE(0)\n'
            '20 DIM A%(1000), B%(10), S$(20)\n'
            '30 A%(0)=11 : A%(1000)=99 : B%(0)=777\n'
            '40 FOR I%=1 TO 20 : S$(I%) = "ITEM" + STR$(I%) : NEXT I%\n'
            '50 PRINT "ARR="; A%(0); A%(1000); B%(0); VARPTR(A%(1))-VARPTR(A%(0)); S$(20)\n'
            '60 PRINT USING "U=##.###"; SIN(1!) + SQR(4!)\n'
            '70 OPEN "O", #1, "C256.DAT"\n'
            '80 PRINT #1, "FILEOK"\n'
            '90 CLOSE #1\n'
            '100 OPEN "I", #1, "C256.DAT"\n'
            '110 INPUT #1, R$ : CLOSE #1\n'
            '120 PRINT "IO="; R$\n'
            '130 ON ERROR GOTO 160\n'
            '140 OPEN "I", #1, "NOFILE.XYZ"\n'
            '150 GOTO 170\n'
            '160 PRINT "E="; ERR : RESUME NEXT\n'
            '170 PRINT "GC="; FRE("") > 0\n'
            '180 END\n'
        )
        with tempfile.TemporaryDirectory() as td:
            with open(GRT_BIN, "rb") as sf, open(os.path.join(td, "GRT.BIN"), "wb") as df:
                df.write(sf.read())
            with open(os.path.join(td, "TEST.BAS"), "w", encoding="ascii") as f:
                f.write(src)
            with open(GBASC_COM, "rb") as f:
                gbasc_bytes = f.read()
            sim_c = PMD85Simulator(disk_dir=td, rom_enabled_on_boot=True, ram256=False)
            sim_c.load_com(gbasc_bytes, args="TEST.BAS")
            sim_c.run(max_steps=15_000_000)
            self.assertIn("Compiled", sim_c.get_stdout())
            with open(os.path.join(td, "TEST.COM"), "rb") as f:
                com_bytes = f.read()

            # Run exact same .COM on 64 kB and 256 kB!
            f0s = {}
            for ram256 in (False, True):
                sim = PMD85Simulator(disk_dir=td, rom_enabled_on_boot=True, ram256=ram256)
                sim.load_com(com_bytes)
                sim.run(max_steps=15_000_000)
                out = sim.get_stdout()
                self.assertNotIn("?RT Error", out)
                self.assertIn("ARR= 11  99  777  2 ITEM 20", out)
                self.assertIn("U= 2.841", out)
                self.assertIn("IO=FILEOK", out)
                self.assertIn("E= 53", out)
                self.assertIn("GC=-1", out)
                for line in out.splitlines():
                    if line.startswith("F0="):
                        f0s[ram256] = int(line.split("=")[1].strip())
            # 256 kB mode must reclaim > 8,000 bytes into RT_LO_HEAP!
            self.assertGreater(f0s[True] - f0s[False], 8000)


if __name__ == "__main__":
    unittest.main()
