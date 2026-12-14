#!/usr/bin/env python3
"""
End-to-end tests for GBASIC.COM interactive interpreter running inside the
PMD-85-3 / MIKROS 2.2 (CP/M 2.2) simulator.
"""

import os
import shutil
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GBASIC_COM = os.path.join(ROOT, "build", "GBASIC.COM")
GBASIC_OVL = os.path.join(ROOT, "build", "GBASIC.OVL")
sys.path.insert(0, os.path.join(ROOT, "tools"))
from pmd_sim import PMD85Simulator


def run_gbasic(stdin_text: str, args: str = "", disk_dir=None, max_steps=15_000_000, ram256: bool = False) -> PMD85Simulator:
    with open(GBASIC_COM, "rb") as f:
        com = f.read()
    sim = PMD85Simulator(
        disk_dir=disk_dir or (os.path.join(ROOT, "build") if ram256 else "."),
        stdin_text=stdin_text,
        rom_enabled_on_boot=True,
        ram256=ram256,
    )
    sim.load_com(com, args=args)
    sim.run(max_steps=max_steps)
    return sim


class TestGBasicInterpreter(unittest.TestCase):
    def test_repl_immediate_and_expressions(self):
        sim = run_gbasic(
            'PRINT 2+3*4\n'
            'PRINT 10/4; 10\\4; 10 MOD 4\n'
            'PRINT &H10 + 5\n'
            'PRINT "PMD" + "-" + "85-3"\n'
            'PRINT LEFT$("GRAFBAS",4); "-"; RIGHT$("GRAFBAS",3); "-"; MID$("GRAFBAS",3,2)\n'
            'PRINT HEX$(255); " "; INSTR("HELLO PMD","PMD")\n'
            'SYSTEM\n'
        )
        out = sim.get_stdout()
        self.assertIn("GRAFBAS 1.1 (PMD 85-3 / MIKROS 2.2)", out)
        self.assertIn("14", out)
        self.assertIn("2.5", out)
        self.assertIn("21", out)
        self.assertIn("PMD-85-3", out)
        self.assertIn("GRAF-BAS-AF", out)
        self.assertIn("00FF  7", out)

    def test_program_flow_arrays_data_deffn(self):
        prog = """
10 DEFINT I-N
20 S% = 0
30 FOR I = 1 TO 10
40   S% = S% + I
50 NEXT I
60 PRINT "SUM="; S%
70 DIM A%(2, 2)
80 FOR I = 0 TO 2: FOR J = 0 TO 2: A%(I, J) = I * 10 + J: NEXT J, I
90 PRINT "ARR="; A%(2, 1)
100 X = 5: Y = 0
110 WHILE X > 0
120   Y = Y + X
130   X = X - 1
140 WEND
150 PRINT "WH="; Y
160 DEF FNS(Z) = Z * Z + 1
170 PRINT "FN="; FNS(4)
180 READ A$, N%
190 PRINT A$; ":"; N%
200 IF N% = 42 THEN PRINT "YES" ELSE PRINT "NO"
210 ON 2 GOSUB 300, 310
220 END
300 PRINT "G1": RETURN
310 PRINT "G2": RETURN
400 DATA "ANS", 42
RUN
SYSTEM
"""
        sim = run_gbasic(prog.lstrip())
        out = sim.get_stdout()
        run_out = out.split("RUN", 1)[1]
        self.assertIn("SUM= 55", run_out)
        self.assertIn("ARR= 21", run_out)
        self.assertIn("WH= 15", run_out)
        self.assertIn("FN= 17", run_out)
        self.assertIn("ANS: 42", run_out)
        self.assertIn("YES", run_out)
        self.assertIn("G2", run_out)
        self.assertNotIn("G1", run_out)
        self.assertNotIn("Error", out)

    def test_cpm_save_load_files_kill_and_autoload(self):
        with tempfile.TemporaryDirectory() as tmpd:
            # 1. Enter program, SAVE, NEW, FILES, LOAD, LIST, RUN
            sim = run_gbasic(
                '10 PRINT "FROM DISK"\n'
                '20 PRINT 6*7\n'
                'SAVE "HELLO"\n'
                'NEW\n'
                'FILES\n'
                'LOAD "HELLO"\n'
                'LIST\n'
                'RUN\n'
                'SYSTEM\n',
                disk_dir=tmpd,
            )
            out = sim.get_stdout()
            self.assertIn("HELLO   .BAS", out)
            self.assertIn("FROM DISK", out)
            self.assertIn("42", out)
            self.assertNotIn("Error", out)

            # 2. Verify saved file is readable plain ASCII .BAS on CP/M disk!
            saved_path = os.path.join(tmpd, "HELLO.BAS")
            self.assertTrue(os.path.isfile(saved_path))
            with open(saved_path, "rb") as f:
                raw = f.read().split(b"\x1a")[0].decode("latin1")
            self.assertIn('10 PRINT "FROM DISK"', raw)

            # 3. Command-line autoload: GBASIC HELLO.BAS
            sim2 = run_gbasic("SYSTEM\n", args="HELLO.BAS", disk_dir=tmpd)
            out2 = sim2.get_stdout()
            self.assertIn("FROM DISK", out2)
            self.assertIn("42", out2)

            # 4. KILL "HELLO"
            sim3 = run_gbasic('KILL "HELLO"\nSYSTEM\n', disk_dir=tmpd)
            self.assertFalse(os.path.exists(saved_path))

    def test_graphics_from_basic_and_window(self):
        prog = """
10 CLS
20 COLOR 1, 0
30 LINE (10, 10)-(60, 40), 1, BF
40 COLOR 2
50 CIRCLE (144, 160), 30
60 PAINT (144, 160), 2
70 PRINT "PT="; POINT(144, 160); POINT(5, 5)
80 WINDOW (-1, -1)-(1, 1)
90 PSET (0, 0), 3
100 WINDOW
110 PRINT "WINPT="; POINT(144, 127)
120 GPRINT 2, 2, "BASIC GFX OK"
130 END
RUN
SYSTEM
"""
        sim = run_gbasic(prog.lstrip())
        out = sim.get_stdout()
        self.assertNotIn("Error", out)
        self.assertIn("PT= 1  0", out)
        self.assertIn("WINPT= 1", out)
        # Verify VRAM pixels directly
        self.assertTrue(sim.get_pixel(30, 25)[0])
        self.assertEqual(sim.get_pixel(30, 25)[1], 1)
        self.assertTrue(sim.get_pixel(144, 160)[0])
        self.assertEqual(sim.get_pixel(144, 160)[1], 2)
        self.assertTrue(sim.get_pixel(144, 127)[0])

    def test_gprint_and_bplot_offscreen_clipping(self):
        prog = """
10 CLS
20 GPRINT 0, 250, "CLIPPED"
30 GPRINT 0, 255, "EDGE"
40 GPRINT 0, 256, "OFFSCREEN"
50 GPRINT 0, 300, "WAYOFF"
60 GPRINT 0, -5, "NEGY"
70 GPRINT -2, 10, "NEGX"
80 GPRINT 48, 10, "RIGHTX"
90 BPLOT 0, 254, CHR$(63)+CHR$(63)+CHR$(63)+CHR$(63), 1
100 BPLOT 0, 260, CHR$(63), 1
110 BPLOT -1, 10, CHR$(63), 1
120 PRINT "GPRINT CLIP OK"
130 END
RUN
SYSTEM
"""
        sim = run_gbasic(prog.lstrip())
        out = sim.get_stdout()
        self.assertIn("GPRINT CLIP OK", out)
        self.assertNotIn("Error", out)
        # Verify CP/M page zero vectors were NOT overwritten by y>255 wraparound!
        self.assertEqual(sim.ram[0x0000], 0xC3)
        self.assertEqual(sim.ram[0x0005], 0xC3)
        # Verify y=256 / y=260 did NOT wrap to y=0 / y=4!
        self.assertFalse(sim.get_pixel(2, 0)[0])
        self.assertFalse(sim.get_pixel(2, 4)[0])
        # Verify visible rows of y=254 BPLOT did draw at y=254 and y=255
        self.assertTrue(sim.get_pixel(0, 254)[0])
        self.assertTrue(sim.get_pixel(0, 255)[0])

    def test_mixed_int_float_ops_while_goto_and_relative_line(self):
        prog = """
10 PRINT "A="; 10 + 2.5; 2.5 + 10
20 PRINT "S="; 10 - 2.5; 2.5 - 10
30 PRINT "M="; 36 * 0.5; 0.5 * 36; CINT(36 * COS(0.5))
40 PRINT "D="; 5 / 2.5; 2.5 / 5
50 PRINT "R="; (3 < 3.5); (3.5 > 3); (4 = 4.0)
60 C% = 0
70 FOR K% = 1 TO 20
80   J% = 0
90   WHILE J% < 5
100    IF J% = 2 THEN GOTO 130
110    J% = J% + 1
120  WEND
130  C% = C% + J%
140 NEXT K%
150 PRINT "WEXIT="; C%
160 CLS
170 PSET (20, 20), 1
180 LINE -(60, 20), 1
190 LINE -(60, 50), 2
200 PRINT "RL="; POINT(40, 20); POINT(60, 35)
210 END
RUN
SYSTEM
"""
        sim = run_gbasic(prog.lstrip())
        out = sim.get_stdout()
        run_out = out.split("RUN", 1)[1]
        self.assertNotIn("Error", out)
        self.assertIn("A= 12.5  12.5", run_out)
        self.assertIn("S= 7.5 -7.5", run_out)
        self.assertIn("M= 18  18  31", run_out)
        self.assertIn("D= 2  0.5", run_out)
        self.assertIn("R=-1 -1 -1", run_out)
        self.assertIn("WEXIT= 40", run_out)
        self.assertIn("RL= 1  1", run_out)
        self.assertEqual(sim.get_pixel(40, 20), (True, 1))
        self.assertEqual(sim.get_pixel(60, 35), (True, 2))

    def test_example_demos_in_interpreter(self):
        ex_dir = os.path.join(ROOT, "examples")
        # 1. DEMOGFX.BAS (exercises mixed int*float COS/SIN star, circles, PAINT, BPLOT)
        sim_gfx = run_gbasic("\x1a", args="DEMOGFX.BAS", disk_dir=ex_dir, max_steps=15_000_000)
        out_gfx = sim_gfx.get_stdout()
        self.assertIn("DEMOGFX DONE", out_gfx)
        self.assertNotIn("Error", out_gfx)
        # Verify star ray endpoint at I=0 (215+36=251, y=205) and filled circle (185, 130)
        self.assertEqual(sim_gfx.get_pixel(251, 205), (True, 3))
        self.assertEqual(sim_gfx.get_pixel(185, 130), (True, 1))

        # 2. SINE.BAS (exercises WINDOW + relative LINE -(X, SIN(X)))
        sim_sin = run_gbasic("\x1a", args="SINE.BAS", disk_dir=ex_dir, max_steps=15_000_000)
        out_sin = sim_sin.get_stdout()
        self.assertIn("SINE PLOT DONE", out_sin)
        self.assertNotIn("Error", out_sin)

        # 3. BENCH.BAS
        sim_ben = run_gbasic("\x1a", args="BENCH.BAS", disk_dir=ex_dir, max_steps=15_000_000)
        out_ben = sim_ben.get_stdout()
        self.assertIn("BENCHMARK SUM= 5050", out_ben)
        self.assertNotIn("Error", out_ben)

    def test_mbasic80_print_using_width_lprint_write(self):
        prog = (
            '10 PRINT USING "##.##"; .78\n'
            '20 PRINT USING "###.##"; 987.654\n'
            '30 PRINT USING "+##.##  "; -68.95, 2.4, 55.6, -.9\n'
            '40 PRINT USING "##.##-  "; -68.95, 22.449, -7.01\n'
            '50 PRINT USING "**#.#  "; 12.39, -0.9, 765.1\n'
            '60 PRINT USING "$$###.##"; 456.78\n'
            '70 PRINT USING "**$##.##"; 2.34\n'
            '80 PRINT USING "####,.##"; 1234.5\n'
            '90 PRINT USING "####.##,"; 1234.5\n'
            '100 PRINT USING "##.##^^^^"; 234.56\n'
            '110 PRINT USING ".####^^^^-"; 888888\n'
            '120 PRINT USING "+.##^^^^"; 123\n'
            '130 PRINT USING "_!##.##_!"; 12.34\n'
            '140 PRINT USING "##.##"; 111.22\n'
            '150 PRINT USING ".##"; .999\n'
            '160 A$="LOOK": B$="OUT"\n'
            '170 PRINT USING "!"; A$; B$\n'
            '180 PRINT USING "\\   \\"; A$; B$; "!!"\n'
            '190 PRINT USING "&"; B$\n'
            '200 WIDTH 18\n'
            '210 PRINT "ABCDEFGHIJKLMNOPQRSTUVWXYZ"\n'
            '220 WIDTH 48\n'
            '230 WRITE 80, 90, "THAT\'S ALL"\n'
            '240 WIDTH LPRINT 20\n'
            '250 LPRINT "LPT:"; 42;\n'
            '260 PRINT "LPOS="; LPOS(0)\n'
            '270 LPRINT\n'
            '280 LPRINT USING "$$###.##"; 12.5\n'
            '285 LPRINT "12345678901234567890ABCD"\n'
            '288 WIDTH LPRINT 132\n'
            '290 END\n'
            'RUN\n'
            'LLIST 10-20\n'
            'SYSTEM\n'
        )
        sim = run_gbasic(prog, max_steps=20_000_000)
        out = sim.get_stdout()
        lpt = sim.get_lpt()
        self.assertNotIn("Error", out)
        self.assertIn("\r\n 0.78\r\n", out)
        self.assertIn("\r\n987.65\r\n", out)
        self.assertIn("-68.95   +2.40  +55.60   -0.90", out)
        self.assertIn("68.95-  22.45    7.01-", out)
        self.assertIn("*12.4  *-0.9  765.1", out)
        self.assertIn(" $456.78", out)
        self.assertIn("***$2.34", out)
        self.assertIn("1,234.50", out)
        self.assertIn("1234.50,", out)
        self.assertIn(" 2.35E+02", out)
        self.assertIn(".8889E+06 ", out)
        self.assertIn("+.12E+03", out)
        self.assertIn("!12.34!", out)
        self.assertIn("%111.22", out)
        self.assertIn("%1.00", out)
        self.assertIn("\r\nLO\r\n", out)
        self.assertIn("LOOK OUT  !!", out)
        self.assertIn("ABCDEFGHIJKLMNOPQR\r\nSTUVWXYZ", out)
        self.assertIn('80,90,"THAT\'S ALL"', out)
        self.assertIn("LPOS= 8", out)
        self.assertIn("LPT: 42 ", lpt)
        self.assertIn("  $12.50", lpt)
        self.assertIn("12345678901234567890\r\nABCD", lpt)
        self.assertIn('10 PRINT USING "##.##"; .78', lpt)

    def test_mbasic80_extended_statements_and_functions(self):
        prog = (
            '10 PRINT "OCT="; OCT$(24); " O="; &O347; &1234\n'
            '20 PRINT "OP="; (0 IMP 0); (1 IMP 0); (5 EQV 5); (5 EQV 6)\n'
            '30 S$="KANSAS CITY, MO": MID$(S$, 14)="KS": PRINT S$\n'
            '40 F$=SPACE$(8): RSET F$="HI": PRINT "["; F$; "]"\n'
            '50 LSET F$="HI": PRINT "["; F$; "]"\n'
            '60 PRINT "CV="; CVI(MKI$(-1234)); CVS(MKS$(3.25))\n'
            '70 OPTION BASE 1: DIM A%(4): A%(1)=11: A%(4)=44: PRINT "OB="; A%(1); A%(4)\n'
            '80 ERASE A%: DIM A%(2): A%(2)=77: PRINT "ER="; A%(2)\n'
            '90 ON ERROR GOTO 200\n'
            '100 ERROR 210\n'
            '110 PRINT "AFTER_RN"\n'
            '120 X% = 1 \\ 0\n'
            '130 PRINT "DONE_ERR"\n'
            '140 TRON\n'
            '150 Z% = 5\n'
            '160 TROFF\n'
            '170 POKE &H7000, &H34: POKE &H7001, &HC9\n'
            '180 DEF USR0 = &H7000: P% = &H7000: V% = 100\n'
            '190 CALL P%(V%): PRINT "U="; USR0(41); "C="; V%; "VP="; PEEK(VARPTR(V%))\n'
            '195 K$ = INPUT$(3): PRINT "IN="; K$\n'
            '198 END\n'
            '200 PRINT "T="; ERR; ERL\n'
            '210 IF ERR = 210 THEN RESUME NEXT\n'
            '220 RESUME 130\n'
            'RUN\n'
            'XYZ'
            'SYSTEM\n'
        )
        sim = run_gbasic(prog, max_steps=20_000_000)
        out = sim.get_stdout()
        run_out = out.split("RUN", 1)[1]
        self.assertNotIn("Error", out)
        self.assertIn("OCT=30 O= 231  668", run_out)
        self.assertIn("OP=-1 -2 -1 -4", run_out)
        self.assertIn("KANSAS CITY, KS", run_out)
        self.assertIn("[      HI]", run_out)
        self.assertIn("[HI      ]", run_out)
        self.assertIn("CV=-1234  3.25", run_out)
        self.assertIn("OB= 11  44", run_out)
        self.assertIn("ER= 77", run_out)
        self.assertIn("T= 210  100", run_out)
        self.assertIn("AFTER_RN", run_out)
        self.assertIn("T= 11  120", run_out)
        self.assertIn("DONE_ERR", run_out)
        self.assertIn("[150][160]", run_out)
        self.assertIn("U= 42 C= 101 VP= 101", run_out)
        self.assertIn("IN=XYZ", run_out)

    def test_mbasic80_renum_auto_merge_name_reset_null_and_opts(self):
        with tempfile.TemporaryDirectory() as tmpd:
            # 1. AUTO (with overwrite '*' kept on CR, remembered inc, Ctrl-C exit) + MERGE + SAVE ,A + LOAD ,R + NAME + RESET
            sim = run_gbasic(
                '10 PRINT "KEEP10"\n'
                'AUTO 10,20\n'
                '\r'                       # Empty CR on '*' keeps line 10!
                'PRINT "AUTO30"\r'         # Line 30
                'PRINT "AUTO50"\r'         # Line 50
                '\x03'                     # Ctrl-C exits AUTO cleanly
                'SAVE "PART1",A\n'
                'NEW\n'
                '20 PRINT "PART2"\n'
                'MERGE "PART1"\n'
                'LIST\n'
                'RUN\n'
                'NAME "PART1.BAS" AS "RENAMED.BAS"\n'
                'RESET\n'
                'LOAD "RENAMED",R\n'
                'SYSTEM\n',
                disk_dir=tmpd,
                max_steps=20_000_000,
            )
            out = sim.get_stdout()
            self.assertNotIn("Error", out)
            self.assertIn("10*", out)
            self.assertIn("KEEP10", out)
            self.assertIn("PART2", out)
            self.assertIn("AUTO30", out)
            self.assertIn("AUTO50", out)
            self.assertFalse(os.path.exists(os.path.join(tmpd, "PART1.BAS")))
            self.assertTrue(os.path.isfile(os.path.join(tmpd, "RENAMED.BAS")))
            # Verify LOAD "RENAMED",R actually ran PART1 (KEEP10 + AUTO30 + AUTO50 without PART2)
            tail = out.split('LOAD "RENAMED",R', 1)[1]
            self.assertIn("KEEP10", tail)
            self.assertIn("AUTO50", tail)
            self.assertNotIn("PART2", tail)

            # 2. RENUM (full + partial + ON..GOTO + THEN/ELSE + undefined line warning + order check)
            sim2 = run_gbasic(
                '5 PRINT "START": GOTO 15\n'
                '15 ON 2 GOTO 25, 35\n'
                '25 PRINT "TWENTY5": END\n'
                '35 IF 1 = 1 THEN 45 ELSE 25\n'
                '45 GOSUB 55: PRINT "DONE": END\n'
                '55 PRINT "SUB": RETURN\n'
                'RENUM 100,15,50\n'
                'LIST\n'
                'RUN\n'
                '600 GOTO 999\n'
                'RENUM\n'
                'SYSTEM\n',
                disk_dir=tmpd,
                max_steps=20_000_000,
            )
            out2 = sim2.get_stdout()
            self.assertNotIn("Error", out2)
            # Line 5 stays 5, line 15->100, 25->150, 35->200, 45->250, 55->300
            self.assertIn("5 PRINT \"START\": GOTO 100", out2)
            self.assertIn("100 ON 2 GOTO 150, 200", out2)
            self.assertIn("200 IF 1 = 1 THEN 250 ELSE 150", out2)
            self.assertIn("250 GOSUB 300: PRINT \"DONE\": END", out2)
            self.assertIn("SUB\r\nDONE", out2)
            # Undefined line warning for GOTO 999 during second RENUM
            self.assertIn("Undefined line 999 in 600", out2)

            # 3. DELETE -40, current-line '.', NULL n
            sim3 = run_gbasic(
                '10 PRINT 1\n'
                '20 PRINT 2\n'
                '40 PRINT 4\n'
                '50 PRINT 5\n'
                'DELETE -40\n'
                'LIST\n'
                'NULL 2\n'
                'PRINT "N"\n'
                'NULL 0\n'
                'SYSTEM\n',
                disk_dir=tmpd,
                max_steps=15_000_000,
            )
            out3 = sim3.get_stdout()
            list_part = out3.split("LIST", 1)[1].split("NULL 2", 1)[0]
            self.assertNotIn("10 PRINT 1", list_part)
            self.assertNotIn("40 PRINT 4", list_part)
            self.assertIn("50 PRINT 5", list_part)
            self.assertIn("N\r\n\x00\x00", out3)

    def test_mbasic80_edit_line_editor(self):
        # Test EDIT <line> and EDIT . with Space, BS, I, X, D, H, S, K, C, L, A, E, Q, CR
        prog = (
            '10 PRINT "HELLO WORLD"\n'
            '20 PRINT "ORIG"\n'
            '30 PRINT "HACKME"\n'
            # 1) EDIT 10: Search 'W', Change 5 chars "WORLD"->"PMD85", Extend with ':PRINT "X"' + CR
            'EDIT 10\n'
            'SW5CPMD85X:PRINT "X"\r'
            # 2) EDIT .: 6D (delete), A (abort/restore), Q (quit without saving) -> keeps line 10!
            'EDIT .\n'
            '6DAQ'
            # 3) EDIT 20: Search 'O', Kill up to '"', Insert "NEW" + ESC, List ('L'), End quiet ('E')
            'EDIT 20\n'
            'SOK"INEW\x1bLE'
            # 4) EDIT 30: Space 6, BS 1, Space 1, Hack to end + '"OK"' + CR
            'EDIT 30\n'
            '6 \x08 H"OK"\r'
            'LIST\n'
            'RUN\n'
            'SYSTEM\n'
        )
        sim = run_gbasic(prog, max_steps=15_000_000)
        out = sim.get_stdout()
        self.assertNotIn("Error", out)
        list_part = out.split("LIST", 1)[1]
        self.assertIn('10 PRINT "HELLO PMD85":PRINT "X"', list_part)
        self.assertIn('20 PRINT "NEW"', list_part)
        self.assertIn('30 PRINT "OK"', list_part)
        run_part = out.split("RUN", 1)[1]
        self.assertIn("HELLO PMD85", run_part)
        self.assertIn("NEW", run_part)
        self.assertIn("OK", run_part)

    def test_mbasic80_disk_file_io_seq_random_and_errors(self):
        with tempfile.TemporaryDirectory() as tmpd:
            # 1. Sequential OPEN "O"/"I", PRINT#, PRINT# USING, WRITE#, INPUT#, LINE INPUT#,
            #    INPUT$(n,#f), EOF, LOC, LOF, multi-sector (>128 bytes)
            prog_seq = (
                '10 OPEN "O", #1, "SEQ.DAT"\n'
                '20 PRINT #1, "HEADER LINE"\n'
                '30 PRINT #1, USING "VAL=###.##"; 12.5\n'
                '40 WRITE #1, 42, "HELLO, WORLD", 3.5\n'
                '50 FOR I = 1 TO 10: PRINT #1, "ROW"; I; "ABCDEFGHIJ": NEXT I\n'
                '60 CLOSE #1\n'
                '70 OPEN "I", 1, "SEQ.DAT"\n'
                '80 PRINT "LOF="; LOF(1)\n'
                '90 LINE INPUT #1, H$\n'
                '100 LINE INPUT #1, U$\n'
                '110 DIM A%(2)\n'
                '120 INPUT #1, A%(1), S$, X\n'
                '130 PRINT "H="; H$; "|U="; U$\n'
                '140 PRINT "IN="; A%(1); "|"; S$; "|"; X\n'
                '150 C = 0\n'
                '160 WHILE NOT EOF(1)\n'
                '170   LINE INPUT #1, L$\n'
                '180   C = C + 1\n'
                '190 WEND\n'
                '200 PRINT "ROWS="; C; "LOC="; LOC(1); "EOF="; EOF(1)\n'
                '210 CLOSE\n'
                '220 OPEN "I", #2, "SEQ.DAT"\n'
                '230 B$ = INPUT$(6, #2)\n'
                '240 PRINT "RAW="; B$\n'
                '250 CLOSE #2\n'
                '260 END\n'
                'RUN\n'
                'SYSTEM\n'
            )
            sim1 = run_gbasic(prog_seq, disk_dir=tmpd, max_steps=20_000_000)
            out1 = sim1.get_stdout()
            self.assertNotIn("Error", out1)
            self.assertIn("LOF= 2", out1)
            self.assertIn("H=HEADER LINE|U=VAL= 12.50", out1)
            self.assertIn("IN= 42 |HELLO, WORLD| 3.5", out1)
            self.assertIn("ROWS= 10 LOC= 2 EOF=-1", out1)
            self.assertIn("RAW=HEADER", out1)

            # 2. Random Access: OPEN "R", FIELD, LSET/RSET, MKI$/MKS$, PUT/GET, CVI/CVS, LOC/LOF
            prog_ran = (
                '10 OPEN "R", #1, "DB.DAT", 32\n'
                '20 FIELD #1, 10 AS N$, 2 AS K$, 4 AS V$\n'
                '30 LSET N$ = "ALICE": LSET K$ = MKI$(101): LSET V$ = MKS$(98.5)\n'
                '40 PUT #1, 3\n'
                '50 RSET N$ = "BOB": LSET K$ = MKI$(202): LSET V$ = MKS$(72.25)\n'
                '60 PUT #1, 1\n'
                '70 LSET N$ = "CAROL": LSET K$ = MKI$(303): LSET V$ = MKS$(55.0)\n'
                '80 PUT #1\n'
                '90 PRINT "WLOF="; LOF(1); "WLOC="; LOC(1)\n'
                '100 CLOSE #1\n'
                '110 OPEN "R", #2, "DB.DAT", 32\n'
                '120 FIELD #2, 10 AS N$, 2 AS K$, 4 AS V$\n'
                '130 GET #2, 3: PRINT "R3=["; N$; "]"; CVI(K$); CVS(V$)\n'
                '140 GET #2, 1: PRINT "R1=["; N$; "]"; CVI(K$); CVS(V$)\n'
                '150 GET #2: PRINT "R2=["; N$; "]"; CVI(K$); CVS(V$); "LOC="; LOC(2)\n'
                '160 GET #2, 5: PRINT "R5="; CVI(K$)\n'
                '170 CLOSE #2\n'
                '180 END\n'
                'RUN\n'
                'SYSTEM\n'
            )
            sim2 = run_gbasic(prog_ran, disk_dir=tmpd, max_steps=20_000_000)
            out2 = sim2.get_stdout()
            self.assertNotIn("Error", out2)
            self.assertIn("WLOF= 3 WLOC= 2", out2)
            self.assertIn("R3=[ALICE     ] 101  98.5", out2)
            self.assertIn("R1=[       BOB] 202  72.25", out2)
            self.assertIn("R2=[CAROL     ] 303  55 LOC= 2", out2)
            self.assertIn("R5= 0", out2)

            # 3. File Error Trapping (ON ERROR GOTO / ERR / RESUME NEXT)
            prog_err = (
                '10 ON ERROR GOTO 500\n'
                '20 OPEN "I", #1, "NOFILE.TXT"\n'
                '30 OPEN "R", #1, "DB.DAT", 16\n'
                '40 OPEN "R", #1, "DB.DAT", 16\n'
                '50 FIELD #1, 20 AS X$\n'
                '60 PRINT #1, "BAD MODE"\n'
                '70 GET #1, 0\n'
                '80 CLOSE #9\n'
                '90 CLOSE #1\n'
                '100 PRINT "ERRS="; E$\n'
                '110 END\n'
                '500 E$ = E$ + STR$(ERR)\n'
                '510 RESUME NEXT\n'
                'RUN\n'
                'SYSTEM\n'
            )
            sim3 = run_gbasic(prog_err, disk_dir=tmpd, max_steps=15_000_000)
            out3 = sim3.get_stdout()
            self.assertNotIn("Error", out3)
            # 53=FN, 55=AO, 50=FO, 54=FM, 63=BR, 52=BN
            self.assertIn("ERRS= 53 55 50 54 63 52", out3)

    def test_string_garbage_collection_stress(self):
        # Churn ~16 KB of temporary strings inside ~8.5 KB free RAM!
        # Without GC this fails with ?OS Error around iteration ~150.
        # Verifies auto-GC, FRE(""), live scalars, string arrays, substring slices, and FIELD safety.
        with tempfile.TemporaryDirectory() as tmpd:
            prog = (
                '10 OPEN "R", #1, "GC.DAT", 16\n'
                '20 FIELD #1, 8 AS FLD$\n'
                '30 LSET FLD$ = "SAFEFLD"\n'
                '40 DIM A$(2)\n'
                '50 KEEP$ = "TESLA-PMD85-3"\n'
                '60 SL$ = MID$(KEEP$, 7, 5)\n'
                '70 A$(1) = "HELLO-" + "WORLD"\n'
                '80 F0 = FRE("")\n'
                '90 FOR I = 1 TO 320\n'
                '100   T$ = STRING$(48, 88) + STR$(I)\n'
                '110 NEXT I\n'
                '120 F1 = FRE("")\n'
                '130 PRINT "K="; KEEP$; "|SL="; SL$; "|A="; A$(1)\n'
                '135 PRINT "F=["; FLD$; "]|LAST="; RIGHT$(T$, 4); "|RECL="; (F0 - F1 < 300)\n'
                '140 CLOSE #1\n'
                '150 END\n'
                'RUN\n'
                'SYSTEM\n'
            )
            sim = run_gbasic(prog, disk_dir=tmpd, max_steps=30_000_000)
            out = sim.get_stdout()
            self.assertNotIn("Error", out)
            self.assertIn("K=TESLA-PMD85-3|SL=PMD85|A=HELLO-WORLD", out)
            self.assertIn("F=[SAFEFLD ]|LAST= 320|RECL=-1", out)

    def test_gwbasic_graphics_get_put_blitter(self):
        # Test aligned color-preserving GET/PUT, unaligned bit-shifted GET/PUT,
        # all 5 ops (XOR default draw+erase, PSET, PRESET, AND, OR), AllRAM y>=128,
        # bare & indexed arrays, and edge clipping safety.
        prog = (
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
            'RUN\n'
            'SYSTEM\n'
        )
        sim = run_gbasic(prog, max_steps=15_000_000)
        out = sim.get_stdout()
        self.assertNotIn("Error", out)
        # XOR drew (P1=1) then erased cleanly (P2=0); PRESET inverted solid->0; AND solid&solid=1; OR 0|solid=1
        self.assertIn("XOR= 1  0 PRE= 0 AND= 1 OR= 1", out)
        # Aligned PSET into lower VRAM (y=140, AllRAM!) preserved BOTH colors 1 & 2!
        self.assertEqual(sim.get_pixel(62, 142), (True, 1))
        self.assertEqual(sim.get_pixel(68, 142), (True, 2))
        # Unaligned GET (x=2..11, width=10) -> PUT at x=23..32, y=180..183 (AllRAM!)
        self.assertEqual(sim.get_pixel(22, 180)[0], False)
        self.assertEqual(sim.get_pixel(23, 180)[0], True)
        self.assertEqual(sim.get_pixel(32, 183)[0], True)
        self.assertEqual(sim.get_pixel(33, 180)[0], False)
        # Edge-clipped PUT at (284, 253) drew visible pixels without crashing
        self.assertEqual(sim.get_pixel(287, 255)[0], True)

    def test_keybeep_toggle_and_sound_preserve(self):
        prog = (
            '10 PRINT "I="; INP(&HF6) AND 4\n'
            '20 KEYBEEP OFF : PRINT "O="; INP(&HF6) AND 4\n'
            '30 SOUND 880, 2 : PRINT "S="; INP(&HF6) AND 4\n'
            '40 KEYBEEP : PRINT "T1="; INP(&HF6) AND 4\n'
            '50 KEYBEEP : PRINT "T2="; INP(&HF6) AND 4\n'
            '60 KEYBEEP ON : PRINT "N="; INP(&HF6) AND 4\n'
            '70 F%=0 : KEYBEEP F% : PRINT "E0="; INP(&HF6) AND 4\n'
            '80 F%=-1 : KEYBEEP F% : PRINT "E1="; INP(&HF6) AND 4\n'
            '90 PRINT "R="; INP(&HF6) AND 16\n'
            'RUN\n'
            'SYSTEM\n'
        )
        sim = run_gbasic(prog)
        out = sim.get_stdout()
        self.assertNotIn("Error", out)
        for exp in ["I= 0", "O= 4", "S= 4", "T1= 0", "T2= 4", "N= 0", "E0= 4", "E1= 0", "R= 16"]:
            self.assertIn(exp, out)

    def test_f_switch_reclaims_ram_and_limits_files(self):
        # /F:0 should give exactly 528 bytes more free RAM than default /F:3
        # and reject OPEN #1 with ?BN Error (52).
        sim3 = run_gbasic("PRINT FRE(0)\nSYSTEM\n")
        sim0 = run_gbasic("PRINT FRE(0)\n10 ON ERROR GOTO 90\n20 OPEN \"O\", #1, \"X.DAT\"\n30 END\n90 PRINT \"E=\";ERR : RESUME NEXT\nRUN\nSYSTEM\n", args="/F:0")
        m3 = [int(l.strip()) for l in sim3.get_stdout().splitlines() if l.strip().isdigit()]
        m0 = [int(l.strip()) for l in sim0.get_stdout().splitlines() if l.strip().isdigit()]
        self.assertTrue(m3 and m0)
        self.assertEqual(m0[0] - m3[0], 528)
        self.assertIn("E= 52", sim0.get_stdout())


