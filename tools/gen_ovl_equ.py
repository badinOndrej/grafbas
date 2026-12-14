#!/usr/bin/env python3
"""
Generate resident symbol EQUates (build/gbasic_res.inc) from build/GBASIC.sym
so src/interp/gbasic_ovl.asm can assemble the Bank-1 interpreter modules at
ORG 0C000H (PMD 85-3 256 kB RAM expansion PG04 overlay).
"""

import argparse
import json
import os
import re

BANK1_FILES = [
    "src/common/using.asm",
    "src/interp/tokenizer.asm",
    "src/interp/expr.asm",
    "src/interp/exec.asm",
    "src/interp/files.asm",
    "src/interp/editor.asm",
]


def collect_bank1_defined_symbols(root: str) -> set:
    defined = set()
    for rel in BANK1_FILES:
        path = os.path.join(root, rel)
        with open(path, "r", encoding="utf-8") as f:
            for line in f:
                code = line.split(";", 1)[0]
                m = re.match(r"^\s*([A-Z_][A-Z0-9_]*)\s*(?::|\bEQU\b)", code)
                if m:
                    defined.add(m.group(1))
    return defined


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sym", required=True, help="Input GBASIC.sym JSON file")
    ap.add_argument("--out", required=True, help="Output gbasic_res.inc file")
    ap.add_argument("--root", default=".", help="Project root directory")
    args = ap.parse_args()

    with open(args.sym, "r", encoding="utf-8") as f:
        meta = json.load(f)

    symbols = meta["symbols"]
    bank1_base = symbols["BANK1_BASE"]
    prog_mem = symbols["PROG_MEM"]
    bank1_syms = collect_bank1_defined_symbols(args.root)

    os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
    count = 0
    with open(args.out, "w", encoding="utf-8") as f:
        f.write("; Auto-generated resident REG0 symbol table for GBASIC.OVL (PG04 @ C000H)\n")
        f.write(f"OVL_SIG_BASE EQU 0{bank1_base:04X}H\n")
        f.write(f"OVL_SIG_PMEM EQU 0{prog_mem:04X}H\n")
        for name in sorted(symbols):
            if "." in name:
                continue
            if name in bank1_syms:
                continue
            if name in ("BANK1_BASE", "PROG_MEM", "GBASIC_START", "MSG_BANNER", "MSG_256K", "MSG_BYTES"):
                continue
            val = symbols[name] & 0xFFFF
            # Skip any symbol whose address falls inside Bank 1 or PROG_MEM
            if bank1_base <= val:
                continue
            f.write(f"{name:<24} EQU 0{val:04X}H\n")
            count += 1

    print(f"Exported {count} resident symbols (BANK1_BASE={bank1_base:04X}H, PROG_MEM={prog_mem:04X}H) -> {args.out}")


if __name__ == "__main__":
    main()
