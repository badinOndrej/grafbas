#!/usr/bin/env python3
"""
Intel 8080 (MHB8080A) + PMD-85-3 Hardware + MIKROS 2.2 (CP/M 2.2) Simulator.

Emulates:
- Full Intel 8080 instruction set with exact S, Z, AC, P, CY flags
- 64 KB DRAM + PMD-85-3 8 KB Monitor ROM overlap at E000H-FFFFH
- System 8255 PPI (ports F4H-F7H):
  - PC4 (BSR 08H/09H) AllRAM / ROM paging (reads E000H-FFFFH return ROM sentinel when PC4=1!)
  - PC2 (BSR 04H/05H) direct speaker toggle tracking
  - PC0/PC1 hardware 1kHz/4kHz tone gates
- MIKROS 2.2 / CP/M 2.2 BDOS at 0005H (console I/O, FCB sequential file I/O, directory search)
- PMD-85-3 288x256 Video RAM (C000H-FFFFH) pixel query & PNG renderer
"""

import argparse
import os
import struct
import sys
import zlib

# Precompute parity table (True = even parity)
PARITY = [bin(i).count("1") % 2 == 0 for i in range(256)]

# PMD-85-3 RGB palette for 2-bit color attribute (bits 6..7)
# VIDEO: 0=white, 1=green, 2=red, 3=brown | RGB: 0=green, 1=red, 2=blue, 3=magenta
# Use classic PMD-85-3 RGB/Color TV pleasing palette:
PMD_PALETTE = {
    0: (0xFF, 0xFF, 0xFF),  # 00: White (VIDEO) / Bright
    1: (0x00, 0xE0, 0x00),  # 01: Green
    2: (0xFF, 0x30, 0x30),  # 10: Red
    3: (0xE0, 0xA0, 0x20),  # 11: Brown/Yellow (VIDEO)
}


