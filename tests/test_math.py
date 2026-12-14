#!/usr/bin/env python3
"""
Unit tests for GRAFBAS Intel 8080 core runtime:
- int16: IMUL, IDIV, ICMP, ITOA, IHEX
- float32 (MBF32): ITOF, FTOI, FFLOOR, FFIX, FADD, FSUB, FMUL, FDIV, FCMP, ATOF, FTOA
- math32: SQR, SIN, COS, TAN, ATN, LOG, EXP, FPOW, RND
- strings: SALLOC, SCOPY, SCAT, SCMP, SLEFT, SRIGHT, SMID, SCHR, SSTRING, SINSTR
- sound: SOUND/BEEP speaker toggles
"""

import math
import os
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from asm8080 import Assembler
from pmd_sim import PMD85Simulator


def run_asm(body: str) -> PMD85Simulator:
    src = f"""
        ORG 0100H
        JMP TEST_START
        INCLUDE "equ.inc"
        INCLUDE "cpm_io.asm"
RT_INBUF EQU CPM_DMA
        INCLUDE "int16.asm"
        INCLUDE "float32_regs.asm"
        INCLUDE "float32.asm"
        INCLUDE "float32_fmt.asm"
        INCLUDE "math32.asm"
        INCLUDE "strings.asm"
        INCLUDE "sound.asm"
RT_VRAM_PUTCH:
        RET
TEST_START:
        LXI H, 9C00H
        LXI D, 5000H
        CALL RT_STR_INIT
{body}
        JMP 0000H
    """
    with tempfile.NamedTemporaryFile("w", suffix=".asm", delete=False) as f:
        f.write(src)
        path = f.name
    try:
        asm = Assembler(include_dirs=[os.path.join(ROOT, "src", "common")])
        asm.load_file(path)
        _, data = asm.assemble()
    finally:
        os.unlink(path)
    sim = PMD85Simulator()
    sim.load_com(data)
    sim.run()
    return sim


