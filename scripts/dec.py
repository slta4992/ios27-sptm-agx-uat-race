#!/usr/bin/env python3
"""
dec.py — Decompress an Apple IM4P (LZFSE) payload to raw Mach-O.
Usage: python3 dec.py input.im4p output.raw
Requires: macOS libcompression.dylib
Author: derived from public ios27-SPTM research; keep attribution if reused.
"""
import ctypes
import sys

SZ = ctypes.c_size_t
lib = ctypes.CDLL("/usr/lib/libcompression.dylib")
lib.compression_decode_buffer.restype = SZ
lib.compression_decode_buffer.argtypes = [
    ctypes.c_void_p, SZ, ctypes.c_void_p, SZ, ctypes.c_void_p, ctypes.c_int
]

def decode(data, algo=0x801, cap=256 << 20):
    src = ctypes.create_string_buffer(bytes(data), len(data))
    out = ctypes.create_string_buffer(cap)
    n = lib.compression_decode_buffer(out, cap, src, len(data), None, algo)
    if not n:
        raise RuntimeError("decode failed")
    return out.raw[:n]

def unwrap_im4p(path):
    d = open(path, "rb").read()
    start = d.find(b"bvx2")
    if start < 0:
        raise RuntimeError("no bvx2 stream")
    end = d.find(b"bvx$", start)
    return d[start:(end + 4) if end > 0 else len(d)]

if __name__ == "__main__":
    if len(sys.argv) != 3:
        print("usage: dec.py input.im4p output.raw", file=sys.stderr)
        sys.exit(1)
    out = decode(unwrap_im4p(sys.argv[1]))
    open(sys.argv[2], "wb").write(out)
    print(f"{sys.argv[1]} -> {sys.argv[2]} ({len(out)} bytes)")