class PMD85Simulator:
    def __init__(self, disk_dir=".", tpa_top=0xA000, stdin_text="", rom_enabled_on_boot=True, ram256=False):
        self.ram256 = ram256
        self.ram = bytearray(262144 if ram256 else 65536)
        self.ram256_port = 0x00
        self.page_map = [0, 1, 2, 3]  # Active 16 kB physical page in REG0..REG3
        # Fill Monitor ROM sentinel at E000H..FFFFH (2KB*4 = 8KB) with 0xAA
        # so any accidental VRAM read at y>=128 without AllRAM (PC4=0) is caught!
        self.rom = bytearray([0xAA] * 0x2000)
        self.disk_dir = os.path.abspath(disk_dir)
        self.tpa_top = tpa_top

        # 8255 PPI state (ports F4H..F7H)
        self.ppi_a = 0xFF
        self.ppi_b = 0xFF
        self.ppi_c = 0x10 if rom_enabled_on_boot else 0x00  # Bit 4 = PC4 (1=ROM on, 0=AllRAM)
        self.ppi_ctrl = 0x82
        self.speaker_toggles = 0
        self.ports = bytearray(256)

        # CPU registers
        self.a = 0
        self.b = 0
        self.c = 0
        self.d = 0
        self.e = 0
        self.h = 0
        self.l = 0
        self.sp = tpa_top
        self.pc = 0x0100
        self.flag_s = 0
        self.flag_z = 0
        self.flag_ac = 0
        self.flag_p = 0
        self.flag_cy = 0
        self.halted = False
        self.exited = False
        self.steps = 0
        self.cycles = 0

        # CP/M state
        self.dma = 0x0080
        self.current_disk = 0
        self.stdout_buf = bytearray()
        self.lpt_buf = bytearray()
        self.stdin_queue = list(stdin_text.encode("latin1"))
        self.open_files = {}  # fcb_key -> dict(path, mode, data, pos, dirty)
        self.search_results = []
        self.search_idx = 0
        self.mikros_cur_active = False

        self._init_cpm_page0()

    def _init_cpm_page0(self):
        # 0000H: JMP WBOOT (FF00H virtual trap -> use 0000H directly in run loop)
        self.ram[0x0000] = 0xC3
        self.ram[0x0001] = 0x00
        self.ram[0x0002] = 0x00
        # 0005H: JMP BDOS (tpa_top)
        self.ram[0x0005] = 0xC3
        self.ram[0x0006] = self.tpa_top & 0xFF
        self.ram[0x0007] = (self.tpa_top >> 8) & 0xFF
        # Put RET at tpa_top (intercepted before execute)
        self.ram[self.tpa_top] = 0xC9

    def load_com(self, com_bytes: bytes, args: str = ""):
        end = 0x0100 + len(com_bytes)
        if end > self.tpa_top:
            raise ValueError(f"COM file ({len(com_bytes)} bytes) exceeds TPA top {self.tpa_top:04X}H")
        self.ram[0x0100:end] = com_bytes
        self.pc = 0x0100
        self.sp = self.tpa_top - 2
        # Push warm-boot return address 0000H onto stack
        self.ram[self.sp] = 0x00
        self.ram[self.sp + 1] = 0x00
        self._setup_cmdline(args)

    def _setup_cmdline(self, args: str):
        tail = (" " + args.strip()).encode("latin1") if args.strip() else b""
        tail = tail[:126]
        self.ram[0x0080] = len(tail)
        self.ram[0x0081:0x0081 + len(tail)] = tail
        self.ram[0x0081 + len(tail)] = 0

        # Populate default FCB1 (005CH) and FCB2 (006CH) mimicking CP/M 2.2 CCP
        # (Note: real CP/M 2.2 CCP treats '_' as a delimiter in 005CH/006CH!)
        ccp_tokens = []
        cur = []
        for ch in args.strip():
            if ch in ' \t=_;<>':
                if cur:
                    ccp_tokens.append("".join(cur))
                    cur = []
            else:
                cur.append(ch)
        if cur:
            ccp_tokens.append("".join(cur))
        self._fill_fcb(0x005C, ccp_tokens[0] if len(ccp_tokens) >= 1 else "")
        self._fill_fcb(0x006C, ccp_tokens[1] if len(ccp_tokens) >= 2 else "")

    def _fill_fcb(self, addr: int, filename: str):
        for i in range(36):
            if addr + i < 0x0080:
                self.ram[addr + i] = 0
        for i in range(1, 12):
            self.ram[addr + i] = 0x20
        if not filename:
            return
        fn = filename.upper()
        drive = 0
        if len(fn) >= 2 and fn[1] == ':':
            drive = ord(fn[0]) - ord('A') + 1
            fn = fn[2:]
        self.ram[addr] = drive
        if '.' in fn:
            name, ext = fn.split('.', 1)
        else:
            name, ext = fn, ""
        for i, ch in enumerate(name[:8]):
            self.ram[addr + 1 + i] = ord(ch)
        for i, ch in enumerate(ext[:3]):
            self.ram[addr + 9 + i] = ord(ch)

    def r8(self, addr: int) -> int:
        addr &= 0xFFFF
        if addr >= 0xE000 and (self.ppi_c & 0x10):
            return self.rom[addr - 0xE000]
        if self.ram256:
            phys = (self.page_map[addr >> 14] << 14) | (addr & 0x3FFF)
            return self.ram[phys]
        return self.ram[addr]

    def w8(self, addr: int, val: int):
        # On PMD-85-3, writes ALWAYS go to underlying RAM/VRAM even when ROM is mapped!
        addr &= 0xFFFF
        if self.ram256:
            phys = (self.page_map[addr >> 14] << 14) | (addr & 0x3FFF)
            self.ram[phys] = val & 0xFF
            return
        self.ram[addr] = val & 0xFF

    def r16(self, addr: int) -> int:
        return self.r8(addr) | (self.r8(addr + 1) << 8)

    def w16(self, addr: int, val: int):
        self.w8(addr, val & 0xFF)
        self.w8(addr + 1, (val >> 8) & 0xFF)

    def _get_f(self) -> int:
        return (
            (self.flag_s << 7)
            | (self.flag_z << 6)
            | (self.flag_ac << 4)
            | (self.flag_p << 2)
            | 0x02
            | self.flag_cy
        )

    def _set_f(self, f: int):
        self.flag_s = (f >> 7) & 1
        self.flag_z = (f >> 6) & 1
        self.flag_ac = (f >> 4) & 1
        self.flag_p = (f >> 2) & 1
        self.flag_cy = f & 1

    def _set_szp(self, v: int):
        v &= 0xFF
        self.flag_s = 1 if (v & 0x80) else 0
        self.flag_z = 1 if v == 0 else 0
        self.flag_p = 1 if PARITY[v] else 0

    def _get_reg(self, r: int) -> int:
        if r == 0: return self.b
        if r == 1: return self.c
        if r == 2: return self.d
        if r == 3: return self.e
        if r == 4: return self.h
        if r == 5: return self.l
        if r == 6: return self.r8((self.h << 8) | self.l)
        return self.a

    def _set_reg(self, r: int, v: int):
        v &= 0xFF
        if r == 0: self.b = v
        elif r == 1: self.c = v
        elif r == 2: self.d = v
        elif r == 3: self.e = v
        elif r == 4: self.h = v
        elif r == 5: self.l = v
        elif r == 6: self.w8((self.h << 8) | self.l, v)
        else: self.a = v

    def _push16(self, val: int):
        self.sp = (self.sp - 2) & 0xFFFF
        self.w16(self.sp, val)

    def _pop16(self) -> int:
        v = self.r16(self.sp)
        self.sp = (self.sp + 2) & 0xFFFF
        return v

    def _add(self, v: int, carry: int = 0):
        res = self.a + v + carry
        self.flag_ac = 1 if ((self.a & 0x0F) + (v & 0x0F) + carry) > 0x0F else 0
        self.flag_cy = 1 if res > 0xFF else 0
        self.a = res & 0xFF
        self._set_szp(self.a)

    def _sub(self, v: int, borrow: int = 0, store: bool = True):
        res = self.a - v - borrow
        # 8080 AC on SUB/CMP: borrow from bit 4 is inverted (1 means no half-borrow)
        self.flag_ac = 1 if ((self.a & 0x0F) - (v & 0x0F) - borrow) >= 0 else 0
        self.flag_cy = 1 if res < 0 else 0
        r8 = res & 0xFF
        if store:
            self.a = r8
        self._set_szp(r8)

    def _in_port(self, port: int) -> int:
        port &= 0xFF
        if port == 0xF4:
            return self.ppi_a
        if port == 0xF5:
            return self.ppi_b
        if port == 0xF6:
            return self.ppi_c
        if port == 0xF7:
            return self.ppi_ctrl
        if port == 0x6D:
            return self.ram256_port if self.ram256 else 0xFF
        return self.ports[port]

    def _out_port(self, port: int, val: int):
        port &= 0xFF
        val &= 0xFF
        if port == 0x6D:
            if self.ram256:
                self.ram256_port = val & 0x7F
                self.page_map = [0, 1, 2, 3]
                self.page_map[(val >> 4) & 3] = val & 0x0F
            return
        if port == 0xF4:
            self.ppi_a = val
        elif port == 0xF5:
            self.ppi_b = val
        elif port == 0xF6:
            old_spk = self.ppi_c & 0x04
            self.ppi_c = val
            if (val & 0x04) != old_spk:
                self.speaker_toggles += 1
        elif port == 0xF7:
            if val & 0x80:
                self.ppi_ctrl = val
            else:
                # 8255 BSR mode: bits 3..1 = bit index, bit 0 = value
                bit = (val >> 1) & 7
                mask = 1 << bit
                old_spk = self.ppi_c & 0x04
                if val & 1:
                    self.ppi_c |= mask
                else:
                    self.ppi_c &= (~mask) & 0xFF
                if bit == 2 and (self.ppi_c & 0x04) != old_spk:
                    self.speaker_toggles += 1
        else:
            self.ports[port] = val

    # --- CP/M 2.2 / MIKROS 2.2 BDOS ---
    def _fcb_filename(self, fcb_addr: int) -> str:
        name = bytes(self.ram[fcb_addr + 1:fcb_addr + 9]).decode("latin1").rstrip(" \x00")
        ext = bytes(self.ram[fcb_addr + 9:fcb_addr + 12]).decode("latin1").rstrip(" \x00")
        if ext:
            return f"{name}.{ext}".upper()
        return name.upper()

    def _resolve_disk_file(self, fname: str) -> str:
        # Case-insensitive lookup in disk_dir for existing files
        if os.path.isdir(self.disk_dir):
            for entry in os.listdir(self.disk_dir):
                if entry.upper() == fname.upper():
                    return os.path.join(self.disk_dir, entry)
        return os.path.join(self.disk_dir, fname)

    def _match_fcb_pattern(self, fcb_addr: int, filename: str) -> bool:
        fn = filename.upper()
        if '.' in fn:
            name, ext = fn.split('.', 1)
        else:
            name, ext = fn, ""
        if len(name) > 8 or len(ext) > 3:
            return False
        name = name.ljust(8)
        ext = ext.ljust(3)
        full = name + ext
        for i in range(11):
            pat = chr(self.ram[fcb_addr + 1 + i] & 0x7F).upper()
            if pat != '?' and pat != full[i]:
                return False
        return True

    def _con_out_byte(self, ch: int):
        # MIKROS 2.2 / PMD 85-3 Monitor console behavior:
        # 1FH (CLS) clears all 256x48 visible VRAM bytes (preserving xx30H..xx3FH)
        # and draws MIKROS's 1-scanline underline cursor (3FH) at col 0, y=9 (C240H).
        # The next CONOUT byte XOR-erases that cursor before printing.
        if ch == 0x1F:
            for y in range(256):
                row = 0xC000 + (y << 6)
                self.ram[row:row + 48] = bytes(48)
            self.ram[0xC240] = 0x3F
            self.mikros_cur_active = True
        elif self.mikros_cur_active:
            self.ram[0xC240] ^= 0x3F
            self.mikros_cur_active = False
        self.stdout_buf.append(ch)

    def _bdos_call(self):
        if self.ram256:
            if self.page_map != [0, 1, 2, 3]:
                raise RuntimeError(f"BDOS {self.c} called with banked memory active: page_map={self.page_map}")
            if not (self.ppi_c & 0x10):
                raise RuntimeError(f"BDOS {self.c} called with Monitor ROM disconnected (PC4=0)")
        fn = self.c
        de = (self.d << 8) | self.e

        if fn == 0:  # System Reset
            self.exited = True
            return
        elif fn == 1:  # Console Input (blocking + echo)
            if self.stdin_queue:
                ch = self.stdin_queue.pop(0)
            else:
                ch = 0x1A  # EOF / Ctrl-Z
            self.a = ch
            self.l = ch
            self.stdout_buf.append(ch)
        elif fn == 2:  # Console Output
            self._con_out_byte(self.e & 0xFF)
            self.a = 0
        elif fn == 5:  # List (Printer) Output
            self.lpt_buf.append(self.e & 0xFF)
            self.a = 0
        elif fn == 6:  # Direct Console I/O
            if self.e == 0xFF:
                if self.stdin_queue:
                    ch = self.stdin_queue.pop(0)
                    self.a = ch
                    self.l = ch
                else:
                    self.a = 0
                    self.l = 0
            elif self.e == 0xFE:
                st = 0xFF if self.stdin_queue else 0x00
                self.a = st
                self.l = st
            else:
                self._con_out_byte(self.e & 0xFF)
                self.a = 0
        elif fn == 9:  # Print String ($-terminated)
            p = de
            while True:
                ch = self.r8(p)
                if ch == ord('$'):
                    break
                self._con_out_byte(ch)
                p = (p + 1) & 0xFFFF
            self.a = 0
        elif fn == 10:  # Read Console Buffer
            maxlen = self.r8(de)
            if not self.stdin_queue:
                self.w8(de + 1, 1)
                self.w8(de + 2, 0x1A)
                self.a = 0
                return
            line = bytearray()
            while self.stdin_queue:
                ch = self.stdin_queue.pop(0)
                if ch == 10:  # LF
                    break
                if ch == 13:  # CR
                    if self.stdin_queue and self.stdin_queue[0] == 10:
                        self.stdin_queue.pop(0)
                    break
                if len(line) < maxlen:
                    line.append(ch)
            self.w8(de + 1, len(line))
            for i, b in enumerate(line):
                self.w8(de + 2 + i, b)
            self.stdout_buf.extend(line)
            self.stdout_buf.extend(b"\r\n")
            self.a = 0
        elif fn == 11:  # Console Status
            st = 0xFF if self.stdin_queue else 0x00
            self.a = st
            self.l = st
        elif fn == 12:  # Return Version Number (CP/M 2.2 = 0022H)
            self.h = 0x00
            self.l = 0x22
            self.a = 0x22
            self.b = 0x00
        elif fn == 13:  # Reset Disk System
            self.dma = 0x0080
            self.current_disk = 0
            self.a = 0
        elif fn == 14:  # Select Disk
            self.current_disk = self.e & 0x0F
            self.a = 0
        elif fn == 15:  # Open File
            fname = self._fcb_filename(de)
            path = self._resolve_disk_file(fname)
            if os.path.isfile(path):
                with open(path, "rb") as f:
                    data = bytearray(f.read())
                self.open_files[de] = {"path": path, "data": data, "pos": 0, "dirty": False}
                self.w8(de + 32, 0)  # CR = 0
                self.a = 0
                self.l = 0
            else:
                self.a = 0xFF
                self.l = 0xFF
        elif fn == 16:  # Close File
            info = self.open_files.pop(de, None)
            if info is not None:
                if info["dirty"]:
                    with open(info["path"], "wb") as f:
                        f.write(info["data"])
                self.a = 0
                self.l = 0
            else:
                self.a = 0
                self.l = 0
        elif fn == 17:  # Search First
            self.search_results = []
            if os.path.isdir(self.disk_dir):
                for entry in sorted(os.listdir(self.disk_dir)):
                    fullp = os.path.join(self.disk_dir, entry)
                    if os.path.isfile(fullp) and self._match_fcb_pattern(de, entry):
                        self.search_results.append(entry.upper())
            self.search_idx = 0
            self._emit_search_entry()
        elif fn == 18:  # Search Next
            self._emit_search_entry()
        elif fn == 19:  # Delete File
            deleted = False
            if os.path.isdir(self.disk_dir):
                for entry in list(os.listdir(self.disk_dir)):
                    fullp = os.path.join(self.disk_dir, entry)
                    if os.path.isfile(fullp) and self._match_fcb_pattern(de, entry):
                        os.remove(fullp)
                        deleted = True
            self.a = 0 if deleted else 0xFF
            self.l = self.a
        elif fn == 20:  # Read Sequential
            info = self.open_files.get(de)
            if info is None:
                self.a = 1
                self.l = 1
            else:
                pos = info["pos"]
                if pos >= len(info["data"]):
                    self.a = 1  # EOF
                    self.l = 1
                else:
                    chunk = info["data"][pos:pos + 128]
                    if len(chunk) < 128:
                        chunk = chunk + bytearray([0x1A] * (128 - len(chunk)))
                    for i in range(128):
                        self.w8(self.dma + i, chunk[i])
                    info["pos"] += 128
                    self.a = 0
                    self.l = 0
        elif fn == 21:  # Write Sequential
            info = self.open_files.get(de)
            if info is None:
                self.a = 1
                self.l = 1
            else:
                chunk = bytearray(self.r8(self.dma + i) for i in range(128))
                pos = info["pos"]
                if pos == len(info["data"]):
                    info["data"].extend(chunk)
                else:
                    if pos + 128 > len(info["data"]):
                        info["data"].extend(bytearray(pos + 128 - len(info["data"])))
                    info["data"][pos:pos + 128] = chunk
                info["pos"] += 128
                info["dirty"] = True
                self.a = 0
                self.l = 0
        elif fn == 13:  # Reset Disk System
            self.current_disk = 0
            self.dma = 0x0080
            self.a = 0
            self.l = 0
        elif fn == 22:  # Make File
            fname = self._fcb_filename(de)
            path = self._resolve_disk_file(fname)
            self.open_files[de] = {"path": path, "data": bytearray(), "pos": 0, "dirty": True}
            self.w8(de + 32, 0)
            self.a = 0
            self.l = 0
        elif fn == 23:  # Rename File (old FCB at de, new FCB at de+16)
            old_name = self._fcb_filename(de)
            new_name = self._fcb_filename(de + 16)
            old_path = self._resolve_disk_file(old_name)
            new_path = self._resolve_disk_file(new_name)
            if os.path.isfile(old_path) and not os.path.exists(new_path):
                os.rename(old_path, new_path)
                self.a = 0
            else:
                self.a = 0xFF
            self.l = self.a
        elif fn == 25:  # Return Current Disk
            self.a = self.current_disk
            self.l = self.current_disk
        elif fn == 26:  # Set DMA Address
            self.dma = de
            self.a = 0
        elif fn == 33:  # Read Random (CP/M 2.2: r0 at FCB+33, r1 at FCB+34, r2 at FCB+35)
            info = self.open_files.get(de)
            if info is None:
                self.a = 9  # Invalid FCB
                self.l = 9
            else:
                rec = self.r8(de + 33) | (self.r8(de + 34) << 8) | (self.r8(de + 35) << 16)
                pos = rec * 128
                if pos >= len(info["data"]):
                    self.a = 1  # Reading unwritten data
                    self.l = 1
                else:
                    chunk = info["data"][pos:pos + 128]
                    if len(chunk) < 128:
                        chunk = chunk + bytearray(128 - len(chunk))
                    for i in range(128):
                        self.w8(self.dma + i, chunk[i])
                    info["pos"] = pos
                    self.a = 0
                    self.l = 0
        elif fn == 34:  # Write Random (CP/M 2.2)
            info = self.open_files.get(de)
            if info is None:
                self.a = 9
                self.l = 9
            else:
                rec = self.r8(de + 33) | (self.r8(de + 34) << 8) | (self.r8(de + 35) << 16)
                pos = rec * 128
                chunk = bytearray(self.r8(self.dma + i) for i in range(128))
                if pos + 128 > len(info["data"]):
                    info["data"].extend(bytearray(pos + 128 - len(info["data"])))
                info["data"][pos:pos + 128] = chunk
                info["pos"] = pos
                info["dirty"] = True
                self.a = 0
                self.l = 0
        elif fn == 35:  # Compute File Size (CP/M 2.2 -> FCB+33..35 = 128B record count)
            fname = self._fcb_filename(de)
            path = self._resolve_disk_file(fname)
            recs = 0
            # Check open_files first in case dirty data isn't flushed yet
            found_open = False
            for oinfo in self.open_files.values():
                if oinfo["path"].upper() == path.upper():
                    recs = (len(oinfo["data"]) + 127) // 128
                    found_open = True
                    break
            if not found_open and os.path.isfile(path):
                recs = (os.path.getsize(path) + 127) // 128
            self.w8(de + 33, recs & 0xFF)
            self.w8(de + 34, (recs >> 8) & 0xFF)
            self.w8(de + 35, (recs >> 16) & 0xFF)
            self.a = 0
            self.l = 0
        else:
            self.a = 0
            self.l = 0

    def _emit_search_entry(self):
        if self.search_idx >= len(self.search_results):
            self.a = 0xFF
            self.l = 0xFF
            return
        fname = self.search_results[self.search_idx]
        self.search_idx += 1
        if '.' in fname:
            name, ext = fname.split('.', 1)
        else:
            name, ext = fname, ""
        name = name[:8].ljust(8)
        ext = ext[:3].ljust(3)
        for i in range(32):
            self.w8(self.dma + i, 0)
        for i, ch in enumerate(name):
            self.w8(self.dma + 1 + i, ord(ch))
        for i, ch in enumerate(ext):
            self.w8(self.dma + 9 + i, ord(ch))
        self.a = 0
        self.l = 0

    def step(self):
        # Check CP/M traps
        if self.pc == 0x0000:
            self.exited = True
            return
        if self.pc == self.tpa_top:
            self._bdos_call()
            self.pc = self._pop16()
            return

        op = self.r8(self.pc)
        self.pc = (self.pc + 1) & 0xFFFF
        self.steps += 1
        self.cycles += 5

        # MOV r1, r2 (0x40..0x7F, excluding 0x76 HLT)
        if 0x40 <= op <= 0x7F:
            if op == 0x76:
                self.halted = True
                return
            dst = (op >> 3) & 7
            src = op & 7
            self._set_reg(dst, self._get_reg(src))
            return

        # ALU A, r (0x80..0xBF)
        if 0x80 <= op <= 0xBF:
            alu = (op >> 3) & 7
            v = self._get_reg(op & 7)
            if alu == 0: self._add(v, 0)
            elif alu == 1: self._add(v, self.flag_cy)
            elif alu == 2: self._sub(v, 0, True)
            elif alu == 3: self._sub(v, self.flag_cy, True)
            elif alu == 4:
                self.flag_ac = 1 if ((self.a | v) & 0x08) else 0
                self.a &= v
                self.flag_cy = 0
                self._set_szp(self.a)
            elif alu == 5:
                self.a ^= v
                self.flag_cy = 0
                self.flag_ac = 0
                self._set_szp(self.a)
            elif alu == 6:
                self.a |= v
                self.flag_cy = 0
                self.flag_ac = 0
                self._set_szp(self.a)
            elif alu == 7:
                self._sub(v, 0, False)
            return

        # Remaining opcodes
        if op == 0x00 or op in (0x08, 0x10, 0x18, 0x20, 0x28, 0x30, 0x38):
            return
        elif op in (0x01, 0x11, 0x21, 0x31):  # LXI
            lo = self.r8(self.pc); hi = self.r8(self.pc + 1); self.pc = (self.pc + 2) & 0xFFFF
            if op == 0x01: self.b, self.c = hi, lo
            elif op == 0x11: self.d, self.e = hi, lo
            elif op == 0x21: self.h, self.l = hi, lo
            else: self.sp = (hi << 8) | lo
        elif op == 0x02:  # STAX B
            self.w8((self.b << 8) | self.c, self.a)
        elif op == 0x12:  # STAX D
            self.w8((self.d << 8) | self.e, self.a)
        elif op == 0x0A:  # LDAX B
            self.a = self.r8((self.b << 8) | self.c)
        elif op == 0x1A:  # LDAX D
            self.a = self.r8((self.d << 8) | self.e)
        elif op == 0x22:  # SHLD
            addr = self.r16(self.pc); self.pc = (self.pc + 2) & 0xFFFF
            self.w8(addr, self.l); self.w8(addr + 1, self.h)
        elif op == 0x2A:  # LHLD
            addr = self.r16(self.pc); self.pc = (self.pc + 2) & 0xFFFF
            self.l = self.r8(addr); self.h = self.r8(addr + 1)
        elif op == 0x32:  # STA
            addr = self.r16(self.pc); self.pc = (self.pc + 2) & 0xFFFF
            self.w8(addr, self.a)
        elif op == 0x3A:  # LDA
            addr = self.r16(self.pc); self.pc = (self.pc + 2) & 0xFFFF
            self.a = self.r8(addr)
        elif op in (0x03, 0x13, 0x23, 0x33):  # INX
            if op == 0x03:
                v = (((self.b << 8) | self.c) + 1) & 0xFFFF; self.b, self.c = v >> 8, v & 0xFF
            elif op == 0x13:
                v = (((self.d << 8) | self.e) + 1) & 0xFFFF; self.d, self.e = v >> 8, v & 0xFF
            elif op == 0x23:
                v = (((self.h << 8) | self.l) + 1) & 0xFFFF; self.h, self.l = v >> 8, v & 0xFF
            else:
                self.sp = (self.sp + 1) & 0xFFFF
        elif op in (0x0B, 0x1B, 0x2B, 0x3B):  # DCX
            if op == 0x0B:
                v = (((self.b << 8) | self.c) - 1) & 0xFFFF; self.b, self.c = v >> 8, v & 0xFF
            elif op == 0x1B:
                v = (((self.d << 8) | self.e) - 1) & 0xFFFF; self.d, self.e = v >> 8, v & 0xFF
            elif op == 0x2B:
                v = (((self.h << 8) | self.l) - 1) & 0xFFFF; self.h, self.l = v >> 8, v & 0xFF
            else:
                self.sp = (self.sp - 1) & 0xFFFF
        elif op in (0x09, 0x19, 0x29, 0x39):  # DAD
            hl = (self.h << 8) | self.l
            if op == 0x09: rhs = (self.b << 8) | self.c
            elif op == 0x19: rhs = (self.d << 8) | self.e
            elif op == 0x29: rhs = hl
            else: rhs = self.sp
            res = hl + rhs
            self.flag_cy = 1 if res > 0xFFFF else 0
            self.h = (res >> 8) & 0xFF
            self.l = res & 0xFF
        elif (op & 0xC7) == 0x04:  # INR
            r = (op >> 3) & 7
            v = self._get_reg(r)
            self.flag_ac = 1 if (v & 0x0F) == 0x0F else 0
            v = (v + 1) & 0xFF
            self._set_reg(r, v)
            self._set_szp(v)
        elif (op & 0xC7) == 0x05:  # DCR
            r = (op >> 3) & 7
            v = self._get_reg(r)
            self.flag_ac = 0 if (v & 0x0F) == 0 else 1
            v = (v - 1) & 0xFF
            self._set_reg(r, v)
            self._set_szp(v)
        elif (op & 0xC7) == 0x06:  # MVI
            r = (op >> 3) & 7
            v = self.r8(self.pc); self.pc = (self.pc + 1) & 0xFFFF
            self._set_reg(r, v)
        elif op == 0x07:  # RLC
            c = (self.a >> 7) & 1
            self.a = ((self.a << 1) | c) & 0xFF
            self.flag_cy = c
        elif op == 0x0F:  # RRC
            c = self.a & 1
            self.a = ((self.a >> 1) | (c << 7)) & 0xFF
            self.flag_cy = c
        elif op == 0x17:  # RAL
            c = (self.a >> 7) & 1
            self.a = ((self.a << 1) | self.flag_cy) & 0xFF
            self.flag_cy = c
        elif op == 0x1F:  # RAR
            c = self.a & 1
            self.a = ((self.a >> 1) | (self.flag_cy << 7)) & 0xFF
            self.flag_cy = c
        elif op == 0x27:  # DAA
            add = 0
            cy = self.flag_cy
            if (self.a & 0x0F) > 9 or self.flag_ac:
                add |= 0x06
            if (self.a >> 4) > 9 or self.flag_cy or ((self.a >> 4) >= 9 and (self.a & 0x0F) > 9):
                add |= 0x60
                cy = 1
            self._add(add, 0)
            self.flag_cy = cy
        elif op == 0x2F:  # CMA
            self.a = (~self.a) & 0xFF
        elif op == 0x37:  # STC
            self.flag_cy = 1
        elif op == 0x3F:  # CMC
            self.flag_cy ^= 1
        elif op == 0xC6:  # ADI
            v = self.r8(self.pc); self.pc = (self.pc + 1) & 0xFFFF
            self._add(v, 0)
        elif op == 0xCE:  # ACI
            v = self.r8(self.pc); self.pc = (self.pc + 1) & 0xFFFF
            self._add(v, self.flag_cy)
        elif op == 0xD6:  # SUI
            v = self.r8(self.pc); self.pc = (self.pc + 1) & 0xFFFF
            self._sub(v, 0, True)
        elif op == 0xDE:  # SBI
            v = self.r8(self.pc); self.pc = (self.pc + 1) & 0xFFFF
            self._sub(v, self.flag_cy, True)
        elif op == 0xE6:  # ANI
            v = self.r8(self.pc); self.pc = (self.pc + 1) & 0xFFFF
            self.flag_ac = 1 if ((self.a | v) & 0x08) else 0
            self.a &= v; self.flag_cy = 0; self._set_szp(self.a)
        elif op == 0xEE:  # XRI
            v = self.r8(self.pc); self.pc = (self.pc + 1) & 0xFFFF
            self.a ^= v; self.flag_cy = 0; self.flag_ac = 0; self._set_szp(self.a)
        elif op == 0xF6:  # ORI
            v = self.r8(self.pc); self.pc = (self.pc + 1) & 0xFFFF
            self.a |= v; self.flag_cy = 0; self.flag_ac = 0; self._set_szp(self.a)
        elif op == 0xFE:  # CPI
            v = self.r8(self.pc); self.pc = (self.pc + 1) & 0xFFFF
            self._sub(v, 0, False)
        elif op == 0xD3:  # OUT
            port = self.r8(self.pc); self.pc = (self.pc + 1) & 0xFFFF
            self._out_port(port, self.a)
        elif op == 0xDB:  # IN
            port = self.r8(self.pc); self.pc = (self.pc + 1) & 0xFFFF
            self.a = self._in_port(port)
        elif op in (0xC5, 0xD5, 0xE5, 0xF5):  # PUSH
            if op == 0xC5: self._push16((self.b << 8) | self.c)
            elif op == 0xD5: self._push16((self.d << 8) | self.e)
            elif op == 0xE5: self._push16((self.h << 8) | self.l)
            else: self._push16((self.a << 8) | self._get_f())
        elif op in (0xC1, 0xD1, 0xE1, 0xF1):  # POP
            v = self._pop16()
            if op == 0xC1: self.b, self.c = v >> 8, v & 0xFF
            elif op == 0xD1: self.d, self.e = v >> 8, v & 0xFF
            elif op == 0xE1: self.h, self.l = v >> 8, v & 0xFF
            else: self.a = v >> 8; self._set_f(v & 0xFF)
        elif op == 0xE3:  # XTHL
            lo = self.r8(self.sp); hi = self.r8(self.sp + 1)
            self.w8(self.sp, self.l); self.w8(self.sp + 1, self.h)
            self.h, self.l = hi, lo
        elif op == 0xEB:  # XCHG
            self.d, self.h = self.h, self.d
            self.e, self.l = self.l, self.e
        elif op == 0xE9:  # PCHL
            self.pc = (self.h << 8) | self.l
        elif op == 0xF9:  # SPHL
            self.sp = (self.h << 8) | self.l
        elif op in (0xF3, 0xFB):  # DI / EI
            pass
        elif op == 0xC3 or op == 0xCB:  # JMP
            self.pc = self.r16(self.pc)
        elif op == 0xCD or op in (0xDD, 0xED, 0xFD):  # CALL
            addr = self.r16(self.pc); self.pc = (self.pc + 2) & 0xFFFF
            self._push16(self.pc)
            self.pc = addr
        elif op == 0xC9 or op == 0xD9:  # RET
            self.pc = self._pop16()
        elif (op & 0xC7) == 0xC2:  # Jcc
            addr = self.r16(self.pc); self.pc = (self.pc + 2) & 0xFFFF
            if self._check_cc((op >> 3) & 7):
                self.pc = addr
        elif (op & 0xC7) == 0xC4:  # Ccc
            addr = self.r16(self.pc); self.pc = (self.pc + 2) & 0xFFFF
            if self._check_cc((op >> 3) & 7):
                self._push16(self.pc)
                self.pc = addr
        elif (op & 0xC7) == 0xC0:  # Rcc
            if self._check_cc((op >> 3) & 7):
                self.pc = self._pop16()
        elif (op & 0xC7) == 0xC7:  # RST n
            self._push16(self.pc)
            self.pc = op & 0x38
        else:
            raise RuntimeError(f"Unhandled opcode {op:02X}H at {(self.pc - 1) & 0xFFFF:04X}H")

    def _check_cc(self, cc: int) -> bool:
        if cc == 0: return self.flag_z == 0   # NZ
        if cc == 1: return self.flag_z == 1   # Z
        if cc == 2: return self.flag_cy == 0  # NC
        if cc == 3: return self.flag_cy == 1  # C
        if cc == 4: return self.flag_p == 0   # PO
        if cc == 5: return self.flag_p == 1   # PE
        if cc == 6: return self.flag_s == 0   # P
        return self.flag_s == 1               # M

    def run(self, max_steps: int = 5_000_000):
        while not self.exited and not self.halted and self.steps < max_steps:
            self.step()
        # Flush any dirty open files
        for info in self.open_files.values():
            if info["dirty"]:
                with open(info["path"], "wb") as f:
                    f.write(info["data"])
                info["dirty"] = False
        if self.steps >= max_steps and not self.exited and not self.halted:
            raise TimeoutError(f"Execution exceeded {max_steps} steps at PC={self.pc:04X}H")

    def get_stdout(self) -> str:
        return self.stdout_buf.decode("latin1")

    def get_lpt(self) -> str:
        return self.lpt_buf.decode("latin1")

    def _vram_base(self) -> int:
        """Physical byte offset of active Video-CPU page (PG03=0xC000 or PG07=0x1C000)."""
        if self.ram256 and (self.ram256_port & 0x40):
            return 0x1C000
        return 0xC000

    # --- PMD-85-3 Video RAM (288x256) Inspection & Rendering ---
    def get_pixel(self, x: int, y: int):
        """Return (lit: bool, color: int 0..3) directly from physical VRAM."""
        if not (0 <= x < 288 and 0 <= y < 256):
            return False, 0
        col = x // 6
        bit = x % 6
        b = self.ram[self._vram_base() + (y << 6) + col]
        lit = bool(b & (1 << bit))
        color = (b >> 6) & 3
        return lit, color

    def save_vram_png(self, path: str, scale: int = 2):
        """Render 288x256 PMD-85-3 VRAM to a PNG file using stdlib zlib."""
        w, h = 288 * scale, 256 * scale
        vbase = self._vram_base()
        raw = bytearray()
        for y in range(256):
            row_bytes = bytearray()
            base = vbase + (y << 6)
            for col in range(48):
                b = self.ram[base + col]
                rgb = PMD_PALETTE[(b >> 6) & 3]
                for bit in range(6):
                    pix = rgb if (b & (1 << bit)) else (0, 0, 0)
                    for _ in range(scale):
                        row_bytes.extend(pix)
            for _ in range(scale):
                raw.append(0)  # PNG filter type 0
                raw.extend(row_bytes)

        def chunk(tag: bytes, data: bytes) -> bytes:
            return (
                struct.pack(">I", len(data))
                + tag
                + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
            )

        ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
        png = (
            b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", ihdr)
            + chunk(b"IDAT", zlib.compress(bytes(raw), level=6))
            + chunk(b"IEND", b"")
        )
        os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
        with open(path, "wb") as f:
            f.write(png)


