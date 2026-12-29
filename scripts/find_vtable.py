#!/usr/bin/env python3
"""
find_vtable.py — Scan a raw kernelcache/firmware image for chained-fixup pointers
targeting a given function VA (arm64e auth-rebase: low32 + base).
Usage: python3 find_vtable.py <image> <target_va_hex> [base_hex ...]
"""
import struct
import sys

DEFAULT_BASES = [0xfffffff007004000, 0xfffffff00700c000]

def main():
    if len(sys.argv) < 3:
        print("usage: find_vtable.py <image> <target_va_hex> [base_hex ...]")
        sys.exit(1)

    path = sys.argv[1]
    target = int(sys.argv[2], 16)
    bases = [int(x, 16) for x in sys.argv[3:]] or DEFAULT_BASES

    data = open(path, "rb").read()

    cands = set()
    for b in bases:
        cands.add((target - b) & 0xffffffff)
        cands.add((target - b) & ((1 << 43) - 1))
    cands.add(target & 0xffffffff)

    print("candidate offsets:", [hex(c) for c in cands])

    hits = []
    for off in range(0, len(data) - 8, 4):
        v = struct.unpack_from("<Q", data, off)[0]
        if (v & 0xffffffff) in cands or (v & ((1 << 43) - 1)) in cands:
            hits.append((off, v))

    for off, v in hits[:200]:
        low = v & 0xffffffff
        print(f"fileoff={hex(off)} raw={hex(v)} low32={hex(low)} low43={hex(v & ((1<<43)-1))}")
    print("total", len(hits))

if __name__ == "__main__":
    main()