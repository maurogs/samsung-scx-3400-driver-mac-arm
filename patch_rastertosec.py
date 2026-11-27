#!/usr/bin/env python3
"""Parchea el filtro rastertosec de Samsung UPD 3.93 (x86_64) para que funcione en Apple Silicon (Rosetta).

Bug: DoPageProcessCMS() llama a GeneratePJL() sin el 6.º argumento (copies = argv[4]),
asi que GeneratePJL lee basura del registro r9. En Intel era casualmente no nulo; bajo
Rosetta vale 0 y el filtro muere en atoi(NULL).
Arreglo: la llamada salta a un trampolin en padding no usado: mov r9,[rbp+0x10] ; jmp GeneratePJL.
Uso: patch_rastertosec.py <rastertosec_original> <salida>
"""
import struct, subprocess, sys, tempfile, os

src, dst = sys.argv[1], sys.argv[2]
tmp = tempfile.mktemp()
subprocess.run(["lipo", src, "-thin", "x86_64", "-output", tmp], check=True)
b = bytearray(open(tmp, "rb").read()); os.unlink(tmp)

def put(off, new, old):
    if b[off:off + len(old)] != old:
        sys.exit(f"Bytes inesperados en {off:#x}: {b[off:off+len(old)].hex()} (version de driver distinta?)")
    b[off:off + len(new)] = new

CALL, CAVE, GENPJL = 0x11fa3, 0x1b402, 0xdd70
put(CALL, bytes.fromhex("6690") + b"\xe8" + struct.pack("<i", CAVE - (CALL + 7)), bytes.fromhex("31c0e8c6bdffff"))
put(CAVE, bytes.fromhex("4c8b4d10") + b"\xe9" + struct.pack("<i", GENPJL - (CAVE + 9)), bytes.fromhex("0f1f80000000000f1f"))
open(dst, "wb").write(b); os.chmod(dst, 0o755)
subprocess.run(["codesign", "-f", "-s", "-", dst], check=True)
print("OK:", dst)
