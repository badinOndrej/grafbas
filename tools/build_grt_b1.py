#!/usr/bin/env python3
"""
Two-pass builder for GRT.BIN with built-in PRL delta self-relocator for the
PMD 85-3 256 kB RAM expansion (PG04 @ C000H).

1. Pass 1: Assembles grt_main.asm with placeholder Bank-1 includes to obtain
   exact GRT_RES symbol addresses and GRT_B1_BASE.
2. Pass 2: Exports GRT_RES symbols -> build/grt_res_equ.inc, assembles
   src/runtime/grt_bank1.asm at BOTH ORG GRT_B1_BASE and ORG 0C000H, diffs
   their bytes to produce a compact delta-encoded relocation table, verifies
   bit-for-bit relocation equivalence, and emits build/grt_b1_addrs.inc +
   build/grt_b1_blob.inc.
3. Pass 3: Re-assembles src/runtime/grt_main.asm -> build/GRT.BIN + build/GRT.sym.
"""

import json
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASM = [sys.executable, os.path.join(ROOT, "tools", "asm8080.py")]
BUILD = os.path.join(ROOT, "build")

# Exact list of Bank-1 entry points stubbed in GRT_RES (must match grt_main.asm!)
BANK1_STUBS = [
    # float32.asm
    "RT_ITOF", "RT_FTOI", "RT_FADD", "RT_FSUB", "RT_FMUL", "RT_FDIV",
    "RT_FCMP", "RT_FFLOOR", "RT_FFIX", "RT_ATOF",
    # float32_fmt.asm
    "RT_FTOA",
    # math32.asm
    "RT_FSQR", "RT_FSIN", "RT_FCOS", "RT_FTAN", "RT_FATN", "RT_FLOG",
    "RT_FEXP", "RT_FPOW", "RT_FRND",
    # fileio.asm
    "RT_FIO_INIT", "RT_FIO_OPEN", "RT_FIO_CLOSE", "RT_FIO_CLOSE_ALL",
    "RT_FIO_SET_OUT", "RT_FIO_END_OUT", "RT_FIO_PREP_IN", "RT_FIO_INPUT_NUM",
    "RT_FIO_INPUT_STR", "RT_FIO_LINE_INPUT", "RT_FIO_INPUT_S", "RT_FIO_EOF",
    "RT_FIO_LOC", "RT_FIO_LOF", "RT_FIO_FIELD_START", "RT_FIO_FIELD_BIND",
    "RT_FIO_GET", "RT_FIO_PUT", "RT_FIO_KILL", "RT_FIO_OUT_CH", "RT_FIO_GET_COL",
    # using.asm
    "RT_USING_INIT", "RT_USING_SCAN", "RT_USING_NUM", "RT_USING_STR", "RT_USING_FLUSH",
]

BANK1_FILES = [
    "src/common/float32.asm",
    "src/common/float32_fmt.asm",
    "src/common/math32.asm",
    "src/common/fileio.asm",
    "src/common/using.asm",
]


def run_asm(src, inc_dirs, out_bin, out_sym):
    cmd = ASM + [src]
    for d in inc_dirs:
        cmd += ["-I", d]
    cmd += ["-o", out_bin, "--sym", out_sym]
    res = subprocess.run(cmd, cwd=ROOT, check=True)
    return res


def collect_bank1_defs():
    defs = set()
    for rel in BANK1_FILES:
        with open(os.path.join(ROOT, rel), "r", encoding="utf-8") as f:
            for line in f:
                code = line.split(";", 1)[0]
                m = re.match(r"^\s*([A-Z_][A-Z0-9_]*)\s*(?::|\bEQU\b)", code)
                if m:
                    defs.add(m.group(1))
    return defs


def write_placeholders():
    os.makedirs(BUILD, exist_ok=True)
    with open(os.path.join(BUILD, "grt_b1_addrs.inc"), "w", encoding="utf-8") as f:
        f.write("; Pass-1 placeholder Bank-1 target addresses\n")
        for name in BANK1_STUBS:
            f.write(f"B1_64K_{name:<22} EQU 00000H\n")
            f.write(f"B1_PG04_{name:<21} EQU 0C000H\n")
    with open(os.path.join(BUILD, "grt_b1_blob.inc"), "w", encoding="utf-8") as f:
        f.write("; Pass-1 placeholder Bank-1 blob\n")
        f.write("GRT_B1_BASE:\n")
        f.write("GRT_B1_END:\n")
        f.write("GRT_RELOC_TBL:\n    DB 0\n")