def main():
    ap = argparse.ArgumentParser(description="Run a CP/M .COM program on the PMD-85-3 / MIKROS 2.2 simulator")
    ap.add_argument("com", help="Path to .COM executable")
    ap.add_argument("args", nargs="*", help="CP/M command-line arguments")
    ap.add_argument("--disk", default=".", help="Directory mapped as CP/M drive A:")
    ap.add_argument("--stdin", default="", help="Inline stdin text (use \\n for newlines)")
    ap.add_argument("--stdin-file", help="Read stdin text from file")
    ap.add_argument("--max-steps", type=int, default=20_000_000, help="Max CPU instructions")
    ap.add_argument("--vram-png", help="Save PMD-85-3 288x256 VRAM screenshot as PNG")
    ap.add_argument("--stats", action="store_true", help="Print instruction count and stats to stderr")
    ap.add_argument("--ram256", action="store_true", help="Enable PMD 85-3 256 kB RAM expansion (port 6DH)")
    args = ap.parse_args()

    stdin_text = args.stdin.encode("utf-8").decode("unicode_escape")
    if args.stdin_file:
        with open(args.stdin_file, "r", encoding="latin1") as f:
            stdin_text = f.read()

    sim = PMD85Simulator(disk_dir=args.disk, stdin_text=stdin_text, ram256=args.ram256)
    with open(args.com, "rb") as f:
        sim.load_com(f.read(), " ".join(args.args))

    sim.run(max_steps=args.max_steps)
    sys.stdout.write(sim.get_stdout())
    if args.vram_png:
        sim.save_vram_png(args.vram_png)
    if args.stats:
        print(
            f"\n[PMD85-SIM] steps={sim.steps} speaker_toggles={sim.speaker_toggles} pc={sim.pc:04X}H",
            file=sys.stderr,
        )


if __name__ == "__main__":
    main()