class TestGBasic256KOverlay(unittest.TestCase):
    def test_256k_autoload_reclaims_ram_large_array_and_vram_peek_poke(self):
        # 64 kB vs 256 kB with GBASIC.OVL: should gain ~15.7 kB of free RAM,
        # fit a 17 kB integer array, and safely PEEK/POKE VRAM C000H & E000H.
        sim64 = run_gbasic("PRINT FRE(0)\nSYSTEM\n", ram256=False)
        sim256 = run_gbasic(
            "PRINT FRE(0)\n"
            "10 DIM A%(8500)\n"
            "20 A%(0)=123 : A%(4250)=456 : A%(8500)=789\n"
            "30 PRINT \"ARR=\";A%(0);A%(4250);A%(8500)\n"
            "40 POKE &HC000, &H55 : POKE &HE000, &H2A\n"
            "50 PRINT \"PK=\";PEEK(&HC000);PEEK(&HE000)\n"
            "60 NEW\n"
            "RUN\n"
            "PRINT \"AFTER_NEW=\";FRE(0)\n"
            "SYSTEM\n",
            ram256=True,
        )
        out64 = sim64.get_stdout()
        out256 = sim256.get_stdout()
        self.assertNotIn("[256kB]", out64)
        self.assertIn("[256kB]", out256)
        self.assertNotIn("Error", out256)
        f64 = [int(l.strip()) for l in out64.splitlines() if l.strip().isdigit()][0]
        f256 = [int(l.strip()) for l in out256.splitlines() if l.strip().isdigit()][0]
        self.assertGreater(f256 - f64, 15000)
        self.assertIn("ARR= 123  456  789", out256)
        self.assertIn("PK= 85  42", out256)
        self.assertIn(f"AFTER_NEW= {f256}", out256)
        # Verify POKE wrote physical PG03 VRAM (not PG04 overlay!)
        self.assertEqual(sim256.ram[0xC000], 0x55)
        self.assertEqual(sim256.ram[0xE000], 0x2A)

    def test_256k_missing_and_corrupt_ovl_fallback_to_64k(self):
        # 1) Missing GBASIC.OVL -> clean fallback to 64 kB mode
        with tempfile.TemporaryDirectory() as td:
            sim_miss = run_gbasic("PRINT 6*7\nSYSTEM\n", disk_dir=td, ram256=True)
            out_miss = sim_miss.get_stdout()
            self.assertNotIn("[256kB]", out_miss)
            self.assertIn("42", out_miss)
            self.assertNotIn("Error", out_miss)

            # 2) Corrupted/mismatched signature GBASIC.OVL -> clean fallback to 64 kB
            with open(GBASIC_OVL, "rb") as f:
                bad = bytearray(f.read())
            bad[0x12] ^= 0xFF  # Corrupt "GB25" magic
            with open(os.path.join(td, "GBASIC.OVL"), "wb") as f:
                f.write(bad)
            sim_bad = run_gbasic("PRINT 7*8\nSYSTEM\n", disk_dir=td, ram256=True)
            out_bad = sim_bad.get_stdout()
            self.assertNotIn("[256kB]", out_bad)
            self.assertIn("56", out_bad)
            self.assertNotIn("Error", out_bad)

    def test_256k_autorun_with_f0_fileio_gfx_error_and_call(self):
        # Comprehensive 256 kB stress test: /F:1 + startup .BAS autoload +
        # PRINT USING + ON ERROR GOTO + OPEN/PRINT#/INPUT# + GFX + CALL/USR!
        with tempfile.TemporaryDirectory() as td:
            shutil.copy(GBASIC_OVL, os.path.join(td, "GBASIC.OVL"))
            with open(os.path.join(td, "PROG.BAS"), "w", encoding="ascii") as f:
                f.write(
                    '10 PRINT "F=";FRE(0)\n'
                    '20 OPEN "O", #1, "T256.DAT"\n'
                    '30 PRINT #1, "HELLO256"\n'
                    '40 CLOSE #1\n'
                    '50 OPEN "I", #1, "T256.DAT"\n'
                    '60 INPUT #1, S$\n'
                    '70 CLOSE #1\n'
                    '80 PRINT "IO=";S$\n'
                    '90 PRINT USING "U=###.##"; 12.345\n'
                    '100 ON ERROR GOTO 130\n'
                    '110 X = 1 / 0\n'
                    '120 GOTO 140\n'
                    '130 PRINT "E=";ERR : RESUME NEXT\n'
                    '140 CLS : COLOR 2 : LINE (0,0)-(50,200) : GPRINT 2, 140, "OK"\n'
                    '145 CIRCLE (120,160), 12 : PAINT (120,160), 1, 2\n'
                    '150 PRINT "PX=";POINT(25,100);POINT(120,160)\n'
                    '160 POKE &H9000, &H3E : POKE &H9001, &H2A : POKE &H9002, &H77 : POKE &H9003, &HC9\n'
                    '170 DEF USR1 = &H9000 : PRINT "USR=";USR1(0)\n'
                    '180 DIM S%(20) : GET (115,155)-(125,165), S% : PUT (200,155), S%, PSET\n'
                    '190 PRINT "BLIT=";POINT(205,160)\n'
                    '200 SYSTEM\n'
                )
            sim = run_gbasic("", args="/F:1 PROG.BAS", disk_dir=td, ram256=True)
            out = sim.get_stdout()
            self.assertNotIn("Error", out)
            self.assertIn("IO=HELLO256", out)
            self.assertIn("U= 12.35", out)
            self.assertIn("E= 11", out)
            self.assertIn("PX= 1  1", out)
            self.assertIn("USR= 42", out)
            self.assertIn("BLIT= 1", out)
            self.assertEqual(sim.get_pixel(25, 100), (True, 2))
            self.assertEqual(sim.get_pixel(120, 160), (True, 1))
            self.assertEqual(sim.get_pixel(205, 160), (True, 1))

    def test_256k_editor_renum_and_screen1(self):
        # Exercise editor.asm (RENUM, EDIT) and SCREEN 1 VRAM console in 256 kB mode
        sim = run_gbasic(
            '5 PRINT "A"\n'
            '7 GOTO 5\n'
            'RENUM 100, 5, 10\n'
            'LIST\n'
            'SCREEN 1 : PRINT "VRAM256" : SCREEN 0\n'
            'SYSTEM\n',
            ram256=True,
        )
        out = sim.get_stdout()
        self.assertIn("[256kB]", out)
        self.assertNotIn("Error", out)
        self.assertIn('100 PRINT "A"', out)
        self.assertIn("110 GOTO 100", out)

    def test_multisector_load_save_roundtrip_64k_and_256k(self):
        # Regression test: loading multi-sector (>128 B) .BAS files like MANDEL.BAS
        # must NOT corrupt FILE_FCB when lines are read into INPUT_LINE_BUF!
        mandel_src = os.path.join(ROOT, "examples", "mandel.bas")
        for ram256 in (False, True):
            with tempfile.TemporaryDirectory() as td:
                if ram256:
                    shutil.copy(GBASIC_OVL, os.path.join(td, "GBASIC.OVL"))
                shutil.copy(mandel_src, os.path.join(td, "MANDEL.BAS"))
                sim = run_gbasic(
                    'LOAD "MANDEL"\n'
                    'LIST\n'
                    'SAVE "MANDEL2"\n'
                    'NEW\n'
                    'LOAD "MANDEL2"\n'
                    'LIST 10-30\n'
                    'LIST 260-300\n'
                    'SYSTEM\n',
                    disk_dir=td,
                    ram256=ram256,
                )
                out = sim.get_stdout()
                self.assertNotIn("Error", out)
                self.assertIn("20 REM  GRAFBAS - Fast Integer Fixed-Point", out)
                self.assertIn('260 PRINT "MANDELBROT DONE"', out)
                self.assertIn("270 END", out)
                self.assertTrue(os.path.exists(os.path.join(td, "MANDEL2.BAS")))
                with open(os.path.join(td, "MANDEL2.BAS"), "r", encoding="ascii") as sf:
                    saved = sf.read()
                self.assertIn("20 REM  GRAFBAS - Fast Integer Fixed-Point Mandelbrot (PMD 85-3)", saved)
                self.assertIn("270 END", saved)

    def test_boing256_demo_64k_guard(self):
        # BOING256.BAS must cleanly detect insufficient RAM on 64 kB PMD 85-3
        with tempfile.TemporaryDirectory() as td:
            shutil.copy(os.path.join(ROOT, "examples", "boing256.bas"), os.path.join(td, "BOING256.BAS"))
            sim = run_gbasic("", args="BOING256.BAS", disk_dir=td, ram256=False, max_steps=5_000_000)
            out = sim.get_stdout()
            self.assertNotIn("Error", out)
            self.assertIn("BOING256 requires PMD 85-3 256 kB RAM", out)


if __name__ == "__main__":
    unittest.main()