def compute_reloc_deltas(bin_64k: bytes, bin_pg04: bytes, base_64k: int, base_pg04: int = 0xC000):
    assert len(bin_64k) == len(bin_pg04), f"Length mismatch: {len(bin_64k)} vs {len(bin_pg04)}"
    delta = (base_pg04 - base_64k) & 0xFFFF
    n = len(bin_64k)
    offsets = []
    i = 0
    while i < n:
        if bin_64k[i] != bin_pg04[i]:
            # Relocation must be a 16-bit little-endian word starting at i (or i-1 if low byte matched!)
            if i + 1 < n:
                w64 = bin_64k[i] | (bin_64k[i + 1] << 8)
                w04 = bin_pg04[i] | (bin_pg04[i + 1] << 8)
                if ((w64 + delta) & 0xFFFF) == w04:
                    offsets.append(i)
                    i += 2
                    continue
            if i >= 1:
                w64 = bin_64k[i - 1] | (bin_64k[i] << 8)
                w04 = bin_pg04[i - 1] | (bin_pg04[i] << 8)
                if ((w64 + delta) & 0xFFFF) == w04 and (not offsets or offsets[-1] != i - 1):
                    offsets.append(i - 1)
                    i += 1
                    continue
            raise RuntimeError(f"Non-relocatable byte diff at offset 0x{i:04X}: 64k={bin_64k[i]:02X} pg04={bin_pg04[i]:02X}")
        i += 1

    # Encode offsets as delta stream (initial cursor = -1 so delta=1 -> offset 0)
    stream = []
    cur = -1
    for off in offsets:
        gap = off - cur
        assert gap >= 1, f"Non-increasing reloc offset {off} <= {cur}"
        while gap >= 255:
            stream.append(255)
            cur += 254
            gap = off - cur
        stream.append(gap)
        cur = off
    stream.append(0)

    # Self-verify bit-for-bit reconstruction!
    sim = bytearray(bin_64k)
    pos = -1
    for b in stream:
        if b == 0:
            break
        if b == 255:
            pos += 254
            continue
        pos += b
        w = (sim[pos] | (sim[pos + 1] << 8)) + delta
        sim[pos] = w & 0xFF
        sim[pos + 1] = (w >> 8) & 0xFF
    assert bytes(sim) == bin_pg04, "Relocation table failed bit-for-bit verification!"
    return offsets, bytes(stream)