class TestCoreRuntime(unittest.TestCase):
    def test_int16_arith_and_format(self):
        sim = run_asm("""
            ; -123 * 45 = -5535
            LXI D, -123
            LXI H, 45
            CALL RT_IMUL
            LXI D, BUF
            MVI A, 1
            CALL RT_ITOA
            XCHG
            CALL RT_PUTS_Z
            CALL RT_CRLF
            ; -1000 / 7 = -142 rem -6
            LXI D, -1000
            LXI H, 7
            CALL RT_IDIV
            PUSH D
            LXI D, BUF
            MVI A, 1
            CALL RT_ITOA
            XCHG
            CALL RT_PUTS_Z
            MVI A, ','
            CALL RT_PUTCH
            POP H
            LXI D, BUF
            MVI A, 0
            CALL RT_ITOA
            XCHG
            CALL RT_PUTS_Z
            CALL RT_CRLF
            ; HEX$(0CAFEH)
            LXI H, 0CAFEH
            LXI D, BUF
            CALL RT_IHEX
            XCHG
            CALL RT_PUTS_Z
            JMP DONE
        BUF: DS 32
        DONE:
        """)
        lines = sim.get_stdout().splitlines()
        self.assertEqual(lines, ["-5535", "-142,-6", "CAFE"])

    def test_float32_basic_ops(self):
        sim = run_asm("""
            ; Parse 3.5 + 2.25 = 5.75
            LXI H, S1
            CALL RT_ATOF
            CALL RT_FPUSH
            LXI H, S2
            CALL RT_ATOF
            CALL RT_FPOP_A
            CALL RT_FADD
            LXI D, BUF
            CALL RT_FTOA
            XCHG
            CALL RT_PUTS_Z
            CALL RT_CRLF

            ; 10.0 / 3.0 = 3.33333
            LXI H, FP_TEN
            CALL RT_FLDA
            LXI H, 3
            CALL RT_ITOF
            CALL RT_FDIV
            LXI D, BUF
            CALL RT_FTOA
            XCHG
            CALL RT_PUTS_Z
            CALL RT_CRLF

            ; -2.7 -> INT(-2.7) = -3, FIX(-2.7) = -2
            LXI H, S3
            CALL RT_ATOF
            CALL RT_FPUSH
            CALL RT_FFLOOR
            LXI D, BUF
            CALL RT_FTOA
            XCHG
            CALL RT_PUTS_Z
            CALL RT_CRLF

            CALL RT_FPOP_F
            CALL RT_FFIX
            LXI D, BUF
            CALL RT_FTOA
            XCHG
            CALL RT_PUTS_Z
            JMP DONE
        S1: DB "3.5", 0
        S2: DB "2.25", 0
        S3: DB "-2.7", 0
        BUF: DS 32
        DONE:
        """)
        lines = [l.strip() for l in sim.get_stdout().splitlines()]
        self.assertEqual(lines[0], "5.75")
        self.assertAlmostEqual(float(lines[1]), 10.0 / 3.0, places=4)
        self.assertEqual(lines[2], "-3")
        self.assertEqual(lines[3], "-2")

    def test_math32_transcendentals(self):
        sim = run_asm("""
            ; SQR(2)
            LXI H, FP_TWO
            CALL RT_FLDF
            CALL RT_FSQR
            CALL PRFAC
            ; SIN(1.0)
            LXI H, FP_ONE
            CALL RT_FLDF
            CALL RT_FSIN
            CALL PRFAC
            ; COS(1.0)
            LXI H, FP_ONE
            CALL RT_FLDF
            CALL RT_FCOS
            CALL PRFAC
            ; TAN(0.5)
            LXI H, FP_HALF
            CALL RT_FLDF
            CALL RT_FTAN
            CALL PRFAC
            ; ATN(1.0) -> pi/4 = 0.785398
            LXI H, FP_ONE
            CALL RT_FLDF
            CALL RT_FATN
            CALL PRFAC
            ; EXP(1.0) -> 2.71828
            LXI H, FP_ONE
            CALL RT_FLDF
            CALL RT_FEXP
            CALL PRFAC
            ; LOG(10.0) -> 2.30259
            LXI H, FP_TEN
            CALL RT_FLDF
            CALL RT_FLOG
            CALL PRFAC
            ; 2.0 ^ 10.0 -> 1024
            LXI H, FP_TWO
            CALL RT_FLDA
            LXI H, FP_TEN
            CALL RT_FLDF
            CALL RT_FPOW
            CALL PRFAC
            JMP DONE
        PRFAC:
            LXI D, BUF
            CALL RT_FTOA
            XCHG
            CALL RT_PUTS_Z
            JMP RT_CRLF
        BUF: DS 32
        DONE:
        """)
        vals = [float(x.strip()) for x in sim.get_stdout().splitlines()]
        expected = [
            math.sqrt(2.0),
            math.sin(1.0),
            math.cos(1.0),
            math.tan(0.5),
            math.atan(1.0),
            math.exp(1.0),
            math.log(10.0),
            1024.0,
        ]
        for got, exp in zip(vals, expected):
            self.assertAlmostEqual(got, exp, delta=max(1e-4, abs(exp) * 1e-4))

    def test_strings_and_sound(self):
        sim = run_asm("""
            LXI H, S1
            MVI A, 5
            CALL RT_SMK_LIT
            XCHG
            LXI H, S2
            MVI A, 4
            CALL RT_SMK_LIT
            CALL RT_SCAT        ; "HELLO" + " PMD" = "HELLO PMD"
            PUSH H
            CALL RT_SPRINT
            CALL RT_CRLF
            POP H
            PUSH H
            MVI B, 7
            MVI C, 3
            CALL RT_SMID        ; "PMD"
            CALL RT_SPRINT
            CALL RT_CRLF
            POP D               ; haystack = "HELLO PMD"
            LXI H, NEEDLE
            MVI A, 3
            CALL RT_SMK_LIT     ; needle = "PMD"
            MVI B, 1
            CALL RT_SINSTR      ; should be 7
            LXI D, BUF
            MVI A, 0
            CALL RT_ITOA
            XCHG
            CALL RT_PUTS_Z
            CALL RT_BEEP
            JMP DONE
        S1: DB "HELLO"
        S2: DB " PMD"
        NEEDLE: DB "PMD"
        BUF: DS 16
        DONE:
        """)
        lines = sim.get_stdout().splitlines()
        self.assertEqual(lines, ["HELLO PMD", "PMD", "7"])
        self.assertGreater(sim.speaker_toggles, 10)

    def test_sound_frequency_independent_duration(self):
        # SOUND 200, 2 and SOUND 1000, 2 must have matching wall-clock duration (~100 ms)
        # while SOUND 1000, 2 produces ~5x as many speaker toggles as SOUND 200, 2!
        sim_lo = run_asm("""
            LXI D, 200
            LXI H, 2
            CALL RT_SOUND
        """)
        sim_hi = run_asm("""
            LXI D, 1000
            LXI H, 2
            CALL RT_SOUND
        """)
        # Duration ratio should be within 10% of 1.0 (both ~100 ms @ 2.048 MHz)
        ratio = sim_hi.cycles / sim_lo.cycles
        self.assertGreater(ratio, 0.90)
        self.assertLess(ratio, 1.12)
        # Toggle ratio should be close to 1000/200 = 5.0
        t_ratio = sim_hi.speaker_toggles / sim_lo.speaker_toggles
        self.assertGreater(t_ratio, 4.5)
        self.assertLess(t_ratio, 5.5)


if __name__ == "__main__":
    unittest.main()
