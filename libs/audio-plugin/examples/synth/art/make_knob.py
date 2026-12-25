# Draws knob.png, the synth's cutoff knob: a filmstrip of 48 frames of 88 x 88 pixels, one under another, for a knob of
# 44 x 44 logical pixels drawn at 2x (so sharp at 200%). Frame 0 is the knob at its minimum, the last at its maximum,
# turned through 270 degrees. Python's standard library only; each pixel is 4 x 4 samples for smooth edges.
# Run: python3 -I make_knob.py  (from this folder; rewrites knob.png). The art is the synth's, under the repository's license.
import math, os, struct, zlib

FRAMES, SIZE, SUB = 48, 88, 4

def frame_pixels(t):
    angle = math.radians(-135 + 270 * t)            # clockwise from straight up
    c = SIZE / 2
    rows = []
    for y in range(SIZE):
        row = bytearray()
        for x in range(SIZE):
            acc = [0.0, 0.0, 0.0, 0.0]
            for sy in range(SUB):
                for sx in range(SUB):
                    px = x + (sx + 0.5) / SUB - c
                    py = y + (sy + 0.5) / SUB - c
                    r = math.hypot(px, py)
                    a = math.atan2(px, -py)         # clockwise from up
                    col = None
                    if 34 <= r <= 40 and -math.radians(135) <= a <= math.radians(135):
                        on = a <= angle
                        col = (79, 179, 232) if on else (58, 63, 74)          # the arc: the theme's accent and track
                    elif r <= 30:
                        shade = 0.75 + 0.25 * (-(px + py) / (30 * 1.4142))   # lit from the top left
                        col = tuple(int(v * shade) for v in (60, 65, 76))
                        # The pointer: a line from the centre towards the angle.
                        dx, dy = math.sin(angle), -math.cos(angle)
                        along = px * dx + py * dy
                        across = abs(px * dy - py * dx)
                        if 8 <= along <= 26 and across <= 2.5:
                            col = (230, 232, 236)
                    elif r <= 31.5:
                        col = (24, 26, 31)                                    # a dark rim
                    if col:
                        acc[0] += col[0]; acc[1] += col[1]; acc[2] += col[2]; acc[3] += 255
            n = SUB * SUB
            alpha = acc[3] / n
            if alpha:
                row += bytes((round(acc[0] * 255 / acc[3]), round(acc[1] * 255 / acc[3]), round(acc[2] * 255 / acc[3]), round(alpha)))
            else:
                row += b"\0\0\0\0"
        rows.append(bytes(row))
    return rows

def chunk(t, data):
    return struct.pack(">I", len(data)) + t + data + struct.pack(">I", zlib.crc32(t + data) & 0xFFFFFFFF)

raw = bytearray()
for f in range(FRAMES):
    for row in frame_pixels(f / (FRAMES - 1)):
        raw += b"\0" + row
png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE * FRAMES, 8, 6, 0, 0, 0))
png += chunk(b"IDAT", zlib.compress(bytes(raw), 9)) + chunk(b"IEND", b"")
open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "knob.png"), "wb").write(png)
print(len(png), "bytes")
