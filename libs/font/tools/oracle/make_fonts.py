# Maintainer-only: makes the fonts this library ships and tests with. Consumers and CI never run it.
#
#     uv venv <scratch>/venv && VIRTUAL_ENV=<scratch>/venv uv pip install fonttools==4.69.1 uharfbuzz==0.57.0
#     <scratch>/venv/bin/python -I tools/oracle/make_fonts.py <NotoSans-v2.015.zip>
#
# 1. data/NotoSans-Regular.ttf: Noto Sans Regular 2.015 (unhinted TTF, from the notofonts/latin-greek-cyrillic
#    release NotoSans-v2.015), subset with fontTools to Latin, Latin-1, Latin Extended-A, basic Greek and Cyrillic
#    and common symbols, keeping only the 'kern' GPOS feature. SIL OFL 1.1, which allows subsetting; Noto Sans has
#    no Reserved Font Name. data/OFL.txt is the release's licence file, unchanged.
# 2. tests/data/synthetic*.ttf, synthetic.ttc: small fonts built here, whose glyphs are shapes with known areas and
#    whose tables exercise what Noto Sans doesn't: cmap format 12, composite transforms and point matching, nested
#    composites, glyphs made only of off-curve points, a 'kern' table, GPOS pair format 2 and extension lookups,
#    long loca offsets and a collection. They are this repository's own work, under its MIT licence.
import hashlib, math, os, sys, zipfile, io
from fontTools.ttLib import TTFont, TTCollection
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib.tables._g_l_y_f import Glyph, GlyphComponent, GlyphCoordinates
from fontTools.ttLib.tables._k_e_r_n import KernTable_format_0
from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
from fontTools import subset

HERE = os.path.dirname(os.path.abspath(__file__))
LIB = os.path.normpath(os.path.join(HERE, "..", ".."))
NOTO_ZIP_SHA256 = "0c34df072a3fa7efbb7cbf34950e1f971a4447cffe365d3a359e2d4089b958f5"
NOTO_TTF = "NotoSans/unhinted/ttf/NotoSans-Regular.ttf"
UNICODES = ("U+0020-007E,U+00A0-017F,U+0192,U+0218-021B,U+02C6,U+02C7,U+02D8-02DD,U+0384-038A,U+038C,U+038E-03A1,U+03A3-03CE,"
            "U+0400-045F,U+2013,U+2014,U+2018-201A,U+201C-201E,U+2020-2022,U+2026,U+2030,U+2032,U+2033,U+2039,"
            "U+203A,U+2044,U+20AC,U+2122,U+2190-2193,U+2202,U+2206,U+220F,U+2211,U+2212,U+2215,U+221A,U+221E,"
            "U+222B,U+2248,U+2260,U+2264,U+2265,U+25CA")


def make_noto(zip_path):
    data = open(zip_path, "rb").read()
    digest = hashlib.sha256(data).hexdigest()
    if digest != NOTO_ZIP_SHA256:
        sys.exit(f"{zip_path}: sha256 {digest}, expected {NOTO_ZIP_SHA256}")
    z = zipfile.ZipFile(io.BytesIO(data))
    font = TTFont(io.BytesIO(z.read(NOTO_TTF)))
    options = subset.Options()
    options.layout_features = ["kern"]
    options.hinting = False
    options.name_IDs = ["*"]
    options.name_languages = ["*"]
    sub = subset.Subsetter(options)
    sub.populate(unicodes=subset.parse_unicodes(UNICODES))
    sub.subset(font)
    font.recalcTimestamp = False     # keep upstream's dates, so a rerun gives the same bytes
    font.save(os.path.join(LIB, "data", "NotoSans-Regular.ttf"))
    with open(os.path.join(LIB, "data", "OFL.txt"), "wb") as f:
        f.write(z.read("OFL.txt"))


def rect(pen, x0, y0, x1, y1):
    # Clockwise in y-up coordinates, as TrueType's outer contours are.
    pen.moveTo((x0, y0)); pen.lineTo((x0, y1)); pen.lineTo((x1, y1)); pen.lineTo((x1, y0)); pen.closePath()


def off_curve_circle(cx, cy, r, n):
    # n off-curve points only: TrueType puts an on-curve point midway between each pair, so this is n quadratic
    # arcs through the points at angles (k + 0.5) * 360/n, each tangent to the circle.
    k = r / math.cos(math.pi / n)
    return [(round(cx + k * math.cos(2 * math.pi * i / n)), round(cy - k * math.sin(2 * math.pi * i / n))) for i in range(n)]


