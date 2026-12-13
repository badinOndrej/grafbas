#!/usr/bin/env python3
"""
Unit tests for direct PMD-85-3 VRAM graphics engine (src/common/vram_gfx.asm):
- Hidden VRAM scratchpad byte preservation during CLS
- AllRAM PC4 paging safety for y >= 128 (E000H-FFFFH ROM overlap!)
- PSET, PRESET, POINT, XOR mode, 4 color attributes
- Fast byte-wide HLINE, Bresenham LINE, BOX, BOXF, Midpoint CIRCLE, PAINT, BPLOT, GPRINT, WINDOW
"""

import os
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "tools"))
from asm8080 import Assembler
from pmd_sim import PMD85Simulator


def run_gfx_asm(body: str) -> PMD85Simulator:
    src = f"""
        ORG 0100H
        JMP TEST_START
        INCLUDE "equ.inc"
        INCLUDE "cpm_io.asm"
        INCLUDE "int16.asm"
        INCLUDE "float32.asm"
        INCLUDE "math32.asm"
        INCLUDE "strings.asm"
        INCLUDE "vram_gfx.asm"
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
    sim = PMD85Simulator(rom_enabled_on_boot=True)
    # Seed hidden Monitor/MIKROS scratchpad bytes with sentinel values
    sim.ram[0xC03A] = 0x42
    sim.ram[0xC170] = 0x77
    sim.ram[0xFFF5] = 0x99
    sim.load_com(data)
    sim.run(max_steps=10_000_000)
    return sim


class TestVramGfx(unittest.TestCase):
    def test_cls_preserves_hidden_scratchpad(self):
        sim = run_gfx_asm("""
            MVI A, 0FFH
            STA 0C000H
            STA 0FFEFH
            CALL RT_GCLS
        """)
        self.assertEqual(sim.ram[0xC000], 0)
        self.assertEqual(sim.ram[0xFFEF], 0)
        # Hidden Monitor/MIKROS bytes must NOT be touched!
        self.assertEqual(sim.ram[0xC03A], 0x42)
        self.assertEqual(sim.ram[0xC170], 0x77)
        self.assertEqual(sim.ram[0xFFF5], 0x99)

    def test_pset_point_xor_lower_half_allram(self):
        sim = run_gfx_asm("""
            CALL RT_GCLS
            ; Color 2, SET mode
            MVI A, 2
            MVI B, 0
            CALL RT_GCOLOR
            ; Plot at (100, 200) -> E000H+ lower VRAM half!
            LXI D, 100
            LXI H, 200
            CALL RT_GPSET
            ; POINT(100, 200) must return 1 (requires PC4 AllRAM!)
            LXI D, 100
            LXI H, 200
            CALL RT_GPOINT
            SHLD 0300H
            ; Plot adjacent pixel (101, 200) in same 6-pixel byte -> (100, 200) must stay lit!
            LXI D, 101
            LXI H, 200
            CALL RT_GPSET
            ; XOR mode on (100, 200) -> turns off (100, 200), leaves (101, 200) on!
            MVI A, 2
            MVI B, 1
            CALL RT_GCOLOR
            LXI D, 100
            LXI H, 200
            CALL RT_GPSET
            LXI D, 100
            LXI H, 200
            CALL RT_GPOINT
            SHLD 0302H
            LXI D, 101
            LXI H, 200
            CALL RT_GPOINT
            SHLD 0304H
        """)
        self.assertEqual(sim.r16(0x0300), 1)
        self.assertEqual(sim.r16(0x0302), 0)
        self.assertEqual(sim.r16(0x0304), 1)
        lit100, _ = sim.get_pixel(100, 200)
        lit101, col101 = sim.get_pixel(101, 200)
        self.assertFalse(lit100)
        self.assertTrue(lit101)
        self.assertEqual(col101, 2)
        # Monitor ROM PC4 state must be restored to 1!
        self.assertEqual(sim.ppi_c & 0x10, 0x10)

    def test_line_box_circle_paint_bplot_gprint(self):
        sim = run_gfx_asm("""
            CALL RT_GCLS
            ; White border box (0,0)-(287,255)
            MVI A, 0
            MVI B, 0
            CALL RT_GCOLOR
            LXI H, 0
            SHLD GFX_X1
            SHLD GFX_Y1
            LXI H, 287
            SHLD GFX_X2
            LXI H, 255
            SHLD GFX_Y2
            CALL RT_GBOX

            ; Green filled box (10,20)-(70,50)
            MVI A, 1
            MVI B, 0
            CALL RT_GCOLOR
            LXI H, 10
            SHLD GFX_X1
            LXI H, 20
            SHLD GFX_Y1
            LXI H, 70
            SHLD GFX_X2
            LXI H, 50
            SHLD GFX_Y2
            CALL RT_GBOXF

            ; Red diagonal line (10,10)-(270,240)
            MVI A, 2
            MVI B, 0
            CALL RT_GCOLOR
            LXI H, 10
            SHLD GFX_X1
            SHLD GFX_Y1
            LXI H, 270
            SHLD GFX_X2
            LXI H, 240
            SHLD GFX_Y2
            CALL RT_GLINE

            ; Yellow/Brown circle at (144, 150), radius 40 (crosses y=128!)
            MVI A, 3
            MVI B, 0
            CALL RT_GCOLOR
            LXI H, 144
            SHLD GFX_X1
            LXI H, 150
            SHLD GFX_Y1
            LXI H, 40
            SHLD GFX_R
            CALL RT_GCIRCLE

            ; Flood-fill a smaller closed circle at (220, 180) r=12 in lower VRAM half!
            MVI A, 1
            MVI B, 0
            CALL RT_GCOLOR
            LXI H, 220
            SHLD GFX_X1
            LXI H, 180
            SHLD GFX_Y1
            LXI H, 12
            SHLD GFX_R
            CALL RT_GCIRCLE
            LXI H, 220
            SHLD GFX_X1
            LXI H, 180
            SHLD GFX_Y1
            CALL RT_GPAINT

            ; GPRINT title
            MVI A, 0
            MVI B, 0
            CALL RT_GCOLOR
            LXI H, TITLE
            MVI A, 15
            CALL RT_SMK_LIT
            MVI B, 16
            MVI C, 8
            CALL RT_GPRINT

            ; BPLOT triangle sprite at col 4, y=180
            LXI H, SPR
            MVI A, 3
            CALL RT_SMK_LIT
            MVI B, 4
            MVI C, 180
            MVI A, 1
            CALL RT_GBPLOT
            JMP DONE
        TITLE: DB "GRAFBAS PMD85-3"
        SPR:   DB 00CH, 01EH, 03FH
        DONE:
        """)
        # Verify border corners
        self.assertTrue(sim.get_pixel(0, 0)[0])
        self.assertTrue(sim.get_pixel(287, 255)[0])
        # Verify filled box interior & outside (check (20,45) away from red diagonal!)
        self.assertTrue(sim.get_pixel(20, 45)[0])
        self.assertEqual(sim.get_pixel(20, 45)[1], 1)
        self.assertFalse(sim.get_pixel(9, 35)[0])
        self.assertFalse(sim.get_pixel(71, 35)[0])
        # Verify circle cardinal points at (144, 150) r=40
        self.assertTrue(sim.get_pixel(144, 110)[0])
        self.assertTrue(sim.get_pixel(144, 190)[0])
        self.assertTrue(sim.get_pixel(104, 150)[0])
        self.assertTrue(sim.get_pixel(184, 150)[0])
        # Verify flood-filled circle interior at (220, 180) and outside at (200, 180)
        self.assertTrue(sim.get_pixel(220, 180)[0])
        self.assertTrue(sim.get_pixel(225, 185)[0])
        self.assertFalse(sim.get_pixel(200, 180)[0])
        # Verify BPLOT sprite at col 4 (x=24..29), y=182 (0x3F = all 6 pixels)
        for dx in range(6):
            self.assertTrue(sim.get_pixel(24 + dx, 182)[0])
        # Save visual inspection PNG in build/
        sim.save_vram_png(os.path.join(ROOT, "build", "test_gfx.png"), scale=2)


if __name__ == "__main__":
    unittest.main()