def main():
    # Pass 1: assemble grt_main.asm with placeholders -> find exact GRT_B1_BASE & GRT_RES symbols
    write_placeholders()
    grt_bin = os.path.join(BUILD, "GRT.BIN")
    grt_sym = os.path.join(BUILD, "GRT.sym")
    run_asm("src/runtime/grt_main.asm", ["src/common", "build"], grt_bin, grt_sym)

    meta = json.load(open(grt_sym, "r", encoding="utf-8"))
    syms = meta["symbols"]
    b1_base = syms["GRT_B1_BASE"]

    # Export GRT_RES symbols (< GRT_B1_BASE, excluding Bank-1 defined symbols & placeholders)
    b1_defs = collect_bank1_defs()
    skip_exact = set(BANK1_STUBS) | b1_defs | {"GRT_B1_BASE", "GRT_B1_END", "GRT_RELOC_TBL", "RT_END_MARKER"}
    with open(os.path.join(BUILD, "grt_res_equ.inc"), "w", encoding="utf-8") as f:
        f.write("; Auto-generated GRT_RES symbols for grt_bank1.asm\n")
        for name in sorted(syms):
            if "." in name or name in skip_exact:
                continue
            if name.startswith("B1_64K_") or name.startswith("B1_PG04_"):
                continue
            val = syms[name] & 0xFFFF
            if val >= b1_base:
                continue
            f.write(f"{name:<24} EQU 0{val:04X}H\n")

    # Pass 2a: assemble grt_bank1.asm at ORG GRT_B1_BASE
    with open(os.path.join(BUILD, "grt_b1_org.inc"), "w", encoding="utf-8") as f:
        f.write(f"        ORG 0{b1_base:04X}H\n")
    b1_64k_bin = os.path.join(BUILD, "grt_b1_64k.bin")
    b1_64k_sym = os.path.join(BUILD, "grt_b1_64k.sym")
    run_asm("src/runtime/grt_bank1.asm", ["src/common", "build"], b1_64k_bin, b1_64k_sym)

    # Pass 2b: assemble grt_bank1.asm at ORG 0C000H
    with open(os.path.join(BUILD, "grt_b1_org.inc"), "w", encoding="utf-8") as f:
        f.write("        ORG 0C000H\n")
    b1_pg04_bin = os.path.join(BUILD, "grt_b1_pg04.bin")
    b1_pg04_sym = os.path.join(BUILD, "grt_b1_pg04.sym")
    run_asm("src/runtime/grt_bank1.asm", ["src/common", "build"], b1_pg04_bin, b1_pg04_sym)

    data_64k = open(b1_64k_bin, "rb").read()
    data_pg04 = open(b1_pg04_bin, "rb").read()
    assert len(data_64k) <= 16384, f"GRT Bank 1 exceeds 16 kB: {len(data_64k)}"

    offsets, reloc_bytes = compute_reloc_deltas(data_64k, data_pg04, b1_base, 0xC000)

    sym_64k = json.load(open(b1_64k_sym, "r", encoding="utf-8"))["symbols"]
    sym_pg04 = json.load(open(b1_pg04_sym, "r", encoding="utf-8"))["symbols"]

    # Emit real grt_b1_addrs.inc
    with open(os.path.join(BUILD, "grt_b1_addrs.inc"), "w", encoding="utf-8") as f:
        f.write(f"; Auto-generated Bank-1 entry points (64kB={b1_base:04X}H, PG04=C000H)\n")
        for name in BANK1_STUBS:
            a64 = sym_64k[name] & 0xFFFF
            a04 = sym_pg04[name] & 0xFFFF
            f.write(f"B1_64K_{name:<22} EQU 0{a64:04X}H\n")
            f.write(f"B1_PG04_{name:<21} EQU 0{a04:04X}H\n")

    # Emit real grt_b1_blob.inc (64kB Bank-1 binary + compact delta reloc table)
    with open(os.path.join(BUILD, "grt_b1_blob.inc"), "w", encoding="utf-8") as f:
        f.write(f"; Auto-generated GRT Bank-1 blob ({len(data_64k)} B) + PRL reloc ({len(reloc_bytes)} B, {len(offsets)} fixups)\n")
        f.write("GRT_B1_BASE:\n")
        for i in range(0, len(data_64k), 16):
            vals = ",".join(f"0{b:02X}H" for b in data_64k[i:i + 16])
            f.write(f"    DB {vals}\n")
        f.write("GRT_B1_END:\n")
        f.write("GRT_RELOC_TBL:\n")
        for i in range(0, len(reloc_bytes), 16):
            vals = ",".join(f"0{b:02X}H" for b in reloc_bytes[i:i + 16])
            f.write(f"    DB {vals}\n")

    # Pass 3: final GRT.BIN assembly & verify GRT_B1_BASE remained invariant!
    run_asm("src/runtime/grt_main.asm", ["src/common", "build"], grt_bin, grt_sym)
    final_meta = json.load(open(grt_sym, "r", encoding="utf-8"))
    assert final_meta["symbols"]["GRT_B1_BASE"] == b1_base, "GRT_B1_BASE shifted between Pass 1 and Pass 3!"

    # Clean intermediate files
    for tmp in (b1_64k_bin, b1_64k_sym, b1_pg04_bin, b1_pg04_sym):
        if os.path.exists(tmp):
            os.remove(tmp)

    reclaimed = final_meta["symbols"]["RT_END_MARKER"] - b1_base
    print(
        f"GRT Bank-1 verified bit-for-bit: {len(data_64k)} B code + {len(reloc_bytes)} B reloc "
        f"({len(offsets)} fixups) @ {b1_base:04X}H -> PG04:C000H (+{reclaimed} B LO_HEAP on 256kB!)"
    )


if __name__ == "__main__":
    main()