def simple_glyph(contours):
    # contours: lists of (x, y, on_curve)
    g = Glyph()
    g.numberOfContours = len(contours)
    g.coordinates = GlyphCoordinates([(x, y) for c in contours for (x, y, _) in c])
    g.flags = bytearray([1 if on else 0 for c in contours for (_, _, on) in c])
    ends, n = [], 0
    for c in contours:
        n += len(c); ends.append(n - 1)
    g.endPtsOfContours = ends
    g.program = None
    from fontTools.ttLib.tables import ttProgram
    g.program = ttProgram.Program(); g.program.fromBytecode(b"")
    return g


def component(name, x=0, y=0, transform=None, points=None, flags=0):
    c = GlyphComponent()
    c.glyphName = name
    if points:
        c.firstPt, c.secondPt = points
    else:
        c.x, c.y = x, y
    if transform:
        c.transform = transform
    c.flags = flags
    return c


def composite(components):
    g = Glyph()
    g.numberOfContours = -1
    g.components = components
    return g


def make_synthetic(path, upem, gpos, kern_table, long_loca):
    names = [".notdef", "space", "square", "circle", "ring", "triangle", "shifted", "halved", "stretched",
             "rotated", "attached", "nested", "wide", "dot"]
    glyphs = {}
    pen = TTGlyphPen(None)
    rect(pen, 50, 0, 450, 700)
    pen.moveTo((100, 50)); pen.lineTo((400, 50)); pen.lineTo((400, 650)); pen.lineTo((100, 650)); pen.closePath()
    glyphs[".notdef"] = pen.glyph()
    glyphs["space"] = TTGlyphPen(None).glyph()
    pen = TTGlyphPen(None); rect(pen, 100, 0, 600, 500); glyphs["square"] = pen.glyph()
    glyphs["circle"] = simple_glyph([[(x, y, False) for (x, y) in off_curve_circle(400, 400, 300, 16)]])
    # A ring: the outer circle as on/off pairs, the inner one the other way round.
    outer = []
    for i in range(8):
        a = 2 * math.pi * i / 8
        outer.append((round(400 + 300 * math.cos(a)), round(400 + 300 * math.sin(a)), True))
        b = a + math.pi / 8
        k = 300 / math.cos(math.pi / 8)
        outer.append((round(400 + k * math.cos(b)), round(400 + k * math.sin(b)), False))
    outer.reverse()     # clockwise
    inner = [(x, y, False) for (x, y) in off_curve_circle(400, 400, 150, 12)]
    inner.reverse()     # anticlockwise: a hole
    glyphs["ring"] = simple_glyph([outer, inner])
    pen = TTGlyphPen(None); pen.moveTo((0, 0)); pen.lineTo((300, 600)); pen.lineTo((600, 0)); pen.closePath()
    glyphs["triangle"] = pen.glyph()
    glyphs["shifted"] = composite([component("square", 50, 100)])
    glyphs["halved"] = composite([component("square", 12, 20, transform=[[0.5, 0], [0, 0.5]])])
    glyphs["stretched"] = composite([component("square", -100, 0, transform=[[0.75, 0], [0, 1.25]],
                                               flags=0x0800)])     # SCALED_COMPONENT_OFFSET: the Apple way
    glyphs["rotated"] = composite([component("square", 600, 0, transform=[[0, 1], [-1, 0]])])
    # The triangle's point 1 (its apex) put on the square's point 2 (its top right corner).
    glyphs["attached"] = composite([component("square"), component("triangle", points=(2, 1))])
    glyphs["nested"] = composite([component("shifted", -50, 0), component("circle", 500, 500, transform=[[0.25, 0], [0, 0.25]])])
    pen = TTGlyphPen(None); rect(pen, 0, -200, 1200, 800); glyphs["wide"] = pen.glyph()
    pen = TTGlyphPen(None); rect(pen, 100, 0, 200, 100); glyphs["dot"] = pen.glyph()

    s = upem / 1000
    if s != 1:
        for name, g in glyphs.items():
            if g.numberOfContours > 0:
                g.coordinates = GlyphCoordinates([(round(x * s), round(y * s)) for (x, y) in g.coordinates])
            elif g.numberOfContours < 0:
                for c in g.components:
                    if hasattr(c, "x"):
                        c.x, c.y = round(c.x * s), round(c.y * s)
    advances = {".notdef": 500, "space": 250, "square": 700, "circle": 800, "ring": 800, "triangle": 600,
                "shifted": 750, "halved": 400, "stretched": 600, "rotated": 700, "attached": 900, "nested": 800,
                "wide": 1250, "dot": 300}
    fb = FontBuilder(upem, isTTF=True)
    fb.setupGlyphOrder(names)
    cmap = {0x20: "space", 0x41: "square", 0x4F: "circle", 0x51: "ring", 0x56: "triangle", 0x42: "shifted",
            0x43: "halved", 0x44: "stretched", 0x45: "rotated", 0x46: "attached", 0x47: "nested", 0x57: "wide",
            0x2E: "dot", 0x2D: "dot", 0x0A: "space",
            0x1F600: "circle", 0x1F601: "ring", 0x10400: "square", 0x10FFFD: "triangle"}
    fb.setupCharacterMap(cmap)
    fb.setupGlyf(glyphs)
    glyf = fb.font["glyf"]
    metrics = {}
    for name in names:
        g = glyf[name]
        g.recalcBounds(glyf)
        lsb = g.xMin if g.numberOfContours != 0 else 0
        metrics[name] = (round(advances[name] * s), lsb)
    fb.setupHorizontalMetrics(metrics)
    fb.setupHorizontalHeader(ascent=round(900 * s), descent=round(-250 * s), lineGap=round(50 * s))
    fb.setupOS2(sTypoAscender=round(800 * s), sTypoDescender=round(-200 * s), sTypoLineGap=round(100 * s),
                usWinAscent=round(950 * s), usWinDescent=round(300 * s), sxHeight=round(500 * s),
                sCapHeight=round(700 * s), fsSelection=0x40 | 0x80, version=4)     # REGULAR | USE_TYPO_METRICS
    fb.setupNameTable({"familyName": "Synthetic", "styleName": "Regular"})
    fb.setupPost()
    if gpos:
        addOpenTypeFeaturesFromString(fb.font, """
languagesystem DFLT dflt;
lookup pairs { pos square triangle -80; pos triangle square -60; pos dot dot 25; } pairs;
@ROUND = [circle ring];
@DIAGONAL = [triangle wide];
lookup classes { pos @ROUND @DIAGONAL -40; pos @DIAGONAL @ROUND -35; } classes;
lookup extended useExtension { pos wide square -30; } extended;
feature kern { lookup pairs; lookup classes; lookup extended; } kern;
""")
    if kern_table:
        from fontTools.ttLib import newTable
        kern = newTable("kern")
        kern.version = 0
        t = KernTable_format_0()
        t.version, t.length, t.coverage, t.format = 0, None, 1, 0
        t.kernTable = {("square", "triangle"): round(-80 * s), ("triangle", "square"): round(-60 * s),
                       ("circle", "triangle"): round(-40 * s), ("dot", "dot"): round(25 * s)}
        kern.kernTables = [t]
        fb.font["kern"] = kern
    fb.font["head"].created = fb.font["head"].modified = 3881952000     # 2026-12-06, fixed so reruns match
    fb.font.recalcTimestamp = False
    if long_loca:
        fb.font["glyf"].padding = 0     # odd glyph lengths: the offsets can't be halved, so loca is long
    fb.font.save(path)
    check = TTFont(path)
    want = 1 if long_loca else 0
    assert check["head"].indexToLocFormat == want, (path, check["head"].indexToLocFormat)
    return path


def main():
    if len(sys.argv) != 2:
        sys.exit("usage: make_fonts.py <NotoSans-v2.015.zip>")
    make_noto(sys.argv[1])
    data = os.path.join(LIB, "tests", "data")
    a = make_synthetic(os.path.join(data, "synthetic.ttf"), 1000, gpos=True, kern_table=False, long_loca=False)
    b = make_synthetic(os.path.join(data, "synthetic_kern.ttf"), 2048, gpos=False, kern_table=True, long_loca=True)
    ttc = TTCollection()
    ttc.fonts = [TTFont(b, recalcTimestamp=False), TTFont(a, recalcTimestamp=False)]
    ttc.save(os.path.join(data, "synthetic.ttc"))


main()
