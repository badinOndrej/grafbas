#!/usr/bin/env python3
"""
Convert an assembled 8080 runtime binary + .sym JSON into an assembly include file
for embedding the runtime library inside the native GBASC.COM compiler.
"""

import argparse
import json
import os


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bin", required=True, help="Input runtime .bin file")
    ap.add_argument("--sym", required=True, help="Input runtime .sym JSON file")
    ap.add_argument("--out-equ", required=True, help="Output EQUates .inc file")
    ap.add_argument("--out-blob", required=True, help="Output DB binary blob .inc file")
    ap.add_argument("--prefix", default="RT_", help="Symbol prefix to export")
    args = ap.parse_args()

    with open(args.bin, "rb") as f:
        data = f.read()
    with open(args.sym, "r", encoding="utf-8") as f:
        meta = json.load(f)

    origin = meta["origin"]
    symbols = meta["symbols"]

    os.makedirs(os.path.dirname(os.path.abspath(args.out_equ)), exist_ok=True)
    with open(args.out_equ, "w", encoding="utf-8") as f:
        f.write("; Auto-generated runtime symbol table\n")
        f.write(f"RT_ORIGIN EQU 0{origin:04X}H\n")
        f.write(f"RT_SIZE   EQU 0{len(data):04X}H\n")
        f.write(f"RT_END    EQU 0{(origin + len(data)):04X}H\n")
        prefixes = tuple(args.prefix.split(","))
        for name in sorted(symbols):
            if any(name.startswith(p) for p in prefixes) and "." not in name:
                val = symbols[name] & 0xFFFF
                f.write(f"R_{name:<24} EQU 0{val:04X}H\n")

    os.makedirs(os.path.dirname(os.path.abspath(args.out_blob)), exist_ok=True)
    with open(args.out_blob, "w", encoding="utf-8") as f:
        f.write("; Auto-generated embedded runtime binary blob\n")
        f.write("RT_BLOB_START:\n")
        for i in range(0, len(data), 16):
            chunk = data[i:i+16]
            vals = ",".join(f"0{b:02X}H" for b in chunk)
            f.write(f"    DB {vals}\n")
        f.write("RT_BLOB_END:\n")

    print(f"Exported runtime blob ({len(data)} bytes) and symbols -> {args.out_equ}, {args.out_blob}")


if __name__ == "__main__":
    main()
