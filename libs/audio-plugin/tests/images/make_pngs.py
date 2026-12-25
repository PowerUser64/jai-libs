# Makes the PNG test files of tests/gui_image.jai, and beside each a .argb file with the pixels it must decode to,
# worked out here from the source pixels, not by reading the file back. The layout: 4 bytes of width and 4 of height (little-endian), then each
# pixel as a little-endian u32 0xAARRGGBB premultiplied ((c * a + 127) // 255), 16-bit samples rounded to 8 bits
# ((v * 255 + 32767) // 65535). The PNG writer here is its own (every colour type, bit depth, filter, Adam7, tRNS,
# split IDAT, zlib levels 0, 1 and 9), and Pillow, if it's there, must read every file back to the source pixels.
# Run: python3 -I make_pngs.py  (from this folder; rewrites the files).
import os, random, struct, sys, zlib

HERE = os.path.dirname(os.path.abspath(__file__))

def chunk(t, data):
    return struct.pack(">I", len(data)) + t + data + struct.pack(">I", zlib.crc32(t + data) & 0xFFFFFFFF)

ADAM7 = [(0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4), (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2)]

def paeth(a, b, c):
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    if pa <= pb and pa <= pc: return a
    if pb <= pc: return b
    return c

def filter_row(ftype, row, prev, bpp):
    out = bytearray()
    for i, x in enumerate(row):
        a = row[i - bpp] if i >= bpp else 0
        b = prev[i] if prev else 0
        c = prev[i - bpp] if prev and i >= bpp else 0
        pred = [0, a, b, (a + b) // 2, paeth(a, b, c)][ftype]
        out.append((x - pred) & 0xFF)
    return out

def pack_row(samples, depth):
    # samples: list of ints, each `depth` bits
    if depth == 8: return bytearray(samples)
    if depth == 16: return bytearray(b"".join(struct.pack(">H", s) for s in samples))
    out = bytearray((len(samples) * depth + 7) // 8)
    for i, s in enumerate(samples):
        bit = i * depth
        out[bit // 8] |= s << (8 - depth - bit % 8)
    return out

def write_png(path, w, h, colour, depth, pixels, interlace, level, filters, palette=None, trns=None, split=None, extra=True):
    # pixels[y][x] is a tuple of samples for the colour type
    channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[colour]
    bpp = max(1, channels * depth // 8)
    raw = bytearray()
    passes = ADAM7 if interlace else [(0, 0, 1, 1)]
    n = 0
    for (x0, y0, dx, dy) in passes:
        xs = list(range(x0, w, dx)); ys = list(range(y0, h, dy))
        if not xs or not ys: continue
        prev = None
        for y in ys:
            row = pack_row([s for x in xs for s in pixels[y][x]], depth)
            ftype = filters(n); n += 1
            raw.append(ftype)
            raw += filter_row(ftype, row, prev, bpp)
            prev = row
    z = zlib.compress(bytes(raw), level)
    out = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, depth, colour, 0, 0, interlace))
    if extra:
        out += chunk(b"gAMA", struct.pack(">I", 45455)) + chunk(b"tEXt", b"Comment\x00made by make_pngs.py")
    if palette: out += chunk(b"PLTE", bytes(c for p in palette for c in p))
    if trns is not None: out += chunk(b"tRNS", trns)
    parts = [z] if not split else [z[i:i + split] for i in range(0, len(z), split)]
    for p in parts: out += chunk(b"IDAT", p)
    out += chunk(b"IEND", b"")
    open(path, "wb").write(out)

def eight(v, depth):
    if depth == 16: return (v * 255 + 32767) // 65535
    if depth == 8: return v
    return v * 255 // ((1 << depth) - 1)

def pm(a, r, g, b):
    m = lambda c: (c * a + 127) // 255
    return (a << 24) | (m(r) << 16) | (m(g) << 8) | m(b)

def expected(w, h, colour, depth, pixels, palette=None, palette_alpha=None, key=None):
    out = bytearray(struct.pack("<II", w, h))
    for y in range(h):
        for x in range(w):
            s = pixels[y][x]
            if colour == 0:
                g = eight(s[0], depth); a = 0 if key is not None and s[0] == key[0] else 255
                v = pm(a, g, g, g)
            elif colour == 2:
                a = 0 if key is not None and tuple(s) == tuple(key) else 255
                v = pm(a, eight(s[0], depth), eight(s[1], depth), eight(s[2], depth))
            elif colour == 3:
                r, g, b = palette[s[0]]
                a = palette_alpha[s[0]] if palette_alpha and s[0] < len(palette_alpha) else 255
                v = pm(a, r, g, b)
            elif colour == 4:
                g = eight(s[0], depth); v = pm(eight(s[1], depth), g, g, g)
            else:
                v = pm(eight(s[3], depth), eight(s[0], depth), eight(s[1], depth), eight(s[2], depth))
            out += struct.pack("<I", v)
    return out

def straight(colour, depth, s, palette=None, palette_alpha=None, key=None):
    # The pixel as 8-bit R, G, B, A, not premultiplied.
    if colour == 0:
        g = eight(s[0], depth); return (g, g, g, 0 if key is not None and s[0] == key[0] else 255)
    if colour == 2:
        return (eight(s[0], depth), eight(s[1], depth), eight(s[2], depth), 0 if key is not None and tuple(s) == tuple(key) else 255)
    if colour == 3:
        r, g, b = palette[s[0]]
        return (r, g, b, palette_alpha[s[0]] if palette_alpha and s[0] < len(palette_alpha) else 255)
    if colour == 4:
        g = eight(s[0], depth); return (g, g, g, eight(s[1], depth))
    return tuple(eight(v, depth) for v in s)

def check_with_pillow(path, w, h, colour, depth, pixels, palette, palette_alpha, key):
    # Pillow, another decoder, must read the same pixels: exactly at 8 bits and less, within 1 at 16 (it cuts to the high byte where this
    # rounds). Grey at 16 bits it keeps as 16-bit numbers, which are compared as they are.
    try:
        from PIL import Image
    except ImportError:
        return False
    im = Image.open(path); im.load()
    assert im.size == (w, h), path
    if colour == 0 and depth == 16:
        for y in range(h):
            for x in range(w):
                assert im.getpixel((x, y)) == pixels[y][x][0], (path, x, y)
        return True
    # Pillow compares a key of other than 8 bits with the pixels after it has made them 8 bits, so it misses it: alpha isn't
    # compared there, only that Pillow read the key.
    key_alpha = not (depth != 8 and key is not None)
    if not key_alpha:
        t = im.info.get("transparency")
        assert t == (key[0] if colour == 0 else tuple(key)), (path, im.info)
    rgba = im.convert("RGBA")
    for y in range(h):
        for x in range(w):
            got = rgba.getpixel((x, y))
            want = straight(colour, depth, pixels[y][x], palette, palette_alpha, key)
            tolerance = 1 if depth == 16 else 0
            if not key_alpha: got, want = got[:3], want[:3]
            assert all(abs(g - v) <= tolerance for g, v in zip(got, want)), (path, x, y, got, want, im.mode)
    return True

def main():
    rnd = random.Random(20261224)
    cases = []
    sizes = [(1, 1), (13, 7), (33, 17)]
    for colour, depths in [(0, [1, 2, 4, 8, 16]), (2, [8, 16]), (3, [1, 2, 4, 8]), (4, [8, 16]), (6, [8, 16])]:
        for depth in depths:
            for interlace in (0, 1):
                cases.append((colour, depth, interlace))
    checked = 0
    names = []
    for i, (colour, depth, interlace) in enumerate(cases):
        w, h = sizes[i % len(sizes)] if i % 5 else (13, 7)
        channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[colour]
        top = (1 << depth) - 1
        palette = palette_alpha = trns = key = None
        if colour == 3:
            n = min(1 << depth, 1 + rnd.randrange(1 << depth))
            palette = [(rnd.randrange(256), rnd.randrange(256), rnd.randrange(256)) for _ in range(n)]
            pixels = [[(rnd.randrange(n),) for x in range(w)] for y in range(h)]
            if i % 2:
                palette_alpha = [rnd.randrange(256) for _ in range(max(1, n // 2))]
                trns = bytes(palette_alpha)
        else:
            pixels = [[tuple(rnd.randrange(top + 1) for _ in range(channels)) for x in range(w)] for y in range(h)]
            if colour in (0, 2) and i % 2:
                key = pixels[h // 2][w // 2]
                trns = b"".join(struct.pack(">H", v) for v in key)
        level = [0, 1, 9][i % 3]
        filters = [lambda n: n % 5, lambda n: 4, lambda n: (n * 3 + 1) % 5][i % 3]
        name = f"c{colour}_d{depth}_{'adam7' if interlace else 'plain'}"
        path = os.path.join(HERE, name + ".png")
        write_png(path, w, h, colour, depth, pixels, interlace, level, filters, palette, trns, split=7 if i % 4 == 0 else None)
        open(os.path.join(HERE, name + ".argb"), "wb").write(expected(w, h, colour, depth, pixels, palette, palette_alpha, key))
        checked += check_with_pillow(path, w, h, colour, depth, pixels, palette, palette_alpha, key)
        names.append(name)
    # A larger one with long runs and repeats, for dynamic codes with long matches: 240 x 160 RGBA, from a formula that the test
    # works out too (so no .argb).
    w, h = 240, 160
    pixels = [[((x * 7) & 0xFF, (y * 3) & 0xFF, ((x ^ y) * 5) & 0xFF, 255 if (x // 16 + y // 16) % 3 else (x + y) & 0xFF) for x in range(w)] for y in range(h)]
    path = os.path.join(HERE, "large_rgba.png")
    write_png(path, w, h, 6, 8, pixels, 0, 9, lambda n: n % 5, extra=False)
    checked += check_with_pillow(path, w, h, 6, 8, pixels, None, None, None)
    open(os.path.join(HERE, "cases.txt"), "w").write("\n".join(names) + "\n")
    print(f"{len(names)} files, {checked} read back by Pillow")

main()
