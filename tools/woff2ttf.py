"""Unpacks a WOFF 1 font into a plain TrueType file: python3 woff2ttf.py IN OUT"""
import struct, sys, zlib

data = open(sys.argv[1], "rb").read()
signature, flavor, _, count = struct.unpack(">4sIIH", data[:14])
assert signature == b"wOFF", "not a WOFF 1 font"
tables = []
for i in range(count):
    tag, offset, comp, orig, checksum = struct.unpack(">4sIIII", data[44 + 20 * i:64 + 20 * i])
    raw = data[offset:offset + comp]
    tables.append((tag, checksum, zlib.decompress(raw) if comp < orig else raw))

power = 1 << (count.bit_length() - 1)
out = bytearray(struct.pack(">IHHHH", flavor, count, power * 16, power.bit_length() - 1, count * 16 - power * 16))
offset = 12 + 16 * count
for tag, checksum, body in tables:
    out += struct.pack(">4sIII", tag, checksum, offset, len(body))
    offset += (len(body) + 3) & ~3
for _, _, body in tables:
    out += body + b"\0" * (-len(body) % 4)
open(sys.argv[2], "wb").write(out)
