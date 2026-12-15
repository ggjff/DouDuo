#!/usr/bin/env python3
"""生成浅色版 App 图标：白底黑音符，保留青/红偏移。

深色版就是仓库里的 icon-1024.png（黑底白音符）。
浅色版由它像素级换色生成：低饱和像素（黑底/白音符）反相并拉满
黑白，高饱和的青/红偏移原样保留。只用标准库，CI 上 xcodegen
的 preGenCommand 调用，生成 icon-1024-light.png 供 asset catalog 用。
"""
import struct
import zlib
from pathlib import Path

ICON_DIR = (Path(__file__).resolve().parent.parent
            / "DouDuo/Assets.xcassets/AppIcon.appiconset")
SRC = ICON_DIR / "icon-1024.png"
DST = ICON_DIR / "icon-1024-light.png"


def read_png(path):
    data = path.read_bytes()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "not a PNG"
    pos = 8
    idat = b""
    width = height = bit_depth = color_type = None
    while pos < len(data):
        length = struct.unpack(">I", data[pos:pos + 4])[0]
        kind = data[pos + 4:pos + 8]
        chunk = data[pos + 8:pos + 8 + length]
        if kind == b"IHDR":
            (width, height, bit_depth, color_type,
             _comp, _filt, interlace) = struct.unpack(">IIBBBBB", chunk)
            assert bit_depth == 8 and interlace == 0, "unsupported PNG"
            assert color_type in (2, 6), "need RGB/RGBA PNG"
        elif kind == b"IDAT":
            idat += chunk
        elif kind == b"IEND":
            break
        pos += 12 + length
    channels = 3 if color_type == 2 else 4
    raw = zlib.decompress(idat)
    stride = width * channels
    rows = []
    prev = bytearray(stride)
    offset = 0
    for _ in range(height):
        filt = raw[offset]
        line = bytearray(raw[offset + 1:offset + 1 + stride])
        offset += 1 + stride
        if filt == 1:
            for i in range(channels, stride):
                line[i] = (line[i] + line[i - channels]) & 0xFF
        elif filt == 2:
            for i in range(stride):
                line[i] = (line[i] + prev[i]) & 0xFF
        elif filt == 3:
            for i in range(stride):
                left = line[i - channels] if i >= channels else 0
                line[i] = (line[i] + ((left + prev[i]) >> 1)) & 0xFF
        elif filt == 4:
            for i in range(stride):
                a = line[i - channels] if i >= channels else 0
                b = prev[i]
                c = prev[i - channels] if i >= channels else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pred = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                line[i] = (line[i] + pred) & 0xFF
        elif filt != 0:
            raise ValueError(f"unknown PNG filter {filt}")
        rows.append(bytes(line))
        prev = line
    return width, height, channels, rows


def write_png(path, width, height, rows):
    def chunk(kind, payload):
        return (struct.pack(">I", len(payload)) + kind + payload
                + struct.pack(">I", zlib.crc32(kind + payload) & 0xFFFFFFFF))

    raw = b"".join(b"\x00" + row for row in rows)
    png = (b"\x89PNG\r\n\x1a\n"
           + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height,
                                         8, 2, 0, 0, 0))
           + chunk(b"IDAT", zlib.compress(raw, 9))
           + chunk(b"IEND", b""))
    path.write_bytes(png)


def main():
    width, height, channels, rows = read_png(SRC)
    out_rows = []
    for row in rows:
        out = bytearray(width * 3)
        for x in range(width):
            i = x * channels
            r, g, b = row[i], row[i + 1], row[i + 2]
            if max(r, g, b) - min(r, g, b) < 40:
                gray = 255 - (r + g + b) // 3
                if gray > 200:
                    gray = 255
                elif gray < 55:
                    gray = 0
                r = g = b = gray
            j = x * 3
            out[j], out[j + 1], out[j + 2] = r, g, b
        out_rows.append(bytes(out))
    write_png(DST, width, height, out_rows)
    print(f"light icon written: {DST}")


if __name__ == "__main__":
    main()
