#!/usr/bin/env python3
"""Renders Focus's app icon (dark squircle, tomato progress ring, bolt) to an .icns. Pure stdlib."""
import math, struct, sys, zlib

def png(size, pixels):
    raw = b"".join(b"\x00" + bytes(pixels[y * size * 4:(y + 1) * size * 4]) for y in range(size))
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)) + \
        chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")

def render(size):
    ss = 2  # supersampling
    n = size * ss
    px = bytearray(size * size * 4)
    c = n / 2
    margin = n * 0.1
    half = c - margin
    radius = half * 0.45
    ring_r, ring_w = half * 0.62, half * 0.11
    def squircle_inside(x, y):
        dx, dy = abs(x - c), abs(y - c)
        if dx > half or dy > half: return False
        cx, cy = max(dx - (half - radius), 0), max(dy - (half - radius), 0)
        return cx * cx + cy * cy <= radius * radius
    # bolt polygon in unit coords (centered)
    bolt = [(0.10, -0.42), (-0.20, 0.06), (0.0, 0.06), (-0.10, 0.42), (0.22, -0.08), (0.02, -0.08)]
    bolt = [(c + x * half * 0.9, c + y * half * 0.9) for x, y in bolt]
    def in_poly(x, y, poly):
        inside = False
        j = len(poly) - 1
        for i in range(len(poly)):
            xi, yi = poly[i]; xj, yj = poly[j]
            if (yi > y) != (yj > y) and x < (xj - xi) * (y - yi) / (yj - yi) + xi:
                inside = not inside
            j = i
        return inside
    for py in range(size):
        for px_ in range(size):
            acc = [0.0, 0.0, 0.0, 0.0]
            for sy in range(ss):
                for sx in range(ss):
                    x, y = px_ * ss + sx + 0.5, py * ss + sy + 0.5
                    if not squircle_inside(x, y):
                        continue
                    t = (y - (c - half)) / (2 * half)
                    r, g, b = 0.17 - 0.08 * t, 0.17 - 0.08 * t, 0.19 - 0.08 * t
                    d = math.hypot(x - c, y - c)
                    ang = (math.atan2(x - c, -(y - c)) + 2 * math.pi) % (2 * math.pi)
                    if abs(d - ring_r) <= ring_w / 2:
                        if ang <= 2 * math.pi * 0.72:
                            r, g, b = 1.0, 0.37 + 0.1 * (ang / 6.28), 0.27
                        else:
                            r, g, b = 0.32, 0.32, 0.34
                    elif in_poly(x, y, bolt):
                        r, g, b = 1.0, 1.0, 1.0
                    acc[0] += r; acc[1] += g; acc[2] += b; acc[3] += 1
            k = ss * ss
            i = (py * size + px_) * 4
            a = acc[3] / k
            if a > 0:
                px[i] = int(min(1, acc[0] / acc[3]) * 255)
                px[i + 1] = int(min(1, acc[1] / acc[3]) * 255)
                px[i + 2] = int(min(1, acc[2] / acc[3]) * 255)
            px[i + 3] = int(a * 255)
    return png(size, px)

def main(out):
    entries = [(b"ic07", 128), (b"ic08", 256), (b"ic09", 512), (b"ic10", 1024)]
    body = b""
    for tag, size in entries:
        data = render(size)
        body += tag + struct.pack(">I", len(data) + 8) + data
    with open(out, "wb") as f:
        f.write(b"icns" + struct.pack(">I", len(body) + 8) + body)

if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "Resources/AppIcon.icns")
