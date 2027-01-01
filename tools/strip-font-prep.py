"""Take the 'prep' table out of the dashboard's typefaces.

    python tools/strip-font-prep.py ui/relationships/typefaces/*.ttf

Inter and Fraunces come with a seven-byte 'prep' program (it only says how
smoothing should behave; neither font has any real hinting). With it there,
Ultralight's default hinting mode, which Prisma UI's text shows, spaces letters
by widths of the wrong size: wide, uneven gaps in Inter, squashed names in
Fraunces. Magelight is not affected. Without the table every mode is right.
Run it again whenever a typeface is replaced or copied from Kinship. The
fonts' licence (OFL, no reserved names) allows the change.
"""
import struct
import sys


def checksum(data):
    data += b"\0" * (-len(data) % 4)
    return sum(struct.unpack(">%dI" % (len(data) // 4), data)) & 0xFFFFFFFF


def strip(path):
    raw = open(path, "rb").read()
    tables = {}
    for i in range(struct.unpack(">H", raw[4:6])[0]):
        tag, _, offset, length = struct.unpack(">4sIII", raw[12 + 16 * i:28 + 16 * i])
        tables[tag] = raw[offset:offset + length]
    if b"fpgm" in tables:
        sys.exit(f"{path}: has real hinting (fpgm), which needs its prep. Left alone.")
    if tables.pop(b"prep", None) is None:
        print(f"{path}: no prep table, nothing to do")
        return
    tables[b"head"] = tables[b"head"][:8] + b"\0" * 4 + tables[b"head"][12:]

    count, power = len(tables), 1
    while power * 2 <= count:
        power *= 2
    header = raw[:4] + struct.pack(">HHHH", count, power * 16, power.bit_length() - 1, (count - power) * 16)
    directory, body, head_at = b"", b"", 0
    for tag in sorted(tables):
        data, at = tables[tag], 12 + 16 * count + len(body)
        head_at = at if tag == b"head" else head_at
        directory += struct.pack(">4sIII", tag, checksum(data), at, len(data))
        body += data + b"\0" * (-len(data) % 4)
    font = header + directory + body
    adjust = (0xB1B0AFBA - checksum(font)) & 0xFFFFFFFF
    font = font[:head_at + 8] + struct.pack(">I", adjust) + font[head_at + 12:]
    open(path, "wb").write(font)
    print(f"{path}: prep removed")


for name in sys.argv[1:]:
    strip(name)
