#!/usr/bin/env python3
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "tools"))
from asm8080 import Assembler
from pmd_sim import PMD85Simulator


def assemble_str(src: str) -> bytes:
    with tempfile.NamedTemporaryFile("w", suffix=".asm", delete=False) as f:
        f.write(src)
        path = f.name
    try:
        asm = Assembler()
        asm.load_file(path)
        _, data = asm.assemble()
        return data
    finally:
        os.unlink(path)


class TestAsmAndSim(unittest.TestCase):
    def test_hello_cpm(self):
        code = assemble_str("""
            ORG 0100H
            LXI D, MSG
            MVI C, 9
            CALL 0005H
            JMP 0000H
        MSG:
            DB "HELLO PMD-85-3!$"
        """)
        sim = PMD85Simulator()
        sim.load_com(code)
        sim.run()
        self.assertEqual(sim.get_stdout(), "HELLO PMD-85-3!")

    def test_allram_pc4_vram_read_write(self):
        """Verify E000H-FFFFH reads ROM when PC4=1 and VRAM when PC4=0."""
        code = assemble_str("""
            ORG 0100H
            ; Write 0x55 to E000H (y=128, col=0)
            MVI A, 55H
            STA 0E000H
            ; Read with ROM enabled (default PC4=1) -> should see 0AAH sentinel
            LDA 0E000H
            STA 0200H
            ; Switch to AllRAM (PC4=0 via BSR 08H -> OUT 0F7H)
            MVI A, 08H
            OUT 0F7H
            LDA 0E000H
            STA 0201H
            ; Restore ROM (PC4=1 via BSR 09H -> OUT 0F7H)
            MVI A, 09H
            OUT 0F7H
            LDA 0E000H
            STA 0202H
            JMP 0000H
        """)
        sim = PMD85Simulator(rom_enabled_on_boot=True)
        sim.load_com(code)
        sim.run()
        self.assertEqual(sim.ram[0x0200], 0xAA)
        self.assertEqual(sim.ram[0x0201], 0x55)
        self.assertEqual(sim.ram[0x0202], 0xAA)
        lit0, color = sim.get_pixel(0, 128)
        self.assertTrue(lit0)
        self.assertEqual(color, 1)  # 0x55 = 01_010101 -> color 1, bits 0,2,4 lit

    def test_local_labels_and_alu(self):
        code = assemble_str("""
            ORG 0100H
            LXI H, 0
            MVI B, 10
        SUM:
            MOV A, L
            ADD B
            MOV L, A
            DCR B
            JNZ .LOOP
            JMP .DONE
        .LOOP:
            JMP SUM
        .DONE:
            SHLD 0200H
            JMP 0000H
        """)
        sim = PMD85Simulator()
        sim.load_com(code)
        sim.run()
        self.assertEqual(sim.ram[0x0200], 55)


if __name__ == "__main__":
    unittest.main()
